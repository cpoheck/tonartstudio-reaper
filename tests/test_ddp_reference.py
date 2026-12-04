import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _paths import *
"""Vergleicht den eigenen DDP-Schreiber byteweise mit cue2ddp-Referenzausgaben (ddp-reverse-eng/exp)."""
import lupa, os, re, sys

EXP = os.path.join(TESTS, "ref", "cue2ddp")
L = lupa.LuaRuntime(encoding=None)
L.globals()[b"SRC"] = SRC.encode()
W = L.execute(b'return dofile(SRC .. "/tonartstudio_DDP_ddpwrite.lua")')


def msf_to_sec(s):
    m, sec, f = (int(x) for x in s.split(":"))
    return (m * 60 + sec) * 75 + f


def parse(cue_path, audio_sectors):
    album = {"title": "", "performer": "", "songwriter": "", "composer": "", "arranger": "", "message": ""}
    tracks, upc, cur = [], "", None
    for line in open(cue_path, encoding="latin-1").read().splitlines():
        line = line.strip()
        m = re.match(r'(\w+)\s+(.*)$', line)
        if not m:
            continue
        cmd, arg = m.group(1), m.group(2)
        val = arg[1:arg.rfind('"')] if arg.startswith('"') else arg.split()[0]
        if cmd == "CATALOG":
            upc = val
        elif cmd == "TRACK":
            cur = {"isrc": "", "title": "", "performer": "", "songwriter": "", "composer": "", "arranger": "", "message": "",
                   "ctrl": 0, "idx": {}}
            tracks.append(cur)
        elif cmd in ("COMPOSER", "ARRANGER", "MESSAGE") and not EXTENDED:
            continue  # cue2ddp ignoriert diese Befehle
        elif cmd in ("TITLE", "PERFORMER", "SONGWRITER", "COMPOSER", "ARRANGER", "MESSAGE"):
            (cur if cur else album)[cmd.lower()] = val
        elif cmd == "ISRC":
            cur["isrc"] = val
        elif cmd == "FLAGS":
            for f in arg.split():
                cur["ctrl"] |= {"PRE": 1, "DCP": 2, "4CH": 8}.get(f, 0)
        elif cmd == "INDEX":
            n, t = arg.split()
            cur["idx"][int(n)] = msf_to_sec(t)
        elif cmd in ("REM", "FILE", "CDTEXTFILE"):
            if cmd == "CDTEXTFILE":
                return None
        else:
            return None
    if any(set(t["idx"]) - {0, 1} for t in tracks):
        return None  # Index 2+ unterstützen wir nicht
    off = 0 if 0 in tracks[0]["idx"] else 150
    lt = []
    for i, t in enumerate(tracks):
        d = {k: t[k] for k in ("isrc", "title", "performer", "songwriter", "composer", "arranger", "message", "ctrl")}
        d["idx1"] = t["idx"][1] + off
        if 0 in t["idx"] and i > 0:
            d["idx0"] = t["idx"][0] + off
        lt.append(L.table_from({k.encode(): (v.encode() if isinstance(v, str) else v) for k, v in d.items()}))
    spec = {b"upc": upc.encode(), b"leadout": audio_sectors + off, b"pregap": lt[0][b"idx1"],
            b"album": L.table_from({k.encode(): v.encode() for k, v in album.items()}),
            b"tracks": L.table_from(lt), b"pq_name": b"SD", b"language": 0x09}
    return spec


EXTENDED = False
ok = fail = skip = 0
for e in sorted(os.listdir(EXP)):
    d = os.path.join(EXP, e)
    out = os.path.join(d, "out")
    if not os.path.exists(os.path.join(out, "DDPMS")) or not os.path.exists(os.path.join(d, "input.cue")):
        skip += 1
        continue
    args = open(os.path.join(d, "run.args")).read().split()
    if not args or not args[0].isdigit():
        skip += 1
        continue
    with_text = "-t" in args
    unsupported = [a for a in args[1:] if a != "-t"]
    if unsupported:
        skip += 1
        continue
    spec = parse(os.path.join(d, "input.cue"), int(args[0]))
    if spec is None:
        skip += 1
        continue
    spec[b"cdtext"] = with_text
    files, order = W.build(L.table_from(spec))
    if files is None:
        print("  refused", e, [x.decode() for x in order.values()])
        skip += 1
        continue
    bad = []
    for name in ("DDPID", "DDPMS", "SD", "CDTEXT.BIN"):
        ref_p = os.path.join(out, name)
        mine = files[name.encode()] or b""
        if os.path.exists(ref_p):
            ref = open(ref_p, "rb").read()
            if mine != ref:
                bad.append(name)
        elif mine:
            bad.append(name + "(extra)")
    if bad and e.startswith("010-"):
        print("erw.", e, "(SCMS unterstützt der Editor nicht)")
    elif bad:
        fail += 1
        print("FAIL", e, bad)
    else:
        ok += 1
        print("ok  ", e)
print(f"\n{ok} identisch, {fail} abweichend, {skip} übersprungen")

# Erweiterter CD-Text (Komponist, Arrangeur, Message): 091 muss 092 (unabhängig kodierte CD-Text-Datei) entsprechen
EXTENDED = True
spec = parse(os.path.join(EXP, "091-cdtext-extended", "input.cue"), 1500)
spec[b"cdtext"] = True
files, order = W.build(L.table_from(spec))
ref = open(os.path.join(EXP, "092-ref-cdtext-extended", "out", "CDTEXT.BIN"), "rb").read()
same = files[b"CDTEXT.BIN"] == ref
print("091/092 CDTEXT mit Komponist:", "identisch" if same else "FAIL ABWEICHEND")
sys.exit(0 if fail == 0 and same and ok >= 40 else 1)
