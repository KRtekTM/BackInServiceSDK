"""Makes the spoken radio messages (static/radio/*.wav) out of clean recordings.

    python _analysis/build_radio_voices.py <folder with lights_on.wav, station_flora.wav, answer_graffiti.wav, ...>

Needs numpy. The recordings are made by a speech model with invented voices (a
Czech train driver and, in answer_*.wav, a dispatcher); no recording of a real person
or of the game was used as its pattern. Here they get the sound of the cab radio:
the balance of its frequencies, a little distortion, noise and the click of the key.
The beeps of the hand-held radio (beep.wav, key_*.wav) are made here as a whole.
Without a folder only those are made.

    python _analysis/build_radio_voices.py <the same folder> <folder with missed.wav and reply.wav>

makes only the call of the depot (static/depot/*.wav), with the same sound as the others.
"""
import sys
import wave
from pathlib import Path

import numpy as np

TARGET = Path(__file__).resolve().parents[1] / "src/bis_telemetry/static/radio"
RATE = 44100
# How loud the voices from the radio of the game are in these bands, in dB: the
# driver, and the dispatcher of the depot.
EDGES = (100, 200, 300, 400, 600, 900, 1300, 1800, 2500, 3200, 4000, 5000, 7000, 11000)
RADIO = (-5, 0, -5, -2, -2, -13, -16, -26, -28, -28, -31, -36, -46)
DISPATCHER = (-4, 0, -1, -2, -5, -13, -10, -21, -21, -31, -31, -35, -36)
DEPOT = Path(__file__).resolve().parents[1] / "src/bis_telemetry/static/depot"
BEFORE_S, AFTER_S, KEY_S = 0.10, 0.16, 0.012
NOISE, KEY, DRIVE, LOUD = 0.035, 0.25, 1.8, 0.16
rng = np.random.default_rng(100)


def read(file):
    with wave.open(str(file)) as sound:
        assert sound.getnchannels() == 1 and sound.getframerate() == RATE and sound.getsampwidth() == 2, file
        return np.frombuffer(sound.readframes(sound.getnframes()), "<i2").astype(float) / 32768


