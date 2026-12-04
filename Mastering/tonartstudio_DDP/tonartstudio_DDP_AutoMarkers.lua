-- @noindex
-- tonartstudio_DDP_AutoMarkers.lua
-- Auto CD-Marker mit den zuletzt im Editor eingestellten Werten (ohne Dialog).
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
local lib = dofile(dir .. "tonartstudio_DDP_lib.lua")
local d = lib.read()
if #d.tracks > 0 then
  local r = reaper.ShowMessageBox("Vorhandene Track- und Pausenmarker werden neu erzeugt (Titel/ISRC bleiben nach Reihenfolge erhalten, wenn eingestellt).\n\nFortfahren?", "tonartstudio DDP: Auto CD-Marker", 4)
  if r ~= 6 then return end
end
local info, err = lib.auto_markers()
if not info then
  reaper.ShowMessageBox(err, "tonartstudio DDP", 0)
elseif info.lead and info.lead ~= "ok" then
  reaper.ShowMessageBox("Marker erzeugt, aber Track 1 konnte nicht auf 00:02:00 ausgerichtet werden:\n" .. info.lead, "tonartstudio DDP", 0)
end
