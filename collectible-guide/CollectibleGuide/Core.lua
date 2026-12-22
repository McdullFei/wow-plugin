-- CollectibleGuide: 命名空间、DB 默认值、事件泵与模块初始化
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

ns.version = "0.2.3"

local Core = {}
ns.Core = Core

Core.initialized = false
Core.eventFrame = nil
Core.refreshToken = 0
Core.pendingRun = nil
Core.pendingDelay = 0
Core.pendingElapsed = 0

function ns:Print(message)
  local text = "|cff33ff99CollectibleGuide|r " .. tostring(message)
  local chat = DEFAULT_CHAT_FRAME
  if chat and type(chat.AddMessage) == "function" then
    local ok = pcall(chat.AddMessage, chat, text)
    if ok then return end
  end
  print(text)
end

function ns:Debug(message)
  local db = ns.db
  if db and db.debug then
    self:Print("|cff888888[debug]|r " .. tostring(message))
  end
end

local function ensureTable(value)
  if type(value) ~= "table" then return {} end
  return value
end

local function applyAccountDefaults(db)
  if db.version == nil then db.version = 1 end
  if db.enabled == nil then db.enabled = true end
  if db.showMapPins == nil then db.showMapPins = true end
  if db.showScreenMarker == nil then db.showScreenMarker = true end
  if db.useNativeWaypoint == nil then db.useNativeWaypoint = true end
  if db.debug == nil then db.debug = false end
  if db.hideCompleted == nil then db.hideCompleted = true end
  if db.markerStyle == nil then db.markerStyle = "arrow" end
  if db.datasetVersion == nil then db.datasetVersion = 1 end
  db.userEntries = ensureTable(db.userEntries)
  db.hiddenBuiltin = ensureTable(db.hiddenBuiltin)
end

local function applyCharacterDefaults(charDB)
  charDB.completed = ensureTable(charDB.completed)
  if charDB.selected ~= nil and type(charDB.selected) ~= "string" then
    charDB.selected = nil
  end
end

function Core:SetupModules()
  local db = ns.db
  local charDB = ns.charDB

  ns.Compat:Probe()

  ns.Store:Init(db, charDB, ns.Compat:GetCharacterKey(), function()
    return ns.Compat:GetTime()
  end)
  ns.Store:SetBuiltinProvider(function()
    return ns.Data:GetBuiltin()
  end, function(entryID)
    return ns.Data:GetBuiltinByID(entryID)
  end)
  ns.Store:SetBuiltinMapProvider(function(mapID)
    return ns.Data:GetBuiltinForMap(mapID)
  end)

  ns.Progress:Init(ns.Compat:GetQuestAPI())
  ns.Store:SetStateResolver(function(entry)
    local state = ns.Progress:Resolve(entry)
    -- 内置数据来自第三方聚合，物品/任务关联可能缺项；未知时仍应给出指引。
    -- 用户手记/无任务数据的条目同理。
    if state == "unknown"
        and (entry.source == "builtin" or (not entry.questID and not entry.itemID)) then
      return "available"
    end
    return state
  end)

  ns.Nav:Init(ns.Compat:GetNavAPI(), db)

  ns.MapPins:Init({
    getEntries = function(mapID)
      return ns.Store:GetAllEntries({ mapID = mapID })
    end,
    getState = function(entry)
      return ns.Store:GetState(entry)
    end,
    isSelected = function(entry)
      local selected = ns.Store:GetSelected()
      return selected ~= nil and selected.id == entry.id
    end,
    onSelect = function(entry)
      ns.Commands:Pin(entry)
    end,
  })

  ns.ScreenMarker:Init({
    getSelected = function()
      return ns.Store:GetSelected()
    end,
    getState = function(entry)
      return ns.Store:GetState(entry)
    end,
    getCurrentMapID = function()
      return ns.Compat:GetCurrentMapID()
    end,
    getPlayerPosition = function(mapID)
      return ns.Compat:GetPlayerPosition(mapID)
    end,
    hasNavigationPosition = function(navFrame)
      return ns.Compat:NavigationHasScreenPosition(navFrame)
    end,
    getNavigationDistance = function()
      return ns.Compat:GetNavigationDistance()
    end,
  })

  ns.Commands:Init({
    db = db,
    data = ns.Data,
    store = ns.Store,
    progress = ns.Progress,
    nav = ns.Nav,
    mapPins = ns.MapPins,
    screenMarker = ns.ScreenMarker,
    compat = ns.Compat,
    probe = ns.Probe,
    diagnostics = ns.Diagnostics,
  })
end

function Core:RefreshVisuals()
  if not self.initialized then return end
  local db = ns.db
  if not db then return end
  if not db.enabled then
    pcall(ns.MapPins.Disable, ns.MapPins)
    pcall(ns.ScreenMarker.Disable, ns.ScreenMarker)
    return
  end
  if db.showMapPins == false then
    pcall(ns.MapPins.Disable, ns.MapPins)
  else
    pcall(ns.MapPins.Enable, ns.MapPins)
    pcall(ns.MapPins.Refresh, ns.MapPins)
  end
  if db.showScreenMarker == false then
    pcall(ns.ScreenMarker.Disable, ns.ScreenMarker)
  else
    pcall(ns.ScreenMarker.Enable, ns.ScreenMarker)
    pcall(ns.ScreenMarker.Update, ns.ScreenMarker)
  end
end

