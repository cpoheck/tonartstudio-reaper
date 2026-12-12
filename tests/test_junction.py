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

print("Übergang: alle OK" if fails == 0 else f"{fails} FEHLER")
sys.exit(1 if fails else 0)
