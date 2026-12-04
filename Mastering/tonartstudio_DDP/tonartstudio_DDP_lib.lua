-- @noindex
-- tonartstudio_DDP_lib.lua
-- Gemeinsame Bibliothek fuer die Tonart-DDP-Werkzeuge in REAPER.
--
-- Marker-Syntax (DDP-Rendering in REAPER, nach dem Template aus dem DDP-Workflow-Gist):
--   !                                           Pausenmarker  (INDEX 0 = Beginn der Pause/Pregap)
--   #Titel|PERFORMER=Artist|ISRC=XXXXXXXXXXXX   Trackmarker   (INDEX 1 = Trackstart)
--   @ALBUM=..|PERFORMER=..|SONGWRITER=..|UPC=..|GENRE=..|LANGUAGE=..   Albummarker
--
-- CD-Frame = 1/75 s.

local M = {}

M.FPS = 75
local EPS = 1e-6

-- Vorlauf vor Track 1: Track 1 liegt immer genau hier, der Pausenmarker "!" bei 0.
-- Falls ein DDP-Player nach dem Export 4 s statt 2 s Vorlauf zeigt, fuegt REAPER
-- die 2 s selbst hinzu - dann bitte melden, das Verhalten muss dann umgestellt werden.
M.FIRST_START = 2.0

-- Ab dieser Textmenge (Bytes, alle CD-Text-Felder) wird gewarnt.
M.CDTEXT_WARN_BYTES = 2500

local function col(r, g, b) return reaper.ColorToNative(r, g, b) | 0x1000000 end
M.COL_TRACK = col(214, 69, 65)
M.COL_PAUSE = col(70, 130, 200)
M.COL_ALBUM = col(80, 170, 100)
M.COL_END   = col(150, 90, 200)

