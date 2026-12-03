-- @noindex
-- Teil des Pakets "tonartstudio DDP Editor" 1.0.0 (Christian / Tonart Studio)
-- tonartstudio_DDP_Editor.lua
-- Listeneditor fuer Track-/Pausenmarker und DDP-Metadaten (ReaImGui).
-- Benoetigt: ReaImGui. Fuer das automatische CD-Frame-Raster zusaetzlich js_ReaScriptAPI.

local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
local lib = dofile(dir .. "tonartstudio_DDP_lib.lua")
local imp = dofile(dir .. "tonartstudio_DDP_import.lua")
imp.init(lib)
local pq = dofile(dir .. "tonartstudio_DDP_pq.lua")
pq.init(lib)

if not reaper.ImGui_CreateContext then
  reaper.ShowMessageBox("ReaImGui fehlt (ReaPack: ReaImGui installieren).", "tonartstudio DDP", 0)
  return
end

-- Schriftgroesse der Oberflaeche. Groesser = alles groesser (Standard von ImGui: 13).
local UI_FONT_SIZE = 14

local ctx = reaper.ImGui_CreateContext("tonartstudio DDP Editor")
local EXT = "TonartDDP"
local IM, ic_doc   -- Labelcopy-Import (weiter unten definiert)

local edit = {}
local status, status_t, status_col = "", 0, nil
local auto_snap = reaper.GetExtState(EXT, "auto_snap") ~= "0"
local proj = nil
local preroll = tonumber(reaper.GetExtState(EXT, "preroll")) or 10
local pq_by = reaper.GetExtState(EXT, "pq_by")
local pq_auto = reaper.GetExtState(EXT, "pq_auto") ~= "0"
local pq_mode = reaper.GetExtState(EXT, "pq_mode")
if pq_mode ~= "seconds" and pq_mode ~= "both" then pq_mode = "frames" end
local sized = false
local disp_track_rest = reaper.GetExtState(EXT, "disp_track_rest") == "1"
local disp_cd_rest = reaper.GetExtState(EXT, "disp_cd_rest") == "1"
local col_widths   -- weiter unten definiert

----------------------------------------------------------------------
-- Schrift (ReaImGui 0.9 und 0.10+ haben unterschiedliche Font-Funktionen)
----------------------------------------------------------------------
local font, font_new_api
do
  local ok = pcall(function()
    local _, _, rv = reaper.ImGui_GetVersion()
    local a, b = tostring(rv):match("^(%d+)%.(%d+)")
    font_new_api = (tonumber(a) or 0) > 0 or (tonumber(b) or 0) >= 10
    if font_new_api then
      font = reaper.ImGui_CreateFont("sans-serif")
    else
      font = reaper.ImGui_CreateFont("sans-serif", UI_FONT_SIZE)
    end
    reaper.ImGui_Attach(ctx, font)
  end)
  if not ok then font = nil end
end
local SC = font and (UI_FONT_SIZE / 13) or 1   -- Skalierung fuer Abstaende und Icons

-- Grosse Schrift fuer die Player-Anzeige
local BIG_SIZE = math.floor(UI_FONT_SIZE * 2 + 0.5)
local font_big
if font and not font_new_api then
  pcall(function()
    font_big = reaper.ImGui_CreateFont("sans-serif", BIG_SIZE)
    reaper.ImGui_Attach(ctx, font_big)
  end)
end

-- Text in grosser Schrift; liefert false, wenn keine grosse Schrift moeglich ist
local function push_big()
  local ok = false
  if font and font_new_api then
    ok = pcall(function() reaper.ImGui_PushFont(ctx, font, BIG_SIZE) end)
  elseif font_big then
    ok = pcall(function() reaper.ImGui_PushFont(ctx, font_big) end)
  end
  return ok
end

local function push_font()
  if not font then return false end
  local ok = pcall(function()
    if font_new_api then reaper.ImGui_PushFont(ctx, font, UI_FONT_SIZE)
    else reaper.ImGui_PushFont(ctx, font) end
  end)
  return ok
end

----------------------------------------------------------------------
-- Farben / Theme
----------------------------------------------------------------------
local function rgba(r, g, b, a) return (r << 24) | (g << 16) | (b << 8) | (a or 255) end

local RED    = rgba(255, 92, 86)
local ORANGE = rgba(255, 178, 62)
local GREEN  = rgba(88, 214, 124)
local GREY   = rgba(150, 158, 172)
local TEXT   = rgba(238, 241, 246)
local ICON   = rgba(205, 212, 224)
local WHITE  = rgba(255, 255, 255)
local ACCENT = { 66, 140, 245 }

-- Icon-Farben der Transport-Buttons
local IC_GO   = rgba(120, 180, 255)
local IC_PLAY = rgba(88, 214, 124)
local IC_PRE  = rgba(255, 186, 72)

local C_TRACK = { 228, 70, 62 }
local C_PAUSE = { 52, 132, 240 }
local C_END   = { 160, 92, 232 }
local C_DDP   = { 34, 170, 92 }

local function acc(a) return rgba(ACCENT[1], ACCENT[2], ACCENT[3], a) end

local THEME = {
  { "WindowBg",          rgba(26, 29, 36) },
  { "ChildBg",           rgba(26, 29, 36) },
  { "PopupBg",           rgba(34, 38, 47) },
  { "Border",            rgba(58, 65, 80) },
  { "FrameBg",           rgba(40, 45, 56) },
  { "FrameBgHovered",    rgba(48, 56, 72) },
  { "FrameBgActive",     acc(90) },
  { "Button",            rgba(46, 53, 67) },
  { "ButtonHovered",     acc(150) },
  { "ButtonActive",      acc(210) },
  { "Header",            acc(70) },
  { "HeaderHovered",     acc(120) },
  { "HeaderActive",      acc(170) },
  { "TitleBgActive",     rgba(34, 52, 86) },
  { "TableHeaderBg",     rgba(36, 44, 60) },
  { "TableBorderStrong", rgba(58, 65, 80) },
  { "TableBorderLight",  rgba(44, 50, 62) },
  { "TableRowBg",        rgba(0, 0, 0, 0) },
  { "TableRowBgAlt",     rgba(255, 255, 255, 10) },
  { "CheckMark",         rgba(88, 214, 124) },
  { "SliderGrab",        acc(220) },
  { "TextSelectedBg",    acc(110) },
  { "Separator",         rgba(58, 65, 80) },
  { "Text",              TEXT },
  { "TextDisabled",      GREY },
}

local STYLE = {
  { "WindowPadding", 14, 12 },
  { "FramePadding",  8, 5 },
  { "ItemSpacing",   9, 7 },
  { "CellPadding",   7, 5 },
  { "FrameRounding", 5 },
  { "GrabRounding",  5 },
}

local function push_theme()
  local nc, nv = 0, 0
  for _, c in ipairs(THEME) do
    local f = reaper["ImGui_Col_" .. c[1]]
    if f then reaper.ImGui_PushStyleColor(ctx, f(), c[2]); nc = nc + 1 end
  end
  for _, v in ipairs(STYLE) do
    local f = reaper["ImGui_StyleVar_" .. v[1]]
    if f then
      if v[3] then reaper.ImGui_PushStyleVar(ctx, f(), v[2] * SC, v[3] * SC)
      else reaper.ImGui_PushStyleVar(ctx, f(), v[2] * SC) end
      nv = nv + 1
    end
  end
  return nc, nv
end

local function say(msg, col) status, status_t, status_col = msg, reaper.time_precise(), col end
local function color_text(col, s) reaper.ImGui_TextColored(ctx, col, s) end

----------------------------------------------------------------------
-- Icons (gezeichnet, unabhaengig von der Schriftart)
----------------------------------------------------------------------
local function DL() return reaper.ImGui_GetWindowDrawList(ctx) end

local function ic_play(dl, cx, cy, s, col)
  reaper.ImGui_DrawList_AddTriangleFilled(dl, cx - s * 0.6, cy - s, cx - s * 0.6, cy + s, cx + s * 0.9, cy, col)
end
local function ic_go(dl, cx, cy, s, col)      -- Edit-Cursor: Linie mit Dreieck oben
  reaper.ImGui_DrawList_AddLine(dl, cx, cy - s, cx, cy + s, col, 2 * SC)
  reaper.ImGui_DrawList_AddTriangleFilled(dl, cx - s * 0.7, cy - s, cx + s * 0.7, cy - s, cx, cy - s * 0.25, col)
end
local function ic_pre(dl, cx, cy, s, col)     -- Strich + Vorlauf-Linie + Play
  local x0 = cx - s * 1.1
  reaper.ImGui_DrawList_AddLine(dl, x0, cy - s * 0.8, x0, cy + s * 0.8, col, 2 * SC)
  reaper.ImGui_DrawList_AddLine(dl, x0, cy, cx - s * 0.1, cy, col, 1.5 * SC)
  reaper.ImGui_DrawList_AddTriangleFilled(dl, cx - s * 0.1, cy - s * 0.8, cx - s * 0.1, cy + s * 0.8, cx + s * 1.1, cy, col)
end
local function ic_flag(dl, x, cy, s, col)     -- Fahne (Marker)
  reaper.ImGui_DrawList_AddLine(dl, x, cy - s, x, cy + s, col, 2 * SC)
  reaper.ImGui_DrawList_AddTriangleFilled(dl, x + 1, cy - s, x + 1, cy + s * 0.1, x + s * 1.4, cy - s * 0.45, col)
end
local function ic_endflag(dl, x, cy, s, col)  -- Zielfahne (CD-Ende)
  reaper.ImGui_DrawList_AddLine(dl, x, cy - s, x, cy + s, col, 2 * SC)
  local w, h = s * 1.4, s * 1.0
  local q = w / 4
  for r = 0, 1 do
    for c = 0, 3 do
      if (r + c) % 2 == 0 then
        reaper.ImGui_DrawList_AddRectFilled(dl, x + 1 + c * q, cy - s + r * h / 2, x + 1 + (c + 1) * q, cy - s + (r + 1) * h / 2, col)
      end
    end
  end
  reaper.ImGui_DrawList_AddRect(dl, x + 1, cy - s, x + 1 + w, cy - s + h, col, 0, 0, 1)
end
local function ic_disc(dl, cx, cy, s, col)    -- CD
  reaper.ImGui_DrawList_AddCircle(dl, cx, cy, s, col, 0, 1.8 * SC)
  reaper.ImGui_DrawList_AddCircle(dl, cx, cy, s * 0.62, col, 0, 1 * SC)
  reaper.ImGui_DrawList_AddCircleFilled(dl, cx, cy, s * 0.22, col)
