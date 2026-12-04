import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _paths import *
import lupa
L = lupa.LuaRuntime()
lua_globals(L)
L.execute(r'''
local R = dofile(TESTS .. "/mock_reaper.lua")

local lib = dofile(SRC .. "/tonartstudio_DDP_lib.lua")
local fails = 0
local function check(c, m) if not c then fails = fails + 1 print("FAIL: " .. m) end end
local function near(a, b) return math.abs(a - b) < 1e-6 end
local function setup()
  local A = { pos = 5.0,   len = 100, name = "01 - Wabernde Masse.wav" }
  local B = { pos = 107.0, len = 80,  name = "02_Inside C #1.wav" }
  local C = { pos = 186.9, len = 60,  name = "Track3_master.aif" }   -- Crossfade mit B
  R.items = { A, B, C }
  R.envs = { master = { envs = {} }, tracks = { { envs = {}, items = { A, B, C } } } }
  R.pext = {}
  R.markers = {
    { isrgn=false, pos=2,   rgnend=0, name="#Alt Eins|ISRC=DEA122400001", idx=1, color=0 },
    { isrgn=false, pos=50,  rgnend=0, name="#Track 2", idx=2, color=0 },
    { isrgn=false, pos=40,  rgnend=0, name="!", idx=3, color=0 },
    { isrgn=false, pos=300, rgnend=0, name="@ALBUM=X|PERFORMER=Band", idx=4, color=0 },
    { isrgn=false, pos=20,  rgnend=0, name="Notiz", idx=5, color=0 },
  }
  lib.set_manual("isrc", 1, true)
  return A, B, C
end
local o = { pre = 0.2, post = 0.5, pauses = true, cdend = true, keep_meta = true, names = true, merge = false, align = true }

-- Standardfall
local A, B, C = setup()
local info = lib.auto_markers(o)
local d = lib.read()
check(info and info.tracks == 3, "3 tracks")
check(near(d.tracks[1].pos, 2), "track 1 at 2 s: " .. d.tracks[1].pos)
local shift = 2 - lib.q(5.0 - 0.2)
check(near(A.pos, 5.0 + shift) and near(B.pos, 107 + shift), "items shifted with alignment")
check(near(d.tracks[2].pos, lib.q(107 - 0.2) + shift), "track 2 = item start - pre")
check(d.tracks[2].pause and near(d.tracks[2].pause.pos, lib.q(105 + 0.5) + shift), "pause at end of item 1 + post")
check(d.tracks[3].pause == nil, "no pause at crossfade")
check(info.pauses == 1, "one pause")
check(d.cdend and near(d.cdend.pos, lib.q(246.9 + 0.5) + shift), "cd end")
check(d.tracks[1].pause and near(d.tracks[1].pause.pos, 0), "pause at 0 for track 1")
check(d.tracks[1].title == "Alt Eins" and d.tracks[1].kv.ISRC == "DEA122400001", "meta kept track 1")
check(d.tracks[2].title == "Inside C #1", "generic title replaced by item name: " .. d.tracks[2].title)
check(d.tracks[3].title == "Track3_master", "item name cleaned: " .. d.tracks[3].title)
check(d.tracks[2].kv.ISRC == "DEA122400002" and d.tracks[3].kv.ISRC == "DEA122400003", "isrc chain via sync")
check(lib.manual("isrc")[d.tracks[1].idx], "manual flag remapped")
check(d.tracks[3].kv.PERFORMER == "Band", "artist from album")
local notiz, album = false, false
for _, m in ipairs(R.markers) do if m.name == "Notiz" then notiz = true end if m.name:sub(1,1) == "@" then album = true end end
check(notiz and album, "other markers untouched")
for _, m in ipairs(R.markers) do if lib.is_ours(m.name) then check(lib.on_grid(m.pos), "on grid " .. m.name) end end

-- Zusammenfassen
setup()
o.merge = true
info = lib.auto_markers(o)
check(info.tracks == 2, "merge: 2 tracks")
o.merge = false

-- Ohne Pausen / ohne CD-Ende / ohne Ausrichtung / ohne Metadaten
A, B, C = setup()
info = lib.auto_markers({ pre = 0, post = 0, pauses = false, cdend = false, keep_meta = false, names = false, merge = false, align = false })
d = lib.read()
check(near(d.tracks[1].pos, 5) and near(A.pos, 5), "no align")
check(#d.pauses == 1 and near(d.pauses[1].pos, 0), "only pause at 0")
check(d.cdend == nil, "no cd end")
check(d.tracks[1].title == "Track 1" and d.tracks[1].kv.ISRC == nil, "no meta")

-- Markierte Items haben Vorrang
A, B, C = setup()
B.sel = true
info = lib.auto_markers(o)
check(info.tracks == 1 and info.src:find("markierte"), "selected items as source")
B.sel = nil

-- Namen
check(lib.clean_item_name("03) Song.wav") == "Song" and lib.clean_item_name("1. Song") == "Song" and lib.clean_item_name("Song 2.wav") == "Song 2", "clean names")

-- Keine Items
R.items = {}; R.envs.tracks = { { envs = {}, items = {} } }
check(not lib.auto_markers(o), "no items -> error")
print(fails == 0 and "Auto-Marker-Tests: alle OK" or ("Auto-Marker-Tests: " .. fails .. " Fehler"))
''')
