#!/usr/bin/env python3
"""Generate the game's sound effects (WAV) into sounds/.

JP: ゲームの効果音を、numpy・scipy で合成して `sounds/*.wav` に書く(2026-12-05)。
外部の録音は使わない(ライセンスの確認が要らない。`SPECS/sound.md`)。
乱数は音の名前から決まる種を使うので、何度作っても同じバイト列になる。

- 22050 Hz・モノラル・16 bit。
- ループの音(LOOPS)は、長さちょうどで周期的になるように作る(雑音は FFT で
  周期的に整形し、音は長さに整数回だけ入る周波数を使い、パルスは長さを法として置く)。
  継ぎ目のつなぎは Godot 側で `loop_end` = 全長 にする(`scripts/sound_manager.gd`)。
- 外部の素材に差し替えるときは、同じ名前の WAV を `user://sounds/` に置く
  (ゲームがそちらを優先する。リポジトリには入れない)。

使い方:
    python3 tools/gen_sfx.py            全部を作り直す
    python3 tools/gen_sfx.py --check    作り直した結果がファイルと同じか、ループの継ぎ目が滑らかかを確かめる(書かない)
    python3 tools/gen_sfx.py --list     名前の一覧
"""
import argparse
import io
import sys
import wave
import zlib
from pathlib import Path

import numpy as np
from scipy import signal

SR = 22050
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "sounds"

# ---------------------------------------------------------------- 部品


def rng_for(name: str) -> np.random.Generator:
    """Return a generator seeded from the sound name.

    JP: 名前から種を決める(作り直しても同じ音になる)。
    """
    return np.random.default_rng(zlib.crc32(name.encode()))


def n_of(sec: float) -> int:
    return int(round(sec * SR))


def t_of(n: int) -> np.ndarray:
    return np.arange(n) / SR


def periodic_noise(rng, n: int, lo: float, hi: float, tilt: float = 0.0) -> np.ndarray:
    """Return band-limited noise that is exactly periodic over n samples.

    JP: 周期 n の帯域雑音。FFT の上で lo〜hi Hz だけを残す(端は滑らかに落とす)。
    tilt は 1 オクターブあたりの傾き(負で低音寄り。-3 でピンクに近い)。
    """
    spec = np.fft.rfft(rng.standard_normal(n))
    f = np.fft.rfftfreq(n, 1.0 / SR)
    gain = np.zeros_like(f)
    band = (f > 0)
    # JP: 帯域の端を、1/3 オクターブほどで滑らかに落とす(鳴き・リンギングを防ぐ)
    with np.errstate(divide="ignore", invalid="ignore"):
        low_edge = 1.0 / (1.0 + (lo / np.maximum(f, 1e-6)) ** 6)
        high_edge = 1.0 / (1.0 + (f / hi) ** 6)
        slope = np.where(band, (np.maximum(f, 1e-6) / max(lo, 1.0)) ** (tilt / 6.0206), 0.0)
    gain = np.where(band, low_edge * high_edge * slope, 0.0)
    x = np.fft.irfft(spec * gain, n)
    return x / (np.max(np.abs(x)) + 1e-12)


def periodic_tone(n: int, freq: float, harmonics=(1.0,), phase: float = 0.0) -> np.ndarray:
    """Return a tone whose frequency is snapped to fit n samples a whole number of times.

    JP: 長さ n にちょうど整数回入る周波数に丸めた音(倍音の強さの列つき)。
    """
    cycles = max(1, round(freq * n / SR))
    t = np.arange(n) / n
    x = np.zeros(n)
    for k, a in enumerate(harmonics, start=1):
        x += a * np.sin(2 * np.pi * cycles * k * t + phase * k)
    return x / (np.max(np.abs(x)) + 1e-12)


def lfo(n: int, cycles: int, depth: float) -> np.ndarray:
    """Return a periodic gain 1 ± depth with the given whole number of cycles.

    JP: 周期的な揺れ(整数回)。
    """
    return 1.0 + depth * np.sin(2 * np.pi * cycles * np.arange(n) / n)


def place_circular(out: np.ndarray, grain: np.ndarray, start: float, gain: float = 1.0) -> None:
    """Add grain at a (fractional) sample position, wrapping around the end.

    JP: 粒(短い音)を、末尾から先頭へ回り込ませて足す(ループの音のパルス用)。
    """
    n = len(out)
    s = int(np.floor(start))
    idx = (s + np.arange(len(grain))) % n
    np.add.at(out, idx, gain * grain)


