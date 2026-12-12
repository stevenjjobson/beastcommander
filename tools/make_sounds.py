"""Cut the pet sounds out of the downloaded originals: one short, levelled, mono OGG per clip.

usage: python -I tools/make_sounds.py candidates      every candidate, into tools/sounds/candidates/ to listen to
       python -I tools/make_sounds.py candidates a b  only candidates a and b
       python -I tools/make_sounds.py ship            the chosen ones (SHIP), into media/sounds/ for the add-on

Originals (Pixabay, see media/sounds/CREDITS.txt) live in tools/sounds/source/ so they don't ship.
Needs: pip install soundfile numpy
"""
import sys
from pathlib import Path

import numpy as np
import soundfile as sf

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "tools" / "sounds" / "source"

FILES = {
    "dog_disappoint": "ejah_music-dog-whimpering-in-disappoint-405864.mp3",
    "dog_yawn": "ejah_music-dog-whimpering-yawn-405867.mp3",
    "lion": "freesound_community-lion-lament-6926.mp3",
    "spider": "freesound_community-spider-squeek-85399.mp3",
    "croc": "freesound_community-tiny-croc-chirp-40638.mp3",
    "bear": "hari0127sound-bear-sound-mks0127-378538.mp3",
    "raptor": "lyocrypt-velociraptor-338659.mp3",
    # the second batch (Dec 2026), in source/more: credits in media/sounds/CREDITS.txt
    "boar": "more/boar.mp3",
    "bat": "more/bat.mp3",
    "owl": "more/owl.mp3",
    "hawk": "more/hawk.mp3",
    "vulture": "more/vulture.mp3",
    "crab": "more/crab.mp3",
    "gorilla": "more/gorilla.mp3",
    "hyena": "more/hyena.mp3",
    "scorpion": "more/scorpion.mp3",
    "squawk": "more/squawk.mp3",
    "hiss": "more/hiss.mp3",
    "fox": "more/fox.mp3",
    # scorpid options, in source/scorpid (SOURCES.txt there)
    "cockroach": "scorpid/cockroach.mp3",
    "insectoid": "scorpid/insectoid.mp3",
    "chitter": "scorpid/chitter.mp3",
    "screechbug": "scorpid/screechbug.mp3",
}

# name -> (file, start s, end s)
CLIPS = {
    "wolf_whimper": ("dog_disappoint", 3.50, 4.62),
    "wolf_whine": ("dog_yawn", 0.16, 0.86),
    "wolf_whine_yawn": ("dog_yawn", 0.16, 2.30),
    "cat_roar_a": ("lion", 7.12, 9.02),
    "cat_roar_b": ("lion", 10.50, 12.42),
    "cat_roar_c": ("lion", 13.55, 15.42),
    "spider_squeak": ("spider", 1.12, 2.20),
    "croc_chirps_a": ("croc", 0.00, 1.18),
    "croc_chirps_b": ("croc", 2.30, 3.12),
    "bear_growl_a": ("bear", 0.42, 3.62),
    "bear_growl_b": ("bear", 10.00, 11.50),
    "bear_growl_c": ("bear", 15.70, 17.46),
    "bear_growl_d": ("bear", 28.80, 30.80),
    "raptor_screech": ("raptor", 0.40, 1.40),
    "boar_grunt": ("boar", 0.04, 0.38),
    "bat_chirps_a": ("bat", 24.40, 25.80),
    "bat_chirps_b": ("bat", 34.15, 35.55),
    "bird_owl_hoot": ("owl", 0.25, 1.40),
    "bird_hawk_cry": ("hawk", 0.02, 1.02),
    "carrion_vulture_a": ("vulture", 0.84, 1.23),
    "carrion_vulture_b": ("vulture", 0.04, 1.23),
    "crab_clicks": ("crab", 0.00, 0.84),
    "gorilla_roar_a": ("gorilla", 0.04, 2.98),
    "gorilla_roar_b": ("gorilla", 3.90, 4.98),
    "hyena_laugh": ("hyena", 0.00, 1.30),
    "scorpid_claw": ("scorpion", 0.04, 1.62),
    "tallstrider_squawk_a": ("squawk", 3.15, 4.55),
    "tallstrider_squawk_b": ("squawk", 5.10, 6.50),
    "serpent_hiss": ("hiss", 0.10, 1.40),
    "fox_call_a": ("fox", 0.18, 0.72),
    "fox_call_b": ("fox", 0.18, 1.98),
    "scorpid_chitter": ("chitter", 0.04, 0.60),
    "scorpid_hiss": ("cockroach", 0.62, 2.08),
    "scorpid_clicks_a": ("insectoid", 0.30, 1.60),
    "scorpid_clicks_b": ("insectoid", 2.20, 3.50),
    "scorpid_screech": ("screechbug", 0.30, 1.70),
}