function Core:RefreshAll()
  if not self.initialized then return end
  pcall(ns.Progress.Invalidate, ns.Progress)
  self:RefreshVisuals()
end

function Core:ScheduleRefresh(delay)
  if not self.initialized then return end
  local wait = tonumber(delay) or 0.2
  self.refreshToken = self.refreshToken + 1
  local token = self.refreshToken
  local function run()
    if token ~= Core.refreshToken then return end
    Core:RefreshAll()
  end
  if ns.Compat:After(wait, run) then return end
  -- 无 C_Timer 时退化为事件帧低频 OnUpdate，不逐帧查询地图。
  self.pendingRun = run
  self.pendingDelay = wait
  self.pendingElapsed = 0
end

local RUNTIME_EVENTS = {
  "PLAYER_ENTERING_WORLD",
  "ZONE_CHANGED",
  "ZONE_CHANGED_INDOORS",
  "ZONE_CHANGED_NEW_AREA",
  "QUEST_LOG_UPDATE",
  "QUEST_WATCH_LIST_CHANGED",
  "QUEST_POI_UPDATE",
  "QUEST_ACCEPTED",
  "QUEST_REMOVED",
  "QUEST_TURNED_IN",
  "BAG_UPDATE_DELAYED",
  "PLAYERBANKSLOTS_CHANGED",
  "BANKFRAME_OPENED",
  "USER_WAYPOINT_UPDATED",
  "SUPER_TRACKING_CHANGED",
  "NAVIGATION_FRAME_CREATED",
  "NAVIGATION_FRAME_DESTROYED",
  "NAVIGATION_DESTINATION_REACHED",
  "WORLD_MAP_OPEN",
  "WORLD_MAP_CLOSE",
  "DISPLAY_SIZE_CHANGED",
  "UI_SCALE_CHANGED",
}

function Core:RegisterRuntimeEvents()
  if not self.eventFrame then return end
  for index = 1, #RUNTIME_EVENTS do
    pcall(self.eventFrame.RegisterEvent, self.eventFrame, RUNTIME_EVENTS[index])
  end
end

function Core:HandleRuntimeEvent(event)
  if event == "USER_WAYPOINT_UPDATED" or event == "SUPER_TRACKING_CHANGED" then
    pcall(ns.MapPins.Refresh, ns.MapPins)
    pcall(ns.ScreenMarker.Update, ns.ScreenMarker)
    return
  end
  if event == "NAVIGATION_FRAME_CREATED" or event == "NAVIGATION_FRAME_DESTROYED"
      or event == "NAVIGATION_DESTINATION_REACHED" then
    pcall(ns.ScreenMarker.Update, ns.ScreenMarker)
    return
  end
  if event == "WORLD_MAP_OPEN" or event == "WORLD_MAP_CLOSE" then
    pcall(ns.MapPins.Refresh, ns.MapPins)
    pcall(ns.ScreenMarker.Update, ns.ScreenMarker)
    if event == "WORLD_MAP_OPEN" then
      -- 画布可能尚未完成布局；延迟再刷一次，避免首次打开地图时放弃渲染。
      self:ScheduleRefresh(0.15)
    end
    return
  end
  if event == "DISPLAY_SIZE_CHANGED" or event == "UI_SCALE_CHANGED" then
    pcall(ns.MapPins.Refresh, ns.MapPins)
    pcall(ns.ScreenMarker.Update, ns.ScreenMarker)
    return
  end
  self:ScheduleRefresh(0.35)
end

function Core:Initialize()
  if self.initialized then return end

  if type(CollectibleGuideDB) ~= "table" then
    CollectibleGuideDB = {}
  end
  if type(CollectibleGuideCharDB) ~= "table" then
    CollectibleGuideCharDB = {}
  end

  local db = CollectibleGuideDB
  local charDB = CollectibleGuideCharDB
  applyAccountDefaults(db)
  applyCharacterDefaults(charDB)
  ns.db = db
  ns.charDB = charDB

  self:SetupModules()
  self:RegisterRuntimeEvents()
  self.initialized = true

  ns:Print(string.format("v%s 已加载：/cg help 查看命令，/cg probe 运行实机探针。",
    tostring(ns.version)))
  self:ScheduleRefresh(0.2)
end

function Core:OnEvent(event, ...)
  if event == "ADDON_LOADED" then
    local addonName = ...
    if addonName == ADDON_NAME then
      self:Initialize()
    end
    return
  end

  if event == "PLAYER_LOGIN" then
    self:Initialize()
    return
  end

  if not self.initialized then return end
  self:HandleRuntimeEvent(event)
end

local function createEventFrame()
  if type(CreateFrame) ~= "function" then return nil end
  local frame = CreateFrame("Frame")
  if not frame then return nil end
  pcall(frame.RegisterEvent, frame, "ADDON_LOADED")
  pcall(frame.RegisterEvent, frame, "PLAYER_LOGIN")
  frame:SetScript("OnEvent", function(_, event, ...)
    Core:OnEvent(event, ...)
  end)
  frame:SetScript("OnUpdate", function(_, elapsed)
    if not Core.pendingRun then return end
    Core.pendingElapsed = Core.pendingElapsed + (elapsed or 0)
    if Core.pendingElapsed < Core.pendingDelay then return end
    local run = Core.pendingRun
    Core.pendingRun = nil
    pcall(run)
  end)
  return frame
end

Core.eventFrame = createEventFrame()

return Core
