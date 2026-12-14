"""Audio-Prüfung am Item-Übergang: Knackser genau am Schnitt wird über das Spursignal gefunden."""
import sys, os, json, subprocess
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _paths import *
import numpy as np
import lupa

sr = 48000
t = np.arange(sr * 2) / sr
rng = np.random.default_rng(7)
sig = 0.15 * np.sin(2 * np.pi * 97 * t) + 0.1 * np.sin(2 * np.pi * 233 * t + 1) + 0.0003 * rng.standard_normal(len(t))
cut = 1.0
sig[int(cut * sr):] += 0.02      # Sprung genau am Übergang der beiden Items

L = lupa.LuaRuntime()
lua_globals(L)
L.globals().SIG = L.table_from(list(np.repeat(sig, 2)))   # Stereo, verschachtelt
L.globals().SR = sr
L.globals().CUT = cut
L.execute(r'''
dofile(TESTS .. "/mock_reaper.lua")
function reaper.new_array(n)
  local a = {}
  a.table = function() local t = {} for i = 1, n do t[i] = a[i] or 0 end return t end
  a.clear = function() for i = 1, n do a[i] = 0 end end
  return a
end
TR = {}
function reaper.GetMediaItem_Track() return TR end
function reaper.GetActiveTake(it) return it end
function reaper.TakeIsMIDI() return false end
function reaper.GetMediaItemTake_Source(t) return t end
function reaper.GetMediaSourceSampleRate() return SR end
function reaper.GetMediaSourceNumChannels() return 2 end
function reaper.CreateTrackAudioAccessor() return {} end
function reaper.DestroyAudioAccessor() end
function reaper.GetAudioAccessorSamples(_, sr, ch, t0, n, buf)
  local s0 = math.floor(t0 * sr + 0.5)
  for i = 1, n * ch do buf[i] = SIG[s0 * ch + i] or 0 end
  return 1
end
chk = dofile(SRC .. "/tonartstudio_DDP_check.lua")
chk.TMP = WORK .. "/junction"   -- nicht der echte Temp-Ordner: ein laufendes REAPER schreibt dort
JOBS = chk.junction_jobs({ { pos = 0, len = CUT }, { pos = CUT, len = 1.0 } })
JOBS_JSON = chk.encode({ jobs = JOBS, checks = { click = true, dropout = true, silence = true, clip = true, edge = true },
                         sensitivity = "mittel", out = WORK .. "/junction_out.json" })
''')
g = L.globals()
fails = 0
def check(c, m):
    global fails
    print(("ok   " if c else "FAIL ") + m)
    fails += 0 if c else 1

check(len(g.JOBS) == 1, f"ein Übergang erkannt ({len(g.JOBS)})")
cfg = os.path.join(WORK, "junction_in.json")
open(cfg, "w").write(g.JOBS_JSON)
subprocess.run([sys.executable, os.path.join(SRC, "tonartstudio_DDP_audiocheck.py"), cfg], check=True)
res = json.load(open(os.path.join(WORK, "junction_out.json")))
clicks = [f for f in res["findings"] if f["type"] == "Klick"]
check(any(abs(f["t"] - cut) < 0.001 for f in clicks), f"Klick am Übergang gefunden: {[round(f['t'], 4) for f in clicks]}")

L.execute(r'''
-- je Frame (Anzeige im Fenster) darf nichts gelesen oder geschrieben werden, sonst ueberschreibt der Editor
-- die Uebergangs-WAVs, waehrend Python sie liest
local A, B = { pos = 0, len = CUT, path = "/x/a.wav" }, { pos = CUT, len = 1.0, path = "/x/b.wav" }
TR.items = { A, B }
reaper.CountTracks = function() return 1 end
reaper.GetTrack = function() return TR end
reaper.CountSelectedMediaItems = function() return 0 end
ACC_CALLS = 0
local orig = reaper.CreateTrackAudioAccessor
reaper.CreateTrackAudioAccessor = function(...) ACC_CALLS = ACC_CALLS + 1 return orig(...) end
N_FRAME = #chk.jobs(false)
N_START = #chk.jobs(false, true)
''')
check(g.N_FRAME == 2 and g.N_START == 3 and g.ACC_CALLS == 1,
      f"Übergänge nur beim Start gelesen (je Frame {g.N_FRAME} Jobs, beim Start {g.N_START}, Accessor {g.ACC_CALLS}x)")

# leere done.txt (Shell hat die Datei angelegt, den Exit-Code noch nicht geschrieben) = läuft noch
L.execute(r'''
os.execute("mkdir -p '" .. chk.TMP .. "'")
local f = io.open(chk.TMP .. "/done.txt", "w"); f:close()
POLL_EMPTY = chk.poll()
f = io.open(chk.TMP .. "/pipdone.txt", "w"); f:close()
PIP_EMPTY = chk.install_poll()
os.remove(chk.TMP .. "/done.txt"); os.remove(chk.TMP .. "/pipdone.txt")
''')
check(g.POLL_EMPTY == "running" and g.PIP_EMPTY is None, f"leere done.txt = läuft noch ({g.POLL_EMPTY}, {g.PIP_EMPTY})")

