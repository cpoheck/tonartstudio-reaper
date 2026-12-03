-- @noindex
-- Teil des Pakets "tonartstudio DDP Editor" 1.0.0 (Christian / Tonart Studio)
-- tonartstudio_DDP_pq.lua
-- PQ-Sheet fuer das Presswerk: als HTML (im Browser als PDF druckbar) und als Text.
-- Zeiten sind absolute Disc-Zeiten in mm:ss:ff (75 Frames/s); Projektzeit 0 = Disc-Zeit 00:00:00.

local M = {}
local lib
function M.init(l) lib = l end

-- Daten fuer das PQ-Sheet aus dem Projekt
function M.collect(d)
  local endpos = lib.cd_end(d)
  local rows = {}
  for i, t in ipairs(d.tracks) do
    local nxt = d.tracks[i + 1]
    local stop = nxt and (nxt.pause and nxt.pause.pos or nxt.pos) or endpos
    local idx0 = t.pause and t.pause.pos or nil
    if i == 1 and not idx0 then idx0 = 0 end
    rows[#rows + 1] = {
      n = i,
      index0 = idx0,
      index1 = t.pos,
      pause = idx0 and (t.pos - idx0) or 0,
      length = stop - t.pos,
      isrc = t.kv.ISRC and lib.norm_isrc(t.kv.ISRC) or "",
      title = t.title or "",
      performer = t.kv.PERFORMER or "",
      composer = t.kv.COMPOSER or "",
    }
  end
  local akv = d.album and d.album.kv or {}
  return {
    album = akv.ALBUM or "",
    artist = akv.PERFORMER or "",
    upc = akv.UPC or "",
    genre = akv.GENRE or "",
    language = akv.LANGUAGE or "",
    songwriter = akv.SONGWRITER or "",
    rows = rows,
    leadout = endpos,
    total = d.tracks[1] and (endpos - d.tracks[1].pos) or 0,
    date = os.date("%d.%m.%Y"),
  }
end

-- Zeitformate: "frames" = mm:ss:ff, "seconds" = mm:ss auf ganze Sekunden gerundet (fuer Print)
local function fmt_seconds(t)
  local f = math.floor(t * 75 + 0.5)          -- exakt auf Frames
  local sec = math.floor(f / 75 + 0.5)        -- kaufmaennisch auf Sekunden (ab 38 Frames aufrunden)
  return string.format("%02d:%02d", math.floor(sec / 60), sec % 60)
end

local function fmt_for(mode)
  if mode == "seconds" then return fmt_seconds end
  return lib.fmt_cd
end

local function unit_note(mode)
  if mode == "seconds" then
    return "Zeiten: mm:ss, auf ganze Sekunden gerundet. Länge = Trackstart bis nächster Trackstart (wie am CD-Player); die Summe ergibt die Spielzeit"
  end
  return "Zeiten: absolute Disc-Zeit mm:ss:ff (75 Frames/s)"
end

-- Print-Laengen: Trackstart bis naechster Trackstart (wie am CD-Player), auf Sekunden gerundet,
-- Rundung nach groesstem Rest verteilt, damit die Summe genau die gerundete Spielzeit ergibt.
-- Liefert Liste von Sekunden (Ganzzahlen) und die Summe.
function M.print_lengths(p)
  local frames, total = {}, 0
  for i, r in ipairs(p.rows) do
    local nxt = p.rows[i + 1]
    local stop = nxt and nxt.index1 or p.leadout
    local f = math.floor((stop - r.index1) * 75 + 0.5)
    frames[i] = f
    total = total + f
  end
  local target = math.floor(total / 75 + 0.5)
  local secs, rest, sum = {}, {}, 0
  for i, f in ipairs(frames) do
    secs[i] = f // 75
    rest[i] = { i = i, r = f % 75 }
    sum = sum + secs[i]
  end
  table.sort(rest, function(a, b) if a.r ~= b.r then return a.r > b.r end return a.i < b.i end)
  local k = 1
  while sum < target and k <= #rest do
    secs[rest[k].i] = secs[rest[k].i] + 1
    sum = sum + 1
    k = k + 1
  end
  return secs, sum
end

