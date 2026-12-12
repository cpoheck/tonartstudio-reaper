"""Audio-Prüfung: Dropouts nur bei abrupten Einbrüchen, keine Fehlalarme bei musikalischen Lücken."""
import sys, os, importlib.util
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _paths import *
import numpy as np

spec = importlib.util.spec_from_file_location("ac", os.path.join(SRC, "tonartstudio_DDP_audiocheck.py"))
ac = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ac)

fails = 0
def check(c, m):
    global fails
    print(("ok   " if c else "FAIL ") + m)
    fails += 0 if c else 1

for sr in (44100, 96000):
    t = np.arange(sr * 12) / sr
    rng = np.random.default_rng(3)
    mus = 0.2 * rng.standard_normal(len(t)) * (0.5 + 0.5 * np.sin(2 * np.pi * 0.5 * t)) + 0.3 * np.sin(2 * np.pi * 110 * t)
    # abrupte Dropouts
    hits = n = 0
    for i, off in enumerate(range(0, 400, 37)):
        for dur_ms, g in ((5, 0.01), (20, 0.0)):
            x = mus.copy(); a = int(3 * sr) + off * 7 + i * sr // 3; d = int(dur_ms / 1000 * sr); x[a:a + d] *= g
            n += 1
            hits += any(abs(s - a) < 0.004 * sr for s, _, _ in ac.find_dropouts(x, sr, "mittel"))
    check(hits >= n - 2, f"{sr} Hz: abrupte Dropouts erkannt {hits}/{n}")
    # musikalische Lücken mit Abklingen
    fp = 0
    for decay_ms in (1, 2, 4, 8):
        for pause_ms in (3, 5, 8, 20):
            x = mus.copy(); g = int(7 * sr); d = int(decay_ms / 1000 * sr); p = int(pause_ms / 1000 * sr); at = int(0.002 * sr)
            x[g:g + d] *= np.geomspace(1, 0.005, d); x[g + d:g + d + p] *= 0.005; x[g + d + p:g + d + p + at] *= np.geomspace(0.005, 1, at)
            fp += len(ac.find_dropouts(x, sr, "hoch"))
    check(fp == 0, f"{sr} Hz: weiche Lücken ohne Fehlalarm ({fp})")
    # tiefe Sinustöne
    lf = sum(len(ac.find_dropouts(0.3 * np.sin(2 * np.pi * f * t), sr, "hoch")) for f in (30, 41, 55, 82))
    check(lf == 0, f"{sr} Hz: Bass-Sinustöne ohne Fehlalarm ({lf})")

# Schnitt-Knackser: das Signal springt in einem Sample und läuft versetzt weiter (kein Impuls)
sr = 48000; t = np.arange(sr * 4) / sr; rng = np.random.default_rng(5)
mus = 0.15 * np.sin(2 * np.pi * 97 * t) + 0.1 * np.sin(2 * np.pi * 233 * t + 1) + 0.0003 * rng.standard_normal(len(t))
hits = 0
for k, at in enumerate((int(1.3 * sr), int(2.1 * sr), int(2.9 * sr))):
    x = mus.copy(); x[at:] += 0.02 * (-1) ** k
    fc = [d for s, _, d in ac.find_clicks(x, sr, "mittel") if abs(s - at) < 0.001 * sr]
    hits += bool(fc)
    if fc:
        lvl = float(fc[0].split(" dBFS")[0])
        check(abs(lvl - 20 * np.log10(0.02)) <= 1.5, f"Pegel des Sprungs {fc[0]} (soll ca. -34 dBFS)")
check(hits == 3, f"Sprung-Knackser erkannt {hits}/3")
# Sägezahn-Synth springt jede Periode: kein Knackser
t = np.arange(44100 * 4) / 44100
saw = sum(0.3 * (2 * ((t * f) % 1) - 1) for f in (55, 110)) / 2 + 0.05 * rng.standard_normal(len(t))
fp = len(ac.find_clicks(saw, 44100, "hoch"))
check(fp == 0, f"Sägezahn ohne Fehlalarm ({fp})")

print("Audio-Prüfung: alle OK" if fails == 0 else f"{fails} FEHLER")
sys.exit(1 if fails else 0)
