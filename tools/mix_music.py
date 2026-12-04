#!/usr/bin/env python3
"""Beat-matched DJ mix of the soundtrack into one seamless loop.

    pip install librosa                   # beat tracking (offline tool only)
    python3 tools/mix_music.py            # writes assets/music/soundtrack.ogg + .json
    python3 tools/mix_music.py --check    # also re-tracks every transition to verify it

Reads assets_src/music/super_ciws_music_{1,2,3}.mp3 (the masters, kept untouched) and
plays them 1 -> 2 -> 3 -> 1 like a DJ on two turntables:

  * every beat of every track is tracked (librosa's dynamic-programming tracker). The
    tracks are not metronomic: each one creeps from ~147 up to ~149.7 BPM and some slow
    at the very end, so around each transition a smooth tempo curve (beat time as a
    quadratic in beat number, outlier beats rejected) is fitted to the tracked beats;
  * bar lines are found where the harmony changes and the low end hits hardest;
  * a transition starts on a bar line of the outgoing track, ending before its hard ending
    while its beats are still steady, and the incoming track enters on its own bar line;
  * over the XFADE_BEATS of the transition the mix tempo glides (smoothstep) from the
    outgoing track's tempo curve to the incoming one's. Both tracks are resampled to
    follow it, like a turntable's pitch fader: speed and pitch shift together, gradually,
    and the two kick drums stay locked beat for beat the whole way;
  * the volumes cross over with an equal-power curve.

Outside the transitions every track plays untouched at its own speed. The last
transition (3 -> 1) lands back inside track 1 exactly where the file loops to
(loop_offset in the .json), so the soundtrack loops forever with no seam while a fresh
start still begins on track 1's real intro.
"""
import json
import subprocess
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets_src/music"
OUT = ROOT / "assets/music"
TRACKS = [SRC / f"super_ciws_music_{i}.mp3" for i in (1, 2, 3)]

SR = 48000                 # mix rate (the masters' own rate)
XFADE_BEATS = 32           # 8 bars, ~13 s
END_GUARD_BEATS = 4        # the transition finishes at least a bar before the hard ending
FIT_PAD = 16               # beats either side of a transition used for its tempo curve
STEADY_MS = 8.0            # a transition's beats must sit this close to their curve (rms)
MAX_OUTLIERS = 2           # ... with at most this many misplaced beats
ANALYSIS_SR = 22050
HOP = 128                  # 5.8 ms analysis hop
OGG_QUALITY = "3"          # libvorbis -q (about 112 kbps stereo)


# --- audio i/o ---------------------------------------------------------------
def duration(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration",
                          "-of", "csv=p=0", str(path)], capture_output=True, text=True, check=True)
    return float(out.stdout.strip())


_full = {}


def decode(path, start, length, sr=SR, mono=False):
    """float32 samples of [start, start + length) seconds, zeros outside the file. Mix-rate
    stereo comes from one full decode per track, sliced, so every cut into a track is
    sample-exact against every other (separate ffmpeg seeks into an MP3 can land a few
    samples apart and click at the joins)."""
    if sr == SR and not mono:
        if path not in _full:
            _full[path] = _decode(path, 0.0, duration(path) + 1.0, SR, False)
        x = _full[path]
        i0 = int(round(start * SR))
        i1 = i0 + int(round(length * SR))
        out = np.zeros((max(i1 - i0, 0), 2), np.float32)
        a, b = max(i0, 0), min(i1, len(x))
        if b > a:
            out[a - i0:b - i0] = x[a:b]
        return out
    return _decode(path, start, length, sr, mono)


def _decode(path, start, length, sr, mono):
    pad = 0
    if start < 0:
        pad = int(round(-start * sr))
        length += start
        start = 0.0
    cmd = ["ffmpeg", "-v", "error", "-ss", f"{start:.6f}", "-t", f"{max(length, 0):.6f}",
           "-i", str(path), "-f", "f32le", "-ac", "1" if mono else "2", "-ar", str(sr), "-"]
    raw = subprocess.run(cmd, capture_output=True, check=True).stdout
    ch = 1 if mono else 2
    x = np.frombuffer(raw, np.float32).reshape(-1, ch)
    if pad:
        x = np.concatenate([np.zeros((pad, ch), np.float32), x])
    return x


