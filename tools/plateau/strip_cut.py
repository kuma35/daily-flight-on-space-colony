"""Cut a land strip out of a regional height grid and map it onto the colony floor.

JP: 地域格子(`dem_mosaic.py` + `wtr_to_grid.py` の出力)から、コロニーの陸 1 枚ぶん(幅 60°・全長 30 km)の
「床からの高さの表」を作る(段階 D の帯の切り出し。決定は `SPEC.md` の「D1」参照)。

  写像(★5。地形を円筒のカーブで切り抜く。中心から見た見かけの角度が、地上と同じになる):
    平面(帯の中心線の真下の床で接する平面)の上の地形の点 (横 x、高さ z) を、そのまま円筒の内側に置く。
    z = (標高 − 高度 0 の標高) + k。k は、切り出すベースを下げる量(地形を床に対して上げる)。
    床の各点(角度 θ、軸方向 a)について、中心軸から角度 θ の方向へ光線を伸ばし、地形の表面に最初に当たる距離 ρ を求め、
    床からの高さ h' = R − ρ とする。ρ ≥ R(地形が床より下)なら、床(h' = 0)に切り抜く。
  向き: 帯の軸方向 = コロニーの軸方向(+X)。帯の進行方向の右(南寄り)= スピンワード(θ が正)。鏡像にならない向き。
  帯の位置: 湖の重心 = 帯の中心 = 軸方向の 0。向きは bearing(北から東回り)。幅 = 弧 60°(R = 3000 m)、長さ 30 km。
  高度 0 = 帯の中の最も下流の川の水面(1% 点。`--zero auto`)。地形がある範囲の外は、今の床のまま(h' = 0、covered = 0)。

使い方:
    python3 -I tools/plateau/strip_cut.py <地域格子のフォルダ> <出力フォルダ> [--bearing <度>] [--k 0] [--sector <0|2|4>] [--zero auto|auto:<パーセント>|<標高 m>] [--mapping plane|cylinder] [--plan <計画 JSON>] [--force]
    --plan: 切り出し計画(`cut_planner.py` の JSON。中心・方位・sector)。水部モデルが無い地域用(水なし)。--zero auto:60 = 帯の範囲の標高の 60% 点
    python3 -I tools/plateau/strip_cut.py --self-test

出力フォルダ:
    height.npy   float32 の (軸方向, 角度) 配列。床からの高さ h'(m)。軸方向 0〜(Na-1) = −15 km → +15 km、角度 0〜(Nt-1) = −30° → +30°
    flags.npy    uint8 の同じ形。ビット: 1 = 地形がある(covered)、2 = 床より下で切り抜いた(cut)、4 = 湖、8 = 川
    meta.json    パラメータ・写像の説明・統計・出典・ライセンスの状況
    height.f32   Godot で読む生の配列: little-endian の float32(height.npy と同じ並び。軸方向が外側、角度が内側)
    flags.u8     Godot で読む生の配列: uint8(flags.npy と同じ並び)
    preview.png  確認用の画像(横 = 軸方向、縦 = 角度。上が −30°、下が +30°(スピンワード側)。地形の陰影、湖 = 青、川 = 水色、切り抜き = 桃色、地形なし = 灰色)
**出力先は git の外**(`check_outside_git`)。PLATEAU 由来のデータなので、回答待ちの間は、リポジトリへ入れない。
"""
import datetime
import json
import math
import os
import shutil
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dem_to_grid import LICENSE_NOTE, _tool_version, check_outside_git  # noqa: E402
import public_meta  # noqa: E402

R = 3000.0                  # 内壁の半径(m)
LENGTH = 30000.0            # 内壁部の全長(m)
SECTOR_DEG = 60.0           # 陸 1 枚の角度(度)
RAY_SAMPLES = 96            # 光線を、この数の点で調べて、最初に地形の下へ入る所を探す
BISECT = 18                 # その区間を、二分法で絞る回数
FLAG_COVERED, FLAG_CUT, FLAG_LAKE, FLAG_RIVER = 1, 2, 4, 8
MIN_ISLAND_CELLS = 1000      # これより小さい被覆の断片(10 m 升で約 10 ha 未満)は、地形なしに戻す


def sample(grid, rows_f, cols_f, order=1):
    """Sample a grid at fractional (row, col) positions with edge clamping.

    JP: 格子の小数の (行, 列) の位置の値(order = 1 は、双一次補間。端は、端の値)。
    """
    return ndimage.map_coordinates(grid, [rows_f, cols_f], order=order, mode="nearest")


