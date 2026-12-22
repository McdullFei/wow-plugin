-- 离线回归测试：A2 布局后视觉重排 + EditMode/taint 安全 + 原生块链不变性
-- 通过 mock 贴近真实的 Blizzard ObjectiveTrackerModule 布局流程与 EditMode
-- InvokeOnAnyEditModeSystemAnchorChanged → secureexecuterange → ObjectiveTrackerFrame:Update 链路，
-- 在 SetPoint 中按客户端规则做依赖环检测并抛出同款报错。
--
-- 运行方式与其它测试一致：加载真实的 SortEngine / QuestData / TrackerAdapter 源码，
-- mock WoW API 与模块布局生命周期。

local ns = {
  db = { enabled = true, debug = false, respectBlizzardTopPriority = false },
}
local caps = {}
ns.Compat = {
  caps = caps,
  GetCaps = function() return caps end,
}
ns.Print = function() end
ns.Debug = function() end

local function loadAddon(path)
  local chunk = assert(loadfile(path))
  chunk("TaskTrackingSort", ns)
end

loadAddon("TaskTrackingSort/SortEngine.lua")
loadAddon("TaskTrackingSort/QuestData.lua")
loadAddon("TaskTrackingSort/TrackerAdapter.lua")

local E = assert(ns.SortEngine, "SortEngine 未加载")
local QD = assert(ns.QuestData, "QuestData 未加载")
local Adapter = assert(ns.Adapter, "TrackerAdapter 未加载")

local checks = 0
local failures = 0

local function check(cond, msg)
  checks = checks + 1
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  end
end

----------------------------------------------------------------
-- Mock WoW 数据/API
----------------------------------------------------------------

local mapInfos = {
  [1] = { name = "Continent", mapType = 2, parentMapID = 0 },
  [100] = { name = "ZoneA", mapType = 3, parentMapID = 1 },
  [101] = { name = "CaveA", mapType = 5, parentMapID = 100 },
  [200] = { name = "ZoneB", mapType = 3, parentMapID = 1 },
}

local currentMapID = 100
local isOnMapResults = {}
local difficultyLevels = {}
local questTitles = {}
local watchedIDs = {}
local superTrackedQuestID = nil

local colorTables = {
  grey = { r = 0.6, g = 0.6, b = 0.6 },
  green = { r = 0.2, g = 0.9, b = 0.2 },
  yellow = { r = 0.9, g = 0.8, b = 0.2 },
  orange = { r = 0.9, g = 0.5, b = 0.1 },
  red = { r = 0.9, g = 0.2, b = 0.2 },
}

local colorByLevel = {
  [40] = colorTables.grey,
  [55] = colorTables.green,
  [60] = colorTables.yellow,
  [65] = colorTables.orange,
  [70] = colorTables.red,
}

C_Map = {
  GetBestMapForUnit = function()
    return currentMapID
  end,
  GetMapInfo = function(mapID)
    return mapInfos[mapID]
  end,
}

C_SuperTrack = {
  GetSuperTrackedQuestID = function()
    return superTrackedQuestID
  end,
}

C_QuestLog = {
  GetNumQuestLogEntries = function()
    return 20, 20
  end,
  GetQuestsOnMap = function()
    return {}
  end,
  GetQuestDifficultyLevel = function(questID)
    return difficultyLevels[questID]
  end,
  IsOnMap = function(questID)
    return isOnMapResults[questID]
  end,
  GetTitleForQuestID = function(questID)
    return questTitles[questID]
  end,
  GetNumQuestWatches = function()
    return #watchedIDs
  end,
  GetQuestIDForQuestWatchIndex = function(index)
    return watchedIDs[index]
  end,
}

QuestDifficultyColors = {
  standard = colorTables.green,
  difficult = colorTables.yellow,
  verydifficult = colorTables.orange,
  impossible = colorTables.red,
  trivial = colorTables.grey,
}

GetQuestDifficultyColor = function(level)
  return colorByLevel[level]
end

UnitEffectiveLevel = function()
  return 60
end
UnitLevel = function()
  return 60
end
UnitQuestTrivialLevelRange = function()
  return 5
end

local function probeCaps()
  caps.questIsOnMap = true
  caps.getQuestsOnMap = true
  caps.getQuestDifficultyLevel = true
  caps.getQuestDifficultyColor = true
  caps.getQuestLogInfo = false
  caps.getLogIndexForQuestID = false
  caps.getQuestUiMapID = false
  caps.taskQuestZoneID = false
  caps.superTrackQuestID = true
  caps.colorScheme = "modern"
  ns.Compat.caps = caps
end
probeCaps()

----------------------------------------------------------------
-- Mock 计时器 / hooksecurefunc / EditMode secureexecuterange
----------------------------------------------------------------

local timers = {}

local function resetTimers()
  timers = {}
end

C_Timer = {
  After = function(delay, fn)
    local key = tostring(delay)
    timers[key] = timers[key] or {}
    table.insert(timers[key], fn)
    return true
  end,
}

local function pendingTimers(delay)
  local list = timers[tostring(delay)]
  return list and #list or 0
end

local function flushTimers(delay)
  local key = tostring(delay)
  local list = timers[key]
  if not list or #list == 0 then return 0 end
  timers[key] = {}
  local n = 0
  for i = 1, #list do
    n = n + 1
    list[i]()
  end
  return n
end

local secureHooks = {}

