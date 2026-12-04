import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _paths import *
import glob, os, sys, lupa

TESTS = os.path.dirname(os.path.abspath(__file__))

# 1. Syntax aller Skripte
bad = 0
for f in sorted(glob.glob(SRC + "/*.lua")):
    lua = lupa.LuaRuntime()
    lua_globals(lua)
    code = open(f, encoding="utf-8").read()
    ok, err = lua.execute("return function(src, name) local f, e = load(src, '@'..name) return f ~= nil, e end")(code, f)
    if not ok:
        bad += 1
        print("SYNTAXFEHLER", f, err)
print("Syntax:", "OK" if bad == 0 else f"{bad} Fehler")

LUA_TESTS = r'''
local R = dofile(TESTS .. "/mock_reaper.lua")
local lib = dofile(SRC .. "/tonartstudio_DDP_lib.lua")
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1 print("FAIL: " .. msg) end end
local function near(a, b) return math.abs(a - b) < 1e-9 end

-- Parse / Build
local e = lib.parse("#First Track Title|PERFORMER=Band Name|ISRC=XYZXY1234567")
check(e.title == "First Track Title" and e.kv.PERFORMER == "Band Name" and e.kv.ISRC == "XYZXY1234567", "parse track")
check(lib.build(e) == "#First Track Title|PERFORMER=Band Name|ISRC=XYZXY1234567", "build track roundtrip")
local a = lib.parse("@ALBUM=My Album|PERFORMER=Band Name|SONGWRITER=X|UPC=123456789012|GENRE=Rock Music|LANGUAGE=English")
check(a.kv.ALBUM == "My Album" and a.kv.UPC == "123456789012", "parse album")
check(lib.build(a) == "@ALBUM=My Album|PERFORMER=Band Name|SONGWRITER=X|UPC=123456789012|GENRE=Rock Music|LANGUAGE=English", "build album roundtrip")
local x = lib.parse("#T|ISRC=AAAAA1111111|COMPOSER=Zorn|PERFORMER=P")
check(lib.build(x) == "#T|PERFORMER=P|ISRC=AAAAA1111111|COMPOSER=Zorn", "build keeps extra keys, template order")
x.title = "A|B"
check(lib.build(x):sub(1, 5) == "#A-B|", "pipe in title sanitised")
check(lib.build(lib.parse("!")) == "!", "pause roundtrip")

-- ISRC / UPC
check(lib.isrc_ok(lib.norm_isrc("de-a12-24-00001")), "isrc ok with hyphens")
check(not lib.isrc_ok("DEA1224000"), "isrc too short")
check(lib.upc_ok("4006381333931"), "EAN-13 ok")
check(not lib.upc_ok("4006381333932"), "EAN-13 bad checksum")
check(lib.upc_ok("036000291452"), "UPC-A ok")
check(not lib.upc_ok("12345"), "upc length")

-- Frames
check(lib.fmt_cd(2) == "00:02:00", "fmt 2s")
check(lib.fmt_cd(61 + 10/75) == "01:01:10", "fmt 1:01:10")
check(lib.on_grid(lib.q(12.3456)), "quantise on grid")
check(not lib.on_grid(12.3456), "off grid detected")

-- Read / Zuordnung Pausen
R.markers = {
  { isrgn=false, pos=0,   rgnend=0, name="!", idx=1, color=0 },
  { isrgn=false, pos=2,   rgnend=0, name="#One|PERFORMER=P", idx=2, color=0 },
  { isrgn=false, pos=100, rgnend=0, name="!", idx=3, color=0 },
  { isrgn=false, pos=102, rgnend=0, name="#Two", idx=4, color=0 },
  { isrgn=false, pos=200, rgnend=0, name="#Three", idx=5, color=0 },
  { isrgn=false, pos=300, rgnend=0, name="@ALBUM=X", idx=6, color=0 },
  { isrgn=false, pos=50,  rgnend=0, name="Notiz", idx=7, color=0 },
  { isrgn=true,  pos=150, rgnend=160, name="Region", idx=1, color=0 },
}
-- drei Spuren: Mix, Master A, Master B
R.items = {}
for _, p in ipairs({2, 102, 200}) do
  for tr = 1, 3 do R.items[#R.items + 1] = { pos = p, len = 90, tr = tr } end
end
R.envs = { master = { envs = {} }, tracks = { { envs = { { { t = 1, v = 0 }, { t = 150, v = 1 } } } } } }

local d = lib.read()
check(#d.tracks == 3 and #d.pauses == 2 and d.album ~= nil, "read counts")
check(near(d.tracks[1].pregap, 2) and near(d.tracks[2].pregap, 2) and near(d.tracks[3].pregap, 0), "pregaps")
check(#d.orphans == 0, "no orphans")

-- shift_after: ab Track 2 um +1 s
local ok, locked = lib.shift_after(102 - 1e-6, 1)
check(ok and locked == 0, "shift ok")
local function marker(idx, rgn)
  for _, m in ipairs(R.markers) do if m.idx == idx and m.isrgn == (rgn or false) then return m end end
end
check(near(marker(3).pos, 100), "pause before start not moved")
check(near(marker(4).pos, 103) and near(marker(5).pos, 201) and near(marker(6).pos, 301), "later markers moved")
check(near(marker(7).pos, 50), "earlier marker untouched")
check(near(marker(1, true).pos, 151) and near(marker(1, true).rgnend, 161), "region moved")
local moved = 0
for _, it in ipairs(R.items) do if near(it.pos, 103) or near(it.pos, 201) then moved = moved + 1 end end
check(moved == 6, "items on all three tracks moved: " .. moved)
check(near(R.envs.tracks[1].envs[1][2].t, 151) and near(R.envs.tracks[1].envs[1][1].t, 1), "envelope points")

-- gesperrtes Item
R.items[9].lock = 1
ok, locked = lib.shift_after(150, 1/75)
check(ok and locked == 1, "locked counted")
R.items[9].lock = 0

-- Abbruch vor Projektanfang
ok = lib.shift_after(0, -5)
check(not ok, "abort before zero")

-- add_marker: Quantisierung und Duplikat
R.markers = {}
lib.add_marker("#", 0)
local r1 = lib.add_marker("#", 10.0049)
check(r1 and lib.on_grid(lib.read().tracks[2].pos), "add quantised")
local r2 = lib.add_marker("#", 10.001)
check(not r2, "duplicate rejected")

-- snap_all
R.markers = { { isrgn=false, pos=5.0031, rgnend=0, name="!", idx=1, color=0 },
              { isrgn=false, pos=7.0031, rgnend=0, name="Notiz", idx=2, color=0 } }
check(lib.snap_all() == 1 and lib.on_grid(R.markers[1].pos) and near(R.markers[2].pos, 7.0031), "snap only ours")

-- save_album: neu anlegen, dann ergaenzen
R.markers = {}
R.items = { { pos = 2, len = 100 } }
lib.save_album({ ALBUM = "Neu" })
check(#R.markers == 1 and R.markers[1].name == "@ALBUM=Neu" and near(R.markers[1].pos, 102), "album created at end")
lib.save_album({ UPC = "4006381333931" })
check(R.markers[1].name == "@ALBUM=Neu|UPC=4006381333931", "album updated: " .. R.markers[1].name)

-- shift_cmd mit markiertem Item
R.markers = { { isrgn=false, pos=50, rgnend=0, name="#B", idx=1, color=0 } }
R.items = { { pos = 0, len = 10 }, { pos = 50, len = 10, sel = true }, { pos = 50, len = 10 } }
lib.shift_cmd(75)
check(near(R.items[1].pos, 0) and near(R.items[2].pos, 51) and near(R.items[3].pos, 51) and near(R.markers[1].pos, 51), "shift_cmd from selected item")

-- Ripple-Hintergrund: Ziehen simulieren
R.markers = {
  { isrgn=false, pos=2, rgnend=0, name="#A", idx=1, color=0 },
  { isrgn=false, pos=98, rgnend=0, name="!", idx=2, color=0 },
  { isrgn=false, pos=100, rgnend=0, name="#B", idx=3, color=0 },
  { isrgn=false, pos=200, rgnend=0, name="#C", idx=4, color=0 },
}
R.items = {}
for _, p in ipairs({2, 100, 200}) do
  for tr = 1, 3 do R.items[#R.items + 1] = { pos = p, len = 90, tr = tr } end
end
R.envs = { master = { envs = {} }, tracks = {} }
R.ext = {}
dofile(SRC .. "/tonartstudio_DDP_RippleMode_Background.lua")
local function step(n) for _ = 1, n do local f = R.deferred R.deferred = nil if f then f() end end end
step(2)
R.mouse = 1; step(1)
-- Mix-Item von Track B wird 2 s nach hinten gezogen (nur dieses eine Item)
R.items[4].pos = 102 + 0.3/75
step(2)
R.mouse = 0; step(3)
check(near(R.items[4].pos, 102 + 0.3/75), "dragged item stays")
check(near(R.items[5].pos, 102 + 0.3/75) and near(R.items[6].pos, 102 + 0.3/75), "counterparts on other tracks followed")
check(near(R.items[7].pos, 202 + 0.3/75), "following items followed")
check(near(R.items[1].pos, 2), "earlier items untouched")
check(near(R.markers[3].pos, lib.q(102 + 0.3/75)) and lib.on_grid(R.markers[3].pos), "track marker followed, on grid")
check(near(R.markers[2].pos, 98), "pause before item untouched (pregap changes)")
-- Trim loest nichts aus
R.mouse = 1; step(1)
R.items[1].len = 80
R.mouse = 0; step(10)
check(near(R.items[2].pos, 2), "trim ignored")
-- Undo (ohne Maus) loest nichts aus
R.items[4].pos = 100; R.items[5].pos = 100
step(10)
check(near(R.items[6].pos, 102 + 0.3/75), "keyboard/undo change ignored")
-- Stop
R.ext["TonartDDP/ripple_stop"] = "1"
step(1)
check(R.deferred == nil, "loop stopped")
R.atexit()
check(R.ext["TonartDDP/ripple"] == "0", "atexit clears state")


---------------- Neue Funktionen ----------------
local function find(name_prefix)
  for _, m in ipairs(R.markers) do if m.name:sub(1, #name_prefix) == name_prefix then return m end end
end
local function trk(n) return lib.read().tracks[n] end

-- ISRC hochzaehlen
check(lib.isrc_inc("DE-A12-24-00009") == "DEA122400010", "isrc_inc")
check(lib.isrc_inc("DEA122499999") == nil, "isrc_inc overflow")

-- CD-Text
check(lib.cdtext_check("Hello World") == "ok", "cdtext ascii")
check(lib.cdtext_check("K\195\182ln") == "warn", "cdtext umlaut warn")
check(lib.cdtext_check("\226\128\156Blue\226\128\157") == "err", "cdtext curly quotes err")
check(lib.cdtext_check("a\194\160b") == "err", "cdtext nbsp err")
check(lib.cdtext_check("\255\254") == "err", "cdtext invalid utf8")
check(lib.fix_typo("\226\128\156A\226\128\157 \226\128\147 It\226\128\153s\226\128\166") == '"A" - It\'s...', "fix_typo")

-- sync: neues Projekt, Album-Artist + erste ISRC
R.markers = {}; R.items = { { pos = 2, len = 600 } }; R.pext = {}
R.envs = { master = { envs = {} }, tracks = {} }
lib.add_marker("#", 2); lib.add_marker("#", 100); lib.add_marker("#", 200); lib.add_marker("#", 300)
lib.save_album({ PERFORMER = "Trio X" })
check(trk(1).kv.PERFORMER == "Trio X" and trk(4).kv.PERFORMER == "Trio X", "album artist propagated")
-- erste ISRC von Hand
local t1 = trk(1)
lib.set_kv(t1, "ISRC", "DEA122400001"); lib.write(t1); lib.set_manual("isrc", t1.idx, true); lib.sync()
check(trk(2).kv.ISRC == "DEA122400002" and trk(4).kv.ISRC == "DEA122400004", "isrc chain")
-- Track 3 von Hand ueberschrieben -> Track 4 folgt Track 3
local t3 = trk(3)
lib.set_kv(t3, "ISRC", "DEA122400050"); lib.write(t3); lib.set_manual("isrc", t3.idx, true); lib.sync()
check(trk(2).kv.ISRC == "DEA122400002" and trk(3).kv.ISRC == "DEA122400050" and trk(4).kv.ISRC == "DEA122400051", "manual override continues chain")
-- erste ISRC aendern -> 2 folgt, 3 bleibt (manuell), 4 folgt 3
t1 = trk(1); lib.set_kv(t1, "ISRC", "DEA122400101"); lib.write(t1); lib.sync()
check(trk(2).kv.ISRC == "DEA122400102" and trk(3).kv.ISRC == "DEA122400050", "change first keeps manual")
-- Artist von Hand
local t2 = trk(2)
lib.set_kv(t2, "PERFORMER", "Gast"); lib.write(t2); lib.set_manual("perf", t2.idx, true)
lib.save_album({ PERFORMER = "Trio Y" })
check(trk(1).kv.PERFORMER == "Trio Y" and trk(2).kv.PERFORMER == "Gast", "manual artist kept")
-- manuell leeren -> wieder automatisch
t2 = trk(2); lib.set_kv(t2, "PERFORMER", ""); lib.write(t2); lib.set_manual("perf", t2.idx, false); lib.sync()
check(trk(2).kv.PERFORMER == "Trio Y", "cleared artist back to auto")
-- neuer Track am Ende bekommt Artist + naechste ISRC
lib.add_marker("#", 400)
check(trk(5).kv.PERFORMER == "Trio Y" and trk(5).kv.ISRC == "DEA122400052", "new track auto filled")

-- Init in bestehendem Projekt: vorhandene Werte bleiben
R.pext = {}
R.markers = {
  { isrgn=false, pos=2,   rgnend=0, name="#A|PERFORMER=P1|ISRC=DEA122400001", idx=1, color=0 },
  { isrgn=false, pos=100, rgnend=0, name="#B|PERFORMER=P2|ISRC=DEA122400077", idx=2, color=0 },
  { isrgn=false, pos=200, rgnend=0, name="#C", idx=3, color=0 },
  { isrgn=false, pos=300, rgnend=0, name="@PERFORMER=P1", idx=4, color=0 },
}
check(lib.sync(true) == 1, "dry run counts only C")
check(trk(3).kv.ISRC == nil, "dry run writes nothing")
lib.sync()
check(trk(2).kv.PERFORMER == "P2" and trk(2).kv.ISRC == "DEA122400077", "init keeps existing values")
check(trk(3).kv.ISRC == "DEA122400078" and trk(3).kv.PERFORMER == "P1", "init fills empty")

-- Vorlauf
R.pext = {}
R.markers = {
  { isrgn=false, pos=1,  rgnend=0, name="!", idx=1, color=0 },
  { isrgn=false, pos=5,  rgnend=0, name="#A", idx=2, color=0 },
  { isrgn=false, pos=105,rgnend=0, name="#B", idx=3, color=0 },
}
R.items = { { pos = 5, len = 90 }, { pos = 5, len = 90 }, { pos = 105, len = 90 } }
check(not lib.lead_ok(lib.read()), "lead wrong detected")
check(lib.fix_lead(), "fix_lead ok")
local d2 = lib.read()
check(lib.lead_ok(d2) and near(d2.tracks[2].pos, 102) and near(R.items[1].pos, 2) and near(R.items[3].pos, 102), "fix_lead moved all")
check(#d2.pauses == 1 and near(d2.pauses[1].pos, 0), "single pause at 0")
-- Material vor Track 1 verhindert Verschieben nach vorn
R.markers = { { isrgn=false, pos=5, rgnend=0, name="#A", idx=1, color=0 } }
R.items = { { pos = 1, len = 100 } }
check(not lib.fix_lead(), "fix_lead refuses when audio would go below 0")

-- Ripple: erstes Item ziehen -> Vorlauf bleibt 2 s, nichts verschiebt sich netto
R.markers = {
  { isrgn=false, pos=0,   rgnend=0, name="!", idx=1, color=0 },
  { isrgn=false, pos=2,   rgnend=0, name="#A", idx=2, color=0 },
  { isrgn=false, pos=100, rgnend=0, name="#B", idx=3, color=0 },
}
R.items = {}
for _, p in ipairs({2, 100}) do for tr = 1, 3 do R.items[#R.items + 1] = { pos = p, len = 90 } end end
R.ext = {}; R.deferred = nil
dofile(SRC .. "/tonartstudio_DDP_RippleMode_Background.lua")
step(2); R.mouse = 1; step(1)
R.items[1].pos = 3
step(1); R.mouse = 0; step(3)
check(near(R.items[1].pos, 2) and near(R.items[2].pos, 2) and near(R.items[4].pos, 100) and near(find("#A").pos, 2), "ripple keeps lead at 2 s")
-- normales Ziehen von B funktioniert weiter
R.mouse = 1; step(1); R.items[4].pos = 101; step(1); R.mouse = 0; step(3)
check(near(R.items[5].pos, 101) and near(find("#B").pos, 101) and near(find("#A").pos, 2), "ripple B ok")
R.ext["TonartDDP/ripple_stop"] = "1"; step(1); R.atexit()

-- shift_cmd ab Cursor 0 laesst Vorlauf unveraendert
R.cursor = 0
lib.shift_cmd(75)
check(near(find("#A").pos, 2) and near(R.items[1].pos, 2), "shift_cmd guarded")


-- Erster Trackmarker immer bei 2 s, Pausenmarker bei 0
R.markers = {}; R.pext = {}; R.items = { { pos = 10, len = 100 } }
local okf, msgf = lib.add_marker("#", 37.3)
local df = lib.read()
check(okf and near(df.tracks[1].pos, 2) and #df.pauses == 1 and near(df.pauses[1].pos, 0), "first marker at 2 s with pause at 0")
check(not lib.add_marker("#", 1.0), "no marker inside lead")
check(not lib.add_marker("!", 1.5), "no pause inside lead")
check(lib.add_marker("#", 60), "second marker at cursor")

-- Zeitparser
check(near(lib.parse_time("01:02:30"), 62.4), "parse mm:ss:ff")
check(near(lib.parse_time("1:02,5"), lib.q(62.5)), "parse mm:ss,s")
check(near(lib.parse_time("12.5"), lib.q(12.5)), "parse seconds")
check(near(lib.parse_time("+0:00:10", 60), 60 + 10/75), "parse relative +")
check(near(lib.parse_time("-1", 60), 59), "parse relative -")
check(lib.parse_time("0:00:80") == nil and lib.parse_time("abc") == nil, "parse rejects")
-- move_marker
local t2 = lib.read().tracks[2]
lib.move_marker(t2, 61.003)
check(near(lib.read().tracks[2].pos, lib.q(61.003)), "move_marker quantised")


-- CD-Ende
R.markers = {}; R.pext = {}; R.items = { { pos = 2, len = 200 } }
lib.add_marker("#", 0); lib.add_marker("#", 100)
check(not lib.set_end(102), "end too close to last track")
check(lib.set_end(150.004), "end set")
local de = lib.read()
check(de.cdend and near(de.cdend.pos, lib.q(150.004)), "end quantised")
lib.set_end(160)
de = lib.read()
check(near(de.cdend.pos, 160) and de.extra_ends == 0, "only one end marker, moved")
check(select(1, lib.cd_end(de)) == 160, "cd_end uses marker")
-- Ripple/Verschieben nimmt CD-Ende mit und rundet
lib.shift_after(99, 1.3 / 75)
check(lib.on_grid(lib.read().cdend.pos) and lib.read().cdend.pos > 160, "end follows shift, on grid")
lib.delete_end()
de = lib.read()
check(de.cdend == nil and near(select(1, lib.cd_end(de)), 202), "no end -> last item end")
check(lib.is_ours("CD END") and not lib.is_ours("CD ENDE"), "is_ours")


-- Waveform
R.envs = { master = { envs = {} }, tracks = {
  { envs = {}, items = { { pos = 2, len = 98, level = 0.5 } } },
  { envs = {}, items = { { pos = 95, len = 105, level = 0.8 } } },
  { envs = {}, items = { { pos = 0, len = 200, level = 1.0 } } },
} }
local w1, c1 = lib.waveform(1, 200, 200)
check(c1 and near(w1[50], 0.5) and w1[150] == 0 and w1[1] == 0, "waveform track 1 only")
local w2 = lib.waveform(2, 200, 200)
check(near(w2[50], 0.5) and near(w2[98], 0.8) and near(w2[150], 0.8), "waveform tracks 1+2 max (crossfade covered)")
R.envs.tracks[1].items[1].mute = 1
check(lib.waveform(1, 200, 200)[50] == 0, "muted item ignored")
R.envs.tracks[1].items[1].mute = 0
R.envs.tracks[1].items[1].vol = 0.5
check(near(lib.waveform(1, 200, 200)[50], 0.25), "item volume applied")

print(fails == 0 and "Logiktests: alle OK" or ("Logiktests: " .. fails .. " Fehler"))
'''

lua = lupa.LuaRuntime()

lua_globals(lua)
lua.globals().SRC = SRC
lua.globals().TESTS = TESTS
lua.execute(LUA_TESTS)
