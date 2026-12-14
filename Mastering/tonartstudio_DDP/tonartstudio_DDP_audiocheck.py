#!/usr/bin/env python3
# @noindex
# tonartstudio_DDP_audiocheck.py
# Prüft Audiodateien (Mixe) auf Knackser, Dropouts, digitale Stille, Clipping und harte Schnitte.
# Aufruf: python3 tonartstudio_DDP_audiocheck.py <eingabe.json>
# Eingabe:  {"jobs":[{"path","item_pos","offset","length","rate","fadein","fadeout"}],
#            "checks":{"click":bool,"dropout":bool,"silence":bool,"clip":bool,"edge":bool},
#            "sensitivity":"niedrig"|"mittel"|"hoch", "progress":pfad, "out":pfad}
# Ausgabe:  {"findings":[{"t":sek_timeline,"type":str,"ch":str,"detail":str}], "errors":[str], "truncated":bool}

import json
import sys

try:
    import numpy as np
    import soundfile as sf
except Exception as e:  # Pakete fehlen
    print("MISSING: " + str(e))
    sys.exit(3)

SENS = {
    #            Klick-Faktor (x robuste Streuung), Untergrenze, Dropout-dB, Isolation, max. breite Samples
    #            (letzter Wert: Mindestanteil, den ein Impulsmodell am Vorhersagefehler erklaeren muss)
    "niedrig": (31.6, 0.004, 36.0, 4.0, 0.80),   # Klick >= 30 dB ueber Umgebung
    "mittel":  (15.8, 0.002, 30.0, 3.0, 0.70),   # >= 24 dB
    "hoch":    (7.9, 0.0007, 24.0, 2.5, 0.60),   # >= 18 dB
}
BLOCK_S = 20.0
OVERLAP_S = 0.25
MAX_FINDINGS = 500


def db(x):
    return 20.0 * np.log10(np.maximum(x, 1e-12))


def runs(mask):
    """Liefert (start, ende_exkl) aller True-Läufe."""
    if not mask.any():
        return []
    d = np.diff(mask.astype(np.int8))
    starts = list(np.where(d == 1)[0] + 1)
    ends = list(np.where(d == -1)[0] + 1)
    if mask[0]:
        starts.insert(0, 0)
    if mask[-1]:
        ends.append(len(mask))
    return list(zip(starts, ends))


