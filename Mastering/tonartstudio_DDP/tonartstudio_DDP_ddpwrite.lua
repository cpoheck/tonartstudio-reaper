-- @noindex
-- tonartstudio_DDP_ddpwrite.lua
-- Eigener DDP-2.00-Schreiber für Red-Book-Audio-CDs.
-- Feldlayout nach der offenen Beschreibung von ddp-reverse-eng (spec/ddp2.md, MIT),
-- byteweise gegen die Referenzausgaben von cue2ddp (DDP Mastering Tools) geprüft.
--
-- IMAGE.DAT selbst schreibt dieses Modul nicht: das ist die 16/44,1-Datei von SoX ohne
-- Header (signed 16 bit little-endian, L/R), die SoX direkt als Rohdaten ablegt.
-- Hier entstehen DDPID, DDPMS, PQ-Deskriptor und CDTEXT.BIN.
--
-- spec = {
--   upc = "4012345678901" | "",          -- 12 Stellen werden als EAN-13 mit führender 0 geschrieben
--   leadout = <Sektoren>,               -- = Länge von IMAGE.DAT in Sektoren
--   pregap = <Sektoren>,                -- Index 1 von Track 1 (150)
--   tracks = { { idx0 = <Sektor>|nil, idx1 = <Sektor>, isrc = "", title = "", performer = "",
--                songwriter = "", composer = "", arranger = "", ctrl = 0 }, ... },
--   album = { title = "", performer = "", songwriter = "", composer = "", arranger = "" },
--   cdtext = true|false, language = 0x09,
--   pq_name = "PQDESCR", image_name = "IMAGE.DAT", cdtext_name = "CDTEXT.BIN",
-- }

local M = {}

M.LANGUAGE_CODES = {
  English = 0x09, German = 0x08, French = 0x0F, Italian = 0x15, Spanish = 0x0A, Dutch = 0x1D,
  Portuguese = 0x21, Swedish = 0x28, Danish = 0x07, Norwegian = 0x1E, Finnish = 0x27, Polish = 0x20,
  Czech = 0x06, Hungarian = 0x1B, Russian = 0x56, Japanese = 0x69, Chinese = 0x75, Korean = 0x65,
}

local SECTOR = 2352

----------------------------------------------------------------------
-- Feste ASCII-Datensätze
----------------------------------------------------------------------
local function record(len)
  local r = {}
  for i = 1, len do r[i] = " " end
  return r
end

