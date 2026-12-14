-- @noindex
-- tonartstudio_DDP_Editor.lua
-- Listeneditor fuer Track-/Pausenmarker und DDP-Metadaten (ReaImGui).
-- Benoetigt: ReaImGui. Fuer das automatische CD-Frame-Raster zusaetzlich js_ReaScriptAPI.

local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
local lib = dofile(dir .. "tonartstudio_DDP_lib.lua")
local imp = dofile(dir .. "tonartstudio_DDP_import.lua")
imp.init(lib)
local mix = dofile(dir .. "tonartstudio_DDP_mix.lua")
mix.init(lib)
local chk = dofile(dir .. "tonartstudio_DDP_check.lua")
chk.init(lib, imp.decode, dir)
local pq = dofile(dir .. "tonartstudio_DDP_pq.lua")
pq.init(lib)
local ex = dofile(dir .. "tonartstudio_DDP_export.lua")
ex.init(lib, pq, dir)

if not reaper.ImGui_CreateContext then
  reaper.ShowMessageBox("ReaImGui fehlt (ReaPack: ReaImGui installieren).", "tonartstudio DDP", 0)
  return
end

-- Erneuter Aufruf (Menü, Toolbar, Shortcut) schließt den Editor wieder, statt dass REAPER
-- nachfragt, ob eine zweite Instanz starten soll. Toolbar-Button/Menüpunkt zeigen den Zustand.
do
  local _, _, sec, cmd = reaper.get_action_context()
  if reaper.set_action_options then reaper.set_action_options(1 | 4) end -- 1 = bei erneutem Start beenden, 4 = Toggle an
  if sec and cmd and cmd > 0 then
    reaper.SetToggleCommandState(sec, cmd, 1)
    reaper.RefreshToolbar2(sec, cmd)
  end
  reaper.atexit(function()
    if reaper.set_action_options then reaper.set_action_options(8) end -- Toggle aus
    if sec and cmd and cmd > 0 then
      reaper.SetToggleCommandState(sec, cmd, 0)
      reaper.RefreshToolbar2(sec, cmd)
    end
  end)
end

-- Schriftgroesse der Oberflaeche. Groesser = alles groesser (Standard von ImGui: 13).
local UI_FONT_SIZE = 14

local ctx = reaper.ImGui_CreateContext("tonartstudio DDP Editor")
local EXT = "TonartDDP"
local IM, ic_doc   -- Labelcopy-Import (weiter unten definiert)
local AM           -- Auto CD-Marker (weiter unten definiert)
local AC           -- Audio-Pruefung (weiter unten definiert)
local EX           -- Export-Fenster (weiter unten definiert)
local mix_names    -- weiter unten definiert
local import_mixes -- weiter unten definiert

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
    gadd(string.format("Projekt läuft mit %d Hz - der Export wandelt mit SoX auf 44,1 kHz / 16 Bit (rate -v -s, TPDF-Dither).", math.floor(sr + 0.5)), "info")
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

-- Prüft, rundet, setzt den Albummarker vor CD-Ende und öffnet das Export-Fenster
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
      .. "\n\nTrotzdem exportieren?", "tonartstudio DDP", 4)
    if r ~= 6 then return end
  end
  lib.snap_all()
  local dd = lib.read()
  local endpos = lib.cd_end(dd)
  -- Albummarker muss innerhalb des exportierten Bereichs liegen
  if dd.album and dd.album.pos > endpos - 0.5 / lib.FPS then
    lib.undo_block("tonartstudio DDP: Albummarker vor CD-Ende", function()
      reaper.SetProjectMarker3(0, dd.album.idx, false, endpos - 1 / lib.FPS, 0, lib.build(dd.album), dd.album.color)
    end)
  end
  EX.open = true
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
  reaper.ImGui_SameLine(ctx)
  if icon_text_button("auto", "Auto-Marker", ic_flag, { 200, 120, 40 }) then AM.open = true end
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Track-/Pausenmarker und CD-Ende automatisch aus den Items erzeugen (wie Auto CD-Marker in Samplitude)") end
  reaper.ImGui_SameLine(ctx, 0, 20 * SC)
  if icon_text_button("import", "Labelcopy", ic_doc, { 84, 98, 124 }) then IM.open = true end
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Metadaten aus einer eingefügten Labelcopy übernehmen") end
  reaper.ImGui_SameLine(ctx)
  if icon_text_button("check", "Audio prüfen", ic_pre, { 196, 150, 30 }) then AC.open = true end
  if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Mixe auf Spur 1 auf Knackser, Dropouts, digitale Stille, Clipping und harte Schnitte prüfen") end

  local label = "Exportieren"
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
  local nover = ex.count_over_markers()
  local nchk = #chk.list() - nover
  if nchk > 0 or nover > 0 then global = { table.unpack(global) } end
  if nchk > 0 then
    table.insert(global, 1, { string.format("%d offene Prüfmarker aus der Audio-Prüfung (Fenster „Audio prüfen“).", nchk), "warn" })
  end
  if nover > 0 then
    table.insert(global, 1, { string.format("%d Over-Marker vom letzten Export (Intersample-Overs nach SRC, rot) - anhören und dann löschen.", nover), "warn" })
  end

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
  if nover > 0 and btn("Alle Over-Marker löschen") then
    say(ex.clear_over_markers() .. " Over-Marker gelöscht.")
  end
end

