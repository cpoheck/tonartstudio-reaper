-- Minimaler REAPER-Mock fuer Tests
local R = {}
R.markers = {}   -- {isrgn,pos,rgnend,name,idx,color}
R.items = {}     -- {pos,len,lock,sel}
R.envs = {}      -- tracks -> envelopes -> points
R.cursor = 0
R.mouse = 0
R.deferred = nil
R.msgs = {}
R.undo = {}
R.ext = {}
R.projlen = 0

reaper = {}
function reaper.ColorToNative(r, g, b) return r | (g << 8) | (b << 16) end
local function sorted_markers()
  local t = {}
  for _, m in ipairs(R.markers) do t[#t + 1] = m end
  table.sort(t, function(a, b) return a.pos < b.pos end)
  return t
end
function reaper.EnumProjectMarkers3(_, i)
  local t = sorted_markers()
  local m = t[i + 1]
  if not m then return 0 end
  return i + 1, m.isrgn, m.pos, m.rgnend, m.name, m.idx, m.color
end
function reaper.SetProjectMarker3(_, idx, isrgn, pos, rgnend, name, color)
  for _, m in ipairs(R.markers) do
    if m.idx == idx and m.isrgn == isrgn then
      m.pos, m.rgnend, m.name, m.color = pos, rgnend, name, color
      return true
    end
  end
  return false
end
function reaper.AddProjectMarker2(_, isrgn, pos, rgnend, name, wantidx, color)
  local mx = 0
  for _, m in ipairs(R.markers) do if m.isrgn == isrgn and m.idx > mx then mx = m.idx end end
  R.markers[#R.markers + 1] = { isrgn = isrgn, pos = pos, rgnend = rgnend, name = name, idx = mx + 1, color = color }
  return mx + 1
end
function reaper.DeleteProjectMarker(_, idx, isrgn)
  for i, m in ipairs(R.markers) do
    if m.idx == idx and m.isrgn == isrgn then table.remove(R.markers, i) return true end
  end
  return false
end
function reaper.CountMediaItems() return #R.items end
function reaper.GetMediaItem(_, i) return R.items[i + 1] end
function reaper.GetMediaItemInfo_Value(it, k)
  if k == "D_POSITION" then return it.pos elseif k == "D_LENGTH" then return it.len
  elseif k == "C_LOCK" then return it.lock or 0
  elseif k == "D_VOL" then return it.vol or 1
  elseif k == "B_MUTE" then return it.mute or 0 end
  return 0
end
function reaper.SetMediaItemInfo_Value(it, k, v) if k == "D_POSITION" then it.pos = v end end
function reaper.CountSelectedMediaItems()
  local n = 0 for _, it in ipairs(R.items) do if it.sel then n = n + 1 end end return n
end
function reaper.GetSelectedMediaItem(_, i)
  local n = 0
  for _, it in ipairs(R.items) do if it.sel then if n == i then return it end n = n + 1 end end
end
function reaper.GetMasterTrack() return R.envs.master or { envs = {} } end
function reaper.CountTracks() return #(R.envs.tracks or {}) end
function reaper.GetTrack(_, i) return R.envs.tracks[i + 1] end
function reaper.CountTrackEnvelopes(tr) return #tr.envs end
function reaper.GetTrackEnvelope(tr, e) return tr.envs[e + 1] end
function reaper.CountEnvelopePointsEx(env) return #env end
function reaper.GetEnvelopePointEx(env, _, p) local q = env[p + 1] return true, q.t, q.v, 0, 0, false end
function reaper.SetEnvelopePointEx(env, _, p, t, v) env[p + 1].t = t env[p + 1].v = v end
function reaper.Envelope_SortPoints(env) table.sort(env, function(a, b) return a.t < b.t end) end
function reaper.Undo_BeginBlock() end
function reaper.Undo_EndBlock(n) R.undo[#R.undo + 1] = n end
function reaper.PreventUIRefresh() end
function reaper.UpdateArrange() end
function reaper.GetCursorPosition() return R.cursor end
function reaper.GetPlayState() return 0 end
function reaper.GetPlayPosition() return 0 end
function reaper.GetProjectLength() return R.projlen end
function reaper.ShowMessageBox(m) R.msgs[#R.msgs + 1] = m end
function reaper.GetExtState(s, k) return R.ext[s .. "/" .. k] or "" end
function reaper.SetExtState(s, k, v) R.ext[s .. "/" .. k] = v end
function reaper.SetToggleCommandState() end
function reaper.RefreshToolbar2() end
function reaper.atexit(f) R.atexit = f end
function reaper.defer(f) R.deferred = f end
function reaper.EnumProjects() return "proj" end
function reaper.JS_Mouse_GetState() return R.mouse end
function reaper.get_action_context() return true, "", 0, 12345 end
function reaper.GetSetProjectInfo() return 0 end

R.pext = {}
function reaper.GetProjExtState(_, s, k) local v = R.pext[s .. "/" .. k] return v and 1 or 0, v or "" end
function reaper.SetProjExtState(_, s, k, v) R.pext[s .. "/" .. k] = v return 1 end
R.cmds = {}
function reaper.Main_OnCommand(id) R.cmds[#R.cmds + 1] = id end
R.pinfo = {}
function reaper.GetSetProjectInfo(_, k, v, set) if set then R.pinfo[k] = v end return R.pinfo[k] or 0 end
function reaper.CountTrackMediaItems(tr) return #(tr.items or {}) end
function reaper.GetTrackMediaItem(tr, i) return tr.items[i + 1] end
function reaper.GetActiveTake(it) return it end
function reaper.TakeIsMIDI() return false end
function reaper.GetMediaItemTakeInfo_Value(t, k) if k == "D_STARTOFFS" then return t.offs or 0 end if k == "D_PLAYRATE" then return t.rate or 1 end return 1 end
function reaper.GetMediaItemTake_Source(t) return t end
function reaper.GetMediaSourceNumChannels() return 2 end
function reaper.GetProjectStateChangeCount() return R.statecount or 0 end
function reaper.new_array(n)
  local a = { n = n, d = {} }
  function a.table() local t = {} for i = 1, n do t[i] = a.d[i] or 0 end return t end
  return a
end
function reaper.GetMediaItemTake_Peaks(it, rate, start, nch, cnt, extra, buf)
  for j = 0, cnt - 1 do
    local t = start + j / rate
    local v = (t >= it.pos and t < it.pos + it.len) and (it.level or 0.5) or 0
    for c = 1, nch do
      buf.d[j * nch + c] = v
      buf.d[cnt * nch + j * nch + c] = -v
    end
  end
  return cnt
end
function reaper.ExecProcess(cmd, timeout)
  -- Testumgebung: Fake-claude zuerst im PATH
  local full = "PATH=/tmp/fakebin:$PATH " .. cmd
  if timeout == -1 then os.execute(full .. " >/dev/null 2>&1") return "" end
  local tmp = "/tmp/mock_exec_out.txt"
  local ok, how, code = os.execute(full .. " > " .. tmp .. " 2>&1")
  local f = io.open(tmp, "rb"); local out = f and f:read("*a") or ""; if f then f:close() end
  return tostring(code or 0) .. "\n" .. out
end
function reaper.GetTakeName(t) return t.name or "" end
R.dirfiles = {}
R.flen = {}
function reaper.EnumerateFiles(dir, i) if i < 0 then return nil end return R.dirfiles[i + 1] end
function reaper.PCM_Source_CreateFromFile(p) return { path = p } end
function reaper.PCM_Source_Destroy() end
function reaper.GetMediaSourceLength(src) return R.flen[src.path:match("[^/]+$")] or 60, false end
function reaper.InsertTrackAtIndex() R.envs.tracks = R.envs.tracks or {}; table.insert(R.envs.tracks, 1, { envs = {}, items = {} }) end
function reaper.AddMediaItemToTrack(tr) local it = { pos = 0, len = 0, tr = tr } tr.items = tr.items or {} table.insert(tr.items, it) table.insert(R.items, it) return it end
function reaper.AddTakeToMediaItem(it) return it end
function reaper.SetMediaItemTake_Source(t, src) t.src = src end
function reaper.GetSetMediaItemTakeInfo_String(t, k, v, set) if set and k == "P_NAME" then t.name = v end return true, t.name end
function reaper.UpdateItemInProject() end
function reaper.DeleteTrackMediaItem(tr, it)
  for i, x in ipairs(tr.items) do if x == it then table.remove(tr.items, i) break end end
  for i, x in ipairs(R.items) do if x == it then table.remove(R.items, i) break end end
end
function reaper.SelectAllMediaItems(_, sel) for _, it in ipairs(R.items) do it.sel = sel or nil end end
local _old_set = reaper.SetMediaItemInfo_Value
function reaper.SetMediaItemInfo_Value(it, k, v) if k == "D_LENGTH" then it.len = v else _old_set(it, k, v) end end
function reaper.Undo_OnStateChange(n) R.undo[#R.undo + 1] = n end
function reaper.GetMediaSourceFileName(src) return src.path or "" end
return R