def cut_strip_cylinder(hrel, cover, wclass, lx, ly, bearing, cell, na, nt, k_shift=0.0, length=LENGTH, return_hits=False):
    """Return (height, flags) of the strip wrapped onto the colony floor along the cylinder.

    JP: 地形を円筒に沿わせる写像(`terrain_mapping = "cylinder"`)。床の点(軸方向 a、角度 θ)は、帯の中心線から弧の長さ R·θ だけ
    横の地形の点に対応し、床からの高さ h' = (標高 − 高度 0) + k をそのまま足す(半径方向に立てる)。床のカーブとの交差は無く、
    中心線から離れても、低い地形が切り抜かれない(h' ≤ 0 の所だけ、床に切り抜く。cut)。横の縮尺は 1:1(弧)。
    なだらかな地形(倉敷)向き。急峻な地形(奥多摩)は、断崖絶壁に見えるので、`cut_strip`(平面)を使う。
    引数・戻り値は `cut_strip` と同じ。return_hits の X, Y = 床の各点に対応する格子の座標(m。東・北)。
    """
    rows, cols = hrel.shape
    a_ = math.radians(bearing)
    ux, uy = math.sin(a_), math.cos(a_)
    nx, ny = -uy, ux
    thetas = np.radians(-SECTOR_DEG / 2 + (np.arange(nt) + 0.5) * SECTOR_DEG / nt)
    along = -length / 2 + (np.arange(na) + 0.5) * length / na
    xr = R * thetas                                                  # 右(スピンワード側)への横の位置(弧の長さ。m)
    X = lx + along[:, None] * ux - xr[None, :] * nx
    Y = ly + along[:, None] * uy - xr[None, :] * ny
    z = sample(hrel, (Y / cell - 0.5).ravel(), (X / cell - 0.5).ravel()).reshape(X.shape) + k_shift
    rr = np.clip(np.floor(Y / cell).astype(np.int64), 0, rows - 1)
    cc = np.clip(np.floor(X / cell).astype(np.int64), 0, cols - 1)
    inside = (X >= 0) & (Y >= 0) & (X < cols * cell) & (Y < rows * cell)
    covered = inside & cover[rr, cc]
    cut = covered & (z <= 0.0)                                       # 高度 0 以下: 床に切り抜く
    height = np.where(covered & ~cut, z, 0.0).astype(np.float32)
    wc = wclass[rr, cc]
    flags = (covered.astype(np.uint8) * FLAG_COVERED + cut.astype(np.uint8) * FLAG_CUT
             + (covered & (wc == 2)).astype(np.uint8) * FLAG_LAKE + (covered & (wc == 1)).astype(np.uint8) * FLAG_RIVER)
    if return_hits:
        return height, flags, X, Y
    return height, flags