def place(out: np.ndarray, grain: np.ndarray, start: int, gain: float = 1.0) -> None:
    """Add grain at a sample position, cutting what runs past the end.

    JP: 粒を足す(末尾で切る。単発の音用)。
    """
    end = min(len(out), start + len(grain))
    if start < end:
        out[start:end] += gain * grain[: end - start]


def bandpass(x: np.ndarray, lo: float, hi: float, order: int = 2) -> np.ndarray:
    sos = signal.butter(order, [lo, min(hi, SR / 2 * 0.95)], btype="band", fs=SR, output="sos")
    return signal.sosfilt(sos, x)


def lowpass(x: np.ndarray, hi: float, order: int = 2) -> np.ndarray:
    sos = signal.butter(order, min(hi, SR / 2 * 0.95), btype="low", fs=SR, output="sos")
    return signal.sosfilt(sos, x)


def highpass(x: np.ndarray, lo: float, order: int = 2) -> np.ndarray:
    sos = signal.butter(order, lo, btype="high", fs=SR, output="sos")
    return signal.sosfilt(sos, x)


def env_exp(n: int, tau: float, attack: float = 0.002) -> np.ndarray:
    """Return a fast-attack, exponential-decay envelope.

    JP: 立ち上がりが速く、指数で減る包絡(tau 秒で 1/e)。
    """
    t = t_of(n)
    a = np.clip(t / max(attack, 1e-4), 0.0, 1.0)
    return a * np.exp(-t / tau)


def fade(x: np.ndarray, fin: float = 0.003, fout: float = 0.02) -> np.ndarray:
    """Fade the ends of a one-shot sound to avoid clicks.

    JP: 単発の音の両端を短く絞る(プチ音の防止)。
    """
    y = x.copy()
    a, b = n_of(fin), n_of(fout)
    if a > 0:
        y[:a] *= np.linspace(0.0, 1.0, a)
    if b > 0:
        y[-b:] *= np.linspace(1.0, 0.0, b)
    return y


def norm(x: np.ndarray, peak: float = 0.9) -> np.ndarray:
    return x * (peak / (np.max(np.abs(x)) + 1e-12))


# ---------------------------------------------------------------- 粒(発射音など)


def shot(rng, caliber: str) -> np.ndarray:
    """Return one gunshot grain.

    JP: 1 発の音。破裂(短い高域の雑音)+ 胴鳴り(低域の雑音)+ 低い衝撃。
    caliber: "m61"(20 mm ガトリング。短く詰まった音)/ "20mm" / "7.7mm" / "ww1"。
    """
    spec = {
        "m61": (0.030, 0.012, 140.0, 0.5),
        "20mm": (0.110, 0.030, 90.0, 1.0),
        "7.7mm": (0.060, 0.015, 180.0, 0.6),
        "ww1": (0.080, 0.020, 150.0, 0.8),
    }[caliber]
    length, tau, thump_hz, body = spec
    n = n_of(length)
    crack = highpass(rng.standard_normal(n), 2000.0) * env_exp(n, 0.002, 0.0003)
    boom = lowpass(rng.standard_normal(n), 1500.0) * env_exp(n, tau, 0.0008)
    thump = np.sin(2 * np.pi * thump_hz * t_of(n)) * env_exp(n, tau * 1.5, 0.001)
    return 0.5 * crack + body * boom * 3.0 + 0.6 * thump


def tail(rng, sec: float, lo: float, hi: float, tau: float) -> np.ndarray:
    """Return a decaying reverb-like tail.

    JP: 余韻(撃ち終わり・爆発のあと)。帯域雑音を指数で減らす。
    """
    n = n_of(sec)
    return bandpass(rng.standard_normal(n), lo, hi) * env_exp(n, tau, 0.01)


# ---------------------------------------------------------------- ループの音


