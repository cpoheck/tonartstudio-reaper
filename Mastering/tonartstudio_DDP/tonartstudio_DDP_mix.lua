-- @noindex
-- tonartstudio_DDP_mix.lua
-- Mix-Import: Dateien aus einem Ordner lesen, Namen analysieren (Nummer, Revision, Version, Datum),
-- Titel aus der Labelcopy zuordnen und die Mixe auf Spur 1 legen.

local M = {}
local lib
function M.init(l) lib = l end

M.EXT = { wav = true, aif = true, aiff = true, flac = true, w64 = true, bwf = true, caf = true, mp3 = true }

local NOISE = {
  mix = true, mixdown = true, master = true, mastered = true, final = true, bounce = true, print = true,
  stereo = true, st = true, ref = true, premaster = true, mastering = true, version = true, rev = true,
  ["16bit"] = true, ["24bit"] = true, ["32bit"] = true, ["32f"] = true, ["44k"] = true, ["48k"] = true,
  ["88k"] = true, ["96k"] = true, ["441"] = true, ["44"] = true, ["48"] = true, ["96"] = true,
  ["16"] = true, ["24"] = true, ["32"] = true, wav = true, aif = true, aiff = true,
}

----------------------------------------------------------------------
-- Text normalisieren (Umlaute in beide Richtungen vergleichbar)
----------------------------------------------------------------------
local UML = { ["ä"] = "ae", ["ö"] = "oe", ["ü"] = "ue", ["Ä"] = "ae", ["Ö"] = "oe", ["Ü"] = "ue", ["ß"] = "ss",
  ["é"] = "e", ["è"] = "e", ["ê"] = "e", ["á"] = "a", ["à"] = "a", ["â"] = "a", ["ó"] = "o", ["ò"] = "o",
  ["ô"] = "o", ["í"] = "i", ["ì"] = "i", ["ú"] = "u", ["ù"] = "u", ["ñ"] = "n", ["ç"] = "c", ["ø"] = "o", ["å"] = "a" }

function M.norm(s)
  s = tostring(s or "")
  for k, v in pairs(UML) do s = s:gsub(k, v) end
  s = s:lower():gsub("[^%w]+", " ")
  return (s:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " "))
end

----------------------------------------------------------------------
-- Dateinamen analysieren
----------------------------------------------------------------------
local function valid_date(y, m, d)
  m, d = tonumber(m), tonumber(d)
  return m and d and m >= 1 and m <= 12 and d >= 1 and d <= 31
end