def cut_strip(hrel, cover, wclass, lx, ly, bearing, cell, na, nt, k_shift=0.0, chunk=60, length=LENGTH, return_hits=False,
              terrain_mapping="plane"):
    """Return (height, flags) of the strip mapped onto the colony floor.

    JP: terrain_mapping = "plane"(既定。★5。平面に貼る。下の説明)または "cylinder"(円筒に沿わせる。`cut_strip_cylinder`)。

    JP: 帯を、床の (軸方向 na 個 x 角度 nt 個) の表にする。hrel = 高度 0 からの地形の高さ(m。水面を含む)、
    cover = 地形がある範囲、wclass = 水のクラス(0 なし、1 川、2 湖)。lx, ly = 帯の中心(格子の m)、bearing = 北から東回りの向き。
    光線の当たり方は、モジュールの説明参照。chunk 行ずつ処理する(メモリのため)。length = 軸方向の長さ(既定は帯の全長。
    `strip_pieces.py` が、1 片ぶん(10 km)だけを切り出すときに指定する)。
    return_hits = True なら、(height, flags, X, Y) を返す。X, Y = 床の各点の光線が地形に当たる所の格子の座標(m。東・北)。
    航空写真を貼る位置を決めるのに使う(`tools/gsi/`)。
    """
    if terrain_mapping == "cylinder":
        return cut_strip_cylinder(hrel, cover, wclass, lx, ly, bearing, cell, na, nt, k_shift=k_shift, length=length, return_hits=return_hits)
    if terrain_mapping != "plane":
        raise ValueError("terrain_mapping は plane か cylinder: %s" % terrain_mapping)
    rows, cols = hrel.shape
    a = math.radians(bearing)
    ux, uy = math.sin(a), math.cos(a)               # 軸方向(東, 北)
    nx, ny = -uy, ux                                # 左(北寄り)。右 = スピンワード側 = -n
    zmax = float(hrel.max()) + k_shift
    rho0 = R - (zmax + 50.0)                        # ここより内側は、どの地形よりも上
    zmin = float(hrel.min()) + k_shift
    # 地形が床より下でも当たる距離まで調べる: 地形が z のとき、角度 θ の光線は ρ = (R - z)/cos θ で当たる(θ の最大でも届くように)
    rho1 = (R - min(zmin, 0.0)) / float(np.cos(np.radians(SECTOR_DEG / 2))) + 50.0
    thetas = np.radians(-SECTOR_DEG / 2 + (np.arange(nt) + 0.5) * SECTOR_DEG / nt)
    along = -length / 2 + (np.arange(na) + 0.5) * length / na
    height = np.zeros((na, nt), np.float32)
    flags = np.zeros((na, nt), np.uint8)
    hit_x = np.zeros((na, nt), np.float64) if return_hits else None
    hit_y = np.zeros((na, nt), np.float64) if return_hits else None
    rho_s = np.linspace(rho0, rho1, RAY_SAMPLES)
    sin_t, cos_t = np.sin(thetas), np.cos(thetas)

    def terrain_z(a_col, rho, th_sin, th_cos):
        """Return (terrain z - ray z, map X, map Y) at ray distance rho."""
        xr = rho * th_sin                           # 右(スピンワード側)への横の位置(m)
        zr = R - rho * th_cos                       # 接平面からの高さ(m)
        X = lx + a_col * ux - xr * nx
        Y = ly + a_col * uy - xr * ny
        z_t = sample(hrel, Y / cell - 0.5, X / cell - 0.5) + k_shift
        return zr - z_t, X, Y                       # 光線の点が、地形の上なら正

    for i0 in range(0, na, chunk):
        i1 = min(i0 + chunk, na)
        n_a = i1 - i0
        a_grid = np.repeat(along[i0:i1], nt)                         # (n_a * nt,)
        s_grid = np.tile(sin_t, n_a)
        c_grid = np.tile(cos_t, n_a)
        g = np.empty((RAY_SAMPLES, a_grid.size), np.float32)
        for q in range(RAY_SAMPLES):
            g[q] = terrain_z(a_grid, rho_s[q], s_grid, c_grid)[0]
        hit = g <= 0.0
        any_hit = hit.any(axis=0)
        first = np.argmax(hit, axis=0)                               # 最初に地形の下へ入った点の番号
        lo = rho_s[np.maximum(first - 1, 0)].astype(np.float64)
        hi = rho_s[first].astype(np.float64)
        for _ in range(BISECT):
            mid = 0.5 * (lo + hi)
            gm = terrain_z(a_grid, mid, s_grid, c_grid)[0]
            above = gm > 0.0
            lo = np.where(above, mid, lo)
            hi = np.where(above, hi, mid)
        rho = 0.5 * (lo + hi)
        _, Xh, Yh = terrain_z(a_grid, rho, s_grid, c_grid)
        rr = np.clip(np.floor(Yh / cell).astype(np.int64), 0, rows - 1)
        cc = np.clip(np.floor(Xh / cell).astype(np.int64), 0, cols - 1)
        inside = (Xh >= 0) & (Yh >= 0) & (Xh < cols * cell) & (Yh < rows * cell)
        covered = any_hit & inside & cover[rr, cc]
        cut = covered & (rho >= R)                                   # 床より下の地形: 床に切り抜く
        h_val = np.where(covered & ~cut, R - rho, 0.0)
        wc = wclass[rr, cc]
        f = (covered.astype(np.uint8) * FLAG_COVERED
             + cut.astype(np.uint8) * FLAG_CUT
             + (covered & (wc == 2)).astype(np.uint8) * FLAG_LAKE
             + (covered & (wc == 1)).astype(np.uint8) * FLAG_RIVER)
        height[i0:i1] = h_val.reshape(n_a, nt).astype(np.float32)
        flags[i0:i1] = f.reshape(n_a, nt)
        if return_hits:
            hit_x[i0:i1] = Xh.reshape(n_a, nt)
            hit_y[i0:i1] = Yh.reshape(n_a, nt)
    if return_hits:
        return height, flags, hit_x, hit_y
    return height, flags


def preview_image(height, flags):
    """Return an RGB image of the strip (horizontal = axial, vertical = angle).

    JP: 帯の確認用の画像。横 = 軸方向(−15 km → +15 km)、縦 = 角度(上が −30°、下が +30° = スピンワード側)。
    """
    h = height.T                                    # (角度, 軸方向)
    f = flags.T
    cell = LENGTH / height.shape[0]
    gy, gx = np.gradient(h, cell)
    nxs, nys, nzs = -gx, -gy, np.ones_like(gx)
    nl = np.sqrt(nxs ** 2 + nys ** 2 + nzs ** 2)
    shade = np.clip((nxs * -0.5 + nys * 0.5 + nzs * 0.7071) / nl, 0, 1)
    hmax = max(float(h.max()), 1.0)
    t = np.clip(h / hmax, 0, 1)
    stops = np.array([[0.0, 60, 130, 70], [0.35, 150, 160, 80], [0.7, 130, 100, 70], [1.0, 245, 245, 245]])
    rgb = np.stack([np.interp(t, stops[:, 0], stops[:, k]) for k in (1, 2, 3)], -1) * (0.35 + 0.65 * shade)[..., None]
    covered = (f & FLAG_COVERED) > 0
    rgb[~covered] = (225, 225, 225)
    rgb[(f & FLAG_CUT) > 0] = rgb[(f & FLAG_CUT) > 0] * 0.4 + np.array([214, 51, 108]) * 0.6
    rgb[(f & FLAG_LAKE) > 0] = (60, 110, 190)
    rgb[(f & FLAG_RIVER) > 0] = (110, 185, 240)
    return Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8))