def jet(name: str, roar_hi: float, whine_hz: float, whine_amt: float, rumble: float) -> np.ndarray:
    """Return a jet engine loop.

    JP: ジェットのループ。轟音(帯域雑音)+ コンプレッサーのうなり(倍音つきの音)+ 低いうねり。
    ゲームはスロットルでピッチ(0.6〜1.5 倍)と音量を変える。
    """
    rng = rng_for(name)
    n = n_of(2.0)
    roar = periodic_noise(rng, n, 60.0, roar_hi, tilt=-3.0)
    hiss = periodic_noise(rng, n, 2500.0, 8000.0, tilt=-2.0)
    low = periodic_noise(rng, n, 25.0, 160.0)
    whine = periodic_tone(n, whine_hz, (1.0, 0.35, 0.15, 0.08)) * lfo(n, 3, 0.08)
    x = roar + 0.25 * hiss + rumble * low + whine_amt * whine
    return norm(x * lfo(n, 2, 0.05))


def afterburner(name: str) -> np.ndarray:
    """Return an afterburner loop (deep roar with crackle).

    JP: アフターバーナー。低い轟音 + パチパチ(ランダムな短いはじけ)。
    """
    rng = rng_for(name)
    n = n_of(2.0)
    x = periodic_noise(rng, n, 30.0, 700.0, tilt=-4.0)
    crack = np.zeros(n)
    for _ in range(220):
        g = highpass(rng.standard_normal(n_of(0.006)), 800.0) * env_exp(n_of(0.006), 0.0015, 0.0002)
        place_circular(crack, g, rng.uniform(0, n), rng.uniform(0.2, 1.0))
    return norm(x + 0.35 * crack / (np.max(np.abs(crack)) + 1e-12))


def piston(name: str, fire_hz: float, cylinders: int, jitter: float, roughness: float,
           pulse_lo: float, pulse_hi: float, prop_blades: int, prop_hz: float) -> np.ndarray:
    """Return a piston engine + propeller loop.

    JP: レシプロのループ。点火のパルス列(気筒ごとに強さを変え、cylinders 発で 1 巡)
    + 排気の雑音 + プロペラの羽根の通過音。jitter はパルスの時刻の揺れ(秒)、
    roughness は強さのばらつき。
    """
    rng = rng_for(name)
    n = n_of(2.0)
    count = max(cylinders, round(fire_hz * n / SR / cylinders) * cylinders)
    period = n / count
    strengths = 1.0 - roughness * rng.random(cylinders)
    x = np.zeros(n)
    plen = n_of(0.035)
    for i in range(count):
        g = bandpass(rng.standard_normal(plen), pulse_lo, pulse_hi) * env_exp(plen, 0.008, 0.0008)
        g += 0.8 * np.sin(2 * np.pi * pulse_lo * 1.2 * t_of(plen)) * env_exp(plen, 0.010, 0.001)
        start = i * period + rng.normal(0.0, jitter) * SR
        place_circular(x, g, start % n, strengths[i % cylinders])
    x /= np.max(np.abs(x)) + 1e-12
    exhaust = periodic_noise(rng, n, 80.0, 1200.0, tilt=-3.0)
    blade = periodic_tone(n, prop_hz * prop_blades, (1.0, 0.5, 0.3, 0.2, 0.1))
    return norm(x + 0.35 * exhaust + 0.3 * blade)


def turbine(name: str) -> np.ndarray:
    """Return a helicopter turboshaft loop (high whine + hiss).

    JP: ヘリのタービン。高いうなり + 吸気の雑音。
    """
    rng = rng_for(name)
    n = n_of(2.0)
    whine = periodic_tone(n, 2900.0, (1.0, 0.25)) * lfo(n, 4, 0.05)
    whine2 = periodic_tone(n, 6100.0) * 0.3
    hiss = periodic_noise(rng, n, 1500.0, 9000.0, tilt=-1.5)
    body = periodic_noise(rng, n, 100.0, 900.0, tilt=-3.0)
    return norm(0.5 * whine + whine2 + 0.6 * hiss + 0.5 * body)


def rotor(name: str) -> np.ndarray:
    """Return a rotor blade-slap loop (about 10.8 Hz = 324 rpm x 2 blades).

    JP: ロータのブレードスラップ(UH-1。324 rpm × 2 枚 ≒ 10.8 Hz の「パタパタ」)。
    """
    rng = rng_for(name)
    beats = 20
    n = int(round(beats * SR / 10.8))
    x = np.zeros(n)
    plen = n_of(0.07)
    for i in range(beats):
        g = bandpass(rng.standard_normal(plen), 70.0, 700.0) * env_exp(plen, 0.018, 0.002)
        g += 1.2 * np.sin(2 * np.pi * 75.0 * t_of(plen)) * env_exp(plen, 0.025, 0.002)
        place_circular(x, g, i * n / beats, 1.0 - 0.15 * rng.random())
    x /= np.max(np.abs(x)) + 1e-12
    swish = periodic_noise(rng, n, 150.0, 1500.0, tilt=-3.0) * lfo(n, beats, 0.6)
    return norm(x + 0.25 * swish)