hooksecurefunc = function(owner, key, fn)
  local orig = owner[key]
  if type(orig) ~= "function" then
    error("hooksecurefunc target missing: " .. tostring(key), 0)
  end
  secureHooks[#secureHooks + 1] = { owner = owner, key = key, fn = fn }
  owner[key] = function(...)
    local a, b, c, d, e, f = orig(...)
    fn(...)
    return a, b, c, d, e, f
  end
end

local inSecureRange = false
local taintedByPlugin = false
local securePluginCalls = 0

local function simulateAuraAccess()
  if taintedByPlugin then
    error("GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'", 0)
  end
end

secureexecuterange = function(list, fn)
  for i = 1, #list do
    fn(i, list[i])
  end
end

-- 将插件公开方法包一层：用于捕获是否在 secureexecuterange 回调栈里同步执行插件代码。
local function installTaintSpy()
  local names = {
    "SortInfos", "InstallA1", "InstallA2", "ScheduleReorderRetry", "ReorderBlocks",
    "RunReorderGuarded", "HandleDeferredUpdate", "RequestRefresh", "CheckMapChange",
    "TryInstall", "SetEnabled", "InstallCachedGuard",
    "StartVisualWatch", "TickVisualWatch",
    "RestoreNativeVisualOrder", "ScheduleRestoreRetry",
  }
  for i = 1, #names do
    local name = names[i]
    local orig = Adapter[name]
    if type(orig) == "function" and not Adapter.__taintSpyInstalled then
      Adapter[name] = function(...)
        if inSecureRange then
          taintedByPlugin = true
          securePluginCalls = securePluginCalls + 1
        end
        return orig(...)
      end
    end
  end
  Adapter.__taintSpyInstalled = true
end

local function newEditModeManager(trackerUpdate)
  local manager = {
    editModeActive = false,
    registeredSystemFrames = {},
  }
  manager.registeredSystemFrames[1] = {
    OnAnyEditModeSystemAnchorChanged = function()
      trackerUpdate()
    end,
  }
  function manager:IsEditModeActive()
    return self.editModeActive == true
  end
  function manager:InvokeOnAnyEditModeSystemAnchorChanged(force)
    inSecureRange = true
    taintedByPlugin = false
    local ok, err = pcall(function()
      secureexecuterange(self.registeredSystemFrames, function(index, systemFrame)
        systemFrame:OnAnyEditModeSystemAnchorChanged(index, systemFrame)
      end)
    end)
    if ok then
      local auraOk, auraErr = pcall(simulateAuraAccess)
      if not auraOk then
        ok = false
        err = auraErr
      end
    end
    inSecureRange = false
    if not ok then
      error(err, 0)
    end
  end
  function manager:UpdateLayoutInfo()
    self:InvokeOnAnyEditModeSystemAnchorChanged(true)
  end
  function manager:OnUpdate()
    self:InvokeOnAnyEditModeSystemAnchorChanged()
  end
  function manager:ExitEditMode()
    self.editModeActive = false
    self:InvokeOnAnyEditModeSystemAnchorChanged(true)
  end
  return manager
end

----------------------------------------------------------------
-- Mock Frame（含 SetPoint 依赖环检测，报错文案与客户端一致）
----------------------------------------------------------------

local frameDependsOn

frameDependsOn = function(frame, target, seen)
  if frame == nil then return false end
  if frame == target then return true end
  if type(frame) ~= "table" then return false end
  local pts = rawget(frame, "__points")
  if type(pts) ~= "table" then return false end
  seen = seen or {}
  if seen[frame] then return false end
  seen[frame] = true
  for i = 1, #pts do
    local rel = pts[i].relativeTo
    if rel == target then return true end
    if frameDependsOn(rel, target, seen) then return true end
  end
  return false
end

local FrameProto = {}

function FrameProto:ClearAllPoints()
  self.__points = {}
  self.__clearCalls = (self.__clearCalls or 0) + 1
end

function FrameProto:GetNumPoints()
  return #(self.__points or {})
end

function FrameProto:GetPoint(index)
  local p = self.__points and self.__points[index]
  if not p then return nil end
  return p.point, p.relativeTo, p.relativePoint, p.x, p.y
end

function FrameProto:SetPoint(point, relativeTo, relativePoint, x, y)
  self.__setPointCalls = (self.__setPointCalls or 0) + 1
  if type(relativeTo) == "number" then
    x = relativeTo
    y = relativePoint
    relativeTo = self.__parent
    relativePoint = point
  elseif relativeTo == nil then
    relativeTo = self.__parent
    relativePoint = point
    x = 0
    y = 0
  elseif type(relativeTo) == "string" then
    relativePoint = relativeTo
    relativeTo = self.__parent
    x = 0
    y = 0
  elseif relativePoint == nil then
    relativePoint = point
    x = x or 0
    y = y or 0
  end
  x = x or 0
  y = y or 0
  if point == nil then point = "CENTER" end

  if relativeTo == self or frameDependsOn(relativeTo, self) then
    local msg = "Action[SetPoint] failed because[Cannot anchor to a region dependent on it]: attempted from: Frame:SetPoint."
    self.__lastSetPointError = msg
    error(msg, 0)
  end

  local pts = self.__points
  for i = 1, #pts do
    if pts[i].point == point then
      table.remove(pts, i)
      break
    end
  end
  pts[#pts + 1] = {
    point = point,
    relativeTo = relativeTo,
    relativePoint = relativePoint or point,
    x = x,
    y = y,
  }
end

function FrameProto:Show() self.__shown = true end
function FrameProto:Hide() self.__shown = false end
function FrameProto:IsShown() return self.__shown == true end
function FrameProto:SetShown(v) self.__shown = v and true or false end
function FrameProto:SetHeight(h) self.__height = h end
function FrameProto:GetHeight() return self.__height or 0 end
function FrameProto:SetParent(p) self.__parent = p end
function FrameProto:GetParent() return self.__parent end
function FrameProto:SetScript(name, fn)
  self.__scripts = self.__scripts or {}
  self.__scripts[name] = fn
end
function FrameProto:GetScript(name)
  return self.__scripts and self.__scripts[name]
end
function FrameProto:HasScript(name)
  return self.__scripts ~= nil and self.__scripts[name] ~= nil
end
function FrameProto:SetAlpha() end
function FrameProto:SetText() end

local function newFrame(name, parent)
  return setmetatable({
    __name = name,
    __parent = parent,
    __points = {},
    __height = 0,
    __shown = true,
  }, { __index = FrameProto })
end

----------------------------------------------------------------
-- Mock Block / Module（忠实实现 ObjectiveTrackerModule 布局生命周期）
----------------------------------------------------------------

local BlockProto = setmetatable({}, { __index = FrameProto })

function BlockProto:Init()
  self.usedLines = {}
  self.rightEdgeOffset = 0
  if self.template == "AutoQuestPopUpBlockTemplate" then
    self.fixedWidth = true
    self.fixedHeight = true
    self.height = 68
    self.offsetX = -20
  end
end

function BlockProto:Reset()
  self.used = false
  self.nextBlock = nil
  if self.rightEdgeOffset then
    if self.HeaderText then self.HeaderText:SetPoint("RIGHT", 0, 0) end
    self.rightEdgeOffset = 0
    self.rightEdgeFrame = nil
  end
  if not self.fixedHeight then
    self.height = 0
  end
  self.lastRegion = nil
  self.addedRegions = nil
  if self.usedLines then
    for _, line in pairs(self.usedLines) do
      line.used = nil
    end
  end
end

function BlockProto:Free()
  if self.usedLines then
    for k in pairs(self.usedLines) do
      self.usedLines[k] = nil
    end
  end
  if self.HeaderText then self.HeaderText:SetText("") end
  self.slideInfo = nil
end

function BlockProto:SetHeader(text)
  self.headerText = text
end

function BlockProto:SetPOIInfo(questID, isComplete, isSuperTracked)
  self.poiQuestID = questID
  self.poiIsComplete = isComplete
  self.poiIsSuperTracked = isSuperTracked
end

function BlockProto:IsSliding()
  return self.slideInfo ~= nil
end

local function newBlock(module, template)
  return setmetatable({
    __name = "block",
    __parent = module.ContentsFrame,
    __points = {},
    __height = 0,
    __shown = false,
    template = template,
  }, { __index = BlockProto })
end

local ModuleProto = {}

function ModuleProto:AcquireFrame(template)
  local block = newBlock(self, template)
  return block, true
end

function ModuleProto:GetBlock(id, optTemplate)
  local template = optTemplate or self.blockTemplate
  if not self.usedBlocks[template] then
    self.usedBlocks[template] = {}
  end

  local wasAlreadyActive = true
  local block = self.usedBlocks[template][id]
  if not block then
    local isNew
    block, isNew = self:AcquireFrame(template)
    block.parentModule = self
    if isNew then
      block:Init()
    end
    self.usedBlocks[template][id] = block
    block.id = id
    wasAlreadyActive = false
  end

  block:Reset()
  self:AnchorBlock(block)
  return block, wasAlreadyActive
end

function ModuleProto:GetExistingBlock(id, optTemplate)
  local template = optTemplate or self.blockTemplate
  local blocks = self.usedBlocks[template]
  if blocks then return blocks[id] end
  return nil
end

function ModuleProto:GetNextBlockAnchoring()
  if self.lastBlock then
    return self.lastBlock, self.fromBlockOffsetY, "BOTTOM"
  end
  return self.ContentsFrame, self.fromHeaderOffsetY, "TOP"
end

function ModuleProto:AnchorBlock(block)
  block:ClearAllPoints()
  local anchorFrame, offsetY, relativePoint = self:GetNextBlockAnchoring()
  if anchorFrame == block then
    error(string.format("Bad anchor, entry count: %d, block ID = %s",
      self.entryCount or 0, tostring(block.id)), 0)
  end
  block:SetPoint("TOP", anchorFrame, relativePoint, 0, offsetY)
  block:SetPoint("LEFT", block.offsetX or self.blockOffsetX, 0)
  if not block.fixedWidth then
    block:SetPoint("RIGHT")
  end
  return offsetY
end

function ModuleProto:LayoutBlock(block)
  if not block.cached then
    self:CheckCachedBlocks(block)
  end

  block:SetHeight(block.height)
  if self:AddBlock(block) then
    block.used = true
    block:Show()
    if block.FreeUnusedLines then block:FreeUnusedLines() end
    if block.OnLayout then block:OnLayout() end
    return true
  end
  return false
end

function ModuleProto:AddBlock(block)
  self.hasTriedBlocks = true
  local blockAdded = false
  if self:CanFitBlock(block) then
    blockAdded = self:InternalAddBlock(block)
  end
  if not blockAdded then
    self.hasSkippedBlocks = true
  end
  return blockAdded
end

function ModuleProto:CanFitBlock(block)
  local _, offsetY = self:GetNextBlockAnchoring()
  local height = block.height - offsetY
  return (self.contentsHeight + height) <= self.availableHeight
end

function ModuleProto:InternalAddBlock(block)
  self.hasContents = true
  if self:IsCollapsed() then
    return false
  end
  block.nextBlock = nil
  local offsetY = self:AnchorBlock(block)
  if self.lastBlock then
    self.lastBlock.nextBlock = block
  end
  self.lastBlock = block
  if not self.firstBlock then
    self.firstBlock = block
  end
  self.contentsHeight = self.contentsHeight + block.height - offsetY
  return true
end

function ModuleProto:UpdateCachedOrderList()
  if self.numCachedBlocks == 0 then
    self.cachedOrderList = nil
    return
  end
  self.cachedOrderList = {}
  self.cacheIndex = 1
  local block = self.firstBlock
  local guard = 0
  while block and guard < 500 do
    guard = guard + 1
    if block.cached then
      table.insert(self.cachedOrderList, block)
    else
      table.insert(self.cachedOrderList, block.id)
    end
    block = block.nextBlock
  end
end

function ModuleProto:CheckCachedBlocks(upcomingBlock)
  if not self.cachedOrderList then return end
  local numItems = #self.cachedOrderList
  local targetBlockID = upcomingBlock and upcomingBlock.id
  if targetBlockID then
    local found = false
    for i = self.cacheIndex, numItems do
      if self.cachedOrderList[i] == targetBlockID then
        found = true
        break
      end
    end
    if not found then return end
  end

  for i = self.cacheIndex, numItems do
    local cacheItem = self.cachedOrderList[i]
    local isCachedBlock = type(cacheItem) == "table"
    if isCachedBlock then
      if not cacheItem.used then
        if not self:LayoutBlock(cacheItem) then
          break
        end
      end
    elseif cacheItem == targetBlockID then
      self.cacheIndex = i + 1
      return
    end
  end
  self.cacheIndex = numItems + 1
end

function ModuleProto:AddBlockToCache(block)
  if not block.cached then
    block.cached = true
    self.numCachedBlocks = self.numCachedBlocks + 1
  end
end

function ModuleProto:RemoveBlockFromCache(block, fromFreeBlock)
  if block.cached then
    block.cached = false
    self.numCachedBlocks = self.numCachedBlocks - 1
    if self.numCachedBlocks < 0 then self.numCachedBlocks = 0 end
    if not fromFreeBlock then
      self:MarkDirty()
    end
  end
end

function ModuleProto:MarkBlocksUnused()
  for _, blocks in pairs(self.usedBlocks) do
    for _, block in pairs(blocks) do
      block.used = nil
    end
  end
end

function ModuleProto:FreeUnusedBlocks()
  for _, blocks in pairs(self.usedBlocks) do
    for _, block in pairs(blocks) do
      if not block.used then
        self:FreeBlock(block)
      end
    end
  end
end

function ModuleProto:FreeBlock(block)
  local fromFreeBlock = true
  self:RemoveBlockFromCache(block, fromFreeBlock)
  block:Free()
  if self.usedBlocks[block.template] then
    self.usedBlocks[block.template][block.id] = nil
  end
end

function ModuleProto:BeginLayout()
  self:UpdateCachedOrderList()
  self.wasDisplayedLastLayout = false
  self.isDirty = false
  self.hasTriedBlocks = false
  self.hasSkippedBlocks = false
  self.hasContents = false
  self.lastBlock = nil
  self.firstBlock = nil
  self.contentsHeight = self.headerHeight or 25
  self:MarkBlocksUnused()
  self.state = 0
end

function ModuleProto:IsDisplayable()
  return self.state == 3 or self.state == 4
end

function ModuleProto:EndLayout()
  self:FreeUnusedBlocks()
  if self:IsDisplayable() then
    self:Show()
  else
    self:Hide()
  end
end

function ModuleProto:Update(availableHeight, dirtyUpdate)
  self:BeginLayout()
  availableHeight = availableHeight or self.availableHeight or 100000
  if availableHeight > 0 then
    self.availableHeight = availableHeight
    self:LayoutContents()
    self:CheckCachedBlocks()
    if self.hasContents then
      if self.hasSkippedBlocks and not self:IsCollapsed() then
        self.state = 3
      else
        self.state = 4
      end
    else
      if self.hasTriedBlocks then
        self.state = 2
      else
        self.state = 1
      end
    end
  end
  self:EndLayout()
  return self.contentsHeight, false
end

function ModuleProto:MarkDirty()
  self.isDirty = true
  self.markDirtyCount = (self.markDirtyCount or 0) + 1
  -- 插件调用 MarkDirty 即写暴雪模块状态（0.1.5 残留 taint 根因），标记为已被插件污染
  self.addonTainted = true
end

function ModuleProto:IsCollapsed()
  return self.isCollapsed == true
end

function ModuleProto:HasSkippedBlocks()
  return self.hasSkippedBlocks == true
end

function ModuleProto:IsSliding()
  return self.sliding == true
end

function ModuleProto:Show()
  self.__shown = true
end

function ModuleProto:Hide()
  self.__shown = false
end

function ModuleProto:IsShown()
  return self.__shown == true
end

function ModuleProto:BuildQuestWatchInfos()
  local infos = {}
  for i = 1, #self.watchList do
    infos[#infos + 1] = { quest = self.watchList[i], index = i }
  end
  return infos
end

function ModuleProto:EnumQuestWatchData(func)
  local infos = self:BuildQuestWatchInfos()
  self.lastEnumOrder = {}
  for i = 1, #infos do
    local quest = infos[i].quest
    local id = nil
    if type(quest) == "table" and type(quest.GetID) == "function" then
      id = quest:GetID()
    end
    self.lastEnumOrder[i] = id
    if not func(self, quest) then
      return
    end
  end
end

function ModuleProto:UpdateSingle(quest)
  local questID = quest:GetID()
  local block = self:GetBlock(questID)
  block.height = self.questBlockHeight or 24
  local isComplete = false
  if type(quest.IsComplete) == "function" then
    local ok, v = pcall(quest.IsComplete, quest)
    isComplete = ok and v and true or false
  end
  block:SetPOIInfo(questID, isComplete, questID == self.superTrackedQuestID)
  return self:LayoutBlock(block)
end

function ModuleProto:LayoutContents()
  if type(self.AddAutoQuestObjectives) == "function" then
    self:AddAutoQuestObjectives()
  end
  if self:HasSkippedBlocks() then return end
  self:EnumQuestWatchData(self.UpdateSingle)
end

local function newModule(opts)
  opts = opts or {}
  local module = setmetatable({
    usedBlocks = {},
    blockTemplate = "ObjectiveTrackerQuestPOIBlockTemplate",
    headerHeight = 25,
    fromHeaderOffsetY = -10,
    blockOffsetX = 20,
    fromBlockOffsetY = -10,
    numCachedBlocks = 0,
    cachedOrderList = nil,
    cacheIndex = 1,
    isCollapsed = false,
    isDirty = false,
    addonTainted = false,
    sliding = false,
    watchList = opts.watchList or {},
    superTrackedQuestID = opts.superTrackedQuestID,
    questBlockHeight = opts.questBlockHeight or 24,
    markDirtyCount = 0,
  }, { __index = ModuleProto })
  local root = newFrame("UIParent")
  local container = newFrame("ObjectiveTrackerFrame", root)
  module.ContentsFrame = newFrame("ContentsFrame", container)
  module.Header = newFrame("Header", container)
  return module
end

----------------------------------------------------------------
-- 测试辅助
----------------------------------------------------------------

local function resetAdapterState()
  Adapter.channel = "none"
  Adapter.installed = false
  Adapter.module = nil
  Adapter.moduleSource = nil
  Adapter.a2Retry = false
  Adapter.a2Module = nil
  Adapter.autoDisabled = false
  Adapter.a2Errors = 0
  Adapter.pending = false
  Adapter.lastPulseSig = nil
  Adapter.lastDebugMsg = nil
  Adapter.lastError = nil
  Adapter.warnedNoChannel = false
  Adapter.stats = { a2Calls = 0, reorders = 0, errors = 0 }
  Adapter.zonePollStarted = false
  Adapter.zonePollMode = nil
  Adapter.zonePollInterval = 1.5
  Adapter.restoreNativeOnExit = false
  Adapter.restoreRetry = false
  Adapter.visualWatchStarted = false
  Adapter.visualWatchMode = nil
  Adapter.visualWatchInterval = 0.5
  Adapter.editModeWasActive = false
  -- 兼容旧版实现字段（0.1.3）在 RED 阶段的状态复位
  Adapter.origBuildQuestWatchInfos = nil
  Adapter.wrapper = nil
  Adapter.noA1 = false
  Adapter.a1Errors = 0
  Adapter.a2CachedGuard = false
  Adapter.a2OrigCheckCachedBlocks = nil
  Adapter.a2GuardModule = nil
  Adapter.cachedSkipSentinel = {}
end

local function resetMock()
  resetAdapterState()
  resetTimers()
  secureHooks = {}
  currentMapID = 100
  isOnMapResults = {}
  difficultyLevels = {}
  questTitles = {}
  watchedIDs = {}
  superTrackedQuestID = nil
  inSecureRange = false
  taintedByPlugin = false
  securePluginCalls = 0
  ns.db = { enabled = true, debug = false, respectBlizzardTopPriority = false }
  caps.questIsOnMap = true
  caps.getQuestsOnMap = true
  caps.getQuestDifficultyLevel = true
  caps.getQuestDifficultyColor = true
  caps.superTrackQuestID = true
  caps.colorScheme = "modern"
  QD.ctx = nil
  QD.stale = true
  QD.lastPolledMapID = nil
  _G.EditModeManagerFrame = nil
  _G.C_EditMode = nil
  _G.ObjectiveTrackerFrame = nil
  _G.QuestObjectiveTracker = nil
  _G.QuestCache = nil
end

local function addQuest(id, level, onMap)
  difficultyLevels[id] = level
  isOnMapResults[id] = onMap
  questTitles[id] = "Q" .. tostring(id)
end

local function makeQuest(id, opts)
  opts = opts or {}
  return {
    id = id,
    GetID = function(self) return self.id end,
    IsCalling = function(self) return self.calling == true end,
    IsComplete = function(self) return self.complete == true end,
    calling = opts.calling,
    overridesSortOrder = opts.overridesSortOrder,
    complete = opts.complete,
  }
end

local function toIDString(ids)
  local out = {}
  for i = 1, #ids do out[i] = tostring(ids[i]) end
  return table.concat(out, ",")
end

local function chainInfo(module)
  local blocks = {}
  local seen = {}
  local cursor = module.firstBlock
  while type(cursor) == "table" do
    if seen[cursor] or #blocks >= 200 then
      return blocks, false
    end
    seen[cursor] = true
    blocks[#blocks + 1] = cursor
    cursor = cursor.nextBlock
  end
  return blocks, true
end

local function chainIDs(module)
  local blocks = chainInfo(module)
  local ids = {}
  for i = 1, #blocks do ids[i] = blocks[i].id end
  return toIDString(ids), blocks
end

local function snapshotChain(module)
  local blocks = chainInfo(module)
  local nexts = {}
  for i = 1, #blocks do
    nexts[blocks[i]] = blocks[i].nextBlock
  end
  return {
    first = module.firstBlock,
    last = module.lastBlock,
    nexts = nexts,
    count = #blocks,
  }
end

local function checkChainUnchanged(snapshot, module, label)
  check(module.firstBlock == snapshot.first, label .. ": 未改写 firstBlock")
  check(module.lastBlock == snapshot.last, label .. ": 未改写 lastBlock")
  local blocks = chainInfo(module)
  check(#blocks == snapshot.count, label .. ": 块数量不变")
  for i = 1, #blocks do
    local b = blocks[i]
    check(b.nextBlock == snapshot.nexts[b], label .. ": 未改写 nextBlock #" .. tostring(i))
  end
end

local function findPoint(frame, point)
  if type(frame) ~= "table" or type(frame.GetNumPoints) ~= "function" then return nil end
  local ok, n = pcall(frame.GetNumPoints, frame)
  if not ok or type(n) ~= "number" then return nil end
  for i = 1, n do
    local p, rel, relP, x, y = frame:GetPoint(i)
    if p == point then
      return rel, relP, x, y
    end
  end
  return nil
end

local function hasAnchorCycle(frames)
  local state = {}
  local function visit(frame)
    if type(frame) ~= "table" then return false end
    if state[frame] == 1 then return true end
    if state[frame] == 2 then return false end
    state[frame] = 1
    local pts = rawget(frame, "__points")
    if type(pts) == "table" then
      for i = 1, #pts do
        if visit(pts[i].relativeTo) then
          return true
        end
      end
    end
    state[frame] = 2
    return false
  end
  for i = 1, #frames do
    if visit(frames[i]) then return true end
  end
  return false
end

-- 仅根据 TOP 锚点推导视觉顺序（不读取 firstBlock/nextBlock 链，因为插件不应改写链）。
local function visualInfo(module, blocks)
  blocks = blocks or select(2, chainInfo(module))
  local nextByAnchor = {}
  for i = 1, #blocks do
    local b = blocks[i]
    local rel = findPoint(b, "TOP")
    if type(rel) == "table" then
      nextByAnchor[rel] = b
    end
  end
  local out = {}
  local seen = {}
  local cursor = nextByAnchor[module.ContentsFrame]
  while type(cursor) == "table" do
    if seen[cursor] then break end
    seen[cursor] = true
    out[#out + 1] = cursor
    cursor = nextByAnchor[cursor]
  end
  return out, (#out == #blocks), nextByAnchor
end

local function checkNativeChain(module, expectedIDs, label)
  local blocks, acyclic = chainInfo(module)
  check(acyclic, label .. ": 原生块链无环")
  local got = chainIDs(module)
  check(got == expectedIDs, string.format("%s: 原生块链=%s 期望=%s", label, got, tostring(expectedIDs)))
  if #blocks == 0 then return end
  check(module.firstBlock == blocks[1], label .. ": 原生 firstBlock 同步")
  check(module.lastBlock == blocks[#blocks], label .. ": 原生 lastBlock 同步")
  for i = 1, #blocks do
    local b = blocks[i]
    check(b.nextBlock == blocks[i + 1], label .. ": 原生 nextBlock 同步 #" .. tostring(i))
    check(b.prevBlock == nil, label .. ": prevBlock 未被插件写入 #" .. tostring(i))
  end
end

local function checkVisual(module, expectedIDs, label)
  local blocks = chainInfo(module)
  local out, complete = visualInfo(module, blocks)
  local ids = {}
  for i = 1, #out do ids[i] = out[i].id end
  local got = toIDString(ids)
  check(complete, label .. ": 视觉锚点链覆盖全部块（实际=" .. got .. "）")
  check(got == expectedIDs, string.format("%s: 视觉顺序=%s 期望=%s", label, got, tostring(expectedIDs)))
  if not complete then return end

  for i = 1, #out do
    local b = out[i]
    local rel, relP, x, y = findPoint(b, "TOP")
    local expAnchor = (i == 1) and module.ContentsFrame or out[i - 1]
    local expRelP = (i == 1) and "TOP" or "BOTTOM"
    local expY = (i == 1) and (module.fromHeaderOffsetY or -10) or (module.fromBlockOffsetY or -10)
    check(rel == expAnchor, string.format("%s: 视觉 #%d TOP 锚点正确", label, i))
    check(relP == expRelP, string.format("%s: 视觉 #%d TOP relativePoint=%s 期望=%s", label, i, tostring(relP), tostring(expRelP)))
    check(x == 0 and y == expY, string.format("%s: 视觉 #%d TOP 偏移=(%s,%s) 期望=(0,%s)", label, i, tostring(x), tostring(y), tostring(expY)))

    local lrel, lrelP, lx, ly = findPoint(b, "LEFT")
    local expX = b.offsetX or module.blockOffsetX or 20
    check(lrel == module.ContentsFrame and lrelP == "LEFT", string.format("%s: 视觉 #%d LEFT 以 ContentsFrame 为父锚点", label, i))
    check(lx == expX and ly == 0, string.format("%s: 视觉 #%d LEFT 偏移=(%s,%s) 期望=(%s,0)", label, i, tostring(lx), tostring(ly), tostring(expX)))

    local right = findPoint(b, "RIGHT")
    if b.fixedWidth then
      check(right == nil, string.format("%s: 视觉 #%d fixedWidth 不应有 RIGHT 点", label, i))
    else
      check(right ~= nil, string.format("%s: 视觉 #%d 应有 RIGHT 点", label, i))
    end
  end
  check(not hasAnchorCycle(blocks), label .. ": 锚点图无环")
end

local function safeUpdate(module, label)
  local ok, err = pcall(module.Update, module, 100000)
  check(ok, (label or "Update") .. " 不应抛错：" .. tostring(err))
  return ok, err
end

-- 模拟插件自身低频视觉同步定时器到点：它只调度下一帧重排，不调用 Blizzard Update。
local function watchTick(label)
  local ok, err = pcall(Adapter.TickVisualWatch, Adapter)
  check(ok, (label or "TickVisualWatch") .. " 不应抛错：" .. tostring(err))
  return ok, err
end

local function installA2(module)
  Adapter.channel = "A2"
  Adapter.installed = true
  Adapter.module = module
  check(type(Adapter.InstallA2) == "function", "Adapter:InstallA2 存在")
  local ok = Adapter:InstallA2(module)
  check(ok == true, "InstallA2 成功")
  return ok
end

installTaintSpy()

----------------------------------------------------------------
-- 1) 安全接入契约：A2-only、不覆盖任何 Blizzard 函数/全局、hook 回调只调度 C_Timer.After(0)
----------------------------------------------------------------
resetMock()
addQuest(502, 40, true)
addQuest(501, 60, true)
do
  check(Adapter.InstallA1 == nil, "0.1.4 已移除 InstallA1（不再覆盖 BuildQuestWatchInfos）")
  check(Adapter.SortInfos == nil, "0.1.4 已移除 SortInfos（不再在源排序链路同步执行插件代码）")
  check(Adapter.SortInfosByCachedOrder == nil, "0.1.4 已移除 SortInfosByCachedOrder")
  check(Adapter.HasCachedBlockOrder == nil, "0.1.4 已移除 HasCachedBlockOrder")
  check(Adapter.InstallCachedGuard == nil, "0.1.4 已移除 InstallCachedGuard（不再覆盖 CheckCachedBlocks）")
  check(Adapter.SafeCheckCachedBlocks == nil, "0.1.4 已移除 SafeCheckCachedBlocks")
  check(Adapter.DemoteA1 == nil, "0.1.4 已移除 DemoteA1")

  local watchList = { makeQuest(501), makeQuest(502) }
  watchedIDs = { 501, 502 }
  local module = newModule({ watchList = watchList })
  local origBuild = module.BuildQuestWatchInfos
  local origCheck = module.CheckCachedBlocks
  local origLayout = module.LayoutBlock
  local origAnchor = module.AnchorBlock
  local origUpdate = module.Update
  local origMarkDirty = module.MarkDirty
  local origGetBlock = module.GetBlock

  _G.QuestObjectiveTracker = module
  local okInstall = Adapter:TryInstall("test-install")
  check(okInstall == true, "TryInstall 成功")
  check(Adapter.channel == "A2", "TryInstall 使用唯一通道 A2，实际=" .. tostring(Adapter.channel))
  check(Adapter.installed == true, "installed=true")
  check(module.BuildQuestWatchInfos == origBuild, "未覆盖 module.BuildQuestWatchInfos")
  check(module.CheckCachedBlocks == origCheck, "未覆盖 module.CheckCachedBlocks")
  check(module.LayoutBlock == origLayout, "未覆盖 module.LayoutBlock")
  check(module.AnchorBlock == origAnchor, "未覆盖 module.AnchorBlock")
  check(module.MarkDirty == origMarkDirty, "未覆盖 module.MarkDirty")
  check(module.GetBlock == origGetBlock, "未覆盖 module.GetBlock")

  check(#secureHooks == 0, "TryInstall 不安装任何 hooksecurefunc，实际=" .. tostring(#secureHooks))
  check(module.Update == origUpdate, "未 hook/未覆盖 module.Update")
  check(Adapter.visualWatchStarted == true, "TryInstall 启动插件自身视觉同步定时器")
  check(Adapter.visualWatchInterval >= 0.5, "视觉同步为低频定时器")
  check(pendingTimers(0.5) == 1, "视觉同步仅安排自身 0.5s 定时器")
  check(pendingTimers(0.2) == 1, "TryInstall 的刷新去抖走 0.2s 定时器")
  check(pendingTimers(0) == 0, "TryInstall 不同步安排任何布局延迟回调")

  local okInstallAgain = Adapter:TryInstall("test-install-again")
  check(okInstallAgain == true, "重复 TryInstall 幂等")
  check(#secureHooks == 0, "重复 TryInstall 仍不安装 hooksecurefunc")
  check(module.Update == origUpdate, "重复 TryInstall 不修改 module.Update")
  check(pendingTimers(0.5) == 1, "重复 TryInstall 不重复启动视觉同步定时器")

  -- 即使客户端在 secureexecuterange 内调用 module.Update，插件也无任何代码在链路中执行
  resetTimers()
  local statsBefore = {
    a2Calls = Adapter.stats.a2Calls,
    reorders = Adapter.stats.reorders,
    errors = Adapter.stats.errors,
  }
  local secureBefore = securePluginCalls
  inSecureRange = true
  taintedByPlugin = false
  local okSecureUpdate, errSecureUpdate = safeUpdate(module, "安全链路模拟 module.Update")
  inSecureRange = false
  check(okSecureUpdate, "module.Update 无 hook 后安全链路不报错：" .. tostring(errSecureUpdate))
  check(taintedByPlugin == false, "module.Update 安全链路内未执行插件代码（无 taint）")
  check(securePluginCalls == secureBefore, "module.Update 安全链路内插件方法调用数=0")
  check(pendingTimers(0) == 0 and pendingTimers(0.2) == 0 and pendingTimers(0.5) == 0,
    "module.Update 不再安排任何插件定时器")
  check(Adapter.stats.a2Calls == statsBefore.a2Calls, "module.Update 不进入重排引擎")
  check(Adapter.stats.reorders == statsBefore.reorders, "module.Update 不改锚点")
  check(Adapter.stats.errors == statsBefore.errors, "module.Update 不产生错误")
  -- 清掉 TryInstall 触发的 0.2s/0.5s 定时器
  resetTimers()
end

----------------------------------------------------------------
-- 2) A2 基础排序：当前地图优先 + 难度色序，仅视觉重锚、原生块链与字段保持原样
----------------------------------------------------------------
resetMock()
addQuest(1, 70, true)   -- 本图·红
addQuest(2, 40, false)  -- 外图·灰
addQuest(3, 60, true)   -- 本图·黄
addQuest(4, 40, true)   -- 本图·灰
addQuest(5, 55, true)   -- 本图·绿
do
  local watchList = {
    makeQuest(1), makeQuest(2), makeQuest(3), makeQuest(4), makeQuest(5),
  }
  watchedIDs = { 1, 2, 3, 4, 5 }
  local module = newModule({ watchList = watchList })
  installA2(module)

  local ok = safeUpdate(module, "A2 基础排序初始布局")
  check(ok, "A2 初始布局成功")
  check(pendingTimers(0) == 0 and pendingTimers(0.2) == 0 and pendingTimers(0.5) == 0,
    "原生 module.Update 不安排任何插件回调（无 hook）")
  check(Adapter.stats.reorders == 0, "Update 同步栈内不改锚点/不重排")
  checkChainUnchanged(snapshotChain(module), module, "Update 同步阶段")
  checkNativeChain(module, "1,2,3,4,5", "A2 初始布局")
  checkVisual(module, "1,2,3,4,5", "A2 初始布局（原生视觉，尚未执行延迟回调）")

  local snapshot = snapshotChain(module)
  local setPointBefore = 0
  local blocks0 = chainInfo(module)
  for i = 1, #blocks0 do setPointBefore = setPointBefore + (blocks0[i].__setPointCalls or 0) end

  watchTick("A2 基础排序 watch")
  check(pendingTimers(0) == 1, "watch 到点后安排下一帧回调（delay=0）")
  local flushed = flushTimers(0)
  check(flushed == 1, "下一帧回调执行一次")
  check(Adapter.stats.reorders == 1, "下一帧完成 1 次视觉重排")
  check(Adapter.stats.a2Calls == 1, "重排引擎调用计数=1")
  check(Adapter.stats.errors == 0 and Adapter.lastError == nil, "重排无错误")
  checkChainUnchanged(snapshot, module, "延迟重排后")
  checkNativeChain(module, "1,2,3,4,5", "延迟重排后")
  checkVisual(module, "4,5,3,1,2", "延迟重排后视觉顺序")

  -- 已处于目标视觉顺序时再次调用 ReorderBlocks：幂等，不重复 SetPoint / 不重复计数
  local blocks = chainInfo(module)
  local spAfter = 0
  for i = 1, #blocks do spAfter = spAfter + (blocks[i].__setPointCalls or 0) end
  local reordersBefore = Adapter.stats.reorders
  for i = 1, 3 do
    local okDirect = pcall(Adapter.ReorderBlocks, Adapter, module)
    check(okDirect, "已排序时直接 ReorderBlocks #" .. i .. " 不抛错")
  end
  check(Adapter.stats.reorders == reordersBefore, "已排序时 ReorderBlocks 不重复计重排")
  local spFinal = 0
  for i = 1, #blocks do spFinal = spFinal + (blocks[i].__setPointCalls or 0) end
  check(spFinal == spAfter, "已排序时 ReorderBlocks 不重复 SetPoint")
  checkChainUnchanged(snapshot, module, "幂等直接调用后")
  checkVisual(module, "4,5,3,1,2", "幂等直接调用后视觉顺序")

  -- 同一帧多次 Update：插件无 hook 不安排回调；自身 watch 的待执行重试会去重
  local reordersBeforeDup = Adapter.stats.reorders
  safeUpdate(module, "同帧重复 Update #1")
  safeUpdate(module, "同帧重复 Update #2")
  check(pendingTimers(0) == 0, "多次原生 Update 不安排插件回调")
  check(Adapter.stats.reorders == reordersBeforeDup, "重复 Update 同步阶段不重排")
  watchTick("同帧 watch #1")
  check(pendingTimers(0) == 1, "watch 只调度一个下一帧回调")
  watchTick("同帧 watch #2")
  check(pendingTimers(0) == 1, "待执行重试去重，不叠加下一帧回调")
  local snapDup = snapshotChain(module)
  check(flushTimers(0) == 1, "下一帧只执行一次重排回调")
  check(Adapter.stats.reorders == reordersBeforeDup + 1, "同帧多次 Update 后只完成 1 次视觉重排")
  checkChainUnchanged(snapDup, module, "同帧重复 Update 后")
  checkNativeChain(module, "1,2,3,4,5", "同帧重复 Update 后")
  checkVisual(module, "4,5,3,1,2", "同帧重复 Update 后视觉顺序")
end

----------------------------------------------------------------
-- 3) 停用 / 启用：off 纯视觉恢复原生顺序（不 MarkDirty），on 去抖刷新并恢复视觉排序
----------------------------------------------------------------
resetMock()
addQuest(502, 40, true)
addQuest(501, 60, true)
do
  local watchList = { makeQuest(501), makeQuest(502) }
  watchedIDs = { 501, 502 }
  local module = newModule({ watchList = watchList })
  installA2(module)

  safeUpdate(module, "启停初始布局")
  watchTick("启停初始 watch")
  check(pendingTimers(0) == 1, "启停初始 watch 安排下一帧重排")
  flushTimers(0)
  checkVisual(module, "502,501", "启停初始视觉排序")
  check(Adapter.stats.reorders == 1, "启停初始完成 1 次视觉重排")

  local dirtyBefore = module.markDirtyCount
  local reordersBefore = Adapter.stats.reorders
  Adapter:SetEnabled(false)
  check(ns.db.enabled == false, "off 写入 enabled=false")
  check(module.markDirtyCount == dirtyBefore, "非编辑模式 off 绝不调用 MarkDirty")
  check(module.isDirty == false and module.addonTainted == false, "非编辑模式 off 不污染追踪器状态")
  check(Adapter.restoreNativeOnExit == false, "非编辑模式 off 不设置退出编辑模式恢复标记")
  check(Adapter.stats.reorders == reordersBefore, "off 纯视觉恢复不计入重排计数")
  check(pendingTimers(0) == 0 and pendingTimers(0.2) == 0, "off 纯视觉恢复不安排任何定时器")
  checkNativeChain(module, "501,502", "非编辑模式 off 后原生块链不变")
  checkVisual(module, "501,502", "非编辑模式 off 立即纯视觉恢复原生顺序")
  check(Adapter.stats.errors == 0 and Adapter.lastError == nil, "off 恢复原生无内部错误")

  safeUpdate(module, "停用后原生布局")
  check(pendingTimers(0) == 0, "停用后原生 Update 不安排插件回调")
  watchTick("停用后 watch")
  check(pendingTimers(0) == 0, "停用后自身 watch 不安排重排")
  check(flushTimers(0) == 0, "停用后没有延迟重排回调")
  check(Adapter.stats.reorders == reordersBefore, "停用后 watch 不重排")
  check(module.markDirtyCount == dirtyBefore, "停用后 watch 不调用 MarkDirty")
  check(module.addonTainted == false, "停用后追踪器未被污染")
  checkNativeChain(module, "501,502", "停用后")
  checkVisual(module, "501,502", "停用后保持原生视觉顺序")

  Adapter:SetEnabled(true)
  check(ns.db.enabled == true, "on 写入 enabled=true")
  check(pendingTimers(0) == 0, "on 不同步安排 0 延迟回调")
  check(pendingTimers(0.5) == 1, "on 仅挂插件自身低频 watch 定时器")
  check(pendingTimers(0.2) == 1, "on 后经 0.2s 去抖刷新")
  local dirtyBeforeOn = module.markDirtyCount
  flushTimers(0.2)
  check(module.markDirtyCount == dirtyBeforeOn, "on 去抖刷新绝不调用 MarkDirty")
  check(module.addonTainted == false, "on 去抖刷新不污染追踪器状态")
  check(pendingTimers(0) == 1, "on 去抖后只调度下一帧视觉重排，实际=" .. tostring(pendingTimers(0)))
  check(pendingTimers(0.2) == 0, "on 去抖回调不重复安排 0.2s")
  local pendingZeroBeforeUpdate = pendingTimers(0)
  safeUpdate(module, "重新启用后布局")
  check(pendingTimers(0) == pendingZeroBeforeUpdate, "重新启用后原生 Update 不新增插件回调")
  watchTick("重新启用后 watch")
  check(pendingTimers(0) == 1, "重新启用后待执行视觉重排去重为 1 个")
  check(module.markDirtyCount == dirtyBeforeOn, "重新启用后 watch 不调用 MarkDirty")
  flushTimers(0)
  check(Adapter.stats.reorders == reordersBefore + 1, "重新启用后恢复视觉重排")
  check(module.markDirtyCount == dirtyBeforeOn, "重新启用后视觉重排不调用 MarkDirty")
  check(module.addonTainted == false and module.isDirty == false, "重新启用后追踪器未被污染")
  checkNativeChain(module, "501,502", "重新启用后原生块链不变")
  checkVisual(module, "502,501", "重新启用后视觉顺序")
  check(Adapter.stats.errors == 0 and Adapter.lastError == nil, "重新启用链路无内部错误")
end

----------------------------------------------------------------
-- 4) 依赖检测工具：IsFrameDependent / WouldCreateAnchorCycle 拒绝自锚/环锚
----------------------------------------------------------------
resetMock()
do
  check(type(Adapter.IsFrameDependent) == "function", "Adapter:IsFrameDependent 存在")
  check(type(Adapter.WouldCreateAnchorCycle) == "function", "Adapter:WouldCreateAnchorCycle 存在")
  if type(Adapter.IsFrameDependent) == "function" and type(Adapter.WouldCreateAnchorCycle) == "function" then
    local root = newFrame("root")
    local A = newFrame("A", root)
    local B = newFrame("B", root)
    local C = newFrame("C", root)
    A:SetPoint("TOP", root, "TOP", 0, 0)
    B:SetPoint("TOP", A, "BOTTOM", 0, -10)
    C:SetPoint("TOP", B, "BOTTOM", 0, -10)

    check(Adapter:IsFrameDependent(A, root) == true, "A 依赖 root")
    check(Adapter:IsFrameDependent(B, A) == true, "B 依赖 A")
    check(Adapter:IsFrameDependent(C, A) == true, "C 传递依赖 A")
    check(Adapter:IsFrameDependent(A, C) == false, "A 不依赖 C")
    check(Adapter:IsFrameDependent(B, B) == true, "自身视为依赖自身")

    check(Adapter:WouldCreateAnchorCycle(A, B) == true, "把 A 锚到依赖它的 B → 拒绝")
    check(Adapter:WouldCreateAnchorCycle(B, A) == false, "把 B 锚到 A → 允许")
    check(Adapter:WouldCreateAnchorCycle(A, C) == true, "把 A 锚到传递依赖它的 C → 拒绝")
    check(Adapter:WouldCreateAnchorCycle(C, A) == false, "把 C 锚到 A → 允许")
    check(Adapter:WouldCreateAnchorCycle(A, A) == true, "自锚 → 拒绝")
  end
end

----------------------------------------------------------------
-- 5) 0.1.3 cached 成环场景回归（A2-only 且不覆盖 CheckCachedBlocks）
--    97534 cached/已完成/超追踪 + 1707 排序键翻转：不再出现 SetPoint 依赖环
----------------------------------------------------------------
resetMock()
addQuest(97534, 60, true) -- 初始本图·黄
addQuest(1707, 70, true)  -- 初始本图·红
do
  local questC = makeQuest(97534, { complete = true })
  local questA = makeQuest(1707)
  local watchList = { questC, questA }
  watchedIDs = { 97534, 1707 }
  local module = newModule({ watchList = watchList, superTrackedQuestID = 97534 })
  installA2(module)

  local ok0 = safeUpdate(module, "cached 场景初始布局")
  check(ok0, "cached 场景初始布局成功")
  checkNativeChain(module, "97534,1707", "cached 场景初始布局")
  watchTick("cached 初始 watch")
  check(pendingTimers(0) == 1, "cached 初始 watch 安排下一帧重排")
  flushTimers(0)
  checkVisual(module, "97534,1707", "cached 场景初始视觉排序")
  check(Adapter.stats.reorders == 0, "cached 场景初始原生顺序已满足排序，无需重排")
  local initialReorders = Adapter.stats.reorders

  local blockC = module.usedBlocks[module.blockTemplate][97534]
  local blockA = module.usedBlocks[module.blockTemplate][1707]
  check(blockC ~= nil and blockA ~= nil, "两任务块均已创建")
  if blockC and blockA then
    check(blockC.poiQuestID == 97534 and blockC.poiIsComplete == true and blockC.poiIsSuperTracked == true,
      "97534 的 POI/完成态与实机一致")
    check(blockA.poiQuestID == 1707 and blockA.poiIsComplete == false,
      "1707 的 POI 状态与实机一致")
  end

  -- 模拟交还/移除动画：97534 被缓存但仍处于观察列表
  module:AddBlockToCache(blockC)
  check(blockC.cached == true and module.numCachedBlocks == 1, "97534 已进入 cached 状态")

  -- 使排序键翻转：新视觉顺序若按 SortEngine 会把 1707 提前到 97534 之前
  difficultyLevels[97534] = 70 -- 红
  difficultyLevels[1707] = 55  -- 绿
  QD:MarkStale()

  local ok1, err1 = safeUpdate(module, "cached 键翻转 Update")
  check(ok1, "cached 键翻转 Update 不应触发布局成环报错：" .. tostring(err1))
  check(not tostring(err1 or ""):find("Cannot anchor to a region dependent on it", 1, true),
    "cached 键翻转 Update 未出现 SetPoint 依赖环报错")
  checkNativeChain(module, "97534,1707", "cached 期间 Update 后")
  checkVisual(module, "97534,1707", "cached 期间 Blizzard 原生布局")
  check(blockC.cached == true and module.numCachedBlocks == 1, "cached 状态保留")
  check(Adapter.stats.errors == 0, "cached 期间 Update 无内部错误计数")
  check(pendingTimers(0) == 0, "cached 期间原生 Update 不安排插件回调")

  watchTick("cached 键翻转 watch")
  check(pendingTimers(0) == 1, "cached 键翻转 watch 安排下一帧检测")
  flushTimers(0)
  check(Adapter.stats.reorders == initialReorders, "cached 期间延迟回调暂缓视觉重排")
  check(pendingTimers(0.2) == 1, "cached 期间安排 0.2s 重试")
  checkVisual(module, "97534,1707", "cached 期间视觉保持原生布局")

  -- 缓存动画期间重复 Update 不产生环、顺序稳定、不重复安排重试
  for i = 1, 3 do
    local okRepeat = safeUpdate(module, "cached 重复 Update #" .. i)
    check(okRepeat, "cached 重复 Update #" .. i .. " 成功")
    checkNativeChain(module, "97534,1707", "cached 重复 Update #" .. i)
    watchTick("cached 重复 watch #" .. i)
    check(pendingTimers(0) == 0, "cached 重复 watch #" .. i .. " 不叠加 0 延迟回调")
    flushTimers(0)
    check(pendingTimers(0.2) == 1, "cached 重复 Update #" .. i .. " 仅保留一个 0.2s 重试")
  end
  check(Adapter.stats.reorders == initialReorders, "cached 期间始终未重排")

  -- 缓存结束（动画完成/块释放）后下一次重试恢复视觉排序
  module:RemoveBlockFromCache(blockC)
  check(blockC.cached == false and module.numCachedBlocks == 0, "缓存已移除")
  local reordersBefore = Adapter.stats.reorders
  flushTimers(0.2)
  check(Adapter.stats.reorders == reordersBefore + 1, "cached 结束后重试完成视觉重排")
  checkVisual(module, "1707,97534", "cached 结束后视觉顺序=1707,97534")
  checkNativeChain(module, "97534,1707", "cached 结束后原生块链不变")
  check(Adapter.stats.errors == 0 and Adapter.lastError == nil, "cached 流程无错误")

  -- 缓存清空后的常规 Update 仍保持排序与原生链
  safeUpdate(module, "cached 结束后常规布局")
  checkNativeChain(module, "97534,1707", "cached 结束后常规布局")
  watchTick("cached 结束后常规 watch")
  check(pendingTimers(0) == 1, "cached 结束后常规 watch 安排下一帧")
  flushTimers(0)
  checkVisual(module, "1707,97534", "cached 结束后常规视觉排序")
  check(Adapter.stats.errors == 0, "cached 结束后无错误")
end

----------------------------------------------------------------
-- 6) 多块 + 原生顺序变化 / 排序键变化：每轮原生链不变、视觉顺序正确且无环
----------------------------------------------------------------
resetMock()
addQuest(601, 40, true)   -- 本图灰
addQuest(602, 55, true)   -- 本图绿
addQuest(603, 60, true)   -- 本图黄
addQuest(604, 65, true)   -- 本图橙
addQuest(605, 70, true)   -- 本图红
addQuest(606, 40, false)  -- 外图灰
do
  local quests = {
    [601] = makeQuest(601), [602] = makeQuest(602), [603] = makeQuest(603),
    [604] = makeQuest(604), [605] = makeQuest(605), [606] = makeQuest(606),
  }
  local nativeOrders = {
    { 605, 604, 603, 602, 601, 606 },
    { 606, 601, 605, 602, 604, 603 },
    { 603, 606, 604, 601, 602, 605 },
    { 601, 602, 603, 604, 605, 606 },
    { 604, 603, 605, 606, 602, 601 },
  }
  watchedIDs = { 601, 602, 603, 604, 605, 606 }
  local module = newModule({ watchList = {} })
  installA2(module)

  local function expectedOrder()
    local list = {}
    for id = 601, 606 do
      list[#list + 1] = { qid = id, key = QD:BuildKey(id) }
    end
    table.sort(list, function(a, b)
      if E.Compare(a.key, b.key) then return true end
      if E.Compare(b.key, a.key) then return false end
      return a.qid < b.qid
    end)
    local ids = {}
    for i = 1, #list do ids[i] = list[i].qid end
    return toIDString(ids)
  end

  local reordersBefore = 0
  for round = 1, #nativeOrders do
    local watchList = {}
    for i = 1, #nativeOrders[round] do
      watchList[i] = quests[nativeOrders[round][i]]
    end
    module.watchList = watchList
    local nativeString = toIDString(nativeOrders[round])

    if round == 4 then
      -- 中途改变排序键（例如升级/难度色变化），验证重排仍然正确
      difficultyLevels[601] = 70
      difficultyLevels[605] = 40
      QD:MarkStale()
    end

    local expected = expectedOrder()
    check(expected ~= nativeString, "多块 round " .. round .. " 预期视觉顺序不同于原生顺序")
    local ok = safeUpdate(module, "A2 多块 round " .. round)
    check(ok, "A2 多块 round " .. round .. " Update 成功")
    checkNativeChain(module, nativeString, "A2 多块 round " .. round .. " 布局后")
    local snap = snapshotChain(module)
    watchTick("A2 多块 round " .. round .. " watch")
    check(pendingTimers(0) == 1, "A2 多块 round " .. round .. " watch 安排下一帧")
    flushTimers(0)
    checkChainUnchanged(snap, module, "A2 多块 round " .. round)
    checkNativeChain(module, nativeString, "A2 多块 round " .. round .. " 重排后")
    checkVisual(module, expected, "A2 多块 round " .. round)
    reordersBefore = reordersBefore + 1
    check(Adapter.stats.reorders == reordersBefore, "A2 多块 round " .. round .. " 重排计数")
    check(Adapter.stats.errors == 0, "A2 多块 round " .. round .. " 无错误")
  end
end

----------------------------------------------------------------
-- 7) 非任务块（AutoQuestPopUp 字符串 id）固定槽位，仅视觉重排任务块
----------------------------------------------------------------
resetMock()
addQuest(502, 40, true)
addQuest(501, 60, true)
do
  local watchList = { makeQuest(501), makeQuest(502) }
  watchedIDs = { 501, 502 }
  local module = newModule({ watchList = watchList })
  module.AddAutoQuestObjectives = function(self)
    local blk = self:GetBlock("900OFFER", "AutoQuestPopUpBlockTemplate")
    self:LayoutBlock(blk)
  end
  installA2(module)

  local ok = safeUpdate(module, "A2 popup 布局")
  check(ok, "A2 popup 布局成功")
  checkNativeChain(module, "900OFFER,501,502", "A2 popup 原生块链")
  local snap = snapshotChain(module)
  watchTick("A2 popup watch")
  flushTimers(0)
  checkChainUnchanged(snap, module, "A2 popup 重排后")
  checkNativeChain(module, "900OFFER,501,502", "A2 popup 重排后原生块链")
  checkVisual(module, "900OFFER,502,501", "A2 popup 固定槽位视觉排序")

  local popup = module.usedBlocks["AutoQuestPopUpBlockTemplate"]["900OFFER"]
  check(popup ~= nil, "popup 块存在")
  if popup then
    check(popup.fixedWidth == true and popup.offsetX == -20, "popup 固定宽度/偏移属性保留")
    local _, _, lx = findPoint(popup, "LEFT")
    check(lx == -20, "popup LEFT 偏移使用块自身 offsetX=-20")
  end
end

----------------------------------------------------------------
-- 8) 滑动 / 块级滑动动画中暂缓重排，结束后自动重排；滑动物理期间进入编辑模式则不再重试
----------------------------------------------------------------
resetMock()
addQuest(502, 40, true)
addQuest(501, 60, true)
do
  local watchList = { makeQuest(501), makeQuest(502) }
  watchedIDs = { 501, 502 }
  local module = newModule({ watchList = watchList })
  installA2(module)

  -- 8.1 模块级 sliding
  safeUpdate(module, "A2 sliding 布局")
  module.sliding = true
  watchTick("A2 sliding watch")
  check(pendingTimers(0) == 1, "模块滑动 watch 安排下一帧检测")
  flushTimers(0)
  check(Adapter.stats.reorders == 0, "模块滑动中不重排")
  check(pendingTimers(0.2) == 1, "模块滑动中安排 0.2s 重试")
  checkNativeChain(module, "501,502", "模块滑动中")
  checkVisual(module, "501,502", "模块滑动中保持原生视觉")
  module.sliding = false
  flushTimers(0.2)
  check(Adapter.stats.reorders == 1, "模块滑动结束后完成重排")
  checkNativeChain(module, "501,502", "模块滑动结束后原生块链不变")
  checkVisual(module, "502,501", "模块滑动结束后视觉排序")

  -- 8.2 块级滑动（例如 popup/行 Slide）
  resetMock()
  addQuest(502, 40, true)
  addQuest(501, 60, true)
  watchedIDs = { 501, 502 }
  local module3 = newModule({ watchList = { makeQuest(501), makeQuest(502) } })
  installA2(module3)
  safeUpdate(module3, "A2 块滑动布局")
  local b501 = module3.usedBlocks[module3.blockTemplate][501]
  b501.slideInfo = { travel = 68, duration = 0.4 }
  watchTick("A2 块滑动 watch")
  check(pendingTimers(0) == 1, "块滑动 watch 安排下一帧检测")
  flushTimers(0)
  check(Adapter.stats.reorders == 0, "块滑动中不重排")
  check(pendingTimers(0.2) == 1, "块滑动中安排 0.2s 重试")
  checkVisual(module3, "501,502", "块滑动中保持原生视觉")
  b501.slideInfo = nil
  flushTimers(0.2)
  check(Adapter.stats.reorders == 1, "块滑动结束后完成重排")
  checkNativeChain(module3, "501,502", "块滑动结束后原生块链不变")
  checkVisual(module3, "502,501", "块滑动结束后视觉排序")

  -- 8.3 滑动重试等待期间进入编辑模式：重试直接跳过，不安排新重试、不改锚点
  resetMock()
  addQuest(502, 40, true)
  addQuest(501, 60, true)
  watchedIDs = { 501, 502 }
  local module4 = newModule({ watchList = { makeQuest(501), makeQuest(502) } })
  installA2(module4)
  safeUpdate(module4, "A2 滑动后进入编辑模式布局")
  module4.sliding = true
  watchTick("A2 滑动后进入编辑模式 watch")
  check(pendingTimers(0) == 1, "滑动后进入编辑模式前 watch 安排下一帧检测")
  flushTimers(0)
  check(pendingTimers(0.2) == 1, "滑动安排 0.2s 重试")
  _G.EditModeManagerFrame = { editModeActive = true }
  flushTimers(0.2)
  check(Adapter.stats.reorders == 0, "编辑模式中到期的滑动重试不重排")
  check(pendingTimers(0.2) == 0, "编辑模式中不再安排新的重试")
  check(pendingTimers(0.5) == 0, "编辑模式中不安排 0.5s 重试")
  checkVisual(module4, "501,502", "编辑模式中滑动重试跳过")
end

----------------------------------------------------------------
-- 9) EditMode 安全链路（两个实机入口）：
--    UpdateLayoutInfo → InvokeOnAnyEditModeSystemAnchorChanged → secureexecuterange → ObjectiveTrackerFrame:Update
--    OnUpdate         → InvokeOnAnyEditModeSystemAnchorChanged → secureexecuterange → ObjectiveTrackerFrame:Update
--    0.1.5 无任何 Update hook：同步栈零插件代码；插件自身 watch 在编辑模式中跳过且不安排重试；退出后由 watch 恢复
----------------------------------------------------------------
resetMock()
addQuest(502, 40, true)
addQuest(501, 60, true)
do
  watchedIDs = { 501, 502 }
  local module = newModule({ watchList = { makeQuest(501), makeQuest(502) } })
  installA2(module)
  local manager = newEditModeManager(function()
    module:Update(100000)
  end)
  manager.editModeActive = true
  _G.EditModeManagerFrame = manager

  -- 9.1 入口 A：UpdateLayoutInfo → InvokeOnAnyEditModeSystemAnchorChanged
  local secureBefore = securePluginCalls
  local a2Before = Adapter.stats.a2Calls
  local reordersBefore = Adapter.stats.reorders
  local okA, errA = pcall(manager.UpdateLayoutInfo, manager)
  check(okA, "入口 A UpdateLayoutInfo 安全链路不报错/不触发 secret aura taint：" .. tostring(errA))
  check(securePluginCalls == secureBefore, "入口 A secureexecuterange 内未同步执行插件代码")
  check(taintedByPlugin == false, "入口 A 未把插件 taint 带入安全链路")
  check(Adapter.stats.a2Calls == a2Before, "入口 A 同步阶段未进入重排引擎")
  check(Adapter.stats.reorders == reordersBefore, "入口 A 同步阶段未改锚点")
  check(pendingTimers(0) == 0, "入口 A 无 hook 后不安排任何 0 延迟回调")
  check(pendingTimers(0.2) == 0 and pendingTimers(0.5) == 0, "入口 A 编辑模式中不安排重试/刷新")
  local snap = snapshotChain(module)
  checkNativeChain(module, "501,502", "入口 A 编辑模式布局")
  checkVisual(module, "501,502", "入口 A 编辑模式中视觉保持 Blizzard 原生布局")

  -- 编辑模式中插件自身 watch 到点：必须完全跳过重排，也不安排重试
  local dirtyBeforeFlush = module.markDirtyCount
  watchTick("编辑模式入口 A 后 watch")
  check(Adapter.editModeWasActive == true, "watch 在编辑模式中记录状态")
  check(Adapter.stats.a2Calls == a2Before, "编辑模式中 watch 不进入重排引擎")
  check(Adapter.stats.reorders == reordersBefore, "编辑模式中 watch 不重排")
  check(Adapter.stats.errors == 0, "编辑模式中 watch 无错误")
  check(module.markDirtyCount == dirtyBeforeFlush, "编辑模式中 watch 不调用 MarkDirty")
  check(pendingTimers(0) == 0 and pendingTimers(0.2) == 0 and pendingTimers(0.5) == 0,
    "编辑模式中 watch 不安排任何重试")
  check(flushTimers(0) == 0, "编辑模式中没有延迟重排回调可执行")
  checkChainUnchanged(snap, module, "编辑模式中 watch 后")
  checkNativeChain(module, "501,502", "编辑模式中 watch 后")
  checkVisual(module, "501,502", "入口 A 编辑模式中视觉未变")

  -- 9.2 编辑模式中的 RequestRefresh / CheckMapChange：全部跳过
  local pulseBefore = Adapter.lastPulseSig
  local rr = Adapter:RequestRefresh("edit-mode-test")
  check(rr == false, "编辑模式中 RequestRefresh 直接拒绝")
  check(Adapter.pending == false, "编辑模式中 RequestRefresh 不置 pending")
  check(Adapter.lastPulseSig == pulseBefore, "编辑模式中 RequestRefresh 不更新签名")
  check(pendingTimers(0.2) == 0, "编辑模式中 RequestRefresh 不安排去抖定时器")
  check(module.markDirtyCount == dirtyBeforeFlush, "编辑模式中 RequestRefresh 不调用 MarkDirty")

  QD.lastPolledMapID = currentMapID
  currentMapID = 200
  local ccOk, ccChanged = pcall(Adapter.CheckMapChange, Adapter)
  check(ccOk, "编辑模式中 CheckMapChange 不抛错")
  check(ccChanged == false, "编辑模式中 CheckMapChange 跳过地图检查")
  check(QD.lastPolledMapID == 100, "编辑模式中 CheckMapChange 不更新轮询基线")
  check(Adapter.pending == false and pendingTimers(0.2) == 0, "编辑模式中 CheckMapChange 不触发刷新")

  -- 9.3 入口 B：OnUpdate → InvokeOnAnyEditModeSystemAnchorChanged（编辑模式拖动/每帧入口）
  local secureBeforeB = securePluginCalls
  local okB1, errB1 = pcall(manager.OnUpdate, manager)
  local okB2, errB2 = pcall(manager.OnUpdate, manager)
  check(okB1 and okB2, "入口 B OnUpdate 安全链路不报错：" .. tostring(errB1 or errB2))
  check(securePluginCalls == secureBeforeB, "入口 B secureexecuterange 内未同步执行插件代码")
  check(taintedByPlugin == false, "入口 B 未把插件 taint 带入安全链路")
  check(Adapter.stats.a2Calls == a2Before, "入口 B 同步阶段未进入重排引擎")
  check(Adapter.stats.reorders == reordersBefore, "入口 B 同步阶段未改锚点")
  check(pendingTimers(0) == 0, "入口 B 两次 Update 不安排任何 0 延迟回调（无 hook）")
  check(pendingTimers(0.2) == 0 and pendingTimers(0.5) == 0, "入口 B 编辑模式中不安排重试")
  checkNativeChain(module, "501,502", "入口 B 编辑模式布局")
  checkVisual(module, "501,502", "入口 B 编辑模式中视觉保持原生布局")
  watchTick("编辑模式入口 B 后 watch")
  check(Adapter.stats.a2Calls == a2Before, "编辑模式中入口 B watch 不进入重排引擎")
  check(Adapter.stats.reorders == reordersBefore, "编辑模式中入口 B watch 不重排")
  check(pendingTimers(0) == 0 and pendingTimers(0.2) == 0 and pendingTimers(0.5) == 0,
    "编辑模式中入口 B watch 不安排重试")
  check(flushTimers(0) == 0, "编辑模式中入口 B 无延迟回调")
  checkVisual(module, "501,502", "入口 B 编辑模式中视觉未变")

  -- 9.4 退出编辑模式：ExitEditMode → InvokeOnAnyEditModeSystemAnchorChanged(true) → Update
  local secureBeforeExit = securePluginCalls
  local reordersBeforeExit = Adapter.stats.reorders
  local okExit, errExit = pcall(manager.ExitEditMode, manager)
  check(okExit, "退出编辑模式安全链路不报错：" .. tostring(errExit))
  check(securePluginCalls == secureBeforeExit, "退出编辑模式同步栈内未执行插件代码")
  check(taintedByPlugin == false, "退出编辑模式未引入 taint")
  check(Adapter.stats.reorders == reordersBeforeExit, "退出编辑模式同步阶段不重排")
  check(pendingTimers(0) == 0, "退出编辑模式布局本身不安排回调（无 hook）")
  checkVisual(module, "501,502", "退出编辑模式后、watch 前仍为原生视觉布局")
  watchTick("退出编辑模式 watch")
  check(Adapter.editModeWasActive == false, "退出编辑模式后清除编辑状态记录")
  check(pendingTimers(0) == 1, "退出编辑模式后自身 watch 安排下一帧重排回调")
  local snapExit = snapshotChain(module)
  flushTimers(0)
  check(Adapter.stats.reorders == reordersBeforeExit + 1, "退出编辑模式后下一帧完成视觉重排")
  checkChainUnchanged(snapExit, module, "退出编辑模式重排后")
  checkNativeChain(module, "501,502", "退出编辑模式重排后")
  checkVisual(module, "502,501", "退出编辑模式后视觉顺序=502,501")
  check(Adapter.stats.errors == 0, "退出编辑模式重排无错误")

  -- 9.5 退出编辑模式后补检跨区变化（编辑模式中被跳过的轮询不丢）
  currentMapID = 201
  local dirtyBeforeZone = module.markDirtyCount
  local ccExit = Adapter:CheckMapChange()
  check(ccExit == true, "退出编辑模式后补检到地图变化")
  check(Adapter.pending == true, "退出编辑模式后跨区变化重新排队刷新")
  check(pendingTimers(0.2) == 1, "跨区刷新安排 0.2s 去抖")
  flushTimers(0.2)
  check(module.markDirtyCount == dirtyBeforeZone, "退出编辑模式后的跨区刷新绝不调用 MarkDirty")
  check(module.addonTainted == false, "跨区刷新后追踪器未被污染")
  check(Adapter.pending == false, "去抖回调释放 pending")
  check(pendingTimers(0) == 1, "跨区去抖后只调度下一帧视觉重排，实际=" .. tostring(pendingTimers(0)))
  flushTimers(0)
  check(module.markDirtyCount == dirtyBeforeZone, "跨区视觉重排不调用 MarkDirty")
  checkVisual(module, "502,501", "跨区刷新后视觉顺序保持排序")
  checkNativeChain(module, "501,502", "跨区刷新后原生块链不变")
  check(Adapter.stats.errors == 0 and Adapter.lastError == nil, "跨区刷新无内部错误")
end

----------------------------------------------------------------
-- 10) 编辑模式中 /tts off / on：不立即 MarkDirty/不排队；退出后纯视觉恢复原生或恢复排序
----------------------------------------------------------------
resetMock()
addQuest(502, 40, true)
addQuest(501, 60, true)
do
  watchedIDs = { 501, 502 }
  local module = newModule({ watchList = { makeQuest(501), makeQuest(502) } })
  installA2(module)

  -- 先完成一次视觉排序（视觉 502,501；原生链 501,502）
  safeUpdate(module, "编辑模式 off 初始布局")
  watchTick("编辑模式 off 初始 watch")
  check(pendingTimers(0) == 1, "编辑模式 off 初始 watch 安排下一帧重排")
  flushTimers(0)
  checkVisual(module, "502,501", "编辑模式 off 初始视觉排序")

  local manager = newEditModeManager(function()
    module:Update(100000)
  end)
  manager.editModeActive = true
  _G.EditModeManagerFrame = manager

  local dirtyBefore = module.markDirtyCount
  local reordersBefore = Adapter.stats.reorders
  Adapter:SetEnabled(false)
  check(ns.db.enabled == false, "编辑模式中 off 仍写入 enabled=false")
  check(module.markDirtyCount == dirtyBefore, "编辑模式中 off 不立即调用 MarkDirty")
  check(module.addonTainted == false, "编辑模式中 off 不污染追踪器状态")
  check(Adapter.restoreNativeOnExit == true, "编辑模式中 off 记录待退出后恢复原生")
  check(pendingTimers(0) == 0 and pendingTimers(0.2) == 0 and pendingTimers(0.5) == 0,
    "编辑模式中 off 不安排布局/刷新/重排定时器")
  check(Adapter.stats.reorders == reordersBefore, "编辑模式中 off 不重排")
  checkVisual(module, "502,501", "编辑模式中 off 不改动既有视觉锚点")

  local secureBefore = securePluginCalls
  local okExit, errExit = pcall(manager.ExitEditMode, manager)
  check(okExit, "编辑模式 off 后退出安全链路不报错：" .. tostring(errExit))
  check(securePluginCalls == secureBefore, "编辑模式 off 后退出同步栈内未执行插件代码")
  check(taintedByPlugin == false, "编辑模式 off 后退出未引入 taint")
  check(module.markDirtyCount == dirtyBefore, "退出编辑模式同步阶段未立即 MarkDirty")
  check(module.addonTainted == false, "退出编辑模式同步阶段未污染追踪器状态")
  check(pendingTimers(0) == 0, "退出编辑模式同步阶段不安排回调（无 hook）")
  checkNativeChain(module, "501,502", "编辑模式 off 退出后原生块链不变")
  checkVisual(module, "501,502", "编辑模式 off 退出后 Blizzard 原生布局")

  -- 模拟退出编辑模式后视觉锚点仍停留在排序顺序（原生布局未覆盖视觉锚点）
  local b501 = module.usedBlocks[module.blockTemplate][501]
  local b502 = module.usedBlocks[module.blockTemplate][502]
  check(b501 ~= nil and b502 ~= nil, "块 501/502 存在")
  b501:ClearAllPoints()
  b502:ClearAllPoints()
  b502:SetPoint("TOP", module.ContentsFrame, "TOP", 0, module.fromHeaderOffsetY)
  b502:SetPoint("LEFT", 20, 0)
  b502:SetPoint("RIGHT")
  b501:SetPoint("TOP", b502, "BOTTOM", 0, module.fromBlockOffsetY)
  b501:SetPoint("LEFT", 20, 0)
  b501:SetPoint("RIGHT")
  checkVisual(module, "502,501", "模拟退出编辑模式后视觉仍为排序顺序")

  watchTick("off 退出后 watch")
  check(module.markDirtyCount == dirtyBefore, "退出编辑模式后 watch 纯视觉恢复原生顺序，绝不调用 MarkDirty")
  check(module.isDirty == false and module.addonTainted == false, "退出后 watch 恢复原生不污染追踪器状态")
  check(Adapter.restoreNativeOnExit == false, "退出后清除待恢复标记")
  check(Adapter.stats.reorders == reordersBefore, "停用恢复原生不计入重排计数")
  check(pendingTimers(0) == 0 and pendingTimers(0.2) == 0, "停用恢复原生不安排重排定时器")
  checkNativeChain(module, "501,502", "停用退出后原生块链不变")
  checkVisual(module, "501,502", "停用退出后 watch 纯视觉恢复原生顺序")
  check(Adapter.stats.errors == 0 and Adapter.lastError == nil, "停用退出恢复原生无内部错误")
  watchTick("off 退出后第二次 watch")
  check(module.markDirtyCount == dirtyBefore, "恢复标记清除后不重复 MarkDirty")
  check(pendingTimers(0) == 0, "恢复原生后第二次 watch 不安排重排")
  checkVisual(module, "501,502", "停用退出后保持原生视觉布局")

  -- 编辑模式中重新启用：不排队刷新；自身 watch 仍运行但跳过；退出后由 watch 恢复排序
  manager.editModeActive = true
  resetTimers()
  local dirtyBeforeReenable = module.markDirtyCount
  Adapter:SetEnabled(true)
  check(ns.db.enabled == true, "编辑模式中 on 写入 enabled=true")
  check(Adapter.pending == false, "编辑模式中 on 不排队 RequestRefresh")
  check(pendingTimers(0.2) == 0, "编辑模式中 on 不安排去抖刷新定时器")
  check(pendingTimers(0) == 0, "编辑模式中 on 不触发布局重排定时器")
  check(pendingTimers(0.5) == 1, "编辑模式中 on 仅挂插件自身低频 watch 定时器")
  check(Adapter.stats.reorders == reordersBefore, "编辑模式中 on 不重排")
  check(module.markDirtyCount == dirtyBeforeReenable, "编辑模式中 on 不调用 MarkDirty")
  check(flushTimers(0.5) == 1, "编辑模式中 on 的 watch tick 可执行")
  check(Adapter.stats.reorders == reordersBefore and pendingTimers(0) == 0 and pendingTimers(0.2) == 0,
    "编辑模式中 watch tick 只跳过，不安排重排")
  check(module.addonTainted == false, "编辑模式中 on/watch 不污染追踪器状态")
  resetTimers()

  local okExit2, errExit2 = pcall(manager.ExitEditMode, manager)
  check(okExit2, "编辑模式 on 后退出安全链路不报错：" .. tostring(errExit2))
  check(pendingTimers(0) == 0, "退出编辑模式同步阶段不安排回调（无 hook）")
  check(module.markDirtyCount == dirtyBeforeReenable, "退出编辑模式同步阶段仍不调用 MarkDirty")
  watchTick("on 退出后 watch")
  check(pendingTimers(0) == 1, "退出编辑模式后自身 watch 安排下一帧重排回调")
  check(module.markDirtyCount == dirtyBeforeReenable, "退出编辑模式后 watch 重排不调用 MarkDirty")
  flushTimers(0)
  check(Adapter.stats.reorders == reordersBefore + 1, "退出编辑模式后恢复视觉重排")
  checkVisual(module, "502,501", "重新启用退出后视觉排序")
  checkNativeChain(module, "501,502", "重新启用退出后原生块链不变")
  check(module.addonTainted == false and module.isDirty == false, "重新启用退出后追踪器未被污染")
  check(Adapter.stats.errors == 0 and Adapter.lastError == nil, "重新启用退出链路无内部错误")
end

----------------------------------------------------------------
-- 11) 安全守卫：损坏的链 / 外部锚点依赖时拒绝重排且不抛错
----------------------------------------------------------------
resetMock()
do
  local module = newModule({ watchList = {} })
  Adapter.channel = "A2"
  Adapter.installed = true
  Adapter.module = module

  -- 11.1 链自身成环：ReorderBlocks 应直接放弃
  local b1 = newBlock(module, module.blockTemplate)
  b1.id = 1
  b1:Init()
  b1.parentModule = module
  local b2 = newBlock(module, module.blockTemplate)
  b2.id = 2
  b2:Init()
  b2.parentModule = module
  module.firstBlock = b1
  module.lastBlock = b2
  b1.nextBlock = b2
  b2.nextBlock = b1
  local okCycle = pcall(Adapter.ReorderBlocks, Adapter, module)
  check(okCycle == true, "链自身成环时 ReorderBlocks 不抛错")
  check((b1.__setPointCalls or 0) == 0 and (b2.__setPointCalls or 0) == 0, "链自身成环时不改锚点")
  check(Adapter.stats.reorders == 0, "链自身成环时不计入重排")
