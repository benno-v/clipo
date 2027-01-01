#!/usr/bin/env python3
"""Makes the music and the soft sounds that come with the app, from nothing but maths.

There are no samples and nobody else's notes in it, so there is nothing to license and nothing
for YouTube to claim. You don't need to run this: the results are in assets/music and
assets/sounds. It is here to show where they come from, and to change them.

    python3 scripts/make-music.py            needs numpy and ffmpeg

Every piece plays for 48 seconds and then rings out for 4 more. The next round starts at 48
seconds, under the ringing, so you never hear a join (see Bed.swift).
"""
import re
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

RATE = 48_000
LOOP, TAIL = 48.0, 4.0
SIZE = int((LOOP + TAIL) * RATE)
ROOT = Path(__file__).resolve().parent.parent
rng = np.random.default_rng(1986)


# --- Small tools ---------------------------------------------------------------------------------

def hz(name):
    """The pitch of a note such as F#4."""
    letter, sharp, octave = re.fullmatch(r"([A-G])([#b]?)(-?\d)", name).groups()
    step = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}[letter] + {"#": 1, "b": -1, "": 0}[sharp]
    return 440 * 2 ** ((step + 12 * (int(octave) + 1) - 69) / 12)


def empty(seconds=None):
    return np.zeros((SIZE if seconds is None else int(seconds * RATE), 2))


def put(track, sound, start, gain=1.0, pan=0.0):
    """Adds a mono or stereo sound at a time. pan goes from -1 (left) to 1 (right)."""
    at = int(round(start * RATE))
    sound = sound[: max(0, len(track) - at)]
    if sound.ndim == 1:
        angle = (pan + 1) * np.pi / 4
        sound = np.stack([sound * np.cos(angle), sound * np.sin(angle)], axis=1) * np.sqrt(2)
    track[at:at + len(sound)] += sound * gain


