-- CollectibleGuide: 用户路点快照/恢复与超追踪（全部 API 经 pcall 保护）
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local U = ns.Util

local Nav = {}
ns.Nav = Nav

Nav.api = nil
Nav.db = nil
Nav.active = nil
Nav.original = nil
Nav.ours = nil
Nav.originalQuestID = nil

local function safeCall(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, result = pcall(fn, ...)
  if ok then return result end
  return nil
end

local function near(a, b)
  return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= 0.0001
end

local function normalizeWaypoint(value)
  if type(value) ~= "table" then return nil end
  local mapID = tonumber(value.mapID or value.uiMapID)
  local x, y = U.ParseVector(value)
  if not mapID or not x or not y then return nil end
  return { mapID = mapID, x = x, y = y }
end

local function waypointEqual(a, b)
  if not a or not b then return false end
  return a.mapID == b.mapID and near(a.x, b.x) and near(a.y, b.y)
end

function Nav:Init(api, db)
  self.api = type(api) == "table" and api or {}
  self.db = type(db) == "table" and db or {}
  self.active = nil
  self.original = nil
  self.ours = nil
  self.originalQuestID = nil
  return self
end

function Nav:GetWaypoint()
  return normalizeWaypoint(safeCall(self.api and self.api.GetWaypoint))
end

function Nav:IsInCombat()
  if not self.api or type(self.api.IsInCombat) ~= "function" then return false end
  local result = safeCall(self.api.IsInCombat)
  return result == true
end

function Nav:SetWaypoint(waypoint)
  if not waypoint or not self.api or type(self.api.SetWaypoint) ~= "function" then
    return false
  end
  local ok, result = pcall(self.api.SetWaypoint, waypoint.mapID, waypoint.x, waypoint.y)
  if not ok or result == false then return false end
  return true
end

function Nav:ScheduleSuperTrack(attemptsLeft)
  if self:IsInCombat() then return end
  if not self.api or type(self.api.After) ~= "function" then return end
  pcall(self.api.After, 0, function()
    self:ApplySuperTrack(attemptsLeft)
  end)
end

function Nav:ApplySuperTrack(attemptsLeft)
  if self:IsInCombat() then return end
  if not self.api or type(self.api.SetSuperTrackedUserWaypoint) ~= "function" then return end
  pcall(self.api.SetSuperTrackedUserWaypoint, true)
  if type(self.api.IsSuperTrackingUserWaypoint) ~= "function" then return end
  local tracked = safeCall(self.api.IsSuperTrackingUserWaypoint)
  if tracked ~= true and (attemptsLeft or 0) > 0 then
    self:ScheduleSuperTrack(attemptsLeft - 1)
  end
end

function Nav:SetEntry(entry)
  if type(entry) ~= "table" then return false end
  if self.active or self.ours or self.original then
    self:Clear()
  end

  self.active = entry

  if not self.db or self.db.useNativeWaypoint == false then
    return true
  end

  local x = tonumber(entry.x)
  local y = tonumber(entry.y)
  local mapID = tonumber(entry.mapID)
  if not mapID or not x or not y then
    self.active = nil
    return false
  end
  x = U.Clamp(x / 100, 0, 1)
  y = U.Clamp(y / 100, 0, 1)

  if not self.api or type(self.api.SetWaypoint) ~= "function" then
    -- 没有路点 API 时仍保留选中目标，屏幕方向提示可独立工作。
    return true
  end

  self.original = self:GetWaypoint()
  self.originalQuestID = safeCall(self.api.GetSuperTrackedQuestID)

  local waypoint = { mapID = mapID, x = x, y = y }
  if not self:SetWaypoint(waypoint) then
    self.original = nil
    self.originalQuestID = nil
    self.active = nil
    return false
  end

  self.ours = waypoint
  self:ScheduleSuperTrack(1)
  return true
end

function Nav:Clear()
  local hadOurs = self.ours ~= nil
  local original = self.original
  local originalQuestID = self.originalQuestID

  if hadOurs and self.db and self.db.useNativeWaypoint ~= false then
    local current = self:GetWaypoint()
    -- 只有当前路点仍是本插件设置的那个，才撤销路点与超追踪；
    -- 用户手动改成别的路点后，保留其路点与当前追踪状态。
    if waypointEqual(current, self.ours) then
      if original then
        self:SetWaypoint(original)
      elseif self.api and type(self.api.ClearWaypoint) == "function" then
        pcall(self.api.ClearWaypoint)
      end
      if self.api and type(self.api.SetSuperTrackedUserWaypoint) == "function" then
        pcall(self.api.SetSuperTrackedUserWaypoint, false)
      end
      if originalQuestID ~= nil and self.api and type(self.api.SetSuperTrackedQuestID) == "function" then
        pcall(self.api.SetSuperTrackedQuestID, originalQuestID)
      end
    end
  end

  self.active = nil
  self.original = nil
  self.ours = nil
  self.originalQuestID = nil
  return true
end

return Nav
