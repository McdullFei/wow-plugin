-- CollectibleGuide: 客户端能力探测与安全 API 包装（只读优先，写入全部 pcall）
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local U = ns.Util

local Compat = {}
ns.Compat = Compat

Compat.caps = nil

local function call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, result = pcall(fn, ...)
  if ok then return result end
  return nil
end

local function callAll(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c = pcall(fn, ...)
  if ok then return a, b, c end
  return nil
end

local function globalTable(name)
  return _G and _G[name] or nil
end

function Compat:GetTime()
  local value = call(time)
  if type(value) == "number" then return value end
  return 0
end

function Compat:Probe()
  local caps = {}
  local cq = globalTable("C_QuestLog")
  local cm = globalTable("C_Map")
  local cn = globalTable("C_Navigation")
  local cs = globalTable("C_SuperTrack")
  local ct = globalTable("C_TaskQuest")
  local ci = globalTable("C_Item")

  local ok, _, _, _, toc = pcall(function()
    return GetBuildInfo()
  end)
  caps.build = 0
  if ok and type(toc) == "number" then caps.build = toc end
  caps.isForever = caps.build >= 16000 and caps.build < 17000

  local function has(tableValue, key)
    return type(tableValue) == "table" and type(tableValue[key]) == "function"
  end

  caps.questLog = type(cq) == "table"
  caps.getQuestObjectives = has(cq, "GetQuestObjectives")
  caps.isQuestFlaggedCompleted = has(cq, "IsQuestFlaggedCompleted")
  caps.getLogIndexForQuestID = has(cq, "GetLogIndexForQuestID")
  caps.getNumQuestLogEntries = has(cq, "GetNumQuestLogEntries")
  caps.getQuestIDForLogIndex = has(cq, "GetQuestIDForLogIndex")
  caps.getInfo = has(cq, "GetInfo")
  caps.getTitleForQuestID = has(cq, "GetTitleForQuestID")
  caps.getSelectedQuest = has(cq, "GetSelectedQuest")
  caps.getQuestsOnMap = has(cq, "GetQuestsOnMap")
  caps.getNextWaypoint = has(cq, "GetNextWaypoint")

  caps.mapAPI = type(cm) == "table"
  caps.getBestMapForUnit = has(cm, "GetBestMapForUnit")
  caps.getPlayerMapPosition = has(cm, "GetPlayerMapPosition")
  caps.getMapInfo = has(cm, "GetMapInfo")
  caps.getUserWaypoint = has(cm, "GetUserWaypoint")
  caps.setUserWaypoint = has(cm, "SetUserWaypoint")
  caps.clearUserWaypoint = has(cm, "ClearUserWaypoint")
  caps.canSetUserWaypointOnMap = has(cm, "CanSetUserWaypointOnMap")

  caps.navigation = type(cn) == "table"
  caps.navigationGetFrame = has(cn, "GetFrame")
  caps.navigationHasPosition = has(cn, "HasValidScreenPosition")
  caps.navigationDistance = has(cn, "GetDistance")

  caps.superTrack = type(cs) == "table"
  caps.setSuperTrackedUserWaypoint = has(cs, "SetSuperTrackedUserWaypoint")
  caps.isSuperTrackingUserWaypoint = has(cs, "IsSuperTrackingUserWaypoint")
  caps.getSuperTrackedQuestID = has(cs, "GetSuperTrackedQuestID")
  caps.setSuperTrackedQuestID = has(cs, "SetSuperTrackedQuestID")

  caps.taskQuestZoneID = has(ct, "GetQuestZoneID")
  caps.itemAPI = type(ci) == "table"
  caps.getItemCount = has(ci, "GetItemCount") or type(GetItemCount) == "function"
  caps.container = type(globalTable("C_Container")) == "table"

  caps.unitName = type(UnitName) == "function"
  caps.unitLevel = type(UnitLevel) == "function"
  caps.inCombat = type(UnitAffectingCombat) == "function"
  caps.cTimer = type(globalTable("C_Timer")) == "table"
    and type(globalTable("C_Timer").After) == "function"
  caps.hooksecurefunc = type(hooksecurefunc) == "function"
  caps.worldMapFrame = type(globalTable("WorldMapFrame")) ~= "nil"
  caps.uiMapPoint = type(globalTable("UiMapPoint")) == "table"
  caps.createVector2D = type(CreateVector2D) == "function"
  caps.slashCommand = type(SlashCmdList) == "table"

  self.caps = caps
  return caps
end

function Compat:GetCaps()
  if not self.caps then self:Probe() end
  return self.caps or {}
end

function Compat:GetCharacterKey()
  local name = call(UnitName, "player")
  if type(name) ~= "string" or name == "" then
    local fullName = call(UnitFullName, "player")
    if type(fullName) == "string" then name = fullName end
  end
  local realm = call(GetRealmName)
  if type(realm) ~= "string" or realm == "" then realm = "Realm" end
  if type(name) ~= "string" or name == "" then name = "Player" end
  return realm .. "|" .. name
end

function Compat:GetCurrentMapID()
  local cm = globalTable("C_Map")
  if not cm or type(cm.GetBestMapForUnit) ~= "function" then return nil end
  local mapID = call(cm.GetBestMapForUnit, "player")
  if type(mapID) == "number" then return mapID end
  return nil
end

function Compat:GetPlayerPosition(mapID)
  local cm = globalTable("C_Map")
  if not cm or type(cm.GetPlayerMapPosition) ~= "function" then return nil end
  local map = tonumber(mapID)
  if not map then return nil end
  local position = call(cm.GetPlayerMapPosition, map, "player")
  local x, y = U.ParseVector(position)
  if x and y then return x, y end
  return nil
end

function Compat:GetMapInfo(mapID)
  local cm = globalTable("C_Map")
  if not cm or type(cm.GetMapInfo) ~= "function" then return nil end
  local info = call(cm.GetMapInfo, tonumber(mapID))
  if type(info) == "table" then return info end
  return nil
end

function Compat:GetMapName(mapID)
  local info = self:GetMapInfo(mapID)
  if info and type(info.name) == "string" then return info.name end
  return nil
end

local function makeUiMapPoint(mapID, x, y)
  local pointAPI = globalTable("UiMapPoint")
  if type(pointAPI) == "table" and type(pointAPI.CreateFromCoordinates) == "function" then
    local ok, point = pcall(pointAPI.CreateFromCoordinates, mapID, x, y)
    if ok and point ~= nil then return point end
  end
  local createVector = CreateVector2D
  if type(createVector) == "function" then
    local ok, vector = pcall(createVector, x, y)
    if ok and vector then
      return { uiMapID = mapID, position = vector }
    end
  end
  return { uiMapID = mapID, position = { x = x, y = y } }
end

function Compat:GetWaypoint()
  local cm = globalTable("C_Map")
  if not cm or type(cm.GetUserWaypoint) ~= "function" then return nil end
  local waypoint = call(cm.GetUserWaypoint)
  if type(waypoint) ~= "table" then return nil end
  local mapID = tonumber(waypoint.uiMapID or waypoint.mapID)
  local x, y = U.ParseVector(waypoint.position or waypoint)
  if not mapID or not x or not y then return nil end
  return { mapID = mapID, x = x, y = y }
end

function Compat:SetWaypoint(mapID, x, y)
  local cm = globalTable("C_Map")
  if not cm or type(cm.SetUserWaypoint) ~= "function" then return false end
  local map = tonumber(mapID)
  local nx = tonumber(x)
  local ny = tonumber(y)
  if not map or not nx or not ny then return false end
  local point = makeUiMapPoint(map, nx, ny)
  local ok, result = pcall(cm.SetUserWaypoint, point)
  if not ok then return false end
  return result ~= false
end

function Compat:ClearWaypoint()
  local cm = globalTable("C_Map")
  if not cm or type(cm.ClearUserWaypoint) ~= "function" then return false end
  local ok = pcall(cm.ClearUserWaypoint)
  return ok
end

function Compat:GetSuperTrackedQuestID()
  local cs = globalTable("C_SuperTrack")
  if not cs or type(cs.GetSuperTrackedQuestID) ~= "function" then return nil end
  return call(cs.GetSuperTrackedQuestID)
end

function Compat:SetSuperTrackedQuestID(questID)
  local cs = globalTable("C_SuperTrack")
  if not cs or type(cs.SetSuperTrackedQuestID) ~= "function" then return false end
  local ok = pcall(cs.SetSuperTrackedQuestID, questID)
  return ok
end

function Compat:SetSuperTrackedUserWaypoint(enabled)
  local cs = globalTable("C_SuperTrack")
  if not cs or type(cs.SetSuperTrackedUserWaypoint) ~= "function" then return false end
  local ok = pcall(cs.SetSuperTrackedUserWaypoint, enabled and true or false)
  return ok
end

function Compat:IsSuperTrackingUserWaypoint()
  local cs = globalTable("C_SuperTrack")
  if not cs or type(cs.IsSuperTrackingUserWaypoint) ~= "function" then return false end
  return call(cs.IsSuperTrackingUserWaypoint) == true
end

function Compat:IsInCombat()
  return call(UnitAffectingCombat, "player") == true
end

function Compat:After(delay, fn)
  local timer = globalTable("C_Timer")
  if type(timer) ~= "table" or type(timer.After) ~= "function" then return false end
  local ok = pcall(timer.After, delay, fn)
  return ok
end

function Compat:GetNavigationFrame()
  local cn = globalTable("C_Navigation")
  if not cn or type(cn.GetFrame) ~= "function" then return nil end
  return call(cn.GetFrame)
end

function Compat:NavigationHasScreenPosition(navFrame)
  local cn = globalTable("C_Navigation")
  if cn and type(cn.HasValidScreenPosition) == "function" then
    return call(cn.HasValidScreenPosition) == true
  end
  if navFrame and type(navFrame.HasValidScreenPosition) == "function" then
    local ok, value = pcall(navFrame.HasValidScreenPosition, navFrame)
    return ok and value == true
  end
  return false
end

function Compat:GetNavigationDistance()
  local cn = globalTable("C_Navigation")
  if cn and type(cn.GetDistance) == "function" then
    return call(cn.GetDistance)
  end
  return nil
end

function Compat:IsQuestFlaggedCompleted(questID)
  local cq = globalTable("C_QuestLog")
  if not cq or type(cq.IsQuestFlaggedCompleted) ~= "function" then return nil end
  return call(cq.IsQuestFlaggedCompleted, questID)
end

function Compat:GetQuestObjectives(questID)
  local cq = globalTable("C_QuestLog")
  if not cq or type(cq.GetQuestObjectives) ~= "function" then return nil end
  return call(cq.GetQuestObjectives, questID)
end

function Compat:GetLogIndexForQuestID(questID)
  local cq = globalTable("C_QuestLog")
  if not cq or type(cq.GetLogIndexForQuestID) ~= "function" then return nil end
  return call(cq.GetLogIndexForQuestID, questID)
end

function Compat:GetItemCount(itemID)
  local ci = globalTable("C_Item")
  if ci and type(ci.GetItemCount) == "function" then
    local count = call(ci.GetItemCount, itemID)
    if type(count) == "number" then return count end
  end
  if type(GetItemCount) == "function" then
    local count = call(GetItemCount, itemID)
    if type(count) == "number" then return count end
  end
  return 0
end

function Compat:GetQuestTitle(questID)
  local cq = globalTable("C_QuestLog")
  if not cq or type(cq.GetTitleForQuestID) ~= "function" then return nil end
  return call(cq.GetTitleForQuestID, questID)
end

function Compat:GetSelectedQuestID()
  local cq = globalTable("C_QuestLog")
  if not cq or type(cq.GetSelectedQuest) ~= "function" then return nil end
  local questID = call(cq.GetSelectedQuest)
  if type(questID) == "number" and questID > 0 then return questID end
  return nil
end

function Compat:GetQuestLogEntries()
  local cq = globalTable("C_QuestLog")
  if not cq or type(cq.GetNumQuestLogEntries) ~= "function" then return {} end
  local count = tonumber(call(cq.GetNumQuestLogEntries)) or 0
  if count > 500 then count = 500 end
  local entries = {}
  for index = 1, count do
    local questID
    if type(cq.GetQuestIDForLogIndex) == "function" then
      questID = call(cq.GetQuestIDForLogIndex, index)
    end
    if type(questID) ~= "number" and type(cq.GetInfo) == "function" then
      local info = call(cq.GetInfo, index)
      if type(info) == "table" then questID = info.questID end
    end
    if type(questID) == "number" and questID > 0 then
      entries[#entries + 1] = {
        index = index,
        questID = questID,
        title = self:GetQuestTitle(questID),
      }
    end
  end
  return entries
end

function Compat:GetQuestAPI()
  if self.questAPI then return self.questAPI end
  local api = {}
  api.IsQuestFlaggedCompleted = function(questID)
    return Compat:IsQuestFlaggedCompleted(questID)
  end
  api.GetQuestObjectives = function(questID)
    return Compat:GetQuestObjectives(questID)
  end
  api.GetLogIndexForQuestID = function(questID)
    return Compat:GetLogIndexForQuestID(questID)
  end
  api.GetItemCount = function(itemID)
    return Compat:GetItemCount(itemID)
  end
  self.questAPI = api
  return api
end

function Compat:GetNavAPI()
  if self.navAPI then return self.navAPI end
  local api = {}
  api.GetWaypoint = function() return Compat:GetWaypoint() end
  api.SetWaypoint = function(mapID, x, y) return Compat:SetWaypoint(mapID, x, y) end
  api.ClearWaypoint = function() return Compat:ClearWaypoint() end
  api.GetSuperTrackedQuestID = function() return Compat:GetSuperTrackedQuestID() end
  api.SetSuperTrackedQuestID = function(questID) return Compat:SetSuperTrackedQuestID(questID) end
  api.SetSuperTrackedUserWaypoint = function(value) return Compat:SetSuperTrackedUserWaypoint(value) end
  api.IsSuperTrackingUserWaypoint = function() return Compat:IsSuperTrackingUserWaypoint() end
  api.IsInCombat = function() return Compat:IsInCombat() end
  api.After = function(delay, fn) return Compat:After(delay, fn) end
  self.navAPI = api
  return api
end

function Compat:IsAddOnLoaded(addonName)
  local cAddOns = globalTable("C_AddOns")
  if cAddOns and type(cAddOns.IsAddOnLoaded) == "function" then
    return call(cAddOns.IsAddOnLoaded, addonName) == true
  end
  if type(IsAddOnLoaded) == "function" then
    return call(IsAddOnLoaded, addonName) == true
  end
  return false
end

function Compat:Summary()
  local c = self:GetCaps()
  local function yn(v) if v then return "有" end return "无" end
  return string.format("build=%s 地图=%s 路点=%s 超追踪=%s 导航=%s 任务目标=%s 物品=%s",
    tostring(c.build or 0),
    yn(c.getBestMapForUnit),
    yn(c.setUserWaypoint),
    yn(c.setSuperTrackedUserWaypoint),
    yn(c.navigationGetFrame),
    yn(c.getQuestObjectives),
    yn(c.getItemCount))
end

return Compat
