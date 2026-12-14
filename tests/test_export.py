import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _paths import *
make_audio()
import lupa
L = lupa.LuaRuntime()
lua_globals(L)
L.execute(r'''
local R = dofile(TESTS .. "/mock_reaper.lua")

local lib = dofile(SRC .. "/tonartstudio_DDP_lib.lua")
local pq = dofile(SRC .. "/tonartstudio_DDP_pq.lua"); pq.init(lib)
local ex = dofile(SRC .. "/tonartstudio_DDP_export.lua"); ex.init(lib, pq, SRC .. "/")
local imp = dofile(SRC .. "/tonartstudio_DDP_import.lua")
local fails = 0
local function check(c, m) if not c then fails = fails + 1 print("FAIL: " .. m) else print("ok   " .. m) end end
R.pinfo.PROJECT_SRATE_USE = 1; R.pinfo.PROJECT_SRATE = 96000
R.pstr = {}
function reaper.GetSetProjectInfo_String(p, k, v, set)
  if set then R.pstr[k] = v return true, v end
  if k == "RENDER_TARGETS" then return true, (R.pstr.RENDER_FILE or "") .. "/" .. (R.pstr.RENDER_PATTERN or "") .. ".wav" end
  return true, R.pstr[k] or ""
end
function reaper.GetAudioDeviceInfo() return true, "48000" end
function reaper.DeleteExtState(s, k) R.ext[s .. "/" .. k] = nil end
local cur, projs = "proj", 1
function reaper.EnumProjects() return cur end
function reaper.SelectProjectInstance(p) cur = p end
R.rendered = {}
function reaper.Main_OnCommand(id)
  R.cmds[#R.cmds + 1] = id
  if id == 42230 then
    R.rendered[#R.rendered + 1] = { proj = cur, fmt = R.pstr.RENDER_FORMAT, sr = R.pinfo.RENDER_SRATE, dither = R.pinfo.RENDER_DITHER }
    if cur == "proj" then os.execute("cp '" .. WORK .. "/hires28.wav' '" .. R.pstr.RENDER_FILE .. "/" .. R.pstr.RENDER_PATTERN .. ".wav'")
    else os.execute("mkdir -p '" .. R.pstr.RENDER_FILE .. "/" .. R.pstr.RENDER_PATTERN .. "' && touch '" .. R.pstr.RENDER_FILE .. "/" .. R.pstr.RENDER_PATTERN .. "/IMAGE.DAT'") end
  elseif id == 40859 then cur = "temp" .. projs; projs = projs + 1
  elseif id == 40860 then cur = "closed"
  elseif id == 40015 then R.pstr.RENDER_FORMAT = "IHBkZCAx" ; R.dialog = true
  end
end
R.tmarkers = {}
function reaper.InsertTrackAtIndex() end
function reaper.GetTrack() return {} end
function reaper.AddMediaItemToTrack() return {} end
function reaper.AddTakeToMediaItem() return {} end
function reaper.SetMediaItemTake_Source() end
function reaper.SetMediaItemInfo_Value() end
local origAdd = reaper.AddProjectMarker2
function reaper.AddProjectMarker2(p, rgn, pos, e, name, w, c) if p ~= 0 and p ~= "proj" then R.tmarkers[#R.tmarkers+1] = name return 1 end return origAdd(p, rgn, pos, e, name, w, c) end
function reaper.UpdateArrange() end
function reaper.Main_SaveProjectEx(p, f, o) R.saved = { p, f, o } end
function reaper.ShowMessageBox() return 1 end
function reaper.EnumerateFiles(dir, i) return nil end
function reaper.EnumerateSubdirectories(dir, i) if i == 0 and dir:match("/DDP$") then return "x" end return nil end
function reaper.GetProjectPath() return WORK end
R.markers = {
  { isrgn=false, pos=0, rgnend=0, name="!", idx=1, color=0 },
  { isrgn=false, pos=2, rgnend=0, name="#Erster Titel|ISRC=DEA122400001", idx=2, color=0 },
  { isrgn=false, pos=10, rgnend=0, name="!", idx=3, color=0 },
  { isrgn=false, pos=12, rgnend=0, name="#Zwei / Teil: \"B\"|PERFORMER=Gast", idx=4, color=0 },
  { isrgn=false, pos=20, rgnend=0, name="#Drei's|ISRC=DEA122400003|COMPOSER=Monk", idx=5, color=0 },
  { isrgn=false, pos=27.5, rgnend=0, name="@ALBUM=Mein Album|PERFORMER=Trio X|UPC=4012345678901", idx=6, color=0 },
  { isrgn=false, pos=28, rgnend=0, name="CD END", idx=7, color=0 },
  { isrgn=false, pos=5, rgnend=0, name="?Klick L", idx=8, color=0 },
}
local d = lib.read()
local s = ex.settings()
s.whole = true
local p = assert(ex.plan(d, s, WORK .. "/out"))
check(p.dir == WORK .. "/out/Trio X - Mein Album Export", "dir " .. p.dir)
check(p.tracks[2].file == "02 Zwei Teil B", "safe name " .. p.tracks[2].file)
check(p.tracks[1].start == 2 and p.tracks[1].stop == 12 and p.tracks[3].stop == 28, "bounds index1->index1")
R.pstr.RENDER_FORMAT = "USERFMT"; R.pstr.RENDER_FILE = "userdir"; R.pinfo.RENDER_DITHER = 3
local path = assert(ex.render_hires(p))
check(R.rendered[1].fmt == ex.WAV24_CFG and R.rendered[1].sr == 96000 and R.rendered[1].dither == 0, "hires render settings")
check(R.pstr.RENDER_FORMAT == "USERFMT" and R.pstr.RENDER_FILE == "userdir" and R.pinfo.RENDER_DITHER == 3, "render settings restored")
local sox, lame = ex.find_tools()
check(sox and lame, "tools found " .. tostring(sox) .. " " .. tostring(lame))
s.writer = "own"
check(#ex.ddp_check(d) == 0, "ddp_check ok")
local okd, ed = ex.write_descriptors(p, d)
check(okd, "descriptors " .. tostring(ed))
local steps = ex.start(p, s, sox, lame)
local st = ex.poll()
check(st.done == true and st.cd_ready and st.step == steps, "sox done steps " .. tostring(st.step) .. "/" .. steps .. "\n" .. ex.log())
local okv, ev = ex.verify_image(p)
check(okv, "own ddp image verified " .. tostring(ev))
local cs = io.open(p.image_dir .. "/CHECKSUM.MD5"):read("a")
print(cs)
check(select(2, cs:gsub("\n", "")) == 5, "checksum lines")
local ok, e = ex.render_ddp(p, d)
check(ok, "ddp " .. tostring(e))
check(R.dialog and ex.ddp_cfg() == "IHBkZCAx", "first ddp: dialog + remembered")
check(cur == "proj" and R.saved[3] == 8, "back to orig project")
local hasq = false for _, n in ipairs(R.tmarkers) do if n:sub(1,1) == "?" then hasq = true end end
check(#R.tmarkers == 7 and not hasq, "markers copied without ? : " .. #R.tmarkers)
R.dialog = false
ok = ex.render_ddp(p, d)
check(ok and not R.dialog and R.rendered[#R.rendered].fmt == "IHBkZCAx" and R.rendered[#R.rendered].sr == 44100 and R.rendered[#R.rendered].dither == 0, "second ddp uses stored cfg")
print("clip:", table.concat(ex.clip_warnings(), ";"))
local ev, per = ex.read_overs(imp.decode)
check(#ev > 0 and #per >= 1, "overs found: " .. #ev .. " events, formats " .. #per)
for _, e in ipairs(ev) do check(e.t >= 12.99 and e.t < 14.01, string.format("over in burst %.3f +%.2f %s %d [%s]", e.t, e.db, e.ch, e.n, table.concat(e.fl, "+"))) end
for _, f in ipairs(per) do print("  fmt", f.label, f.count, f.samples, f.peak_db) end
local before = #R.markers
ex.set_over_markers(ev)
check(ex.count_over_markers() == #ev, "over markers set")
print("  name:", R.markers[#R.markers].name)
ex.set_over_markers(ev)
check(ex.count_over_markers() == #ev, "replaced, not duplicated")
check(ex.clear_over_markers() == #ev and ex.count_over_markers() == 0, "cleared")
-- Audio-Prüfung der exportierten Dateien (lief im SoX-Skript mit)
local cpf = io.open(ex.TMP .. "/check_progress.txt"); check(cpf and tonumber(cpf:read("a")) == 1, "check progress file written"); if cpf then cpf:close() end
local pf = io.open(ex.TMP .. "/progress.txt", "w"); pf:write("3|Audio prüfen: Master\n"); pf:close()
local cpw = io.open(ex.TMP .. "/check_progress.txt", "w"); cpw:write("0.4200"); cpw:close()
check(math.abs((ex.poll().sub or -1) - 0.42) < 1e-9, "poll reports check progress")
local df = io.open(ex.TMP .. "/done.txt", "w"); df:close()
check(ex.poll().done == nil, "empty done.txt = still running")
df = io.open(ex.TMP .. "/done.txt", "w"); df:write("0\n"); df:close()
local cev, cn = ex.read_checks(imp.decode)
check(cn >= 2, "export check ran on master + formats: " .. cn .. "\n" .. ex.log():sub(-500))
for _, e in ipairs(cev) do print(string.format("  export-check %.3f %s %s [%s] master=%s", e.t, e.type, e.detail, table.concat(e.fl, "+"), tostring(e.master))) end
local outside = 0
for _, e in ipairs(cev) do if not (e.t > 12.9 and e.t < 14.1) then outside = outside + 1 end end
check(outside == 0, "no export findings outside the noise burst: " .. outside)
-- Zusammenfassung über Formate, Herkunft (Master oder neu)
local function wj(id, t)
  local f = io.open(ex.TMP .. "/check_" .. id .. ".json", "w"); f:write(t); f:close()
end
wj("master", '{"findings":[{"t":5.0,"type":"Klick","ch":"L","detail":"-33 dBFS (+37 dB)"}]}')
wj("cd", '{"findings":[{"t":5.002,"type":"Klick","ch":"L","detail":"-33 dBFS (+36 dB)"},{"t":8.0,"type":"Klick","ch":"R","detail":"-50 dBFS (+25 dB)"}]}')
wj("w24_48", '{"findings":[{"t":8.001,"type":"Klick","ch":"R","detail":"-51 dBFS (+25 dB)"}]}')
os.remove(ex.TMP .. "/check_w24_96.json")
cev = ex.read_checks(imp.decode)
check(#cev == 2 and cev[1].master and not cev[2].master and table.concat(cev[2].fl, "+") == "44,1+48", "export findings merged")
ex.set_check_markers(cev)
ex.set_check_markers(cev)
local names = {}
for _, m in ipairs(R.markers) do if m.name:sub(1, 7) == "?Export" then names[#names + 1] = m.name end end
table.sort(names)
check(#names == 2 and names[1] == "?Export Klick L - schon im Master: -33 dBFS (+37 dB)"
  and names[2] == "?Export Klick R - neu in 44,1 + 48: -50 dBFS (+25 dB)", "export markers: " .. table.concat(names, " | "))
-- Abhören: welche Exportdatei deckt welche Stelle ab
local nf = ex.new_formats("Export Klick R - neu in 44,1 + 48: -50 dBFS (+25 dB)")
check(#nf == 2 and nf[1] == "44,1" and nf[2] == "48", "formats from marker name: " .. table.concat(nf, "|"))
check(#ex.new_formats("Export Klick L - schon im Master: -33 dBFS") == 0, "no formats for master findings")
s.w24_96 = true
ex.remember_files(p, s)
local fp, off = ex.export_file("96", 15.0)
check(fp == p.dir .. "/WAV 24-96/" .. p.name .. ".wav" and math.abs(off - 13.0) < 1e-6, "export whole file for 96 @15 s: " .. tostring(fp) .. " " .. tostring(off))
s.whole = false
ex.remember_files(p, s)
fp, off = ex.export_file("96", 15.0)
check(fp == p.dir .. "/WAV 24-96/02 Zwei Teil B.wav" and math.abs(off - 3.0) < 1e-6, "export track file for 96 @15 s: " .. tostring(fp) .. " " .. tostring(off))
fp, off = ex.export_file("44,1", 15.0)
check(fp == ex.TMP .. "/cd_full.wav" and math.abs(off - 15.0) < 1e-6, "cd file kept with DDP: " .. tostring(fp))
check(ex.export_file("88,2", 15.0) == nil, "no file for format not exported")
local chk2 = 0 for _, m in ipairs(R.markers) do if m.name == "?Klick L" then chk2 = 1 end end
check(chk2 == 1, "audio-check marker untouched")
print(fails == 0 and "ALL OK" or (fails .. " FAILURES"))
''')
