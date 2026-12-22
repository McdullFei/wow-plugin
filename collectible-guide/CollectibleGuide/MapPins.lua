-- CollectibleGuide: 世界地图自定义 Pin（复用原生用户路点图集）
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local U = ns.Util

local MapPins = {}
ns.MapPins = MapPins

MapPins.ATLAS_TRACKED = "Waypoint-MapPin-Tracked"
MapPins.ATLAS_UNTRACKED = "Waypoint-MapPin-Untracked"
MapPins.MAX_VISIBLE_PINS = 240

MapPins.enabled = false
MapPins.options = nil
MapPins.pins = {}
MapPins.hooked = false
MapPins.lastRefresh = nil

local function isFiniteNumber(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- 纯投影函数：返回相对 canvas TOPLEFT 的偏移与反向缩放。
function MapPins:GetPinPosition(entry, width, height, canvasScale)
  if type(entry) ~= "table" then return nil, nil, nil end
  local x = tonumber(entry.x)
  local y = tonumber(entry.y)
  local w = tonumber(width)
  local h = tonumber(height)
  local scale = tonumber(canvasScale)
  if not (isFiniteNumber(x) and isFiniteNumber(y) and isFiniteNumber(w) and isFiniteNumber(h)
      and isFiniteNumber(scale)) then
    return nil, nil, nil
  end
  if x < 0 or x > 100 or y < 0 or y > 100 or w <= 0 or h <= 0 or scale <= 0 then
    return nil, nil, nil
  end
  local px = w * (x / 100) * scale
  local py = -h * (y / 100) * scale
  return px, py, 1 / scale
end

-- 纯视觉函数：selected 优先，done 隐藏，picked/unknown 半透明标灰。
function MapPins:ComputePinVisual(entry, state, selected)
  local visual = {
    visible = true,
    atlas = self.ATLAS_UNTRACKED,
    alpha = 1,
    desaturated = false,
  }
  -- 已完成/用户禁用优先于选中状态：选中项也不应在完成后继续显示。
  if state == "done" or state == "disabled" then
    visual.visible = false
    return visual
  end
  if selected then
    visual.atlas = self.ATLAS_TRACKED
    visual.alpha = 1
    visual.desaturated = false
    return visual
  end
  if state == "picked" then
    visual.alpha = 0.45
    visual.desaturated = true
    return visual
  end
  if state == "unknown" or state == nil then
    visual.alpha = 0.6
    visual.desaturated = true
    return visual
  end
  return visual
end

-- 纯筛选函数：选中项优先且不受上限约束，正常条目按上限截断。
-- limit 为 nil 或 <= 0 时不限制正常条目。
function MapPins:CollectVisible(entries, stateFn, selectedFn, limit)
  if type(entries) ~= "table" then return {} end
  local max = tonumber(limit) or 0
  local selectedItems, normalItems = {}, {}
  for index = 1, #entries do
    local entry = entries[index]
    if type(entry) == "table" then
      local state = "unknown"
      if type(stateFn) == "function" then
        local ok, value = pcall(stateFn, entry)
        if ok and type(value) == "string" then state = value end
      end
      local selected = false
      if type(selectedFn) == "function" then
        local ok, value = pcall(selectedFn, entry)
        selected = ok and value == true
      end
      local visual = self:ComputePinVisual(entry, state, selected)
      if visual.visible then
        local item = { entry = entry, visual = visual, selected = selected, state = state }
        if selected then
          selectedItems[#selectedItems + 1] = item
        elseif max <= 0 or #normalItems < max then
          normalItems[#normalItems + 1] = item
        end
      end
    end
  end
  local out = {}
  for index = 1, #selectedItems do out[#out + 1] = selectedItems[index] end
  for index = 1, #normalItems do out[#out + 1] = normalItems[index] end
  return out
end

local function getCanvasWithSource()
  local wmf = WorldMapFrame
  if type(wmf) ~= "table" and type(wmf) ~= "userdata" then return nil, "none" end
  if type(wmf.GetCanvas) == "function" then
    local ok, canvas = pcall(wmf.GetCanvas, wmf)
    if ok and canvas then return canvas, "WorldMapFrame:GetCanvas" end
  end
  local container = wmf.ScrollContainer
  if container and container.Child then return container.Child, "ScrollContainer.Child" end
  if wmf.Child then return wmf.Child, "WorldMapFrame.Child" end
  return nil, "none"
end

local function getCanvas()
  return (getCanvasWithSource())
end

local function resolveDisplayedMapID()
  local wmf = WorldMapFrame
  if wmf then
    if type(wmf.GetMapID) == "function" then
      local ok, mapID = pcall(wmf.GetMapID, wmf)
      if ok and type(mapID) == "number" then return mapID, "WorldMapFrame:GetMapID" end
    end
    if type(wmf.mapID) == "number" then return wmf.mapID, "WorldMapFrame.mapID" end
  end
  local ok, mapID = pcall(function()
    return C_Map.GetBestMapForUnit("player")
  end)
  if ok and type(mapID) == "number" then return mapID, "C_Map.GetBestMapForUnit" end
  return nil, "none"
end

local function getDisplayedMapID()
  return (resolveDisplayedMapID())
end

local function hidePin(pin)
  if pin then pin:Hide() end
end

local function setPinTooltip(pin)
  local entry = pin.entry
  if not entry then return end
  local options = MapPins.options
  local state = "unknown"
  if options and options.getState then
    local ok, value = pcall(options.getState, entry)
    if ok and type(value) == "string" then state = value end
  end
  GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
  GameTooltip:AddLine(entry.label or entry.id or "采集点", 1, 1, 1)
  GameTooltip:AddLine(string.format("坐标：%s", U.FormatCoord(entry.x, entry.y)), 0.8, 0.8, 0.8)
  GameTooltip:AddLine(string.format("状态：%s", state), 0.8, 0.8, 0.8)
  GameTooltip:AddLine("左键：选中并创建用户路点", 0.6, 0.9, 0.6)
  GameTooltip:Show()
end

function MapPins:CreatePin()
  local canvas = getCanvas()
  if not canvas or type(CreateFrame) ~= "function" then return nil end
  local pin = CreateFrame("Button", nil, canvas)
  pin:SetSize(22, 22)
  pcall(pin.SetFrameStrata, pin, canvas:GetFrameStrata())
  pcall(pin.SetFrameLevel, pin, canvas:GetFrameLevel() + 2000)

  local texture = pin:CreateTexture(nil, "OVERLAY")
  texture:SetAllPoints(pin)
  pin.texture = texture

  pin:RegisterForClicks("LeftButtonUp")
  pin:SetScript("OnClick", function(self)
    local options = MapPins.options
    if options and options.onSelect and self.entry then
      pcall(options.onSelect, self.entry)
    end
  end)
  pin:SetScript("OnEnter", function(self)
    pcall(setPinTooltip, self)
  end)
  pin:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  return pin
end

function MapPins:AcquirePin(index)
  local pin = self.pins[index]
  if not pin then
    pin = self:CreatePin()
    if not pin then return nil end
    self.pins[index] = pin
  end
  return pin
end

function MapPins:Refresh()
  local diag = {
    enabled = self.enabled,
    hooked = self.hooked,
    canvas = false,
    canvasSource = "none",
    width = 0,
    height = 0,
    scale = 1,
    mapID = nil,
    mapSource = "none",
    entries = 0,
    visible = 0,
    rendered = 0,
    selected = nil,
    capped = 0,
    reason = "",
  }
  self.lastRefresh = diag

  if not self.enabled then
    for index = 1, #self.pins do hidePin(self.pins[index]) end
    diag.reason = "disabled"
    return diag
  end

  -- WorldMapFrame 可能晚于插件加载；每次刷新都补一次幂等挂接。
  self:HookMap()
  diag.hooked = self.hooked

  local canvas, canvasSource = getCanvasWithSource()
  local options = self.options
  if not canvas or not options or not options.getEntries then
    for index = 1, #self.pins do hidePin(self.pins[index]) end
    diag.reason = "no-canvas"
    if canvas then diag.reason = "no-options" end
    return diag
  end
  diag.canvas = true
  diag.canvasSource = canvasSource

  local mapID, mapSource = resolveDisplayedMapID()
  diag.mapID = mapID
  diag.mapSource = mapSource
  if not mapID then
    for index = 1, #self.pins do hidePin(self.pins[index]) end
    diag.reason = "no-map"
    return diag
  end

  local entries = {}
  local ok, value = pcall(options.getEntries, mapID)
  if ok and type(value) == "table" then entries = value end
  diag.entries = #entries
  if #entries == 0 then
    for index = 1, #self.pins do hidePin(self.pins[index]) end
    diag.reason = "no-entries"
    return diag
  end

  local width = canvas:GetWidth() or 0
  local height = canvas:GetHeight() or 0
  local canvasScale = canvas:GetScale() or 1
  diag.width = width
  diag.height = height
  diag.scale = canvasScale
  if width <= 0 or height <= 0 then
    for index = 1, #self.pins do hidePin(self.pins[index]) end
    diag.reason = "no-canvas-size"
    return diag
  end

  local visibleCandidates = 0
  for index = 1, #entries do
    local entry = entries[index]
    local state = "unknown"
    if type(options.getState) == "function" then
      local stateOK, stateValue = pcall(options.getState, entry)
      if stateOK and type(stateValue) == "string" then state = stateValue end
    end
    local selected = false
    if type(options.isSelected) == "function" then
      local selectedOK, selectedValue = pcall(options.isSelected, entry)
      selected = selectedOK and selectedValue == true
    end
    if selected and type(entry) == "table" then diag.selected = entry.id end
    if self:ComputePinVisual(entry, state, selected).visible then
      visibleCandidates = visibleCandidates + 1
    end
  end

  local visible = self:CollectVisible(entries, options.getState, options.isSelected,
    self.MAX_VISIBLE_PINS)
  diag.visible = #visible
  diag.capped = math.max(0, visibleCandidates - #visible)
  if #visible == 0 then
    for index = 1, #self.pins do hidePin(self.pins[index]) end
    diag.reason = "all-hidden"
    return diag
  end

  local used = 0
  local pinError = nil
  for index = 1, #visible do
    local item = visible[index]
    local entry = item.entry
    local visual = item.visual
    local px, py, pinScale = self:GetPinPosition(entry, width, height, canvasScale)
    if px and py then
      used = used + 1
      local pin = self:AcquirePin(used)
      if pin then
        local pinOK, err = pcall(function()
          pin.entry = entry
          pin:ClearAllPoints()
          pin:SetPoint("CENTER", canvas, "TOPLEFT", px, py)
          pin:SetScale(pinScale or 1)
          pin:SetAlpha(visual.alpha or 1)
          pin:Show()
          if pin.texture then
            pcall(pin.texture.SetAtlas, pin.texture, visual.atlas, true)
            pcall(pin.texture.SetDesaturated, pin.texture, visual.desaturated)
          end
        end)
        if not pinOK then
          used = used - 1
          pinError = tostring(err)
          break
        end
      else
        pinError = "CreateFrame 不可用"
        break
      end
    end
  end

  for index = used + 1, #self.pins do hidePin(self.pins[index]) end
  diag.rendered = used
  if pinError then
    diag.reason = "pin-error"
    diag.error = pinError
  elseif used == 0 then
    diag.reason = "no-position"
  elseif used < #visible then
    diag.reason = "partial-render"
  else
    diag.reason = "ok"
  end
  return diag
end

function MapPins:GetDiagnostics()
  return self.lastRefresh
end

function MapPins:GetDisplayedMapID()
  return (resolveDisplayedMapID())
end

function MapPins:HookMap()
  if self.hooked then return end
  local wmf = WorldMapFrame
  if not wmf then return end
  local refresh = function() pcall(MapPins.Refresh, MapPins) end

  if type(hooksecurefunc) == "function" then
    pcall(hooksecurefunc, wmf, "OnShow", refresh)
    pcall(hooksecurefunc, wmf, "OnHide", refresh)
    local methods = { "SetMapID", "SetMap", "SetMapByID", "SetCanvasScale" }
    for index = 1, #methods do
      local method = methods[index]
      if type(wmf[method]) == "function" then
        pcall(hooksecurefunc, wmf, method, refresh)
      end
    end
  end
  if type(wmf.HookScript) == "function" then
    local scripts = {
      "OnShow", "OnHide",
      "OnMapChanged", "OnCanvasScaleChanged", "OnCanvasSizeChanged",
    }
    for index = 1, #scripts do
      pcall(wmf.HookScript, wmf, scripts[index], refresh)
    end
  end
  self.hooked = true
end

function MapPins:Init(options)
  self.options = type(options) == "table" and options or nil
  return self
end

function MapPins:Enable()
  if self.enabled then return true end
  self.enabled = true
  self:HookMap()
  self:Refresh()
  return true
end

function MapPins:Disable()
  self.enabled = false
  for index = 1, #self.pins do hidePin(self.pins[index]) end
  if type(self.lastRefresh) == "table" then
    self.lastRefresh.enabled = false
    self.lastRefresh.reason = "disabled"
    self.lastRefresh.visible = 0
    self.lastRefresh.rendered = 0
  end
end

return MapPins