end

-- Button mit Icon links und Text, optional farbig
local function icon_text_button(id, text, icon, colr)
  if colr then
    local r, g, b = colr[1], colr[2], colr[3]
    local function c(f) return rgba(math.min(255, math.floor(r * f)), math.min(255, math.floor(g * f)), math.min(255, math.floor(b * f))) end
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), c(0.85))
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), c(1.05))
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), c(0.65))
  end
  local pad = 30 * SC
  local tw = reaper.ImGui_CalcTextSize(ctx, text)
  local h = reaper.ImGui_GetFrameHeight(ctx)
  local pressed = reaper.ImGui_Button(ctx, "##" .. id, tw + pad + 12 * SC, h + 4 * SC)
  if colr then reaper.ImGui_PopStyleColor(ctx, 3) end
  local x1, y1 = reaper.ImGui_GetItemRectMin(ctx)
  local _, y2 = reaper.ImGui_GetItemRectMax(ctx)
  local cy = (y1 + y2) / 2
  local dl = DL()
  icon(dl, x1 + 12 * SC, cy, 6 * SC, WHITE)
  local th = reaper.ImGui_GetTextLineHeight(ctx)
  reaper.ImGui_DrawList_AddText(dl, x1 + pad, cy - th / 2, WHITE, text)
  return pressed
end

-- Kleiner Icon-Button mit Tooltip
local function icon_button(id, icon, tip, col, bw, bh, isz)
  local h = reaper.ImGui_GetFrameHeight(ctx)
  local pressed = reaper.ImGui_Button(ctx, "##" .. id, bw or h * 1.25, bh or h)
  local hovered = reaper.ImGui_IsItemHovered(ctx)
  local x1, y1 = reaper.ImGui_GetItemRectMin(ctx)
  local x2, y2 = reaper.ImGui_GetItemRectMax(ctx)
  icon(DL(), (x1 + x2) / 2, (y1 + y2) / 2, isz or h * 0.24, hovered and WHITE or (col or ICON))
  if hovered and tip then reaper.ImGui_SetTooltip(ctx, tip) end
  return pressed
end

-- Statuszeile mit farbigem Punkt
local function status_line(col, text)
  local x = reaper.ImGui_GetCursorScreenPos(ctx)
  local h = reaper.ImGui_GetTextLineHeight(ctx)
  reaper.ImGui_Dummy(ctx, 11 * SC, 1)
  reaper.ImGui_SameLine(ctx, 0, 4 * SC)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), col)
  reaper.ImGui_TextWrapped(ctx, text)
  reaper.ImGui_PopStyleColor(ctx)
  local _, ty = reaper.ImGui_GetItemRectMin(ctx)
  reaper.ImGui_DrawList_AddCircleFilled(DL(), x + 5 * SC, ty + h / 2, 3.5 * SC, col)
end

local function section(title)
  reaper.ImGui_Spacing(ctx)
  return reaper.ImGui_CollapsingHeader(ctx, title, nil, reaper.ImGui_TreeNodeFlags_DefaultOpen())
end

----------------------------------------------------------------------
-- Transport
----------------------------------------------------------------------
local function go_to(pos)
  reaper.OnStopButton()
  reaper.SetEditCurPos(math.max(0, pos), true, false)
end

-- Ab pos abspielen (laeuft die Wiedergabe schon, springt sie dorthin)
local function play_from(pos)
  pos = math.max(0, pos)
  local playing = (reaper.GetPlayState() & 1) == 1
  reaper.SetEditCurPos(pos, true, playing)
  if not playing then reaper.OnPlayButton() end
end

local function transport_buttons(id, pos)
  if icon_button("g" .. id, ic_go, "Cursor zum Marker (stoppt die Wiedergabe)", IC_GO) then go_to(pos) end
  reaper.ImGui_SameLine(ctx, 0, 3 * SC)
  if icon_button("p" .. id, ic_play, "Ab Marker abspielen", IC_PLAY) then play_from(pos) end
  reaper.ImGui_SameLine(ctx, 0, 3 * SC)
  if icon_button("r" .. id, ic_pre, string.format("Mit %.0f s Pre-Roll abspielen", preroll), IC_PRE) then play_from(pos - preroll) end
end

----------------------------------------------------------------------
-- Eingabefelder: Wert wird beim Verlassen des Feldes uebernommen
----------------------------------------------------------------------
local function input_text(key, label, value, width, grey)
  local v = edit[key]
  if v == nil then v = value end
  if width then reaper.ImGui_SetNextItemWidth(ctx, width) end
  if grey then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), GREY) end
  local changed, nv = reaper.ImGui_InputText(ctx, label, v)
  if grey then reaper.ImGui_PopStyleColor(ctx) end
  if changed then edit[key] = nv end
  if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then
    local out = edit[key]
    edit[key] = nil
    return out
  end
  return nil
end

local function input_num(key, label, value, width)
  local v = edit[key]
  if v == nil then v = value end
  if width then reaper.ImGui_SetNextItemWidth(ctx, width) end
  local changed, nv = reaper.ImGui_InputDouble(ctx, label, v, 0, 0, "%.2f")
  if changed then edit[key] = nv end
  if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then
    local out = edit[key]
    edit[key] = nil
    return out
  end
  return nil
end

----------------------------------------------------------------------
-- Pregap eines Tracks (ab Track 2) aendern: alles ab dem Track wandert mit
----------------------------------------------------------------------
local function apply_pregap(t, number, new_s)
  local newp = lib.q(math.max(0, new_s))
  local delta = newp - t.pregap
  if math.abs(delta) < 1e-9 then return end
  local oldpos = lib.q(t.pos)
  local excl = {}
  if t.pause then excl[t.pause.idx] = true end
  local ok, info = lib.undo_block("tonartstudio DDP: Pregap Track " .. number, function()
    local ok2, info2 = lib.shift_after(t.pos - 1e-6, delta, { exclude_markers = excl, no_undo = true })
    if ok2 then
      if newp <= 1e-9 and t.pause then
        reaper.DeleteProjectMarker(0, t.pause.idx, false)
      elseif newp > 1e-9 and not t.pause then
        reaper.AddProjectMarker2(0, false, oldpos, 0, "!", -1, lib.COL_PAUSE)
      end
    end
    return ok2, info2
  end)
  if not ok then say(info)
  elseif info and info > 0 then say(info .. " gesperrte(s) Item(s) nicht mitverschoben!")
  else say(string.format("Pregap Track %d: %.2f s - alles dahinter verschoben.", number, newp)) end
end

