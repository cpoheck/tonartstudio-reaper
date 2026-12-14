-- @noindex
-- tonartstudio_DDP_import.lua
-- Labelcopy-Import: Analyse per Claude Code (claude -p, nutzt das Claude-Abo) oder per
-- Kopieren/Einfuegen ueber den Claude-Chat. Danach Pruefung, Vorschau und Uebernahme.

local M = {}
local lib

function M.init(l) lib = l end

M.TMP = "/tmp/tonartstudio_ddp_import"
M.TIMEOUT = 240

----------------------------------------------------------------------
-- JSON (Dekodierer, ausreichend fuer die Modellantwort)
----------------------------------------------------------------------
function M.decode(str)
  local pos = 1
  local function err(m) error("JSON: " .. m .. " (Position " .. pos .. ")", 0) end
  local function ws() pos = str:find("[^ \t\r\n]", pos) or (#str + 1) end
  local val
  local ESC = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/', b = '\b', f = '\f', n = '\n', r = '\r', t = '\t' }
  local function string_()
    pos = pos + 1
    local out = {}
    while true do
      local c = str:sub(pos, pos)
      if c == "" then err("String nicht beendet") end
      if c == '"' then pos = pos + 1; break end
      if c == "\\" then
        local e = str:sub(pos + 1, pos + 1)
        if ESC[e] then
          out[#out + 1] = ESC[e]; pos = pos + 2
        elseif e == "u" then
          local cp = tonumber(str:sub(pos + 2, pos + 5), 16)
          if not cp then err("ungueltiges \\u") end
          pos = pos + 6
          if cp >= 0xD800 and cp <= 0xDBFF and str:sub(pos, pos + 1) == "\\u" then
            local lo = tonumber(str:sub(pos + 2, pos + 5), 16)
            if lo then cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00); pos = pos + 6 end
          end
          out[#out + 1] = utf8.char(cp)
        else
          err("ungueltige Escape-Sequenz")
        end
      else
        local j = str:find('["\\]', pos)
        if not j then err("String nicht beendet") end
        out[#out + 1] = str:sub(pos, j - 1)
        pos = j
      end
    end
    return table.concat(out)
  end
  function val()
    ws()
    local c = str:sub(pos, pos)
    if c == "{" then
      pos = pos + 1
      local t = {}
      ws()
      if str:sub(pos, pos) == "}" then pos = pos + 1; return t end
      while true do
        ws()
        if str:sub(pos, pos) ~= '"' then err("Schluessel erwartet") end
        local k = string_()
        ws()
        if str:sub(pos, pos) ~= ":" then err("':' erwartet") end
        pos = pos + 1
        t[k] = val()
        ws()
        local dch = str:sub(pos, pos)
        pos = pos + 1
        if dch == "}" then return t elseif dch ~= "," then err("',' oder '}' erwartet") end
      end
    elseif c == "[" then
      pos = pos + 1
      local t = {}
      ws()
      if str:sub(pos, pos) == "]" then pos = pos + 1; return t end
      while true do
        local v = val()
        if v ~= nil then t[#t + 1] = v end
        ws()
        local dch = str:sub(pos, pos)
        pos = pos + 1
        if dch == "]" then return t elseif dch ~= "," then err("',' oder ']' erwartet") end
      end
    elseif c == '"' then
      return string_()
    elseif str:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
    elseif str:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
    elseif str:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
    else
      local num = str:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
      if not num or num == "" then err("Wert erwartet") end
      pos = pos + #num
      return tonumber(num)
    end
  end
  return val()
end

-- JSON-Objekt aus einer Modellantwort holen (entfernt Code-Zaeune und Text drumherum)
function M.extract_json(text)
  if type(text) ~= "string" then return nil, "Keine Antwort." end
  local a = text:find("{", 1, true)
  local b
  for i = #text, 1, -1 do if text:sub(i, i) == "}" then b = i; break end end
  if not a or not b or b < a then return nil, "In der Antwort steht kein JSON." end
  local ok, res = pcall(M.decode, text:sub(a, b))
  if not ok then return nil, res end
  return res
end

----------------------------------------------------------------------
-- Prompt
----------------------------------------------------------------------
M.PROMPT = [[You extract metadata for an audio CD (DDP master) from a label copy that the user pasted as plain text (below, or on stdin). The text may come from a PDF or a spreadsheet: labels and values can be separated or scrambled, columns can be merged. It may describe several releases (CD, vinyl, digital).

Return ONLY one JSON object - no explanation, no markdown, no code fences - with exactly this structure:
{"album":{"title":string|null,"artist":string|null,"genre":string|null,"ean":[{"value":string,"kind":"CD"|"digital"|"vinyl"|"unknown"}]},
 "tracks":[{"n":number,"title":string,"title_suggestion":string|null,"artist":string|null,"isrc":string|null,"duration":string|null,"composer":string|null,"file":string|null}],
 "notes":[string]}

Rules:
- Use the CD release: its track list, order and numbering. Ignore vinyl sides and digital-only bonus tracks.
- Copy values exactly as written; only trim surrounding whitespace. Never invent values; use null when a value is not given.
- title_suggestion: only if a title obviously contains a transliterated German umlaut (e.g. UEBER -> ÜBER, Durchfuhrung -> Durchführung) or an obvious text-extraction artifact. Keep the original capitalisation. Otherwise null.
- artist: the performing artist for that track as given (often the same for all tracks).
- isrc: the 12-character code without spaces or hyphens.
- ean: every EAN/UPC barcode in the text, digits only, with the release it belongs to.
- genre: only if a genre is explicitly stated, otherwise null.
- duration: as written (e.g. "05:08" or "05:08:00").
- composer: composer name(s) of that track as written; null if not given.
- file: only if a list of MIX FILES is given below the label copy: the exact file name (copied character by character from that list) that contains the mix of this track, otherwise null. If several files belong to the same track, choose the newest: highest revision/version (R03 > R02, V3 > V2), then the newest date in the name (YYYYMMDD / YYMMDD). Never assign one file to two tracks.
- notes: at most 5 short notes IN GERMAN about ambiguities or things the user should check.

Do not use any tools. Answer with the JSON object only.]]

local function files_block(files)
  if not files or #files == 0 then return "" end
  return "\n----- MIX FILES -----\n" .. table.concat(files, "\n") .. "\n----- END MIX FILES -----\n"
end
M.files_block = files_block

function M.full_prompt(text, files)
  return M.PROMPT .. "\n\n----- LABELCOPY -----\n" .. text .. "\n----- ENDE -----\n" .. files_block(files)
end

----------------------------------------------------------------------
-- Claude Code finden und asynchron starten
----------------------------------------------------------------------
local PATHS = 'export PATH="$HOME/.local/bin:$HOME/.claude/local:$HOME/.npm-global/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"\n'

local function write_file(path, content)
  local f = io.open(path, "wb")
  if not f then return false end
  f:write(content)
  f:close()
  return true
end

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end
M.read_file = read_file

local function sh_quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function ensure_tmp()
  os.execute("mkdir -p " .. sh_quote(M.TMP))
end

-- Liefert Pfad zu claude oder nil
function M.find_claude(custom)
  if custom and custom ~= "" then
    local f = io.open(custom, "rb")
    if f then f:close(); return custom end
    return nil
  end
  ensure_tmp()
  local script = M.TMP .. "/detect.sh"
  write_file(script, PATHS .. "command -v claude\n")
  local out = reaper.ExecProcess("/bin/sh " .. script, 8000) or ""
  local code, rest = out:match("^(%-?%d+)\n?(.*)$")
  if code ~= "0" then return nil end
  local p = (rest or ""):match("([^\r\n]+)")
  return p
end

-- Startet die Analyse im Hintergrund. Liefert true | nil, meldung
function M.start(claude, text, files)
  ensure_tmp()
  for _, f in ipairs({ "out.json", "err.txt", "done.txt" }) do os.remove(M.TMP .. "/" .. f) end
  if not write_file(M.TMP .. "/input.txt", text .. "\n" .. files_block(files)) then return nil, "Konnte Temp-Datei nicht schreiben." end
  write_file(M.TMP .. "/prompt.txt", M.PROMPT)
  local script = PATHS
    .. "cd " .. sh_quote(M.TMP) .. " || exit 1\n"
    .. sh_quote(claude) .. ' -p "$(cat prompt.txt)" --output-format json --max-turns 2 < input.txt > out.json 2> err.txt\n'
    .. "echo $? > done.txt\n"
  write_file(M.TMP .. "/run.sh", script)
  reaper.ExecProcess("/bin/sh " .. M.TMP .. "/run.sh", -1)
  return true
end

-- Prueft, ob die Analyse fertig ist.
-- Liefert "running" | "done", result | "error", meldung
function M.poll()
  local done = read_file(M.TMP .. "/done.txt")
  -- leer = die Shell hat die Datei angelegt, den Exit-Code aber noch nicht geschrieben: läuft noch
  if not done or not done:find("%d") then return "running" end
  local code = tonumber(done:match("%-?%d+")) or -1
  local out = read_file(M.TMP .. "/out.json") or ""
  if code ~= 0 then
    local e = (read_file(M.TMP .. "/err.txt") or "") .. "\n" .. out
    e = e:gsub("^%s+", ""):sub(1, 400)
    if e:lower():find("login") or e:lower():find("auth") then
      e = e .. "\n(Claude Code einmal im Terminal starten und mit deinem Claude-Konto anmelden.)"
    end
    return "error", "Claude Code ist mit Fehler beendet (" .. code .. "): " .. e
  end
  local wrapper = M.extract_json(out)
  local text = (type(wrapper) == "table" and type(wrapper.result) == "string") and wrapper.result or out
  if type(wrapper) == "table" and wrapper.is_error then
    return "error", "Claude Code meldet einen Fehler: " .. tostring(wrapper.result or ""):sub(1, 300)
  end
  local res, e2 = M.extract_json(text)
  if not res then return "error", "Antwort nicht lesbar: " .. tostring(e2) end
  return "done", M.normalize(res)
end

----------------------------------------------------------------------
-- Ergebnis aufbereiten
----------------------------------------------------------------------
local function trim(s)
  if type(s) ~= "string" then return nil end
  s = s:gsub("^%s+", ""):gsub("%s+$", "")
  if s == "" then return nil end
  return s
end

function M.normalize(res)
  local r = { album = {}, tracks = {}, notes = {}, eans = {} }
  local a = type(res.album) == "table" and res.album or {}
  r.album.title = trim(a.title)
  r.album.artist = trim(a.artist)
  r.album.genre = trim(a.genre)
  for _, e in ipairs(type(a.ean) == "table" and a.ean or {}) do
    local v = type(e) == "table" and tostring(e.value or ""):gsub("%D", "") or tostring(e):gsub("%D", "")
    if v ~= "" then
      r.eans[#r.eans + 1] = { value = v, kind = type(e) == "table" and tostring(e.kind or "unknown") or "unknown", ok = lib.upc_ok(v) }
    end
  end
  -- Vorauswahl: gueltige CD-EAN, sonst erste gueltige, sonst erste
  r.ean_idx = 0
  for i, e in ipairs(r.eans) do if e.ok and e.kind == "CD" then r.ean_idx = i; break end end
  if r.ean_idx == 0 then for i, e in ipairs(r.eans) do if e.ok then r.ean_idx = i; break end end end
  if r.ean_idx == 0 and #r.eans > 0 then r.ean_idx = 1 end

  local tr = type(res.tracks) == "table" and res.tracks or {}
  table.sort(tr, function(x, y) return (tonumber(x.n) or 0) < (tonumber(y.n) or 0) end)
  for _, t in ipairs(tr) do
    if type(t) == "table" then
      local isrc = t.isrc and lib.norm_isrc(t.isrc) or nil
      if isrc == "" then isrc = nil end
      local sugg = trim(t.title_suggestion)
      local title = trim(t.title) or ""
      if sugg == title then sugg = nil end
      r.tracks[#r.tracks + 1] = {
        title = title, suggestion = sugg, use_sugg = sugg ~= nil,
        artist = trim(t.artist), isrc = isrc, isrc_ok = isrc and lib.isrc_ok(isrc) or false,
        duration = trim(t.duration), composer = trim(t.composer), file = trim(t.file),
      }
    end
  end
  for _, n in ipairs(type(res.notes) == "table" and res.notes or {}) do
    if type(n) == "string" and n ~= "" then r.notes[#r.notes + 1] = n end
  end
  -- Album-Artist: angegeben, sonst gemeinsamer Track-Artist
  if not r.album.artist and #r.tracks > 0 then
    local first = r.tracks[1].artist
    local same = first ~= nil
    for _, t in ipairs(r.tracks) do if t.artist ~= first then same = false end end
    if same then r.album.artist = first end
  end
  return r
end

-- Dauer aus der Labelcopy in Sekunden ("05:08", "05:08:00" = mm:ss:ff, "1:02:03" mit Stunden bei > 59 min unklar)
function M.duration_s(s)
  if not s then return nil end
  return lib.parse_time(s)
end

-- Tracklaengen im Projekt (bis zur naechsten Pause bzw. CD-Ende)
function M.track_lengths(d)
  local endpos = lib.cd_end(d)
  local L = {}
  for i, t in ipairs(d.tracks) do
    local nxt = d.tracks[i + 1]
    local e = nxt and (nxt.pause and nxt.pause.pos or nxt.pos) or endpos
    L[i] = e - t.pos
  end
  return L
end

----------------------------------------------------------------------
-- Uebernehmen
----------------------------------------------------------------------
-- choice = { title, artist, isrc, composer, album } (true/false), ean_idx
function M.apply(r, choice)
  local d = lib.read()
  local n = math.min(#d.tracks, #r.tracks)
  local album_artist = r.album.artist
  if not album_artist and d.album then album_artist = d.album.kv.PERFORMER end
  lib.undo_block("tonartstudio DDP: Labelcopy übernehmen", function()
    local prev_isrc
    for i = 1, n do
      local t, lc = d.tracks[i], r.tracks[i]
      if choice.title and lc.title ~= "" then
        t.title = (lc.use_sugg and lc.suggestion) or lc.title
      end
      if choice.artist and lc.artist then
        lib.set_kv(t, "PERFORMER", lc.artist)
        lib.set_manual("perf", t.idx, lc.artist ~= album_artist)
      end
      if choice.isrc and lc.isrc and lc.isrc_ok then
        lib.set_kv(t, "ISRC", lc.isrc)
        local auto = prev_isrc and lib.isrc_inc(prev_isrc) == lc.isrc
        lib.set_manual("isrc", t.idx, not auto)
      end
      if choice.composer and lc.composer then
        lib.set_kv(t, "COMPOSER", lc.composer)
      end
      prev_isrc = (t.kv.ISRC and t.kv.ISRC ~= "") and lib.norm_isrc(t.kv.ISRC) or nil
      lib.write(t)
    end
    if choice.album then
      local kv = {}
      if r.album.title then kv.ALBUM = r.album.title end
      if album_artist then kv.PERFORMER = album_artist end
      local e = r.eans[choice.ean_idx or r.ean_idx]
      if e then kv.UPC = e.value end
      if r.album.genre then kv.GENRE = r.album.genre end
      lib.save_album(kv)    -- enthaelt sync()
    else
      lib.sync()
    end
  end)
  return n
end

return M
