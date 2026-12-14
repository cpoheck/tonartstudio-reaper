-- @noindex
-- tonartstudio_DDP_export.lua
-- Export-Kette:  REAPER rendert das Master einmal in Projekt-Samplerate (24 Bit, bleibt erhalten)
--                -> SoX macht daraus alle Zielformate (SRC rate -v -s, TPDF-Dither durchgehend)
--                -> DDP: 16/44,1 aus SoX wird in einem temporären 44,1-kHz-Projekt 1:1 als DDP geschrieben.

local M = {}
local lib, pq, script_dir

local W
function M.init(l, p, d)
  lib, pq, script_dir = l, p, d
  W = dofile((d or "") .. "tonartstudio_DDP_ddpwrite.lua")
end

M.OVER_PREFIX = "?Over"
M.HEADROOM = 6   -- dB Absenkung vor dem SRC im Analyse-Durchgang (SoX rechnet intern mit Festkomma)

M.TMP = "/tmp/tonartstudio_ddp_export"
local EXT = "TonartDDP"
local PATHS = 'export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"\n'

local function sh(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function write_file(p, c) local f = io.open(p, "wb"); if not f then return false end; f:write(c); f:close(); return true end
local function read_file(p) local f = io.open(p, "rb"); if not f then return nil end; local s = f:read("*a"); f:close(); return s end
local function exists(p) local f = io.open(p, "rb"); if f then f:close(); return true end; return false end
local function mkdir(p) os.execute("mkdir -p " .. sh(p)) end

local function safe(s, fallback)
  s = tostring(s or ""):gsub('[/\\:%*%?"<>|]', " "):gsub("%c", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if s == "" then return fallback or "Album" end
  return s
end
M.safe = safe

----------------------------------------------------------------------
-- Formate
----------------------------------------------------------------------
-- kind: ddp | wav | mp3
M.FORMATS = {
  { id = "ddp",    label = "DDP-Image 16 Bit / 44,1 kHz",  kind = "ddp", sr = 44100, bits = 16 },
  { id = "w16_44", label = "WAV 16 Bit / 44,1 kHz",        kind = "wav", sr = 44100, bits = 16, dir = "WAV 16-44" },
  { id = "w24_44", label = "WAV 24 Bit / 44,1 kHz",        kind = "wav", sr = 44100, bits = 24, dir = "WAV 24-44" },
  { id = "w24_48", label = "WAV 24 Bit / 48 kHz",          kind = "wav", sr = 48000, bits = 24, dir = "WAV 24-48" },
  { id = "w24_88", label = "WAV 24 Bit / 88,2 kHz",        kind = "wav", sr = 88200, bits = 24, dir = "WAV 24-88" },
  { id = "w24_96", label = "WAV 24 Bit / 96 kHz",          kind = "wav", sr = 96000, bits = 24, dir = "WAV 24-96" },
  { id = "mp3",    label = "MP3 (44,1 kHz)",               kind = "mp3", sr = 44100, bits = 16 },
}
M.BITRATES = { 128, 160, 192, 224, 256, 320 }
M.PHASES = { { "L", "linear" }, { "I", "intermediär" }, { "M", "minimal" } }

M.DEFAULTS = {
  ddp = true, w16_44 = false, w24_44 = false, w24_48 = true, w24_88 = false, w24_96 = true, mp3 = true,
  bitrate = 256, phase = "L", tracks = true, whole = false, open = true, check = true,
}

local BOOL_KEYS = { "ddp", "w16_44", "w24_44", "w24_48", "w24_88", "w24_96", "mp3", "tracks", "whole", "open", "check" }

function M.settings()
  local s = {}
  for k, v in pairs(M.DEFAULTS) do s[k] = v end
  for _, k in ipairs(BOOL_KEYS) do
    local v = reaper.GetExtState(EXT, "ex_" .. k)
    if v == "1" then s[k] = true elseif v == "0" then s[k] = false end
  end
  local b = tonumber(reaper.GetExtState(EXT, "ex_bitrate"))
  if b then s.bitrate = b end
  local p = reaper.GetExtState(EXT, "ex_phase")
  if p == "L" or p == "I" or p == "M" then s.phase = p end
  s.writer = reaper.GetExtState(EXT, "ex_writer") == "reaper" and "reaper" or "own"
  s.sox = reaper.GetExtState(EXT, "ex_sox")
  s.lame = reaper.GetExtState(EXT, "ex_lame")
  return s
end

function M.save_settings(s)
  for _, k in ipairs(BOOL_KEYS) do reaper.SetExtState(EXT, "ex_" .. k, s[k] and "1" or "0", true) end
  reaper.SetExtState(EXT, "ex_bitrate", tostring(s.bitrate), true)
  reaper.SetExtState(EXT, "ex_phase", s.phase, true)
  reaper.SetExtState(EXT, "ex_writer", s.writer or "own", true)
end

----------------------------------------------------------------------
-- SoX / LAME finden
----------------------------------------------------------------------
local function which(name)
  mkdir(M.TMP)
  write_file(M.TMP .. "/which.sh", PATHS .. "command -v " .. name .. "\n")
  local out = reaper.ExecProcess("/bin/sh " .. M.TMP .. "/which.sh", 8000) or ""
  local code, rest = out:match("^(%-?%d+)\n?(.*)$")
  if code ~= "0" then return nil end
  return (rest or ""):match("([^\r\n]+)")
end

-- liefert sox, lame, meldung
function M.find_tools()
  local sox, lame = which("sox"), which("lame")
  local msg
  if not sox then
    msg = "SoX nicht gefunden. Im Terminal installieren:  brew install sox lame"
  elseif not lame then
    msg = "SoX bereit (" .. sox .. "). LAME fehlt - MP3 dann über SoX ohne ID3-Tags (brew install lame)."
  else
    msg = "SoX und LAME bereit."
  end
  return sox, lame, msg
end

----------------------------------------------------------------------
-- Projekt-Samplerate
----------------------------------------------------------------------
function M.project_srate(proj)
  proj = proj or 0
  if reaper.GetSetProjectInfo(proj, "PROJECT_SRATE_USE", 0, false) > 0 then
    local sr = reaper.GetSetProjectInfo(proj, "PROJECT_SRATE", 0, false)
    if sr and sr > 0 then return math.floor(sr + 0.5) end
  end
  local ok, v = reaper.GetAudioDeviceInfo("SRATE", "")
  local sr = ok and tonumber(v) or nil
  if sr and sr > 0 then return math.floor(sr + 0.5) end
  return 44100
end

----------------------------------------------------------------------
-- Plan: Tracks, Grenzen, Namen, Ordner
----------------------------------------------------------------------
-- Einzeltracks laufen von Index 1 bis zum nächsten Index 1 (Pause hängt am Ende
-- des vorherigen Titels, also lückenlos), der letzte bis CD-Ende.
function M.plan(d, s, base_dir)
  if #d.tracks == 0 then return nil, "Keine Trackmarker gesetzt." end
  local endpos = lib.cd_end(d)
  local akv = d.album and d.album.kv or {}
  local p = {
    album = akv.ALBUM or "", artist = akv.PERFORMER or "", upc = akv.UPC or "",
    genre = akv.GENRE or "", endpos = endpos, tracks = {}, srate = M.project_srate(0),
    year = os.date("%Y"),
  }
  for i, t in ipairs(d.tracks) do
    local nxt = d.tracks[i + 1]
    p.tracks[i] = {
      n = i, start = t.pos, stop = nxt and nxt.pos or endpos,
      title = t.title or "", performer = (t.kv.PERFORMER and t.kv.PERFORMER ~= "") and t.kv.PERFORMER or p.artist,
      isrc = t.kv.ISRC and lib.norm_isrc(t.kv.ISRC) or "", composer = t.kv.COMPOSER or "",
    }
    local tt = p.tracks[i]
    tt.file = string.format("%02d %s", i, safe(tt.title, "Track " .. i))
  end
  local name = safe(p.album, "Album")
  if p.artist ~= "" then name = safe(p.artist) .. " - " .. name end
  p.name = name
  p.dir = (base_dir or pq.target_dir()) .. "/" .. name .. " Export"
  p.hires_dir = p.dir .. "/Hi-Res Master"
  p.hires_name = string.format("%s (24-%s)", name, M.khz(p.srate))
  p.ddp_dir = p.dir .. "/DDP"
  p.image_dir = p.ddp_dir .. "/" .. name
  return p
end

function M.khz(sr)
  if sr % 1000 == 0 then return tostring(sr // 1000) end
  return string.format("%.1f", sr / 1000)
end

----------------------------------------------------------------------
-- Rendereinstellungen sichern / wiederherstellen
----------------------------------------------------------------------
local NUM_KEYS = { "RENDER_SETTINGS", "RENDER_BOUNDSFLAG", "RENDER_CHANNELS", "RENDER_SRATE", "RENDER_STARTPOS",
  "RENDER_ENDPOS", "RENDER_TAILFLAG", "RENDER_TAILMS", "RENDER_ADDTOPROJ", "RENDER_DITHER", "RENDER_NORMALIZE" }
local STR_KEYS = { "RENDER_FILE", "RENDER_PATTERN", "RENDER_FORMAT", "RENDER_FORMAT2" }

function M.save_render(proj)
  proj = proj or 0
  local s = { num = {}, str = {} }
  for _, k in ipairs(NUM_KEYS) do s.num[k] = reaper.GetSetProjectInfo(proj, k, 0, false) end
  for _, k in ipairs(STR_KEYS) do
    local _, v = reaper.GetSetProjectInfo_String(proj, k, "", false)
    s.str[k] = v
  end
  return s
end

function M.restore_render(s, proj)
  proj = proj or 0
  for k, v in pairs(s.num) do reaper.GetSetProjectInfo(proj, k, v, true) end
  for k, v in pairs(s.str) do reaper.GetSetProjectInfo_String(proj, k, v, true) end
end

-- 24-Bit-WAV ("evaw" + 24 + 0 + 0)
M.WAV24_CFG = "ZXZhdxgAAA=="

local function set_render(proj, dir, pattern, fmt, srate, endpos)
  reaper.GetSetProjectInfo(proj, "RENDER_SETTINGS", 0, true)    -- Master-Mix
  reaper.GetSetProjectInfo(proj, "RENDER_CHANNELS", 2, true)
  reaper.GetSetProjectInfo(proj, "RENDER_BOUNDSFLAG", 0, true)  -- eigene Grenzen
  reaper.GetSetProjectInfo(proj, "RENDER_STARTPOS", 0, true)
  reaper.GetSetProjectInfo(proj, "RENDER_ENDPOS", endpos, true)
  reaper.GetSetProjectInfo(proj, "RENDER_TAILFLAG", 0, true)
  reaper.GetSetProjectInfo(proj, "RENDER_ADDTOPROJ", 0, true)
  reaper.GetSetProjectInfo(proj, "RENDER_DITHER", 0, true)      -- kein REAPER-Dither / Noise Shaping
  reaper.GetSetProjectInfo(proj, "RENDER_NORMALIZE", 0, true)
  reaper.GetSetProjectInfo(proj, "RENDER_SRATE", srate, true)
  reaper.GetSetProjectInfo_String(proj, "RENDER_FILE", dir, true)
  reaper.GetSetProjectInfo_String(proj, "RENDER_PATTERN", pattern, true)
  if fmt then reaper.GetSetProjectInfo_String(proj, "RENDER_FORMAT", fmt, true) end
  reaper.GetSetProjectInfo_String(proj, "RENDER_FORMAT2", "", true)
end

local function targets(proj)
  local _, t = reaper.GetSetProjectInfo_String(proj, "RENDER_TARGETS", "", false)
  local list = {}
  for f in (t or ""):gmatch("[^;]+") do list[#list + 1] = f end
  return list
end

-- 42230 = Render project, using the most recent render settings, auto-close render dialog
local RENDER_NOW = 42230

----------------------------------------------------------------------
-- Schritt 1: Hi-Res-Master aus REAPER (blockiert während des Renderns)
----------------------------------------------------------------------
function M.render_hires(p)
  mkdir(p.hires_dir)
  local saved = M.save_render(0)
  set_render(0, p.hires_dir, p.hires_name, M.WAV24_CFG, p.srate, p.endpos)
  local t = targets(0)
  local path = t[1] or (p.hires_dir .. "/" .. p.hires_name .. ".wav")
  os.remove(path)
  reaper.Main_OnCommand(RENDER_NOW, 0)
  M.restore_render(saved, 0)
  if not exists(path) then return nil, "Hi-Res-Render nicht gefunden: " .. path end
  p.hires = path
  return path
end

----------------------------------------------------------------------
-- Schritt 2: SoX-Skript
----------------------------------------------------------------------
local function rate_fx(src_sr, dst_sr, phase)
  if src_sr == dst_sr then return "" end
  return string.format(" rate -v -s -%s %d", phase, dst_sr)
end

local function samples(t, sr) return math.floor(t * sr + 0.5) end

local function trim(tr, sr)
  return string.format(" trim %ds =%ds", samples(tr.start, sr), samples(tr.stop, sr))
end

local function lame_tags(p, tr)
  local a = { "--id3v2-only", "--tt " .. sh(tr.title), "--ta " .. sh(tr.performer), "--tl " .. sh(p.album),
    "--tn " .. sh(tr.n .. "/" .. #p.tracks), "--ty " .. sh(p.year) }
  if tr.isrc ~= "" then a[#a + 1] = "--tv " .. sh("TSRC=" .. tr.isrc) end
  if tr.composer ~= "" then a[#a + 1] = "--tv " .. sh("TCOM=" .. tr.composer) end
  if p.artist ~= "" then a[#a + 1] = "--tv " .. sh("TPE2=" .. p.artist) end
  return table.concat(a, " ")
end

-- Liefert Skripttext und Anzahl Schritte
function M.build_script(p, s, sox, lame)
  local L, steps = {}, 0
  local function add(x) L[#L + 1] = x end
  local function step(text, cmd)
    steps = steps + 1
    add(string.format("echo %s > \"$T/progress.txt\"", sh(steps .. "|" .. text)))
    add(cmd .. " 2>>\"$T/sox.log\" || fail " .. sh(text))
  end
  add("#!/bin/sh")
  add(PATHS)
  add("T=" .. sh(M.TMP))
  add("SOX=" .. sh(sox))
  if lame then add("LAME=" .. sh(lame)) end
  add('fail() { echo "FEHLER bei: $1" >> "$T/sox.log"; echo 1 > "$T/done.txt"; exit 1; }')
  add('rm -f "$T/done.txt" "$T/cd_ready.txt" "$T"/overs_*.json "$T"/check_*.json; : > "$T/sox.log"')
  local custom_py = reaper.GetExtState(EXT, "py_path")
  local venv_py = (os.getenv("HOME") or "") .. "/Library/Application Support/tonartstudio_DDP/venv/bin/python3"
  if custom_py ~= "" then add("PY=" .. sh(custom_py) .. ";")
  else add("PY=" .. sh(venv_py) .. '; [ -x "$PY" ] || PY="$(command -v python3)";') end
  add('if [ -n "$PY" ] && ! "$PY" -c "import numpy" 2>/dev/null; then PY=""; fi')
  add("OVERS=" .. sh((script_dir or "") .. "tonartstudio_DDP_overs.py"))
  local src = sh(p.hires)
  local ph = s.phase
  local cd = M.TMP .. "/cd_full.wav"

  -- Audio prüfen (Knackser usw.) auf den fertigen Dateien: Master und jede gewandelte Gesamtdatei.
  -- Ein Fehler der Prüfung bricht den Export nicht ab.
  local audit = function() end
  if s.check then
    add('PYC="$PY"; if [ -n "$PYC" ] && ! "$PYC" -c "import numpy, soundfile" 2>/dev/null; then PYC=""; fi')
    add('[ -n "$PYC" ] || echo "Audio-Prüfung übersprungen: Python mit numpy/soundfile fehlt" >> "$T/sox.log"')
    add("CHECK=" .. sh((script_dir or "") .. "tonartstudio_DDP_audiocheck.py"))
    local sens = reaper.GetExtState(EXT, "chk_sens")
    if sens == "" then sens = "mittel" end
    local function js(x) return '"' .. tostring(x):gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"' end
    audit = function(id, label, path)
      steps = steps + 1
      local cfg = string.format('{"jobs":[{"path":%s,"item_pos":0,"offset":0,"length":%.6f,"rate":1,"fadein":1,"fadeout":1}],'
        .. '"checks":{"click":true,"dropout":true,"silence":true,"clip":%s,"edge":false},"sensitivity":%s,"out":%s,"progress":%s}',
        js(path), p.endpos, id == "master" and "true" or "false", js(sens), js(M.TMP .. "/check_" .. id .. ".json"),
        js(M.TMP .. "/check_progress.txt"))
      -- Clipping nach dem SRC melden schon die Over-Marker (genauer), hier nur im Master
      add('if [ -n "$PYC" ]; then')
      add(string.format("  echo %s > \"$T/progress.txt\"", sh(steps .. "|Audio prüfen: " .. label)))
      add("  printf '%s' " .. sh(cfg) .. " > \"$T/check_in.json\"; rm -f \"$T/check_progress.txt\"")
      add('  "$PYC" "$CHECK" "$T/check_in.json" >/dev/null 2>>"$T/sox.log" || echo ' .. sh("Audio-Prüfung fehlgeschlagen: " .. label) .. ' >> "$T/sox.log"')
      add("fi")
    end
    audit("master", "Master", p.hires)
  end

  -- Wandlung; meldet SoX Clipping, sucht ein zweiter Durchgang (Float, mit Headroom) die Stellen
  local function convert(f, out)
    steps = steps + 1
    add(string.format("echo %s > \"$T/progress.txt\"", sh(steps .. "|SRC " .. f.label .. " + TPDF-Dither")))
    add('echo "== ' .. f.label .. '" >> "$T/sox.log"')
    add("\"$SOX\" -V2 " .. src .. " -b " .. f.bits .. " " .. sh(out) .. rate_fx(p.srate, f.sr, ph)
      .. " dither 2>\"$T/cur.log\" || { cat \"$T/cur.log\" >> \"$T/sox.log\"; fail " .. sh("SRC " .. f.label) .. "; }")
    add('cat "$T/cur.log" >> "$T/sox.log"')
    add('if [ -n "$PY" ] && grep -q "clipped" "$T/cur.log"; then')
    add(string.format("  echo %s > \"$T/progress.txt\"", sh(steps .. "|Overs suchen: " .. f.label)))
    add("  \"$SOX\" " .. src .. " -t f32 \"$T/ov.f32\" gain -" .. M.HEADROOM .. rate_fx(p.srate, f.sr, ph) .. " 2>/dev/null"
      .. " && \"$PY\" \"$OVERS\" \"$T/ov.f32\" " .. f.sr .. " 2 " .. f.bits .. " " .. M.HEADROOM
      .. " \"$T/overs_" .. f.id .. ".json\" 2>>\"$T/sox.log\"")
    add('  rm -f "$T/ov.f32"')
    add("fi")
  end

  -- 16/44,1 zuerst (DDP, WAV 16/44, MP3), damit der DDP-Schritt früh starten kann
  local need_cd = s.ddp or s.w16_44 or s.mp3 -- DDP braucht 16/44,1 immer
  if need_cd then
    convert({ id = "cd", label = "16 Bit / 44,1 kHz", sr = 44100, bits = 16 }, cd)
    add('echo 1 > "$T/cd_ready.txt"')
    audit("cd", "16 Bit / 44,1 kHz", cd)
    if s.ddp and s.writer ~= "reaper" and p.ddp_order then
      local dirq = sh(p.image_dir)
      step("DDP: IMAGE.DAT schreiben", "\"$SOX\" -D " .. sh(cd) .. " -t raw -e signed-integer -b 16 -L -c 2 " .. sh(p.image_dir .. "/IMAGE.DAT")
        .. string.format(" trim 0s =%ds", p.leadout * 588))
      -- letzten angefangenen Sektor mit digitaler Stille auffüllen
      add(string.format('SZ=$(wc -c < %s | tr -d " "); PAD=$(( %d - SZ )); if [ "$PAD" -gt 0 ]; then head -c "$PAD" /dev/zero >> %s; fi',
        sh(p.image_dir .. "/IMAGE.DAT"), p.leadout * 2352, sh(p.image_dir .. "/IMAGE.DAT")))
      local names = {}
      for _, n in ipairs(p.ddp_order) do names[#names + 1] = sh(n) end
      names[#names + 1] = "'IMAGE.DAT'"
      step("DDP: Prüfsummen", "(cd " .. dirq .. " && : > CHECKSUM.MD5 && for f in " .. table.concat(names, " ")
        .. "; do if command -v md5sum >/dev/null; then h=$(md5sum \"$f\" | cut -d' ' -f1); else h=$(md5 -q \"$f\"); fi;"
        .. " printf '%s *%s\\n' \"$h\" \"$f\" >> CHECKSUM.MD5; done)")
    end
  end

  for _, f in ipairs(M.FORMATS) do
    if f.kind == "wav" and s[f.id] then
      local dir = p.dir .. "/" .. f.dir
      add("mkdir -p " .. sh(dir))
      local full
      if f.id == "w16_44" then
        full = cd
      else
        full = M.TMP .. "/" .. f.id .. "_full.wav"
        convert(f, full)
        audit(f.id, f.label, full)
      end
      if s.whole then
        step(f.label .. ": Gesamtdatei", "\"$SOX\" " .. sh(full) .. " " .. sh(dir .. "/" .. p.name .. ".wav")
          .. trim({ start = p.tracks[1].start, stop = p.endpos }, f.sr))
      end
      if s.tracks then
        for _, tr in ipairs(p.tracks) do
          step(f.label .. ": " .. tr.file,
            "\"$SOX\" " .. sh(full) .. " " .. sh(dir .. "/" .. tr.file .. ".wav") .. trim(tr, f.sr))
        end
      end
      if full ~= cd then add("rm -f " .. sh(full)) end
    end
  end

  if s.mp3 then
    local dir = p.dir .. "/MP3 " .. s.bitrate
    add("mkdir -p " .. sh(dir))
    local list = {}
    if s.tracks then for _, tr in ipairs(p.tracks) do list[#list + 1] = tr end end
    if s.whole then
      list[#list + 1] = { n = 1, start = p.tracks[1].start, stop = p.endpos, title = p.album,
        performer = p.artist, isrc = "", composer = "", file = p.name, whole = true }
    end
    for _, tr in ipairs(list) do
      local out = sh(dir .. "/" .. tr.file .. ".mp3")
      if lame then
        local tags = tr.whole and ("--id3v2-only --tt " .. sh(p.album) .. " --ta " .. sh(p.artist) .. " --tl " .. sh(p.album))
          or lame_tags(p, tr)
        step("MP3 " .. s.bitrate .. ": " .. tr.file,
          "\"$SOX\" " .. sh(cd) .. " -t wav -" .. trim(tr, 44100) .. " | \"$LAME\" --quiet -b " .. s.bitrate
          .. " --cbr -q 0 --noreplaygain " .. tags .. " - " .. out)
      else
        step("MP3 " .. s.bitrate .. ": " .. tr.file,
          "\"$SOX\" " .. sh(cd) .. " -C " .. s.bitrate .. " " .. out .. trim(tr, 44100))
      end
    end
  end

  if not s.ddp and need_cd then add("rm -f " .. sh(cd)) end
  add('echo 0 > "$T/done.txt"')
  return table.concat(L, "\n") .. "\n", steps
end

function M.start(p, s, sox, lame)
  mkdir(M.TMP)
  os.remove(M.TMP .. "/done.txt"); os.remove(M.TMP .. "/cd_ready.txt"); os.remove(M.TMP .. "/progress.txt")
  local script, steps = M.build_script(p, s, sox, lame)
  write_file(M.TMP .. "/export.sh", script)
  reaper.ExecProcess("/bin/sh " .. M.TMP .. "/export.sh", -1)
  return steps
end

-- liefert { step=, text=, cd_ready=, done=nil|true|false }
function M.poll()
  local st = {}
  local pr = read_file(M.TMP .. "/progress.txt")
  if pr then
    local n, t = pr:match("^(%d+)|([^\n]*)")
    st.step, st.text = tonumber(n), t
  end
  st.cd_ready = exists(M.TMP .. "/cd_ready.txt")
  -- Fortschritt innerhalb einer Audio-Prüfung (0..1), damit man sieht, dass sich etwas tut
  if st.text and st.text:find("^Audio prüfen") then
    st.sub = tonumber((read_file(M.TMP .. "/check_progress.txt") or ""):match("[%d%.]+") or "") or 0
  end
  local d = read_file(M.TMP .. "/done.txt")
  -- leer = die Shell hat die Datei angelegt, den Exit-Code aber noch nicht geschrieben: läuft noch
  if d and d:find("%d") then st.done = tonumber(d:match("%-?%d+")) == 0 end
  return st
end

function M.log() return read_file(M.TMP .. "/sox.log") or "" end

-- SoX meldet "rate clipped N samples" / "dither clipped" -> Intersample-Overs nach SRC
function M.clip_warnings()
  local out, cur = {}, nil
  for line in M.log():gmatch("[^\n]+") do
    local h = line:match("^== (.*)")
    if h then cur = h end
    local n = line:match("clipped (%d+) samples")
    if n then out[#out + 1] = string.format("%s: %s Samples geclippt", cur or "?", n) end
  end
  return out
end

----------------------------------------------------------------------
-- Over-Marker
----------------------------------------------------------------------
local LABELS = { cd = "44,1", w24_44 = "44,1/24", w24_48 = "48", w24_88 = "88,2", w24_96 = "96" }

-- Liest die Analyse aller Formate. Liefert ereignisse (nach Zeit, formatübergreifend
-- zusammengefasst), info je Format { label, count, samples, peak_db }
function M.read_overs(decode)
  local per, all = {}, {}
  for _, id in ipairs({ "cd", "w24_44", "w24_48", "w24_88", "w24_96" }) do
    local txt = read_file(M.TMP .. "/overs_" .. id .. ".json")
    local r = txt and decode(txt)
    if r and r.count and r.count > 0 then
      per[#per + 1] = { label = LABELS[id], count = r.count, samples = r.samples, peak_db = r.peak_db }
      for _, e in ipairs(r.events or {}) do
        all[#all + 1] = { t = e.t, db = e.db, n = e.n, ch = e.ch, fmt = LABELS[id] }
      end
    end
  end
  table.sort(all, function(a, b) return a.t < b.t end)
  local ev = {}
  for _, e in ipairs(all) do
    local last = ev[#ev]
    if last and e.t - last.t < 0.010 then
      if not last.fmts[e.fmt] then last.fmts[e.fmt] = true; last.fl[#last.fl + 1] = e.fmt end
      if e.db > last.db then last.db = e.db end
      if e.n > last.n then last.n = e.n end
      if #e.ch > #last.ch then last.ch = e.ch end
    else
      ev[#ev + 1] = { t = e.t, db = e.db, n = e.n, ch = e.ch, fmts = { [e.fmt] = true }, fl = { e.fmt } }
    end
  end
  return ev, per
end

local OVER_COL
local function over_col()
  if not OVER_COL then OVER_COL = reaper.ColorToNative(230, 70, 60) | 0x1000000 end
  return OVER_COL
end

function M.is_over(name) return name:sub(1, #M.OVER_PREFIX) == M.OVER_PREFIX end

-- entfernt alle Over-Marker, liefert Anzahl
function M.clear_over_markers()
  local n = 0
  lib.undo_block("tonartstudio DDP: Over-Marker löschen", function()
    for _, m in ipairs(lib.enum_all()) do
      if not m.isrgn and M.is_over(m.name) then reaper.DeleteProjectMarker(0, m.idx, false); n = n + 1 end
    end
  end)
  return n
end

function M.count_over_markers()
  local n = 0
  for _, m in ipairs(lib.enum_all()) do if not m.isrgn and M.is_over(m.name) then n = n + 1 end end
  return n
end

-- ersetzt die Over-Marker durch die neuen Ereignisse (Zeit = Projektzeit, Render beginnt bei 0)
function M.set_over_markers(ev)
  lib.undo_block("tonartstudio DDP: Over-Marker", function()
    for _, m in ipairs(lib.enum_all()) do
      if not m.isrgn and M.is_over(m.name) then reaper.DeleteProjectMarker(0, m.idx, false) end
    end
    for _, e in ipairs(ev) do
      local db = string.format("+%.2f", e.db):gsub("%.", ",")
      local name = string.format("%s %s %s %s dB, %d Sample%s", M.OVER_PREFIX, table.concat(e.fl, " + "), e.ch,
        db, e.n, e.n == 1 and "" or "s")
      reaper.AddProjectMarker2(0, false, e.t, 0, name, -1, over_col())
    end
  end)
end

----------------------------------------------------------------------
-- Audio-Prüfung der exportierten Dateien
----------------------------------------------------------------------
M.CHECK_PREFIX = "?Export"
local CHECK_IDS = { "master", "cd", "w24_44", "w24_48", "w24_88", "w24_96" }
local CHECK_LABELS = { master = "Master", cd = "44,1", w24_44 = "44,1/24", w24_48 = "48", w24_88 = "88,2", w24_96 = "96" }

-- Liefert Ereignisse { t, type, ch, detail, fl = {Formate}, master = bool } und die Anzahl geprüfter Dateien.
-- Gleiche Fehlerart innerhalb von 50 ms in mehreren Dateien = eine Stelle (so fasst auch audiocheck.py zusammen).
function M.read_checks(decode)
  local all, n = {}, 0
  for _, id in ipairs(CHECK_IDS) do
    local txt = read_file(M.TMP .. "/check_" .. id .. ".json")
    local ok, r = pcall(decode, txt or "")
    if ok and type(r) == "table" and r.findings then
      n = n + 1
      for _, f in ipairs(r.findings) do
        all[#all + 1] = { t = f.t, type = f.type, ch = f.ch or "", detail = f.detail or "", fmt = CHECK_LABELS[id], master = id == "master" }
      end
    end
  end
  table.sort(all, function(a, b) return a.t < b.t end)
  local ev = {}
  for _, e in ipairs(all) do
    local hit
    for i = #ev, 1, -1 do
      if e.t - ev[i].t >= 0.05 then break end
      if ev[i].type == e.type then hit = ev[i] break end
    end
    if hit then
      if not hit.fmts[e.fmt] then hit.fmts[e.fmt] = true; hit.fl[#hit.fl + 1] = e.fmt end
      hit.master = hit.master or e.master
      if #e.ch > #hit.ch then hit.ch = e.ch end
    else
      ev[#ev + 1] = { t = e.t, type = e.type, ch = e.ch, detail = e.detail, fmts = { [e.fmt] = true }, fl = { e.fmt }, master = e.master }
    end
  end
  return ev, n
end

-- Welche exportierte Datei deckt welchen Zeitbereich ab? Gemerkt im Projekt, damit sich Stellen,
-- die erst durch den Export entstanden sind, aus der Exportdatei abhören lassen.
-- Zeile: Formatlabel \t Beginn (Projektzeit) \t Ende \t Pfad
function M.remember_files(p, s)
  local L = {}
  local function add(label, a, b, path) L[#L + 1] = string.format("%s\t%.6f\t%.6f\t%s", label, a, b, path) end
  local cdlabel = CHECK_LABELS.cd
  if s.ddp and exists(M.TMP .. "/cd_full.wav") then add(cdlabel, 0, p.endpos, M.TMP .. "/cd_full.wav") end
  for _, f in ipairs(M.FORMATS) do
    if f.kind == "wav" and s[f.id] then
      local label = f.id == "w16_44" and cdlabel or CHECK_LABELS[f.id]
      local dir = p.dir .. "/" .. f.dir
      if s.whole then add(label, p.tracks[1].start, p.endpos, dir .. "/" .. p.name .. ".wav") end
      if s.tracks then for _, tr in ipairs(p.tracks) do add(label, tr.start, tr.stop, dir .. "/" .. tr.file .. ".wav") end end
    end
  end
  reaper.SetProjExtState(0, EXT, "exp_files", table.concat(L, "\n"))
end

-- liefert pfad, sekunde_in_der_datei (oder nil) für Format label und Projektzeit t
function M.export_file(label, t)
  local _, v = reaper.GetProjExtState(0, EXT, "exp_files")
  for line in (v or ""):gmatch("[^\n]+") do
    local l, a, b, path = line:match("^([^\t]*)\t([^\t]*)\t([^\t]*)\t(.*)$")
    a, b = tonumber(a), tonumber(b)
    if l == label and a and t >= a and t < b and exists(path) then return path, t - a end
  end
end

-- Formate aus einem Markernamen „Export Klick L - neu in 44,1 + 48: …“
function M.new_formats(name)
  local fl = name:match("neu in (.-):") or name:match("neu in (.*)$")
  local out = {}
  if fl then for x in fl:gmatch("[^+]+") do out[#out + 1] = x:match("^%s*(.-)%s*$") end end
  return out
end

-- Ausschnitt einer Datei abspielen: SWS-Preview (REAPERs Audiogerät), sonst SoX auf den Standardausgang
local preview, preview_src
function M.stop_preview()
  if preview and reaper.CF_Preview_Stop then reaper.CF_Preview_Stop(preview) end
  if preview_src then reaper.PCM_Source_Destroy(preview_src) end
  preview, preview_src = nil, nil
  os.execute("pkill -f " .. sh(M.TMP .. "/preview.sh") .. " >/dev/null 2>&1")
end
function M.play_excerpt(path, from, len, sox)
  M.stop_preview()
  from = math.max(0, from)
  if reaper.CF_CreatePreview then
    local src = reaper.PCM_Source_CreateFromFile(path)
    if not src then return nil, "Datei nicht lesbar." end
    preview, preview_src = reaper.CF_CreatePreview(src), src
    reaper.CF_Preview_SetValue(preview, "D_POSITION", from)
    reaper.CF_Preview_Play(preview)
    local stop_at, p = reaper.time_precise() + len, preview
    local function watch()
      if preview ~= p then return end
      if reaper.time_precise() >= stop_at then M.stop_preview() else reaper.defer(watch) end
    end
    reaper.defer(watch)
    return true
  end
  if not sox then return nil, "Zum Abhören wird SWS oder SoX benötigt." end
  mkdir(M.TMP)
  write_file(M.TMP .. "/preview.sh", PATHS .. sh(sox) .. " -q " .. sh(path) .. " -d trim " .. string.format("%.4f %.4f", from, len) .. "\n")
  reaper.ExecProcess("/bin/sh " .. M.TMP .. "/preview.sh", -1)
  return true
end

local CHECK_COL
function M.set_check_markers(ev)
  if not CHECK_COL then CHECK_COL = reaper.ColorToNative(235, 140, 40) | 0x1000000 end
  lib.undo_block("tonartstudio DDP: Export prüfen", function()
    for _, m in ipairs(lib.enum_all()) do
      if not m.isrgn and m.name:sub(1, #M.CHECK_PREFIX) == M.CHECK_PREFIX then reaper.DeleteProjectMarker(0, m.idx, false) end
    end
    for _, e in ipairs(ev) do
      local where
      if e.master then where = "schon im Master"
      else where = "neu in " .. table.concat(e.fl, " + ") end
      local name = string.format("%s %s%s - %s%s", M.CHECK_PREFIX, e.type, e.ch ~= "" and (" " .. e.ch) or "",
        where, e.detail ~= "" and (": " .. e.detail) or "")
      reaper.AddProjectMarker2(0, false, e.t, 0, name, -1, CHECK_COL)
    end
  end)
end

function M.cancel()
  os.execute("pkill -f " .. sh(M.TMP .. "/export.sh") .. " >/dev/null 2>&1")
  write_file(M.TMP .. "/done.txt", "1\n")
end


----------------------------------------------------------------------
-- Eigenes DDP: Deskriptoren aus den Markern, IMAGE.DAT = Rohdaten von SoX
----------------------------------------------------------------------
local function sec(t) return math.floor(t * 75 + 0.5) end

function M.ddp_spec(d)
  local akv = d.album and d.album.kv or {}
  local spec = {
    upc = akv.UPC or "", leadout = sec(lib.cd_end(d)), pregap = d.tracks[1] and sec(d.tracks[1].pos) or 0,
    album = { title = akv.ALBUM or "", performer = akv.PERFORMER or "", songwriter = akv.SONGWRITER or "",
      composer = "", arranger = "", message = "" },
    tracks = {}, cdtext = true, language = W.LANGUAGE_CODES[akv.LANGUAGE or ""] or 0x09,
    pq_name = "PQDESCR", image_name = "IMAGE.DAT", cdtext_name = "CDTEXT.BIN", scr = "0",
  }
  for i, t in ipairs(d.tracks) do
    local perf = (t.kv.PERFORMER and t.kv.PERFORMER ~= "") and t.kv.PERFORMER or (akv.PERFORMER or "")
    spec.tracks[i] = {
      idx1 = sec(t.pos), idx0 = (i > 1 and t.pause) and sec(t.pause.pos) or nil,
      isrc = t.kv.ISRC and lib.norm_isrc(t.kv.ISRC) or "", title = t.title or "", performer = perf,
      songwriter = t.kv.SONGWRITER or "", composer = t.kv.COMPOSER or "", arranger = "", message = "", ctrl = 0,
    }
  end
  return spec
end

-- Prüft vorab; liefert Liste von Fehlern (leer = gut)
function M.ddp_check(d)
  if #d.tracks == 0 then return { "Keine Trackmarker." } end
  local files, errs = W.build(M.ddp_spec(d))
  if not files then return errs end
  return {}
end

-- schreibt DDPID, DDPMS, CDTEXT.BIN, PQDESCR in p.image_dir
function M.write_descriptors(p, d)
  local spec = M.ddp_spec(d)
  local files, order = W.build(spec)
  if not files then return nil, table.concat(order, "\n") end
  os.execute("rm -rf " .. sh(p.image_dir))
  mkdir(p.image_dir)
  for _, name in ipairs(order) do
    if not write_file(p.image_dir .. "/" .. name, files[name]) then return nil, "Kann " .. name .. " nicht schreiben." end
  end
  p.ddp_order = order
  p.leadout = spec.leadout
  return true
end

-- WAV: Offset und Länge des data-Chunks
local function wav_data(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local h = f:read(12)
  if not h or h:sub(1, 4) ~= "RIFF" or h:sub(9, 12) ~= "WAVE" then f:close() return nil end
  local fmt
  while true do
    local ch = f:read(8)
    if not ch or #ch < 8 then break end
    local id, size = ch:sub(1, 4), string.unpack("<I4", ch, 5)
    if id == "fmt " then
      local b = f:read(size)
      fmt = { tag = string.unpack("<I2", b, 1), ch = string.unpack("<I2", b, 3), sr = string.unpack("<I4", b, 5),
        bits = string.unpack("<I2", b, 15) }
      if size % 2 == 1 then f:read(1) end
    elseif id == "data" then
      local off = f:seek()
      f:close()
      return off, size, fmt
    else
      f:seek("cur", size + size % 2)
    end
  end
  f:close()
  return nil
end

-- Vergleicht IMAGE.DAT mit den Audiodaten der SoX-Datei; Rest muss digitale Stille sein
function M.verify_image(p)
  local img = p.image_dir .. "/IMAGE.DAT"
  local off, size, fmt = wav_data(M.TMP .. "/cd_full.wav")
  if not off then return nil, "16/44,1-Datei nicht lesbar." end
  if not fmt or fmt.sr ~= 44100 or fmt.bits ~= 16 or fmt.ch ~= 2 then return nil, "16/44,1-Datei hat falsches Format." end
  local want = p.leadout * W.SECTOR
  local a, b = io.open(M.TMP .. "/cd_full.wav", "rb"), io.open(img, "rb")
  if not a or not b then return nil, "IMAGE.DAT fehlt." end
  local isize = b:seek("end"); b:seek("set", 0)
  if isize ~= want then a:close(); b:close(); return nil, ("IMAGE.DAT hat %d statt %d Bytes."):format(isize, want) end
  if size > want then size = want end -- alles hinter CD-Ende gehört nicht auf die CD
  a:seek("set", off)
  local left, CH = size, 4 * 1024 * 1024
  while left > 0 do
    local n = math.min(CH, left)
    if a:read(n) ~= b:read(n) then a:close(); b:close(); return nil, "IMAGE.DAT weicht von der SoX-Datei ab!" end
    left = left - n
  end
  local rest = b:read("a") or ""
  a:close(); b:close()
  if rest:find("[^%z]") then return nil, "Auffüllung am Ende ist nicht still." end
  return true
end

----------------------------------------------------------------------
-- Schritt 3 (Alternative): DDP aus der 16/44,1-Datei im temporären Projekt
----------------------------------------------------------------------
function M.ddp_cfg() return reaper.GetExtState(EXT, "ddp_cfg") end
function M.forget_ddp_cfg() reaper.DeleteExtState(EXT, "ddp_cfg", true) end
local DDP_PREFIX = "IHBkZ" -- base64 von " pdd"

-- d = lib.read() des Originalprojekts. Liefert true | nil, meldung
function M.render_ddp(p, d)
  local cd = M.TMP .. "/cd_full.wav"
  if not exists(cd) then return nil, "16/44,1-Datei fehlt." end
  local orig = reaper.EnumProjects(-1)
  reaper.Main_OnCommand(40859, 0) -- New project tab
  local proj = reaper.EnumProjects(-1)
  if proj == orig then return nil, "Konnte kein temporäres Projekt öffnen." end
  local ok, err = pcall(function()
    reaper.GetSetProjectInfo(proj, "PROJECT_SRATE", 44100, true)
    reaper.GetSetProjectInfo(proj, "PROJECT_SRATE_USE", 1, true)
    reaper.InsertTrackAtIndex(0, false)
    local tr = reaper.GetTrack(proj, 0)
    local item = reaper.AddMediaItemToTrack(tr)
    local take = reaper.AddTakeToMediaItem(item)
    local src = reaper.PCM_Source_CreateFromFile(cd)
    reaper.SetMediaItemTake_Source(take, src)
    reaper.SetMediaItemInfo_Value(item, "D_POSITION", 0)
    reaper.SetMediaItemInfo_Value(item, "D_LENGTH", p.endpos)
    reaper.SetMediaItemInfo_Value(item, "D_FADEINLEN", 0)
    reaper.SetMediaItemInfo_Value(item, "D_FADEOUTLEN", 0)
    reaper.SetMediaItemInfo_Value(item, "D_FADEINLEN_AUTO", 0)
    reaper.SetMediaItemInfo_Value(item, "D_FADEOUTLEN_AUTO", 0)
    -- DDP-Marker übernehmen (keine Prüfmarker)
    local function add(e, name)
      reaper.AddProjectMarker2(proj, false, e.pos, 0, name, -1, e.color or 0)
    end
    for _, t in ipairs(d.tracks) do add(t, lib.build(t)) end
    for _, x in ipairs(d.pauses) do add(x, lib.build(x)) end
    if d.album then add(d.album, lib.build(d.album)) end
    if d.cdend then add(d.cdend, d.cdend.name) end
    reaper.UpdateArrange()

    mkdir(p.ddp_dir)
    local cfg = M.ddp_cfg()
    set_render(proj, p.ddp_dir, p.name, cfg ~= "" and cfg or nil, 44100, p.endpos)
    -- alte Version entfernen (nur innerhalb unseres DDP-Ordners), sonst fragt REAPER nach
    os.execute("rm -rf " .. sh(p.ddp_dir .. "/" .. p.name))
    for _, t in ipairs(targets(proj)) do
      if t:sub(1, #p.ddp_dir + 1) == p.ddp_dir .. "/" then os.execute("rm -rf " .. sh(t)) end
    end
    if cfg ~= "" then
      reaper.Main_OnCommand(RENDER_NOW, 0)
    else
      reaper.ShowMessageBox("Einmalig: Im folgenden Renderdialog als Format \"DDP\" wählen und auf Render klicken.\n"
        .. "Alles andere ist schon eingestellt (44,1 kHz, kein Dither, Grenzen 0 bis CD-Ende).\n"
        .. "Die DDP-Einstellung wird danach gemerkt.", "tonartstudio DDP Export", 0)
      reaper.Main_OnCommand(40015, 0)
      local _, f = reaper.GetSetProjectInfo_String(proj, "RENDER_FORMAT", "", false)
      if f and f:sub(1, #DDP_PREFIX) == DDP_PREFIX then reaper.SetExtState(EXT, "ddp_cfg", f, true) end
    end
    -- temporäres Projekt speichern (damit beim Schließen keine Rückfrage kommt) und schließen
    reaper.Main_SaveProjectEx(proj, M.TMP .. "/ddp_temp.rpp", 8)
  end)
  reaper.Main_OnCommand(40860, 0) -- Close current project tab
  reaper.SelectProjectInstance(orig)
  if not ok then return nil, "DDP-Schritt: " .. tostring(err) end
  if M.ddp_cfg() == "" then return nil, "DDP-Format nicht gewählt - DDP nicht erzeugt." end
  if not reaper.EnumerateFiles(p.ddp_dir, 0) and not reaper.EnumerateSubdirectories(p.ddp_dir, 0) then
    return nil, "Kein DDP im Zielordner - Rendern abgebrochen?"
  end
  return true
end

return M
