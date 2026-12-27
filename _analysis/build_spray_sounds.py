"""Mixes the sounds of the spray can (static/spray/shake.wav and hiss.wav).

    python _analysis/build_spray_sounds.py

Needs numpy. The game has nothing that sounds like a spray can. The hiss has no
seam, it can go round and round. The strokes of the shaking are those of ghost_hiss.lua.
"""
import wave
from pathlib import Path

import numpy as np

TARGET = Path(__file__).resolve().parents[1] / "src/bis_telemetry/static/spray"
RATE = 44100
SHAKE_S, STROKE_S = 2.4, 0.105
HISS_S = 6.0
rng = np.random.default_rng(400)


def noise(seconds, curve):
    """Noise as loud at each frequency as ``curve`` says, and the same at both ends."""
    count = round(seconds * RATE)
    waves = np.fft.rfft(rng.normal(size=count)) * curve(np.fft.rfftfreq(count, 1 / RATE))
    out = np.fft.irfft(waves, count)
    return out / np.sqrt(np.mean(out ** 2))


def band(low, high):
    """Between two frequencies, fading out slowly on both sides."""
    return lambda f: 1 / np.sqrt((1 + (low / np.maximum(f, 1)) ** 4) * (1 + (f / high) ** 4))


def knock():
    """The ball on the wall of a can full of paint: a short dull click, no ringing."""
    t = np.arange(round(0.09 * RATE)) / RATE
    out = np.zeros(t.size)
    for tone, loud, fall in ((820, 0.5, 0.011), (1730, 0.9, 0.009), (2890, 1.0, 0.007), (4370, 0.7, 0.005), (6350, 0.45, 0.0035)):
        out += loud * np.exp(-t / (fall * rng.uniform(0.8, 1.2))) * np.sin(2 * np.pi * tone * rng.uniform(0.95, 1.05) * t)
    out += 0.8 * noise(0.09, band(2500, 9000)) * np.exp(-t / 0.0025)
    return out * np.minimum(1, t / 0.0003)


def shake():
    out = np.zeros(round((SHAKE_S + 0.1) * RATE))
    t = np.arange(out.size) / RATE
    calm = np.clip(np.minimum(t / 0.2, (SHAKE_S - t) / 0.25), 0, 1)
    for stroke in range(round(SHAKE_S / STROKE_S)):
        at = stroke * STROKE_S + rng.uniform(0.004, 0.016)
        loud = rng.uniform(0.7, 1.0) * (0.35 + 0.65 * calm[int(at * RATE)])
        # It jumps off the wall and rolls over the bottom before the next turn.
        for later, part in ((0, 1.0), (rng.uniform(0.014, 0.022), 0.4), (rng.uniform(0.032, 0.046), 0.2), (rng.uniform(0.055, 0.07), 0.1)):
            first, sound = int((at + later) * RATE), knock()
            sound = sound[:out.size - first]
            out[first:first + sound.size] += loud * part * sound
    # The paint washes from end to end.
    out += 0.07 * calm * noise(out.size / RATE, band(500, 2600)) * (0.4 + 0.6 * np.abs(np.sin(np.pi * t / STROKE_S)))
    return 0.8 * out / np.max(np.abs(out))


def hiss():
    out = noise(HISS_S, band(2600, 9500)) + 0.25 * noise(HISS_S, band(350, 1500))
    # The stream is never quite even.
    slow = noise(HISS_S, lambda f: (f < 14) & (f > 0))
    return 0.8 * np.tanh(0.22 * out * (1 + 0.07 * slow))


for name, sound in (("shake", shake()), ("hiss", hiss())):
    with wave.open(str(TARGET / f"{name}.wav"), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes((sound * 32767).astype("<i2").tobytes())
    print(name, sound.size / RATE, "s, rms", round(float(np.sqrt(np.mean(sound ** 2))), 3), "peak", round(float(np.abs(sound).max()), 2))