----------------------------------------------------------------------
-- Validierung
----------------------------------------------------------------------
local function validate(d)
  local global = {}
  local last_end, has_end = lib.cd_end(d)
  local text_bytes = 0

  local function cd(add, label, s)
    local lvl, msg, n = lib.cdtext_check(s or "")
    text_bytes = text_bytes + n + 1
    if lvl ~= "ok" then add(label .. ": " .. msg, lvl) end
  end

  for i, t in ipairs(d.tracks) do
    local w = {}
    local function add(s, sev) w[#w + 1] = { s, sev } end
    if not lib.on_grid(t.pos) then add("Start nicht auf CD-Frame", "warn") end
    if (t.title or "") == "" then add("Titel fehlt", "warn") end
    cd(add, "Titel", t.title)
    cd(add, "Artist", t.kv.PERFORMER)
    if (t.kv.COMPOSER or "") ~= "" then cd(add, "Komponist", t.kv.COMPOSER) end
    local isrc = t.kv.ISRC or ""
    if isrc == "" then add("ISRC fehlt", "warn")
    elseif not lib.isrc_ok(lib.norm_isrc(isrc)) then add("ISRC ungültig", "err") end
    if t.npause > 1 then add("mehrere Pausenmarker", "warn") end
    if t.pause and not lib.on_grid(t.pause.pos) then add("Pause nicht auf CD-Frame", "warn") end
    if i == 1 then
      if not lib.lead_ok(d) then
        add(string.format("Track 1 muss genau bei %s liegen (Vorlauf)", lib.fmt_cd(lib.FIRST_START)), "err")
      end
      if not t.pause or t.pause.pos > 0.5 / lib.FPS then add("Pausenmarker bei 0 fehlt", "err") end
      if lib.min_item_start() < t.pos - 1e-6 then add("Audio beginnt schon im Vorlauf", "warn") end
    end
    local nxt = d.tracks[i + 1]
    local endpos
    if nxt then endpos = nxt.pause and nxt.pause.pos or nxt.pos else endpos = last_end end
    t.len = endpos and (endpos - t.pos) or nil
    if t.len and t.len < 4 - 1e-6 then add("kürzer als 4 s", "err") end
    if has_end and t.pos >= last_end - 1e-6 then add("liegt hinter dem CD-Ende", "err") end
    t.warn = w
  end

  local function gadd(s, sev) global[#global + 1] = { s, sev } end
  if #d.tracks > 0 then
    if not has_end then
      gadd("Kein CD-Ende-Marker - die CD endet am Ende des letzten Items (" .. lib.fmt_cd(last_end) .. ").", "warn")
    else
      if not lib.on_grid(last_end) then gadd("CD-Ende nicht auf CD-Frame.", "warn") end
      if lib.max_item_end() > last_end + 0.5 / lib.FPS then
        gadd("Audio reicht über das CD-Ende hinaus und wird beim Export abgeschnitten.", "warn")
      end
    end
    if last_end > lib.MAX_LEN then
      gadd("Gesamtlänge " .. lib.fmt_cd(last_end - (d.tracks[1] and d.tracks[1].pos or 0)) .. " ist länger als 80 Minuten.", "err")
    elseif last_end > lib.WARN_LEN then
      gadd("Gesamtlänge " .. lib.fmt_cd(last_end - (d.tracks[1] and d.tracks[1].pos or 0)) .. " ist sehr knapp an 80 Minuten - mit dem Presswerk abklären.", "warn")
    end
  end
  if d.extra_ends > 0 then gadd("Mehr als ein CD-Ende-Marker - nur der erste zählt.", "err") end
  if #d.tracks == 0 then gadd("Keine Trackmarker (#) vorhanden.", "warn") end
  if #d.tracks > 99 then gadd("Mehr als 99 Tracks.", "err") end
  for _, p in ipairs(d.orphans) do
    gadd("Pausenmarker bei " .. lib.fmt_cd(p.pos) .. " gehört zu keinem Track.", "warn")
  end
  if d.extra_albums > 0 then gadd("Mehr als ein Albummarker (@) - nur der erste wird bearbeitet.", "err") end
  local akv = d.album and d.album.kv or {}
  local upc = akv.UPC or ""
  if upc == "" then gadd("UPC/EAN fehlt.", "warn")
  elseif not lib.upc_ok(upc) then gadd("UPC/EAN ungültig (Länge 12/13 oder Prüfziffer falsch).", "err") end
  if (akv.ALBUM or "") == "" then gadd("Album-Titel fehlt.", "warn") end
  local names = { ALBUM = "Album-Titel", PERFORMER = "Album-Artist", SONGWRITER = "Songwriter" }
  for _, k in ipairs(lib.CDTEXT_ALBUM_KEYS) do cd(gadd, names[k], akv[k]) end
  if text_bytes > lib.CDTEXT_WARN_BYTES then
    gadd(string.format("CD-Text sehr umfangreich (%d Zeichen) - im DDP-Player prüfen, ob alles ankommt.", text_bytes), "warn")
  end
  local sr = reaper.GetSetProjectInfo(0, "PROJECT_SRATE", 0, false)
  if sr and sr > 0 and math.abs(sr - 44100) > 0.5 then
    gadd(string.format("Projekt läuft mit %d Hz - der DDP-Export wandelt auf 44,1 kHz (Resampling-Qualität im Renderdialog).", math.floor(sr + 0.5)), "info")
  end
  return global
end

local function sev_color(sev)
  if sev == "err" then return RED elseif sev == "info" then return GREY end
  return ORANGE
end

----------------------------------------------------------------------
-- DDP-Export
----------------------------------------------------------------------
local function make_pq(open_it)
  local files, e = pq.write(lib.read(), pq_by, nil, pq_mode)
  if not files then say(e, RED) return end
  if open_it then
    for _, h in ipairs(files) do os.execute('open "' .. h:gsub('"', '\\"') .. '"') end
  end
  say("PQ-Sheet gespeichert: " .. table.concat(files, "  |  "), GREEN)
end

local function export_ddp(d, global)
  reaper.OnStopButton()
  local errs = {}
  for _, g in ipairs(global) do if g[2] == "err" then errs[#errs + 1] = g[1] end end
  for i, t in ipairs(d.tracks) do
    for _, w in ipairs(t.warn) do
      if w[2] == "err" then errs[#errs + 1] = "Track " .. i .. ": " .. w[1] end
    end
  end
  if #errs > 0 then
    local shown = {}
    for i = 1, math.min(#errs, 15) do shown[i] = errs[i] end
    if #errs > 15 then shown[#shown + 1] = "... und " .. (#errs - 15) .. " weitere" end
    local r = reaper.ShowMessageBox("Es gibt Fehler:\n\n" .. table.concat(shown, "\n")
      .. "\n\nTrotzdem den Renderdialog öffnen?", "tonartstudio DDP", 4)
    if r ~= 6 then return end
  end
  lib.snap_all()
  local dd = lib.read()
  local endpos, has_end = lib.cd_end(dd)
  -- Albummarker muss innerhalb des exportierten Bereichs liegen
  if dd.album and dd.album.pos > endpos - 0.5 / lib.FPS then
    lib.undo_block("tonartstudio DDP: Albummarker vor CD-Ende", function()
      reaper.SetProjectMarker3(0, dd.album.idx, false, endpos - 1 / lib.FPS, 0, lib.build(dd.album), dd.album.color)
    end)
  end
  if has_end then
    reaper.GetSetProjectInfo(0, "RENDER_BOUNDSFLAG", 0, true)  -- eigene Grenzen
    reaper.GetSetProjectInfo(0, "RENDER_STARTPOS", 0, true)
    reaper.GetSetProjectInfo(0, "RENDER_ENDPOS", endpos, true)
  else
    reaper.GetSetProjectInfo(0, "RENDER_BOUNDSFLAG", 1, true)  -- ganzes Projekt
  end
  reaper.GetSetProjectInfo(0, "RENDER_TAILFLAG", 0, true)      -- kein Nachlauf ueber das Ende
  reaper.GetSetProjectInfo(0, "RENDER_SRATE", 44100, true)
  reaper.Main_OnCommand(40015, 0) -- File: Render project to disk...
  if pq_auto then make_pq(false) end
end

----------------------------------------------------------------------
-- Player (nach dem Vorbild des HOFA DDP Players)
----------------------------------------------------------------------
local ORANGE_P = rgba(242, 140, 40)

-- Waveform-Cache
local WAVE_BINS = 1600
local wave = { key = nil, peaks = nil, t = -1e9 }

local function wave_tracks()
  local _, v = reaper.GetProjExtState(0, EXT, "wave_tracks")
  return v == "2" and 2 or 1
end

local function update_wave(cd_end)
  local key = table.concat({ reaper.GetProjectStateChangeCount(0), cd_end, wave_tracks() }, "|")
  if key == wave.key then return end
  local now = reaper.time_precise()
  local mouse_down = reaper.JS_Mouse_GetState and (reaper.JS_Mouse_GetState(1) & 1) == 1
  if mouse_down or now - wave.t < 0.5 then return end   -- nicht waehrend des Ziehens, max. 2x pro s
  wave.t = now
  local ok, peaks, complete = pcall(lib.waveform, wave_tracks(), cd_end, WAVE_BINS)
  if ok then
    wave.peaks = peaks
    wave.key = complete and key or nil   -- unvollstaendig: spaeter erneut versuchen
  else
    wave.peaks, wave.key = nil, key
  end
end

local function ic_prev(dl, cx, cy, s, col)
  reaper.ImGui_DrawList_AddTriangleFilled(dl, cx - s * 1.1, cy, cx, cy - s * 0.8, cx, cy + s * 0.8, col)
  reaper.ImGui_DrawList_AddTriangleFilled(dl, cx, cy, cx + s * 1.1, cy - s * 0.8, cx + s * 1.1, cy + s * 0.8, col)
end
local function ic_next(dl, cx, cy, s, col)
  reaper.ImGui_DrawList_AddTriangleFilled(dl, cx - s * 1.1, cy - s * 0.8, cx - s * 1.1, cy + s * 0.8, cx, cy, col)
  reaper.ImGui_DrawList_AddTriangleFilled(dl, cx, cy - s * 0.8, cx, cy + s * 0.8, cx + s * 1.1, cy, col)
end
local function ic_stop(dl, cx, cy, s, col)
  reaper.ImGui_DrawList_AddRectFilled(dl, cx - s * 0.75, cy - s * 0.75, cx + s * 0.75, cy + s * 0.75, col)
end
local function ic_trans(dl, cx, cy, s, col)   -- "T" ueber kleinem Play-Dreieck (Uebergang)
  local t = s * 0.55
  reaper.ImGui_DrawList_AddLine(dl, cx - t, cy - s, cx + t, cy - s, col, 2 * SC)
  reaper.ImGui_DrawList_AddLine(dl, cx, cy - s, cx, cy - s * 0.1, col, 2 * SC)
  reaper.ImGui_DrawList_AddTriangleFilled(dl, cx - t, cy + s * 0.15, cx - t, cy + s, cx + t, cy + s * 0.58, col)
end

local function play_pos()
  if (reaper.GetPlayState() & 1) == 1 then return reaper.GetPlayPosition(), true end
  return reaper.GetCursorPosition(), false
end

local function seek(pos)
  local playing = (reaper.GetPlayState() & 1) == 1
  reaper.SetEditCurPos(math.max(0, pos), true, playing)
end

-- aktueller Track: in der Pause vor Track n gilt bereits Track n (negative Zeit wie am CD-Player)
local function current_track(d, pos)
  local cur = 0
  for i, t in ipairs(d.tracks) do
    local from = t.pause and t.pause.pos or t.pos
    if i == 1 then from = 0 end
    if pos >= from - 1e-6 then cur = i end
  end
  return cur
end

local function fmt_ms(t)
  local neg = t < 0
  if neg then t = -t end
  local sec = math.floor(t + 1e-6)
  return string.format("%s%02d:%02d", neg and "-" or "", math.floor(sec / 60), sec % 60)
end

-- Anzeige-Zeile: Beschriftung links (klickbar: Lauf-/Restzeit), Nummer und Zeit rechts
local function display_row(id, label, rest, num, value, w, h)
  local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
  local clicked = reaper.ImGui_InvisibleButton(ctx, "##" .. id, w, h)
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Klicken: Laufzeit / Restzeit umschalten") end
  local dl = DL()
  local lh = reaper.ImGui_GetTextLineHeight(ctx)
  reaper.ImGui_DrawList_AddText(dl, x + 10 * SC, y + h / 2 - lh, TEXT, label)
  local dim = rgba(95, 101, 113)
  reaper.ImGui_DrawList_AddText(dl, x + 10 * SC, y + h / 2, rest and dim or ORANGE_P, "LAUF")
  local lw = reaper.ImGui_CalcTextSize(ctx, "LAUF  ")
  reaper.ImGui_DrawList_AddText(dl, x + 10 * SC + lw, y + h / 2, rest and ORANGE_P or dim, "REST")
  local big = push_big()
  local tw = reaper.ImGui_CalcTextSize(ctx, value)
  local th = reaper.ImGui_GetTextLineHeight(ctx)
  reaper.ImGui_SetCursorScreenPos(ctx, x + w - tw - 10 * SC, y + (h - th) / 2)
  reaper.ImGui_TextColored(ctx, ORANGE_P, value)
  if num then
    local nw = reaper.ImGui_CalcTextSize(ctx, num)
    reaper.ImGui_SetCursorScreenPos(ctx, x + w - tw - nw - 28 * SC, y + (h - th) / 2)
    reaper.ImGui_TextColored(ctx, ORANGE_P, num)
  end
  if big then reaper.ImGui_PopFont(ctx) end
  reaper.ImGui_SetCursorScreenPos(ctx, x, y + h)
  return clicked
end

local function draw_player(d)
  if not section("Player") then return end
  if #d.tracks == 0 then
    color_text(GREY, "Noch keine Tracks.")
    return
  end
  local pos, playing = play_pos()
  local cd_end = lib.cd_end(d)
  local cur = current_track(d, pos)
  local t = d.tracks[cur]
  local fh = reaper.ImGui_GetFrameHeight(ctx)

  local panel_w = 300 * SC
  local avail = reaper.ImGui_GetContentRegionAvail(ctx)
  local left_w = math.max(200 * SC, avail - panel_w - 12 * SC)
  local btn_h = fh * 1.7
  local bar_h = fh * 2.6
  local x0, y0 = reaper.ImGui_GetCursorScreenPos(ctx)
  local dl = DL()

  -- Transport (Breitenverhaeltnis wie beim HOFA-Player)
  local weights = { 1, 1.6, 0.55, 1.6, 1 }
  local sum = 0
  for _, w in ipairs(weights) do sum = sum + w end
  local gap = 3 * SC
  local unit = (left_w - gap * 4) / sum
  local isz = btn_h * 0.22
  local function nb(i) if i > 1 then reaper.ImGui_SameLine(ctx, 0, gap) end end

  nb(1)
  if icon_button("pl_prev", ic_prev, "Vorheriger Track (innerhalb der ersten 2 s) bzw. Anfang des aktuellen Tracks", ICON, unit * weights[1], btn_h, isz) then
    local target = cur
    if t and pos - t.pos < 2 and cur > 1 then target = cur - 1 end
    if d.tracks[target] then seek(d.tracks[target].pos) end
  end
  nb(2)
  if icon_button("pl_play", ic_play, "Abspielen", ORANGE_P, unit * weights[2], btn_h, isz * 1.2) then
    if not playing then reaper.OnPlayButton() end
  end
  nb(3)
  if icon_button("pl_trans", ic_trans, string.format("Übergang: Track %d mit %.0f s Pre-Roll abspielen", math.max(cur, 1), preroll), ORANGE_P, unit * weights[3], btn_h, isz) then
    local tt = d.tracks[math.max(cur, 1)]
    if tt then play_from(tt.pos - preroll) end
  end
  nb(4)
  if icon_button("pl_stop", ic_stop, "Stop", WHITE, unit * weights[4], btn_h, isz) then
    reaper.OnStopButton()
  end
  nb(5)
  if icon_button("pl_next", ic_next, "Nächster Track", ICON, unit * weights[5], btn_h, isz) then
    if d.tracks[cur + 1] then seek(d.tracks[cur + 1].pos) end
  end

  -- Uebersichtsleiste
  local bx, by = reaper.ImGui_GetCursorScreenPos(ctx)
  reaper.ImGui_InvisibleButton(ctx, "##overview", left_w, bar_h)
  local hovered = reaper.ImGui_IsItemHovered(ctx)
  local function x_of(tt) return bx + left_w * math.max(0, math.min(1, tt / math.max(cd_end, 1))) end
  local function t_of(px) return math.max(0, math.min(cd_end, (px - bx) / left_w * cd_end)) end
  if reaper.ImGui_IsItemActive(ctx) then
    local mx = reaper.ImGui_GetMousePos(ctx)
    seek(lib.q(t_of(mx)))
  end
  reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + left_w, by + bar_h, rgba(18, 20, 25))
  reaper.ImGui_DrawList_PushClipRect(dl, bx, by, bx + left_w, by + bar_h, true)
  local lh = reaper.ImGui_GetTextLineHeight(ctx)
  local cur_from, cur_to = 0, 0
  for i, tr in ipairs(d.tracks) do
    local nxt = d.tracks[i + 1]
    local seg_end = nxt and (nxt.pause and nxt.pause.pos or nxt.pos) or cd_end
    local xs, xe = x_of(tr.pos), x_of(seg_end)
    if i == cur then cur_from, cur_to = tr.pos, seg_end end
    reaper.ImGui_DrawList_AddRectFilled(dl, xs, by + 1, xe, by + bar_h - 1,
      i == cur and rgba(52, 56, 66) or rgba(40, 43, 51))
  end
  -- Waveform
  update_wave(cd_end)
  if wave.peaks then
    local n = #wave.peaks
    local mid = by + bar_h / 2
    local amp = bar_h / 2 - 2 * SC
    local cols = math.floor(left_w)
    for px = 0, cols - 1 do
      local b1 = math.floor(px / cols * n) + 1
      local b2 = math.max(b1, math.floor((px + 1) / cols * n))
      local m = 0
      for b = b1, b2 do local v = wave.peaks[b]; if v and v > m then m = v end end
      if m > 0.003 then
        local h = math.max(1, m * amp)
        local tt = (px + 0.5) / cols * cd_end
        local col = (tt >= cur_from and tt < cur_to) and rgba(255, 176, 96, 210) or rgba(150, 160, 178, 160)
        reaper.ImGui_DrawList_AddLine(dl, bx + px + 0.5, mid - h, bx + px + 0.5, mid + h, col, 1)
      end
    end
  end
  for i, tr in ipairs(d.tracks) do
    local nxt = d.tracks[i + 1]
    local seg_end = nxt and (nxt.pause and nxt.pause.pos or nxt.pos) or cd_end
    local xs, xe = x_of(tr.pos), x_of(seg_end)
    reaper.ImGui_DrawList_AddLine(dl, xs, by, xs, by + bar_h, ORANGE_P, 1.5 * SC)
    reaper.ImGui_DrawList_PushClipRect(dl, xs, by, xe - 3 * SC, by + bar_h, true)
    local label = tostring(i) .. (tr.title ~= "" and ("  " .. tr.title) or "")
    local lw = reaper.ImGui_CalcTextSize(ctx, label)
    reaper.ImGui_DrawList_AddRectFilled(dl, xs + 2 * SC, by + 2 * SC, xs + lw + 8 * SC, by + 4 * SC + lh, rgba(18, 20, 25, 190), 3 * SC)
    reaper.ImGui_DrawList_AddText(dl, xs + 5 * SC, by + 3 * SC, i == cur and ORANGE_P or rgba(210, 170, 120), label)
    reaper.ImGui_DrawList_PopClipRect(dl)
  end
  -- Abspielposition
  local px = x_of(pos)
  reaper.ImGui_DrawList_AddLine(dl, px, by, px, by + bar_h, WHITE, 2 * SC)
  reaper.ImGui_DrawList_AddTriangleFilled(dl, px - 5 * SC, by, px + 5 * SC, by, px, by + 6 * SC, WHITE)
  reaper.ImGui_DrawList_PopClipRect(dl)
  reaper.ImGui_DrawList_AddRect(dl, bx, by, bx + left_w, by + bar_h, rgba(70, 76, 90), 0, 0, 1)
  if hovered then
    local mx = reaper.ImGui_GetMousePos(ctx)
    local tt = t_of(mx)
    local ci = current_track(d, tt)
    reaper.ImGui_SetTooltip(ctx, string.format("Track %d  -  %s (CD-Zeit %s)", ci, lib.fmt_cd(tt),
      fmt_ms(tt - d.tracks[1].pos)))
  end

  -- Anzeige rechts
  local dx = x0 + left_w + 12 * SC
  local row_h = (btn_h + gap + bar_h) / 2
  reaper.ImGui_DrawList_AddRectFilled(dl, dx, y0, dx + panel_w, y0 + row_h * 2, rgba(18, 20, 25), 5 * SC)
  reaper.ImGui_DrawList_AddRect(dl, dx, y0, dx + panel_w, y0 + row_h * 2, rgba(70, 76, 90), 5 * SC, 0, 1)

  local tr_val, cd_val
  if t then
    local nxt = d.tracks[cur + 1]
    local t_end = nxt and (nxt.pause and nxt.pause.pos or nxt.pos) or cd_end
    if disp_track_rest then tr_val = fmt_ms(math.max(0, t_end - math.max(pos, t.pos)))
    else tr_val = fmt_ms(pos - t.pos) end
  else
    tr_val = "--:--"
  end
  local t1 = d.tracks[1].pos
  if disp_cd_rest then cd_val = fmt_ms(math.max(0, cd_end - math.max(pos, t1)))
  else cd_val = fmt_ms(pos - t1) end

  reaper.ImGui_SetCursorScreenPos(ctx, dx, y0)
  if display_row("disp_track", "TRACK", disp_track_rest, t and tostring(cur) or "-", tr_val, panel_w, row_h) then
    disp_track_rest = not disp_track_rest
    reaper.SetExtState(EXT, "disp_track_rest", disp_track_rest and "1" or "0", true)
  end
  reaper.ImGui_SetCursorScreenPos(ctx, dx, y0 + row_h)
  if display_row("disp_cd", "CD-ZEIT", disp_cd_rest, nil, cd_val, panel_w, row_h) then
    disp_cd_rest = not disp_cd_rest
    reaper.SetExtState(EXT, "disp_cd_rest", disp_cd_rest and "1" or "0", true)
  end

  reaper.ImGui_SetCursorScreenPos(ctx, x0, y0 + row_h * 2 + 6 * SC)
  local two = wave_tracks() == 2
  local ch, v = reaper.ImGui_Checkbox(ctx, "Waveform aus Spur 1 + 2 (Master auf zwei Spuren verteilt)", two)
  if ch then
    reaper.SetProjExtState(0, EXT, "wave_tracks", v and "2" or "1")
    wave.key = nil; wave.t = -1e9
  end
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Aus: Waveform von Spur 1. An: lautester Wert aus Spur 1 und 2 (wird im Projekt gespeichert).") end
end

----------------------------------------------------------------------
-- Zeichnen
----------------------------------------------------------------------
local function toggle_ripple()
  local id = reaper.AddRemoveReaScript(true, 0, dir .. "tonartstudio_DDP_RippleMode_Toggle.lua", true)
  if id and id > 0 then reaper.Main_OnCommand(id, 0)
  else say("tonartstudio_DDP_RippleMode_Toggle.lua nicht gefunden.", RED) end
end

-- Kopfzeile: Marker setzen | Optionen | DDP exportieren (rechts)
local function draw_header(d, global)
  if icon_text_button("addtrack", "Trackmarker", ic_flag, C_TRACK) then
    local ok, msg = lib.add_marker("#", lib.cursor_pos())
    say(ok and (msg or "Trackmarker gesetzt.") or msg, not ok and RED or nil)
  end
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Trackmarker (#) am Cursor setzen - der erste landet immer bei 00:02:00") end
  reaper.ImGui_SameLine(ctx)
  if icon_text_button("addpause", "Pausenmarker", ic_flag, C_PAUSE) then
    local ok, msg = lib.add_marker("!", lib.cursor_pos())
    say(ok and "Pausenmarker gesetzt." or msg, not ok and RED or nil)
  end
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Pausenmarker (!) am Cursor setzen") end
  reaper.ImGui_SameLine(ctx)
  if icon_text_button("addend", "CD-Ende", ic_endflag, C_END) then
    local ok, msg = lib.set_end(lib.cursor_pos())
    say(ok and "CD-Ende gesetzt." or msg, not ok and RED or nil)
  end
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "CD-Ende am Cursor setzen bzw. dorthin verschieben") end
  reaper.ImGui_SameLine(ctx, 0, 20 * SC)
  if icon_text_button("import", "Labelcopy", ic_doc, { 84, 98, 124 }) then IM.open = true end
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Metadaten aus einer eingefügten Labelcopy übernehmen") end

  local label = "DDP exportieren"
  local bw = reaper.ImGui_CalcTextSize(ctx, label) + 42 * SC
       + reaper.ImGui_CalcTextSize(ctx, "PQ-Sheet") + 42 * SC + 8 * SC
  reaper.ImGui_SameLine(ctx)
  local avail = reaper.ImGui_GetContentRegionAvail(ctx)
  if avail > bw then reaper.ImGui_SetCursorPosX(ctx, reaper.ImGui_GetCursorPosX(ctx) + avail - bw) end
  if icon_text_button("pq", "PQ-Sheet", ic_doc, { 84, 98, 124 }) then make_pq(true) end
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "PQ-Sheet (HTML + TXT) ins Render-Verzeichnis schreiben und öffnen.\nHTML im Browser als PDF drucken.") end
  reaper.ImGui_SameLine(ctx, 0, 8 * SC)
  if icon_text_button("ddp", label, ic_disc, C_DDP) then export_ddp(d, global) end

  -- Optionen
  reaper.ImGui_Spacing(ctx)
  local ripple = reaper.GetExtState(EXT, "ripple") == "1"
  if ripple then
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(), rgba(200, 110, 30))
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_CheckMark(), WHITE)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), rgba(255, 176, 96))
  end
  local ch, v = reaper.ImGui_Checkbox(ctx, ripple and "Folgende mitnehmen (Ripple) AKTIV" or "Folgende mitnehmen (Ripple)", ripple)
  if ripple then reaper.ImGui_PopStyleColor(ctx, 3) end
  if ch and v ~= ripple then toggle_ripple() end
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Verschobene Items nehmen alle folgenden Items, Marker und Automation auf allen Spuren mit (Alt-K)") end

  reaper.ImGui_SameLine(ctx, 0, 24 * SC)
  ch, v = reaper.ImGui_Checkbox(ctx, "Marker auf CD-Frames einrasten", auto_snap)
  if ch then
    auto_snap = v
    reaper.SetExtState(EXT, "auto_snap", v and "1" or "0", true)
  end

  reaper.ImGui_SameLine(ctx, 0, 24 * SC)
  reaper.ImGui_AlignTextToFramePadding(ctx)
  reaper.ImGui_Text(ctx, "Pre-Roll")
  reaper.ImGui_SameLine(ctx)
  local pr = input_num("preroll", "##preroll", preroll, 64 * SC)
  if pr ~= nil then
    preroll = math.max(0, pr)
    reaper.SetExtState(EXT, "preroll", tostring(preroll), true)
  end
  reaper.ImGui_SameLine(ctx)
  reaper.ImGui_Text(ctx, "s")

  if auto_snap and not reaper.JS_Mouse_GetState then color_text(ORANGE, "Einrasten braucht js_ReaScriptAPI.") end
