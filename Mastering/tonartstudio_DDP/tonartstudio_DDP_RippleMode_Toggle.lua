-- @noindex
-- Teil des Pakets "tonartstudio DDP Editor" 1.0.0 (Christian / Tonart Studio)
-- tonartstudio_DDP_RippleMode_Toggle.lua
-- Schaltet den Ripple-Modus ("Folgende mitnehmen", Alt-K-Ersatz) ein und aus.
-- Dieses Skript dem Tastenkuerzel / Toolbar-Button zuweisen.
-- Es startet bzw. beendet das Hintergrundskript tonartstudio_DDP_RippleMode_Background.lua
-- (beide Dateien muessen im selben Ordner liegen).

local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
local EXT = "TonartDDP"

local _, _, sec, cmd = reaper.get_action_context()
reaper.SetExtState(EXT, "ripple_sec", tostring(sec), false)
reaper.SetExtState(EXT, "ripple_cmd", tostring(cmd), false)

if reaper.GetExtState(EXT, "ripple") == "1" then
  -- laeuft: beenden
  reaper.SetExtState(EXT, "ripple_stop", "1", false)
  reaper.SetToggleCommandState(sec, cmd, 0)
  reaper.RefreshToolbar2(sec, cmd)
  return
end

if not reaper.JS_Mouse_GetState then
  reaper.ShowMessageBox("js_ReaScriptAPI fehlt (ReaPack: js_ReaScriptAPI installieren).", "tonartstudio DDP", 0)
  return
end

-- Hintergrundskript registrieren (falls schon registriert, wird die vorhandene ID geliefert) und starten
local id = reaper.AddRemoveReaScript(true, 0, dir .. "tonartstudio_DDP_RippleMode_Background.lua", true)
if id and id > 0 then
  reaper.SetToggleCommandState(sec, cmd, 1)
  reaper.RefreshToolbar2(sec, cmd)
  reaper.Main_OnCommand(id, 0)
else
  reaper.ShowMessageBox("Konnte tonartstudio_DDP_RippleMode_Background.lua nicht laden.\nLiegt es im selben Ordner?", "tonartstudio DDP", 0)
end