def wind(name: str) -> np.ndarray:
    """Return a wind (airflow) loop.

    JP: 風切り。帯域雑音 + ゆっくりした強弱(周期的)。
    """
    rng = rng_for(name)
    n = n_of(3.0)
    a = periodic_noise(rng, n, 150.0, 2500.0, tilt=-2.0)
    b = periodic_noise(rng, n, 600.0, 5000.0, tilt=-1.0)
    return norm(a * lfo(n, 2, 0.15) + 0.4 * b * lfo(n, 3, 0.25))


def seeker_track(name: str) -> np.ndarray:
    """Return the missile seeker's searching growl.

    JP: ミサイルのシーカー(探索中)。低いうなり(400 Hz 前後を、細かく揺らす)。
    """
    rng = rng_for(name)
    n = n_of(1.0)
    tone = periodic_tone(n, 400.0, (1.0, 0.4, 0.2))
    am = lfo(n, 18, 0.5)
    grit = periodic_noise(rng, n, 300.0, 1200.0) * 0.15
    return norm(tone * am + grit, 0.7)


def seeker_lock(name: str) -> np.ndarray:
    """Return the missile seeker's lock tone (steady high tone).

    JP: ミサイルのシーカー(ロック)。高く澄んだ音。
    """
    n = n_of(1.0)
    return norm(periodic_tone(n, 1600.0, (1.0, 0.15)), 0.6)


def stall_horn(name: str) -> np.ndarray:
    """Return the stall warning horn loop (on 0.25 s / off 0.25 s).

    JP: 失速警報のホーン(F-16・F-4EJ)。0.25 秒鳴って 0.25 秒休む。
    """
    n = n_of(0.5)
    tone = periodic_tone(n, 520.0, (1.0, 0.6, 0.4, 0.3, 0.2))
    gate = np.zeros(n)
    on = n // 2
    ramp = n_of(0.01)
    gate[:on] = 1.0
    gate[:ramp] = np.linspace(0.0, 1.0, ramp)
    gate[on - ramp:on] = np.linspace(1.0, 0.0, ramp)
    return norm(tone * gate, 0.7)


def gun_loop(name: str, caliber_rates) -> np.ndarray:
    """Return a gun firing loop from (caliber, shots per second, jitter s, gain) entries.

    JP: 機銃の連射のループ。口径ごとの発射レートでパルスを並べる。
    """
    rng = rng_for(name)
    n = n_of(1.0)
    x = np.zeros(n)
    for caliber, rate, jitter, gain in caliber_rates:
        count = max(1, round(rate * n / SR))
        for i in range(count):
            start = i * n / count + rng.normal(0.0, jitter) * SR
            place_circular(x, shot(rng, caliber), start % n, gain * (1.0 - 0.15 * rng.random()))
    return norm(x)


# ---------------------------------------------------------------- 単発の音


def gun_start(name: str, caliber: str, rate: float, motor: bool) -> np.ndarray:
    """Return the start of a gun burst (motor spin-up for the M61).

    JP: 撃ち始め(0.3 秒)。M61 はモーターの立ち上がりと、発射レートの上昇。
    """
    rng = rng_for(name)
    n = n_of(0.3)
    x = np.zeros(n)
    t = 0.0
    while t < 0.3:
        r = rate * (min(1.0, 0.3 + t / 0.25) if motor else 1.0)
        place(x, shot(rng, caliber), n_of(t))
        t += 1.0 / r
    if motor:
        f = np.linspace(300.0, 900.0, n)
        whine = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.linspace(0.2, 0.5, n)
        x = x / (np.max(np.abs(x)) + 1e-12) + whine
    return norm(fade(x, 0.001, 0.003))


