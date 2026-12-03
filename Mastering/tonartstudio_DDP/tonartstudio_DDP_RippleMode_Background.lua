-- @noindex
-- Teil des Pakets "tonartstudio DDP Editor" 1.0.0 (Christian / Tonart Studio)
-- tonartstudio_DDP_RippleMode_Background.lua
-- Laeuft im Hintergrund. Wird vom Skript "tonartstudio_DDP_RippleMode_Toggle.lua" gestartet und beendet.
--
-- Funktion (Alt-K-Ersatz): Wird ein Item mit der Maus verschoben, werden nach dem Loslassen
-- alle Items auf ALLEN Spuren, die an oder hinter der alten Position des Items beginnen,
-- sowie alle Marker/Regionen/Envelope-Punkte dahinter um denselben Betrag mitverschoben.
-- Die verschobenen Track-/Pausen-/Albummarker werden auf CD-Frames gerundet.
-- Reines Trimmen, Kopieren, Teilen oder Loeschen von Items loest nichts aus.

local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
local lib = dofile(dir .. "tonartstudio_DDP_lib.lua")

if not reaper.JS_Mouse_GetState then
  reaper.ShowMessageBox("js_ReaScriptAPI fehlt (ReaPack: js_ReaScriptAPI installieren).", "tonartstudio DDP", 0)
  reaper.SetExtState("TonartDDP", "ripple", "0", false)
  return
end

local EXT = "TonartDDP"

local function set_toggle(on)
  local sec = tonumber(reaper.GetExtState(EXT, "ripple_sec"))
  local cmd = tonumber(reaper.GetExtState(EXT, "ripple_cmd"))
  if sec and cmd then
    reaper.SetToggleCommandState(sec, cmd, on and 1 or 0)
    reaper.RefreshToolbar2(sec, cmd)
  end
end

reaper.SetExtState(EXT, "ripple", "1", false)
reaper.SetExtState(EXT, "ripple_stop", "0", false)
set_toggle(true)
reaper.atexit(function()
  reaper.SetExtState(EXT, "ripple", "0", false)
  set_toggle(false)
end)

local function snapshot()
  local s, n = {}, reaper.CountMediaItems(0)
  for i = 0, n - 1 do
    local it = reaper.GetMediaItem(0, i)
    s[it] = {
      pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION"),
      len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH"),
    }
  end
  return s, n
end

-- Rueckgabe: "none" (keine Aenderung), "ignored" (Aenderung, aber kein reines Verschieben), "done"
local function process(snap, n)
  if reaper.CountMediaItems(0) ~= n then return "ignored" end
  local moved, d, startpos = {}, nil, math.huge
  for i = 0, n - 1 do
    local it = reaper.GetMediaItem(0, i)
    local s = snap[it]
    if not s then return "ignored" end
    local p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
    local l = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
    if math.abs(l - s.len) > 1e-9 then return "ignored" end
    if math.abs(p - s.pos) > 1e-9 then
      local dd = p - s.pos
      if d == nil then
        d = dd
      elseif math.abs(d - dd) > 1e-6 then
        return "ignored"
      end
      moved[it] = true
      if s.pos < startpos then startpos = s.pos end
    end
  end
  if d == nil then return "none" end
  local ok, info = lib.undo_block("tonartstudio DDP: Folgende mitverschieben", function()
    return lib.guarded(function()
      return lib.shift_after(startpos, d, { exclude = moved, no_undo = true })
    end)
  end)
  if not ok then
    reaper.ShowMessageBox(info, "tonartstudio DDP", 0)
  elseif info and info > 0 then
    reaper.ShowMessageBox(info .. " gesperrte(s) Item(s) wurden NICHT mitverschoben.\nPrüfe die Spuren, sie laufen sonst auseinander.", "tonartstudio DDP", 0)
  end
  return "done"
end

local snap, n = snapshot()
local proj = reaper.EnumProjects(-1)
local was_down = false
local pending = 0

local function loop()
  if reaper.GetExtState(EXT, "ripple_stop") == "1" then
    reaper.SetExtState(EXT, "ripple_stop", "0", false)
    return -- atexit raeumt auf
  end

  local p = reaper.EnumProjects(-1)
  if p ~= proj then
    proj = p
    snap, n = snapshot()
    was_down, pending = false, 0
  else
    local down = (reaper.JS_Mouse_GetState(1) & 1) == 1
    if down then
      was_down = true
    else
      if was_down then
        was_down = false
        pending = 8 -- ein paar Zyklen auf das Ende des Ziehens warten
      end
      if pending > 0 then
        local r = process(snap, n)
        if r == "none" then
          pending = pending - 1
          if pending == 0 then snap, n = snapshot() end
        else
          pending = 0
          snap, n = snapshot()
        end
      else
        snap, n = snapshot()
      end
    end
  end
  reaper.defer(loop)
end

loop()