def write_wav(path, x):
    pcm = (np.clip(x, -1, 1) * 32767).astype("<i2")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "s16le", "-ac", "2", "-ar", str(SR), "-i", "-", str(path)],
                   input=pcm.tobytes(), check=True)


# --- analysis ----------------------------------------------------------------
def track_beats(y, bpm=None):
    import librosa
    oenv = librosa.onset.onset_strength(y=y, sr=ANALYSIS_SR, hop_length=HOP, aggregate=np.median)
    _, beats = librosa.beat.beat_track(onset_envelope=oenv, sr=ANALYSIS_SR, hop_length=HOP,
                                       start_bpm=148, bpm=bpm, tightness=400, units="time")
    return np.asarray(beats)


def bar_features(y, beats):
    """Per beat: harmonic change from the previous beat and low-end onset strength."""
    import librosa
    chroma = librosa.feature.chroma_stft(y=y, sr=ANALYSIS_SR, hop_length=HOP * 4)
    low = librosa.onset.onset_strength(y=y, sr=ANALYSIS_SR, hop_length=HOP, fmax=160, n_mels=32)
    cf = librosa.time_to_frames(beats, sr=ANALYSIS_SR, hop_length=HOP * 4)
    sync = librosa.util.sync(chroma, np.clip(cf, 0, chroma.shape[1] - 1), aggregate=np.mean)
    change = np.zeros(len(beats))
    k = min(len(beats), sync.shape[1] - 1)
    change[1:k] = np.abs(np.diff(sync[:, 1:k + 1], axis=1)).sum(0)[:k - 1]
    lf = librosa.time_to_frames(beats, sr=ANALYSIS_SR, hop_length=HOP)
    hit = np.array([low[max(f - 2, 0):f + 3].max() if f < len(low) else 0.0 for f in lf])
    return change / (change.mean() + 1e-9) + 0.5 * hit / (hit.mean() + 1e-9)


class Curve:
    """Beat time as a smooth function of beat number, fitted to tracked beats k0..k1."""

    def __init__(self, beats, k0, k1, degree=2):
        k0, k1 = max(k0, 0), min(k1, len(beats) - 1)
        n = np.arange(k0, k1 + 1, dtype=float)
        t = beats[k0:k1 + 1]
        # robust seed: Theil-Sen line (median of pairwise slopes), so a cluster of
        # misplaced beats cannot drag the fit; then refine on the beats that agree
        i, j = np.triu_indices(len(n), 1)
        slope = np.median((t[j] - t[i]) / (n[j] - n[i]))
        icpt = np.median(t - slope * n)
        keep = np.abs(t - (slope * n + icpt)) < 0.03
        for _ in range(6):   # drop beats the tracker misplaced (fills, drumless intros)
            c = np.polyfit(n[keep], t[keep], degree)
            res = t - np.polyval(c, n)
            keep = np.abs(res) < max(0.012, 2.5 * np.std(res[keep]))
        self.c = np.polyfit(n[keep], t[keep], degree)
        res = t - np.polyval(self.c, n)
        self.rms_ms = float(np.sqrt(np.mean(res[keep] ** 2)) * 1000)
        self.outliers = int((~keep).sum())

    def time(self, k):
        return np.polyval(self.c, k)

    def period(self, k):
        return np.polyval(np.polyder(self.c), k)


def analyse(path):
    d = duration(path)
    y = decode(path, 0.0, d, ANALYSIS_SR, mono=True)[:, 0]
    beats = track_beats(y)
    feat = bar_features(y, beats)
    return {"path": path, "duration": d, "beats": beats, "feat": feat}


def bar_phase(feat, k0, k1):
    score = np.zeros(4)
    for k in range(max(k0, 1), min(k1, len(feat))):
        score[k % 4] += feat[k]
    order = np.argsort(score)
    return int(order[-1]), float(score[order[-1]] / (score[order[-2]] + 1e-9))


def steady(cur):
    return cur.rms_ms <= STEADY_MS and cur.outliers <= MAX_OUTLIERS