end

resetMock()
addQuest(502, 40, true)
addQuest(501, 60, true)
do
  local watchList = { makeQuest(501), makeQuest(502) }
  watchedIDs = { 501, 502 }
  local module = newModule({ watchList = watchList })
  installA2(module)
  safeUpdate(module, "A2 外部依赖初始布局")
  watchTick("A2 外部依赖初始 watch")
  check(pendingTimers(0) == 1, "外部依赖初始 watch 安排下一帧重排")
  flushTimers(0)
  checkVisual(module, "502,501", "A2 外部依赖初始视觉排序")
  -- 再次原生布局（不触发 watch），使块链与视觉均为原生 501,502
  safeUpdate(module, "A2 外部依赖二次布局")
  check(pendingTimers(0) == 0, "二次原生布局不安排插件回调")
  checkNativeChain(module, "501,502", "A2 外部依赖二次原生布局")
  checkVisual(module, "501,502", "A2 外部依赖二次原生视觉布局")
  local block502 = module.usedBlocks[module.blockTemplate][502]
  check(block502 ~= nil, "502 块存在")
  module.ContentsFrame.__points = {
    { point = "TOP", relativeTo = block502, relativePoint = "TOP", x = 0, y = 0 },
  }
  local reordersBefore = Adapter.stats.reorders
  local okGuard = pcall(Adapter.ReorderBlocks, Adapter, module)
  check(okGuard == true, "ContentsFrame 依赖首块时安全拒绝重排而不抛错")
  check(Adapter.stats.reorders == reordersBefore, "拒绝环锚时不增加重排计数")
  check(Adapter.lastError ~= nil, "拒绝环锚时记录 lastError")
  local blocks = chainInfo(module)
  check(not hasAnchorCycle(blocks), "拒绝环锚后锚点图无环")
  module.ContentsFrame.__points = {}
  resetTimers()