def drop_small_islands(height, flags, min_cells):
    """Remove small covered fragments from a cut strip.

    JP: 被覆(covered)の連結成分のうち、min_cells セル未満のものを「地形なし」(高さ 0・flags 0)に戻す。
    地理データの範囲の縁にある数セルだけの断片が、平らな床の中に高さ数百 m の細い針として立つのを防ぐ。
    返す: (高さ, flags, 取り除いた成分の数)。入力は変更しない。
    """
    covered = (flags & FLAG_COVERED) > 0
    lab, n = ndimage.label(covered)
    if n == 0:
        return height, flags, 0
    sizes = np.bincount(lab.ravel())
    small = sizes < min_cells
    small[0] = False                                  # 0 は背景(被覆でない所)
    drop = small[lab]
    height = np.where(drop, 0.0, height).astype(height.dtype)
    flags = np.where(drop, 0, flags).astype(flags.dtype)
    return height, flags, int(small.sum())


def zero_level(ws, wclass, cover, lx, ly, bearing, cell, half):
    """Return the elevation (m) of the lowest river surface (1% point) inside the strip.

    JP: 高度 0 の標高。帯の中(整備範囲の中)の川の水面の、1% 点(最も下流の川の水面)。川が無ければ、エラー。
    """
    rows, cols = ws.shape
    yy, xx = np.mgrid[0:rows, 0:cols]
    X, Y = (xx + 0.5) * cell, (yy + 0.5) * cell
    a = math.radians(bearing)
    ux, uy = math.sin(a), math.cos(a)
    along = (X - lx) * ux + (Y - ly) * uy
    lat = -(X - lx) * uy + (Y - ly) * ux
    sel = (np.abs(lat) <= half) & (np.abs(along) <= LENGTH / 2) & (wclass == 1) & cover & np.isfinite(ws)
    if not sel.any():
        raise ValueError("帯の中に、川の水面が無い。高度 0 を決められない(--zero <標高 m> で指定する)")
    return float(np.percentile(ws[sel], 1))


def drop_ends(height):
    """Set the first and last axial rows of a land to the floor, in place.

    JP: 陸の軸方向の両端(x = ±15 km)の 1 行を、高さ 0 にする。端は 1 升(10 m)で床まで垂直に近く落ち、端の半球の側から
    裏側が見えたり、下へ入り込めたりしない。陸を書き出す道具は、書き出す前にこれを呼び、meta に "end_drop": True を書く
    (ゲームは、それを見て、描くメッシュの端も同じ幅で落とす)。作成済みの陸は変えない(2026-12-29 user 指示)。
    """
    height[0, :] = 0.0
    height[-1, :] = 0.0
    return height