-- Text linksbündig ab offset (0-basiert), auf width gekürzt
local function put(r, offset, width, s)
  s = tostring(s or "")
  for i = 1, math.min(width, #s) do r[offset + i] = s:sub(i, i) end
end

-- Zahl rechtsbündig, mit Leerzeichen aufgefüllt
local function num(r, offset, width, n)
  local s = tostring(n)
  put(r, offset + width - #s, #s, s)
end

local function str(r) return table.concat(r) end

local function msf(sectors)
  local m = sectors // (75 * 60)
  local s = (sectors // 75) % 60
  local f = sectors % 75
  return string.format("%02d%02d%02d", m, s, f)
end
M.msf = msf

function M.norm_upc(upc)
  upc = tostring(upc or ""):gsub("%D", "")
  if #upc == 12 then upc = "0" .. upc end
  return upc
end

----------------------------------------------------------------------
-- Prüfungen (Red Book / was Presswerke ablehnen)
----------------------------------------------------------------------
function M.validate(spec)
  local errs = {}
  local function e(m) errs[#errs + 1] = m end
  local t = spec.tracks
  if #t == 0 then e("Keine Tracks.") end
  if #t > 99 then e("Mehr als 99 Tracks.") end
  if spec.pregap < 150 then e("Vorlauf vor Track 1 kürzer als 2 Sekunden.") end
  if t[1] and t[1].idx1 ~= spec.pregap then e("Track 1 beginnt nicht am Ende des Vorlaufs.") end
  local prev = 0
  for i, tr in ipairs(t) do
    if tr.idx0 and tr.idx0 < prev then e(("Track %d: Pause liegt vor dem vorherigen Index."):format(i)) end
    if tr.idx0 and tr.idx0 >= tr.idx1 then e(("Track %d: Pause nicht vor Index 1."):format(i)) end
    if tr.idx1 <= prev and i > 1 then e(("Track %d: Index 1 nicht nach dem vorherigen."):format(i)) end
    local nxt = t[i + 1] and t[i + 1].idx1 or spec.leadout
    if nxt - tr.idx1 < 4 * 75 then e(("Track %d ist kürzer als 4 Sekunden."):format(i)) end
    if tr.isrc ~= "" and not tr.isrc:match("^%u%u%w%w%w%d%d%d%d%d%d%d$") then
      e(("Track %d: ISRC %s ist ungültig."):format(i, tr.isrc))
    end
    prev = tr.idx1
  end
  if spec.leadout <= prev then e("CD-Ende liegt nicht hinter dem letzten Track.") end
  if spec.leadout > 99 * 4500 + 59 * 75 + 74 then e("Programm länger als 99:59:74.") end
  local upc = M.norm_upc(spec.upc)
  if upc ~= "" and #upc ~= 13 then e("UPC/EAN muss 12 oder 13 Stellen haben.") end
  return errs
end

----------------------------------------------------------------------
-- DDPID
----------------------------------------------------------------------
function M.ddpid(spec)
  local r = record(128)
  put(r, 0, 8, "DDP 2.00")
  put(r, 8, 13, M.norm_upc(spec.upc))
  put(r, 87, 2, "CD")
  return str(r)
end

----------------------------------------------------------------------
-- DDPMS: CDTEXT, PQ, Audio (Reihenfolge wie cue2ddp und HOFA)
----------------------------------------------------------------------
local function ms_packet(kind, len, sub, name, opts)
  local r = record(128)
  put(r, 0, 4, "VVVM")
  put(r, 4, 2, kind)
  num(r, 14, 8, len)
  if sub then put(r, 30, 8, sub) end
  if opts and opts.audio then
    put(r, 38, 2, "DA")
    put(r, 40, 1, "7")
    put(r, 41, 1, opts.scr or "1")
    num(r, 46, 4, opts.pregap)
  end
  if opts and opts.trk then put(r, 55, 2, opts.trk) end
  num(r, 71, 3, 17)
  put(r, 74, 17, name)
  return str(r)
end

function M.ddpms(spec, pq_len, cdtext_len)
  local out = {}
  if cdtext_len and cdtext_len > 0 then
    out[#out + 1] = ms_packet("S0", cdtext_len, "CDTEXT", spec.cdtext_name or "CDTEXT.BIN", { trk = "00" })
  end
  out[#out + 1] = ms_packet("S0", pq_len, "PQ DESCR", spec.pq_name or "PQDESCR")
  out[#out + 1] = ms_packet("D0", spec.leadout, nil, spec.image_name or "IMAGE.DAT",
    { audio = true, pregap = spec.pregap, scr = spec.scr })
  return table.concat(out)
end

----------------------------------------------------------------------
-- PQ-Deskriptor
----------------------------------------------------------------------
local function pq_packet(track, index, sector, ctrl, isrc, upc)
  local r = record(64)
  put(r, 0, 4, "VVVS")
  put(r, 4, 2, track)
  put(r, 6, 2, index)
  num(r, 8, 8, msf(sector))
  put(r, 16, 2, string.format("%X1", ctrl or 0))
  if isrc and isrc ~= "" then put(r, 20, 12, isrc) end
  if upc and upc ~= "" then put(r, 32, 13, upc) end
  return str(r)
end

function M.pqdescr(spec)
  local upc = M.norm_upc(spec.upc)
  local t = spec.tracks
  local out = { pq_packet("00", "00", 0, 0, nil, upc) } -- Lead-in/-out immer "01"
  for i, tr in ipairs(t) do
    local n = string.format("%02d", i)
    local idx0 = tr.idx0
    if i == 1 then idx0 = 0 end
    if idx0 then
      out[#out + 1] = pq_packet(n, "00", idx0, tr.ctrl, tr.isrc)
      out[#out + 1] = pq_packet(n, "01", tr.idx1, tr.ctrl)
    else
      out[#out + 1] = pq_packet(n, "01", tr.idx1, tr.ctrl, tr.isrc)
    end
  end
  local lo = pq_packet("AA", "01", spec.leadout, 0)
  out[#out + 1] = lo
  out[#out + 1] = lo -- Lead-out steht in allen bekannten DDPs zweimal
  return table.concat(out)
end

----------------------------------------------------------------------
-- CD-Text (ISO 8859-1, ein Block)
----------------------------------------------------------------------
function M.crc16(s)
  local crc = 0
  for i = 1, #s do
    crc = crc ~ (s:byte(i) << 8)
    for _ = 1, 8 do
      if crc & 0x8000 ~= 0 then crc = ((crc << 1) ~ 0x1021) & 0xFFFF
      else crc = (crc << 1) & 0xFFFF end
    end
  end
  return crc ~ 0xFFFF
end

-- UTF-8 -> ISO 8859-1 (Zeichen außerhalb werden zu "?"; der Editor warnt vorher)
function M.latin1(s)
  s = tostring(s or "")
  local out = {}
  local i = 1
  while i <= #s do
    local c = s:byte(i)
    if c < 0x80 then out[#out + 1] = string.char(c); i = i + 1
    elseif c >= 0xC2 and c <= 0xC3 and i < #s then
      out[#out + 1] = string.char(((c & 0x1F) << 6) | (s:byte(i + 1) & 0x3F)); i = i + 2
    else
      local len = c >= 0xF0 and 4 or c >= 0xE0 and 3 or 2
      out[#out + 1] = "?"; i = i + len
    end
  end
  return table.concat(out)
end

local function pack(ptype, trk, seq, pos, payload)
  local body = string.char(ptype, trk, seq & 0xFF, math.min(pos, 15)) .. payload
  local c = M.crc16(body)
  return body .. string.char((c >> 8) & 0xFF, c & 0xFF)
end

local TEXT_TYPES = {
  { 0x80, "title" }, { 0x81, "performer" }, { 0x82, "songwriter" }, { 0x83, "composer" }, { 0x84, "arranger" },
  { 0x85, "message" },
}

-- liefert Bytes (leer, wenn kein Text vorhanden) und Anzahl Packs
function M.cdtext(spec)
  local packs, counts, seq = {}, {}, 0
  local t = spec.tracks
  for _, tt in ipairs(TEXT_TYPES) do
    local ptype, key = tt[1], tt[2]
    local strings = { { 0, M.latin1(spec.album[key]) } }
    local any = strings[1][2] ~= ""
    for i, tr in ipairs(t) do
      local v = M.latin1(tr[key])
      if v ~= "" then any = true end
      strings[#strings + 1] = { i, v }
    end
    if any then
      local stream, owner = {}, {}
      for _, st in ipairs(strings) do
        local raw = st[2] .. "\0"
        for p = 1, #raw do
          stream[#stream + 1] = raw:sub(p, p)
          owner[#owner + 1] = { st[1], p - 1 }
        end
      end
      local n = 0
      for off = 1, #stream, 12 do
        local chunk = table.concat(stream, "", off, math.min(off + 11, #stream))
        chunk = chunk .. string.rep("\0", 12 - #chunk)
        packs[#packs + 1] = pack(ptype, owner[off][1], seq, owner[off][2], chunk)
        seq = seq + 1
        n = n + 1
      end
      counts[ptype] = n
    end
  end
  if #packs == 0 then return "", 0 end
  counts[0x8F] = 3
  local total = #packs + 3
  if total > 256 then return "", total end
  local info = {}
  for i = 1, 36 do info[i] = 0 end
  info[1] = 0x00                -- Zeichensatz ISO 8859-1
  info[2] = 1                   -- erster Track
  info[3] = #t                  -- letzter Track
  info[4] = 0x00                -- Copyright
  for k = 0, 15 do info[5 + k] = math.min(counts[0x80 + k] or 0, 255) end
  info[21] = (total - 1) & 0xFF -- letzte Sequenznummer Block 0
  info[29] = spec.language or 0x09
  for k = 0, 2 do
    local payload = {}
    for j = 1, 12 do payload[j] = string.char(info[k * 12 + j]) end
    packs[#packs + 1] = pack(0x8F, k, seq, 0, table.concat(payload))
    seq = seq + 1
  end
  return table.concat(packs), total
end

----------------------------------------------------------------------
-- Alles zusammen: liefert { [dateiname] = inhalt }, reihenfolge, fehler
----------------------------------------------------------------------
function M.build(spec)
  local errs = M.validate(spec)
  if #errs > 0 then return nil, errs end
  local cdt, npacks = "", 0
  if spec.cdtext ~= false then cdt, npacks = M.cdtext(spec) end
  if npacks > 256 then return nil, { ("CD-Text braucht %d Packs, erlaubt sind 256. Titel kürzen."):format(npacks) } end
  local pq = M.pqdescr(spec)
  local files = {
    DDPID = M.ddpid(spec),
    DDPMS = M.ddpms(spec, #pq, #cdt),
    [spec.pq_name or "PQDESCR"] = pq,
  }
  local order = { "DDPID", "DDPMS" }
  if #cdt > 0 then files[spec.cdtext_name or "CDTEXT.BIN"] = cdt; order[#order + 1] = spec.cdtext_name or "CDTEXT.BIN" end
  order[#order + 1] = spec.pq_name or "PQDESCR"
  return files, order
end

M.SECTOR = SECTOR
return M
