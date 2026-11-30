#!/usr/bin/env python3
"""Bakes Iso Snake's sounds (WP6.10) from the original's Web Audio recipes (ISOSnake/index.html).

The HTML5 game synthesises everything live with Web Audio; Godot has no such graph, and doing it
sample by sample in GDScript costs too much, so the same recipes are rendered once here:
  project/pastimes/iso_snake/sounds/{munch,door_open,door_close,death}.wav  (sfx gain 2.13, clipped
      at full scale as the browser's output is)
  project/pastimes/iso_snake/sounds/music.ogg  (music gain 0.4; bars 0-14, looping from bar 7: from
      there the tune repeats every 8 bars; iso_snake.gd's MUSIC_LOOP_S is that point)

  python3 frontend/godot/tools/bake_iso_snake_audio.py      (needs numpy, scipy, ffmpeg)

Filters follow the Web Audio spec's biquads (lowpass/highpass Q in dB, bandpass Q plain); noise is
seeded, so a bake is reproducible.
"""
import os
import subprocess
import sys
import tempfile
import wave

import numpy as np
from scipy.signal import lfilter

SR = 44100
RNG = np.random.default_rng(20261130)
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "project", "pastimes", "iso_snake", "sounds")


class Param:
    """An AudioParam: setValueAtTime / linearRamp / exponentialRamp, sampled over [t0, t1)."""

    def __init__(self, value):
        self.events = []  # (kind, value, time)
        self.default = value

    def set(self, v, t):
        self.events.append(("set", v, t))
        return self

    def lin(self, v, t):
        self.events.append(("lin", v, t))
        return self

    def exp(self, v, t):
        self.events.append(("exp", v, t))
        return self

    def sample(self, times):
        out = np.full(times.shape, float(self.default))
        prev_v, prev_t = float(self.default), 0.0
        events = sorted(self.events, key=lambda e: e[2])
        for kind, v, t in events:
            if kind == "set":
                out[times >= t] = v
            else:
                seg = (times >= prev_t) & (times < t)
                frac = np.clip((times[seg] - prev_t) / max(t - prev_t, 1e-9), 0.0, 1.0)
                if kind == "lin":
                    out[seg] = prev_v + (v - prev_v) * frac
                else:
                    a = max(prev_v, 1e-6)
                    out[seg] = a * (v / a) ** frac
                out[times >= t] = v
            prev_v, prev_t = v, t
        return out


def biquad(signal, times, kind, freq, q):
    """A Web Audio BiquadFilter with a (possibly moving) frequency, coefficients per 32 samples."""
    f = freq.sample(times) if isinstance(freq, Param) else np.full(times.shape, float(freq))
    out = np.zeros_like(signal)
    zi = np.zeros(2)
    block = 32
    for i in range(0, len(signal), block):
        w0 = 2 * np.pi * min(f[i], SR * 0.49) / SR
        cos, sin = np.cos(w0), np.sin(w0)
        if kind == "bandpass":
            alpha = sin / (2 * q)
            b = [alpha, 0.0, -alpha]
        else:
            alpha = sin / (2 * 10 ** (q / 20))
            if kind == "lowpass":
                b = [(1 - cos) / 2, 1 - cos, (1 - cos) / 2]
            else:
                b = [(1 + cos) / 2, -(1 + cos), (1 + cos) / 2]
        a = [1 + alpha, -2 * cos, 1 - alpha]
        b = np.array(b) / a[0]
        a = np.array(a) / a[0]
        out[i:i + block], zi = lfilter(b, a, signal[i:i + block], zi=zi)
    return out


class Mix:
    def __init__(self, seconds):
        self.buf = np.zeros(int(seconds * SR) + 1)

    def add(self, start, samples):
        i = int(round(start * SR))
        j = min(len(self.buf), i + len(samples))
        if j > i:
            self.buf[i:j] += samples[: j - i]


def window(start, dur):
    n = int(dur * SR) + 1
    return start + np.arange(n) / SR


def noise(mix, start, dur, kind, freq, q, gain_param):
    t = window(start, dur)
    sig = RNG.uniform(-1.0, 1.0, len(t))
    sig = biquad(sig, t, kind, freq, q)
    mix.add(start, sig * gain_param.sample(t))