def background(a, win):
    """Robuster lokaler Pegel: Median je Fenster, dann Median über Nachbarfenster."""
    n = len(a)
    nw = max(1, n // win)
    m = np.median(a[: nw * win].reshape(nw, win), axis=1)
    pad = np.pad(m, 4, mode="edge")
    stack = np.stack([pad[i: i + nw] for i in range(9)])
    m2 = np.median(stack, axis=0)
    bg = np.repeat(m2, win)
    if len(bg) < n:
        bg = np.concatenate([bg, np.full(n - len(bg), m2[-1])])
    return bg


def lpc(frame, order):
    """LPC-Koeffizienten (Autokorrelation + Levinson-Durbin). Liefert a mit a[0] = 1."""
    w = frame * np.hanning(len(frame))
    r = np.array([np.dot(w[: len(w) - k], w[k:]) for k in range(order + 1)])
    if r[0] <= 1e-12:
        return None
    r[0] *= 1.0001  # leichte Regularisierung
    a = np.zeros(order + 1)
    a[0] = 1.0
    e = r[0]
    for i in range(1, order + 1):
        acc = r[i] + np.dot(a[1:i], r[i - 1:0:-1])
        k = -acc / e
        a[1:i] = a[1:i] + k * a[i - 1:0:-1]
        a[i] = k
        e *= (1.0 - k * k)
        if e <= 0:
            return None
    return a


def residual(x, sr, order=24):
    """Vorhersagefehler über das ganze Signal, LPC je ~23-ms-Abschnitt."""
    hop = 1024
    n = len(x)
    e = np.zeros(n)
    for s in range(0, n, hop):
        lo, hi = max(0, s - hop // 2), min(n, s + hop + hop // 2)
        a = lpc(x[lo:hi], order)
        seg_lo = max(0, s - order)
        seg = x[seg_lo: min(n, s + hop)]
        if a is None or len(seg) <= order:
            continue
        res = np.convolve(seg, a)[: len(seg)]
        e[s: s + len(seg) - (s - seg_lo)] = res[s - seg_lo:]
    return e


def impulse_fit(x, e, j, sr, order=24, step=False):
    try:
        return _impulse_fit(x, e, j, sr, order, step)
    except (np.linalg.LinAlgError, ValueError, FloatingPointError):
        return 0.0   # Stelle nicht modellierbar: lieber verwerfen als die ganze Prüfung abbrechen


def _impulse_fit(x, e, j, sr, order=24, step=False):
    """Anteil der Fehlerenergie um j, den ein Impuls von 1-3 Samples erklaert (0..1).
    step=True: stattdessen ein Sprung (plus Impuls an derselben Stelle)."""
    lo, hi = max(0, j - 1024), min(len(x), j + 1024)
    a = lpc(x[lo:hi], order)
    if a is None:
        return 0.0
    gap = int(0.0015 * sr)
    s0, s1 = j - gap, j + gap
    if s0 < 0 or s1 > len(e):
        return 0.0
    win = e[s0:s1]
    tot = float(np.dot(win, win)) + 1e-18
    best = 0.0
    # Beginn des Impulses: erste Stelle kurz vor der Spitze, die deutlich hervorsticht
    pk = np.abs(e[j])
    starts = [t for t in range(j - 3, j + 1) if np.abs(e[t]) > pk / 3.0] or [j]
    for st in starts[:1]:
        for w in (() if step else (1, 2, 3)):
            cols = []
            for m in range(w):
                c = np.zeros(s1 - s0)
                o = st + m - s0
                ln = min(len(a), len(c) - o)
                if o < 0 or ln <= 0:
                    continue
                c[o:o + ln] = a[:ln]
                cols.append(c)
            if not cols:
                continue
            A = np.stack(cols, axis=1)
            coef, *_ = np.linalg.lstsq(A, win, rcond=None)
            r = win - A @ coef
            best = max(best, 1.0 - float(np.dot(r, r)) / tot)
        # Sprung (Schnitt ohne Blende): das Signal springt und laeuft versetzt weiter.
        # Im Vorhersagefehler ist das die Sprungantwort des Filters, cumsum(a), danach sum(a).
        o = st - s0
        if step and 0 <= o < s1 - s0:
            c = np.full(s1 - s0, float(np.sum(a)))
            c[:o] = 0.0
            ln = min(len(a), len(c) - o)
            c[o:o + ln] = np.cumsum(a)[:ln]
            imp = np.zeros(s1 - s0)
            imp[o:o + ln] = a[:ln]
            A = np.stack([c, imp], axis=1)
            coef, *_ = np.linalg.lstsq(A, win, rcond=None)
            r = win - A @ coef
            best = max(best, 1.0 - float(np.dot(r, r)) / tot)
    return best


def mad(v):
    return 1.4826 * np.median(np.abs(v)) + 1e-12


def find_clicks(x, sr, sens):
    k, floor, _, iso, min_expl = SENS[sens]
    out = []
    if len(x) < 4096:
        return out
    e = residual(x, sr)
    ae = np.abs(e)
    # grobe Vorauswahl gegen den robusten Pegel je 2048er-Abschnitt
    win = 2048
    nw = len(ae) // win
    if nw == 0:
        return out
    sig = 1.4826 * np.median(ae[: nw * win].reshape(nw, win), axis=1) + 1e-12
    sig = np.repeat(sig, win)
    sig = np.concatenate([sig, np.full(len(ae) - len(sig), sig[-1])])
    cand = np.where((ae > k * sig) & (ae > floor))[0]
    if len(cand) > 20000:
        cand = cand[np.argsort(ae[cand] / sig[cand])[-20000:]]
        cand.sort()
    core = int(0.0008 * sr)     # ein Knackser ist hoechstens ~0,8 ms lang
    side = int(0.006 * sr)      # Vergleichsbereich davor und danach
    gapc = int(0.0015 * sr)
    last = -10 ** 9
    for i in cand:
        if i - last < side:
            continue
        lo, hi = i - gapc - side, i + gapc + side
        if lo < 0 or hi > len(ae):
            continue
        before = e[lo: i - gapc]
        after = e[i + gapc: hi]
        s_loc = max(mad(before), mad(after))        # beide Seiten muessen ruhig sein
        peak_win = ae[i - core: i + core + 1]
        j = i - core + int(np.argmax(peak_win))
        peak = ae[j]
        if peak < k * s_loc:
            continue
        # nur kurz: ausserhalb des Kerns darf nichts in die Naehe der Spitze kommen
        ring = np.concatenate([ae[j - gapc - side: j - gapc], ae[j + gapc: j + gapc + side]])
        if len(ring) and ring.max() * iso > peak:
            continue
        # ein Knackser ist ein Impuls (1-3 Samples): der Vorhersagefehler an der Stelle muss sich
        # fast vollstaendig durch einen solchen Impuls erklaeren lassen (Rimshot, Becken: nein)
        if impulse_fit(x, e, j, sr) < min_expl:
            # Schnitt-Knackser (Sprung im Signal). Ein Synth-Saegezahn springt aber in jeder Periode:
            # also nur, wenn +-40 ms um die Stelle nichts Vergleichbares liegt.
            far = int(0.04 * sr)
            wide = np.concatenate([ae[max(0, j - far): j - gapc], ae[j + gapc: j + far]])
            if (len(wide) and wide.max() * 2.0 > peak) or impulse_fit(x, e, j, sr, step=True) < min_expl:
                continue
        last = j
        # Pegel: an der ersten gestoerten Stelle ist der Vorhersagefehler gleich der Stoerung (a[0] = 1),
        # also Amplitude des Impulses bzw. Hoehe des Sprungs. Dazu der Abstand zur Umgebung.
        out.append((j, "Klick", "%.0f dBFS (%+.0f dB)" % (db(peak), db(peak) - db(s_loc))))
    return out


def _abrupt(x, sr, s0, e0, bg_db, drop_db):
    """Echter Dropout: der Pegel springt innerhalb von Bruchteilen einer Millisekunde.
    Musikalische Lücken (abgedämpfte Note, Reverb-Ende) fallen über mehrere ms ab."""
    fh = max(1, int(0.00025 * sr))               # 0,25-ms-Fenster
    need = drop_db - 6.0

    def lv(a, b):
        seg = x[max(0, a): max(0, b)]
        if len(seg) == 0:
            return -200.0
        return float(db(np.sqrt(np.mean(seg ** 2))))

    # größten Pegelsprung am Anfang und am Ende im feinen Raster suchen
    best_in, a_in = -1e9, s0
    for k in range(-8, 9):
        a = s0 + k * fh
        step = lv(a - fh, a) - lv(a, a + fh)
        if step > best_in:
            best_in, a_in = step, a
    best_out, b_out = -1e9, e0
    for k in range(-8, 9):
        b = e0 + k * fh
        step = lv(b, b + fh) - lv(b - fh, b)
        if step > best_out:
            best_out, b_out = step, b
    sharp_in = best_in >= need and lv(a_in - fh, a_in) >= bg_db - 12.0
    sharp_out = best_out >= need and lv(b_out, b_out + fh) >= bg_db - 12.0
    if not (sharp_in or sharp_out):
        return False
    lo = a_in if sharp_in else s0
    hi = b_out if sharp_out and b_out > lo else max(e0, lo + fh)
    return lv(lo, hi) < bg_db - need


def find_dropouts(x, sr, sens):
    _, _, drop_db, _, _ = SENS[sens]
    out = []
    hop = max(1, int(0.002 * sr))
    n = len(x) // hop
    if n < 60:
        return out
    rms = np.sqrt(np.mean(x[: n * hop].reshape(n, hop) ** 2, axis=1))
    lvl = db(rms)
    ctx = 25
    pad = np.pad(lvl, ctx, mode="edge")
    # Umgebung: Median über ±50 ms
    stack = np.stack([pad[i: i + n] for i in range(2 * ctx + 1)])
    bgl = np.median(stack, axis=0)
    mask = (lvl < bgl - drop_db) & (bgl > -45.0)
    for s, e in runs(mask):
        dur = (e - s) * hop / sr
        if 0.001 <= dur <= 0.12:
            # muss danach zurückkehren (kein Track-Ende / Fade)
            after = lvl[e: e + 10]
            if len(after) and after.max() > bgl[s] - 10.0:
                if not _abrupt(x, sr, s * hop, e * hop, float(bgl[s]), drop_db):
                    continue  # weicher Übergang: musikalische Pause, kein Dropout
                depth = bgl[s] - lvl[s: e].min()
                txt = "%.0f ms, Stille" % (dur * 1000) if depth > 90 else "%.0f ms, -%.0f dB" % (dur * 1000, depth)
                out.append((s * hop, "Dropout", txt))
    return out


def find_silence(xs, sr):
    """Digitale Stille (exakt 0 auf allen Kanälen) mitten im Signal."""
    out = []
    z = np.all(xs == 0.0, axis=1)
    minlen = int(0.0005 * sr)
    for s, e in runs(z):
        if e - s < minlen or s == 0 or e >= len(z):
            continue
        before = xs[max(0, s - int(0.05 * sr)): s]
        after = xs[e: e + int(0.05 * sr)]
        if len(before) and len(after) and np.abs(before).max() > 0.003 and np.abs(after).max() > 0.003:
            out.append((s, "Digitale Stille", "%.1f ms" % ((e - s) / sr * 1000)))
    return out


def find_clipping(x, sr):
    out = []
    a = np.abs(x)
    # echtes Clipping an Vollaussteuerung
    for s, e in runs(a >= 0.9999):
        if e - s >= 3:
            out.append((s, "Clipping", "%d Samples" % (e - s)))
    # Flat-Top: gleiche Werte über mehrere Samples bei hohem Pegel
    same = np.concatenate([[False], (x[1:] == x[:-1]) & (a[1:] > 0.5)])
    for s, e in runs(same):
        if e - s >= 4 and a[s] < 0.9999:
            out.append((s - 1, "Flat-Top", "%d Samples bei %.1f dBFS" % (e - s + 1, db(a[s]))))
    return out


def group(findings, sr, gap_s=0.05):
    """Gleiche Fehlerart dicht beieinander zusammenfassen."""
    findings.sort(key=lambda f: (f[1], f[0]))
    out = []
    for f in findings:
        if out and out[-1][1] == f[1] and f[0] - out[-1][0] < gap_s * sr:
            continue
        out.append(f)
    return out


def build_concat(j):
    """Übergang aus den Quelldateien zusammensetzen: Teile [{path, offset, length} | {gap}] -> WAV in j["path"]."""
    parts, sr, ch = [], None, None
    for seg in j["concat"]:
        if "path" in seg:
            info = sf.info(seg["path"])
            if sr is None:
                sr, ch = info.samplerate, info.channels
            elif info.samplerate != sr or info.channels != ch:
                raise ValueError("Übergang: Dateien mit unterschiedlicher Rate/Kanalzahl")
            with sf.SoundFile(seg["path"]) as f:
                f.seek(max(0, int(round(seg["offset"] * sr))))
                parts.append(f.read(int(round(seg["length"] * sr)), dtype="float64", always_2d=True))
        else:
            parts.append(None)
    for i, p in enumerate(parts):   # Lücken als Stille (Rate erst jetzt bekannt)
        if p is None:
            parts[i] = np.zeros((int(round(j["concat"][i]["gap"] * sr)), ch))
    x = np.concatenate(parts)
    sf.write(j["path"], x, sr, subtype="FLOAT")
    j["length"] = len(x) / sr


def main():
    cfg = json.load(open(sys.argv[1], encoding="utf-8"))
    jobs = cfg.get("jobs", [])
    checks = cfg.get("checks", {})
    sens = cfg.get("sensitivity", "mittel")
    if sens not in SENS:
        sens = "mittel"
    prog = cfg.get("progress")
    result = {"findings": [], "errors": [], "truncated": False}
    total = sum(max(0.0, j.get("length", 0) * j.get("rate", 1.0)) for j in jobs) or 1.0
    done = 0.0

    def progress(v):
        if prog:
            try:
                with open(prog, "w") as f:
                    f.write("%.4f" % min(1.0, v))
            except Exception:
                pass

    for j in jobs:
        if "concat" in j:
            try:
                build_concat(j)
            except Exception as e:
                result["errors"].append("Übergang bei %.2f s: %s" % (j.get("item_pos", 0), e))
                continue
        path = j["path"]
        rate = j.get("rate", 1.0) or 1.0
        try:
            info = sf.info(path)
        except Exception as e:
            result["errors"].append("%s: %s" % (path, e))
            done += j.get("length", 0) * rate
            continue
        sr = info.samplerate
        start = int(max(0.0, j.get("offset", 0.0)) * sr)
        stop = min(info.frames, start + int(j.get("length", 0) * rate * sr))
        names = ["L", "R"] if info.channels == 2 else ["K%d" % (c + 1) for c in range(info.channels)]

        def to_tl(sample):
            return j["item_pos"] + ((sample / sr) - j.get("offset", 0.0)) / rate

        # Harte Schnitte am Item-Anfang/-Ende (kein Fade, Signal vorhanden)
        if checks.get("edge", True):
            with sf.SoundFile(path) as f:
                n = int(0.0007 * sr)
                if j.get("fadein", 0) < 0.0005 and start > 0:
                    f.seek(start)
                    head = f.read(n, dtype="float64", always_2d=True)
                    if len(head) and np.abs(head[:4]).max() > 0.01:
                        result["findings"].append({"t": j["item_pos"], "type": "Harter Schnitt",
                                                   "ch": "", "detail": "Anfang ohne Fade, %.0f dBFS" % db(np.abs(head[:4]).max())})
                if j.get("fadeout", 0) < 0.0005 and stop < info.frames:
                    f.seek(max(0, stop - n))
                    tail = f.read(n, dtype="float64", always_2d=True)
                    if len(tail) and np.abs(tail[-4:]).max() > 0.01:
                        result["findings"].append({"t": j["item_pos"] + j.get("length", 0), "type": "Harter Schnitt",
                                                   "ch": "", "detail": "Ende ohne Fade, %.0f dBFS" % db(np.abs(tail[-4:]).max())})

        block = int(BLOCK_S * sr)
        ov = int(OVERLAP_S * sr)
        pos = start
        with sf.SoundFile(path) as f:
            while pos < stop:
                rs = max(start, pos - ov)
                re_ = min(stop, pos + block + ov)
                f.seek(rs)
                xs = f.read(re_ - rs, dtype="float64", always_2d=True)
                bad = ~np.isfinite(xs)
                if bad.any():   # z. B. kaputte Float-Datei: Stellen nullen, melden, weiterprüfen
                    result["errors"].append("%s: %d ungültige Samples (NaN/Inf) bei %.2f s" % (
                        path, int(bad.sum()), to_tl(rs + int(np.argmax(bad.any(axis=1))))))
                    xs = np.where(bad, 0.0, xs)
                found = []
                for c in range(xs.shape[1]):
                    x = xs[:, c]
                    ch = names[c] if c < len(names) else str(c + 1)
                    if checks.get("click", True):
                        found += [(s, t, d, ch) for s, t, d in find_clicks(x, sr, sens)]
                    if checks.get("dropout", True):
                        found += [(s, t, d, ch) for s, t, d in find_dropouts(x, sr, sens)]
                    if checks.get("clip", True):
                        found += [(s, t, d, ch) for s, t, d in find_clipping(x, sr)]
                if checks.get("silence", True):
                    found += [(s, t, d, "") for s, t, d in find_silence(xs, sr)]
                for s, t, d, ch in found:
                    abs_s = rs + s
                    if pos <= abs_s < min(stop, pos + block):   # Überlappung nicht doppelt zählen
                        result["findings"].append({"t": to_tl(abs_s), "type": t, "ch": ch, "detail": d})
                pos += block
                done += (min(stop, pos) - (pos - block)) / sr
                progress(done / total)

    # zusammenfassen und begrenzen
    fl = sorted(result["findings"], key=lambda f: (f["type"], f["t"]))
    merged = []
    for f in fl:
        if merged and merged[-1]["type"] == f["type"] and abs(f["t"] - merged[-1]["t"]) < 0.05:
            if f["ch"] and f["ch"] not in merged[-1]["ch"]:
                merged[-1]["ch"] = (merged[-1]["ch"] + "+" + f["ch"]).strip("+")
            continue
        merged.append(dict(f))
    # Klick-Meldungen, die nur Nebeneffekt eines anderen Fehlers sind, entfernen
    others = [f["t"] for f in merged if f["type"] != "Klick"]
    merged = [f for f in merged if f["type"] != "Klick" or all(abs(f["t"] - o) > 0.03 for o in others)]
    merged.sort(key=lambda f: f["t"])
    if len(merged) > MAX_FINDINGS:
        merged = merged[:MAX_FINDINGS]
        result["truncated"] = True
    result["findings"] = merged
    progress(1.0)
    with open(cfg["out"], "w", encoding="utf-8") as f:
        json.dump(result, f, ensure_ascii=False)


if __name__ == "__main__":
    main()