----------------------------------------------------------------------
-- Labelcopy-Import (eigenes Fenster)
----------------------------------------------------------------------
IM = {
  mix_gap = tonumber(reaper.GetExtState(EXT, "mix_gap")) or 2,
  part_on = reaper.GetExtState(EXT, "part_on") ~= "0",
  part_gap = tonumber(reaper.GetExtState(EXT, "part_gap")) or 30,
  job = nil,
  mix_on = true, mix_files = nil, mix_dir_loaded = nil, mixres = nil, mixkey = nil, nolc = nil,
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

local function mix_dir()
  local _, v = reaper.GetProjExtState(0, EXT, "mixdir")
  return v
end

-- Dateien des Mix-Ordners (neu lesen, wenn sich der Ordner geaendert hat)
local function mix_files()
  local dirp = mix_dir()
  if dirp == "" then IM.mix_files = nil; IM.mix_dir_loaded = nil; return nil end
  if IM.mix_dir_loaded ~= dirp or not IM.mix_files then
    IM.mix_files = mix.list(dirp)
    IM.mix_dir_loaded = dirp
    IM.mixres, IM.mixkey, IM.nolc = nil, nil, nil
  end
  return IM.mix_files
end

mix_names = function()
  local f = mix_files()
  if not f then return nil end
  local n = {}
  for _, x in ipairs(f) do n[#n + 1] = x.file end
  return n
end

local function choose_mix_dir()
  local start = mix_dir()
  if start == "" then
    local _, projfn = reaper.EnumProjects(-1)
    start = (projfn or ""):match("^(.*)[/\\]") or ""
  end
  if not reaper.JS_Dialog_BrowseForFolder then im_status("js_ReaScriptAPI fehlt für die Ordnerauswahl.", RED) return end
  local rv, folder = reaper.JS_Dialog_BrowseForFolder("Mix-Ordner wählen", start)
  if rv == 1 and folder and folder ~= "" then
    reaper.SetProjExtState(0, EXT, "mixdir", folder)
    IM.mix_files = nil
    mix_files()
  end
end

local function im_start()
  if IM.text:gsub("%s", "") == "" then im_status("Erst eine Labelcopy einfügen.", RED) return end
  if not IM.claude then im_status("Claude Code nicht gefunden - nutze den Weg über den Chat.", RED) return end
  local ok, msg = imp.start(IM.claude, IM.text, mix_names())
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

-- Mixe auf Spur 1 legen, Auto CD-Marker erzeugen, optional danach (z. B. Labelcopy) - ein Undo-Schritt
-- Liefert true | false, meldung | false (abgebrochen)
import_mixes = function(paths, names, after, extras)
  local tr = mix.target_track()
  local clear = false
  local n = mix.count_items(tr)
  if n > 0 then
    local rr = reaper.ShowMessageBox(string.format("Auf Spur 1 liegen bereits %d Items.\n\nSollen sie gelöscht und durch die Mixe ersetzt werden?", n),
      "tonartstudio DDP: Mixe importieren", 4)
    if rr ~= 6 then return false end
    clear = true
  end
  local ao = lib.auto_settings()
  ao.keep_meta, ao.names, ao.align = false, true, true
  local job = { steps = {}, i = 0, pos = lib.FIRST_START + ao.pre, count = #paths }
  local function step(label, fn) job.steps[#job.steps + 1] = { label = label, fn = fn } end
  if clear then step("Spur 1 leeren", function() mix.place({}, 0, 0, true) end) end
  for k, p in ipairs(paths) do
    step(string.format("Mix %d/%d: %s", k, #paths, p:gsub("^.*[/\\]", "")), function()
      local placed, nextpos = mix.place({ p }, job.pos, IM.mix_gap, false, { names[k] })
      if not placed then error(nextpos, 0) end
      job.pos = nextpos
    end)
  end
  step("Trackmarker erzeugen", function()
    reaper.SelectAllMediaItems(0, false)
    local info, e = lib.auto_markers(ao)
    if not info then error(e, 0) end
  end)
  if extras and next(extras) then
    step("Trackmarker in Mixen mit mehreren Titeln", function() mix.add_part_markers(extras, IM.part_gap) end)
  end
  if after then step("Labelcopy übernehmen", after) end
  step("Waveforms erzeugen", function() reaper.Main_OnCommand(40047, 0) end)
  lib.batch = true
  IM.job = job
  return true
end

-- Ein Schritt pro Bildschirm-Update; am Ende ein gemeinsamer Undo-Punkt
local function job_tick()
  local job = IM.job
  if not job then return end
  job.i = job.i + 1
  local st = job.steps[job.i]
  if not st then
    lib.batch = false
    reaper.Undo_OnStateChange("tonartstudio DDP: Mixe importieren")
    reaper.UpdateArrange()
    IM.job = nil
    say(string.format("%d Mixe angelegt und Marker erzeugt (ein Undo-Schritt).", job.count), GREEN)
    IM.open = false
    return
  end
  job.label = st.label
  local ok, e = pcall(st.fn)
  if not ok then
    lib.batch = false
    reaper.Undo_OnStateChange("tonartstudio DDP: Mixe importieren (abgebrochen)")
    reaper.UpdateArrange()
    IM.job = nil
    im_status("Abgebrochen bei '" .. st.label .. "': " .. tostring(e) .. " - mit Undo rückgängig machen.", RED)
  end
end
IM.tick = job_tick

-- Zuordnung Labelcopy-Titel -> Mix-Dateien (gecacht)
local function mix_match(r)
  local files = mix_files()
  if not files or #files == 0 then return nil end
  local key = tostring(r) .. "|" .. tostring(IM.mix_dir_loaded)
  if IM.mixkey ~= key then
    local titles, cf = {}, {}
    for i, t in ipairs(r.tracks) do titles[i] = (t.use_sugg and t.suggestion) or t.title; cf[i] = t.file end
    IM.mixres = mix.match(titles, files, cf)
    IM.mixkey = key
  end
  return IM.mixres
end

local function mix_cell(i, m)
  local part = (not m.file) and IM.part_on and i > 1
  local label = m.file and m.file.file or (part and ("-> Teil des vorherigen Mixes (+" .. math.floor(IM.part_gap) .. " s)") or "(keine Datei)")
  local col = part and ORANGE or (not m.file and RED) or (m.source == "claude" or m.score >= 0.8) and GREEN or ORANGE
  reaper.ImGui_SetNextItemWidth(ctx, -1)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), col)
  local open = reaper.ImGui_BeginCombo(ctx, "##mixf" .. i, label)
  reaper.ImGui_PopStyleColor(ctx)
  if reaper.ImGui_IsItemHovered(ctx) and m.file then
    reaper.ImGui_SetTooltip(ctx, string.format("Zuordnung: %s, Treffer %d %%%s%s", m.source or "-", math.floor(m.score * 100 + 0.5),
      m.file.rev >= 0 and ("\nRevision/Version " .. m.file.rev) or "", m.file.date ~= "" and ("\nDatum " .. m.file.date) or ""))
  end
  if open then
    if reaper.ImGui_Selectable(ctx, (i > 1 and "Teil des vorherigen Mixes (kein eigener Mix)" or "(keine Datei)") .. "##none", m.file == nil) then
      m.file = nil
      if i > 1 and not IM.part_on then IM.part_on = true; reaper.SetExtState(EXT, "part_on", "1", true) end
    end
    for ci, f in ipairs(m.candidates) do
      if reaper.ImGui_Selectable(ctx, f.file .. "##c" .. ci, m.file == f) then m.file = f; m.source = "manuell"; m.score = 1 end
    end
    reaper.ImGui_EndCombo(ctx)
  end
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

  local mres = IM.mix_on and mix_match(r) or nil
  local flags = reaper.ImGui_TableFlags_Borders() | reaper.ImGui_TableFlags_RowBg() | reaper.ImGui_TableFlags_Resizable()
  if reaper.ImGui_BeginTable(ctx, mres and "im_tracks_mix" or "im_tracks", 8, flags) then
    local fixed = reaper.ImGui_TableColumnFlags_WidthFixed()
    local stretch = reaper.ImGui_TableColumnFlags_WidthStretch()
    reaper.ImGui_TableSetupColumn(ctx, "Nr", fixed, 30 * SC)
    if mres then reaper.ImGui_TableSetupColumn(ctx, "Mix-Datei", stretch, 3)
    else reaper.ImGui_TableSetupColumn(ctx, "Titel bisher", stretch, 2) end
    reaper.ImGui_TableSetupColumn(ctx, "Titel neu", stretch, 3)
    reaper.ImGui_TableSetupColumn(ctx, "Artist", stretch, 2)
    reaper.ImGui_TableSetupColumn(ctx, "ISRC", fixed, 140 * SC)
    reaper.ImGui_TableSetupColumn(ctx, "Komponist", stretch, 2)
    reaper.ImGui_TableSetupColumn(ctx, "Dauer LC", fixed, 75 * SC)
    reaper.ImGui_TableSetupColumn(ctx, mres and "Länge Mix" or "Projekt", fixed, 75 * SC)
    reaper.ImGui_TableHeadersRow(ctx)
    for i, lc in ipairs(r.tracks) do
      local t = d.tracks[i]
      reaper.ImGui_PushID(ctx, "im" .. i)
      reaper.ImGui_TableNextRow(ctx)
      reaper.ImGui_TableNextColumn(ctx); reaper.ImGui_AlignTextToFramePadding(ctx)
      if t then reaper.ImGui_Text(ctx, tostring(i)) else color_text(RED, tostring(i)) end
      reaper.ImGui_TableNextColumn(ctx)
      if mres then mix_cell(i, mres[i]) else color_text(GREY, t and t.title or "(kein Marker)") end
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
      if mres then
        local f = mres[i].file
        local ml = f and mix.file_length(f.path)
        if ml then
          local txt = lib.fmt_cd(ml)
          if ds and math.abs(ds - ml) > 15 then color_text(ORANGE, txt) else reaper.ImGui_Text(ctx, txt) end
          if ds and reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, string.format("Abweichung zur Labelcopy: %.1f s (Mix vs. Master, kleine Abweichungen sind normal)", ml - ds)) end
        else
          reaper.ImGui_Text(ctx, "-")
        end
      elseif t and L[i] then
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
  if mres then
    color_text(GREY, "Mix-Datei: grün = sicher (Claude oder > 80 % Treffer), orange = bitte prüfen / Teil des vorherigen Mixes, rot = keine Datei.")
  else
    color_text(GREY, "Projekt-Länge: grün = passt zur Labelcopy, orange = > 2 s, rot = > 5 s Abweichung.")
  end

  reaper.ImGui_Spacing(ctx)
  local choice = { title = IM.choice.title, artist = IM.choice.artist, isrc = IM.choice.isrc,
    composer = IM.choice.composer, album = IM.choice.album, ean_idx = r.ean_idx }
  if mres then
    if icon_text_button("im_apply_mix", "Mixe anlegen, Marker erzeugen, Labelcopy übernehmen", ic_play, C_DDP) then
      local paths, names, extras = {}, {}, {}
      for i, m in ipairs(mres) do
        local title = (r.tracks[i].use_sugg and r.tracks[i].suggestion) or r.tracks[i].title
        if m.file then
          paths[#paths + 1] = m.file.path
          names[#names + 1] = title
        elseif IM.part_on and #paths > 0 then
          extras[#paths] = (extras[#paths] or 0) + 1
        else
          im_status(i == 1 and "Titel 1 braucht eine Mix-Datei." or ("Titel " .. i .. " hat keine Mix-Datei - bitte zuordnen oder 'Teil des vorherigen Mixes' wählen."), RED)
          return
        end
      end
      local ok2, e2 = import_mixes(paths, names, function() imp.apply(r, choice) end, extras)
      if not ok2 and e2 then im_status(e2, RED) end
    end
  elseif icon_text_button("im_apply", "Übernehmen", ic_play, C_DDP) then
    local n = imp.apply(r, choice)
    say(n .. " Tracks aus der Labelcopy übernommen (ein Undo-Schritt).", GREEN)
    IM.open = false
  end
end

local function draw_import(d)
  if not IM.open then return end
  if not IM.searched then im_find_claude() end
  im_poll()
  reaper.ImGui_SetNextWindowSize(ctx, 1000 * SC, 720 * SC, reaper.ImGui_Cond_FirstUseEver())
  local visible, open = reaper.ImGui_Begin(ctx, "Labelcopy und Mixe importieren###lcimport", true)
  if not open and not IM.job then IM.open = false end
  if not visible then return end
  if IM.job then
    local job = IM.job
    reaper.ImGui_Spacing(ctx)
    reaper.ImGui_Text(ctx, "Mixe werden importiert ...")
    reaper.ImGui_ProgressBar(ctx, math.min(1, job.i / #job.steps), -1, 0, job.label or "")
    color_text(GREY, string.format("Schritt %d von %d", math.max(1, job.i), #job.steps))
    reaper.ImGui_End(ctx)
    return
  end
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
        reaper.ImGui_SetClipboardText(ctx, imp.full_prompt(IM.text, mix_names()))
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

    -- Mix-Ordner
    reaper.ImGui_Spacing(ctx)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    reaper.ImGui_Text(ctx, "Mixe (optional)")
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_SmallButton(ctx, "Mix-Ordner wählen") then choose_mix_dir() end
    local mf = mix_files()
    if mf then
      reaper.ImGui_SameLine(ctx)
      color_text(GREY, string.format("%s  (%d Audiodateien)", mix_dir(), #mf))
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_SmallButton(ctx, "Neu einlesen") then IM.mix_files = nil; mix_files() end
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_SmallButton(ctx, "Ordner entfernen") then reaper.SetProjExtState(0, EXT, "mixdir", ""); mix_files() end
      local ch2
      ch2, IM.mix_on = reaper.ImGui_Checkbox(ctx, "Mixe auf Spur 1 anlegen", IM.mix_on)
      reaper.ImGui_SameLine(ctx, 0, 20 * SC)
      reaper.ImGui_AlignTextToFramePadding(ctx)
      color_text(GREY, "Abstand")
      reaper.ImGui_SameLine(ctx)
      local g = input_num("mix_gap", "##mix_gap", IM.mix_gap, 64 * SC)
      if g ~= nil then IM.mix_gap = math.max(0, g); reaper.SetExtState(EXT, "mix_gap", tostring(IM.mix_gap), true) end
      reaper.ImGui_SameLine(ctx)
      color_text(GREY, "s  (Ende -> nächster Anfang; danach Auto CD-Marker mit deren Einstellungen)")
      local ch4, v4 = reaper.ImGui_Checkbox(ctx, "Titel ohne eigenen Mix als Trackmarker im vorherigen Mix anlegen", IM.part_on)
      if ch4 then IM.part_on = v4; reaper.SetExtState(EXT, "part_on", v4 and "1" or "0", true) end
      if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Für Mixe, die mehrere Titel enthalten. Die Marker liegen im Abstand hinter dem Trackmarker des Mixes und werden danach von Hand an die richtige Stelle geschoben.") end
      reaper.ImGui_SameLine(ctx, 0, 12 * SC)
      reaper.ImGui_AlignTextToFramePadding(ctx)
      color_text(GREY, "Abstand")
      reaper.ImGui_SameLine(ctx)
      local pg = input_num("part_gap", "##part_gap", IM.part_gap, 64 * SC)
      if pg ~= nil then IM.part_gap = math.max(4, pg); reaper.SetExtState(EXT, "part_gap", tostring(IM.part_gap), true) end
      reaper.ImGui_SameLine(ctx)
      color_text(GREY, "s")
    end

    -- Ohne Labelcopy: Mixe direkt anlegen
    if mf and #mf > 0 and not IM.result and IM.mix_on then
      reaper.ImGui_Spacing(ctx)
      reaper.ImGui_Text(ctx, "Ohne Labelcopy: Reihenfolge prüfen und anlegen")
      if not IM.nolc then
        local songs = mix.default_order(mix.songs(mf))
        IM.nolc = {}
        for _, sg in ipairs(songs) do IM.nolc[#IM.nolc + 1] = { song = sg, file = sg.files[1], on = true } end
      end
      local flags = reaper.ImGui_TableFlags_Borders() | reaper.ImGui_TableFlags_RowBg()
      if reaper.ImGui_BeginTable(ctx, "nolc", 5, flags) then
        local fixed = reaper.ImGui_TableColumnFlags_WidthFixed()
        local stretch = reaper.ImGui_TableColumnFlags_WidthStretch()
        reaper.ImGui_TableSetupColumn(ctx, "", fixed, 28 * SC)
        reaper.ImGui_TableSetupColumn(ctx, "Reihenfolge", fixed, 70 * SC)
        reaper.ImGui_TableSetupColumn(ctx, "Titel", stretch, 2)
        reaper.ImGui_TableSetupColumn(ctx, "Datei / Revision", stretch, 3)
        reaper.ImGui_TableSetupColumn(ctx, "Länge", fixed, 75 * SC)
        reaper.ImGui_TableHeadersRow(ctx)
        local move
        for i, row in ipairs(IM.nolc) do
          reaper.ImGui_PushID(ctx, "nl" .. i)
          reaper.ImGui_TableNextRow(ctx)
          reaper.ImGui_TableNextColumn(ctx)
          local c3
          c3, row.on = reaper.ImGui_Checkbox(ctx, "##on", row.on)
          reaper.ImGui_TableNextColumn(ctx)
          if reaper.ImGui_SmallButton(ctx, "^") and i > 1 then move = { i, i - 1 } end
          reaper.ImGui_SameLine(ctx, 0, 2 * SC)
          if reaper.ImGui_SmallButton(ctx, "v") and i < #IM.nolc then move = { i, i + 1 } end
          reaper.ImGui_TableNextColumn(ctx)
          reaper.ImGui_AlignTextToFramePadding(ctx)
          reaper.ImGui_Text(ctx, row.file.pretty ~= "" and row.file.pretty or row.file.base)
          reaper.ImGui_TableNextColumn(ctx)
          reaper.ImGui_SetNextItemWidth(ctx, -1)
          if reaper.ImGui_BeginCombo(ctx, "##v", row.file.file) then
            for ci, f in ipairs(row.song.files) do
              if reaper.ImGui_Selectable(ctx, f.file .. "##c" .. ci, f == row.file) then row.file = f end
            end
            reaper.ImGui_EndCombo(ctx)
          end
          reaper.ImGui_TableNextColumn(ctx)
          local ml = mix.file_length(row.file.path)
          reaper.ImGui_Text(ctx, ml and lib.fmt_cd(ml) or "-")
          reaper.ImGui_PopID(ctx)
        end
        reaper.ImGui_EndTable(ctx)
        if move then IM.nolc[move[1]], IM.nolc[move[2]] = IM.nolc[move[2]], IM.nolc[move[1]] end
      end
      if icon_text_button("nolc_go", "Mixe anlegen und Marker erzeugen", ic_play, C_DDP) then
        local paths, names = {}, {}
        for _, row in ipairs(IM.nolc) do
          if row.on then
            paths[#paths + 1] = row.file.path
            names[#names + 1] = row.file.pretty ~= "" and row.file.pretty or row.file.base
          end
        end
        if #paths == 0 then im_status("Keine Datei ausgewählt.", RED)
        else
          local ok3, e3 = import_mixes(paths, names, nil)
          if not ok3 and e3 then im_status(e3, RED) end
        end
      end
      color_text(GREY, "Reihenfolge: nach Nummer im Dateinamen, sonst alphabetisch. Mit ^ / v umsortieren.")
    end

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
-- Auto CD-Marker (eigenes Fenster)
----------------------------------------------------------------------
AM = { open = false, o = lib.auto_settings(), msg = "", msg_col = nil }

local function draw_auto(d)
  if not AM.open then return end
  reaper.ImGui_SetNextWindowSize(ctx, 560 * SC, 0, reaper.ImGui_Cond_Always())
  local visible, open = reaper.ImGui_Begin(ctx, "Auto CD-Marker", true)
  if not open then AM.open = false end
  if not visible then return end
  local ok, err = pcall(function()
    local o = AM.o
    local segs, src = lib.auto_source(o.merge)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    color_text(GREY, "Quelle:")
    reaper.ImGui_SameLine(ctx)
    reaper.ImGui_Text(ctx, (src ~= "" and src or "keine Items") .. "  ->  " .. #segs .. " Tracks")
    if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Markierte Items; ist nichts markiert, alle Items auf Spur 1.") end
    reaper.ImGui_Spacing(ctx)

    local function num(key, label, tip)
      reaper.ImGui_AlignTextToFramePadding(ctx)
      reaper.ImGui_Text(ctx, label)
      reaper.ImGui_SameLine(ctx, 230 * SC)
      local v = input_num("am_" .. key, "##am_" .. key, o[key], 80 * SC)
      if v ~= nil then o[key] = math.max(0, v); lib.save_auto_settings(o) end
      reaper.ImGui_SameLine(ctx)
      color_text(GREY, "s")
      if tip and reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, tip) end
    end
    local function chk(key, label, tip)
      local ch, v = reaper.ImGui_Checkbox(ctx, label .. "##am_" .. key, o[key])
      if ch then o[key] = v; lib.save_auto_settings(o) end
      if tip and reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, tip) end
    end

    num("pre", "Vorlauf Trackmarker", "Trackmarker liegt so weit vor dem Item-Anfang.")
    num("post", "Nachlauf (Pause / CD-Ende)", "Pausenmarker bzw. CD-Ende liegt so weit nach dem Item-Ende.")
    reaper.ImGui_Spacing(ctx)
    chk("pauses", "Pausenmarker an den Item-Enden", "Nur wenn bis zum nächsten Trackmarker eine Lücke bleibt (nicht bei Crossfades).")
    chk("cdend", "CD-Ende nach dem letzten Item")
    chk("align", "Track 1 auf " .. lib.fmt_cd(lib.FIRST_START) .. " ausrichten (verschiebt alles)")
    chk("keep_meta", "Vorhandene Titel, Artist, ISRC, Komponist übernehmen (nach Reihenfolge)")
    chk("names", "Fehlende Titel aus den Item-Namen", "Dateiendung und führende Nummern ('01 - ', '01_') werden entfernt.")
    chk("merge", "Überlappende / direkt anschließende Items zu einem Track zusammenfassen",
      "Für Songs, die aus mehreren Items geschnitten sind. Achtung: Auch Songs mit Crossfade zum nächsten werden dann zusammengefasst.")

    reaper.ImGui_Spacing(ctx)
    if #d.tracks > 0 then
      status_line(ORANGE, string.format("Die vorhandenen %d Trackmarker und alle Pausenmarker werden ersetzt.", #d.tracks))
    end
    if #segs > 0 then
      local prev = {}
      for i = 1, math.min(#segs, 4) do
        local nm = lib.clean_item_name(segs[i].name)
        prev[#prev + 1] = string.format("%d  %s  %s", i, lib.fmt_cd(math.max(0, segs[i].s - o.pre)), nm ~= "" and nm or "-")
      end
      if #segs > 4 then prev[#prev + 1] = "..." end
      for _, l in ipairs(prev) do color_text(GREY, l) end
      color_text(GREY, "(Zeiten vor dem Ausrichten auf 00:02:00)")
    end
    reaper.ImGui_Spacing(ctx)
    if icon_text_button("am_go", "Marker erzeugen", ic_flag, C_TRACK) then
      local info, e = lib.auto_markers(o)
      if not info then
        AM.msg, AM.msg_col = e, RED
      else
        local txt = string.format("%d Trackmarker, %d Pausenmarker erzeugt.", info.tracks, info.pauses)
        if info.lead and info.lead ~= "ok" then
          AM.msg, AM.msg_col = txt .. " Track 1 nicht ausgerichtet: " .. info.lead, ORANGE
        else
          say(txt .. " (ein Undo-Schritt)", GREEN)
          AM.msg = ""
          AM.open = false
        end
      end
    end
    if AM.msg ~= "" then status_line(AM.msg_col or TEXT, AM.msg) end
  end)
  reaper.ImGui_End(ctx)
  if not ok then error(err, 0) end
end

----------------------------------------------------------------------
-- Audio-Pruefung (eigenes Fenster)
----------------------------------------------------------------------
AC = {
  open = false, py = reaper.GetExtState(EXT, "py_path"), py_ok = nil, py_msg = "", searched = false,
  sens = reaper.GetExtState(EXT, "chk_sens") ~= "" and reaper.GetExtState(EXT, "chk_sens") or "mittel",
  checks = { click = true, dropout = true, silence = true, clip = true, edge = true },
  running = false, installing = false, progress = 0, started = 0, msg = "", msg_col = nil, use_sel = false,
}

local function ac_find()
  local py, ok, msg = chk.find_python(reaper.GetExtState(EXT, "py_path"))
  AC.py, AC.py_ok, AC.py_msg, AC.searched = py, ok, msg, true
end

local function ac_tick()
  if AC.installing then
    local done, log = chk.install_poll()
    if done ~= nil then
      AC.installing = false
      if done then ac_find(); AC.msg, AC.msg_col = "Pakete installiert.", GREEN
      else AC.msg, AC.msg_col = "Installation fehlgeschlagen: " .. (log or ""), RED end
    end
  end
  if AC.running then
    local st, res = chk.poll()
    if st == "running" then
      AC.progress = res
    elseif st == "done" then
      AC.running = false
      chk.set_markers(res.findings or {})
      local n = #(res.findings or {})
      local extra = ""
      if res.errors and #res.errors > 0 then extra = "  Nicht lesbar: " .. table.concat(res.errors, "; ") end
      if res.truncated then extra = extra .. "  (Liste auf 500 begrenzt)" end
      if #chk.junction_skipped > 0 then
        local ts = {}
        for _, t in ipairs(chk.junction_skipped) do ts[#ts + 1] = lib.fmt_cd(t) end
        extra = extra .. "  Übergang nicht prüfbar (REAPER lieferte ungültige Samples): " .. table.concat(ts, ", ")
      end
      AC.msg = (n == 0 and "Keine Auffälligkeiten gefunden." or (n .. " Stellen markiert.")) .. extra
      AC.msg_col = n == 0 and GREEN or ORANGE
    else
      AC.running = false
      AC.msg, AC.msg_col = res, RED
    end
  end
end
AC.tick = ac_tick

local function draw_check(d)
  if not AC.open then return end
  if not AC.searched then ac_find() end
  reaper.ImGui_SetNextWindowSize(ctx, 760 * SC, 560 * SC, reaper.ImGui_Cond_FirstUseEver())
  local visible, open = reaper.ImGui_Begin(ctx, "Audio prüfen", true)
  if not open then AC.open = false end
  if not visible then return end
  local ok, err = pcall(function()
    -- Python
    if AC.py_ok then
      status_line(GREEN, AC.py_msg)
    else
      status_line(ORANGE, AC.py_msg ~= "" and AC.py_msg or "Python wird gesucht ...")
      if AC.py and not AC.installing then
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_SmallButton(ctx, "numpy + soundfile installieren") then
          chk.install_packages(AC.py); AC.installing = true
          AC.msg, AC.msg_col = "Lege eigene Python-Umgebung an und installiere numpy + soundfile ...", TEXT
        end
      end
      reaper.ImGui_AlignTextToFramePadding(ctx)
      color_text(GREY, "Pfad zu python3 (optional):")
      reaper.ImGui_SameLine(ctx)
      local out = input_text("py_path", "##py_path", reaper.GetExtState(EXT, "py_path"), 300 * SC)
      if out ~= nil then reaper.SetExtState(EXT, "py_path", out, true); ac_find() end
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_SmallButton(ctx, "Erneut prüfen") then ac_find() end
    end
    reaper.ImGui_Separator(ctx)

    -- Einstellungen
    local jobs, src, total, skipped = chk.jobs(AC.use_sel)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    color_text(GREY, "Quelle:")
    reaper.ImGui_SameLine(ctx)
    reaper.ImGui_Text(ctx, string.format("%s  (%s Material%s)", src ~= "" and src or "keine Items", lib.fmt_cd(total),
      skipped > 0 and (", " .. skipped .. " ohne Audiodatei") or ""))
    reaper.ImGui_SameLine(ctx, 0, 16 * SC)
    local c0
    c0, AC.use_sel = reaper.ImGui_Checkbox(ctx, "nur markierte Items", AC.use_sel)

    local function cb(key, label, tip)
      local c, v = reaper.ImGui_Checkbox(ctx, label .. "##chk_" .. key, AC.checks[key])
      if c then AC.checks[key] = v end
      if tip and reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, tip) end
    end
    cb("click", "Knackser", "Kurze Impulse (1-3 Samples), die sich nicht aus dem Signal vorhersagen lassen. Schlagzeug-Transienten werden ausgefiltert.")
    reaper.ImGui_SameLine(ctx)
    cb("dropout", "Dropouts", "Plötzliche Pegeleinbrüche (1-120 ms) mit sofortiger Rückkehr.")
    reaper.ImGui_SameLine(ctx)
    cb("silence", "Digitale Stille", "Exakte Nullen mitten im Signal.")
    reaper.ImGui_SameLine(ctx)
    cb("clip", "Clipping / Flat-Top", "Mehrere Samples auf Vollaussteuerung oder auf gleichem Wert bei hohem Pegel.")
    reaper.ImGui_SameLine(ctx)
    cb("edge", "Harte Schnitte", "Item-Anfang/-Ende mitten im Signal ohne Fade.")

    reaper.ImGui_AlignTextToFramePadding(ctx)
    color_text(GREY, "Empfindlichkeit:")
    for _, sv in ipairs({ "niedrig", "mittel", "hoch" }) do
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_RadioButton(ctx, sv .. "##sens", AC.sens == sv) then AC.sens = sv; reaper.SetExtState(EXT, "chk_sens", sv, true) end
      if sv == "hoch" and reaper.ImGui_IsItemHovered(ctx) then
        reaper.ImGui_SetTooltip(ctx, "Findet auch leise Knackser, für leises Material (Klassik, Solo, Ausklänge).\nBei Becken und akustischen Instrumenten viele Fehlalarme: dort „mittel“ verwenden.\nBraucht etwa doppelt so lange.")
      end
    end

    reaper.ImGui_Spacing(ctx)
    if AC.running then
      reaper.ImGui_ProgressBar(ctx, AC.progress, -1, 0, string.format("%d %%  -  %d s", math.floor(AC.progress * 100), math.floor(reaper.time_precise() - AC.started)))
    elseif AC.installing then
      reaper.ImGui_ProgressBar(ctx, (reaper.time_precise() * 0.5) % 1, -1, 0, "Installiere Pakete ...")
    else
      if icon_text_button("chk_go", "Prüfung starten", ic_play, C_DDP) then
        if not AC.py_ok then AC.msg, AC.msg_col = "Python mit numpy/soundfile wird benötigt.", RED
        elseif #jobs == 0 then AC.msg, AC.msg_col = "Keine Items mit Audiodatei gefunden.", RED
        else
          local ok2, e2 = chk.start(AC.py, (chk.jobs(AC.use_sel, true)), AC.checks, AC.sens)
          if ok2 then AC.running, AC.progress, AC.started, AC.msg = true, 0, reaper.time_precise(), ""
          else AC.msg, AC.msg_col = e2, RED end
        end
      end
    end
    if AC.msg ~= "" then status_line(AC.msg_col or TEXT, AC.msg) end

    -- Fundstellen
    local list = chk.list()
    reaper.ImGui_Separator(ctx)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    reaper.ImGui_Text(ctx, string.format("Prüfmarker im Projekt: %d", #list))
    if #list > 0 then
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_SmallButton(ctx, "Alle löschen") then
        local n = chk.clear_markers(); AC.msg, AC.msg_col = n .. " Prüfmarker gelöscht.", TEXT
      end
      local flags = reaper.ImGui_TableFlags_Borders() | reaper.ImGui_TableFlags_RowBg() | reaper.ImGui_TableFlags_ScrollY()
      if reaper.ImGui_BeginTable(ctx, "chk_list", 5, flags, 0, 260 * SC) then
        local fixed = reaper.ImGui_TableColumnFlags_WidthFixed()
        local stretch = reaper.ImGui_TableColumnFlags_WidthStretch()
        reaper.ImGui_TableSetupColumn(ctx, "Zeit", fixed, 80 * SC)
        reaper.ImGui_TableSetupColumn(ctx, "Track", fixed, 50 * SC)
        reaper.ImGui_TableSetupColumn(ctx, "Befund", stretch, 1)
        reaper.ImGui_TableSetupColumn(ctx, "", fixed, reaper.ImGui_GetFrameHeight(ctx) * 3.75 + 8 * SC)
        reaper.ImGui_TableSetupColumn(ctx, "erledigt", fixed, 60 * SC)
        reaper.ImGui_TableHeadersRow(ctx)
        local remove
        for i, m in ipairs(list) do
          reaper.ImGui_PushID(ctx, "ck" .. m.idx)
          reaper.ImGui_TableNextRow(ctx)
          reaper.ImGui_TableNextColumn(ctx); reaper.ImGui_AlignTextToFramePadding(ctx); reaper.ImGui_Text(ctx, lib.fmt_cd(m.pos))
          reaper.ImGui_TableNextColumn(ctx); reaper.ImGui_Text(ctx, tostring(current_track(d, m.pos)))
          reaper.ImGui_TableNextColumn(ctx); color_text(ORANGE, m.name)
          -- erst durch den Export entstanden: im Master nicht zu hören, also aus der Exportdatei abspielen
          local nf = ex.new_formats(m.name)
          if #nf > 0 then
            reaper.ImGui_SameLine(ctx)
            if reaper.ImGui_SmallButton(ctx, "Export ▶") then
              local path, off
              for _, l in ipairs(nf) do path, off = ex.export_file(l, m.pos); if path then break end end
              if not path then AC.msg, AC.msg_col = "Exportdatei zu dieser Stelle nicht gefunden (verschoben oder gelöscht?).", RED
              else
                if not EX.sox then EX.sox = ex.find_tools() end
                local okp, ep = ex.play_excerpt(path, off - 2, 4, EX.sox)
                if not okp then AC.msg, AC.msg_col = ep, RED end
              end
            end
            if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Stelle aus der exportierten Datei abspielen (2 s davor, 4 s lang).\nIm Master ist sie nicht zu hören, sie ist erst durch SRC/Dither entstanden.") end
          end
          reaper.ImGui_TableNextColumn(ctx); transport_buttons("ck" .. m.idx, m.pos)
          reaper.ImGui_TableNextColumn(ctx)
          if reaper.ImGui_SmallButton(ctx, "erledigt") then remove = m.idx end
          reaper.ImGui_PopID(ctx)
        end
        reaper.ImGui_EndTable(ctx)
        if remove then chk.remove(remove) end
      end
      color_text(GREY, "Prüfmarker beginnen mit „?“ und werden vom DDP-Export ignoriert. „erledigt“ löscht den Marker.")
    end
  end)
  reaper.ImGui_End(ctx)
  if not ok then error(err, 0) end
end

----------------------------------------------------------------------
-- Export-Fenster: Hi-Res-Master + SoX (SRC/Dither) -> DDP, WAV, MP3
----------------------------------------------------------------------
EX = { open = false, s = ex.settings(), msg = "", searched = false }

local function ex_status(m, c) EX.msg, EX.msg_col = m, c or TEXT end

local function ex_find()
  EX.sox, EX.lame, EX.tool_msg = ex.find_tools()
  EX.searched = true
end

local function ex_finish(ok, m)
  local job = EX.job
  EX.job = nil
  if not ok then ex_status(m, RED) return end
  local lines = { m }
  local clips = ex.clip_warnings()
  local ev, per = ex.read_overs(imp.decode)
  if #ev > 0 then
    ex.set_over_markers(ev)
    lines[#lines + 1] = string.format("%d Over-Stelle(n) nach dem SRC als rote Marker „?Over …“ gesetzt:", #ev)
    for _, f in ipairs(per) do
      local db = string.format("%.2f", f.peak_db or 0):gsub("%.", ",")
      lines[#lines + 1] = string.format("   %s kHz: %d Stellen, %d Samples, max. +%s dB", f.label, f.count, f.samples, db)
    end
  elseif #clips > 0 then
    lines[#lines + 1] = "SoX hat nach der Wandlung geclippt, die Stellen ließen sich nicht bestimmen (Python 3 mit numpy fehlt, oder nur Dither an 0 dBFS):"
    for i = 1, math.min(#clips, 6) do lines[#lines + 1] = "   " .. clips[i] end
  end
  local new = 0
  ex.remember_files(job.p, EX.s)
  if EX.s.check then
    local cev, cn = ex.read_checks(imp.decode)
    if cn == 0 then
      lines[#lines + 1] = "Audio-Prüfung der Dateien nicht gelaufen (Python mit numpy/soundfile fehlt, siehe „Audio prüfen“)."
    else
      ex.set_check_markers(cev)
      local old = 0
      for _, e in ipairs(cev) do if e.master then old = old + 1 else new = new + 1 end end
      if #cev == 0 then
        lines[#lines + 1] = string.format("Audio-Prüfung: %d Datei(en) geprüft, keine Auffälligkeiten.", cn)
      else
        lines[#lines + 1] = string.format("Audio-Prüfung: %d Stelle(n) neu durch den Export, %d schon im Master. Marker „?Export …“ in Orange.", new, old)
      end
    end
  end
  ex_status(table.concat(lines, "\n"), (#clips > 0 or #ev > 0 or new > 0) and ORANGE or GREEN)
  say("Export fertig: " .. job.p.dir, GREEN)
  if EX.s.open then os.execute("open " .. "'" .. job.p.dir:gsub("'", "'\\''") .. "'") end
end

-- ein Schritt pro Bildschirm-Update
local function ex_tick()
  local job = EX.job
  if not job then return end
  local s = EX.s
  if job.state == "hires" then
    local path, e = ex.render_hires(job.p)
    if not path then return ex_finish(false, e) end
    if s.ddp and s.writer ~= "reaper" then
      local okd, ed = ex.write_descriptors(job.p, job.d)
      if not okd then return ex_finish(false, "DDP: " .. tostring(ed)) end
    end
    job.steps = ex.start(job.p, s, EX.sox, s.mp3 and EX.lame or nil)
    job.state, job.t0 = "sox", reaper.time_precise()
  elseif job.state == "sox" then
    local st = ex.poll()
    if st.step ~= job.step then job.step_t0 = reaper.time_precise() end
    job.step, job.text, job.sub = st.step or 0, st.text or "SoX startet ...", st.sub
    if s.ddp and s.writer == "reaper" and not job.ddp_done and st.cd_ready then
      job.ddp_done = true
      job.text = "DDP wird geschrieben ..."
      local ok, e = ex.render_ddp(job.p, job.d)
      if not ok then job.ddp_err = e end
    end
    if st.done ~= nil then
      if not st.done then
        local log = ex.log()
        return ex_finish(false, "SoX-Fehler:\n" .. log:sub(-700))
      end
      if s.ddp and s.writer == "reaper" and not job.ddp_done then
        job.ddp_done = true
        local ok, e = ex.render_ddp(job.p, job.d)
        if not ok then job.ddp_err = e end
      elseif s.ddp then
        local ok, e = ex.verify_image(job.p)
        if not ok then job.ddp_err = "DDP-Prüfung fehlgeschlagen: " .. tostring(e) end
      end
      if job.ddp_err then return ex_finish(false, job.ddp_err .. "\n(Die übrigen Formate liegen in " .. job.p.dir .. ")") end
      if s.ddp and pq_auto then pq.write(job.d, pq_by, job.p.ddp_dir, pq_mode) end
      ex_finish(true, string.format("Fertig in %d s:  %s", math.floor(reaper.time_precise() - job.t0 + 0.5), job.p.dir))
    end
  end
end

local function ex_start()
  local s = EX.s
  if not EX.sox then ex_status("SoX wird benötigt:  brew install sox lame", RED) return end
  local any = false
  for _, f in ipairs(ex.FORMATS) do if s[f.id] then any = true end end
  if not any then ex_status("Kein Format gewählt.", RED) return end
  if not s.tracks and not s.whole then
    local only_ddp = true
    for _, f in ipairs(ex.FORMATS) do if s[f.id] and f.id ~= "ddp" then only_ddp = false end end
    if not only_ddp then ex_status("Einzeltracks und/oder Gesamtdatei wählen.", RED) return end
  end
  local d = lib.read()
  local p, e = ex.plan(d, s, EX.dir)
  if not p then ex_status(e, RED) return end
  if s.ddp and s.writer ~= "reaper" then
    local errs = ex.ddp_check(d)
    if #errs > 0 then ex_status("DDP nicht möglich:\n" .. table.concat(errs, "\n"), RED) return end
  end
  ex.save_settings(s)
  reaper.OnStopButton()
  EX.job = { state = "hires", p = p, d = d, step = 0, steps = 1, text = "Hi-Res-Master wird gerendert ..." }
  ex_status("")
end

local function draw_export(d)
  if not EX.open then return end
  if not EX.searched then ex_find() end
  reaper.ImGui_SetNextWindowSize(ctx, 640 * SC, 600 * SC, reaper.ImGui_Cond_FirstUseEver())
  local visible, open = reaper.ImGui_Begin(ctx, "Exportieren", true)
  if not open and not EX.job then EX.open = false end
  if not visible then return end
  local ok, err = pcall(function()
    local s = EX.s
    -- Werkzeuge
    if EX.sox then status_line(EX.lame and GREEN or ORANGE, EX.tool_msg)
    else status_line(RED, EX.tool_msg) end
    if not EX.sox or not EX.lame then
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_SmallButton(ctx, "Erneut suchen") then ex_find() end
    end
    reaper.ImGui_Separator(ctx)

    -- Quelle
    local p = ex.plan(d, s, EX.dir)
    reaper.ImGui_AlignTextToFramePadding(ctx)
    color_text(GREY, "Quelle:")
    reaper.ImGui_SameLine(ctx)
    if p then
      reaper.ImGui_Text(ctx, string.format("Master-Mix 0 bis CD-Ende (%s), %s kHz / 24 Bit - bleibt als Hi-Res-Master erhalten",
        lib.fmt_cd(p.endpos), ex.khz(p.srate)))
    else
      color_text(RED, "keine Trackmarker")
    end
    reaper.ImGui_AlignTextToFramePadding(ctx)
    color_text(GREY, "Ziel:")
    reaper.ImGui_SameLine(ctx)
    reaper.ImGui_Text(ctx, p and p.dir or "-")
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_SmallButton(ctx, "Ordner ...") and reaper.JS_Dialog_BrowseForFolder then
      local r, f = reaper.JS_Dialog_BrowseForFolder("Zielordner für den Export", EX.dir or pq.target_dir())
      if r == 1 and f and f ~= "" then EX.dir = f end
    end
    if EX.dir then
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_SmallButton(ctx, "Standard") then EX.dir = nil end
    end
    reaper.ImGui_Separator(ctx)

    -- Formatliste
    local flags = reaper.ImGui_TableFlags_RowBg() | reaper.ImGui_TableFlags_BordersInnerH()
    if reaper.ImGui_BeginTable(ctx, "ex_formats", 2, flags) then
      reaper.ImGui_TableSetupColumn(ctx, "f", reaper.ImGui_TableColumnFlags_WidthStretch(), 1)
      reaper.ImGui_TableSetupColumn(ctx, "o", reaper.ImGui_TableColumnFlags_WidthFixed(), 230 * SC)
      for _, f in ipairs(ex.FORMATS) do
        reaper.ImGui_TableNextRow(ctx)
        reaper.ImGui_TableNextColumn(ctx)
        local c, v = reaper.ImGui_Checkbox(ctx, f.label .. "##exf_" .. f.id, s[f.id])
        if c then s[f.id] = v; ex.save_settings(s) end
        reaper.ImGui_TableNextColumn(ctx)
        if f.kind == "ddp" then
          color_text(GREY, "+ PQ-Sheet" .. (pq_auto and "" or " (aus)"))
          if s.writer == "reaper" and ex.ddp_cfg() ~= "" then
            reaper.ImGui_SameLine(ctx)
            if reaper.ImGui_SmallButton(ctx, "Format neu wählen") then ex.forget_ddp_cfg() end
            if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Beim nächsten Export den Renderdialog zeigen, um die DDP-Einstellungen neu zu wählen.") end
          end
        elseif f.kind == "mp3" then
          reaper.ImGui_AlignTextToFramePadding(ctx)
          color_text(GREY, "Bitrate")
          reaper.ImGui_SameLine(ctx)
          reaper.ImGui_SetNextItemWidth(ctx, 110 * SC)
          if reaper.ImGui_BeginCombo(ctx, "##ex_br", s.bitrate .. " kbit/s") then
            for _, b in ipairs(ex.BITRATES) do
              if reaper.ImGui_Selectable(ctx, b .. " kbit/s", b == s.bitrate) then s.bitrate = b; ex.save_settings(s) end
            end
            reaper.ImGui_EndCombo(ctx)
          end
          reaper.ImGui_SameLine(ctx)
          color_text(GREY, "CBR")
        elseif p and f.sr == p.srate and f.bits == 24 then
          color_text(GREY, "ohne SRC")
        end
      end
      reaper.ImGui_EndTable(ctx)
    end

    -- DDP-Schreiber
    if s.ddp then
      reaper.ImGui_AlignTextToFramePadding(ctx)
      color_text(GREY, "DDP schreiben:")
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_RadioButton(ctx, "direkt (schnell, bitgenau geprüft)##exw", s.writer ~= "reaper") then s.writer = "own"; ex.save_settings(s) end
      if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "IMAGE.DAT = 16/44,1-Datei von SoX als Rohdaten, Deskriptoren aus den Markern.\nNach dem Schreiben wird IMAGE.DAT gegen die SoX-Datei verglichen, CHECKSUM.MD5 liegt bei.\nCD-Text: Titel, Interpret, Songwriter, Komponist (kein Genre).") end
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_RadioButton(ctx, "über REAPER##exw", s.writer == "reaper") then s.writer = "reaper"; ex.save_settings(s) end
      if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "REAPERs DDP-Renderer in einem temporären 44,1-kHz-Projekt (langsamer).") end
    end

    -- Optionen
    reaper.ImGui_Spacing(ctx)
    local c, v = reaper.ImGui_Checkbox(ctx, "Einzeltracks##ex_tr", s.tracks)
    if c then s.tracks = v; ex.save_settings(s) end
    if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Je Track eine Datei, Index 1 bis zum nächsten Index 1 (lückenlos, Pause am Ende des vorherigen Titels).\nMP3 mit ID3-Tags inkl. ISRC.") end
    reaper.ImGui_SameLine(ctx, 0, 16 * SC)
    c, v = reaper.ImGui_Checkbox(ctx, "Gesamtdatei##ex_wh", s.whole)
    if c then s.whole = v; ex.save_settings(s) end
    if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Ganze CD als eine Datei, ab Track 1 bis CD-Ende") end
    reaper.ImGui_SameLine(ctx, 0, 16 * SC)
    c, v = reaper.ImGui_Checkbox(ctx, "Ordner danach öffnen##ex_op", s.open)
    if c then s.open = v; ex.save_settings(s) end
    reaper.ImGui_SameLine(ctx, 0, 16 * SC)
    c, v = reaper.ImGui_Checkbox(ctx, "Dateien auf Knackser prüfen##ex_ck", s.check)
    if c then s.check = v; ex.save_settings(s) end
    if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "Prüft den Hi-Res-Master und jede gewandelte Gesamtdatei (vor dem Aufteilen) auf Knackser,\nDropouts, digitale Stille und Clipping, mit der Empfindlichkeit aus „Audio prüfen“.\nMarker „?Export …“ sagen, ob eine Stelle schon im Master war oder erst durch SRC/Dither entstanden ist.\nKostet Zeit: je Format etwa 2 Minuten pro Stunde Material (mittel).") end

    reaper.ImGui_AlignTextToFramePadding(ctx)
    color_text(GREY, "SRC-Phase:")
    for _, ph in ipairs(ex.PHASES) do
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_RadioButton(ctx, ph[2] .. "##exph", s.phase == ph[1]) then s.phase = ph[1]; ex.save_settings(s) end
    end
    color_text(GREY, string.format("sox rate -v -s -%s  +  dither (TPDF, durchgehend, auch in Pausen)   -   REAPER-Dither aus", s.phase))

    reaper.ImGui_Spacing(ctx)
    if EX.job then
      local job = EX.job
      local frac = job.state == "hires" and 0 or math.min(1, (job.step or 0) / math.max(1, job.steps or 1))
      local label = job.text or ""
      local now = reaper.time_precise()
      local function mmss(t) t = math.floor(t + 0.5) return string.format("%d:%02d", t // 60, t % 60) end
      if job.sub then
        -- Prüfung läuft linear durch die Datei: Restzeit aus dem bisherigen Tempo, erst ab 5 % und 3 s
        frac = math.min(1, ((job.step or 1) - 1 + job.sub) / math.max(1, job.steps or 1))
        local el = now - (job.step_t0 or now)
        label = string.format("%s  -  %d %%", label, math.floor(job.sub * 100))
        if job.sub >= 0.05 and el >= 3 then label = label .. ", noch ca. " .. mmss(el * (1 - job.sub) / job.sub) end
      end
      if job.t0 then label = label .. "   (" .. mmss(now - job.t0) .. ")" end
      reaper.ImGui_ProgressBar(ctx, frac, -1, 0, label)
      if job.state == "sox" and reaper.ImGui_SmallButton(ctx, "Abbrechen") then
        ex.cancel(); EX.job = nil; ex_status("Abgebrochen.", ORANGE)
      end
    else
      if icon_text_button("ex_go", "Export starten", ic_disc, C_DDP) then ex_start() end
      if reaper.ImGui_IsItemHovered(ctx) then reaper.ImGui_SetTooltip(ctx, "REAPER rendert einmal den Hi-Res-Master, SoX erzeugt daraus alle gewählten Formate.\nWährend REAPER rendert, reagiert das Fenster kurz nicht.") end
    end
    if EX.msg ~= "" then status_line(EX.msg_col or TEXT, EX.msg) end
    local nover = ex.count_over_markers()
    if nover > 0 and not EX.job then
      reaper.ImGui_Spacing(ctx)
      reaper.ImGui_AlignTextToFramePadding(ctx)
      color_text(GREY, string.format("Over-Marker im Projekt: %d", nover))
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_SmallButton(ctx, "Alle Over-Marker löschen") then
        ex_status(ex.clear_over_markers() .. " Over-Marker gelöscht.")
      end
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

  if IM.job then IM.tick() end
  if AC.running or AC.installing then AC.tick() end
  if EX.job then
    local okx, ex_err = pcall(ex_tick)
    if not okx then EX.job = nil; ex_status("Export-Fehler: " .. tostring(ex_err), RED) end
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
  if ok then ok, err = pcall(draw_auto, d) end
  if ok then ok, err = pcall(draw_check, d) end
  if ok then ok, err = pcall(draw_export, d) end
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