def osc(mix, start, stop, wave_kind, freq, gain_param, filt=None):
    t = window(start, stop - start)
    f = freq.sample(t) if isinstance(freq, Param) else np.full(t.shape, float(freq))
    phase = np.cumsum(f) / SR
    if wave_kind == "sine":
        sig = np.sin(2 * np.pi * phase)
    else:  # sawtooth, with polyBLEP so the low notes don't alias
        p = phase % 1.0
        sig = 2.0 * p - 1.0
        dt = f / SR
        lo = p < dt
        x = p[lo] / dt[lo]
        sig[lo] -= x + x - x * x - 1.0
        hi = p > 1.0 - dt
        x = (p[hi] - 1.0) / dt[hi]
        sig[hi] -= x * x + x + x + 1.0
    if filt:
        sig = biquad(sig, t, *filt)
    mix.add(start, sig * gain_param.sample(t))


# ------------------------------------------------------------------ sound effects (index.html 92-192)

def play_noise(mix, dur, freq, q=4, gain=0.3, kind="bandpass", at=0.0):
    g = Param(1).set(0, at).lin(gain, at + 0.01).exp(0.001, at + dur)
    noise(mix, at, dur, kind, freq, q, g)


def play_sine(mix, f0, f1, dur, gain=0.4, at=0.0):
    g = Param(1).set(0, at).lin(gain, at + 0.02).exp(0.001, at + dur)
    osc(mix, at, at + dur + 0.05, "sine", Param(f0).set(f0, at).exp(max(f1, 1), at + dur), g)


def play_crack(mix, dur=0.08, freq=1200, q=3, gain=0.25, at=0.0):
    g = Param(1).set(0, at).lin(gain, at + 0.005).exp(0.001, at + dur)
    noise(mix, at, dur, "bandpass", freq, q, g)


def munch():
    m = Mix(0.2)
    f = Param(200).set(200, 0).exp(80, 0.1)
    g = Param(1).set(0, 0).lin(1.4, 0.008).exp(0.001, 0.12)
    noise(m, 0, 0.1, "bandpass", f, 5, g)
    return m


def door_open():
    m = Mix(2.1)
    f = Param(80).set(80, 0).exp(300, 1.8)
    g = Param(1).set(0, 0).lin(1.05, 0.06).exp(0.001, 2.0)
    noise(m, 0, 2.0, "bandpass", f, 2, g)
    play_noise(m, 1.8, 80, q=2, gain=0.15, kind="lowpass", at=0)
    play_crack(m, dur=0.12, freq=1000, q=4, gain=0.35, at=0.03)
    return m


def death():
    m = Mix(0.9)
    g = Param(1).set(0, 0).lin(0.2, 0.02).exp(0.001, 0.8)
    osc(m, 0, 0.85, "saw", Param(150).set(150, 0).exp(20, 0.7), g, filt=("lowpass", 400, 1))
    play_noise(m, 0.7, 150, q=2, gain=0.15, kind="lowpass", at=0)
    play_crack(m, dur=0.12, freq=900, q=3, gain=0.175, at=0.03)
    return m


def door_close():
    m = Mix(0.5)
    play_sine(m, 55, 25, 0.25, gain=0.5, at=0)
    play_noise(m, 0.15, 70, q=3, gain=0.25, kind="lowpass", at=0)
    play_crack(m, dur=0.1, freq=1400, q=4, gain=0.5, at=0.01)
    play_crack(m, dur=0.08, freq=2200, q=3, gain=0.3, at=0.04)
    play_sine(m, 40, 20, 0.3, gain=0.2, at=0.12)
    play_crack(m, dur=0.08, freq=900, q=3, gain=0.25, at=0.14)
    return m


# ------------------------------------------------------------------ music (index.html 194-310)

BPM = 110
BEAT = 60 / BPM
SIXTEENTH = BEAT / 4
BAR = BEAT * 4


