-- CollectibleGuide: 屏幕方向提示（优先贴合原生导航帧，缺失时回退屏幕边缘箭头）
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local U = ns.Util

local ScreenMarker = {}
ns.ScreenMarker = ScreenMarker

ScreenMarker.enabled = false
ScreenMarker.frame = nil
ScreenMarker.options = nil
ScreenMarker.accumulator = 0

-- 纯函数：同地图时把地图坐标差转为屏幕方向（y 向上为正）。
function ScreenMarker:GetFallbackVector(entry, playerX, playerY, currentMapID)
  if type(entry) ~= "table" then return nil, nil end
  local targetMap = tonumber(entry.mapID)
  local mapID = tonumber(currentMapID)
  if not targetMap or not mapID or targetMap ~= mapID then return nil, nil end
  local px = tonumber(playerX)
  local py = tonumber(playerY)
  local tx = tonumber(entry.x)
  local ty = tonumber(entry.y)
  if not (px and py and tx and ty) then return nil, nil end
  local dx, dy = U.MapDelta(px, py, tx / 100, ty / 100)
  if not dx or not dy then return nil, nil end
  if dx == 0 and dy == 0 then return nil, nil end
  return dx, dy
end

local function isWorldMapShown()
  local wmf = WorldMapFrame
  if not wmf or type(wmf.IsShown) ~= "function" then return false end
  local ok, shown = pcall(wmf.IsShown, wmf)
  return ok and shown == true
end

local function getNavigationFrame()
  if type(C_Navigation) ~= "table" or type(C_Navigation.GetFrame) ~= "function" then
    return nil
  end
  local ok, frame = pcall(C_Navigation.GetFrame)
  if ok then return frame end
  return nil
end

local function navigationHasPosition(navFrame)
  if not navFrame or type(navFrame.HasValidScreenPosition) ~= "function" then return false end
  local ok, value = pcall(navFrame.HasValidScreenPosition, navFrame)
  return ok and value == true
end

function ScreenMarker:CreateFrame()
  if type(CreateFrame) ~= "function" or not UIParent then return nil end
  local frame = CreateFrame("Frame", "CollectibleGuideScreenMarker", UIParent)
  frame:SetSize(44, 44)
  pcall(frame.SetFrameStrata, frame, "HIGH")
  frame:Hide()

  local texture = frame:CreateTexture(nil, "OVERLAY")
  texture:SetAllPoints(frame)
  pcall(texture.SetAtlas, texture, "Navigation-Tracked-Arrow", true)
  frame.texture = texture

  local beam = frame:CreateTexture(nil, "ARTWORK")
  beam:SetColorTexture(0.2, 1, 0.45, 0.18)
  beam:SetPoint("BOTTOM", frame, "TOP", 0, 4)
  beam:SetSize(4, 110)
  beam:Hide()
  frame.beam = beam

  frame:SetScript("OnUpdate", function(_, elapsed)
    ScreenMarker.accumulator = ScreenMarker.accumulator + (elapsed or 0)
    if ScreenMarker.accumulator < 0.1 then return end
    ScreenMarker.accumulator = 0
    pcall(ScreenMarker.Update, ScreenMarker)
  end)
  return frame
end

function ScreenMarker:Update()
  if not self.enabled or not self.frame then return end
  local options = self.options
  local entry = options and options.getSelected and options.getSelected() or nil
  if type(entry) ~= "table" then
    self.frame:Hide()
    return
  end

  local state = "unknown"
  if type(options.getState) == "function" then
    local ok, value = pcall(options.getState, entry)
    if ok and type(value) == "string" then state = value end
  end
  if state == "done" or state == "picked" or state == "disabled" then
    self.frame:Hide()
    return
  end
  if state == "unknown" then
    self.frame:Hide()
    return
  end
  if isWorldMapShown() then
    self.frame:Hide()
    return
  end

  local navFrame = getNavigationFrame()
  if navFrame and navigationHasPosition(navFrame) then
    self.frame:ClearAllPoints()
    self.frame:SetPoint("CENTER", navFrame, "CENTER", 0, 0)
    pcall(self.frame.SetRotation, self.frame, 0)
    self.frame:SetAlpha(1)
    if self.frame.beam then self.frame.beam:Show() end
    self.frame:Show()
    return
  end

  if self.frame.beam then self.frame.beam:Hide() end

  local mapID = nil
  if type(options.getCurrentMapID) == "function" then
    local ok, value = pcall(options.getCurrentMapID)
    if ok then mapID = tonumber(value) end
  end
  local px, py
  if type(options.getPlayerPosition) == "function" and mapID then
    local ok, x, y = pcall(options.getPlayerPosition, mapID)
    if ok then px, py = x, y end
  end
  local dx, dy = self:GetFallbackVector(entry, px, py, mapID)
  if not dx or not dy then
    self.frame:Hide()
    return
  end

  local uiWidth = UIParent:GetWidth() or 0
  local uiHeight = UIParent:GetHeight() or 0
  if uiWidth <= 0 or uiHeight <= 0 then
    self.frame:Hide()
    return
  end
  local cx = uiWidth / 2
  local cy = uiHeight / 2
  local ex, ey, angle = U.ComputeEdgePoint(cx, cy, uiWidth, uiHeight, 70, cx + dx * 1000, cy + dy * 1000)
  if not ex or not ey then
    self.frame:Hide()
    return
  end

  self.frame:ClearAllPoints()
  self.frame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", ex, ey)
  pcall(self.frame.SetRotation, self.frame, (angle or 0) - math.pi / 2)
  self.frame:SetAlpha(1)
  self.frame:Show()
end

function ScreenMarker:Init(options)
  self.options = type(options) == "table" and options or nil
  return self
end

function ScreenMarker:Enable()
  if not self.frame then
    self.frame = self:CreateFrame()
  end
  if not self.frame then return false end
  self.enabled = true
  pcall(self.Update, self)
  return true
end

function ScreenMarker:Disable()
  self.enabled = false
  if self.frame then self.frame:Hide() end
end

function ScreenMarker:Clear()
  if self.frame then self.frame:Hide() end
end

return ScreenMarker
