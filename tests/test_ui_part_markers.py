import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _paths import *
import lupa
L = lupa.LuaRuntime()
lua_globals(L)
L.execute(r'''
local R = dofile(TESTS .. "/mock_reaper.lua")
local frame = 0
local progress = {}
local ANSWER = [[{"album":{"title":"Suite","artist":"Band","ean":[]},"tracks":[{"n":1,"title":"Suite Teil 1","isrc":"DE1RF2500001"},{"n":2,"title":"Suite Teil 2","isrc":"DE1RF2500002"},{"n":3,"title":"Suite Teil 3"},{"n":4,"title":"BIG BANG BLUES"}],"notes":[]}]]
setmetatable(reaper, { __index = function(_, k)
  if k:match("^ImGui_") then
    return function(ctx, label, v, a2, a3, overlay)
      if k == "ImGui_Begin" then return true, true end
      if k == "ImGui_ProgressBar" then progress[#progress + 1] = string.format("%.2f %s", label, overlay or "") end
      if k == "ImGui_BeginTable" or k == "ImGui_CollapsingHeader" then return true end
      if k == "ImGui_Button" then
        if frame == 1 then return label == "##import" end
        if frame == 2 then return label == "Antwort einfügen" end
        if frame == 4 then return label == "##im_apply_mix" end
        return false
      end
      if k == "ImGui_InputText" or k == "ImGui_InputDouble" or k == "ImGui_Checkbox" or k == "ImGui_InputTextMultiline" then return false, v end
      if k:match("Flags_") or k:match("Cond_") or k:match("Col_") or k:match("StyleVar_") or k:match("BgTarget_") then return 1 end
      if k == "ImGui_GetVersion" then return "1.91.0", 19100, "0.10.0.2" end
      if k == "ImGui_CreateFont" then return {} end
      if k == "ImGui_GetClipboardText" then return ANSWER end
      if k:match("^ImGui_Get") or k == "ImGui_CalcTextSize" then return 100, 20 end
      return false
    end
  end
end })
function reaper.time_precise() return 1000 end
function reaper.SetEditCurPos() end
function reaper.AddRemoveReaScript() return 1 end
function reaper.OnStopButton() end
function reaper.OnPlayButton() end
R.dirfiles = { "01 Suite_R02_251009.wav", "02 Big Bang Blues R01.wav" }
R.flen = { ["01 Suite_R02_251009.wav"] = 200, ["02 Big Bang Blues R01.wav"] = 100 }
R.pext["TonartDDP/mixdir"] = "/mixe"
R.markers = {}; R.items = {}; R.undo = {}
R.envs = { master = { envs = {} }, tracks = { { envs = {}, items = {} } } }
dofile(SRC .. "/tonartstudio_DDP_Editor.lua")
for i = 1, 16 do frame = i; local f = R.deferred; R.deferred = nil; if f then f() end end
local lib = dofile(SRC .. "/tonartstudio_DDP_lib.lua")
local d = lib.read()
print("Items auf Spur 1:", #R.envs.tracks[1].items)
for i, t in ipairs(d.tracks) do print(i, lib.fmt_cd(t.pos), t.title, t.kv.ISRC or "") end
print("Fortschritt:", table.concat(progress, " | "))
print("Undo-Punkte:", table.concat(R.undo, " | "))
''')
