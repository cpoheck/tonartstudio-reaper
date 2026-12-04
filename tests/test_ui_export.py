import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _paths import *
make_audio()
import lupa
lua = lupa.LuaRuntime()
lua_globals(lua)
lua.execute(r'''
local R = dofile(TESTS .. "/mock_reaper.lua")
local calls = {}
CLICKED, TEXTS = {}, {}
R.pinfo.PROJECT_SRATE_USE = 1; R.pinfo.PROJECT_SRATE = 96000
R.pstr = {}
function reaper.GetSetProjectInfo_String(p, k, v, set)
  if set then R.pstr[k] = v return true, v end
  if k == "RENDER_TARGETS" then return true, (R.pstr.RENDER_FILE or "") .. "/" .. (R.pstr.RENDER_PATTERN or "") .. ".wav" end
  return true, R.pstr[k] or ""
end
local cur = "proj"
function reaper.Main_OnCommand(id)
  if id == 42230 then
    if cur == "proj" then os.execute("cp '" .. WORK .. "/hires_src.wav' '" .. R.pstr.RENDER_FILE .. "/" .. R.pstr.RENDER_PATTERN .. ".wav'")
    else os.execute("mkdir -p '" .. R.pstr.RENDER_FILE .. "/" .. R.pstr.RENDER_PATTERN .. "'") end
  elseif id == 40859 then cur = "temp" elseif id == 40860 then cur = "x" end
end
function reaper.EnumProjects() return cur end
function reaper.SelectProjectInstance(p) cur = p end
function reaper.GetProjectPath() return WORK .. "/ui" end
function reaper.EnumerateSubdirectories(dir, i) if i == 0 then return "x" end end
function reaper.ShowMessageBox() return 6 end
for _, n in ipairs({"InsertTrackAtIndex","SetMediaItemTake_Source","SetMediaItemInfo_Value","UpdateArrange","Main_SaveProjectEx","AddProjectMarker2","SetProjectMarker3","Undo_BeginBlock","Undo_EndBlock"}) do reaper[n] = reaper[n] or function() return 1 end end
function reaper.GetTrack() return {} end
function reaper.AddMediaItemToTrack() return {} end
function reaper.AddTakeToMediaItem() return {} end
R.ext["TonartDDP/ddp_cfg"] = "IHBkZCAx"
R.ext["TonartDDP/ex_open"] = "0" -- kein Finder-Fenster im Test
setmetatable(reaper, { __index = function(_, k)
  if k:match("^ImGui_") then
    return function(ctx, label, v, ...)
      calls[k] = (calls[k] or 0) + 1
      if k == "ImGui_Begin" then return true, true end
      if k == "ImGui_Button" and (label == "##ddp" and FRAME == 1 or label == "##ex_go" and FRAME == 3) then CLICKED[label] = true return true end
      if k == "ImGui_Text" or k == "ImGui_TextColored" or k == "ImGui_TextWrapped" then TEXTS[#TEXTS+1] = tostring(v or label) end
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
  { isrgn=false, pos=12, rgnend=0, name="#Short", idx=3, color=0 },
  { isrgn=false, pos=27, rgnend=0, name="@ALBUM=X|UPC=4006381333931", idx=4, color=0 },
  { isrgn=false, pos=28, rgnend=0, name="CD END", idx=5, color=0 },
}
R.items = { { pos = 2, len = 280 } }
dofile(SRC .. "/tonartstudio_DDP_Editor.lua")
FRAME = 0
for i = 1, 8 do FRAME = i; local f = R.deferred; R.deferred = nil; if f then f() end end
print("clicked ddp/go:", CLICKED["##ddp"], CLICKED["##ex_go"])
for _, t in ipairs(TEXTS) do if t:match("Fertig") or t:match("Fehler") or t:match("DDP") or t:match("FEHLER") or t:match("Prüfung") then print("TEXT:", t) end end
local n = 0 for k, v in pairs(calls) do n = n + 1 end
print("Editor-Frames ohne Fehler, ImGui-Funktionen benutzt:", n)
''')