def plan_out(tr):
    """Outgoing side: (curve, first beat number of the transition, bar confidence).
    The latest bar whose transition still finishes before the hard ending and whose beats
    follow a smooth tempo curve (endings here slow down or break up)."""
    beats = tr["beats"]
    last = len(beats) - 1 - END_GUARD_BEATS - XFADE_BEATS
    ph, conf = bar_phase(tr["feat"], last - 96, last + XFADE_BEATS)
    k = last - ((last - ph) % 4)
    while k > XFADE_BEATS * 2:
        cur = Curve(beats, k - FIT_PAD, k + XFADE_BEATS + 4)
        if steady(cur):
            return cur, k, conf
        k -= 4          # back off a bar and try again
    sys.exit(f"{tr['path'].name}: no steady stretch to mix out of")


def plan_in(tr):
    """Incoming side: (curve, beat number it enters on, bar confidence). Normally the bar
    line at or just before the file's start, so the whole intro plays under the fade
    (beats before the first tracked one follow the fitted curve back into the intro).
    If the opening is not steady enough to lock to, the track enters at its first bar
    from which XFADE_BEATS beats are."""
    beats = tr["beats"]
    ph, conf = bar_phase(tr["feat"], 0, 96)
    cur = Curve(beats, 0, XFADE_BEATS + 4, degree=1)
    if steady(cur):
        k = ph
        while cur.time(k) > 0.05:
            k -= 4
        return cur, k, conf
    k = ph
    while k + XFADE_BEATS + 4 < len(beats):
        cur = Curve(beats, k, k + XFADE_BEATS + 4, degree=1)
        if steady(cur):
            return cur, k, conf
        k += 4
    sys.exit(f"{tr['path'].name}: no steady stretch to mix into")


# --- rendering ---------------------------------------------------------------
def resample(x, pos):
    """Samples of x (n, 2) at fractional sample positions pos (cubic Hermite)."""
    i = np.floor(pos).astype(np.int64)
    f = (pos - i)[:, None].astype(np.float32)
    n = len(x)
    p0, p1, p2, p3 = (x[np.clip(i + o, 0, n - 1)] for o in (-1, 0, 1, 2))
    c1 = 0.5 * (p2 - p0)
    c2 = p0 - 2.5 * p1 + 2.0 * p2 - 0.5 * p3
    c3 = 0.5 * (p3 - p0) + 1.5 * (p1 - p2)
    return ((c3 * f + c2) * f + c1) * f + p1


def transition(a, ca, ka, b, cb, kb):
    """Render XFADE_BEATS of crossfade from beat ka of A into beat kb of B.
    Returns (mix, a_raw, b_raw) where the raw stems are the warped tracks before gain."""
    # mix beat period glides from A's to B's: dt/dβ = (1 - s) P_A + s P_B
    fine = np.linspace(0.0, XFADE_BEATS, XFADE_BEATS * 2000 + 1)
    s = (fine / XFADE_BEATS) ** 2 * (3 - 2 * fine / XFADE_BEATS)
    pm = (1 - s) * ca.period(ka + fine) + s * cb.period(kb + fine)
    tm = np.concatenate([[0.0], np.cumsum(0.5 * (pm[1:] + pm[:-1]) * np.diff(fine))])
    n_out = int(round(tm[-1] * SR))
    beta = np.interp(np.arange(n_out) / SR, tm, fine)
    pos_a = ca.time(ka + beta)
    pos_b = cb.time(kb + beta)
    margin = 0.2
    a0, b0 = pos_a[0] - margin, pos_b[0] - margin
    xa = decode(a["path"], a0, pos_a[-1] - a0 + margin)
    xb = decode(b["path"], b0, pos_b[-1] - b0 + margin)
    # decode() starts on whole samples: index from the sample it actually started on
    ya = resample(xa, pos_a * SR - round(a0 * SR))
    yb = resample(xb, pos_b * SR - round(b0 * SR))
    u = (beta / XFADE_BEATS)[:, None].astype(np.float32)
    mix = np.cos(0.5 * np.pi * u) * ya + np.sin(0.5 * np.pi * u) * yb
    # B is back at its own speed by the end: its untouched part resumes one sample later
    return mix, ya, yb, pos_a[0], pos_b[-1] + 1.0 / SR


