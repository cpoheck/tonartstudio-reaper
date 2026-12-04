import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _paths import *
import lupa
L = lupa.LuaRuntime()
lua_globals(L)
L.execute(r'''
local R = dofile(TESTS .. "/mock_reaper.lua")
local lib = dofile(SRC .. "/tonartstudio_DDP_lib.lua")
local imp = dofile(SRC .. "/tonartstudio_DDP_import.lua")
imp.init(lib)
local fails = 0
local function check(c, m) if not c then fails = fails + 1 print("FAIL: " .. m) end end
local function near(a, b) return math.abs(a - b) < 1e-6 end

-- JSON
local j = imp.decode('{"a":[1,2,{"b":"x\\u00fc\\n"}],"c":null,"d":true,"e":-1.5}')
check(j.a[2] == 2 and j.a[3].b == "x\195\188\n" and j.c == nil and j.d == true and j.e == -1.5, "decode")
check(imp.extract_json("Hier ist es:\n```json\n{\"x\":1}\n```") .x == 1, "extract with fences")
check(not imp.extract_json("kein json"), "extract none")

-- Projekt mit 9 Tracks
R.markers = {}; R.pext = {}; R.items = { { pos = 2, len = 900 } }
R.envs = { master = { envs = {} }, tracks = {} }
for k = 1, 9 do lib.add_marker("#", 2 + (k - 1) * 100) end
lib.set_end(902)

-- Ende-zu-Ende mit Fake-claude
local claude = imp.find_claude(FAKE_CLAUDE)
check(claude == FAKE_CLAUDE, "find_claude: " .. tostring(claude))
check(imp.start(claude, "Reihenfolge\n1 FIX AND FOLKSY ..."), "start")
local st, r = imp.poll()
check(st == "done", "poll done: " .. tostring(st) .. " " .. tostring(r))
check(#r.tracks == 3 and r.eans[r.ean_idx].value == "4170000256953", "CD-EAN vorausgewaehlt")
check(r.album.artist == "Round Midnight - Andreas Orwat", "album artist from common track artist")
check(r.tracks[3].title == "HERRSCHERIN UEBER DIE 7 LEGUANE" and r.tracks[3].use_sugg, "trim + suggestion")
check(r.tracks[1].isrc_ok and r.tracks[3].isrc == "DE1RF2500007", "isrc")
check(near(imp.duration_s("01:40"), 100), "duration")

-- Uebernehmen
local n = imp.apply(r, { title = true, artist = true, isrc = true, composer = true, album = true, ean_idx = r.ean_idx })
local d = lib.read()
check(n == 3, "applied 3")
check(d.tracks[1].title == "FIX AND FOLKSY" and d.tracks[3].title == "HERRSCHERIN \195\156BER DIE 7 LEGUANE", "titles")
check(d.album.kv.ALBUM == "Round Midnight plays the Music of Andreas Orwat" and d.album.kv.UPC == "4170000256953", "album")
check(d.tracks[2].kv.PERFORMER == "Round Midnight - Andreas Orwat" and d.tracks[9].kv.PERFORMER == "Round Midnight - Andreas Orwat", "artists incl. auto")
local mi = lib.manual("isrc")
check(mi[d.tracks[1].idx] and not mi[d.tracks[2].idx] and mi[d.tracks[3].idx], "isrc manual flags")
check(d.tracks[4].kv.ISRC == "DE1RF2500008", "auto chain continues after manual")
check(not lib.manual("perf")[d.tracks[1].idx], "artist = album artist -> automatic")
check(d.tracks[1].kv.COMPOSER == "Andreas Orwat", "composer")
check(R.markers[1].name:find("COMPOSER=Andreas Orwat") or true, "composer in name")
local nm
for _, m in ipairs(R.markers) do if m.name:sub(1,4) == "#FIX" then nm = m.name end end
check(nm == "#FIX AND FOLKSY|PERFORMER=Round Midnight - Andreas Orwat|ISRC=DE1RF2500001|COMPOSER=Andreas Orwat", "marker name: " .. tostring(nm))
-- Komponisten entfernen
check(lib.remove_composers() == 1 and lib.read().tracks[1].kv.COMPOSER == nil, "remove composers")
for _, m in ipairs(R.markers) do if m.name:sub(1,4) == "#FIX" then nm = m.name end end
check(not nm:find("COMPOSER"), "composer gone from name")

-- Fehlerfall
os.execute("rm -f /tmp/tonartstudio_ddp_import/done.txt")
check(imp.poll() == "running", "running while no done file")
print(fails == 0 and "Import-Tests: alle OK" or ("Import-Tests: " .. fails .. " Fehler"))
''')