def self_test():
    """Check cut_strip() on synthetic terrains with known answers.

    JP: 答えが分かる合成の地形で、写像(向き・高さ・切り抜き・範囲外・水)を確かめる。
    """
    failed = 0

    def expect(label, ok):
        nonlocal failed
        print("  %s %s" % ("OK" if ok else "NG", label))
        failed += 0 if ok else 1

    ends = drop_ends(np.full((5, 3), 7.0, dtype=np.float32))
    expect("陸の両端の行だけ、床の高さになる", ends[0].max() == 0 and ends[-1].max() == 0 and ends[1:-1].min() == 7.0)

    cell = 20.0
    rows = cols = 1800                                   # 36 km 四方
    lx = ly = 18000.0
    cover = np.ones((rows, cols), bool)
    wclass = np.zeros((rows, cols), np.uint8)
    # 1. 平らな地形 z = 500 m(北向きの帯。bearing = 0): h'(θ) = R − (R − 500)/cos θ(θ = 0 で 500)
    flat = np.full((rows, cols), 500.0, np.float32)
    h, f = cut_strip(flat, cover, wclass, lx, ly, 0.0, cell, 30, 63, k_shift=0.0)
    th = np.radians(-30 + (np.arange(63) + 0.5) * 60 / 63)
    want = R - (R - 500.0) / np.cos(th)
    expect("平らな地形(500 m)が、解析解 R − (R − z)/cos θ と一致する", float(np.abs(h[10] - want).max()) < 0.05)
    expect("θ = 0 付近の高さが、ほぼ 500 m", abs(h[10, 31] - want[31]) < 0.05 and h[10, 31] > 499)
    # 2. 平らな地形 z = 0: θ = 0 以外は、床より下 → 切り抜き(h' = 0、cut)
    flat0 = np.zeros((rows, cols), np.float32)
    h0, f0 = cut_strip(flat0, cover, wclass, lx, ly, 0.0, cell, 30, 63)
    expect("平らな地形(0 m)は、中心から離れると、床より下で切り抜かれる", bool((f0[:, 0] & FLAG_CUT).all()) and float(h0.max()) < 1.0)
    # 3. 向き: 右(南寄り)へ上がる傾斜(bearing = 90 = 東向きの帯。右 = 南 = スピンワード)→ θ が正で高い
    yy = np.mgrid[0:rows, 0:cols][0]
    ramp = ((ly - (yy + 0.5) * cell) * 0.3 + 900.0).astype(np.float32)        # 南へ行くほど高い(傾斜 0.3)
    h1, f1 = cut_strip(ramp, cover, wclass, lx, ly, 90.0, cell, 20, 63)
    expect("南へ上がる地形(東向きの帯)では、スピンワード側(θ が正)が高い(鏡像でない)", h1[10, 55] > h1[10, 7] + 100.0)
    # 4. 北向きの帯で、東へ上がる傾斜 → 右(東)= スピンワード = θ が正で高い
    xx = np.mgrid[0:rows, 0:cols][1]
    ramp_e = (((xx + 0.5) * cell - lx) * 0.3 + 900.0).astype(np.float32)
    h2, _ = cut_strip(ramp_e, cover, wclass, lx, ly, 0.0, cell, 20, 63)
    expect("東へ上がる地形(北向きの帯)では、右 = スピンワード側(θ が正)が高い", h2[10, 55] > h2[10, 7] + 100.0)
    # 4b. 軸方向の向き: 北へ上がる傾斜(北向きの帯。bearing = 0)→ 軸方向の +x(番号が大きい方)が高い(向きが逆でない)
    ramp_n = ((((yy + 0.5) * cell) - ly) * 0.3 + 900.0).astype(np.float32)
    h2n, _ = cut_strip(ramp_n, cover, wclass, lx, ly, 0.0, cell, 60, 63)
    expect("北へ上がる地形(北向きの帯)では、軸方向の +x 側が高い(軸方向が逆でない)", h2n[50, 31] > h2n[10, 31] + 100.0)
    # 5. 範囲外(cover が False)は、h' = 0・flags = 0
    cov2 = cover.copy()
    cov2[:, :900] = False                                 # 西半分は地形なし
    h3, f3 = cut_strip(flat, cov2, wclass, lx, ly, 0.0, cell, 30, 63, k_shift=0.0)
    expect("地形のない範囲(西側)は、h' = 0 で covered = 0", bool(np.allclose(h3[10, :20], 0.0)) and not bool((f3[10, :20] & FLAG_COVERED).any()))
    # 軸方向は北向き。帯の中心 (x = lx) の東側 / 西側は、cover の境(x = 900 * 20 = 18000 = lx)で分かれる: θ が正(右 = 東)が covered
    expect("範囲の境で、covered が切り替わる(東側 = 右 = θ が正だけ covered)", bool((f3[10, 40:] & FLAG_COVERED).all()) and not bool((f3[10, :20] & FLAG_COVERED).any()))
    # 6. 水のクラス
    wc2 = wclass.copy()
    wc2[:, 900:] = 2
    h4, f4 = cut_strip(flat, cover, wc2, lx, ly, 0.0, cell, 10, 63)
    expect("湖のクラスが、湖のフラグになる", bool((f4[5, 40:] & FLAG_LAKE).all()) and not bool((f4[5, :20] & FLAG_LAKE).any()))
    # 7. k(ベースを下げる)で、切り抜きが減る
    hh, ff = cut_strip(flat0, cover, wclass, lx, ly, 0.0, cell, 10, 63, k_shift=500.0)
    expect("k = 500 m で、床より下の切り抜きが無くなる(平らな 0 m の地形)", int((ff & FLAG_CUT).sum()) < int((f0[:10] & FLAG_CUT).sum()))
    # 8. 高度 0 の標高
    ws = np.full((rows, cols), np.nan, np.float32)
    wcl = np.zeros((rows, cols), np.uint8)
    wcl[900:1000, 850:950] = 1                           # 帯の中(中心から東西 ±1 km)
    ws[900:1000, 850:950] = np.linspace(300, 200, 100)[None, :]
    z = zero_level(ws, wcl, cover, lx, ly, 0.0, cell, 1571.0)
    expect("高度 0 の標高が、帯の中の川の水面の 1% 点(200 m 付近)", 199.0 < z < 203.0)
    try:
        zero_level(ws, np.zeros_like(wcl), cover, lx, ly, 0.0, cell, 1571.0)
        expect("川が無いときは、エラー", False)
    except ValueError:
        expect("川が無いときは、エラー", True)
    # 7. 小さな孤島の除去: 大きな塊は残り、数セルの断片だけ消える
    fl = np.zeros((40, 40), np.uint8)
    hl = np.zeros((40, 40), np.float32)
    fl[5:25, 5:25] = FLAG_COVERED
    hl[5:25, 5:25] = 100.0
    fl[32:34, 32:34] = FLAG_COVERED | FLAG_RIVER
    hl[32:34, 32:34] = 500.0
    h5, f5, dropped = drop_small_islands(hl, fl, 50)
    expect("孤島の除去: 断片 1 個を取り除き、大きな塊は残す", dropped == 1 and bool((f5[5:25, 5:25] & FLAG_COVERED).all()) and float(h5[32, 32]) == 0.0 and int(f5[32, 32]) == 0 and float(h5[10, 10]) == 100.0)
    # 円筒に沿わせる写像(terrain_mapping = "cylinder")。北向きの帯(bearing = 0)。右 = 東(xr = X − lx)
    #   平らな地形 z = 0: 全部、床に切り抜かれる(cut)。高さは 0
    hc, fc = cut_strip(np.zeros((rows, cols), np.float32), cover, wclass, lx, ly, 0.0, cell, 10, 63, terrain_mapping="cylinder")
    expect("円筒: 平らな地形(0 m)は、全部が床に切り抜かれる(h' = 0、cut)", bool((fc & FLAG_CUT).all()) and float(hc.max()) == 0.0)
    #   平らな地形 z = 70 m: 中心線から離れても 70 m のまま(平面の写像なら、1 km で約 170 m のカーブに負けて切り抜かれる)
    h70, f70 = cut_strip(np.full((rows, cols), 70.0, np.float32), cover, wclass, lx, ly, 0.0, cell, 10, 63, terrain_mapping="cylinder")
    expect("円筒: 平らな 70 m の地形は、全域で h' = 70 m(切り抜かれない)", bool(np.allclose(h70, 70.0)) and not bool((f70 & FLAG_CUT).any()))
    hp, fp = cut_strip(np.full((rows, cols), 70.0, np.float32), cover, wclass, lx, ly, 0.0, cell, 10, 63, terrain_mapping="plane")
    expect("平面: 同じ地形でも、中心線から約 1 km 以上離れると切り抜かれる(円筒との違い)", bool((fp[:, 0] & FLAG_CUT).all()) and float(hp[:, 31].max()) > 60.0)
    #   中心線から東(右)へ 1000 m にある 70 m の丘(幅 200 m): θ = 1000 / R rad の所で 70 m
    hill = np.zeros((rows, cols), np.float32)
    c0 = int((lx + 1000.0) / cell)
    hill[:, c0 - 5:c0 + 5] = 70.0
    hh, _ = cut_strip(hill, cover, wclass, lx, ly, 0.0, cell, 10, 63, terrain_mapping="cylinder")
    th_hill = np.degrees(1000.0 / R)
    j = int((th_hill + 30) / (60 / 63))
    expect("円筒: 中心線から 1 km の 70 m の丘が、θ = %.1f° に、ほぼ 70 m で出る(h' = %.1f m)" % (th_hill, float(hh[:, j - 1:j + 2].max())),
           float(hh[:, j - 1:j + 2].max()) > 60.0)
    try:
        cut_strip(flat, cover, wclass, lx, ly, 0.0, cell, 10, 63, terrain_mapping="spiral")
        expect("未知の terrain_mapping は例外", False)
    except ValueError:
        expect("未知の terrain_mapping は例外", True)
    print("strip_cut 自己検査: %s" % ("OK" if failed == 0 else "NG %d 件" % failed))
    return failed


