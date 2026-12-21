"""Make a local review page: overview and zoom maps with candidate land strips.

JP: 地域格子(`dem_mosaic.py` + `wtr_to_grid.py` の出力)から、帯の割り当ての確認用の HTML(全体図・拡大図・統計表)を作る。
**奥多摩(湖の重心を帯の中心にする)専用の旧い道具**(2026-11-03)。出力名 `strip_sample_okutama.html`・`strips.json` は固定。
新しい都市は、`cut_planner.py`(計画の地図。`SPECS/terrain-design.md`)を使う。`city.py` はこれを使わない。
  - 湖(wtr:class 1060 の最大の連結成分)の重心を中心に、帯を重ねて描く: 谷に合わせた帯(向きは、第 3 引数、無ければ、ダムから下流の本流が長く入る向き)と、南北に固定した帯。
  - 帯 = 湖の重心を中心に、幅 3.14 km(弧 60°、R = 3000 m)× 長さ 30 km。
  - 統計: 帯の中の、町の中の面積・湖と川の割合・高度 0(= 帯の中の最も下流の川の水面。1% 点)・地形の高さの範囲・
    床の円筒カーブに切り抜かれる割合(k = 0〜400 m)。切り抜き = 地形の高さ h + k が、床の上がり R − √(R² − x²) より低い所。
  - 整備範囲 = PLATEAU の地形(三角網)がある範囲(`mask`。内側の穴(川筋など)は、範囲に含める)。外側は、単色の灰色(データなし)。
    縁は、3 次メッシュ(約 1 km)単位の階段状で、東の縁は、メッシュ線の直線。
  - 帯の東の端の 2 つの角(南東・北東)が、整備範囲に収まるかを、角度ごとに、全解像度で計算して表にし、ページに埋め込む。
  - ローカル HTML: 帯を回す操作(白丸のドラッグ・スライダー・数値入力)、本流の中心線からのずれの数値と断面グラフ。

使い方:
    python3 -I tools/plateau/strip_review.py <地域格子のフォルダ> <出力フォルダ> [初期の角度(北から東回り。省略すると、本流が最長で入る角度)]

出力: strip_sample_okutama.html(画像を埋め込んだ 1 ファイル)と strips.json(帯の位置と統計)。
**PLATEAU 由来の画像・数値を含むので、出力先は git の外**(`check_outside_git`)で、自宅の PC と Android の外へ出さない
(問い合わせ B の回答待ち。`INQUIRY-LICENSE.md` §6.5)。要るもの: numpy、scipy、Pillow。
"""
import numpy as np, json, math, base64, io, sys, os
from scipy import ndimage
from PIL import Image
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from dem_mosaic import mesh_bounds
from dem_to_grid import check_outside_git
if len(sys.argv) < 3:
    sys.exit(__doc__)
D=os.path.expanduser(sys.argv[1]).rstrip('/')+'/'
OUT=os.path.expanduser(sys.argv[2]).rstrip('/')+'/'
check_outside_git(OUT)
os.makedirs(OUT,exist_ok=True)
h=np.load(D+'height.npy'); mk=np.load(D+'mask.npy'); wc=np.load(D+'water_class.npy'); ws=np.load(D+'water_surface_m.npy')
meta=json.load(open(D+'meta.json', encoding="utf-8")); c=meta['cell_m']; rows,cols=h.shape
R=3000.0; HALF=math.pi*R/3/2; LEN=15000.0
# 水面の高さで、水の升の標高を置き換える
hh=h.copy(); hh[wc>0]=ws[wc>0]
# --- 湖(class 2)の最大の連結成分と、その主軸
lab,n=ndimage.label(wc==2)
if n==0: sys.exit('湖(water_class 2)が無い。wtr_to_grid.py の出力か、別の地域か')
sizes=ndimage.sum(np.ones_like(wc),lab,range(1,n+1)); big=int(np.argmax(sizes))+1
ys,xs=np.nonzero(lab==big); X=(xs+0.5)*c; Y=(ys+0.5)*c
lx,ly=X.mean(),Y.mean()
vals,vecs=np.linalg.eigh(np.cov(np.vstack([X-lx,Y-ly]))); v=vecs[:,1]
bearing=math.degrees(math.atan2(v[0],v[1]))%180
level=float(np.median(ws[lab==big]))
print('湖: %d 升(%.2f km2) 重心 東 %.1f km 北 %.1f km、主軸 北から東回り %.1f°、水位 %.1f m、軸方向の長さ(1〜99%%) %.1f km'%(sizes[big-1],sizes[big-1]*c*c/1e6,lx/1000,ly/1000,bearing,level,(np.percentile((X-lx)*v[0]+(Y-ly)*v[1],99)-np.percentile((X-lx)*v[0]+(Y-ly)*v[1],1))/1000))
# --- ダムから下流の本流(多摩川)と、それが帯に長く入る角度
# 本流 = ダム直下の川の升から、到達できる最も低い川の升までの最短経路(支流は、最短経路に入らない)。細い川の隙間は、1 升広げてつなぐ。
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import dijkstra
PCA_BEARING=bearing
if v[0]<0: v=-v                                          # 主軸の向きを、東向きにそろえる
riv=(wc==1); rivd=ndimage.binary_dilation(riv,structure=np.ones((3,3),bool))
near=ndimage.distance_transform_edt(~riv,return_distances=False,return_indices=True)
ws_f=ws[near[0],near[1]]                                 # 広げた升の水面の高さ(最も近い川の升の値)
ridx=np.flatnonzero(rivd.ravel()); node=-np.ones(rows*cols,np.int64); node[ridx]=np.arange(len(ridx))
rr,cc=np.divide(ridx,cols).astype(np.int64),ridx%cols
src=[];dst=[];wt=[]
for dr in (-1,0,1):
    for dc in (-1,0,1):
        if dr==0 and dc==0: continue
        r2,c2=rr+dr,cc+dc; okk=(r2>=0)&(r2<rows)&(c2>=0)&(c2<cols)
        j=np.full(len(ridx),-1,np.int64); j[okk]=node[r2[okk]*cols+c2[okk]]
        m_=j>=0; src.append(np.nonzero(m_)[0]); dst.append(j[m_]); wt.append(np.full(int(m_.sum()),c*math.hypot(dr,dc)))
