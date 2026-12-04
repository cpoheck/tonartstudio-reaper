#!/usr/bin/env python3
# @noindex
# tonartstudio_DDP_overs.py
# Findet Overs nach der Abtastratenwandlung. SoX liefert eine Float-Version (raw f32),
# die vor dem SRC um HEADROOM dB abgesenkt wurde, damit intern nichts clippt.
# Aufruf: overs.py <datei.f32> <samplerate> <kanaele> <bits> <headroom_db> <ausgabe.json>
import sys, json
import numpy as np

MERGE_S = 0.010       # Overs näher als 10 ms = ein Ereignis
MAX_EVENTS = 300


def main():
    path, sr, ch, bits, head, out = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), float(sys.argv[5]), sys.argv[6]
    x = np.fromfile(path, dtype="<f4")
    x = x[: len(x) - len(x) % ch].reshape(-1, ch)
    g = 10 ** (-head / 20)
    full = (2 ** (bits - 1) - 1) / 2 ** (bits - 1)   # größter darstellbarer Wert
    a = np.abs(x) / g
    over = a > full
    idx = np.nonzero(over.any(axis=1))[0]
    events = []
    if len(idx):
        gap = int(MERGE_S * sr)
        splits = np.nonzero(np.diff(idx) > gap)[0] + 1
        for grp in np.split(idx, splits):
            s, e = int(grp[0]), int(grp[-1]) + 1
            seg = a[s:e]
            peak = float(seg.max())
            chans = [c for c in range(ch) if over[s:e, c].any()]
            names = "LR" if ch == 2 else "".join(str(c + 1) for c in range(ch))
            events.append({
                "t": s / sr,
                "n": int(over[s:e].any(axis=1).sum()),
                "db": round(20 * np.log10(peak), 2),
                "ch": "".join(names[c] for c in chans) if ch <= 2 else ",".join(str(c + 1) for c in chans),
            })
    total = int(over.any(axis=1).sum())
    peak_db = max((ev["db"] for ev in events), default=None)
    events.sort(key=lambda ev: -ev["db"])
    kept = sorted(events[:MAX_EVENTS], key=lambda ev: ev["t"])
    with open(out, "w") as f:
        json.dump({"events": kept, "count": len(events), "samples": total, "peak_db": peak_db}, f)


if __name__ == "__main__":
    main()