end

-- ISRC lesbar: CC-XXX-YY-NNNNN (gespeichert wird ohne Bindestriche)
local function fmt_isrc(s)
  local n = lib.norm_isrc(s)
  if lib.isrc_ok(n) then return n:sub(1, 2) .. "-" .. n:sub(3, 5) .. "-" .. n:sub(6, 7) .. "-" .. n:sub(8) end
  return s
end

-- CD-Text-Genres (Genre-Codes der CD-Text-Spezifikation)
local GENRES = {
  "Adult Contemporary", "Alternative Rock", "Childrens Music", "Classical", "Contemporary Christian",
  "Country", "Dance", "Easy Listening", "Erotic", "Folk", "Gospel", "Hip Hop", "Jazz", "Latin",
  "Musical", "New Age", "Opera", "Operetta", "Pop Music", "Rap", "Reggae", "Rock Music",
  "Rhythm & Blues", "Sound Effects", "Spoken Word", "World Music",
}
local LANGUAGES = {
  "English", "German", "French", "Italian", "Spanish", "Dutch", "Portuguese", "Swedish",
  "Danish", "Norwegian", "Finnish", "Polish", "Czech", "Hungarian", "Russian", "Japanese", "Chinese", "Korean",
}

-- Auswahlliste; liefert den gewaehlten Wert oder nil. Leerer Eintrag = Feld leeren.
local function combo(key, value, list)
  local out
  reaper.ImGui_SetNextItemWidth(ctx, -1)
  local preview = value ~= "" and value or "-"
  local known = (value == "")
  for _, v in ipairs(list) do if v == value then known = true end end
  if not known then preview = value .. "  (unbekannt)" end
  if reaper.ImGui_BeginCombo(ctx, "##" .. key, preview) then
    if reaper.ImGui_Selectable(ctx, "-##empty", value == "") then out = "" end
    for _, v in ipairs(list) do
      if reaper.ImGui_Selectable(ctx, v, v == value) then out = v end
    end
    reaper.ImGui_EndCombo(ctx)
  end
  return out
