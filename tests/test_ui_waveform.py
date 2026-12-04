import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _paths import *
import lupa
lua = lupa.LuaRuntime()
lua_globals(lua)
lua.execute(r'''
local R = dofile(TESTS .. "/mock_reaper.lua")
local calls = {}
setmetatable(reaper, { __index = function(_, k)
  if k:match("^ImGui_") then
    return function(ctx, label, v, ...)
      calls[k] = (calls[k] or 0) + 1
      if k == "ImGui_Begin" then return true, true end
      if k == "ImGui_BeginTable" or k == "ImGui_CollapsingHeader" then return true end
            if k == "ImGui_InputText" or k == "ImGui_InputDouble" or k == "ImGui_Checkbox" then return false, v end
      if k:match("Flags_") or k:match("Cond_") or k:match("Col_") or k:match("StyleVar_") then return 1 end
      if k == "ImGui_GetVersion" then return "1.91.0", 19100, "0.10.0.2" end
      if k == "ImGui_CreateFont" then return {} end
      if k:match("^ImGui_Get") or k == "ImGui_CalcTextSize" then return 100, 20 end
      if k == "ImGui_IsItemHovered" then return true end
      if k == "ImGui_CreateContext" then return {} end
      return false
    end
  end
end })
function reaper.time_precise() return os.clock() end
function reaper.SetEditCurPos() end
function reaper.AddRemoveReaScript() return 1 end
function reaper.OnStopButton() STOPPED = true end
R.markers = {
  { isrgn=false, pos=0, rgnend=0, name="!", idx=1, color=0 },
  { isrgn=false, pos=2, rgnend=0, name="#One|PERFORMER=P|ISRC=DEA122400001", idx=2, color=0 },
  { isrgn=false, pos=3.1, rgnend=0, name="#Short", idx=3, color=0 },
  { isrgn=false, pos=300, rgnend=0, name="@ALBUM=X|UPC=4006381333931", idx=4, color=0 },
  { isrgn=false, pos=280, rgnend=0, name="CD END", idx=5, color=0 },
}
R.items = { { pos = 2, len = 280 } }
R.envs = { master = { envs = {} }, tracks = { { envs = {}, items = { { pos = 2, len = 276, level = 0.7 } } } } }
local lines = 0
reaper.ImGui_DrawList_AddLine = function() lines = lines + 1 end
dofile(SRC .. "/tonartstudio_DDP_Editor.lua")
for i = 1, 3 do local f = R.deferred; R.deferred = nil; if f then f() end end
local n = 0 for k, v in pairs(calls) do n = n + 1 end
print("Gezeichnete Linien (inkl. Waveform):", lines)
print("Editor-Frames ohne Fehler, ImGui-Funktionen benutzt:", n)
''')