-- Liefert { file, base, num, rev, date, key (normalisierter Titel), tokens }
function M.parse_name(file)
  local base = file:gsub("^.*[/\\]", ""):gsub("%.[%w]+$", "")
  local raw = {}
  for t in base:gmatch("[^%s_%-%.%(%)%[%]]+") do raw[#raw + 1] = t end
  local info = { file = file, base = base, num = nil, rev = -1, date = "" }
  local keep = {}
  local i = 1
  while i <= #raw do
    local t = raw[i]
    local tl = t:lower()
    local used = false
    -- Datum: 8-stellig, 6-stellig, oder 3 Tokens (2025 10 09 / 25 10 09)
    if not used and t:match("^%d%d%d%d%d%d%d%d$") then
      local y, m, d = t:sub(1, 4), t:sub(5, 6), t:sub(7, 8)
      if (y:sub(1, 2) == "19" or y:sub(1, 2) == "20") and valid_date(y, m, d) then
        if t > info.date then info.date = t end
        used = true
      end
    end
    if not used and t:match("^%d%d%d%d%d%d$") and i > 1 then
      local y, m, d = t:sub(1, 2), t:sub(3, 4), t:sub(5, 6)
      if valid_date(y, m, d) then
        local full = "20" .. t
        if full > info.date then info.date = full end
        used = true
      end
    end
    if not used and raw[i + 2] and t:match("^%d%d%d?%d?$") and raw[i + 1]:match("^%d%d$") and raw[i + 2]:match("^%d%d$") then
      local y = t
      if #y == 2 then y = "20" .. y end
      if #y == 4 and (y:sub(1, 2) == "19" or y:sub(1, 2) == "20") and valid_date(y, raw[i + 1], raw[i + 2]) then
        local full = y .. raw[i + 1] .. raw[i + 2]
        if full > info.date then info.date = full end
        i = i + 3
        goto continue
      end
    end
    -- Revision / Version: R01, Rev3, V2, v03, "rev 4", "version 2"
    if not used then
      local n = tl:match("^r(%d+)$") or tl:match("^rev(%d+)$") or tl:match("^v(%d+)$") or tl:match("^version(%d+)$")
      if n then
        info.rev = math.max(info.rev, tonumber(n)); used = true
      elseif (tl == "rev" or tl == "version" or tl == "r" or tl == "v") and raw[i + 1] and raw[i + 1]:match("^%d+$") then
        info.rev = math.max(info.rev, tonumber(raw[i + 1]))
        i = i + 2
        goto continue
      end
    end
    -- Fuehrende Tracknummer
    if not used and i == 1 and t:match("^%d%d?$") and tonumber(t) >= 1 and tonumber(t) <= 99 then
      info.num = tonumber(t); used = true
    end
    if not used and NOISE[tl] then used = true end
    if not used then keep[#keep + 1] = t end
    i = i + 1
    ::continue::
  end
  info.key = M.norm(table.concat(keep, " "))
  info.pretty = table.concat(keep, " ")
  return info
end

----------------------------------------------------------------------
-- Aehnlichkeit (Dice-Koeffizient ueber Zeichen-Bigramme)
----------------------------------------------------------------------
local function bigrams(s)
  local t, n = {}, 0
  s = s:gsub(" ", "")
  for i = 1, #s - 1 do
    local b = s:sub(i, i + 1)
    t[b] = (t[b] or 0) + 1
    n = n + 1
  end
  return t, n
end

function M.similarity(a, b)
  a, b = M.norm(a), M.norm(b)
  if a == "" or b == "" then return 0 end
  if a == b then return 1 end
  local A, na = bigrams(a)
  local B, nb = bigrams(b)
  if na == 0 or nb == 0 then return (a:find(b, 1, true) or b:find(a, 1, true)) and 0.6 or 0 end
  local inter = 0
  for k, v in pairs(A) do if B[k] then inter = inter + math.min(v, B[k]) end end
  local d = 2 * inter / (na + nb)
  -- Teilstring-Bonus (z. B. Titel mit Zusatz)
  local ca, cb = a:gsub(" ", ""), b:gsub(" ", "")
  if #ca >= 4 and #cb >= 4 and (ca:find(cb, 1, true) or cb:find(ca, 1, true)) then d = math.max(d, 0.8) end
  return d
end

----------------------------------------------------------------------
-- Dateien lesen und zu Songs gruppieren
----------------------------------------------------------------------
function M.list(dir)
  local files = {}
  if not dir or dir == "" then return files end
  reaper.EnumerateFiles(dir, -1)   -- Verzeichnis-Cache zuruecksetzen
  local i = 0
  while true do
    local f = reaper.EnumerateFiles(dir, i)
    if not f then break end
    local ext = (f:match("%.([%w]+)$") or ""):lower()
    if M.EXT[ext] and f:sub(1, 1) ~= "." then
      local info = M.parse_name(f)
      info.path = dir .. "/" .. f
      files[#files + 1] = info
    end
    i = i + 1
  end
  return files
end

-- Versionen eines Songs: hoechste Revision, dann neuestes Datum, dann Name
local function newer(a, b)
  if a.rev ~= b.rev then return a.rev > b.rev end
  if a.date ~= b.date then return a.date > b.date end
  return a.base > b.base
end

-- Gruppiert Dateien mit gleichem Titel-Schluessel. Liefert Liste von Songs { key, num, files (neueste zuerst) }
function M.songs(files)
  local by, order = {}, {}
  for _, f in ipairs(files) do
    local k = f.key ~= "" and f.key or f.base
    if not by[k] then by[k] = { key = k, files = {} }; order[#order + 1] = k end
    table.insert(by[k].files, f)
    if f.num and not by[k].num then by[k].num = f.num end
  end
  local out = {}
  for _, k in ipairs(order) do
    table.sort(by[k].files, newer)
    out[#out + 1] = by[k]
  end
  return out
end

-- Reihenfolge ohne Labelcopy: nach Tracknummer, sonst alphabetisch
function M.default_order(songs)
  table.sort(songs, function(a, b)
    if a.num and b.num and a.num ~= b.num then return a.num < b.num end
    if a.num and not b.num then return true end
    if b.num and not a.num then return false end
    return a.key < b.key
  end)
  return songs
end

-- Zuordnung Titel -> Datei. titles: Liste von Titeln (Labelcopy-Reihenfolge)
-- claude_files: optional Liste von Dateinamen (gleicher Index) aus der Claude-Analyse
-- Liefert Liste { file = info|nil, score, source = "claude"|"lokal"|nil, candidates = {info...} }
function M.match(titles, files, claude_files)
  local songs = M.songs(files)
  local byname = {}
  for _, f in ipairs(files) do byname[f.file] = f end
  local res = {}
  for i = 1, #titles do res[i] = { score = 0, candidates = {} } end

  -- alle Paarungen bewerten
  local pairs_ = {}
  for ti, title in ipairs(titles) do
    local cands = {}
    for si, sg in ipairs(songs) do
      local sc = M.similarity(title, sg.key)
      if sg.num == ti then sc = sc + 0.1 end
      if sc > 0.25 then pairs_[#pairs_ + 1] = { ti = ti, si = si, sc = sc } end
      cands[#cands + 1] = { sg = sg, sc = sc }
    end
    table.sort(cands, function(a, b) return a.sc > b.sc end)
    for _, c in ipairs(cands) do
      for _, f in ipairs(c.sg.files) do res[ti].candidates[#res[ti].candidates + 1] = f end
    end
  end
  -- gierig: beste Paare zuerst, jeder Titel und jeder Song nur einmal
  table.sort(pairs_, function(a, b) return a.sc > b.sc end)
  local used_t, used_s = {}, {}
  for _, p in ipairs(pairs_) do
    if not used_t[p.ti] and not used_s[p.si] then
      used_t[p.ti], used_s[p.si] = true, true
      res[p.ti].file = songs[p.si].files[1]
      res[p.ti].score = math.min(1, p.sc)
      res[p.ti].source = "lokal"
    end
  end
  -- Claude-Zuordnung hat Vorrang, wenn die Datei existiert
  if claude_files then
    for ti = 1, #titles do
      local cf = claude_files[ti]
      if cf and byname[cf] then
        res[ti].file = byname[cf]
        res[ti].score = 1
        res[ti].source = "claude"
      end
    end
  end
  return res, songs
end

----------------------------------------------------------------------
-- Auf Spur 1 legen
----------------------------------------------------------------------
function M.target_track()
  if reaper.CountTracks(0) == 0 then reaper.InsertTrackAtIndex(0, true) end
  return reaper.GetTrack(0, 0)
end

function M.count_items(tr) return reaper.CountTrackMediaItems(tr) end

-- paths: Liste von Dateipfaden in Reihenfolge. start: Position des ersten Mixes. gap: Abstand Ende->Anfang
-- clear: vorhandene Items auf Spur 1 loeschen. names: optionale Take-Namen. Kein eigener Undo-Block.
-- Liefert Anzahl | nil, meldung
function M.place(paths, start, gap, clear, names)
  local tr = M.target_track()
  if clear then
    for i = reaper.CountTrackMediaItems(tr) - 1, 0, -1 do
      reaper.DeleteTrackMediaItem(tr, reaper.GetTrackMediaItem(tr, i))
    end
  end
  local pos, n = start, 0
  for _, p in ipairs(paths) do
    local src = reaper.PCM_Source_CreateFromFile(p)
    if not src then return nil, "Datei nicht lesbar: " .. p end
    local len = reaper.GetMediaSourceLength(src)
    if not len or len <= 0 then return nil, "Datei ohne Länge: " .. p end
    local it = reaper.AddMediaItemToTrack(tr)
    local take = reaper.AddTakeToMediaItem(it)
    reaper.SetMediaItemTake_Source(take, src)
    reaper.SetMediaItemInfo_Value(it, "D_POSITION", pos)
    reaper.SetMediaItemInfo_Value(it, "D_LENGTH", len)
    local name = (type(names) == "table" and names[n + 1]) or p:gsub("^.*[/\\]", "")
    reaper.GetSetMediaItemTakeInfo_String(take, "P_NAME", name, true)
    reaper.UpdateItemInProject(it)
    pos = pos + len + gap
    n = n + 1
  end
  return n, pos
end

-- Laenge einer Audiodatei (gecacht)
local len_cache = {}
function M.file_length(path)
  if len_cache[path] ~= nil then return len_cache[path] end
  local src = reaper.PCM_Source_CreateFromFile(path)
  local len = src and reaper.GetMediaSourceLength(src) or false
  if src and reaper.PCM_Source_Destroy then reaper.PCM_Source_Destroy(src) end
  len_cache[path] = len
  return len
end

-- Zusaetzliche Trackmarker fuer Titel ohne eigenen Mix (Teil des vorherigen Mixes).
-- extras[k] = Anzahl zusaetzlicher Titel nach Mix k. spacing = Abstand in s.
-- Erwartet, dass pro Mix genau ein Trackmarker existiert (nach Auto CD-Marker). Kein eigener Undo-Block.
function M.add_part_markers(extras, spacing)
  local d = lib.read()
  local tr = M.target_track()
  local items = {}
  for i = 0, reaper.CountTrackMediaItems(tr) - 1 do
    local it = reaper.GetTrackMediaItem(tr, i)
    items[#items + 1] = { s = reaper.GetMediaItemInfo_Value(it, "D_POSITION"), l = reaper.GetMediaItemInfo_Value(it, "D_LENGTH") }
  end
  table.sort(items, function(a, b) return a.s < b.s end)
  local n = 0
  for k, m in pairs(extras) do
    local t, it = d.tracks[k], items[k]
    if t and it and m > 0 then
      local avail = it.s + it.l - t.pos
      local step = spacing
      if t.pos + step * m > it.s + it.l - 4 then step = math.max(4, avail / (m + 1)) end
      for j = 1, m do
        reaper.AddProjectMarker2(0, false, lib.q(t.pos + step * j), 0, "#Track", -1, lib.COL_TRACK)
        n = n + 1
      end
    end
  end
  return n
end

return M
