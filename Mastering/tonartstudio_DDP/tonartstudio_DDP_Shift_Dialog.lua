-- @noindex
-- Teil des Pakets "tonartstudio DDP Editor" 1.0.0 (Christian / Tonart Studio)
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
local lib = dofile(dir .. "tonartstudio_DDP_lib.lua")
local ok, val = reaper.GetUserInputs("Ab Cursor / markiertem Item verschieben", 1, "Frames (75 = 1 s, negativ = zurück):", "75")
if ok then
  local n = tonumber((val:gsub(",", ".")))
  if n then lib.shift_cmd(math.floor(n + 0.5)) end
end
