-- @noindex
-- tonartstudio_DDP_check.lua
-- Audio-Prüfung: ruft tonartstudio_DDP_audiocheck.py (Python + numpy + soundfile) im Hintergrund auf
-- und setzt Prüfmarker ("?Klick L +38 dB" usw.), die der DDP-Renderer ignoriert.

local M = {}
local lib, decode, dir
function M.init(l, json_decode, script_dir) lib, decode, dir = l, json_decode, script_dir end

M.TMP = "/tmp/tonartstudio_ddp_check"
M.PREFIX = "?"
M.COL = nil

local PATHS = 'export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/Current/bin:$PATH"\n'

local function sh_quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function write_file(p, c) local f = io.open(p, "wb"); if not f then return false end; f:write(c); f:close(); return true end
local function read_file(p) local f = io.open(p, "rb"); if not f then return nil end; local s = f:read("*a"); f:close(); return s end
local function ensure_tmp() os.execute("mkdir -p " .. sh_quote(M.TMP)) end

local function col()
  if not M.COL then M.COL = reaper.ColorToNative(235, 190, 40) | 0x1000000 end
  return M.COL
end

----------------------------------------------------------------------
-- JSON schreiben (nur was wir brauchen)
----------------------------------------------------------------------
local function enc(v)
  local t = type(v)
  if t == "table" then
    if #v > 0 or next(v) == nil then
      local o = {}
      for _, x in ipairs(v) do o[#o + 1] = enc(x) end
      return "[" .. table.concat(o, ",") .. "]"
    end
    local o = {}
    for k, x in pairs(v) do o[#o + 1] = enc(tostring(k)) .. ":" .. enc(x) end
    return "{" .. table.concat(o, ",") .. "}"
  elseif t == "string" then
    return '"' .. v:gsub('[%c"\\]', function(c)
      if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" elseif c == "\n" then return "\\n" end
      return string.format("\\u%04x", c:byte())
    end) .. '"'
  elseif t == "number" then
    return string.format("%.9g", v)
  elseif t == "boolean" then
    return v and "true" or "false"
  end
  return "null"
end
M.encode = enc

----------------------------------------------------------------------
-- Python finden / Pakete pruefen / installieren
----------------------------------------------------------------------
-- Liefert pfad, pakete_ok (bool), meldung
-- Eigene Python-Umgebung (venv): Homebrew-Python erlaubt kein pip install (PEP 668),
-- deshalb kommen numpy und soundfile in ein eigenes venv, das nur dieses Skript benutzt.
M.VENV = (os.getenv("HOME") or "") .. "/Library/Application Support/tonartstudio_DDP/venv"
M.VENV_PY = M.VENV .. "/bin/python3"

local function has_packages(py)
  write_file(M.TMP .. "/chkpkg.sh", PATHS .. sh_quote(py) .. ' -c "import numpy, soundfile" 2>&1\n')
  local out = reaper.ExecProcess("/bin/sh " .. M.TMP .. "/chkpkg.sh", 20000) or ""
  return out:match("^(%-?%d+)") == "0"
end

-- Liefert python, pakete_ok, meldung. Reihenfolge: eigener Pfad, eigenes venv, python3 im PATH.
function M.find_python(custom)
  ensure_tmp()
  if custom and custom ~= "" then
    if has_packages(custom) then return custom, true, "Python bereit: " .. custom end
    return custom, false, "numpy/soundfile fehlen für " .. custom
  end
  local f = io.open(M.VENV_PY, "rb")
  if f then
    f:close()
    if has_packages(M.VENV_PY) then return M.VENV_PY, true, "Python bereit (eigene Umgebung)" end
  end
  write_file(M.TMP .. "/findpy.sh", PATHS .. "command -v python3\n")
  local out = reaper.ExecProcess("/bin/sh " .. M.TMP .. "/findpy.sh", 8000) or ""
  local code, rest = out:match("^(%-?%d+)\n?(.*)$")
  if code ~= "0" then return nil, false, "Python 3 nicht gefunden." end
  local py = (rest or ""):match("([^\r\n]+)")
  if has_packages(py) then return py, true, "Python bereit: " .. py end
  return py, false, "numpy/soundfile fehlen (" .. py .. ")"
end

-- legt das venv mit dem gefundenen Python an und installiert numpy + soundfile hinein
function M.install_packages(py)
  ensure_tmp()
  os.remove(M.TMP .. "/pipdone.txt")
  local log = sh_quote(M.TMP .. "/pip.log")
  local script = PATHS
    .. "{ " .. sh_quote(py) .. " -m venv " .. sh_quote(M.VENV)
    .. " && " .. sh_quote(M.VENV_PY) .. " -m pip install --upgrade pip"
    .. " && " .. sh_quote(M.VENV_PY) .. " -m pip install numpy soundfile; } > " .. log .. " 2>&1\n"
    .. "echo $? > " .. sh_quote(M.TMP .. "/pipdone.txt") .. "\n"
  write_file(M.TMP .. "/pip.sh", script)
  reaper.ExecProcess("/bin/sh " .. M.TMP .. "/pip.sh", -1)
end

-- nil = laeuft, true/false = fertig (Erfolg), log
function M.install_poll()
  local d = read_file(M.TMP .. "/pipdone.txt")
  if not d then return nil end
  return tonumber(d:match("%-?%d+")) == 0, (read_file(M.TMP .. "/pip.log") or ""):sub(-600)
end

----------------------------------------------------------------------
-- Auftraege aus Spur 1 (oder markierten Items)
----------------------------------------------------------------------
function M.jobs(use_selected)
  local items, src = {}, ""
  local nsel = reaper.CountSelectedMediaItems(0)
  if use_selected and nsel > 0 then
    for i = 0, nsel - 1 do items[#items + 1] = reaper.GetSelectedMediaItem(0, i) end
    src = nsel .. " markierte Items"
  elseif reaper.CountTracks(0) > 0 then
    local tr = reaper.GetTrack(0, 0)
    for i = 0, reaper.CountTrackMediaItems(tr) - 1 do items[#items + 1] = reaper.GetTrackMediaItem(tr, i) end
    src = #items .. " Items auf Spur 1"
  end
  local jobs, skipped, total = {}, 0, 0
  for _, it in ipairs(items) do
    local take = reaper.GetActiveTake(it)
    local source = take and reaper.GetMediaItemTake_Source(take)
    local path = source and reaper.GetMediaSourceFileName(source) or ""
    if take and path ~= "" and not reaper.TakeIsMIDI(take) then
      local len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
      jobs[#jobs + 1] = {
        path = path,
        item_pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION"),
        offset = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS"),
        length = len,
        rate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE"),
        fadein = math.max(reaper.GetMediaItemInfo_Value(it, "D_FADEINLEN"), reaper.GetMediaItemInfo_Value(it, "D_FADEINLEN_AUTO")),
        fadeout = math.max(reaper.GetMediaItemInfo_Value(it, "D_FADEOUTLEN"), reaper.GetMediaItemInfo_Value(it, "D_FADEOUTLEN_AUTO")),
      }
      total = total + len
    else
      skipped = skipped + 1
    end
  end
  return jobs, src, total, skipped
end

----------------------------------------------------------------------
-- Pruefung starten / abfragen
----------------------------------------------------------------------
function M.start(py, jobs, checks, sens)
  ensure_tmp()
  for _, f in ipairs({ "out.json", "progress.txt", "done.txt", "err.txt" }) do os.remove(M.TMP .. "/" .. f) end
  local cfg = { jobs = jobs, checks = checks, sensitivity = sens,
                progress = M.TMP .. "/progress.txt", out = M.TMP .. "/out.json" }
  if not write_file(M.TMP .. "/in.json", enc(cfg)) then return nil, "Konnte Temp-Datei nicht schreiben." end
  local script = dir .. "tonartstudio_DDP_audiocheck.py"
  if not read_file(script) then return nil, "tonartstudio_DDP_audiocheck.py fehlt im Skriptordner." end
  write_file(M.TMP .. "/run.sh", PATHS .. sh_quote(py) .. " " .. sh_quote(script) .. " " .. sh_quote(M.TMP .. "/in.json")
    .. " > " .. sh_quote(M.TMP .. "/err.txt") .. " 2>&1\necho $? > " .. sh_quote(M.TMP .. "/done.txt") .. "\n")
  reaper.ExecProcess("/bin/sh " .. M.TMP .. "/run.sh", -1)
  return true
end

-- "running", fortschritt | "done", ergebnis | "error", meldung
function M.poll()
  local done = read_file(M.TMP .. "/done.txt")
  if not done then
    return "running", tonumber(read_file(M.TMP .. "/progress.txt") or "") or 0
  end
  local code = tonumber(done:match("%-?%d+")) or -1
  if code ~= 0 then
    local e = (read_file(M.TMP .. "/err.txt") or ""):sub(-500)
    if code == 3 then e = "numpy/soundfile fehlen. " .. e end
    return "error", "Analyse mit Fehler beendet (" .. code .. "): " .. e
  end
  local ok, res = pcall(decode, read_file(M.TMP .. "/out.json") or "")
  if not ok or type(res) ~= "table" then return "error", "Ergebnis nicht lesbar." end
  return "done", res
end

----------------------------------------------------------------------
-- Pruefmarker
----------------------------------------------------------------------
function M.is_check(name) return name:sub(1, 1) == M.PREFIX end

function M.clear_markers()
  local n = 0
  lib.undo_block("tonartstudio DDP: Prüfmarker löschen", function()
    for _, m in ipairs(lib.enum_all()) do
      if not m.isrgn and M.is_check(m.name) then reaper.DeleteProjectMarker(0, m.idx, false); n = n + 1 end
    end
  end)
  return n
end

function M.set_markers(findings)
  lib.undo_block("tonartstudio DDP: Audio-Prüfung", function()
    for _, m in ipairs(lib.enum_all()) do
      if not m.isrgn and M.is_check(m.name) and m.name:sub(1, 5) ~= "?Over" then reaper.DeleteProjectMarker(0, m.idx, false) end
    end
    for _, f in ipairs(findings) do
      local name = M.PREFIX .. f.type .. ((f.ch and f.ch ~= "") and (" " .. f.ch) or "") .. ((f.detail and f.detail ~= "") and (" - " .. f.detail) or "")
      reaper.AddProjectMarker2(0, false, f.t, 0, name, -1, col())
    end
  end)
end

-- Liste der Pruefmarker im Projekt: { idx, pos, name }
function M.list()
  local out = {}
  for _, m in ipairs(lib.enum_all()) do
    if not m.isrgn and M.is_check(m.name) then out[#out + 1] = { idx = m.idx, pos = m.pos, name = m.name:sub(2) } end
  end
  table.sort(out, function(a, b) return a.pos < b.pos end)
  return out
end

function M.remove(idx)
  lib.undo_block("tonartstudio DDP: Prüfmarker erledigt", function() reaper.DeleteProjectMarker(0, idx, false) end)
end

return M