local function mmss(sec) return string.format("%02d:%02d", sec // 60, sec % 60) end
M.mmss = mmss

local function isrc_fmt(s)
  if lib.isrc_ok(s) then return s:sub(1, 2) .. "-" .. s:sub(3, 5) .. "-" .. s:sub(6, 7) .. "-" .. s:sub(8) end
  return s
end

local function esc(s)
  return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

-- Text auf Breite auffuellen (UTF-8-bewusst)
local function pad(s, w)
  s = tostring(s or "")
  local ok, len = pcall(utf8.len, s)
  len = (ok and len) or #s
  if len >= w then return s end
  return s .. string.rep(" ", w - len)
end

function M.text(p, by, mode)
  local f = fmt_for(mode)
  local tw = (mode == "seconds") and 8 or 10
  local plen, psum
  if mode == "seconds" then plen, psum = M.print_lengths(p) end
  local function len_of(i, r) return plen and mmss(plen[i]) or f(r.length) end
  local L = {}
  local function add(s) L[#L + 1] = s end
  add("PQ-SHEET")
  add(p.artist ~= "" and (p.artist .. "  -  " .. p.album) or p.album)
  add(string.rep("=", 100))
  add(pad("Album:", 16) .. p.album)
  add(pad("Artist:", 16) .. p.artist)
  add(pad("UPC/EAN:", 16) .. p.upc)
  if p.genre ~= "" then add(pad("Genre:", 16) .. p.genre) end
  if p.songwriter ~= "" then add(pad("Songwriter:", 16) .. p.songwriter) end
  add(pad("Tracks:", 16) .. #p.rows)
  add(pad("Spielzeit:", 16) .. (psum and mmss(psum) or f(p.total)) .. "   (ab Track 1)")
  add(pad("Lead-out:", 16) .. f(p.leadout))
  if by and by ~= "" then add(pad("Mastering:", 16) .. by) end
  add(pad("Datum:", 16) .. p.date)
  add("")
  add(unit_note(mode))
  add(string.rep("-", 100))
  add(pad("Nr", 4) .. pad("Index 00", tw + 1) .. pad("Index 01", tw + 1) .. pad("Pause", tw) .. pad("Länge", tw)
    .. pad("ISRC", 17) .. "Titel / Artist")
  add(string.rep("-", 100))
  for i, r in ipairs(p.rows) do
    add(pad(string.format("%02d", r.n), 4)
      .. pad(r.index0 and f(r.index0) or "-", tw + 1)
      .. pad(f(r.index1), tw + 1)
      .. pad(f(r.pause), tw)
      .. pad(len_of(i, r), tw)
      .. pad(isrc_fmt(r.isrc), 17)
      .. r.title)
    local extra = {}
    if r.performer ~= "" then extra[#extra + 1] = r.performer end
    if r.composer ~= "" then extra[#extra + 1] = "Komponist: " .. r.composer end
    if #extra > 0 then add(string.rep(" ", 4 + (tw + 1) * 2 + tw * 2 + 17) .. table.concat(extra, "  /  ")) end
  end
  add(string.rep("-", 100))
  if psum then
    add(pad("", 4) .. pad("", tw + 1) .. pad("", tw + 1) .. pad("Summe", tw) .. pad(mmss(psum), tw))
  end
  add(pad("AA", 4) .. pad("", tw + 1) .. pad(f(p.leadout), tw + 1) .. "Lead-out")
  add("")
  add("Erstellt mit tonartstudio DDP Editor")
  return table.concat(L, "\n") .. "\n"
end

function M.html(p, by, mode)
  local f = fmt_for(mode)
  local plen, psum
  if mode == "seconds" then plen, psum = M.print_lengths(p) end
  local H = {}
  local function add(s) H[#H + 1] = s end
  add([[<!DOCTYPE html><html lang="de"><head><meta charset="utf-8"><title>PQ-Sheet ]] .. esc(p.album) .. [[</title>
<style>
  @page { size: A4; margin: 14mm; }
  body { font-family: -apple-system, "Helvetica Neue", Arial, sans-serif; font-size: 10pt; color: #111; margin: 0; }
  h1 { font-size: 16pt; margin: 0 0 2mm 0; letter-spacing: .5px; }
  .sub { color: #111; font-size: 13pt; font-weight: 700; margin-bottom: 5mm; }
  table.meta { border-collapse: collapse; margin-bottom: 6mm; }
  table.meta td { padding: 1mm 6mm 1mm 0; vertical-align: top; }
  table.meta td.k { color: #666; }
  table.pq { border-collapse: collapse; width: 100%; }
  table.pq th { text-align: left; font-weight: 600; border-bottom: 1.5px solid #111; padding: 1.5mm 2mm; font-size: 9pt; }
  table.pq td { border-bottom: 1px solid #ddd; padding: 1.5mm 2mm; vertical-align: top; }
  table.pq td.t { font-variant-numeric: tabular-nums; white-space: nowrap; font-family: "SF Mono", Menlo, Consolas, monospace; font-size: 9pt; }
  .small { color: #666; font-size: 8.5pt; }
  tr.lo td { border-top: 1.5px solid #111; font-weight: 600; }
  .foot { margin-top: 6mm; color: #888; font-size: 8pt; }
</style></head><body>]])
  add("<h1>PQ-Sheet</h1>")
  add('<div class="sub">' .. esc(p.artist) .. " &ndash; " .. esc(p.album) .. "</div>")
  add('<table class="meta">')
  local function meta(k, v) if v and v ~= "" then add('<tr><td class="k">' .. esc(k) .. "</td><td>" .. esc(v) .. "</td></tr>") end end
  meta("Album", p.album)
  meta("Artist", p.artist)
  meta("UPC / EAN", p.upc)
  meta("Genre", p.genre)
  meta("Songwriter", p.songwriter)
  meta("Tracks", tostring(#p.rows))
  meta("Spielzeit", (psum and mmss(psum) or f(p.total)) .. " (ab Track 1)")
  meta("Lead-out", f(p.leadout))
  meta("Mastering", by)
  meta("Datum", p.date)
  add("</table>")
  add('<table class="pq"><thead><tr><th>Nr</th><th>Index 00</th><th>Index 01</th><th>Pause</th><th>Länge</th><th>ISRC</th><th>Titel / Artist</th></tr></thead><tbody>')
  for i, r in ipairs(p.rows) do
    local extra = {}
    if r.performer ~= "" then extra[#extra + 1] = esc(r.performer) end
    if r.composer ~= "" then extra[#extra + 1] = "Komponist: " .. esc(r.composer) end
    add("<tr><td class=\"t\">" .. string.format("%02d", r.n) .. "</td>"
      .. '<td class="t">' .. (r.index0 and f(r.index0) or "&ndash;") .. "</td>"
      .. '<td class="t">' .. f(r.index1) .. "</td>"
      .. '<td class="t">' .. f(r.pause) .. "</td>"
      .. '<td class="t">' .. (plen and mmss(plen[i]) or f(r.length)) .. "</td>"
      .. '<td class="t">' .. esc(isrc_fmt(r.isrc)) .. "</td>"
      .. "<td>" .. esc(r.title) .. (#extra > 0 and ('<br><span class="small">' .. table.concat(extra, " &middot; ") .. "</span>") or "") .. "</td></tr>")
  end
  if psum then
    add('<tr><td></td><td></td><td></td><td class="t"><b>Summe</b></td><td class="t"><b>' .. mmss(psum) .. '</b></td><td></td><td></td></tr>')
  end
  add('<tr class="lo"><td class="t">AA</td><td></td><td class="t">' .. f(p.leadout) .. '</td><td></td><td></td><td></td><td>Lead-out</td></tr>')
  add("</tbody></table>")
  add('<div class="foot">' .. unit_note(mode) .. '. Erstellt mit tonartstudio DDP Editor.</div>')
  add("</body></html>")
  return table.concat(H, "\n")
end

-- Zielordner: Render-Verzeichnis, sonst Projektordner
function M.target_dir()
  local _, rf = reaper.GetSetProjectInfo_String(0, "RENDER_FILE", "", false)
  local _, projfn = reaper.EnumProjects(-1)
  local projdir = (projfn and projfn ~= "") and projfn:match("^(.*)[/\\]") or nil
  if not projdir or projdir == "" then projdir = reaper.GetProjectPath("") end
  local dir = rf
  if not dir or dir == "" then
    dir = projdir
  elseif not dir:match("^/") and not dir:match("^%a:[/\\]") then
    dir = projdir .. "/" .. dir
  end
  return dir
end

local function safe(s)
  s = tostring(s or ""):gsub('[/\\:%*%?"<>|]', " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  return s ~= "" and s or "Album"
end

-- Schreibt HTML und TXT. mode = "frames" | "seconds" | "both"
-- Liefert liste_der_html_pfade | nil, meldung
function M.write(d, by, dir, mode)
  if #d.tracks == 0 then return nil, "Keine Tracks - kein PQ-Sheet." end
  local p = M.collect(d)
  dir = dir or M.target_dir()
  os.execute('mkdir -p "' .. dir:gsub('"', '\\"') .. '"')
  local variants
  if mode == "seconds" then variants = { { "seconds", "" } }
  elseif mode == "both" then variants = { { "frames", "" }, { "seconds", " (mm-ss)" } }
  else variants = { { "frames", "" } } end
  local out = {}
  for _, v in ipairs(variants) do
    local base = dir .. "/" .. safe(p.album) .. " - PQ-Sheet" .. v[2]
    local fh = io.open(base .. ".html", "wb")
    if not fh then return nil, "Konnte nicht schreiben: " .. base .. ".html" end
    fh:write(M.html(p, by, v[1])); fh:close()
    local ft = io.open(base .. ".txt", "wb")
    if ft then ft:write(M.text(p, by, v[1])); ft:close() end
    out[#out + 1] = base .. ".html"
  end
  return out
end

return M