def check(i, ya, yb, bpm):
    """Re-track both warped stems at the mix tempo (short stems with dotted rhythms
    otherwise lock onto a 3/4-beat pulse) and report how far apart their beats land."""
    import librosa
    out = []
    for y in (ya, yb):
        m = librosa.resample(y.mean(1), orig_sr=SR, target_sr=ANALYSIS_SR)
        out.append(track_beats(m, bpm=bpm))
    ba, bb = out
    print(f"      re-tracked beat periods: A {1000 * np.median(np.diff(ba)):.0f} ms, B {1000 * np.median(np.diff(bb)):.0f} ms")
    # the second half, where both decks are loud and the incoming one is into its groove
    lo, hi = 0.5 * (ba[0] + ba[-1]), ba[-1] - 1.0
    d = [1000 * (t - ba[np.argmin(np.abs(ba - t))]) for t in bb if lo < t < hi]
    d = np.array(d)
    print("      offsets:", " ".join("%+.0f" % x for x in d))
    print(f"    check {i}: {len(d)} beats, offset median {np.median(d):+.1f} ms, "
          f"90% within {np.percentile(np.abs(d), 90):.1f} ms")


def main():
    verify = "--check" in sys.argv
    OUT.mkdir(parents=True, exist_ok=True)
    info = [analyse(p) for p in TRACKS]
    n = len(info)
    plans = []
    for i in range(n):
        a, b = info[i], info[(i + 1) % n]
        ca, ka, conf_a = plan_out(a)
        cb, kb, conf_b = plan_in(b)
        plans.append((ca, ka, cb, kb))
        print(f"{a['path'].stem} beat {ka} ({ca.time(ka):.2f}s, {60 / ca.period(ka):.2f} BPM, fit {ca.rms_ms:.1f} ms, "
              f"{ca.outliers} outliers, "
              f"bar conf {conf_a:.2f}) -> {b['path'].stem} beat {kb} ({cb.time(kb):.2f}s, {60 / cb.period(kb + XFADE_BEATS):.2f} BPM, "
              f"fit {cb.rms_ms:.1f} ms, {cb.outliers} outliers, bar conf {conf_b:.2f})")

    pieces = []
    marks = []
    pos = 0.0          # where the current track's untouched stretch begins
    out_len = 0
    loop_offset = 0.0
    for i in range(n):
        a, b = info[i], info[(i + 1) % n]
        ca, ka, cb, kb = plans[i]
        mix, ya, yb, a_cut, b_resume = transition(a, ca, ka, b, cb, kb)
        i0, i1 = round(pos * SR), round(a_cut * SR)
        plain = decode(a["path"], i0 / SR, (i1 - i0) / SR)
        marks.append({"track": i + 1, "from": out_len / SR})
        pieces.append(plain)
        out_len += len(plain)
        marks.append({"xfade": f"{i + 1}->{(i + 1) % n + 1}", "from": out_len / SR, "length": len(mix) / SR})
        pieces.append(mix)
        out_len += len(mix)
        print(f"  {i + 1}->{(i + 1) % n + 1} at {marks[-1]['from']:.2f}s for {len(mix) / SR:.2f}s")
        if verify:
            check(i + 1, ya, yb, 60.0 / ((ca.period(ka) + cb.period(kb + XFADE_BEATS)) * 0.5))
        pos = b_resume
        if i == n - 1:
            loop_offset = pos   # back in track 1, which began the file at its own time 0
    total = np.concatenate(pieces)
    peak = float(np.abs(total).max())
    if peak > 0.999:
        total *= 0.999 / peak
    ogg = OUT / "soundtrack.ogg"
    enc = subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ac", "2", "-ar", str(SR), "-i", "-",
                          "-c:a", "libvorbis", "-q:a", OGG_QUALITY, str(ogg)], input=total.tobytes())
    if enc.returncode:
        sys.exit("ffmpeg encode failed")
    meta = {"file": "soundtrack.ogg", "length": len(total) / SR, "loop_offset": loop_offset,
            "xfade_beats": XFADE_BEATS, "sections": marks,
            "tracks": [t["path"].name for t in info]}
    (OUT / "soundtrack.json").write_text(json.dumps(meta, indent=2))
    print(f"soundtrack.ogg: {len(total) / SR / 60:.2f} min, loop at {loop_offset:.3f}s, "
          f"{ogg.stat().st_size / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