def main():
    """Command line entry point (see the module docstring for usage)."""
    argv = sys.argv[1:]
    argv_raw = list(argv)
    if argv and argv[0] == "--self-test":
        sys.exit(1 if self_test() else 0)
    force = "--force" in argv
    argv = [a for a in argv if a != "--force"]
    opts = {"--bearing": "", "--k": "0", "--sector": "", "--zero": "auto", "--cell": "10", "--plan": "", "--mapping": "plane"}
    pos = []
    i = 0
    while i < len(argv):
        if argv[i] in opts:
            if i + 1 >= len(argv):
                sys.exit("%s の値が無い" % argv[i])
            opts[argv[i]] = argv[i + 1]
            i += 2
        elif argv[i].startswith("--"):
            sys.exit("未知のオプション: %s\n%s" % (argv[i], __doc__))
        else:
            pos.append(argv[i])
            i += 1
    if len(pos) < 2:
        sys.exit(__doc__)
    grid_dir, out_dir = os.path.expanduser(pos[0]).rstrip("/") + "/", os.path.expanduser(pos[1]).rstrip("/")
    if not opts["--plan"] and (not opts["--bearing"] or not opts["--sector"]):       # 都市の固有値(奥多摩の 69.5°・セクタ 2)を、既定にしない(2026-11-14)
        sys.exit("--plan を使わない経路(水部モデルつき。奥多摩で作った旧い経路)では、--bearing と --sector が必須。計画 JSON(--plan)があれば、そこから取る")
    try:
        bearing = float(opts["--bearing"] or 0.0)
        k_shift, sector, cell_out = float(opts["--k"]), int(opts["--sector"] or 0), float(opts["--cell"])
    except ValueError as e:
        sys.exit("オプションの値が数値でない: %s" % e)
    terrain_mapping = opts["--mapping"]
    if terrain_mapping not in ("plane", "cylinder"):
        sys.exit("--mapping は plane か cylinder: %s" % terrain_mapping)
    plan = None
    if opts["--plan"]:                                      # 切り出し計画(`cut_planner.py` の JSON): 中心・方位。--sector は、計画の sector を使う
        with open(os.path.expanduser(opts["--plan"]), encoding="utf-8") as f:
            plan = json.load(f)
        bearing = float(plan["bearing_deg"])
        if "--sector" not in argv_raw:
            if "sector" not in plan:
                sys.exit("計画 JSON に sector が無い(--sector で指定する)")
            sector = int(plan["sector"])
        if abs(float(plan.get("length_m", LENGTH)) - LENGTH) > 1.0:
            print("注意: 計画の長さ %.0f m は 30 km ではない。帯は 30 km 全体を切り出す(計画の外は、地形がなければ、床のまま)" % plan["length_m"])
    if not (0 <= sector <= 5 and sector % 2 == 0):
        sys.exit("--sector は、陸のセクタ(0, 2, 4)のどれか: %d" % sector)
    check_outside_git(out_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir) and not force:
        sys.exit("出力先が空でない: %s (上書きするなら --force)" % out_dir)
    if os.path.exists(out_dir) and os.listdir(out_dir) and not {"meta.json", "height.npy"} <= set(os.listdir(out_dir)):
        sys.exit("出力先が、このツールの出力に見えない(meta.json と height.npy が無い)ので、--force でも消さない: %s" % out_dir)
    with open(grid_dir + "meta.json", encoding="utf-8") as f:
        gmeta = json.load(f)
    cell = gmeta["cell_m"]
    h = np.load(grid_dir + "height.npy")
    mk = np.load(grid_dir + "mask.npy")
    if plan is not None:                                    # 水部モデルが無い地域(倉敷・豊橋・計画の切り出し): 水なし
        if opts["--zero"] == "auto":                        # 水が無いので、auto は使えない(既定の auto:60 にする)
            opts["--zero"] = "auto:60"
            print("注意: --plan では水面が無いので、--zero は auto:60 にした")
        wc = np.zeros(h.shape, np.uint8)
        ws = np.full(h.shape, np.nan, np.float32)
        lx = (plan["center"]["lon"] - gmeta["origin_lon_deg"]) * gmeta["m_per_deg_lon"]
        ly = (plan["center"]["lat"] - gmeta["origin_lat_deg"]) * gmeta["m_per_deg_lat"]
    else:
        wc = np.load(grid_dir + "water_class.npy")
        ws = np.load(grid_dir + "water_surface_m.npy")
        with open(os.path.join(os.path.dirname(os.path.abspath(grid_dir)), "review", "strips.json"), encoding="utf-8") as f:
            lx, ly = json.load(f)["lake_center_m"]
    cover = ndimage.binary_fill_holes(mk | (wc == 2))
    half = math.pi * R / 3 / 2
    hh = h.copy()
    hh[wc > 0] = ws[wc > 0]
    # 非有限の値(水面の高さの欠測など)は、高度 0 の標高に置き換える(NaN が全体に広がるのを防ぐ)
    # 被覆の外の値は、最も近い被覆の値で埋める(補間で、被覆の縁の高さに、外の無意味な値が混ざらないように)
    if opts["--zero"].startswith("auto:"):                  # 帯の範囲(被覆のある升)の標高の分位点(平野を床に載せる。strip_pieces.py の auto:60 と同じ)
        rr, cc = np.mgrid[0:h.shape[0], 0:h.shape[1]]
        ux_, uy_ = math.sin(math.radians(bearing)), math.cos(math.radians(bearing))
        dx_, dy_ = (cc + 0.5) * cell - lx, (rr + 0.5) * cell - ly
        a_, xr_ = dx_ * ux_ + dy_ * uy_, dx_ * uy_ - dy_ * ux_
        foot = (np.abs(a_) < LENGTH / 2) & (np.abs(xr_) < half) & mk
        zero = float(np.percentile(h[foot & np.isfinite(h)], float(opts["--zero"].split(":")[1])))
    else:
        zero = zero_level(ws, wc, cover, lx, ly, bearing, cell, half) if opts["--zero"] == "auto" else float(opts["--zero"])
    zero_fill = zero if np.isfinite(zero) else 0.0
    hh = np.where(np.isfinite(hh), hh, zero_fill)
    if not cover.all() and cover.any():
        nearest = ndimage.distance_transform_edt(~cover, return_distances=False, return_indices=True)
        hh = hh[nearest[0], nearest[1]]
    hrel = (hh - zero).astype(np.float32)
    na = int(round(LENGTH / cell_out))
    nt = int(round(math.pi * R / 3 / cell_out))
    print("帯: 中心 (東 %.1f km, 北 %.1f km)、向き %.1f°、高度 0 = 標高 %.1f m、k = %.0f m、格子 %d x %d(軸方向 x 角度)" % (lx / 1000, ly / 1000, bearing, zero, k_shift, na, nt), flush=True)
    height, flags = cut_strip(hrel, cover, wc, lx, ly, bearing, cell, na, nt, k_shift=k_shift, terrain_mapping=terrain_mapping)
    height, flags, n_dropped = drop_small_islands(height, flags, MIN_ISLAND_CELLS)
    print("小さな孤島(%d セル未満)を %d 個取り除いた" % (MIN_ISLAND_CELLS, n_dropped), flush=True)
    covered = (flags & FLAG_COVERED) > 0
    if not covered.any():
        sys.exit("帯の中に、地形がある範囲が無い(位置・向きを確かめる)")
    cut = (flags & FLAG_CUT) > 0
    drop_ends(height)
    stats = {
        "covered_fraction": float(covered.mean()),
        "cut_fraction_of_covered": float(cut.sum() / max(covered.sum(), 1)),
        "h_max_m": float(height.max()),
        "lake_cells": int(((flags & FLAG_LAKE) > 0).sum()),
        "river_cells": int(((flags & FLAG_RIVER) > 0).sum()),
        "covered_axial_range_km": [float((np.nonzero(covered.any(axis=1))[0].min() - na / 2) * LENGTH / na / 1000),
                                   float((np.nonzero(covered.any(axis=1))[0].max() + 1 - na / 2) * LENGTH / na / 1000)],
    }
    print(json.dumps(stats, ensure_ascii=False, indent=1))
    tmp = out_dir + ".tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    np.save(os.path.join(tmp, "height.npy"), height)
    np.save(os.path.join(tmp, "flags.npy"), flags)
    height.astype('<f4').tofile(os.path.join(tmp, "height.f32"))       # Godot 用の生の配列(FileAccess.get_buffer → to_float32_array)
    flags.astype(np.uint8).tofile(os.path.join(tmp, "flags.u8"))
    preview_image(height, flags).save(os.path.join(tmp, "preview.png"))
    meta = {
        "radius_m": R, "length_m": LENGTH, "sector": sector, "sector_degrees": SECTOR_DEG,
        "end_drop": True, "axial_cells": na, "angle_cells": nt, "cell_m": cell_out,
        "axial_range_m": [-LENGTH / 2, LENGTH / 2], "angle_range_deg": [-SECTOR_DEG / 2, SECTOR_DEG / 2],
        "axes": "height.npy / flags.npy は (軸方向, 角度)。軸方向 0 = -15 km(コロニーの x)、角度 0 = -30°(セクタの中心から。スピンワードが正)。"
                "高さ = 床からの高さ(内壁から中心軸へ向かう向きが正。surface_position の altitude)",
        "flags": {"1": "地形がある(covered)", "2": "床より下で切り抜いた(cut)", "4": "湖", "8": "川"},
        "bearing_deg": bearing, "k_m": k_shift, "zero_elevation_m": zero, "strip_center_grid_m": [lx, ly], "terrain_mapping": terrain_mapping,
        **({"plan": os.path.abspath(os.path.expanduser(opts["--plan"]))} if plan is not None else {}),
        "mapping": "平面の地形の点(横 x、高さ z = 標高 - 高度 0 + k)を、そのまま円筒の内側に置く。床の各点(角度 θ、軸方向 a)について、"
                   "中心軸から θ の方向の光線が、地形の表面に最初に当たる距離 ρ を求め、h' = R - ρ(ρ >= R は、床に切り抜く)。"
                   "帯の進行方向の右(南寄り)= スピンワード(θ が正)。地形がある範囲の外は、h' = 0、covered = 0(今の床のまま)",
        "stats": stats, "source_grid": os.path.abspath(grid_dir),
        "retrieved": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "tool": "tools/plateau/strip_cut.py (git %s)" % _tool_version(), "license_note": LICENSE_NOTE,
    }
    public_meta.write_meta(tmp, meta, public_meta.sources_from_gmeta(gmeta, meta["tool"]))      # 同梱する meta.json(出典つき)と、開発用の meta_dev.json(座標・絶対パス)
    if os.path.exists(out_dir):
        shutil.rmtree(out_dir)
    os.replace(tmp, out_dir)
    print("保存:", out_dir)


if __name__ == "__main__":
    main()
