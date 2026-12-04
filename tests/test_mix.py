import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _paths import *
import lupa
L = lupa.LuaRuntime()
lua_globals(L)
L.execute(r'''
local R = dofile(TESTS .. "/mock_reaper.lua")

local lib = dofile(SRC .. "/tonartstudio_DDP_lib.lua")
local imp = dofile(SRC .. "/tonartstudio_DDP_import.lua"); imp.init(lib)
local mix = dofile(SRC .. "/tonartstudio_DDP_mix.lua"); mix.init(lib)
local fails = 0
local function check(c, m) if not c then fails = fails + 1 print("FAIL: " .. m) end end
local function near(a, b) return math.abs(a - b) < 1e-6 end

R.dirfiles = {
  "FIX AND FOLKSY_R02_251001.wav", "FIX AND FOLKSY_R03_251009.wav",
  "Big Bang Blues R01 20251002.wav",
  "Herrscherin ueber die 7 Leguane_R2_2025-10-03.wav", "Herrscherin ueber die 7 Leguane_R1_2025-09-30.wav",
  ".DS_Store", "notes.txt",
}
R.flen = { ["FIX AND FOLKSY_R03_251009.wav"] = 250.5, ["Big Bang Blues R01 20251002.wav"] = 300.2, ["Herrscherin ueber die 7 Leguane_R2_2025-10-03.wav"] = 180 }
local files = mix.list("/mixe")
check(#files == 5, "5 audio files (no .DS_Store/txt): " .. #files)

-- Labelcopy-Ergebnis (wie aus Claude), ohne Dateizuordnung
local r = imp.normalize({ album = { title = "RM plays Orwat", artist = "Round Midnight - Andreas Orwat", ean = { { value = "4170000256953", kind = "CD" } } },
  tracks = {
    { n = 1, title = "FIX AND FOLKSY", isrc = "DE1RF2500001" },
    { n = 2, title = "BIG BANG BLUES", isrc = "DE1RF2500002" },
    { n = 3, title = "HERRSCHERIN UEBER DIE 7 LEGUANE", title_suggestion = "HERRSCHERIN ÜBER DIE 7 LEGUANE", isrc = "DE1RF2500007" } } })
local titles = {}
for i, t in ipairs(r.tracks) do titles[i] = (t.use_sugg and t.suggestion) or t.title end
local res = mix.match(titles, files)
check(res[1].file.file == "FIX AND FOLKSY_R03_251009.wav", "newest revision R03")
check(res[2].file.file == "Big Bang Blues R01 20251002.wav", "big bang")
check(res[3].file.file == "Herrscherin ueber die 7 Leguane_R2_2025-10-03.wav", "umlaut match R2")
check(#res[1].candidates >= 2, "candidates listed")

-- Claude-Zuordnung hat Vorrang (aeltere Revision gewaehlt)
local res2 = mix.match(titles, files, { "FIX AND FOLKSY_R02_251001.wav" })
check(res2[1].file.file == "FIX AND FOLKSY_R02_251001.wav" and res2[1].source == "claude", "claude override")
local res3 = mix.match(titles, files, { "gibt es nicht.wav" })
check(res3[1].file.file == "FIX AND FOLKSY_R03_251009.wav", "invalid claude file ignored")

-- Platzieren + Auto-Marker + Labelcopy in einem Block (wie im Editor)
R.markers = {}; R.pext = {}; R.items = {}
R.envs = { master = { envs = {} }, tracks = {} }
local paths, names = {}, {}
for i, m in ipairs(res) do paths[i] = "/mixe/" .. m.file.file; names[i] = titles[i] end
local ao = lib.auto_settings(); ao.keep_meta, ao.names, ao.align = false, true, true
lib.undo_block("test", function()
  local n = mix.place(paths, lib.FIRST_START + ao.pre, 2, false, names)
  check(n == 3, "placed 3")
  reaper.SelectAllMediaItems(0, false)
  lib.auto_markers(ao)
  imp.apply(r, { title = true, artist = true, isrc = true, composer = true, album = true, ean_idx = r.ean_idx })
end)
local tr = R.envs.tracks[1]
check(#tr.items == 3, "3 items on track 1")
check(near(tr.items[1].pos, 2 + ao.pre), "first item at 2 s + pre")
check(near(tr.items[2].pos, tr.items[1].pos + 250.5 + 2), "gap 2 s")
check(near(tr.items[3].pos, tr.items[2].pos + 300.2 + 2), "gap 2 s (2)")
local d = lib.read()
check(#d.tracks == 3 and near(d.tracks[1].pos, 2), "track 1 marker at 2 s")
check(d.tracks[3].title == "HERRSCHERIN ÜBER DIE 7 LEGUANE" and d.tracks[2].kv.ISRC == "DE1RF2500002", "labelcopy applied")
check(d.album.kv.UPC == "4170000256953" and d.cdend ~= nil, "album + cd end")
check(tr.items[1].name == "FIX AND FOLKSY", "take name = title")

-- Ohne Labelcopy: Reihenfolge nach Nummer
R.dirfiles = { "02 Zwei_R01.wav", "01 Eins_R02.wav", "01 Eins_R01.wav", "Bonus.wav", "10 Zehn.wav" }
local songs = mix.default_order(mix.songs(mix.list("/x")))
check(songs[1].files[1].file == "01 Eins_R02.wav" and songs[2].key == "zwei" and songs[3].key == "zehn" and songs[4].key == "bonus", "default order by number then alpha")
check(songs[1].files[1].pretty == "Eins", "pretty title")
print(fails == 0 and "Mix-Tests: alle OK" or ("Mix-Tests: " .. fails .. " Fehler"))
''')