end

-- Album: zwei Spalten mit Beschriftung links
local function draw_album(d)
  local kv = d.album and d.album.kv or {}
  local complete = (kv.ALBUM or "") ~= "" and (kv.PERFORMER or "") ~= "" and lib.upc_ok(kv.UPC or "") and (kv.GENRE or "") ~= ""
  reaper.ImGui_SetNextItemOpen(ctx, not complete, reaper.ImGui_Cond_Once())
  if not section("Album" .. (complete and ("   -   " .. kv.ALBUM .. "  /  " .. kv.PERFORMER) or "") .. "###album") then return end
  local fields = {
    { "ALBUM", "Album-Titel" },
    { "PERFORMER", "Album-Artist", "Gilt für alle Tracks ohne eigenen Artist." },
    { "UPC", "UPC / EAN", "12 (UPC) oder 13 Stellen (EAN), Prüfziffer wird geprüft." },
    { "SONGWRITER", "Songwriter" },
    { "GENRE", "Genre", "Feste CD-Text-Genreliste.", GENRES },
    { "LANGUAGE", "Sprache", "Sprache des CD-Texts.", LANGUAGES },
  }
  if not reaper.ImGui_BeginTable(ctx, "album", 4, 0) then return end
  local fixed = reaper.ImGui_TableColumnFlags_WidthFixed()
  local stretch = reaper.ImGui_TableColumnFlags_WidthStretch()
  local lw = col_widths().label
  reaper.ImGui_TableSetupColumn(ctx, "l1", fixed, lw)
  reaper.ImGui_TableSetupColumn(ctx, "v1", stretch, 1)
  reaper.ImGui_TableSetupColumn(ctx, "l2", fixed, lw)
  reaper.ImGui_TableSetupColumn(ctx, "v2", stretch, 1)
  for i, f in ipairs(fields) do
    if i % 2 == 1 then reaper.ImGui_TableNextRow(ctx) end
    reaper.ImGui_TableNextColumn(ctx)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    color_text(GREY, f[2])
    if f[3] and reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, f[3]) end
    reaper.ImGui_TableNextColumn(ctx)
    local out
    if f[4] then
      out = combo("album_" .. f[1], kv[f[1]] or "", f[4])
    else
      out = input_text("album_" .. f[1], "##album_" .. f[1], kv[f[1]] or "", -1)
    end
    if out ~= nil then
      local val = out
      if f[1] == "UPC" then val = (out:gsub("[%s%-]", "")) end
      lib.save_album({ [f[1]] = val })
      say("Albumdaten gespeichert.")
    end
  end
  reaper.ImGui_EndTable(ctx)
  -- PQ-Sheet-Einstellungen (global, nicht pro Projekt)
  reaper.ImGui_AlignTextToFramePadding(ctx)
  color_text(GREY, "PQ-Sheet: Mastering")
  reaper.ImGui_SameLine(ctx)
  local out = input_text("pq_by", "##pq_by", pq_by, 260 * SC)
  if out ~= nil then
    pq_by = out
    reaper.SetExtState(EXT, "pq_by", out, true)
  end
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Erscheint im Kopf des PQ-Sheets, z. B. Name und Studio. Gilt für alle Projekte.") end
  reaper.ImGui_SameLine(ctx, 0, 20 * SC)
  local ch, v = reaper.ImGui_Checkbox(ctx, "beim DDP-Export mit erzeugen", pq_auto)
  if ch then
    pq_auto = v
    reaper.SetExtState(EXT, "pq_auto", v and "1" or "0", true)
  end
  reaper.ImGui_SameLine(ctx, 0, 20 * SC)
  color_text(GREY, "Zeiten:")
  for _, m in ipairs({ { "frames", "mm:ss:ff" }, { "seconds", "mm:ss gerundet" }, { "both", "beide" } }) do
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_RadioButton(ctx, m[2] .. "##pqm_" .. m[1], pq_mode == m[1]) then
      pq_mode = m[1]
      reaper.SetExtState(EXT, "pq_mode", m[1], true)
    end
    if reaper.ImGui_IsItemHovered(ctx) then
      reaper.ImGui_SetTooltip(ctx, m[1] == "frames" and "Für das Presswerk (exakt, 75 Frames/s)"
        or m[1] == "seconds" and "Für Print/Booklet: auf ganze Sekunden gerundet (ab 38 Frames aufrunden)"
        or "Beide Fassungen erzeugen (zweite Datei mit Zusatz „(mm-ss)“)")
    end
  end
end

local function set_track_field(t, field, key, value, undo_name)
  lib.undo_block(undo_name, function()
    lib.set_kv(t, key, value)
    lib.write(t)
    lib.set_manual(field, t.idx, value ~= "")
    lib.sync()
  end)
end

-- Startzeit eines Tracks (nur Marker) aendern
local function set_start(d, i, str)
  local t = d.tracks[i]
  local np = lib.parse_time(str, t.pos)
  if not np then say("Zeit nicht lesbar. Format mm:ss:ff, mm:ss oder Sekunden, +/- relativ.") return end
  local prev, nxt = d.tracks[i - 1], d.tracks[i + 1]
  local lo = t.pause and t.pause.pos or (prev and prev.pos or 0)
  local hi = nxt and (nxt.pause and nxt.pause.pos or nxt.pos) or math.huge
  if np <= lo + 1e-6 or np >= hi - 1e-6 then
    say("Start muss zwischen " .. lib.fmt_cd(lo) .. " und " .. (hi < math.huge and lib.fmt_cd(hi) or "Ende") .. " liegen.")
    return
  end
  lib.move_marker(t, np, "tonartstudio DDP: Start Track " .. i)
end