def loudness(x, size=2048):
    parts = np.sqrt((x[:len(x) // size * size].reshape(-1, size) ** 2).mean(1))
    return np.sqrt((parts[parts > 0.25 * np.percentile(parts, 95)] ** 2).mean())


def trimmed(x):
    size = RATE // 100
    level = np.sqrt(np.convolve(x * x, np.ones(size) / size, "same"))
    heard = np.where(level > 0.03 * level.max())[0]
    x = x[max(0, heard[0] - RATE // 50):heard[-1] + RATE // 12].copy()
    edge = RATE // 200
    x[:edge] *= np.linspace(0, 1, edge)
    x[-4 * edge:] *= np.linspace(1, 0, 4 * edge)
    return x


def bands(voices):
    """The level of all the voices together in every band, in dB."""
    total = np.zeros(len(EDGES) - 1)
    for x in voices:
        power, f = np.abs(np.fft.rfft(x)) ** 2 / len(x), np.fft.rfftfreq(len(x), 1 / RATE)
        total += [power[(f >= low) & (f < high)].mean() for low, high in zip(EDGES, EDGES[1:])]
    level = 10 * np.log10(total)
    return level - level.max()


def shaped(x, gain):
    middle = np.sqrt(np.array(EDGES[:-1]) * EDGES[1:])
    f = np.fft.rfftfreq(len(x), 1 / RATE)
    curve = np.interp(np.log(np.maximum(f, 1)), np.log(middle), gain)
    curve -= 24 * np.maximum(0, np.log2(130 / np.maximum(f, 1))) + 30 * np.maximum(0, np.log2(np.maximum(f, 1) / 8000))
    return np.fft.irfft(np.fft.rfft(x) * 10 ** (curve / 20), len(x))


def finished(x, gain):
    x = shaped(x, gain)
    x = np.tanh(DRIVE * x / (4 * loudness(x))) # presses the peaks like a small loudspeaker
    x = x / loudness(x)
    out = np.concatenate([np.zeros(int(BEFORE_S * RATE)), x, np.zeros(int(AFTER_S * RATE))])
    # The receiver is open all the time the key is held.
    hiss = shaped(rng.normal(size=out.size), np.array(RADIO) * 0.5)
    out += NOISE * hiss / np.sqrt((hiss ** 2).mean())
    t = np.arange(int(KEY_S * 4 * RATE)) / RATE
    for at, loud in ((0, 1.0), (out.size - t.size, 0.8)):
        click = rng.normal(size=t.size) * np.exp(-t / KEY_S)
        out[at:at + t.size] += KEY * loud * shaped(click, np.array(RADIO) * 0.4) / np.sqrt((click ** 2).mean()) * 0.8
    out[-80:] *= np.linspace(1, 0, 80)
    out *= LOUD
    return out * min(1, 0.85 / np.abs(out).max())


def beep():
    """Two short tones, as when a radio sends a code."""
    parts = []
    for tone in (1050, 1400):
        t = np.arange(int(0.11 * RATE)) / RATE
        parts += [np.sin(2 * np.pi * tone * t) * np.minimum(1, np.minimum(t, t[-1] - t) / 0.004), np.zeros(int(0.025 * RATE))]
    return np.concatenate(parts)


def key(tones, hiss):
    """A short beep when the key of the radio goes down, or up after a bit of noise."""
    noise = np.random.default_rng(3).normal(0, 0.16, int(hiss * RATE))
    parts = [noise * np.minimum(1, np.arange(len(noise), 0, -1) / 200)] if hiss else []
    for tone, seconds in tones:
        t = np.arange(int(seconds * RATE)) / RATE
        parts.append(0.5 * np.sin(2 * np.pi * tone * t) * np.minimum(1, np.minimum(t, t[-1] - t) / 0.004))
    return np.concatenate(parts + [np.zeros(int(0.02 * RATE))])


def save(name, x, target=TARGET):
    with wave.open(str(target / f"{name}.wav"), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes((x * 32767).astype("<i2").tobytes())


def sound_of(voices, answers):
    """What has to be done with the driver, or with the dispatcher in the answers."""
    group = [x for name, x in voices.items() if name.startswith("answer_") == answers]
    return np.clip(np.array(DISPATCHER if answers else RADIO) - bands(group), -20, 24)


def depot(folder, voices):
    DEPOT.mkdir(exist_ok=True)
    lengths = []
    for file in sorted(TARGET.glob("*.wav")):
        with wave.open(str(file)) as sound:
            lengths.append(sound.getnframes())
    for name, dispatcher in (("missed", True), ("reply", False)):
        x = finished(trimmed(read(Path(folder) / f"{name}.wav")), sound_of(voices, dispatcher))
        while any(abs(len(x) - other) < 0.004 * RATE for other in lengths):
            x = np.append(x, np.zeros(RATE // 200))
        lengths.append(len(x))
        save(name, x, DEPOT)
        print(name, round(len(x) / RATE, 3), "s, peak", round(float(np.abs(x).max()), 2), "loud", round(float(loudness(x)), 3))


if __name__ == "__main__":
    if len(sys.argv) > 2:
        depot(sys.argv[2], {file.stem: trimmed(read(file)) for file in sorted(Path(sys.argv[1]).glob("*.wav"))})
        sys.exit()
    save("key_start", key([(1250, 0.09)], 0))
    save("key_finish", key([(1250, 0.055), (900, 0.075)], 0.07))
    if len(sys.argv) < 2:
        sys.exit()
    voices = {file.stem: trimmed(read(file)) for file in sorted(Path(sys.argv[1]).glob("*.wav"))}
    TARGET.mkdir(exist_ok=True)
    done, lengths, ready = {}, [], []
    for answers in (False, True):
        group = {name: x for name, x in voices.items() if name.startswith("answer_") == answers}
        gain = sound_of(voices, answers)
        ready += [(name, finished(x, gain)) for name, x in group.items()]
    ready.append(("beep", 0.6 * finished(beep(), np.zeros(len(RADIO)))))
    for name, x in ready:
        # The game tells the sounds apart by their length.
        while any(abs(len(x) - other) < 0.004 * RATE for other in lengths):
            x = np.append(x, np.zeros(RATE // 200))
        lengths.append(len(x))
        done[name] = x
        save(name, x)
        print(name, round(len(x) / RATE, 3), "s, peak", round(float(np.abs(x).max()), 2), "loud", round(float(loudness(x)), 3))
    print("bands", bands(done.values()).round().astype(int).tolist(), "wanted", list(RADIO))