def shape(x, response):
    """Filters without shifting anything in time. `response` turns frequencies into gains."""
    size = 2 ** int(np.ceil(np.log2(len(x) * 1.1 + RATE // 4)))
    spectrum = np.fft.rfft(x, size, axis=0)
    gains = response(np.fft.rfftfreq(size, 1 / RATE))
    return np.fft.irfft(spectrum * (gains[:, None] if x.ndim == 2 else gains), size, axis=0)[: len(x)]


def low(x, cut, order=2):
    return shape(x, lambda f: 1 / np.sqrt(1 + (f / cut) ** (2 * order)))


def high(x, cut, order=2):
    return shape(x, lambda f: 1 / np.sqrt(1 + (cut / np.maximum(f, 1e-6)) ** (2 * order)))


def bell(x, middle, db, octaves):
    return shape(x, lambda f: 10 ** (db / 20 * np.exp(-0.5 * (np.log2(np.maximum(f, 1) / middle) / octaves) ** 2)))


def noise(seconds, channels=1):
    x = rng.standard_normal((int(seconds * RATE), channels))
    return x[:, 0] if channels == 1 else x


def level(track, db):
    """Makes a part this loud where it plays."""
    loud = np.sqrt(np.convolve(np.mean(track ** 2, axis=1), np.ones(4800) / 4800, "same"))
    busy = loud[loud > loud.max() * 0.05]
    return track * (10 ** (db / 20) / np.sqrt(np.mean(busy ** 2)))


def room(track, seconds, pre=0.022):
    """A big soft room: noise that dies away, the high notes first."""
    n = int(seconds * 1.4 * RATE)
    t = np.arange(n) / RATE
    ring = np.zeros((n, 2))
    for bottom, top, share, gain in [(140, 420, 1, 0.8), (420, 1500, 0.95, 1), (1500, 4200, 0.65, 0.7), (4200, 9000, 0.38, 0.4)]:
        band = low(high(noise(seconds * 1.4, 2), bottom, 3), top, 3)
        ring += gain * band / band.std() * (10 ** (-3 * t / (seconds * share)))[:, None]
    ring *= np.minimum(1, t / 0.012)[:, None]
    ring = np.concatenate([np.zeros((int(pre * RATE), 2)), ring])
    ring /= np.sqrt(np.sum(ring ** 2, axis=0))
    size = 2 ** int(np.ceil(np.log2(len(track) + len(ring))))
    # Some of the other side as well, so it is wide without coming apart.
    mixed = track * 0.8 + track[:, ::-1] * 0.2
    return np.fft.irfft(np.fft.rfft(mixed, size, axis=0) * np.fft.rfft(ring, size, axis=0), size, axis=0)[: len(track)]


def echo(track, time, back, tone, rounds=6):
    """Repeats that go from side to side and get darker."""
    out, now = np.zeros_like(track), track
    for i in range(1, rounds + 1):
        now = low(now, tone, 1)[:, ::-1] * back
        shift = int(i * time * RATE)
        out[shift:] += now[: len(track) - shift]
    return out


def dips(times, depth, back):
    """A gain that goes down with every beat and comes back."""
    gain = np.ones(SIZE)
    t = np.arange(int(back * 5 * RATE)) / RATE
    dip = depth * np.exp(-t / back) * np.minimum(1, t / 0.006)
    for time in times:
        at = int(time * RATE)
        gain[at:at + len(dip)] = np.minimum(gain[at:at + len(dip)], 1 - dip[: SIZE - at])
    return gain[:, None]


# --- Instruments ---------------------------------------------------------------------------------

def swell(n, attack, release):
    t = np.arange(n) / RATE
    up = np.clip(t / attack, 0, 1)
    down = np.clip((n / RATE - t) / release, 0, 1)
    return np.sin(up * np.pi / 2) ** 2 * np.sin(down * np.pi / 2) ** 2


def pad(notes, length, attack=1.4, release=2.2, cut=900, breath=0.5, seed=0):
    """Five slightly different strings for every note, with a filter that slowly breathes."""
    n = int((length + release) * RATE)
    t = np.arange(n) / RATE
    slow = np.linspace(0, n / RATE, max(16, n // 1200))
    cuts = cut * 2 ** (breath * np.sin(2 * np.pi * (slow / 13 + seed * 0.21)))
    out = np.zeros((n, 2))
    for i, name in enumerate(notes):
        pitch = hz(name)
        for voice in range(5):
            f = pitch * 2 ** (((voice - 2) * 4.6 + rng.uniform(-1.5, 1.5)) / 1200)
            drift = 1.4 * np.sin(2 * np.pi * rng.uniform(0.05, 0.13) * t + rng.uniform(0, 6))
            angle, tone = 2 * np.pi * f * t + drift, np.zeros(n)
            for k in range(1, min(18, int(7000 / f)) + 1):
                strength = k ** -1.15 / np.sqrt(1 + (k * f / cuts) ** 4)
                tone += np.interp(t, slow, strength) * np.sin(k * angle + rng.uniform(0, 2 * np.pi))
            put(out, tone, 0, pan=(voice - 2) * 0.42 * (1 if i % 2 else -1))
    return out * swell(n, attack, release)[:, None] / len(notes)


def deep(name, length, attack=0.25, release=0.8, grit=0.3):
    """A round bass. The upper notes make it heard on small speakers."""
    n = int((length + release) * RATE)
    t = np.arange(n) / RATE
    f = hz(name)
    tone = np.sin(2 * np.pi * f * t) + grit * np.sin(4 * np.pi * f * t + 0.4) + grit * 0.45 * np.sin(6 * np.pi * f * t + 1.1)
    return tone * swell(n, attack, release)


def keys(name, touch=0.7, length=3.2):
    """A soft electric piano."""
    t = np.arange(int(length * RATE)) / RATE
    f = hz(name)
    bend = touch * 1.25 * np.exp(-t * 4.5)
    tone = np.sin(2 * np.pi * f * t + bend * np.sin(2 * np.pi * f * t)) * np.exp(-t * 1.5 * (f / 440) ** 0.4)
    tine = 0.09 * touch * np.sin(2 * np.pi * f * 7.02 * t) * np.exp(-t * 26)
    return (tone + tine) * np.minimum(1, t / 0.004) * np.clip((length - t) / 0.5, 0, 1) * touch


def pluck(name, touch=0.7, length=1.1, bright=1.0):
    """Something between a marimba and a muted string."""
    t = np.arange(int(length * RATE)) / RATE
    f = hz(name)
    tone = sum(k ** -1.5 * np.exp(-t * (4.2 + 3.4 * k / bright)) * np.sin(2 * np.pi * k * f * t + 0.7 * k) for k in range(1, min(9, int(8000 / f)) + 1))
    return tone * np.minimum(1, t / 0.003) * np.clip((length - t) / 0.2, 0, 1) * touch


def kick(hard=1.0):
    t = np.arange(int(0.42 * RATE)) / RATE
    pitch = 47 + 85 * hard * np.exp(-t * 34)
    body = np.sin(2 * np.pi * np.cumsum(pitch) / RATE) * np.exp(-t * 8.5) * np.minimum(1, t / 0.003)
    knock = low(noise(0.42), 2400) * np.exp(-t * 260) * 0.35 * hard
    return (body + knock) * np.clip((0.42 - t) / 0.08, 0, 1)


def hat(fade=70, bottom=7200):
    t = np.arange(int(min(0.4, 6 / fade) * RATE)) / RATE
    return high(noise(len(t) / RATE + 1e-9)[: len(t)], bottom, 4) * np.exp(-t * fade) * np.minimum(1, t / 0.0015)


def shaker():
    t = np.arange(int(0.13 * RATE)) / RATE
    return low(high(noise(0.13)[: len(t)], 5200, 4), 11000) * np.sin(np.clip(t / 0.05, 0, 1) * np.pi / 2) ** 2 * np.exp(-t * 32)


def snap():
    t = np.arange(int(0.3 * RATE)) / RATE
    burst = sum(np.where(t >= d, np.exp(-(t - d) * (190 if d < 0.02 else 24)), 0) for d in (0, 0.009, 0.021))
    return low(high(noise(0.3)[: len(t)], 1100, 3), 5200) * burst


# --- The three pieces ----------------------------------------------------------------------------

def drift():
    """Slow and warm, no beat: eight chords of six seconds."""
    chords = [("D2", "A3 C#4 E4 F#4"), ("B1", "A3 D4 E4 F#4"), ("G1", "A3 B3 D4 F#4"), ("A1", "A3 B3 E4 F#4"),
              ("F#1", "A3 C#4 E4 A4"), ("B1", "A3 C#4 D4 F#4"), ("G1", "B3 D4 E4 A4"), ("A1", "A3 D4 E4 B4")]
    melody = ["2 F#5 3.5 E5 5 A4", "2 D5 5 F#5", "1 B4 3 D5 4.5 A5", "2 E5 5 C#5", "2 C#5 3.5 E5 5 A5", "2 F#5 5 D5", "1 B4 3 E5 4.5 D5", "2 E5 5 B4"]
    pads, bass, piano, air = empty(), empty(), empty(), empty()
    for i, (root, notes) in enumerate(chords):
        put(pads, pad(notes.split(), 6, attack=1.7, release=2.6, cut=1050, seed=i), i * 6)
        put(bass, deep(root, 5.4, attack=0.5, release=1.3), i * 6)
        parts = melody[i].split()
        for j, (beat, note) in enumerate(zip(parts[::2], parts[1::2])):
            put(piano, keys(note, touch=[0.72, 0.5, 0.62][j]), i * 6 + float(beat) * 0.75 + rng.uniform(0, 0.012), pan=[-0.3, 0.3, 0.05][j])
    for i in range(4):
        put(air, low(high(noise(14, 2), 1400), 5200) * swell(14 * RATE, 6, 6.5)[:, None], i * 12)
    piano = level(piano, -27)
    dry = level(pads, -21) + level(bass, -23) + level(air, -46)
    wet = room(level(pads, -21) * 0.45 + piano * 0.9 + echo(piano, 0.5625, 0.5, 2200) * 0.6, 4.2)
    return dry + piano + echo(piano, 0.5625, 0.5, 2200) * 0.55 + wet * 0.6


def orbit():
    """Light, with a soft pulse: 80 beats a minute, sixteen bars, a new chord every two."""
    chords = [("F2", "A3 C4 E4 G4"), ("G2", "B3 D4 E4 G4"), ("E2", "B3 D4 E4 G4"), ("A1", "B3 C4 E4 G4"),
              ("F2", "A3 C4 E4 G4"), ("G2", "B3 D4 G4 A4"), ("C2", "B3 D4 E4 G4"), ("G1", "C4 D4 G4 A4")]
    bars = ["0.21.3.2.4.31.2.", "0.3.21.42.3.1.2."]
    beat, pads, bass, plucks, bells, drums = 0.75, empty(), empty(), empty(), empty(), empty()
    pulse = [b * beat for b in range(64) if b % 2 == 0]
    for i, (root, notes) in enumerate(chords):
        put(pads, pad(notes.split(), 6, attack=1.1, release=1.9, cut=1250, seed=i + 3), i * 6)
        for half in range(2):
            put(bass, deep(root, 2.5, attack=0.03, release=0.45), i * 6 + half * 3)
            put(bass, deep(root, 0.3, attack=0.02, release=0.3), i * 6 + half * 3 + 2.625, gain=0.6)
        # The chord's notes an octave up, then the lowest two again above them.
        scale = [n[:-1] + str(int(n[-1]) + 1) for n in notes.split()]
        scale += [n[:-1] + str(int(n[-1]) + 1) for n in scale[:2]]
        for bar in range(2):
            for step, sign in enumerate(bars[(i + bar) % 2]):
                if sign == ".":
                    continue
                touch = (0.95 if step % 4 == 0 else 0.62) * rng.uniform(0.86, 1)
                put(plucks, pluck(scale[int(sign)], touch, bright=1.9), i * 6 + bar * 3 + step * 0.1875 + rng.uniform(0, 0.006), pan=0.45 * np.sin(step * 1.9))
        if i % 2 == 0:
            put(bells, keys(scale[3], 0.6, 4), i * 6 + 1.5, pan=-0.35)
            put(bells, keys(scale[2], 0.42, 4), i * 6 + 3.75, pan=0.35)
    for time in pulse:
        put(drums, kick(0.35), time, gain=0.8)
        put(drums, shaker(), time + 0.375, gain=0.16, pan=0.25)
        put(drums, shaker(), time + 0.75, gain=0.26, pan=-0.2)
        put(drums, shaker(), time + 1.125, gain=0.16, pan=0.25)
    move = dips(pulse, 0.32, 0.16)
    plucks, bells = level(plucks, -24.5), level(bells, -31)
    repeats = echo(plucks + bells, 0.5625, 0.46, 2600)
    dry = level(pads, -25) * move + level(bass, -24) * move + plucks + bells + repeats * 0.6 + level(drums, -26)
    return dry + room(plucks + bells + repeats * 0.5 + level(pads, -29), 3.0) * 0.5


def ascent():
    """A steady beat that moves things along: 120 beats a minute, three times eight bars, each fuller than the last."""
    chords = [("Bb1", "C4 D4 F4 A4"), ("C2", "C4 D4 E4 G4"), ("D2", "C4 D4 F4 A4"), ("A1", "C4 F4 G4 A4")]
    walk = "0.2.1.3.2.4.3.1."
    tune = ["0 A5 1.5 F5 3 G5", "0 G5 1.5 E5 3 D5", "0 F5 1.5 A5 3 C6 5 A5", "0 G5 2 F5 3.5 C5"]
    beat, pads, bass, plucks, lead, drums, claps, tops = 0.5, empty(), empty(), empty(), empty(), empty(), empty(), empty()
    kicks = [b * beat for b in range(96) if b < 94]
    for i in range(12):
        root, notes = chords[i % 4]
        part, start = i // 4, i * 4.0
        put(pads, pad(notes.split(), 4, attack=0.5, release=1.0, cut=950 + 260 * part, seed=i), start)
        for step in range(16):
            put(bass, deep(root, 0.12, attack=0.012, release=0.12, grit=0.5), start + step * 0.25, gain=0.8 if step % 2 == 0 else 1)
        scale = notes.split() + [n[:-1] + str(int(n[-1]) + 1) for n in notes.split()[:2]]
        for bar in range(2):
            for step, sign in enumerate(walk):
                if sign == "." or (part == 0 and step % 4 != 0):
                    continue
                put(plucks, pluck(scale[int(sign)], (0.9 if step % 4 == 0 else 0.6) * rng.uniform(0.88, 1), 0.9, bright=1.4 + 0.4 * part),
                    start + bar * 2 + step * 0.125 + rng.uniform(0, 0.004), pan=0.5 * np.sin(step * 1.3 + bar))
        if part == 2:
            parts = tune[i % 4].split()
            for at, note in zip(parts[::2], parts[1::2]):
                put(lead, keys(note, 0.62, 2.4), start + float(at) * beat, pan=0.12)
    for time in kicks:
        put(drums, kick(0.75), time)
    for b in range(96):
        part = b // 32
        put(tops, hat(62), b * beat + 0.25, gain=0.5 if part < 2 else 0.62, pan=0.18)
        if part > 0:
            for sixteenth, gain in ((0, 0.18), (1, 0.12), (3, 0.14)):
                put(tops, shaker(), b * beat + sixteenth * 0.125, gain=gain * 1.6, pan=-0.3)
            if b % 2 == 1:
                put(claps, snap(), b * beat, gain=1 if part == 2 else 0.8)
        if part == 2 and b % 4 == 3:
            put(tops, hat(15, 6400), b * beat + 0.25, gain=0.3, pan=0.3)
    # A breath of air that rises into the next round.
    rise = low(high(noise(4, 2), 900), 6500) * (np.linspace(0, 1, 4 * RATE) ** 2.4 * np.minimum(1, np.linspace(160, 0, 4 * RATE)))[:, None]
    air = empty()
    put(air, rise, 44)
    move = dips(kicks, 0.62, 0.11)
    plucks, lead = level(plucks, -26), level(lead, -28)
    repeats = echo(plucks + lead, 0.375, 0.42, 3000)
    claps = level(claps, -31)
    dry = level(pads, -24) * move + level(bass, -24.5) * move + (plucks + repeats * 0.5) * (0.5 + 0.5 * move) + lead + level(drums, -23.5) + level(tops, -38) + claps
    return dry + level(air, -42) + room(plucks + lead + claps * 1.2 + level(pads, -31), 2.2) * 0.5


# --- The soft sounds -----------------------------------------------------------------------------

def sweep():
    """A breath of air that goes past, for a picture that comes up."""
    t = np.arange(int(0.55 * RATE)) / RATE
    out = np.zeros((len(t), 2))
    source = noise(0.55, 2)
    # Bands that take over from each other, from low to high.
    for i, middle in enumerate(np.geomspace(320, 4200, 14)):
        when = 0.06 + 0.33 * i / 13
        out += low(high(source, middle * 0.8, 3), middle * 1.25, 3) * np.exp(-0.5 * ((t - when) / 0.055) ** 2)[:, None] * (1 - 0.45 * i / 13)
    out *= np.stack([1 - 0.35 * t / 0.55, 0.65 + 0.35 * t / 0.55], axis=1) * np.clip((0.55 - t) / 0.12, 0, 1)[:, None] * np.minimum(1, t / 0.02)[:, None]
    return out


def tick():
    """Two small glassy notes, for a title."""
    out = empty(0.5)
    for when, name, gain in ((0, "E6", 1), (0.055, "B6", 0.6)):
        t = np.arange(int(0.4 * RATE)) / RATE
        f = hz(name)
        tone = np.sin(2 * np.pi * f * t) * np.exp(-t * 26) + 0.25 * np.sin(2 * np.pi * 2.76 * f * t) * np.exp(-t * 60)
        put(out, tone * np.minimum(1, t / 0.002) * np.clip((0.4 - t) / 0.1, 0, 1), when, gain)
    return out


def click():
    """A mouse button going down and up."""
    out = empty(0.2)
    for when, gain, body in ((0, 1, 190), (0.072, 0.5, 240)):
        t = np.arange(int(0.06 * RATE)) / RATE
        sound = low(high(noise(0.06)[: len(t)], 1700, 2), 6500) * np.exp(-t * 420) + 0.5 * np.sin(2 * np.pi * body * t) * np.exp(-t * 110)
        put(out, sound * np.minimum(1, t / 0.0006), when, gain)
    return out


# --- Writing the files ---------------------------------------------------------------------------

def write(path, sound):
    data = (np.clip(sound, -1, 1) * 32767 + rng.uniform(-0.5, 0.5, sound.shape)).round().astype("<i2")
    with wave.open(str(path), "wb") as file:
        file.setnchannels(2)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(data.tobytes())


def loudness(sound):
    """Loudness the way broadcasters and YouTube measure it."""
    with tempfile.TemporaryDirectory() as folder:
        file = Path(folder) / "x.wav"
        write(file, sound)
        said = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(file), "-af", "ebur128", "-f", "null", "-"], capture_output=True, text=True).stderr
    return float(re.findall(r"I:\s+(-?[\d.]+) LUFS", said)[-1])


def finish(music, target=-16.0):
    """A little room for a voice, no rumble, an even loudness, and nothing that clips."""
    music = bell(high(music, 30, 3), 2900, -3.5, 0.75)
    for _ in range(3):
        music = music * 10 ** ((target - loudness(np.clip(music, -1, 1))) / 20)
        music = np.tanh(music / 0.82) * 0.82
    end = int(1.5 * RATE)
    music[-end:] *= np.cos(np.linspace(0, np.pi / 2, end))[:, None] ** 2
    return music


def save(sound, path, rate):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as folder:
        file = Path(folder) / "x.wav"
        write(file, sound)
        subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", str(file), "-map_metadata", "-1", "-c:a", "aac", "-b:a", rate,
                        "-movflags", "+faststart", str(path)], check=True)
    print(f"{path.relative_to(ROOT)}  {len(sound) / RATE:.2f} s  {path.stat().st_size // 1024} KB")


if __name__ == "__main__":
    wanted = sys.argv[1:]
    for piece in (drift, orbit, ascent):
        if not wanted or piece.__name__ in wanted:
            save(finish(piece()), ROOT / "assets/music" / f"{piece.__name__}.m4a", "176k")
    for sound in (sweep, tick, click):
        if not wanted or sound.__name__ in wanted:
            made = sound()
            save(made / np.abs(made).max() * 0.6, ROOT / "assets/sounds" / f"{sound.__name__}.m4a", "160k")