def gun_end(name: str, caliber: str, motor: bool) -> np.ndarray:
    """Return the end of a gun burst (echo tail, motor spin-down).

    JP: 撃ち終わり(0.8 秒)。最後の 1 発 + 余韻。M61 はモーターの減速。
    """
    rng = rng_for(name)
    n = n_of(0.8)
    x = np.zeros(n)
    place(x, shot(rng, caliber), 0)
    place(x, tail(rng, 0.7, 150.0, 2500.0, 0.18), n_of(0.02), 0.5)
    if motor:
        f = np.linspace(900.0, 200.0, n)
        x += np.sin(2 * np.pi * np.cumsum(f) / SR) * np.linspace(0.4, 0.0, n)
    return norm(fade(x, 0.001, 0.05))


def missile_launch(name: str) -> np.ndarray:
    """Return a missile launch (ignition thump + receding rocket roar).

    JP: ミサイルの発射。点火の衝撃 + 遠ざかるロケットの轟音(高域が先に落ちる)。
    """
    rng = rng_for(name)
    n = n_of(1.8)
    roar = rng.standard_normal(n)
    # JP: 時間とともに、明るさ(低域通過の上限)を下げる。ブロックごとに切り替える
    out = np.zeros(n)
    block = n_of(0.05)
    zi = None
    for i in range(0, n, block):
        hi = 6000.0 * np.exp(-i / SR / 0.6) + 400.0
        sos = signal.butter(2, hi, btype="low", fs=SR, output="sos")
        if zi is None:
            zi = signal.sosfilt_zi(sos) * 0.0
        out[i:i + block], zi = signal.sosfilt(sos, roar[i:i + block], zi=zi)
    out *= env_exp(n, 0.7, 0.03)
    thump = lowpass(rng.standard_normal(n_of(0.2)), 300.0) * env_exp(n_of(0.2), 0.05, 0.002)
    place(out, thump, 0, 4.0)
    return norm(fade(out, 0.001, 0.1))


def explosion(name: str, sec: float, tau: float, lo_hi: float) -> np.ndarray:
    """Return an explosion (crack + low rumble + debris).

    JP: 爆発。最初の破裂 + 低い轟き + 散らばる破片の小さな音。
    """
    rng = rng_for(name)
    n = n_of(sec)
    rumble = lowpass(rng.standard_normal(n), lo_hi, order=4) * env_exp(n, tau, 0.005)
    crack = highpass(rng.standard_normal(n_of(0.05)), 1000.0) * env_exp(n_of(0.05), 0.01, 0.0005)
    x = rumble * 3.0
    place(x, crack, 0, 0.8)
    for _ in range(int(sec * 25)):
        g = bandpass(rng.standard_normal(n_of(0.02)), 1500.0, 6000.0) * env_exp(n_of(0.02), 0.004)
        place(x, g, int(rng.uniform(0.05, sec * 0.6) * SR), rng.uniform(0.05, 0.25))
    return norm(fade(x, 0.001, 0.2))


def ring_pass(name: str) -> np.ndarray:
    """Return the air-race ring chime (two rising notes).

    JP: エアレースのリング通過。上がる 2 音のチャイム(2026-12-05 user 指示で 1 オクターブ下げた: 440 → 660 Hz)。
    """
    n = n_of(0.45)
    x = np.zeros(n)
    for start, f in ((0.0, 440.0), (0.12, 660.0)):
        m = n - n_of(start)
        t = t_of(m)
        g = (np.sin(2 * np.pi * f * t) + 0.3 * np.sin(2 * np.pi * 2 * f * t)) * env_exp(m, 0.12, 0.003)
        place(x, g, n_of(start))
    return norm(fade(x), 0.7)


def ui_click(name: str) -> np.ndarray:
    """Return a short UI click.

    JP: UI のクリック(短い)。
    """
    rng = rng_for(name)
    n = n_of(0.03)
    x = bandpass(rng.standard_normal(n), 2000.0, 6000.0) * env_exp(n, 0.004, 0.0003)
    x += 0.5 * np.sin(2 * np.pi * 1800.0 * t_of(n)) * env_exp(n, 0.006, 0.0003)
    return norm(fade(x, 0.0005, 0.005), 0.6)