# the ones the add-on uses (filled in once they've been listened to)
# The clips that ship: pet family -> candidate (chosen by ear). They're written as media/sounds/hungry_<family>.ogg.
SHIP = {
    "bear": "bear_growl_b",
    "cat": "cat_roar_a",
    "crocolisk": "croc_chirps_a",
    "raptor": "raptor_screech",
    "spider": "spider_squeak",
    "wolf": "wolf_whimper",
    "boar": "boar_grunt",
    "bat": "bat_chirps_a",
    "owl": "bird_owl_hoot",            # (birds of prey: the owl or the hawk, at random)
    "hawk": "bird_hawk_cry",
    "carrion_bird": "carrion_vulture_b",
    "crab": "crab_clicks",
    "gorilla": "gorilla_roar_b",
    "hyena": "hyena_laugh",
    "fox": "fox_call_b",
    "serpent": "serpent_hiss",         # (turtles and wind serpents)
    "tallstrider": "tallstrider_squawk_a",
    "scorpid": "scorpid_clicks_b",
}

RATE = 44100
TARGET_RMS_DB = -18.0      # loud parts of every clip end up about this loud
PEAK_DB = -1.0             # and never past this


def load(key):
    data, sr = sf.read(str(SRC / FILES[key]), always_2d=True)
    x = data.mean(axis=1)
    if sr != RATE:
        t = np.arange(int(len(x) * RATE / sr)) / RATE
        x = np.interp(t, np.arange(len(x)) / sr, x)
    return x


def cut(x, a, b, fade_in=0.012, fade_out=0.08):
    y = x[int(a * RATE): int(b * RATE)].copy()
    fi, fo = int(fade_in * RATE), int(fade_out * RATE)
    y[:fi] *= np.linspace(0, 1, fi)
    y[-fo:] *= np.linspace(1, 0, fo)
    return y


def level(y):
    # loudness from the loud half of the clip, so silence around a sound doesn't count
    win = int(0.05 * RATE)
    frames = len(y) // win
    rms = np.sqrt(np.mean(y[: frames * win].reshape(frames, win) ** 2, axis=1))
    loud = np.sort(rms)[frames // 2:]
    gain = 10 ** (TARGET_RMS_DB / 20) / (np.sqrt(np.mean(loud ** 2)) + 1e-9)
    y = y * gain
    peak = np.abs(y).max()
    limit = 10 ** (PEAK_DB / 20)
    if peak > limit:
        y = y * (limit / peak)
    return y


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "candidates"
    names = list(CLIPS) if mode == "candidates" else list(SHIP)
    if len(sys.argv) > 2:
        names = sys.argv[2:]           # (only these: "candidates boar_grunt bat_chirps_a")
    out = ROOT / ("tools/sounds/candidates" if mode == "candidates" else "media/sounds")
    out.mkdir(parents=True, exist_ok=True)
    cache = {}
    for name in names:
        clip = name if mode == "candidates" else SHIP[name]
        key, a, b = CLIPS[clip]
        x = cache.setdefault(key, load(key))
        raw = x[int(a * RATE): int(b * RATE)]
        clipped = float(np.mean(np.abs(raw) > 0.98)) * 100
        y = level(cut(x, a, b))
        path = out / (f"{name}.ogg" if mode == "candidates" else f"hungry_{name}.ogg")
        sf.write(str(path), y.astype(np.float32), RATE, format="OGG", subtype="VORBIS")
        note = f"  ({clipped:.1f}% of the original was clipped)" if clipped > 0.5 else ""
        print(f"{name:18s} {b - a:4.2f}s  {path.stat().st_size // 1024:3d} KB{note}")


if __name__ == "__main__":
    main()