G=coo_matrix((np.concatenate(wt),(np.concatenate(src),np.concatenate(dst))),shape=(len(ridx),len(ridx))).tocsr()
along_lake=(X-lx)*v[0]+(Y-ly)*v[1]; tip=np.argsort(along_lake)[-max(20,len(along_lake)//100):]
tipx,tipy=X[tip].mean(),Y[tip].mean()                    # 湖の東の端(ダムのある側)
cand=np.nonzero(ws_f.ravel()[ridx]<level-20)[0]          # 湖の水位より 20 m 以上低い川(ダムの下流)
if len(cand)==0: sys.exit('湖の水位より 20 m 以上低い川(ダムの下流)が無い。本流を取り出せない')
px_=(cc[cand]+0.5)*c; py_=(rr[cand]+0.5)*c; d2=np.hypot(px_-tipx,py_-tipy)
seed=int(cand[np.argmin(d2)]); print('ダム直下の川の升: 湖の東の端から %.0f m、水面 %.0f m'%(float(d2.min()),float(ws_f.ravel()[ridx][seed])))
dist,pred=dijkstra(G,directed=False,indices=seed,return_predecessors=True)
reach=np.isfinite(dist); elev=ws_f.ravel()[ridx]
target=int(np.argmin(np.where(reach,elev-1e-6*dist,np.inf)))   # 到達できる最も低い川の升(同じ高さなら遠い方)
path=[target]
while path[-1]!=seed: path.append(int(pred[path[-1]]))
path=path[::-1]
pcx=(cc[path]+0.5)*c; pcy=(rr[path]+0.5)*c
seg=np.hypot(np.diff(pcx),np.diff(pcy)); cum=np.concatenate([[0],np.cumsum(seg)])
print('本流の経路: 長さ %.1f km、水面 %.0f m → %.0f m'%(cum[-1]/1000,elev[seed],elev[target]))
# 異常の検出: 川の途切れで、短い断片の最低点を、目標にしていないか(終点が、格子の縁から遠い)
edge_m=min(pcx[-1],pcy[-1],cols*c-pcx[-1],rows*c-pcy[-1])
if edge_m>1000 or cum[-1]<5000:
    print('警告: 本流の終点が、格子の縁から %.1f km、経路の長さ %.1f km。川の途切れで、本流が切れている可能性がある'%(edge_m/1000,cum[-1]/1000))
print('(参考)経路上の湖沼(class 2)の升: %d、上りの合計 %.0f m'%(int((wc.ravel()[(rr[path]*cols+cc[path])]==2).sum()),float(np.maximum(np.diff(elev[path]),0).sum())))
def stem_inside(angle):
    """Return the length (m) of the main stem inside the strip, from the dam until it first leaves the strip.

    JP: 帯に入る本流の長さ(ダムから、帯の外へ出るまで)。
    """
    a=math.radians(angle); ux,uy=math.sin(a),math.cos(a)
    along=(pcx-lx)*ux+(pcy-ly)*uy; lat=-(pcx-lx)*uy+(pcy-ly)*ux
    ok_=(np.abs(lat)<=HALF)&(np.abs(along)<=LEN)
    bad=np.nonzero(~ok_)[0]
    return float(cum[bad[0]] if len(bad) else cum[-1])      # ダムから、帯の外へ出るまでの、本流の長さ(m)
angs=np.arange(20.0,120.001,0.1); lens=np.array([stem_inside(a) for a in angs])   # JS の探索と同じ(0.1° 刻み、20〜120°)
best=lens.max(); best_angle=float(angs[int(np.argmax(lens))]); good=angs[lens>=0.98*best]
bearing=float(good[np.argmin(np.abs(good-PCA_BEARING))])   # 最大に近い(98% 以上)ものの中で、湖の主軸からの回転が最小
print('帯に入る本流の長さ(ダムから帯の外へ出るまで): 主軸 %.1f° で %.1f km、選んだ %.1f° で %.1f km(最大 %.2f km は %.1f°。%.1f〜%.1f° で 98%% 以上)'%(PCA_BEARING,stem_inside(PCA_BEARING)/1000,bearing,stem_inside(bearing)/1000,best/1000,best_angle,good.min(),good.max()))
if len(sys.argv)>3:
    bearing=float(sys.argv[3]); print('初期の角度を指定: %.1f°'%bearing)
# --- 整備範囲(mask。内側の穴を含める)
cover=ndimage.binary_fill_holes(mk|(wc==2))      # 湖は、整備範囲の中(地形の三角網に面が無く、穴になるが、水部モデルにある)。内側の穴(川筋など)も含める
# --- 帯の統計
yy,xx=np.mgrid[0:rows,0:cols]; XX=(xx+0.5)*c; YY=(yy+0.5)*c
def strip(angle):
    """Return (inside mask, lateral offset, along distance) of the strip at a bearing.

    JP: 向き angle の帯の、内側の升・横の位置(+ は進行方向の左 = 北寄り)・軸方向の位置。
    """
    a=math.radians(angle); ux,uy=math.sin(a),math.cos(a)
    along=(XX-lx)*ux+(YY-ly)*uy; lat=-(XX-lx)*uy+(YY-ly)*ux
    ins=(np.abs(lat)<=HALF)&(np.abs(along)<=LEN)
    return ins,lat,along
def stats(angle,label):
    """Return the statistics of the strip at a bearing.

    JP: 帯の統計(整備範囲の中の面積、湖と川の割合、高度 0、地形の高さの範囲、床に切り抜かれる割合)。
    """
    ins,lat,along=strip(angle)
    valid=ins&(mk|((wc>0)&cover))               # 整備範囲の中の升(整備範囲の外の川は除く)
    riv=ins&(wc==1)
    zero=float(np.percentile(ws[riv],1)) if riv.any() else level
    rise=R-np.sqrt(np.maximum(R*R-lat*lat,0))
    rel=hh-zero
    out={'label':label,'angle':angle,'area_in_town_km2':float(valid.sum())*c*c/1e6,'in_town_frac':float(valid.sum()/ins.sum()),
         'lake_frac':float(((wc==2)&ins).sum()/valid.sum()),'river_frac':float(((wc==1)&ins).sum()/valid.sum()),
         'zero_m':zero,'relief':[float(rel[valid&(wc==0)].min()),float(rel[valid&(wc==0)].max())],'cut':{}}
    for k in (0,100,200,300,400):
        out['cut'][k]=float((((rel+k)<rise)&valid&(wc==0)).sum()/ (valid&(wc==0)).sum())
    return out
S=[stats(bearing,'谷に合わせる(%.1f°)'%bearing), stats(0.0,'南北に固定(0°)')]
for s_ in S: print(json.dumps(s_,ensure_ascii=False))
# --- 帯の東の端の 2 つの角が、整備範囲(cover)に収まるか: 全解像度。内側が正(m)。角度ごとの表(0.05° 刻み、20〜120°)
signed=np.where(cover,ndimage.distance_transform_edt(cover),-ndimage.distance_transform_edt(~cover))*c
CANG0,CSTEP=20.0,0.05
cang=CANG0+CSTEP*np.arange(int(round((120.0-CANG0)/CSTEP))+1)
def corner_margin(angle,k):
    """Return the signed distance (m) from an east-end corner of the strip to the edge of the covered area.

    JP: 帯の東の端の角(k = +1 南東、-1 北東)から、整備範囲の縁までの符号つき距離(m。内側が正、格子の外は -9999)。
    """
    a=math.radians(angle); ux,uy=math.sin(a),math.cos(a); rx,ry=uy,-ux       # 進行方向の右 = 南寄り
    X=lx+ux*LEN+k*rx*HALF; Y=ly+uy*LEN+k*ry*HALF; ci,ri=int(X//c),int(Y//c)
    return int(round(signed[ri,ci])) if (0<=ci<cols and 0<=ri<rows) else -9999
se_tab=[corner_margin(float(a_),1) for a_ in cang]; ne_tab=[corner_margin(float(a_),-1) for a_ in cang]
# 南東の角が、整備範囲の内外を切り替える角度(符号の変わり目)
se_cross=[float(cang[i]+0.5*CSTEP) for i in range(len(cang)-1) if (se_tab[i]>0)!=(se_tab[i+1]>0)]
def stem_offsets(angle):
    """Return the offsets (m) of the main stem from the strip centre line at a bearing.

    JP: 本流の、帯の中心線からのずれ(m。+ は北寄り): 湖の重心から東 15 km までの平均・最大と、東 3/6/9/12/15 km での値。
    """
    a=math.radians(angle); ux,uy=math.sin(a),math.cos(a)
    along=(pcx-lx)*ux+(pcy-ly)*uy; lat=-(pcx-lx)*uy+(pcy-ly)*ux
    sel=(along>=0)&(along<=LEN)
    at={}
    for km in (3,6,9,12,15):
        pos=np.nonzero(along>0)[0]; j=pos[np.argmin(np.abs(along[pos]-km*1000))]
        at[str(km)]=float(lat[j])
    return {'mean_abs_m':float(np.abs(lat[sel]).mean()),'max_abs_m':float(np.abs(lat[sel]).max()),'at_km':at,'inside_len_m':stem_inside(angle)}
angles_ref=sorted(set([round(bearing,1),70.0,69.5,76.0,round(PCA_BEARING,1)]))
json.dump({'lake_center_m':[lx,ly],'bearing':bearing,'pca_bearing':PCA_BEARING,'level':level,
           'stem':{'length_m':float(cum[-1]),'inside_len_m_at_bearing':stem_inside(bearing),'inside_len_m_at_pca':stem_inside(PCA_BEARING),'best_inside_len_m':float(best),'best_angle':best_angle,'angles_98pct':[float(good.min()),float(good.max())]},
           'stem_offsets':{('%.1f'%a_):stem_offsets(a_) for a_ in angles_ref},
           'corner_margins_m':{('%.1f'%a_):{'SE':corner_margin(a_,1),'NE':corner_margin(a_,-1)} for a_ in angles_ref},
           'se_corner_inside_boundary_angles':se_cross,
           'stats':S},open(OUT+'strips.json','w', encoding="utf-8"),ensure_ascii=False,indent=1)
print('南東の角が整備範囲の内外を切り替える角度: %s'%(['%.2f°'%v_ for v_ in se_cross]))
for a_ in (70.0,69.5): print('  %.1f°: 南東の角 %+d m、北東の角 %+d m'%(a_,corner_margin(a_,1),corner_margin(a_,-1)))
# --- 画像
def shade(hm,cell):
    """Return a hillshade (0..1) of a height array, lit from the north-west.

    JP: 北西からの光の陰影(0〜1)。
    """
    gy,gx=np.gradient(hm,cell); nx,ny,nz=-gx,-gy,np.ones_like(gx); nl=np.sqrt(nx*nx+ny*ny+nz*nz)
    return np.clip((nx*-0.5+ny*0.5+nz*0.7071)/nl,0,1)
def render(r0,r1,c0,c1,f):
    """Return (base64 PNG, size) of a map of the grid window, thinned by f (north is up).

    JP: 格子の窓の地図(f 倍に間引く。北が上)。整備範囲の外は単色の灰色、湖は青、川は水色。
    """
    # f 倍に間引く(平均)。画像は北が上
    sub=hh[r0:r1,c0:c1]; m=mk[r0:r1,c0:c1]; w=wc[r0:r1,c0:c1]
    if f>1:
        H=(r1-r0)//f*f; W=(c1-c0)//f*f
        sub=sub[:H,:W].reshape(H//f,f,W//f,f).mean(axis=(1,3)); m=m[:H,:W].reshape(H//f,f,W//f,f).mean(axis=(1,3))>0.5
        w=w[:H,:W][::f,::f]
    img=sub[::-1]; mm=m[::-1]; ww=w[::-1]
    sh=shade(img,c*f)
    t=np.clip((img-hh[mk].min())/(hh[mk].max()-hh[mk].min()),0,1)
    stops=np.array([[0,60,130,70],[0.35,150,160,80],[0.7,130,100,70],[1,245,245,245]])
    rgb=np.stack([np.interp(t,stops[:,0],stops[:,k]) for k in (1,2,3)],-1)*(0.35+0.65*sh)[...,None]
    rgb[~mm]=np.array([236,236,236])      # 町の外(データなし): 単色の薄い灰色(近傍の複製の縞を見せない)
    rgb[ww==2]=(60,110,190); rgb[ww==1]=(110,185,240); rgb[ww==3]=(90,90,200)
    im=Image.fromarray(np.clip(rgb,0,255).astype(np.uint8)); b=io.BytesIO(); im.save(b,'PNG',optimize=True)
    return base64.b64encode(b.getvalue()).decode(),im.size
png_o,(wo,ho)=render(0,rows,0,cols,2)
fo=2
def poly(angle,color,dash,fx,off_c=0,off_r_top=0,H=None):
    """Return an SVG polygon of the strip at a bearing in map pixels.

    JP: 向き angle の帯の SVG の多角形(地図の画素座標。fx = 間引き、off_c・off_r_top = 窓の位置)。
    """
    a=math.radians(angle); ux,uy=math.sin(a),math.cos(a); nx,ny=-uy,ux
    P=[(lx+ux*LEN+nx*HALF,ly+uy*LEN+ny*HALF),(lx+ux*LEN-nx*HALF,ly+uy*LEN-ny*HALF),(lx-ux*LEN-nx*HALF,ly-uy*LEN-ny*HALF),(lx-ux*LEN+nx*HALF,ly-uy*LEN+ny*HALF)]
    pts=' '.join('%.1f,%.1f'%((p[0]/c-off_c)/fx,((rows*c-p[1])/c-off_r_top)/fx) for p in P)
    return '<polygon points="%s" fill="%s" fill-opacity="0.13" stroke="%s" stroke-width="%.1f" %s/>'%(pts,color,color,3 if fx>1 else 3,'stroke-dasharray="14 8"' if dash else '')
# 区画の枠
boxes=[]
for fn in meta['files']:
    b=mesh_bounds(fn['file']); 
    x0=(b[1]-meta['origin_lon_deg'])*meta['m_per_deg_lon']/c/fo; x1=(b[3]-meta['origin_lon_deg'])*meta['m_per_deg_lon']/c/fo
    y1=(rows*c-(b[0]-meta['origin_lat_deg'])*meta['m_per_deg_lat'])/c/fo; y0=(rows*c-(b[2]-meta['origin_lat_deg'])*meta['m_per_deg_lat'])/c/fo
    code=fn['file'].split('/')[-1][:6]+('_'+fn['file'].split('_')[-2] if fn['file'].split('_')[-2] in ('00','05','50','55') else '')
    hl = code=='533950_00'
    boxes.append('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="none" stroke="%s" stroke-width="%d" %s/><text x="%.1f" y="%.1f" font-size="15" fill="#444">%s</text>'%(x0,y0,x1-x0,y1-y0,'#d00000' if hl else '#777',3 if hl else 1,'' if hl else 'stroke-dasharray="4 4"',x0+4,y0+16,code))
def stem_svg(fx,off_c,off_r_top,w):
    """Return an SVG polyline of the main stem in map pixels.

    JP: 本流の経路の SVG の折れ線(地図の画素座標)。
    """
    pts=' '.join('%.1f,%.1f'%((x/c-off_c)/fx,((rows*c-y)/c-off_r_top)/fx) for x,y in zip(pcx[::3],pcy[::3]))
    return '<polyline points="%s" fill="none" stroke="#00a896" stroke-width="%d" stroke-linejoin="round"/>'%(pts,w)
def dyn(i):
    """Return the SVG elements of the movable strip (filled by JavaScript).

    JP: 動かす帯の SVG 要素(中身は JavaScript が入れる)。
    """
    return ('<polygon id="strip%s" fill="#e6007e" fill-opacity="0.13" stroke="#e6007e" stroke-width="3"/>'
            '<line id="axis%s" stroke="#e6007e" stroke-width="2" stroke-dasharray="6 6"/>')%(i,i)
def handle(i):
    """Return the SVG circle to drag for rotating the strip.

    JP: 帯を回すためにドラッグする白丸(タッチでも回せるよう、touch-action を止める)。
    """
    return '<circle id="handle%s" r="11" fill="#fff" stroke="#e6007e" stroke-width="4" style="cursor:grab;touch-action:none"><title>ドラッグして回す</title></circle>'%i
over=dyn('O')+poly(0.0,'#0050ff',True,fo)+stem_svg(fo,0,0,3)
kx,ky=lx/c/fo,(rows*c-ly)/c/fo
lake_label='<circle cx="%.1f" cy="%.1f" r="6" fill="#fff" stroke="#000" stroke-width="2"/><text x="%.1f" y="%.1f" font-size="20" fill="#000" stroke="#fff" stroke-width="4" paint-order="stroke">奥多摩湖(重心)</text>'%(kx,ky,kx+10,ky-12)
scale5=5000/c/fo
bar='<line x1="40" y1="%d" x2="%.1f" y2="%d" stroke="#000" stroke-width="5"/><text x="40" y="%d" font-size="18" fill="#000" stroke="#fff" stroke-width="4" paint-order="stroke">5 km</text>'%(ho-40,40+scale5,ho-40,ho-50)
# 拡大図: 湖の周り(東西 ±5 km、南北 ±4 km)
cr0=int((ly-4000)/c); cr1=int((ly+4000)/c); cc0=int((lx-5500)/c); cc1=int((lx+5500)/c)
png_z,(wz,hz)=render(cr0,cr1,cc0,cc1,1)
zoom_over=dyn('Z')+poly(0.0,'#0050ff',True,1,cc0,rows-cr1)+stem_svg(1,cc0,rows-cr1,3)
zbar='<line x1="30" y1="%d" x2="130" y2="%d" stroke="#000" stroke-width="5"/><text x="30" y="%d" font-size="16" fill="#000" stroke="#fff" stroke-width="4" paint-order="stroke">1 km</text>'%(hz-30,hz-30,hz-40)
rowsh=''.join('<tr><td>%s</td><td>%.1f(%.0f%%)</td><td>%.0f%% / %.0f%%</td><td>%.0f m</td><td>%.0f〜%.0f</td>%s</tr>'%(s['label'],s['area_in_town_km2'],100*s['in_town_frac'],100*s['lake_frac'],100*s['river_frac'],s['zero_m'],s['relief'][0],s['relief'][1],''.join('<td>%.0f%%</td>'%(100*s['cut'][k]) for k in (0,100,200,300,400))) for s in S)
EXTRA_CSS='''
.ctl{position:sticky;top:0;z-index:5;background:#fff;border:1px solid #888;border-radius:8px;padding:10px 14px;margin:14px 0;box-shadow:0 2px 8px rgba(0,0,0,.15)}
.ctl .row{display:flex;flex-wrap:wrap;gap:8px 16px;align-items:center}
.ctl input[type=range]{width:min(520px,90%)}
.ctl input[type=number]{width:7em;font:inherit;font-size:18px;padding:2px 6px}
.ctl button{font:inherit;font-size:13px;padding:3px 10px;border:1px solid #999;border-radius:6px;background:#f4f4f4;cursor:pointer}
.big{font-size:30px;font-weight:700;font-variant-numeric:tabular-nums;color:#e6007e}
.kv{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:4px 18px;margin-top:8px;font-size:13.5px}
.kv div{border-top:2px solid #ddd;padding-top:3px}.kv b{display:block;font-size:19px;font-variant-numeric:tabular-nums}
#prof{background:#fff;border:1px solid #888;margin-top:8px}
#prof text{font:12px "Noto Sans JP",system-ui,sans-serif;fill:#444}
'''
CTL='''
<div class="ctl" id="ctl">
 <div class="row"><span>帯の向き(北から東回り)</span><span class="big" id="angTxt"></span>
  <input type="number" id="angNum" step="0.1" min="20" max="160" aria-label="角度"> °
  <button id="copyBtn" type="button">数値をコピー</button><span id="copyMsg" style="color:#1f8a5b"></span></div>
 <div class="row"><input type="range" id="angRange" min="20" max="160" step="0.1" aria-label="角度のスライダー">
  <button data-d="-1" type="button">−1°</button><button data-d="-0.1" type="button">−0.1°</button>
  <button data-d="0.1" type="button">+0.1°</button><button data-d="1" type="button">+1°</button></div>
 <div class="row">
  <button id="bAdopt" type="button"></button><button id="bPca" type="button"></button>
  <button id="bCenter" type="button"></button><button id="bLong" type="button"></button></div>
 <div class="kv">
  <div>湖の主軸との差<b id="kvDiff"></b>(− は反時計方向)</div>
  <div>本流が帯に入る長さ<b id="kvInside"></b>ダムから帯の外へ出るまで(全長 <span id="kvTotal"></span>)</div>
  <div>本流の中心線からのずれ(平均)<b id="kvMean"></b>湖の重心から東 15 km まで</div>
  <div>本流の中心線からのずれ(最大)<b id="kvMax"></b>帯の半幅は 1571 m</div>
 </div>
 <div class="kv" id="kvAt"></div>
 <div class="kv">
  <div>南東の角(帯の東の端の南の角)<b id="kvSE"></b><span id="kvSEn"></span></div>
  <div>北東の角(帯の東の端の北の角)<b id="kvNE"></b><span id="kvNEn"></span></div>
 </div>
 <svg id="prof" viewBox="0 0 1000 300" width="1000" height="300" role="img" aria-label="本流の、帯の中心線からのずれ"></svg>
</div>
<p class="key">操作: 地図の<b style="color:#e6007e">桃色の帯の東の端の白丸</b>をドラッグすると回せます。中心は湖の重心で動きません。下のグラフは、湖の重心から東へ(横軸)、本流が帯の中心線からどれだけずれているか(縦軸。+ は北寄り)を表します。緑 = 帯の中、赤 = 帯の外へ出た部分。URL の末尾に <code>#a=75.5</code> を付けると、その角度で開きます。</p>
'''
JS='''
<script>
(function () {
  var D = __DATA__;
  var HALF = D.half, LEN = D.len, c = D.c, rows = D.rows, lx = D.lx, ly = D.ly, stem = D.stem;
  var $ = function (id) { return document.getElementById(id); };
  var ang = D.adopted;
  function dirs(a) { var r = a * Math.PI / 180; return { ux: Math.sin(r), uy: Math.cos(r) }; }
  function metrics(a) {
    var d = dirs(a), cum = 0, firstBad = -1, sum = 0, n = 0, mx = 0, pts = [], px = null, py = null;
    for (var i = 0; i < stem.length; i++) {
      var X = stem[i][0], Y = stem[i][1];
      if (i > 0) cum += Math.hypot(X - px, Y - py);
      px = X; py = Y;
      var along = (X - lx) * d.ux + (Y - ly) * d.uy, lat = -(X - lx) * d.uy + (Y - ly) * d.ux;
      if (firstBad < 0 && !(Math.abs(lat) <= HALF && Math.abs(along) <= LEN)) firstBad = cum;
      if (along >= 0 && along <= LEN) { sum += Math.abs(lat); n++; if (Math.abs(lat) > mx) mx = Math.abs(lat); }
      pts.push([along, lat, cum]);
    }
    return { inside: firstBad < 0 ? cum : firstBad, total: cum, mean: n ? sum / n : 0, max: mx, pts: pts };
  }
  // 最良の角度の探索(0.1° 刻み)
  var bestCenter = null, bestLong = null, a;
  for (a = 20; a <= 120.001; a += 0.1) {
    var m = metrics(a);
    if (!bestCenter || m.mean < bestCenter.mean) bestCenter = { a: a, mean: m.mean };
    if (!bestLong || m.inside > bestLong.inside + 1e-6) bestLong = { a: a, inside: m.inside };
  }
  // 帯の東の端の角が、整備範囲の縁からどれだけか(m。内側が正)。Python が全解像度で計算した、角度ごとの表(0.05° 刻み)から読む
  function tableAt(tab) {
    var i = Math.round((ang - D.cornerAng0) / D.cornerStep);
    return (i < 0 || i >= tab.length || tab[i] === -9999) ? null : tab[i];
  }
  function corners(d) {
    var rx = d.uy, ry = -d.ux, m = D.maps[0];            // 進行方向の右(南寄り)
    [['SE', 1, D.se], ['NE', -1, D.ne]].forEach(function (k) {
      var X = lx + d.ux * LEN + k[1] * rx * HALF, Y = ly + d.uy * LEN + k[1] * ry * HALF, v = tableAt(k[2]);
      var p = pxp(m, X, Y), cc = $('c' + k[0]);
      cc.setAttribute('cx', f1(p[0])); cc.setAttribute('cy', f1(p[1]));
      var inside = v !== null && v > 0;
      cc.setAttribute('fill', v === null ? '#888' : (inside ? '#1f8a5b' : '#d6336c'));
      $('kv' + k[0]).textContent = v === null ? '格子の外' : (v > 0 ? '内側 ' + v + ' m' : '外側 ' + (-v) + ' m');
      $('kv' + k[0]).style.color = v === null ? '#888' : (inside ? '#1f8a5b' : '#d6336c');
      $('kv' + k[0] + 'n').textContent = '整備範囲(PLATEAU の地形がある範囲)の縁まで。緑 = 収まる';
    });
  }
  function pxp(m, X, Y) { return [(X / c - m.offC) / m.fx, ((rows * c - Y) / c - m.offR) / m.fx]; }
  function f1(v) { return v.toFixed(1); }
  function update() {
    var d = dirs(ang), nx = -d.uy, ny = d.ux;
    var P = [[lx + d.ux * LEN + nx * HALF, ly + d.uy * LEN + ny * HALF], [lx + d.ux * LEN - nx * HALF, ly + d.uy * LEN - ny * HALF],
             [lx - d.ux * LEN - nx * HALF, ly - d.uy * LEN - ny * HALF], [lx - d.ux * LEN + nx * HALF, ly - d.uy * LEN + ny * HALF]];
    D.maps.forEach(function (m) {
      $('strip' + m.id).setAttribute('points', P.map(function (p) { return pxp(m, p[0], p[1]).map(f1).join(','); }).join(' '));
      var a0 = pxp(m, lx - d.ux * LEN, ly - d.uy * LEN), a1 = pxp(m, lx + d.ux * LEN, ly + d.uy * LEN);
      var ax = $('axis' + m.id); ax.setAttribute('x1', f1(a0[0])); ax.setAttribute('y1', f1(a0[1])); ax.setAttribute('x2', f1(a1[0])); ax.setAttribute('y2', f1(a1[1]));
      var h = pxp(m, lx + d.ux * m.handleM, ly + d.uy * m.handleM), hc = $('handle' + m.id);
      hc.setAttribute('cx', f1(h[0])); hc.setAttribute('cy', f1(h[1]));
    });
    corners(d);
    var mt = metrics(ang);
    $('angTxt').textContent = ang.toFixed(1) + '°'; $('angNum').value = ang.toFixed(1); $('angRange').value = ang;
    var diff = ang - D.pca; $('kvDiff').textContent = (diff > 0 ? '+' : '') + diff.toFixed(1) + '°';
    $('kvInside').textContent = (mt.inside / 1000).toFixed(1) + ' km'; $('kvTotal').textContent = (mt.total / 1000).toFixed(1) + ' km';
    $('kvMean').textContent = Math.round(mt.mean) + ' m'; $('kvMax').textContent = Math.round(mt.max) + ' m';
    var at = '';
    [3, 6, 9, 12, 15].forEach(function (km) {
      var best = null;
      mt.pts.forEach(function (p) { if (p[0] > 0 && (!best || Math.abs(p[0] - km * 1000) < Math.abs(best[0] - km * 1000))) best = p; });
      var lat = best ? best[1] : 0;
      at += '<div>東 ' + km + ' km の本流<b>' + (lat >= 0 ? '北 ' : '南 ') + Math.round(Math.abs(lat)) + ' m</b></div>';
    });
    $('kvAt').innerHTML = at;
    drawProfile(mt);
  }
  function drawProfile(mt) {
    var NS = 'http://www.w3.org/2000/svg', svg = $('prof'), SX = 37.5, SY = 40, X0 = 70, Y0 = 150;
    svg.textContent = '';
    function e(n, at, t) { var x = document.createElementNS(NS, n); for (var k in at) x.setAttribute(k, at[k]); if (t) x.textContent = t; svg.appendChild(x); return x; }
    function px(km) { return X0 + (km + 4) * SX; } function py(km) { return Y0 - km * SY; }
    e('rect', { x: px(-4), y: py(HALF / 1000), width: px(20) - px(-4), height: 2 * HALF / 1000 * SY, fill: '#e6007e', 'fill-opacity': 0.08 });
    e('line', { x1: px(-4), x2: px(20), y1: py(0), y2: py(0), stroke: '#e6007e', 'stroke-width': 2, 'stroke-dasharray': '6 6' });
    [-HALF / 1000, HALF / 1000].forEach(function (v) { e('line', { x1: px(-4), x2: px(20), y1: py(v), y2: py(v), stroke: '#e6007e', 'stroke-width': 1.5 }); });
    e('text', { x: px(-4) + 4, y: py(HALF / 1000) - 5 }, '帯の北の縁(+1571 m)'); e('text', { x: px(-4) + 4, y: py(-HALF / 1000) + 14 }, '帯の南の縁(−1571 m)');
    e('text', { x: px(-4) + 4, y: py(0) - 5 }, '中心線'); 
    e('line', { x1: px(15), x2: px(15), y1: 20, y2: 280, stroke: '#888', 'stroke-dasharray': '4 4' }); e('text', { x: px(15) + 4, y: 34 }, '帯の東の端(15 km)');
    e('line', { x1: px(0), x2: px(0), y1: 20, y2: 280, stroke: '#888', 'stroke-dasharray': '4 4' }); e('text', { x: px(0) + 4, y: 34 }, '湖の重心');
    for (var k = -4; k <= 20; k += 2) { e('text', { x: px(k), y: 296, 'text-anchor': 'middle' }, (k > 0 ? '+' : '') + k + ' km'); }
    var seg = [], inside = true;
    function flush(col) { if (seg.length > 1) e('polyline', { points: seg.join(' '), fill: 'none', stroke: col, 'stroke-width': 3, 'stroke-linejoin': 'round' }); seg = []; }
    var ok = true;
    for (var i = 0; i < mt.pts.length; i += 2) {
      var p = mt.pts[i];
      if (p[0] < -4000 || p[0] > 20000 || Math.abs(p[1]) > 3000) { if (seg.length) flush(ok ? '#1f8a5b' : '#d6336c'); continue; }
      var good = p[2] <= mt.inside;
      if (good !== ok && seg.length) { var last = seg[seg.length - 1]; flush(ok ? '#1f8a5b' : '#d6336c'); seg = [last]; }
      ok = good; seg.push(f1(px(p[0] / 1000)) + ',' + f1(py(p[1] / 1000)));
    }
    flush(ok ? '#1f8a5b' : '#d6336c');
    e('text', { x: 6, y: 24 }, '北 +'); e('text', { x: 6, y: 286 }, '南 −');
  }
  function setAngle(v) { if (!isFinite(v)) return; ang = Math.min(160, Math.max(20, Math.round(v * 10) / 10)); update(); }
  $('angNum').addEventListener('change', function () { setAngle(parseFloat(this.value)); });
  $('angRange').addEventListener('input', function () { setAngle(parseFloat(this.value)); });
  document.querySelectorAll('.ctl button[data-d]').forEach(function (b) { b.addEventListener('click', function () { setAngle(ang + parseFloat(b.getAttribute('data-d'))); }); });
  $('bAdopt').textContent = '初期値 ' + D.adopted.toFixed(1) + '°'; $('bAdopt').onclick = function () { setAngle(D.adopted); };
  $('bPca').textContent = '湖の主軸 ' + D.pca.toFixed(1) + '°'; $('bPca').onclick = function () { setAngle(D.pca); };
  $('bCenter').textContent = '本流のずれが最小 ' + bestCenter.a.toFixed(1) + '°(平均 ' + Math.round(bestCenter.mean) + ' m)'; $('bCenter').onclick = function () { setAngle(bestCenter.a); };
  $('bLong').textContent = '本流が最長で入る ' + bestLong.a.toFixed(1) + '°(' + (bestLong.inside / 1000).toFixed(1) + ' km)'; $('bLong').onclick = function () { setAngle(bestLong.a); };
  $('copyBtn').onclick = function () {
    var t = ang.toFixed(1);
    function done(ok) { $('copyMsg').textContent = ok ? ' コピーしました: ' + t : ' (コピーできません。数値: ' + t + ')'; }
    if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(t).then(function () { done(true); }, function () { done(false); }); else done(false);
  };
  // ドラッグで回す(白丸)
  D.maps.forEach(function (m) {
    var h = $('handle' + m.id), svg = h.ownerSVGElement, drag = false;
    function pos(ev) {
      var pt = svg.createSVGPoint(); pt.x = ev.clientX; pt.y = ev.clientY;
      var q = pt.matrixTransform(svg.getScreenCTM().inverse());
      var X = (q.x * m.fx + m.offC) * c, Y = rows * c - (q.y * m.fx + m.offR) * c;
      var b = Math.atan2(X - lx, Y - ly) * 180 / Math.PI; if (b < 0) b += 360; if (b > 180) b -= 180;
      setAngle(b);
    }
    h.addEventListener('pointerdown', function (ev) { drag = true; h.setPointerCapture(ev.pointerId); ev.preventDefault(); });
    h.addEventListener('pointermove', function (ev) { if (drag) pos(ev); });
    h.addEventListener('pointerup', function () { drag = false; });
    h.addEventListener('pointercancel', function () { drag = false; });
  });
  function fromHash() { var mh = /[#&]a=([0-9.]+)/.exec(location.hash); var v = mh ? parseFloat(mh[1]) : NaN; if (isFinite(v)) setAngle(v); }
  window.addEventListener('hashchange', fromHash);
  setAngle(ang); fromHash();
})();
</script>
'''
html=f'''<!doctype html><meta charset="utf-8"><title>奥多摩 帯のサンプル(全体図と拡大図。ローカル)</title>
<style>body{{font:15px/1.7 "Noto Sans JP",system-ui,sans-serif;max-width:1080px;margin:24px auto;padding:0 16px;color:#222;background:#fafafa}}
h1{{font-size:20px}}h2{{font-size:17px;margin-top:30px}}.warn{{background:#fff3cd;border:1px solid #e0c36a;padding:8px 12px;border-radius:6px}}
table{{border-collapse:collapse;font-size:13.5px;display:block;overflow-x:auto}}td,th{{border:1px solid #bbb;padding:4px 9px;text-align:right}}td:first-child,th:first-child{{text-align:left}}
svg{{max-width:100%;height:auto;border:1px solid #888;background:#fff;display:block}}.key b{{padding:0 4px}}{EXTRA_CSS}</style>
<h1>奥多摩の帯のサンプル: 全体図と拡大図(谷に合わせる / 南北に固定)</h1>
<p class="warn">このファイルは PLATEAU の地形・水部から作った画像・数値を含みます。問い合わせ B の回答が来るまで、自宅の PC と Android の外へ出さないでください。</p>
<p class="key"><b style="color:#e6007e">桃色の実線</b>: 谷に合わせた帯(湖の重心を中心に、初期値 {bearing:.1f}°。湖の主軸は {PCA_BEARING:.1f}°)。<b style="color:#00a896">緑の線</b>: ダム直下から下流へ、最も低い所までの本流の経路(支流は含まない)。<b style="color:#0050ff">青の破線</b>: 南北に固定した帯。どちらも、奥多摩湖の重心を中心に、幅 3.14 km(弧 60°)× 長さ 30 km。
<b style="color:#d00000">赤枠</b>: 下の拡大図の元の区画(533950_00)。灰色の領域は、PLATEAU の整備範囲の外(町の外。データなし)。青 = 湖、水色 = 川。北が上。</p>
{CTL}
<h2>全体図(奥多摩町と周辺。13 区画。1 画素 = 20 m)</h2>
<svg viewBox="0 0 {wo} {ho}" width="{wo}" height="{ho}"><image href="data:image/png;base64,{png_o}" width="{wo}" height="{ho}"/>
{''.join(boxes)}{over}{lake_label}{bar}{handle('O')}<circle id="cSE" r="8" stroke="#000" stroke-width="2"/><circle id="cNE" r="8" stroke="#000" stroke-width="2"/><text x="{wo-70}" y="34" font-size="26" fill="#000" stroke="#fff" stroke-width="4" paint-order="stroke">N ↑</text></svg>
<h2>拡大図(奥多摩湖の周り。1 画素 = 10 m)</h2>
<svg viewBox="0 0 {wz} {hz}" width="{wz}" height="{hz}"><image href="data:image/png;base64,{png_z}" width="{wz}" height="{hz}"/>{zoom_over}{zbar}{handle('Z')}<text x="{wz-70}" y="34" font-size="26" fill="#000" stroke="#fff" stroke-width="4" paint-order="stroke">N ↑</text></svg>
<h2>帯の中の統計(高度 0 = 帯の中の最も下流の川の水面。湖の水位 {level:.0f} m)</h2>
<table><tr><th>帯</th><th>町の中の面積 km²(帯のうち)</th><th>湖 / 川</th><th>高度 0 の標高</th><th>地形の高さ(高度 0 から)m</th><th>切り抜き k=0</th><th>k=100</th><th>k=200</th><th>k=300</th><th>k=400</th></tr>{rowsh}</table>
<p>切り抜き: 地形の高さ h + k が、床の上がり c(x) = R − √(R² − x²)(R = 3000 m、帯の中心線から横に x)より低い所の割合(水以外の升)。k は、切り出すベースを、高度 0 より下げる量。</p>'''
data=dict(c=c,rows=rows,lx=lx,ly=ly,half=HALF,len=LEN,pca=PCA_BEARING,adopted=bearing,
          stem=[[int(round(x)),int(round(y))] for x,y in zip(pcx,pcy)],cornerAng0=CANG0,cornerStep=CSTEP,se=se_tab,ne=ne_tab,
          maps=[dict(id='O',fx=fo,offC=0,offR=0,handleM=12000.0),dict(id='Z',fx=1,offC=cc0,offR=rows-cr1,handleM=4500.0)])
html=html+JS.replace('__DATA__',json.dumps(data))
open(OUT+'strip_sample_okutama.html','w',encoding='utf-8').write(html)
print('保存 %d KB'%(len(html)//1024))