# Accessor liefert Speichermüll (NaN, riesige Werte): Übergang überspringen und melden, nicht prüfen
L.execute(r'''
local orig = reaper.GetAudioAccessorSamples
reaper.GetAudioAccessorSamples = function(acc, sr, ch, t0, n, buf)
  orig(acc, sr, ch, t0, n, buf); buf[100] = 0/0; buf[101] = 5.6e20; return 1
end
GARBAGE_JOBS = #chk.junction_jobs({ { pos = 0, len = CUT }, { pos = CUT, len = 1.0 } })
GARBAGE_SKIPPED = chk.junction_skipped[1]
reaper.GetAudioAccessorSamples = orig
''')
check(g.GARBAGE_JOBS == 0 and g.GARBAGE_SKIPPED == cut, f"ungültige Accessor-Daten übersprungen ({g.GARBAGE_JOBS} Jobs, gemeldet bei {g.GARBAGE_SKIPPED})")

# Accessor liefert Müll, Items stoßen hart aneinander: Übergang aus den Quelldateien zusammensetzen
import soundfile as sf
pa, pb = os.path.join(WORK, "junction_a.wav"), os.path.join(WORK, "junction_b.wav")
st = np.repeat(sig, 2).reshape(-1, 2)
sf.write(pa, st[:int(cut * sr)], sr, subtype="PCM_24"); sf.write(pb, st[int(cut * sr):], sr, subtype="PCM_24")
L.globals().PA, L.globals().PB = pa, pb
L.execute(r'''
local orig = reaper.GetAudioAccessorSamples
reaper.GetAudioAccessorSamples = function(acc, sr, ch, t0, n, buf)
  orig(acc, sr, ch, t0, n, buf); buf[100] = 0/0; return 1
end
CJOBS = chk.junction_jobs({ { pos = 0, len = CUT, path = PA }, { pos = CUT, len = 1.0, path = PB } })
CSKIP = #chk.junction_skipped
CJSON = chk.encode({ jobs = CJOBS, checks = { click = true, dropout = true, silence = true, clip = true, edge = true },
                     sensitivity = "mittel", out = WORK .. "/junction_concat_out.json" })
reaper.GetAudioAccessorSamples = orig
''')
check(len(g.CJOBS) == 1 and g.CSKIP == 0 and g.CJOBS[1].concat is not None, f"Ausweg über Quelldateien ({len(g.CJOBS)} Jobs, {g.CSKIP} übersprungen)")
cfg3 = os.path.join(WORK, "junction_concat.json"); open(cfg3, "w").write(g.CJSON)
subprocess.run([sys.executable, os.path.join(SRC, "tonartstudio_DDP_audiocheck.py"), cfg3], check=True)
res3 = json.load(open(os.path.join(WORK, "junction_concat_out.json")))
c3 = [f for f in res3["findings"] if f["type"] == "Klick"]
check(not res3["errors"] and any(abs(f["t"] - cut) < 0.001 for f in c3), f"Klick am Übergang aus Quelldateien: {[round(f['t'], 4) for f in c3]} {res3['errors']}")

# Python: Float-Datei mit NaN/Inf bricht die Prüfung nicht ab
import soundfile as sf
bad = np.repeat(sig[:sr], 2).reshape(-1, 2).copy(); bad[12000:12010] = np.nan; bad[20000:20005] = 1e22
bp = os.path.join(WORK, "junction_bad.wav"); sf.write(bp, bad.astype(np.float32), sr, subtype="FLOAT")
cfg2 = os.path.join(WORK, "junction_bad.json")
json.dump({"jobs": [{"path": bp, "item_pos": 0, "offset": 0, "length": 1.0, "rate": 1, "fadein": 1, "fadeout": 1}],
           "checks": {"click": True, "dropout": True, "silence": True, "clip": True, "edge": True},
           "sensitivity": "hoch", "out": os.path.join(WORK, "junction_bad_out.json")}, open(cfg2, "w"))
r2 = subprocess.run([sys.executable, os.path.join(SRC, "tonartstudio_DDP_audiocheck.py"), cfg2], capture_output=True, text=True)
res2 = json.load(open(os.path.join(WORK, "junction_bad_out.json"))) if r2.returncode == 0 else {}
check(r2.returncode == 0 and any("NaN/Inf" in e for e in res2.get("errors", [])),
      f"NaN in Datei: kein Abbruch, gemeldet ({r2.returncode}, {res2.get('errors')}) {r2.stderr[-300:]}")

print("Übergang: alle OK" if fails == 0 else f"{fails} FEHLER")
sys.exit(1 if fails else 0)
