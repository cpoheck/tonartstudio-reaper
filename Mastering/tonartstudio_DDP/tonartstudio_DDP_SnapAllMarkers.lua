-- @noindex
-- Teil des Pakets "tonartstudio DDP Editor" 1.0.0 (Christian / Tonart Studio)
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
local lib = dofile(dir .. "tonartstudio_DDP_lib.lua")
local n = lib.snap_all()
reaper.ShowMessageBox(n .. " Marker auf CD-Frames korrigiert.", "tonartstudio DDP", 0)