def synth_pattern(bar):
    if bar < 3:
        return [110, 110, 130.81, 130.81]
    off = (bar - 3) % 8
    if off < 2:
        return [82.41, 82.41, 98, 98]
    if off < 4:
        return [110, 110, 130.81, 130.81]
    if off < 6:
        return [146.83, 146.83, 174.61, 174.61]
    return [110, 110, 130.81, 130.81]


def schedule_bar(m, bar, t):
    pat = synth_pattern(bar)
    for i in range(16):
        nt = t + i * SIXTEENTH
        f = Param(300).set(300, nt).lin(800, nt + SIXTEENTH * 0.9)
        g = Param(1).set(0, nt).lin(0.045, nt + 0.05).exp(0.01, nt + SIXTEENTH * 0.95)
        osc(m, nt, nt + SIXTEENTH, "saw", pat[i % 4], g, filt=("lowpass", f, 1))
    if bar < 3:
        return
    for at, gain, end in ((t, 0.675, 0.15), (t + BEAT * 2.5, 0.525, 0.12)):  # kicks
        drop = 0.12 if at == t else 0.1
        osc(m, at, at + end + 0.05, "sine", Param(120).set(120, at).exp(40, at + drop),
            Param(1).set(gain, at).exp(0.001, at + end))
    for at in (t + BEAT, t + BEAT * 3):  # snares
        noise(m, at, 0.15, "bandpass", 1800, 1.5, Param(1).set(0.75, at).exp(0.001, at + 0.15))
    hh = t + BEAT * 3.5
    for i in range(8):  # hi-hat sizzle, 64ths
        ht = hh + i * BEAT / 16
        noise(m, ht, 0.06, "highpass", 6000, 1, Param(1).set(0, ht).lin(0.07, ht + 0.005).exp(0.001, ht + 0.06))
    if bar < 7:
        return
    eighth = BEAT / 2
    off = (bar - 7) % 4
    levels = {"mid": [440, 523.25, 659.25], "high": [523.25, 659.25, 783.99], "low": [349.23, 440, 523.25]}
    n0, n1, n2 = levels["mid" if off in (0, 2) else "low" if off == 1 else "high"]
    for i, note in enumerate([n0, n1, n2, n1, n2, n1, n0, n1]):
        nt = t + i * eighth
        osc(m, nt, nt + eighth, "sine", note, Param(1).set(0, nt).lin(0.09, nt + 0.008).exp(0.005, nt + eighth * 0.9))
        osc(m, nt, nt + eighth, "sine", note * 3, Param(1).set(0, nt).lin(0.03, nt + 0.008).exp(0.001, nt + eighth * 0.7))


def music():
    # Bars 0-15 rendered; the file is bars 0-14 with bar 15's opening (bar 7's notes plus bar 14's
    # tails) over bar 7's, so the jump from the end back to bar 7 is seamless.
    m = Mix(16 * BAR + 0.5)
    for bar in range(16):
        schedule_bar(m, bar, bar * BAR)
    buf = m.buf * 0.4  # musicGain
    loop_at = int(round(7 * BAR * SR))
    end = int(round(15 * BAR * SR))
    tail = int(0.5 * SR)
    out = buf[:end].copy()
    out[loop_at:loop_at + tail] = buf[end:end + tail]
    return out, 7 * BAR


def write_wav(path, samples):
    data = (np.clip(samples, -1.0, 1.0) * 32767).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(data.tobytes())


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, make in (("munch", munch), ("door_open", door_open), ("door_close", door_close), ("death", death)):
        buf = make().buf * 2.13  # sfxGain
        write_wav(os.path.join(OUT, name + ".wav"), buf)
        print(f"{name}: {len(buf) / SR:.2f} s, peak {np.abs(buf).max():.2f}")
    samples, loop_s = music()
    with tempfile.TemporaryDirectory() as tmp:
        wav = os.path.join(tmp, "music.wav")
        write_wav(wav, samples)
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", wav, "-c:a", "libvorbis", "-q:a", "5",
                        os.path.join(OUT, "music.ogg")], check=True)
    print(f"music: {len(samples) / SR:.2f} s, loops from {loop_s:.4f} s, peak {np.abs(samples).max():.2f}")


if __name__ == "__main__":
    sys.exit(main())