-- Pausenbeginn (nur Marker) aendern; leer = Pausenmarker loeschen
local function set_pause(d, i, str)
  local t = d.tracks[i]
  if (str or ""):gsub("%s", "") == "" then
    if t.pause then
      lib.undo_block("tonartstudio DDP: Pause löschen", function() reaper.DeleteProjectMarker(0, t.pause.idx, false) end)
    end
    return
  end
  local cur = t.pause and t.pause.pos or t.pos
  local np = lib.parse_time(str, cur)
  if not np then say("Zeit nicht lesbar. Format mm:ss:ff, mm:ss oder Sekunden, +/- relativ.") return end
  local prev = d.tracks[i - 1]
  local lo = prev and prev.pos or 0
  if np <= lo + 1e-6 or np >= t.pos - 1e-6 then
    say("Pausenbeginn muss zwischen " .. lib.fmt_cd(lo) .. " und " .. lib.fmt_cd(t.pos) .. " liegen.")
    return
  end
  if t.pause then
    lib.move_marker(t.pause, np, "tonartstudio DDP: Pause Track " .. i)
  else
    lib.undo_block("tonartstudio DDP: Pause Track " .. i, function()
      reaper.AddProjectMarker2(0, false, np, 0, "!", -1, lib.COL_PAUSE)
    end)
  end
end

-- Spaltenbreiten aus der tatsaechlichen Textbreite (passt zu jeder Schriftgroesse)
col_widths = function()
  local function tw(s) return (reaper.ImGui_CalcTextSize(ctx, s)) end
  local pad = 2 * 8 * SC + 2 * 7 * SC   -- FramePadding + CellPadding
  local fh = reaper.ImGui_GetFrameHeight(ctx)
  return {
    nr        = math.max(tw("99"), tw("Nr")) + pad,
    transport = fh * 1.25 * 3 + 6 * SC + 2 * 7 * SC,
    isrc      = tw("DEA122400001") + pad + 6 * SC,
    time      = math.max(tw("00:00:00"), tw("Pause ab")) + pad + 6 * SC,
    pregap    = math.max(tw("2.00 fest"), tw("Pregap s")) + pad,
    label     = tw("Album-Artist") + 2 * 7 * SC + 8 * SC,
  }
end

-- Fensterbreite/-hoehe so, dass alles lesbar ist
local function ideal_window_size(ntracks)
  local W = col_widths()
  local fixed_w = W.nr + W.transport + W.isrc + 3 * W.time + W.pregap
  local width = fixed_w + 200 * SC + 150 * SC + 250 * SC + 2 * 14 * SC
  local fh = reaper.ImGui_GetFrameHeight(ctx)
  local row = fh + 2 * 5 * SC + 1
  local height = 14 * SC * 2 + (fh + 4 * SC) * 2 + 7 * SC * 3     -- Kopfzeile + Optionen
               + (fh + 7 * SC) * 4 + 3 * row + 20 * SC             -- Album
               + (fh + 7 * SC) * 2 + row * (math.max(ntracks, 8) + 1) -- Tracks
               + row * 2 + (fh + 7 * SC) * 5                       -- CD-Ende, Hinweise
               + fh * 5.5 + (fh + 7 * SC) * 2                      -- Player
  -- nicht groesser als der Bildschirm
  local ok, vw, vh = pcall(function()
    return reaper.ImGui_Viewport_GetWorkSize(reaper.ImGui_GetMainViewport(ctx))
  end)
  if ok and type(vw) == "number" and vw > 0 then
    width = math.min(width, vw * 0.95)
    height = math.min(height, vh * 0.9)
  end
  return width, math.min(height, 1150)
end