-- CD-Ende-Marker: wird vom DDP-Renderer ignoriert (kein #/!/@), bestimmt aber das Exportende.
M.END_NAME = "CD END"

-- Maximale Spielzeit (80-min-Rohling/Pressung). Darueber Fehler, ab WARN Warnung.
M.MAX_LEN  = 79 * 60 + 59 + 74 / 75
M.WARN_LEN = 79 * 60 + 30

function M.is_end(name) return name == M.END_NAME end
-- Marker, die das Skript verwaltet (werden auf CD-Frames gerundet)
function M.is_ours(name)
  local c = name:sub(1, 1)
  return c == "#" or c == "!" or c == "@" or name == M.END_NAME
end

M.TRACK_KEYS = { "PERFORMER", "ISRC", "COMPOSER" }
M.ALBUM_KEYS = { "ALBUM", "PERFORMER", "SONGWRITER", "UPC", "GENRE", "LANGUAGE" }
M.CDTEXT_ALBUM_KEYS = { "ALBUM", "PERFORMER", "SONGWRITER" }

----------------------------------------------------------------------
-- Undo (verschachtelbar: innere Bloecke laufen im aeusseren mit)
----------------------------------------------------------------------
local depth = 0
M.batch = false   -- true: keine eigenen Undo-Bloecke (mehrstufige Aktion setzt am Ende Undo_OnStateChange)
function M.undo_block(name, fn)
  if depth > 0 or M.batch then return fn() end
  depth = 1
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  local res = table.pack(pcall(fn))
  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock(name, -1)
  depth = 0
  if not res[1] then error(res[2], 0) end
  return table.unpack(res, 2, res.n)
end

----------------------------------------------------------------------
-- Zeit / CD-Frames
----------------------------------------------------------------------
function M.q(t) return math.floor(t * M.FPS + 0.5) / M.FPS end

function M.on_grid(t)
  local f = t * M.FPS
  return math.abs(f - math.floor(f + 0.5)) < 0.002
end

function M.fmt_cd(t)
  if t == nil then return "-" end
  local neg = t < 0
  if neg then t = -t end
  local f = math.floor(t * M.FPS + 0.5)
  local s = string.format("%02d:%02d:%02d", math.floor(f / 4500), math.floor((f % 4500) / 75), f % 75)
  return neg and ("-" .. s) or s
end

----------------------------------------------------------------------
-- ISRC / UPC
----------------------------------------------------------------------
function M.norm_isrc(s) return ((s or ""):gsub("[%s%-]", "")):upper() end

function M.isrc_ok(s) return s:match("^%a%a%w%w%w%d%d%d%d%d%d%d$") ~= nil end

-- Naechste ISRC (Laufnummer = letzte 5 Stellen + 1). nil bei ungueltig oder 99999.
function M.isrc_inc(s)
  s = M.norm_isrc(s)
  if not M.isrc_ok(s) then return nil end
  local n = tonumber(s:sub(8))
  if n >= 99999 then return nil end
  return s:sub(1, 7) .. string.format("%05d", n + 1)
end

function M.upc_ok(s)
  if not s:match("^%d+$") then return false end
  if #s ~= 12 and #s ~= 13 then return false end
  local sum, w = 0, 3
  for i = #s - 1, 1, -1 do
    sum = sum + tonumber(s:sub(i, i)) * w
    w = 4 - w
  end
  return ((10 - sum % 10) % 10) == tonumber(s:sub(-1))
end

----------------------------------------------------------------------
-- CD-Text-Zeichen
----------------------------------------------------------------------
local TYPO = {
  [0x2018] = "'", [0x2019] = "'", [0x201A] = "'", [0x201B] = "'", [0x2032] = "'",
  [0x201C] = '"', [0x201D] = '"', [0x201E] = '"', [0x201F] = '"', [0x2033] = '"',
  [0x2012] = "-", [0x2013] = "-", [0x2014] = "-", [0x2015] = "-", [0x2212] = "-",
  [0x2026] = "...",
  [0x00A0] = " ", [0x2009] = " ", [0x200A] = " ", [0x202F] = " ", [0x2002] = " ", [0x2003] = " ",
}

-- Liefert level ("ok" | "warn" | "err"), meldung, laenge_in_bytes (Latin-1)
-- warn: Latin-1-Sonderzeichen (Umlaute usw.) - CD-Text kann sie, manche Player zeigen sie falsch
-- err : Zeichen ausserhalb Latin-1 (typografische Anfuehrungszeichen, Gedankenstrich, Emoji ...)
function M.cdtext_check(s)
  s = s or ""
  local warn, err, seen_w, seen_e = {}, {}, {}, {}
  local n = 0
  local ok = pcall(function()
    for _, cp in utf8.codes(s) do
      n = n + 1
      local ch = utf8.char(cp)
      if cp < 32 or (cp >= 127 and cp < 160) then
        if not seen_e["ctl"] then seen_e["ctl"] = true; err[#err + 1] = "Steuerzeichen" end
      elseif cp == 0xA0 or cp > 255 then
        local label = (cp == 0xA0) and "geschütztes Leerzeichen" or ch
        if not seen_e[label] then seen_e[label] = true; err[#err + 1] = label end
      elseif cp > 127 then
        if not seen_w[ch] then seen_w[ch] = true; warn[#warn + 1] = ch end
      end
    end
  end)
  if not ok then return "err", "ungültige Zeichenkodierung", #s end
  if #err > 0 then
    return "err", "CD-Text kann nicht: " .. table.concat(err, " "), n
  elseif #warn > 0 then
    return "warn", "Sonderzeichen " .. table.concat(warn, " ") .. " (manche Player zeigen sie falsch)", n
  end
  return "ok", nil, n
end

-- Typografische Zeichen durch CD-Text-sichere ersetzen
function M.fix_typo(s)
  local ok, out = pcall(function()
    local t = {}
    for _, cp in utf8.codes(s) do t[#t + 1] = TYPO[cp] or utf8.char(cp) end
    return table.concat(t)
  end)
  return ok and out or s
end

----------------------------------------------------------------------
-- Markernamen parsen / bauen
----------------------------------------------------------------------
local function clean(v)
  v = tostring(v or "")
  v = v:gsub("|", "-"):gsub("[\r\n]", " ")
  return v
end

function M.parse(name)
  local kind = name:sub(1, 1)
  local body = name:sub(2)
  local parts = {}
  for p in (body .. "|"):gmatch("(.-)|") do parts[#parts + 1] = p end
  local e = { kind = kind, title = "", kv = {}, order = {}, rest = {} }
  local start = 1
  if kind ~= "@" then
    e.title = parts[1] or ""
    start = 2
  end
  for i = start, #parts do
    local k, v = parts[i]:match("^([%w_]+)=(.*)$")
    if k then
      k = k:upper()
      if e.kv[k] == nil then e.order[#e.order + 1] = k end
      e.kv[k] = v
    elseif parts[i] ~= "" then
      e.rest[#e.rest + 1] = parts[i]
    end
  end
  return e
end

function M.build(e)
  local known = (e.kind == "@") and M.ALBUM_KEYS or M.TRACK_KEYS
  local isknown, out = {}, {}
  for _, k in ipairs(known) do
    isknown[k] = true
    local v = e.kv[k]
    if v ~= nil and v ~= "" then out[#out + 1] = k .. "=" .. clean(v) end
  end
  for _, k in ipairs(e.order) do
    if not isknown[k] then
      local v = e.kv[k]
      if v ~= nil and v ~= "" then out[#out + 1] = k .. "=" .. clean(v) end
    end
  end
  for _, r in ipairs(e.rest) do out[#out + 1] = r end
  if e.kind == "@" then return "@" .. table.concat(out, "|") end
  local name = e.kind .. clean(e.title)
  if #out > 0 then name = name .. "|" .. table.concat(out, "|") end
  return name
end

function M.set_kv(e, k, v)
  if e.kv[k] == nil then e.order[#e.order + 1] = k end
  e.kv[k] = v
end

----------------------------------------------------------------------
-- Marker lesen / schreiben
----------------------------------------------------------------------
local function enum_all()
  local list, i = {}, 0
  while true do
    local ret, isrgn, pos, rgnend, name, idx, color = reaper.EnumProjectMarkers3(0, i)
    if ret == nil or ret == false or ret == 0 then break end
    list[#list + 1] = { isrgn = isrgn, pos = pos, rgnend = rgnend, name = name, idx = idx, color = color }
    i = i + 1
  end
  return list
end
M.enum_all = enum_all

function M.max_item_end()
  local m = 0
  for i = 0, reaper.CountMediaItems(0) - 1 do
    local it = reaper.GetMediaItem(0, i)
    local e = reaper.GetMediaItemInfo_Value(it, "D_POSITION") + reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
    if e > m then m = e end
  end
  return m
end

function M.min_item_start()
  local m = math.huge
  for i = 0, reaper.CountMediaItems(0) - 1 do
    local p = reaper.GetMediaItemInfo_Value(reaper.GetMediaItem(0, i), "D_POSITION")
    if p < m then m = p end
  end
  return m
end

function M.read()
  local d = { tracks = {}, pauses = {}, album = nil, extra_albums = 0, cdend = nil, extra_ends = 0 }
  for _, m in ipairs(enum_all()) do
    if not m.isrgn then
      local c = m.name:sub(1, 1)
      if m.name == M.END_NAME then
        if d.cdend then d.extra_ends = d.extra_ends + 1
        else d.cdend = { idx = m.idx, pos = m.pos, color = m.color, name = m.name } end
      elseif c == "#" or c == "!" or c == "@" then
        local e = M.parse(m.name)
        e.idx, e.pos, e.color = m.idx, m.pos, m.color
        if c == "#" then d.tracks[#d.tracks + 1] = e
        elseif c == "!" then d.pauses[#d.pauses + 1] = e
        elseif d.album then d.extra_albums = d.extra_albums + 1
        else d.album = e end
      end
    end
  end
  table.sort(d.tracks, function(a, b) return a.pos < b.pos end)
  table.sort(d.pauses, function(a, b) return a.pos < b.pos end)
  local used = {}
  for ti, t in ipairs(d.tracks) do
    local prev = d.tracks[ti - 1]
    t.pause, t.npause = nil, 0
    for _, p in ipairs(d.pauses) do
      if p.pos <= t.pos + EPS and (not prev or p.pos > prev.pos + EPS) then
        t.npause = t.npause + 1
        used[p.idx] = true
        if not t.pause or p.pos > t.pause.pos then t.pause = p end
      end
    end
    t.pregap = t.pause and (t.pos - t.pause.pos) or 0
  end
  d.orphans = {}
  for _, p in ipairs(d.pauses) do
    if not used[p.idx] then d.orphans[#d.orphans + 1] = p end
  end
  return d
end

function M.write(e)
  reaper.SetProjectMarker3(0, e.idx, false, e.pos, 0, M.build(e), e.color or 0)
end

function M.cursor_pos()
  local ps = reaper.GetPlayState()
  if (ps & 5) ~= 0 then return reaper.GetPlayPosition() end
  return reaper.GetCursorPosition()
end

----------------------------------------------------------------------
-- Von Hand gesetzte Werte (Artist / ISRC) - im Projekt gespeichert
----------------------------------------------------------------------
local PEXT = "TonartDDP"

local function get_set(key)
  local _, v = reaper.GetProjExtState(0, PEXT, key)
  local s = {}
  for n in (v or ""):gmatch("%d+") do s[tonumber(n)] = true end
  return s
end

local function put_set(key, s)
  local t = {}
  for k in pairs(s) do t[#t + 1] = k end
  table.sort(t)
  reaper.SetProjExtState(0, PEXT, key, table.concat(t, ","))
end

function M.manual(field) return get_set("man_" .. field) end

function M.set_manual(field, idx, on)
  local s = get_set("man_" .. field)
  s[idx] = on and true or nil
  put_set("man_" .. field, s)
end

-- Fuellt Artist (aus Album-Artist) und ISRC (fortlaufend) fuer alle nicht von Hand
-- gesetzten Tracks. Beim ersten Lauf in einem Projekt werden vorhandene, abweichende
-- Werte als "von Hand" uebernommen, damit nichts ueberschrieben wird.
-- Kein eigener Undo-Block. Liefert Anzahl geaenderter Tracks.
-- dry = true: nur zaehlen, keine Marker schreiben.
function M.sync(dry)
  local d = M.read()
  local mi, mp = get_set("man_isrc"), get_set("man_perf")
  local ap = d.album and (d.album.kv.PERFORMER or "") or ""

  local _, init = reaper.GetProjExtState(0, PEXT, "init")
  if init ~= "1" then
    local base
    for _, t in ipairs(d.tracks) do
      local p = t.kv.PERFORMER or ""
      if p ~= "" and p ~= ap then mp[t.idx] = true end
      local i = M.norm_isrc(t.kv.ISRC or "")
      local exp = base and M.isrc_inc(base)
      if i ~= "" then
        if i ~= exp then mi[t.idx] = true end
        base = i
      else
        base = exp
      end
    end
    reaper.SetProjExtState(0, PEXT, "init", "1")
  end

  local present = {}
  for _, t in ipairs(d.tracks) do present[t.idx] = true end
  for k in pairs(mi) do if not present[k] then mi[k] = nil end end
  for k in pairs(mp) do if not present[k] then mp[k] = nil end end

  local changed, base = 0, nil
  for _, t in ipairs(d.tracks) do
    local dirty = false
    -- ISRC
    local i = M.norm_isrc(t.kv.ISRC or "")
    if mi[t.idx] and i == "" then mi[t.idx] = nil end
    if mi[t.idx] then
      base = i
    else
      local want = base and M.isrc_inc(base) or ""
      if want ~= i then M.set_kv(t, "ISRC", want); dirty = true end
      base = (want ~= "") and want or nil
    end
    -- Artist
    local p = t.kv.PERFORMER or ""
    if mp[t.idx] and p == "" then mp[t.idx] = nil end
    if not mp[t.idx] and p ~= ap then M.set_kv(t, "PERFORMER", ap); dirty = true end

    if dirty then
      if not dry then M.write(t) end
      changed = changed + 1
    end
  end
  put_set("man_isrc", mi)
  put_set("man_perf", mp)
  return changed
end

----------------------------------------------------------------------
-- Marker setzen / runden / Album
----------------------------------------------------------------------
-- Marker einfuegen. kind = "#" oder "!"
-- Der erste Trackmarker landet immer bei FIRST_START (mit Pausenmarker bei 0).
-- Vor Track 1 kann bei korrektem Vorlauf nichts eingefuegt werden.
function M.add_marker(kind, pos)
  pos = M.q(pos)
  local d = M.read()
  local first = (kind == "#" and #d.tracks == 0)
  if first then
    pos = M.FIRST_START
  elseif #d.tracks > 0 and M.lead_ok(d) and pos < d.tracks[1].pos + 0.5 / M.FPS then
    return nil, "Vor und auf Track 1 liegt der feste Vorlauf - dort kann kein Marker gesetzt werden."
  end
  local list = (kind == "#") and d.tracks or d.pauses
  for _, e in ipairs(list) do
    if math.abs(e.pos - pos) < 0.5 / M.FPS then
      return nil, "An dieser Position liegt schon ein Marker dieser Art."
    end
  end
  M.undo_block(kind == "#" and "tonartstudio DDP: Trackmarker setzen" or "tonartstudio DDP: Pausenmarker setzen", function()
    if kind == "#" then
      reaper.AddProjectMarker2(0, false, pos, 0, "#Track " .. (#d.tracks + 1), -1, M.COL_TRACK)
      if first then
        local has0 = false
        for _, p in ipairs(d.pauses) do if p.pos < 0.5 / M.FPS then has0 = true end end
        if not has0 then reaper.AddProjectMarker2(0, false, 0, 0, "!", -1, M.COL_PAUSE) end
      end
      M.sync()
    else
      reaper.AddProjectMarker2(0, false, pos, 0, "!", -1, M.COL_PAUSE)
    end
  end)
  return true, first and ("Erster Trackmarker bei " .. M.fmt_cd(pos) .. " gesetzt (Vorlauf).") or nil
end

-- Zeiteingabe: "mm:ss:ff", "mm:ss" (Sekunden auch mit Komma/Punkt) oder Sekunden.
-- Mit + oder - davor relativ zu cur. Liefert Sekunden oder nil.
function M.parse_time(str, cur)
  str = (str or ""):gsub("%s", ""):gsub(",", ".")
  if str == "" then return nil end
  local sign = str:sub(1, 1)
  local rel = (sign == "+" or sign == "-")
  if rel then str = str:sub(2) end
  local parts = {}
  for p in (str .. ":"):gmatch("(.-):") do parts[#parts + 1] = p end
  local t
  if #parts == 3 then
    local m, sec, f = tonumber(parts[1]), tonumber(parts[2]), tonumber(parts[3])
    if not (m and sec and f) or f >= M.FPS then return nil end
    t = m * 60 + sec + f / M.FPS
  elseif #parts == 2 then
    local m, sec = tonumber(parts[1]), tonumber(parts[2])
    if not (m and sec) then return nil end
    t = m * 60 + sec
  elseif #parts == 1 then
    t = tonumber(parts[1])
    if not t then return nil end
  else
    return nil
  end
  if rel then
    if not cur then return nil end
    t = (sign == "+") and (cur + t) or (cur - t)
  end
  if t < 0 then return nil end
  return M.q(t)
end

-- Nur den Marker verschieben (Audio bleibt). Liefert true | nil, meldung
function M.move_marker(e, newpos, undo_name)
  newpos = M.q(newpos)
  M.undo_block(undo_name or "tonartstudio DDP: Markerposition", function()
    reaper.SetProjectMarker3(0, e.idx, false, newpos, 0, M.build(e), e.color or 0)
  end)
  return true
end

-- CD-Ende setzen bzw. verschieben (es gibt nur einen). Liefert true | nil, meldung
function M.set_end(pos)
  pos = M.q(pos)
  local d = M.read()
  local last = d.tracks[#d.tracks]
  if last and pos < last.pos + 4 - 1e-6 then
    return nil, "CD-Ende muss mindestens 4 s nach dem letzten Trackstart (" .. M.fmt_cd(last.pos) .. ") liegen."
  end
  M.undo_block("tonartstudio DDP: CD-Ende", function()
    if d.cdend then
      reaper.SetProjectMarker3(0, d.cdend.idx, false, pos, 0, M.END_NAME, d.cdend.color or M.COL_END)
    else
      reaper.AddProjectMarker2(0, false, pos, 0, M.END_NAME, -1, M.COL_END)
    end
  end)
  return true
end

function M.delete_end()
  local d = M.read()
  if not d.cdend then return end
  M.undo_block("tonartstudio DDP: CD-Ende löschen", function()
    reaper.DeleteProjectMarker(0, d.cdend.idx, false)
  end)
end

-- Ende der CD: CD-Ende-Marker oder (ohne Marker) Ende des letzten Items
function M.cd_end(d)
  if d.cdend then return d.cdend.pos, true end
  return M.q(M.max_item_end()), false
end

function M.snap_all()
  local fix = {}
  for _, m in ipairs(enum_all()) do
    if not m.isrgn and M.is_ours(m.name) and not M.on_grid(m.pos) then
      fix[#fix + 1] = m
    end
  end
  if #fix == 0 then return 0 end
  M.undo_block("tonartstudio DDP: Marker auf CD-Frames", function()
    for _, m in ipairs(fix) do
      reaper.SetProjectMarker3(0, m.idx, false, M.q(m.pos), 0, m.name, m.color)
    end
  end)
  return #fix
end

function M.save_album(kv)
  local d = M.read()
  M.undo_block("tonartstudio DDP: Albumdaten", function()
    if d.album then
      local e = d.album
      for _, k in ipairs(M.ALBUM_KEYS) do
        if kv[k] ~= nil then M.set_kv(e, k, kv[k]) end
      end
      M.write(e)
    else
      local e = { kind = "@", title = "", kv = {}, order = {}, rest = {} }
      local any = false
      for _, k in ipairs(M.ALBUM_KEYS) do
        if kv[k] ~= nil and kv[k] ~= "" then e.kv[k] = kv[k]; any = true end
      end
      if any then
        local pos = M.q(math.max(reaper.GetProjectLength(0), M.max_item_end()))
        reaper.AddProjectMarker2(0, false, pos, 0, M.build(e), -1, M.COL_ALBUM)
      end
    end
    M.sync()
  end)
end

-- Komponisten (und Songwriter) aus allen Trackmarkern entfernen. Liefert Anzahl.
function M.remove_composers()
  local d = M.read()
  local n = 0
  M.undo_block("tonartstudio DDP: Komponisten entfernen", function()
    for _, t in ipairs(d.tracks) do
      if (t.kv.COMPOSER or "") ~= "" or (t.kv.SONGWRITER or "") ~= "" then
        t.kv.COMPOSER, t.kv.SONGWRITER = "", ""
        M.write(t)
        n = n + 1
      end
    end
  end)
  return n
end

-- Alle CD-Text-Felder typografisch bereinigen. Liefert Anzahl geaenderter Felder.
function M.fix_typo_all()
  local d = M.read()
  local n = 0
  M.undo_block("tonartstudio DDP: Typografische Zeichen ersetzen", function()
    for _, t in ipairs(d.tracks) do
      local dirty = false
      local nt = M.fix_typo(t.title)
      if nt ~= t.title then t.title = nt; dirty = true; n = n + 1 end
      local p = t.kv.PERFORMER
      if p and M.fix_typo(p) ~= p then t.kv.PERFORMER = M.fix_typo(p); dirty = true; n = n + 1 end
      if dirty then M.write(t) end
    end
    if d.album then
      local dirty = false
      for _, k in ipairs(M.CDTEXT_ALBUM_KEYS) do
        local v = d.album.kv[k]
        if v and M.fix_typo(v) ~= v then d.album.kv[k] = M.fix_typo(v); dirty = true; n = n + 1 end
      end
      if dirty then M.write(d.album) end
    end
    M.sync()
  end)
  return n
end

----------------------------------------------------------------------
-- Verschieben
----------------------------------------------------------------------
-- opts.exclude (Set Items), opts.exclude_markers (Set Marker-idx), opts.envelopes (false = nicht),
-- opts.no_undo, opts.undo_name
-- Liefert true, anzahl_gesperrt | false, meldung
function M.shift_after(startpos, delta, opts)
  opts = opts or {}
  if math.abs(delta) < 1e-9 then return true, 0 end
  local exclude = opts.exclude or {}
  local exclude_markers = opts.exclude_markers or {}

  local items, locked = {}, 0
  local minpos = math.huge
  for i = 0, reaper.CountMediaItems(0) - 1 do
    local it = reaper.GetMediaItem(0, i)
    if not exclude[it] then
      local p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
      if p >= startpos - EPS then
        if (math.floor(reaper.GetMediaItemInfo_Value(it, "C_LOCK")) & 1) == 1 then
          locked = locked + 1
        else
          items[#items + 1] = { it = it, p = p }
          if p < minpos then minpos = p end
        end
      end
    end
  end

  local marks = {}
  for _, m in ipairs(enum_all()) do
    if m.pos >= startpos - EPS and not (not m.isrgn and exclude_markers[m.idx]) then
      marks[#marks + 1] = m
      if m.pos < minpos then minpos = m.pos end
    end
  end

  local envs = {}
  if opts.envelopes ~= false then
    local function collect(tr)
      for e = 0, reaper.CountTrackEnvelopes(tr) - 1 do
        local env = reaper.GetTrackEnvelope(tr, e)
        local pts = {}
        for p = 0, reaper.CountEnvelopePointsEx(env, -1) - 1 do
          local ok, t, v, s, te, sel = reaper.GetEnvelopePointEx(env, -1, p)
          if ok and t >= startpos - EPS then
            pts[#pts + 1] = { i = p, t = t, v = v, s = s, te = te, sel = sel }
            if t < minpos then minpos = t end
          end
        end
        if #pts > 0 then envs[#envs + 1] = { env = env, pts = pts } end
      end
    end
    collect(reaper.GetMasterTrack(0))
    for i = 0, reaper.CountTracks(0) - 1 do collect(reaper.GetTrack(0, i)) end
  end

  if minpos == math.huge then return true, locked end
  if minpos + delta < -EPS then
    return false, "Abbruch: Die Verschiebung würde Material vor den Projektanfang schieben."
  end

  local function apply()
    table.sort(items, function(a, b) if delta > 0 then return a.p > b.p else return a.p < b.p end end)
    for _, r in ipairs(items) do reaper.SetMediaItemInfo_Value(r.it, "D_POSITION", r.p + delta) end
    for _, m in ipairs(marks) do
      local ours = (not m.isrgn) and M.is_ours(m.name)
      local np = math.max(0, m.pos + delta)
      if ours then np = M.q(np) end
      local ne = m.isrgn and (m.rgnend + delta) or 0
      reaper.SetProjectMarker3(0, m.idx, m.isrgn, np, ne, m.name, m.color)
    end
    for _, g in ipairs(envs) do
      for _, p in ipairs(g.pts) do
        reaper.SetEnvelopePointEx(g.env, -1, p.i, p.t + delta, p.v, p.s, p.te, p.sel, true)
      end
      reaper.Envelope_SortPoints(g.env)
    end
  end

  if opts.no_undo then apply()
  else M.undo_block(opts.undo_name or "tonartstudio DDP: Folgende verschieben", apply) end
  return true, locked
end

----------------------------------------------------------------------
-- Vorlauf vor Track 1 (fest M.FIRST_START)
----------------------------------------------------------------------
function M.lead_ok(d)
  local t = d.tracks[1]
  return t ~= nil and math.abs(t.pos - M.FIRST_START) < 0.5 / M.FPS
end

-- Track 1 auf FIRST_START bringen (alles verschiebt sich mit), Pausenmarker "!" bei 0.
function M.fix_lead()
  local d = M.read()
  local t1 = d.tracks[1]
  if not t1 then return nil, "Kein Trackmarker vorhanden." end
  local excl, has0 = {}, false
  for _, p in ipairs(d.pauses) do
    if p.pos <= t1.pos + EPS then
      if p.pos < 0.5 / M.FPS and not has0 then has0 = true else excl[p.idx] = true end
    end
  end
  return M.undo_block("tonartstudio DDP: Vorlauf korrigieren", function()
    local keep0 = {}
    for _, p in ipairs(d.pauses) do
      if p.pos < 0.5 / M.FPS then keep0[p.idx] = true end
    end
    local ex = {}
    for k in pairs(excl) do ex[k] = true end
    for k in pairs(keep0) do ex[k] = true end
    local ok, info = M.shift_after(0, M.FIRST_START - t1.pos, { exclude_markers = ex, no_undo = true })
    if not ok then return nil, info end
    for idx in pairs(excl) do reaper.DeleteProjectMarker(0, idx, false) end
    if not has0 then reaper.AddProjectMarker2(0, false, 0, 0, "!", -1, M.COL_PAUSE) end
    return true, info
  end)
end

-- Fuehrt fn aus. Lag Track 1 vorher korrekt und danach nicht mehr, wird der Vorlauf
-- wiederhergestellt (der Vorlauf kann so nicht versehentlich laenger/kuerzer werden).
function M.guarded(fn)
  local was = M.lead_ok(M.read())
  local r1, r2 = fn()
  if r1 and was and not M.lead_ok(M.read()) then M.fix_lead() end
  return r1, r2
end

-- Verschieben ab markierten Items (frueheste Position) oder Cursor um n CD-Frames
function M.shift_cmd(frames)
  local start
  local sel = reaper.CountSelectedMediaItems(0)
  if sel > 0 then
    start = math.huge
    for i = 0, sel - 1 do
      local p = reaper.GetMediaItemInfo_Value(reaper.GetSelectedMediaItem(0, i), "D_POSITION")
      if p < start then start = p end
    end
  else
    start = reaper.GetCursorPosition()
  end
  local ok, info = M.undo_block(string.format("tonartstudio DDP: ab %s um %d Frames verschieben", M.fmt_cd(start), frames), function()
    return M.guarded(function()
      return M.shift_after(start, frames / M.FPS, { no_undo = true })
    end)
  end)
  if not ok then
    reaper.ShowMessageBox(info, "tonartstudio DDP", 0)
  elseif info and info > 0 then
    reaper.ShowMessageBox(info .. " gesperrte(s) Item(s) wurden NICHT mitverschoben.\nPrüfe die Spuren, sie laufen sonst auseinander.", "tonartstudio DDP", 0)
  end
end

----------------------------------------------------------------------
-- Waveform-Uebersicht
----------------------------------------------------------------------
-- Spitzenwerte (0..1) in `bins` Abschnitten von 0 bis cd_end, aus den Items der ersten
-- `ntracks` Spuren. Pro Abschnitt zaehlt der lauteste Wert aller Spuren, damit ein Master,
-- der wegen Crossfades auf zwei Spuren verteilt ist, lueckenlos erscheint.
-- Liefert peaks, complete (false, solange REAPER fuer ein Item noch keine Peaks hat).
function M.waveform(ntracks, cd_end, bins)
  local peaks = {}
  for i = 1, bins do peaks[i] = 0 end
  if not cd_end or cd_end <= 0 then return peaks, true end
  local complete = true
  local rate = math.max(20, bins / cd_end * 4)     -- Peaks pro Sekunde
  local CHUNK = 32768
  for ti = 0, math.min(ntracks, reaper.CountTracks(0)) - 1 do
    local tr = reaper.GetTrack(0, ti)
    for ii = 0, reaper.CountTrackMediaItems(tr) - 1 do
      local it = reaper.GetTrackMediaItem(tr, ii)
      local take = reaper.GetActiveTake(it)
      local ipos = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
      local ilen = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
      local muted = reaper.GetMediaItemInfo_Value(it, "B_MUTE") == 1
      if take and not muted and not reaper.TakeIsMIDI(take) and ipos < cd_end then
        local vol = reaper.GetMediaItemInfo_Value(it, "D_VOL") * reaper.GetMediaItemTakeInfo_Value(take, "D_VOL")
        local src = reaper.GetMediaItemTake_Source(take)
        local nch = math.max(1, math.min(2, src and reaper.GetMediaSourceNumChannels(src) or 2))
        local n = math.floor(math.min(ilen, cd_end - ipos) * rate)
        local done = 0
        while done < n do
          local cnt = math.min(CHUNK, n - done)
          local buf = reaper.new_array(cnt * nch * 2)
          local ret = reaper.GetMediaItemTake_Peaks(take, rate, ipos + done / rate, nch, cnt, 0, buf)
          local got = math.floor(ret or 0) & 0xFFFFF
          if got == 0 then complete = false; break end
          local t = buf.table()
          local minoff = cnt * nch
          for j = 0, got - 1 do
            local m = 0
            for c = 1, nch do
              local a = math.abs(t[j * nch + c] or 0)
              local b = math.abs(t[minoff + j * nch + c] or 0)
              if a > m then m = a end
              if b > m then m = b end
            end
            m = m * vol
            local bi = math.floor((ipos + (done + j) / rate) / cd_end * bins) + 1
            if bi >= 1 and bi <= bins and m > peaks[bi] then peaks[bi] = m end
          end
          done = done + cnt
        end
      end
    end
  end
  for i = 1, bins do if peaks[i] > 1 then peaks[i] = 1 end end
  return peaks, complete
end

----------------------------------------------------------------------
-- Auto CD-Marker (nach Samplitude-Vorbild)
----------------------------------------------------------------------
M.AUTO_DEFAULTS = { pre = 0.20, post = 0.50, pauses = true, cdend = true, keep_meta = true,
                    names = true, merge = false, align = true }

function M.auto_settings()
  local o = {}
  for k, v in pairs(M.AUTO_DEFAULTS) do
    local s = reaper.GetExtState("TonartDDP", "auto_" .. k)
    if s == "" then o[k] = v
    elseif type(v) == "boolean" then o[k] = (s == "1")
    else o[k] = tonumber(s) or v end
  end
  return o
end

function M.save_auto_settings(o)
  for k, v in pairs(o) do
    if M.AUTO_DEFAULTS[k] ~= nil then
      local s = type(v) == "boolean" and (v and "1" or "0") or tostring(v)
      reaper.SetExtState("TonartDDP", "auto_" .. k, s, true)
    end
  end
end

-- Titel aus dem Item-/Take-Namen: Dateiendung und fuehrende Nummerierung entfernen
function M.clean_item_name(n)
  n = tostring(n or "")
  n = n:gsub("%.[%w]+$", "")                       -- .wav, .aif ...
  n = n:gsub("^%s*%d+%s*[%._%-%)]+%s*", "")         -- "01 - ", "01_", "1. ", "03) "
  n = n:gsub("^%s+", ""):gsub("%s+$", "")
  return n
end

-- Quelle: markierte Items, sonst Items auf Spur 1. Liefert Liste {s, e, name}, Quellenbeschreibung
function M.auto_source(merge)
  local items, src = {}, ""
  local nsel = reaper.CountSelectedMediaItems(0)
  if nsel > 0 then
    for i = 0, nsel - 1 do items[#items + 1] = reaper.GetSelectedMediaItem(0, i) end
    src = nsel .. " markierte Items"
  elseif reaper.CountTracks(0) > 0 then
    local tr = reaper.GetTrack(0, 0)
    for i = 0, reaper.CountTrackMediaItems(tr) - 1 do items[#items + 1] = reaper.GetTrackMediaItem(tr, i) end
    src = #items .. " Items auf Spur 1"
  end
  local segs = {}
  for _, it in ipairs(items) do
    local p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
    local l = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
    local take = reaper.GetActiveTake(it)
    local name = take and reaper.GetTakeName(take) or ""
    segs[#segs + 1] = { s = p, e = p + l, name = name }
  end
  table.sort(segs, function(a, b) return a.s < b.s end)
  if merge then
    local out = {}
    for _, g in ipairs(segs) do
      local last = out[#out]
      if last and g.s <= last.e + 1e-6 then
        if g.e > last.e then last.e = g.e end
      else
        out[#out + 1] = { s = g.s, e = g.e, name = g.name }
      end
    end
    segs = out
  end
  return segs, src
end

local function is_generic(title) return title == "" or title:match("^Track %d+$") ~= nil end

-- Erzeugt alle Track-/Pausenmarker und das CD-Ende neu. Albummarker und sonstige Marker bleiben.
-- Liefert info-Tabelle | nil, meldung
function M.auto_markers(o)
  o = o or M.auto_settings()
  local segs, src = M.auto_source(o.merge)
  if #segs == 0 then return nil, "Keine Items gefunden (Items markieren oder auf Spur 1 legen)." end
  if #segs > 99 then return nil, "Mehr als 99 Tracks - abgebrochen." end
  local d = M.read()
  local old = d.tracks
  local mi, mp = get_set("man_isrc"), get_set("man_perf")
  local info = { tracks = #segs, pauses = 0, src = src, lead = nil }

  M.undo_block("tonartstudio DDP: Auto CD-Marker", function()
    -- alte Track-, Pausen- und CD-Ende-Marker entfernen
    for _, m in ipairs(enum_all()) do
      local c = m.name:sub(1, 1)
      if not m.isrgn and (c == "#" or c == "!" or m.name == M.END_NAME) then
        reaper.DeleteProjectMarker(0, m.idx, false)
      end
    end
    local new_mi, new_mp = {}, {}
    local half = 0.5 / M.FPS
    for i, g in ipairs(segs) do
      local tpos = M.q(math.max(0, g.s - o.pre))
      -- Pausenmarker am Ende des vorherigen Items
      if o.pauses and i > 1 then
        local ppos = M.q(segs[i - 1].e + o.post)
        local prev_t = M.q(math.max(0, segs[i - 1].s - o.pre))
        if ppos < tpos - half and ppos > prev_t + half then
          reaper.AddProjectMarker2(0, false, ppos, 0, "!", -1, M.COL_PAUSE)
          info.pauses = info.pauses + 1
        end
      end
      local e = { kind = "#", title = "", kv = {}, order = {}, rest = {} }
      local ot = o.keep_meta and old[i] or nil
      if ot then
        e.kv, e.order, e.rest = ot.kv, ot.order, ot.rest
        if not is_generic(ot.title or "") then e.title = ot.title end
      end
      if e.title == "" and o.names then e.title = M.clean_item_name(g.name) end
      if e.title == "" then e.title = "Track " .. i end
      local idx = reaper.AddProjectMarker2(0, false, tpos, 0, M.build(e), -1, M.COL_TRACK)
      if ot and idx and idx >= 0 then
        if mi[ot.idx] then new_mi[idx] = true end
        if mp[ot.idx] then new_mp[idx] = true end
      end
    end
    -- Pausenmarker bei 0 fuer Track 1
    if M.q(math.max(0, segs[1].s - o.pre)) > half then
      reaper.AddProjectMarker2(0, false, 0, 0, "!", -1, M.COL_PAUSE)
    end
    if o.cdend then
      reaper.AddProjectMarker2(0, false, M.q(segs[#segs].e + o.post), 0, M.END_NAME, -1, M.COL_END)
    end
    if o.keep_meta then
      put_set("man_isrc", new_mi)
      put_set("man_perf", new_mp)
    end
    M.sync()
    if o.align then
      local ok, msg = M.fix_lead()
      info.lead = ok and "ok" or msg
    end
  end)
  return info
end

return M