def ui_deny(name: str) -> np.ndarray:
    """Return the "refused" buzz (two low beeps).

    JP: 操作を断る音(低いブザー 2 回)。
    """
    n = n_of(0.32)
    x = np.zeros(n)
    for start in (0.0, 0.17):
        m = n_of(0.12)
        t = t_of(m)
        g = np.sign(np.sin(2 * np.pi * 220.0 * t)) * 0.5 + np.sin(2 * np.pi * 330.0 * t) * 0.3
        g = lowpass(g, 2500.0)
        g[: n_of(0.005)] *= np.linspace(0, 1, n_of(0.005))
        g[-n_of(0.01):] *= np.linspace(1, 0, n_of(0.01))
        place(x, g, n_of(start))
    return norm(x, 0.6)


def gear_move(name: str) -> np.ndarray:
    """Return the landing gear moving (hydraulic whine, then a clunk).

    JP: 脚の出し入れ。油圧のうなり(約 2 秒)+ 最後に固定される「ガチャン」。
    """
    rng = rng_for(name)
    n = n_of(2.6)
    whine_n = n_of(2.2)
    f = 420.0 + 40.0 * np.sin(np.linspace(0, np.pi, whine_n))
    whine = np.sin(2 * np.pi * np.cumsum(f) / SR) * 0.3
    whine += bandpass(rng.standard_normal(whine_n), 200.0, 1200.0) * 0.5
    whine *= np.minimum(1.0, np.minimum(t_of(whine_n) / 0.15, (2.2 - t_of(whine_n)) / 0.2))
    x = np.zeros(n)
    place(x, whine, 0)
    clunk = lowpass(rng.standard_normal(n_of(0.25)), 900.0) * env_exp(n_of(0.25), 0.04, 0.001)
    clunk += np.sin(2 * np.pi * 110.0 * t_of(n_of(0.25))) * env_exp(n_of(0.25), 0.05, 0.001)
    place(x, clunk, n_of(2.15), 2.5)
    return norm(fade(x, 0.01, 0.05))


def touchdown(name: str) -> np.ndarray:
    """Return a tyre touchdown (thump + short squeal).

    JP: タイヤの接地。「ドン」+ 短いキュッという鳴き。
    """
    rng = rng_for(name)
    n = n_of(0.6)
    thump = lowpass(rng.standard_normal(n), 250.0) * env_exp(n, 0.06, 0.002) * 3.0
    m = n_of(0.35)
    squeal = bandpass(rng.standard_normal(m), 1200.0, 2600.0, order=4)
    squeal += 0.6 * np.sin(2 * np.pi * np.cumsum(np.linspace(1900.0, 1500.0, m)) / SR)
    squeal *= env_exp(m, 0.12, 0.01)
    x = thump
    place(x, squeal, n_of(0.01), 0.7)
    return norm(fade(x, 0.001, 0.05))


def skid_touch(name: str) -> np.ndarray:
    """Return a helicopter skid touching down (metal thump + scrape).

    JP: ヘリのスキッドの接地。金属の「ガン」+ 短いこすれ。
    """
    rng = rng_for(name)
    n = n_of(0.5)
    thump = lowpass(rng.standard_normal(n), 300.0) * env_exp(n, 0.05, 0.002) * 2.5
    ring = (np.sin(2 * np.pi * 640.0 * t_of(n)) + 0.6 * np.sin(2 * np.pi * 1530.0 * t_of(n))) * env_exp(n, 0.08)
    scrape = bandpass(rng.standard_normal(n), 2000.0, 7000.0) * env_exp(n, 0.1, 0.02) * 0.4
    return norm(fade(thump + 0.4 * ring + scrape, 0.001, 0.05))


def crash(name: str) -> np.ndarray:
    """Return a crash (heavy impact + metal clatter + fire rumble).

    JP: 墜落。重い衝撃 + 金属が散らばる音 + 燃える低い轟き。
    """
    rng = rng_for(name)
    n = n_of(2.5)
    impact = lowpass(rng.standard_normal(n), 400.0, order=4) * env_exp(n, 0.35, 0.002) * 3.0
    x = impact
    for _ in range(60):
        m = n_of(0.08)
        f = rng.uniform(500.0, 3000.0)
        g = (np.sin(2 * np.pi * f * t_of(m)) + 0.5 * np.sin(2 * np.pi * f * 2.76 * t_of(m))) * env_exp(m, 0.02)
        place(x, g, int(rng.uniform(0.0, 1.4) * SR), rng.uniform(0.05, 0.35))
    x += tail(rng, 2.5, 40.0, 500.0, 0.9) * 0.8
    return norm(fade(x, 0.001, 0.3))