local function draw_table(d)
  if not section(string.format("Tracks (%d)", #d.tracks)) then return end
  local flags = reaper.ImGui_TableFlags_Borders() | reaper.ImGui_TableFlags_RowBg()
              | reaper.ImGui_TableFlags_Resizable()
  local has_comp = false
  for _, t in ipairs(d.tracks) do if (t.kv.COMPOSER or "") ~= "" then has_comp = true end end
  if has_comp then
    if reaper.ImGui_SmallButton(ctx, "Alle Komponisten entfernen") then
      say(lib.remove_composers() .. " Komponisten-Einträge entfernt.")
    end
    if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Entfernt COMPOSER/SONGWRITER aus allen Trackmarkern (ein Undo-Schritt).") end
  end
  local COLS = {
    { "Nr", "fixed", W_nr = true },
    { "", "fixed", tip = "Cursor zum Marker (stoppt) / ab Marker abspielen / mit Pre-Roll abspielen" },
    { "Titel", "stretch", 4 },
    { "Artist", "stretch", 2.2, tip = "Grau = automatisch aus dem Album-Artist. Eigener Eintrag hat Vorrang, leeren = wieder automatisch." },
    { "ISRC", "fixed", tip = "Grau = automatisch fortlaufend ab der ersten eingetragenen ISRC. Eigener Eintrag hat Vorrang, leeren = wieder automatisch." },
  }
  if has_comp then
    COLS[#COLS + 1] = { "Komponist", "stretch", 2, tip = "CD-Text COMPOSER pro Track. Leeren = entfernen." }
  end
  for _, c in ipairs({
    { "Pause ab", "fixed", tip = "Beginn der Pause - verschiebt nur den Marker. mm:ss:ff, mm:ss oder Sekunden, +/- relativ. Leer = Pause entfernen." },
    { "Start", "fixed", tip = "Trackstart (Index 1) - verschiebt nur den Marker. mm:ss:ff, mm:ss oder Sekunden, +/- relativ." },
    { "Pregap s", "fixed", tip = "Pausenlänge in Sekunden - verschiebt alles ab diesem Track (Audio, Marker, Automation)." },
    { "Länge", "fixed", tip = "Bis zur nächsten Pause bzw. bis zum CD-Ende." },
    { "Status", "stretch", 1.6 },
  }) do COLS[#COLS + 1] = c end

  if not reaper.ImGui_BeginTable(ctx, has_comp and "tracks_v2c" or "tracks_v2", #COLS, flags) then return end
  local fixed = reaper.ImGui_TableColumnFlags_WidthFixed()
  local stretch = reaper.ImGui_TableColumnFlags_WidthStretch()
  local W = col_widths()
  local FIXW = { Nr = W.nr, [""] = W.transport, ISRC = W.isrc, ["Pause ab"] = W.time, Start = W.time,
                 ["Pregap s"] = W.pregap, ["Länge"] = W.time }
  for _, c in ipairs(COLS) do
    if c[2] == "fixed" then reaper.ImGui_TableSetupColumn(ctx, c[1], fixed, FIXW[c[1]])
    else reaper.ImGui_TableSetupColumn(ctx, c[1], stretch, c[3]) end
  end
  reaper.ImGui_TableNextRow(ctx, reaper.ImGui_TableRowFlags_Headers())
  for ci, c in ipairs(COLS) do
    reaper.ImGui_TableSetColumnIndex(ctx, ci - 1)
    reaper.ImGui_TableHeader(ctx, c[1] .. "##h" .. ci)
    if c.tip and reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, c.tip) end
  end
  local pos_now = (reaper.GetPlayState() & 1) == 1 and reaper.GetPlayPosition() or reaper.GetCursorPosition()
  local cur_track = current_track(d, pos_now)

  local man_isrc, man_perf = lib.manual("isrc"), lib.manual("perf")

  for i, t in ipairs(d.tracks) do
    reaper.ImGui_PushID(ctx, "t" .. t.idx)
    reaper.ImGui_TableNextRow(ctx)
    if i == cur_track then
      reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_RowBg1(), rgba(242, 140, 40, 38))
    end

    reaper.ImGui_TableNextColumn(ctx)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    if i == cur_track then color_text(ORANGE_P, string.format("%2d", i))
    else reaper.ImGui_Text(ctx, string.format("%2d", i)) end

    reaper.ImGui_TableNextColumn(ctx)
    transport_buttons(t.idx, t.pos)

    reaper.ImGui_TableNextColumn(ctx)
    local out = input_text("title" .. t.idx, "##title", t.title, -1)
    if out ~= nil then
      t.title = out
      lib.undo_block("tonartstudio DDP: Tracktitel", function() lib.write(t) end)
    end

    reaper.ImGui_TableNextColumn(ctx)
    out = input_text("perf" .. t.idx, "##perf", t.kv.PERFORMER or "", -1, not man_perf[t.idx])
    if out ~= nil then set_track_field(t, "perf", "PERFORMER", out, "tonartstudio DDP: Artist") end

    reaper.ImGui_TableNextColumn(ctx)
    out = input_text("isrc" .. t.idx, "##isrc", fmt_isrc(t.kv.ISRC or ""), -1, not man_isrc[t.idx])
    if out ~= nil then set_track_field(t, "isrc", "ISRC", lib.norm_isrc(out), "tonartstudio DDP: ISRC") end

    if has_comp then
      reaper.ImGui_TableNextColumn(ctx)
      out = input_text("comp" .. t.idx, "##comp", t.kv.COMPOSER or "", -1)
      if out ~= nil then
        lib.undo_block("tonartstudio DDP: Komponist", function()
          lib.set_kv(t, "COMPOSER", out)
          lib.write(t)
        end)
      end
    end

    local fixed_lead = (i == 1 and lib.lead_ok(d))

    reaper.ImGui_TableNextColumn(ctx)
    if fixed_lead then
      reaper.ImGui_AlignTextToFramePadding(ctx)
      color_text(GREY, lib.fmt_cd(0))
    else
      out = input_text("pause" .. t.idx, "##pause", t.pause and lib.fmt_cd(t.pause.pos) or "", -1)
      if out ~= nil then set_pause(d, i, out) end
    end

    reaper.ImGui_TableNextColumn(ctx)
    if fixed_lead then
      reaper.ImGui_AlignTextToFramePadding(ctx)
      color_text(GREY, lib.fmt_cd(t.pos))
    else
      out = input_text("start" .. t.idx, "##start", lib.fmt_cd(t.pos), -1)
      if out ~= nil then set_start(d, i, out) end
    end

    reaper.ImGui_TableNextColumn(ctx)
    if i == 1 then
      reaper.ImGui_AlignTextToFramePadding(ctx)
      color_text(GREY, string.format("%.2f fest", lib.FIRST_START))
    else
      local pv = input_num("pre" .. t.idx, "##pre", t.pregap, -1)
      if pv ~= nil then apply_pregap(t, i, pv) end
    end

    reaper.ImGui_TableNextColumn(ctx)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    reaper.ImGui_Text(ctx, t.len and lib.fmt_cd(t.len) or "-")

    reaper.ImGui_TableNextColumn(ctx)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    if #t.warn == 0 then status_line(GREEN, "OK")
    else for _, w in ipairs(t.warn) do status_line(sev_color(w[2]), w[1]) end end

    reaper.ImGui_PopID(ctx)
  end
  reaper.ImGui_EndTable(ctx)

  if #d.tracks > 0 then
    reaper.ImGui_Spacing(ctx)
    local endpos, has_end = lib.cd_end(d)
    local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
    local fh2 = reaper.ImGui_GetFrameHeight(ctx)
    ic_endflag(DL(), x + 3 * SC, y + fh2 / 2, 6 * SC, has_end and rgba(C_END[1] + 40, C_END[2] + 40, C_END[3] + 40) or GREY)
    reaper.ImGui_Dummy(ctx, 16 * SC, fh2)
    reaper.ImGui_SameLine(ctx)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    reaper.ImGui_Text(ctx, "CD-Ende")
    reaper.ImGui_SameLine(ctx)
    local out = input_text("cdend", "##cdend", has_end and lib.fmt_cd(endpos) or "", 90 * SC)
    if out ~= nil then
      if out:gsub("%s", "") == "" then
        lib.delete_end(); say("CD-Ende entfernt.")
      else
        local np = lib.parse_time(out, endpos)
        if not np then say("Zeit nicht lesbar. Format mm:ss:ff, mm:ss oder Sekunden, +/- relativ.", RED)
        else
          local ok, msg = lib.set_end(np)
          say(ok and "CD-Ende gesetzt." or msg, not ok and RED or nil)
        end
      end
    end
    reaper.ImGui_SameLine(ctx)
    transport_buttons("end", endpos)
    reaper.ImGui_SameLine(ctx, 0, 20 * SC)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    if not has_end then color_text(GREY, "(kein Marker: Ende letztes Item)") reaper.ImGui_SameLine(ctx) end
    color_text(GREY, "Gesamtlänge")
    reaper.ImGui_SameLine(ctx)
    reaper.ImGui_Text(ctx, lib.fmt_cd(endpos - d.tracks[1].pos))
    if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Spielzeit ab Track 1 (wie am CD-Player), ohne die 2 s Vorlauf") end
  else
    color_text(GREY, "Noch keine Tracks. Der erste Trackmarker wird automatisch bei " .. lib.fmt_cd(lib.FIRST_START) .. " gesetzt.")
  end
end

-- Hinweise unten, mit passenden Korrektur-Buttons nur bei Bedarf
local function draw_problems(d, global)
  local off_grid, lead_bad, typo = false, (#d.tracks > 0 and not lib.lead_ok(d)), false
  for _, m in ipairs(lib.enum_all()) do
    if not m.isrgn and lib.is_ours(m.name) and not lib.on_grid(m.pos) then off_grid = true end
  end
  local function has_err_text(list)
    for _, w in ipairs(list) do if w[2] == "err" and w[1]:find("CD%-Text kann nicht") then return true end end
  end
  if has_err_text(global) then typo = true end
  for _, t in ipairs(d.tracks) do if has_err_text(t.warn) then typo = true end end
  local p1 = d.tracks[1] and d.tracks[1].pause
  if #d.tracks > 0 and (p1 == nil or p1.pos > 0.5 / lib.FPS) then lead_bad = true end
  local no_end = (#d.tracks > 0 and not d.cdend)

  if #global == 0 and not (off_grid or lead_bad or typo or no_end) then
    if #d.tracks > 0 then
      reaper.ImGui_Spacing(ctx)
      status_line(GREEN, "Keine Probleme gefunden.")
    end
    return
  end
  if not section("Hinweise") then return end
  for _, g in ipairs(global) do status_line(sev_color(g[2]), g[1]) end
  reaper.ImGui_Spacing(ctx)
  local first = true
  local function btn(label)
    if not first then reaper.ImGui_SameLine(ctx) end
    first = false
    return reaper.ImGui_Button(ctx, label)
  end
  if lead_bad and btn("Vorlauf auf " .. lib.fmt_cd(lib.FIRST_START) .. " korrigieren") then
    local ok, msg = lib.fix_lead()
    say(ok and "Vorlauf korrigiert." or msg, not ok and RED or nil)
  end
  if off_grid and btn("Alle Marker auf CD-Frames runden") then say(lib.snap_all() .. " Marker korrigiert.") end
  if no_end and btn("CD-Ende ans Ende des letzten Items") then
    local ok, msg = lib.set_end(lib.max_item_end())
    say(ok and "CD-Ende gesetzt." or msg, not ok and RED or nil)
  end
  if typo and btn("Typografische Zeichen ersetzen") then
    say(lib.fix_typo_all() .. " Feld(er) bereinigt.")
  end
end

----------------------------------------------------------------------
-- Labelcopy-Import (eigenes Fenster)
----------------------------------------------------------------------
IM = {
  open = false, text = "", status = "", status_col = nil,
  running = false, started = 0, result = nil,
  choice = { title = true, artist = true, isrc = true, composer = true, album = true },
  claude = nil, searched = false,
  custom = reaper.GetExtState(EXT, "claude_path"),
}

ic_doc = function(dl, x, cy, s, col)      -- Dokument mit Zeilen
  local w, h = s * 1.3, s * 1.7
  reaper.ImGui_DrawList_AddRect(dl, x - 1, cy - h / 2, x - 1 + w, cy + h / 2, col, 1.5 * SC, 0, 1.5 * SC)
  for k = 1, 3 do
    local yy = cy - h / 2 + h * k / 4
    reaper.ImGui_DrawList_AddLine(dl, x + 2 * SC, yy, x - 1 + w - 3 * SC, yy, col, 1.2 * SC)
  end
end

local function im_status(msg, col) IM.status, IM.status_col = msg, col end

local function im_find_claude()
  IM.claude = imp.find_claude(IM.custom)
  IM.searched = true
end

local function im_start()
  if IM.text:gsub("%s", "") == "" then im_status("Erst eine Labelcopy einfügen.", RED) return end
  if not IM.claude then im_status("Claude Code nicht gefunden - nutze den Weg über den Chat.", RED) return end
  local ok, msg = imp.start(IM.claude, IM.text)
  if not ok then im_status(msg, RED) return end
  IM.running, IM.started, IM.result = true, reaper.time_precise(), nil
  im_status("Claude analysiert die Labelcopy ...", TEXT)
end

local function im_poll()
  if not IM.running then return end
  local st, res = imp.poll()
  if st == "running" then
    if reaper.time_precise() - IM.started > imp.TIMEOUT then
      IM.running = false
      im_status("Keine Antwort nach " .. imp.TIMEOUT .. " s - abgebrochen.", RED)
    end
    return
  end
  IM.running = false
  if st == "done" then
    IM.result = res
    im_status(string.format("Analyse fertig: %d Tracks erkannt.", #res.tracks), GREEN)
  else
    im_status(res, RED)
  end
end

local function im_take_answer(text)
  local raw, e = imp.extract_json(text or "")
  if not raw then im_status("Antwort nicht lesbar: " .. tostring(e), RED) return end
  local ok, res = pcall(imp.normalize, raw)
  if not ok then im_status("Antwort nicht lesbar: " .. tostring(res), RED) return end
  IM.result = res
  im_status(string.format("Antwort übernommen: %d Tracks erkannt.", #res.tracks), GREEN)
end

local function im_draw_result(d)
  local r = IM.result
  local L = imp.track_lengths(d)
  reaper.ImGui_Separator(ctx)

  for _, n in ipairs(r.notes) do status_line(ORANGE, n) end
  if #r.tracks ~= #d.tracks then
    status_line(RED, string.format("Labelcopy: %d Tracks, Projekt: %d Trackmarker - übernommen werden nur die ersten %d.",
      #r.tracks, #d.tracks, math.min(#r.tracks, #d.tracks)))
  end

  -- Album
  local ch
  ch, IM.choice.album = reaper.ImGui_Checkbox(ctx, "Albumdaten übernehmen", IM.choice.album)
  if reaper.ImGui_BeginTable(ctx, "im_album", 4, 0) then
    local fixed = reaper.ImGui_TableColumnFlags_WidthFixed()
    local stretch = reaper.ImGui_TableColumnFlags_WidthStretch()
    reaper.ImGui_TableSetupColumn(ctx, "a", fixed, 90 * SC)
    reaper.ImGui_TableSetupColumn(ctx, "b", stretch, 1)
    reaper.ImGui_TableSetupColumn(ctx, "c", fixed, 90 * SC)
    reaper.ImGui_TableSetupColumn(ctx, "e", stretch, 1)
    reaper.ImGui_TableNextRow(ctx)
    reaper.ImGui_TableNextColumn(ctx); color_text(GREY, "Album-Titel")
    reaper.ImGui_TableNextColumn(ctx); reaper.ImGui_Text(ctx, r.album.title or "-")
    reaper.ImGui_TableNextColumn(ctx); color_text(GREY, "Album-Artist")
    reaper.ImGui_TableNextColumn(ctx); reaper.ImGui_Text(ctx, r.album.artist or "-")
    reaper.ImGui_TableNextRow(ctx)
    reaper.ImGui_TableNextColumn(ctx); reaper.ImGui_AlignTextToFramePadding(ctx); color_text(GREY, "EAN")
    reaper.ImGui_TableNextColumn(ctx)
    if #r.eans == 0 then
      reaper.ImGui_Text(ctx, "-")
    else
      local function lab(e) return e.value .. "  (" .. e.kind .. (e.ok and "" or ", Prüfziffer falsch") .. ")" end
      reaper.ImGui_SetNextItemWidth(ctx, -1)
      if reaper.ImGui_BeginCombo(ctx, "##ean", r.eans[r.ean_idx] and lab(r.eans[r.ean_idx]) or "-") then
        for i, e in ipairs(r.eans) do
          if reaper.ImGui_Selectable(ctx, lab(e) .. "##e" .. i, i == r.ean_idx) then r.ean_idx = i end
        end
        reaper.ImGui_EndCombo(ctx)
      end
    end
    reaper.ImGui_TableNextColumn(ctx); color_text(GREY, "Genre")
    reaper.ImGui_TableNextColumn(ctx); reaper.ImGui_Text(ctx, r.album.genre or "- (bleibt wie es ist)")
    reaper.ImGui_EndTable(ctx)
  end

  -- Felder
  reaper.ImGui_Spacing(ctx)
  color_text(GREY, "Übernehmen:")
  reaper.ImGui_SameLine(ctx)
  ch, IM.choice.title = reaper.ImGui_Checkbox(ctx, "Titel", IM.choice.title)
  reaper.ImGui_SameLine(ctx)
  ch, IM.choice.artist = reaper.ImGui_Checkbox(ctx, "Artist", IM.choice.artist)
  reaper.ImGui_SameLine(ctx)
  ch, IM.choice.isrc = reaper.ImGui_Checkbox(ctx, "ISRC", IM.choice.isrc)
  reaper.ImGui_SameLine(ctx)
  ch, IM.choice.composer = reaper.ImGui_Checkbox(ctx, "Komponisten", IM.choice.composer)

  local flags = reaper.ImGui_TableFlags_Borders() | reaper.ImGui_TableFlags_RowBg() | reaper.ImGui_TableFlags_Resizable()
  if reaper.ImGui_BeginTable(ctx, "im_tracks", 8, flags) then
    local fixed = reaper.ImGui_TableColumnFlags_WidthFixed()
    local stretch = reaper.ImGui_TableColumnFlags_WidthStretch()
    reaper.ImGui_TableSetupColumn(ctx, "Nr", fixed, 30 * SC)
    reaper.ImGui_TableSetupColumn(ctx, "Titel bisher", stretch, 2)
    reaper.ImGui_TableSetupColumn(ctx, "Titel neu", stretch, 3)
    reaper.ImGui_TableSetupColumn(ctx, "Artist", stretch, 2)
    reaper.ImGui_TableSetupColumn(ctx, "ISRC", fixed, 140 * SC)
    reaper.ImGui_TableSetupColumn(ctx, "Komponist", stretch, 2)
    reaper.ImGui_TableSetupColumn(ctx, "Dauer LC", fixed, 75 * SC)
    reaper.ImGui_TableSetupColumn(ctx, "Projekt", fixed, 75 * SC)
    reaper.ImGui_TableHeadersRow(ctx)
    for i, lc in ipairs(r.tracks) do
      local t = d.tracks[i]
      reaper.ImGui_PushID(ctx, "im" .. i)
      reaper.ImGui_TableNextRow(ctx)
      reaper.ImGui_TableNextColumn(ctx); reaper.ImGui_AlignTextToFramePadding(ctx)
      if t then reaper.ImGui_Text(ctx, tostring(i)) else color_text(RED, tostring(i)) end
      reaper.ImGui_TableNextColumn(ctx); color_text(GREY, t and t.title or "(kein Marker)")
      reaper.ImGui_TableNextColumn(ctx)
      if lc.suggestion then
        local c2
        c2, lc.use_sugg = reaper.ImGui_Checkbox(ctx, "##sg", lc.use_sugg)
        if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Korrekturvorschlag verwenden\nOriginal: " .. lc.title) end
        reaper.ImGui_SameLine(ctx)
        if lc.use_sugg then color_text(ORANGE, lc.suggestion) else reaper.ImGui_Text(ctx, lc.title) end
      else
        reaper.ImGui_Text(ctx, lc.title)
      end
      reaper.ImGui_TableNextColumn(ctx); reaper.ImGui_Text(ctx, lc.artist or "-")
      reaper.ImGui_TableNextColumn(ctx)
      if lc.isrc then
        if lc.isrc_ok then reaper.ImGui_Text(ctx, fmt_isrc(lc.isrc)) else color_text(RED, lc.isrc .. " ?") end
      else reaper.ImGui_Text(ctx, "-") end
      reaper.ImGui_TableNextColumn(ctx); reaper.ImGui_Text(ctx, lc.composer or "-")
      local ds = imp.duration_s(lc.duration)
      reaper.ImGui_TableNextColumn(ctx); reaper.ImGui_Text(ctx, lc.duration or "-")
      reaper.ImGui_TableNextColumn(ctx)
      if t and L[i] then
        local txt = lib.fmt_cd(L[i])
        if ds then
          local diff = math.abs(ds - L[i])
          if diff > 5 then color_text(RED, txt)
          elseif diff > 2 then color_text(ORANGE, txt)
          else color_text(GREEN, txt) end
          if reaper.ImGui_IsItemHovered(ctx) then
            reaper.ImGui_SetTooltip(ctx, string.format("Abweichung zur Labelcopy: %.1f s", ds - L[i]))
          end
        else
          reaper.ImGui_Text(ctx, txt)
        end
      else
        reaper.ImGui_Text(ctx, "-")
      end
      reaper.ImGui_PopID(ctx)
    end
    reaper.ImGui_EndTable(ctx)
  end
  color_text(GREY, "Projekt-Länge: grün = passt zur Labelcopy, orange = > 2 s, rot = > 5 s Abweichung.")

  reaper.ImGui_Spacing(ctx)
  if icon_text_button("im_apply", "Übernehmen", ic_play, C_DDP) then
    local n = imp.apply(r, { title = IM.choice.title, artist = IM.choice.artist, isrc = IM.choice.isrc,
      composer = IM.choice.composer, album = IM.choice.album, ean_idx = r.ean_idx })
    say(n .. " Tracks aus der Labelcopy übernommen (ein Undo-Schritt).", GREEN)
    IM.open = false
  end
end

local function draw_import(d)
  if not IM.open then return end
  if not IM.searched then im_find_claude() end
  im_poll()
  reaper.ImGui_SetNextWindowSize(ctx, 1000 * SC, 720 * SC, reaper.ImGui_Cond_FirstUseEver())
  local visible, open = reaper.ImGui_Begin(ctx, "Labelcopy importieren", true)
  if not open then IM.open = false end
  if not visible then return end
  local ok, err = pcall(function()
    -- 1. Text
    reaper.ImGui_AlignTextToFramePadding(ctx)
    reaper.ImGui_Text(ctx, "1. Labelcopy einfügen")
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_SmallButton(ctx, "Aus Zwischenablage") then
      IM.text = reaper.ImGui_GetClipboardText(ctx) or ""
      IM.result = nil
    end
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_SmallButton(ctx, "Leeren") then IM.text = ""; IM.result = nil end
    local ch, nt = reaper.ImGui_InputTextMultiline(ctx, "##lc", IM.text, -1, 150 * SC)
    if ch then IM.text = nt end

    -- 2. Analyse
    reaper.ImGui_Spacing(ctx)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    reaper.ImGui_Text(ctx, "2. Analysieren")
    reaper.ImGui_SameLine(ctx)
    if IM.claude then
      if IM.running then
        local el = reaper.time_precise() - IM.started
        color_text(ORANGE_P, string.format("Claude analysiert ... %d s", math.floor(el)))
      elseif icon_text_button("im_run", "Mit Claude Code analysieren", ic_play, C_PAUSE) then
        im_start()
      end
      if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Nutzt Claude Code (claude -p) mit deinem Claude-Abo.\n" .. IM.claude) end
    else
      color_text(GREY, "Claude Code nicht gefunden.")
    end
    reaper.ImGui_SameLine(ctx, 0, 20 * SC)
    if reaper.ImGui_Button(ctx, "Prompt für den Claude-Chat kopieren") then
      if IM.text:gsub("%s", "") == "" then im_status("Erst eine Labelcopy einfügen.", RED)
      else
        reaper.ImGui_SetClipboardText(ctx, imp.full_prompt(IM.text))
        im_status("Prompt kopiert - in Claude einfügen, Antwort kopieren und dann 'Antwort einfügen' klicken.", TEXT)
      end
    end
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Button(ctx, "Antwort einfügen") then
      im_take_answer(reaper.ImGui_GetClipboardText(ctx) or "")
    end
    if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Liest die JSON-Antwort aus dem Claude-Chat aus der Zwischenablage.") end

    -- Pfad zu claude (nur bei Bedarf)
    if not IM.claude then
      reaper.ImGui_AlignTextToFramePadding(ctx)
      color_text(GREY, "Pfad zu claude (optional):")
      reaper.ImGui_SameLine(ctx)
      local out = input_text("im_custom", "##im_custom", IM.custom or "", 360 * SC)
      if out ~= nil then
        IM.custom = out
        reaper.SetExtState(EXT, "claude_path", out, true)
        im_find_claude()
      end
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_SmallButton(ctx, "Erneut suchen") then im_find_claude() end
    end

    if IM.status ~= "" then status_line(IM.status_col or TEXT, IM.status) end

    -- 3. Vorschau
    if IM.result then
      reaper.ImGui_Spacing(ctx)
      reaper.ImGui_Text(ctx, "3. Prüfen und übernehmen")
      im_draw_result(d)
    end
  end)
  reaper.ImGui_End(ctx)
  if not ok then error(err, 0) end
end

----------------------------------------------------------------------
-- Hauptschleife
----------------------------------------------------------------------
local function loop()
  -- beim Oeffnen und bei Projektwechsel einmal automatisch ausfuellen
  local p = reaper.EnumProjects(-1)
  if p ~= proj then
    proj = p
    if lib.sync(true) > 0 then
      lib.undo_block("tonartstudio DDP: automatisch ausfüllen", function() lib.sync() end)
    end
  end

  if auto_snap and reaper.JS_Mouse_GetState and (reaper.JS_Mouse_GetState(1) & 1) == 0 then
    local n = lib.snap_all()
    if n > 0 then say(n .. " Marker auf CD-Frame gerundet.") end
  end

  local d = lib.read()
  local global = validate(d)

  local pushed_font = push_font()
  local nc, nv = push_theme()
  if not sized then
    local w, h = ideal_window_size(#d.tracks)
    reaper.ImGui_SetNextWindowSize(ctx, w, h, reaper.ImGui_Cond_Always())
    sized = true
  end
  local visible, open = reaper.ImGui_Begin(ctx, "tonartstudio DDP Editor", true)
  local ok, err = true, nil
  if visible then
    ok, err = pcall(function()
      draw_header(d, global)
      draw_album(d)
      draw_table(d)
      draw_player(d)
      draw_problems(d, global)
      if status ~= "" and reaper.time_precise() - status_t < 8 then
        reaper.ImGui_Spacing(ctx)
        reaper.ImGui_Separator(ctx)
        color_text(status_col or TEXT, status)
      end
    end)
    reaper.ImGui_End(ctx)
  end
  if ok then ok, err = pcall(draw_import, d) end
  reaper.ImGui_PopStyleVar(ctx, nv)
  reaper.ImGui_PopStyleColor(ctx, nc)
  if pushed_font then reaper.ImGui_PopFont(ctx) end
  if not ok then
    -- Fehler sauber melden (Fenster ist bereits geschlossen), damit die Ursache sichtbar bleibt
    error(err, 0)
  end
  if open then reaper.defer(loop) end
end

loop()
