-- @noindex
-- Teil des Pakets "tonartstudio DDP Editor" 1.0.0 (Christian / Tonart Studio)
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
local lib = dofile(dir .. "tonartstudio_DDP_lib.lua")
local ok, msg = lib.add_marker("#", lib.cursor_pos())
if not ok then reaper.ShowMessageBox(msg, "tonartstudio DDP", 0) end