# ---------------------------------------------------------------- 一覧

# JP: ループの音(Godot 側で loop_end = 全長 にする)。名前 → 作る関数
LOOPS = {
    "jet_f16": lambda n: jet(n, 2200.0, 1250.0, 0.30, 0.25),
    "jet_f4ej": lambda n: jet(n, 1500.0, 820.0, 0.22, 0.55),
    "afterburner": afterburner,
    "radial_a6m": lambda n: piston(n, 70.0, 14, 0.0004, 0.25, 90.0, 900.0, 3, 25.0),
    "v8_spad13": lambda n: piston(n, 60.0, 8, 0.0025, 0.45, 70.0, 700.0, 2, 30.0),
    "turbine_uh1j": turbine,
    "rotor_uh1j": rotor,
    "wind": wind,
    "seeker_track": seeker_track,
    "seeker_lock": seeker_lock,
    "stall_horn": stall_horn,
    "gun_m61_loop": lambda n: gun_loop(n, [("m61", 100.0, 0.0, 1.0)]),
    "gun_a6m_loop": lambda n: gun_loop(n, [("20mm", 16.0, 0.004, 1.0), ("7.7mm", 30.0, 0.003, 0.5)]),
    "gun_ww1_loop": lambda n: gun_loop(n, [("ww1", 14.0, 0.012, 1.0)]),
}

# JP: 単発の音
ONESHOTS = {
    "gun_m61_start": lambda n: gun_start(n, "m61", 100.0, True),
    "gun_m61_end": lambda n: gun_end(n, "m61", True),
    "gun_a6m_start": lambda n: gun_start(n, "20mm", 16.0, False),
    "gun_a6m_end": lambda n: gun_end(n, "20mm", False),
    "gun_ww1_start": lambda n: gun_start(n, "ww1", 14.0, False),
    "gun_ww1_end": lambda n: gun_end(n, "ww1", False),
    "missile_launch": missile_launch,
    "explosion_small": lambda n: explosion(n, 1.2, 0.25, 900.0),
    "explosion_large": lambda n: explosion(n, 2.8, 0.7, 500.0),
    "ring_pass": ring_pass,
    "ui_click": ui_click,
    "ui_deny": ui_deny,
    "gear_move": gear_move,
    "touchdown": touchdown,
    "skid_touch": skid_touch,
    "crash": crash,
}


def render(name: str) -> np.ndarray:
    fn = LOOPS.get(name) or ONESHOTS[name]
    x = fn(name)
    return np.clip(x, -1.0, 1.0)


def to_wav_bytes(x: np.ndarray) -> bytes:
    pcm = np.round(x * 32767.0).astype("<i2").tobytes()
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm)
    return buf.getvalue()


def seam_ok(x: np.ndarray) -> bool:
    """Return whether the loop's end-to-start step is no larger than its usual steps.

    JP: ループの継ぎ目(末尾 → 先頭)の段差が、ふだんの隣り合う差の範囲に収まるか。
    """
    d = np.abs(np.diff(x))
    jump = abs(x[0] - x[-1])
    return jump <= np.percentile(d, 99.9) + 1e-3


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--check", action="store_true", help="作り直してファイルと比べ、ループの継ぎ目を確かめる(書かない)")
    ap.add_argument("--list", action="store_true", help="名前の一覧")
    args = ap.parse_args()
    names = list(LOOPS) + list(ONESHOTS)
    if args.list:
        for name in names:
            print(name, "(loop)" if name in LOOPS else "")
        return 0
    bad = 0
    total = 0
    if not args.check:
        OUT.mkdir(exist_ok=True)
    for name in names:
        x = render(name)
        data = to_wav_bytes(x)
        total += len(data)
        path = OUT / f"{name}.wav"
        if args.check:
            if not path.exists() or path.read_bytes() != data:
                print(f"NG {name}: ファイルが無いか、作り直した結果と違う")
                bad += 1
            if name in LOOPS and not seam_ok(x):
                print(f"NG {name}: ループの継ぎ目に段差がある")
                bad += 1
        else:
            path.write_bytes(data)
    print(f"{len(names)} 件、計 {total / 1e6:.2f} MB" + ("" if not args.check else f"、NG {bad} 件"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