end

----------------------------------------------------------------
-- 12) 选中（超级追踪）任务置顶：外图红也排第一，取消后恢复本图→颜色排序
----------------------------------------------------------------
resetMock()
addQuest(701, 70, false) -- 外图·红
addQuest(702, 40, true)  -- 本图·灰
addQuest(703, 60, true)  -- 本图·黄
addQuest(704, 55, true)  -- 本图·绿
do
  watchedIDs = { 702, 703, 704, 701 }
  local watchList = { makeQuest(702), makeQuest(703), makeQuest(704), makeQuest(701) }
  superTrackedQuestID = 701
  local module = newModule({ watchList = watchList, superTrackedQuestID = 701 })
  installA2(module)

  safeUpdate(module, "选中任务初始布局")
  checkNativeChain(module, "702,703,704,701", "选中任务初始布局")
  checkVisual(module, "702,703,704,701", "选中任务初始原生视觉")

  local k701 = QD:BuildKey(701)
  local k702 = QD:BuildKey(702)
  check(k701 and k701.selected == true, "超级追踪任务 q701 key.selected=true")
  check(k702 and k702.selected == false, "普通任务 q702 key.selected=false")
  check(E.Compare(k701, k702), "选中的外图红任务 q701 排序压过本图灰任务 q702")

  local dirtyBefore = module.markDirtyCount
  local reordersBefore = Adapter.stats.reorders
  watchTick("选中任务 watch #1")
  check(pendingTimers(0) == 1, "选中任务 watch 安排下一帧重排")
  check(module.markDirtyCount == dirtyBefore, "选中任务 watch 不调用 MarkDirty")
  flushTimers(0)
  check(Adapter.stats.reorders == reordersBefore + 1, "选中任务完成 1 次视觉重排")
  check(module.markDirtyCount == dirtyBefore, "选中任务视觉重排不调用 MarkDirty")
  check(module.addonTainted == false and module.isDirty == false, "选中任务视觉重排不污染追踪器状态")
  checkNativeChain(module, "702,703,704,701", "选中任务重排后原生块链不变")
  -- 选中 701 第一；其余本图灰 702、本图绿 704、本图黄 703
  checkVisual(module, "701,702,704,703", "选中任务语义排序视觉")
  check(Adapter.stats.errors == 0 and Adapter.lastError == nil, "选中任务重排无内部错误")

  -- 切换超级追踪到 703（本图黄）：703 置顶，其余保持本图→颜色
  superTrackedQuestID = 703
  module.superTrackedQuestID = 703
  watchTick("选中任务 watch #2")
  check(pendingTimers(0) == 1, "切换选中后 watch 安排下一帧重排")
  flushTimers(0)
  check(Adapter.stats.reorders == reordersBefore + 2, "切换选中后完成第 2 次视觉重排")
  checkVisual(module, "703,702,704,701", "切换选中到 q703 后视觉顺序")
  checkNativeChain(module, "702,703,704,701", "切换选中后原生块链不变")

  -- 取消超级追踪：恢复纯 本图→颜色（702 灰, 704 绿, 703 黄, 701 外图红）
  superTrackedQuestID = nil
  module.superTrackedQuestID = nil
  watchTick("选中任务 watch #3")
  check(pendingTimers(0) == 1, "取消选中后 watch 安排下一帧重排")
  flushTimers(0)
  check(Adapter.stats.reorders == reordersBefore + 3, "取消选中后完成第 3 次视觉重排")
  checkVisual(module, "702,704,703,701", "取消选中后恢复本图优先与颜色排序")
  checkNativeChain(module, "702,703,704,701", "取消选中后原生块链不变")
  check(module.markDirtyCount == dirtyBefore, "选中/取消全程不调用 MarkDirty")
  check(module.addonTainted == false, "选中/取消全程不污染追踪器状态")
  check(Adapter.stats.errors == 0 and Adapter.lastError == nil, "选中/取消全程无内部错误")
end

print(string.format("Tracker layout/EditMode safety tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
