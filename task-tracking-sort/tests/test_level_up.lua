-- 离线回归测试：角色升级（PLAYER_LEVEL_UP）链路 + EditMode secureexecuterange 零插件代码
-- 加载真实 Core / Compat / QuestData / SortEngine / TrackerAdapter 源码，
-- mock WoW API、任务追踪模块、C_Timer、hooksecurefunc 与 EditMode 安全执行链路。
--
-- 实机证据（2026-12-18 21:23:49，0.1.4；2026-12-22 12:56 0.1.4 复现）：
--   EditModeManager:UpdateLayoutInfo → InvokeOnAnyEditModeSystemAnchorChanged
--   → secureexecuterange → ObjectiveTrackerFrame:Update → module.Update
-- 0.1.4 的 hooksecurefunc(module, "Update", ...) 回调仍在安全链路内同步执行插件代码；
-- 0.1.5 虽移除 hook，但 RequestRefresh / 停用恢复仍调用 module:MarkDirty() 写暴雪状态
-- （SetDirtyMethod 调度 dirtyCallback → Update → ShouldShowMawBuffs 访问 secret aura），
-- 同样污染 Blizzard 并报：
--   GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'
--
-- 本测试要求（0.1.6）：
--   1. TryInstall 不对 module.Update 安装任何 hooksecurefunc；
--   2. 等级升级事件触发后 0.2s 去抖只做缓存失效与下一帧视觉重排，绝不调用 module:MarkDirty；
--   3. 升级引发的 EditMode UpdateLayoutInfo 安全链路内插件代码零执行、零定时器、无 taint；
--   4. 安全链路结束后由插件自身低频定时器补做视觉重排，原生块链不变；
--   5. SUPER_TRACKING_CHANGED 事件使缓存失效并把选中/超级追踪任务排到视觉第一位；
--   6. 事件处理器对内部异常做 pcall 兜底，不向客户端冒泡弹窗。

local ns = {}
local caps = {}

local function loadAddon(path)
  local chunk = assert(loadfile(path))
  chunk("TaskTrackingSort", ns)
end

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
-- 计时器 / hooksecurefunc / EditMode 安全链路 mock
----------------------------------------------------------------

local timers = {}
local inSecureRange = false
local taintedByPlugin = false
local securePluginCalls = 0
local secureHooks = {}

local function resetTimers()
  timers = {}
end

local function pendingTimers(delay)
  local list = timers[tostring(delay)]
  return list and #list or 0
end

local function totalPendingTimers()
  local n = 0
  for _, list in pairs(timers) do
    n = n + #list
  end
  return n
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

local function notePluginCodeInSecureRange()
  if inSecureRange then
    taintedByPlugin = true
    securePluginCalls = securePluginCalls + 1
  end
end

C_Timer = {
  After = function(delay, fn)
    -- 0.1.4 的 hook 回调在 secureexecuterange 内调用 C_Timer.After；实机证明这会污染安全链路。
    notePluginCodeInSecureRange()
    local key = tostring(delay)
    timers[key] = timers[key] or {}
    table.insert(timers[key], fn)
    return true
  end,
}

hooksecurefunc = function(owner, key, fn)
  local orig = owner[key]
  if type(orig) ~= "function" then
    error("hooksecurefunc target missing: " .. tostring(key), 0)
  end
  secureHooks[#secureHooks + 1] = { owner = owner, key = key, fn = fn }
  owner[key] = function(...)
    -- hook 包装本身就是插件代码；被安全链路同步调用即视为污染。
    notePluginCodeInSecureRange()
    local a, b, c, d, e, f = orig(...)
    fn(...)
    return a, b, c, d, e, f
  end
end

secureexecuterange = function(list, fn)
  for i = 1, #list do
    fn(i, list[i])
  end
end

-- 模拟实机等级升级时 Blizzard 的 EditMode UpdateLayoutInfo 安全链路：
-- secureexecuterange 内同步执行 ObjectiveTrackerFrame:Update（含 module.Update），
-- 随后同链路访问 secret aura（若被插件污染则抛出实机同款错误）。
local function runSecureTrackerLayout(module)
  inSecureRange = true
  taintedByPlugin = false
  local ok, err = pcall(function()
    secureexecuterange({ true }, function()
      module:Update()
      -- 模拟 Blizzard 同链路后续访问 secret aura
      if taintedByPlugin then
        error("GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'", 0)
      end
    end)
  end)
  inSecureRange = false
  return ok, err
end

----------------------------------------------------------------
-- Frame / Block / Module mock
----------------------------------------------------------------

local FrameProto = {}
function FrameProto:ClearAllPoints()
  self.__points = {}
end
function FrameProto:GetNumPoints()
  return #(self.__points or {})
end
function FrameProto:GetPoint(i)
  local p = self.__points and self.__points[i]
  if not p then return nil end
  return p.point, p.relativeTo, p.relativePoint, p.x, p.y
end
function FrameProto:SetPoint(point, relativeTo, relativePoint, x, y)
  if type(relativeTo) == "number" then
    x = relativeTo
    y = relativePoint
    relativeTo = self.__parent
    relativePoint = point
  elseif relativeTo == nil then
    relativeTo = self.__parent
    relativePoint = point
    x, y = 0, 0
  elseif type(relativeTo) == "string" then
    relativePoint = relativeTo
    relativeTo = self.__parent
    x, y = 0, 0
  end
  x, y = x or 0, y or 0
  if not point then point = "CENTER" end
  self.__points = self.__points or {}
  for i = 1, #self.__points do
    if self.__points[i].point == point then
      table.remove(self.__points, i)
      break
    end
  end
  self.__points[#self.__points + 1] = {
    point = point,
    relativeTo = relativeTo,
    relativePoint = relativePoint or point,
    x = x,
    y = y,
  }
end

local function newFrame(name, parent)
  return setmetatable({ __name = name, __parent = parent, __points = {} }, { __index = FrameProto })
end

local function newBlock(module, id)
  local blk = setmetatable({
    id = id,
    __parent = module.ContentsFrame,
    __points = {},
    fixedWidth = false,
    offsetX = 20,
  }, { __index = FrameProto })
  module.usedBlocks[id] = blk
  return blk
end

local function newModule(watchList)
  local module = {
    watchList = watchList or {},
    usedBlocks = {},
    numCachedBlocks = 0,
    cachedOrderList = nil,
    sliding = false,
    fromHeaderOffsetY = -10,
    fromBlockOffsetY = -10,
    blockOffsetX = 20,
    markDirtyCount = 0,
    updateCount = 0,
    addonTainted = false,
    isDirty = false,
    firstBlock = nil,
    lastBlock = nil,
  }
  module.ContentsFrame = newFrame("ContentsFrame")

  function module:AnchorBlock(block)
    block:ClearAllPoints()
    local anchor = self.lastBlock or self.ContentsFrame
    local relPoint = self.lastBlock and "BOTTOM" or "TOP"
    local offsetY = self.lastBlock and self.fromBlockOffsetY or self.fromHeaderOffsetY
    block:SetPoint("TOP", anchor, relPoint, 0, offsetY)
    block:SetPoint("LEFT", block.offsetX or self.blockOffsetX, 0)
    if not block.fixedWidth then
      block:SetPoint("RIGHT")
    end
  end

  function module:LayoutBlock(block)
    if self.lastBlock then
      self.lastBlock.nextBlock = block
    end
    self.lastBlock = block
    if not self.firstBlock then
      self.firstBlock = block
    end
    self:AnchorBlock(block)
  end

  function module:Update()
    self.updateCount = self.updateCount + 1
    if self.addonTainted then
      -- 插件调用过 MarkDirty 后，Blizzard 的 Update 链路被 taint，随后访问 secret aura 会报错
      error("GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'", 0)
    end
    self.isDirty = false
    self.firstBlock = nil
    self.lastBlock = nil
    for _, blk in pairs(self.usedBlocks) do
      blk.nextBlock = nil
    end
    for i = 1, #self.watchList do
      local qid = self.watchList[i]:GetID()
      local blk = self.usedBlocks[qid]
      if not blk then blk = newBlock(self, qid) end
      self:LayoutBlock(blk)
    end
  end

  function module:MarkDirty()
    self.markDirtyCount = self.markDirtyCount + 1
    self.isDirty = true
    -- 插件调用 MarkDirty 即写暴雪模块状态（0.1.5 残留根因），标记为已被插件污染
    self.addonTainted = true
  end

  function module:IsSliding()
    return self.sliding == true
  end

  function module:BuildQuestWatchInfos()
    local infos = {}
    for i = 1, #self.watchList do
      infos[#infos + 1] = { quest = self.watchList[i], index = i }
    end
    return infos
  end

  return module
end

local function nativeChainString(module)
  local ids = {}
  local cursor = module.firstBlock
  local guard = 0
  while cursor and guard < 100 do
    guard = guard + 1
    ids[#ids + 1] = tostring(cursor.id)
    cursor = cursor.nextBlock
  end
  return table.concat(ids, ",")
end

-- 由 TOP 锚点链推导视觉顺序（与 TrackerAdapter 的锚点结构一致）
local function visualOrderString(module)
  local byId = {}
  local all = {}
  for id, blk in pairs(module.usedBlocks) do
    byId[id] = blk
    all[#all + 1] = blk
  end
  local first = nil
  for i = 1, #all do
    local blk = all[i]
    local p, rel = blk:GetPoint(1)
    if p == "TOP" and rel == module.ContentsFrame then
      first = blk
      break
    end
  end
  local ids = {}
  local cursor = first
  local seen = {}
  while cursor and not seen[cursor] do
    seen[cursor] = true
    ids[#ids + 1] = tostring(cursor.id)
    local found = nil
    for i = 1, #all do
      local blk = all[i]
      local p, rel = blk:GetPoint(1)
      if p == "TOP" and rel == cursor then
        found = blk
        break
      end
    end
    cursor = found
  end
  return table.concat(ids, ",")
end

----------------------------------------------------------------
-- 任务 / 地图 / 难度颜色 mock（随玩家等级动态变化）
----------------------------------------------------------------

local mapInfos = {
  [1] = { name = "Continent", mapType = 2, parentMapID = 0 },
  [100] = { name = "ZoneA", mapType = 3, parentMapID = 1 },
}

local playerLevel = 50
local currentMapID = 100
local difficultyLevels = {}
local questTitles = {}

local colorTables = {
  grey = { r = 0.6, g = 0.6, b = 0.6 },
  green = { r = 0.2, g = 0.9, b = 0.2 },
  yellow = { r = 0.9, g = 0.8, b = 0.2 },
  orange = { r = 0.9, g = 0.5, b = 0.1 },
  red = { r = 0.9, g = 0.2, b = 0.2 },
}

QuestDifficultyColors = {
  standard = colorTables.green,
  difficult = colorTables.yellow,
  verydifficult = colorTables.orange,
  impossible = colorTables.red,
  trivial = colorTables.grey,
}

-- 与客户端一致的现代难度颜色分档（随玩家等级动态变化）
GetQuestDifficultyColor = function(questLevel)
  local diff = questLevel - playerLevel
  if diff >= 5 then return colorTables.red end
  if diff >= 3 then return colorTables.orange end
  if diff >= -4 then return colorTables.yellow end
  if -diff <= 5 then return colorTables.green end
  return colorTables.grey
end

C_Map = {
  GetBestMapForUnit = function() return currentMapID end,
  GetMapInfo = function(id) return mapInfos[id] end,
}

local superTrackedQuestID = nil
C_SuperTrack = {
  GetSuperTrackedQuestID = function() return superTrackedQuestID end,
}

C_QuestLog = {
  GetNumQuestLogEntries = function() return 20, 20 end,
  GetQuestsOnMap = function() return {} end,
  GetQuestDifficultyLevel = function(questID) return difficultyLevels[questID] end,
  IsOnMap = function(questID) return true end,
  GetTitleForQuestID = function(questID) return questTitles[questID] end,
  GetNumQuestWatches = function() return 0 end,
  GetQuestIDForQuestWatchIndex = function() return nil end,
}

UnitEffectiveLevel = function() return playerLevel end
UnitLevel = function() return playerLevel end
UnitQuestTrivialLevelRange = function() return 5 end

local function makeQuest(id)
  return {
    GetID = function() return id end,
    IsComplete = function() return false end,
    IsCalling = function() return false end,
  }
end

----------------------------------------------------------------
-- Core 事件泵 mock + 加载真实源码（TOC 顺序）
----------------------------------------------------------------

local pump = nil
CreateFrame = function(_, name)
  pump = {
    name = name,
    registered = {},
    scripts = {},
  }
  function pump:RegisterEvent(event)
    self.registered[event] = true
  end
  function pump:SetScript(name, fn)
    self.scripts[name] = fn
  end
  function pump:GetScript(name)
    return self.scripts[name]
  end
  function pump:Fire(event, arg1)
    local fn = assert(self.scripts.OnEvent, "OnEvent 未注册")
    local ok, err = pcall(fn, self, event, arg1)
    return ok, err
  end
  return pump
end
SlashCmdList = {}

loadAddon("TaskTrackingSort/Core.lua")
loadAddon("TaskTrackingSort/Compat.lua")
loadAddon("TaskTrackingSort/QuestData.lua")
loadAddon("TaskTrackingSort/SortEngine.lua")
loadAddon("TaskTrackingSort/TrackerAdapter.lua")

local E = assert(ns.SortEngine, "SortEngine 未加载")
local QD = assert(ns.QuestData, "QuestData 未加载")
local Adapter = assert(ns.Adapter, "TrackerAdapter 未加载")

check(pump ~= nil, "Core 创建了事件泵")
check(pump and pump.registered["PLAYER_LEVEL_UP"] == true, "Core 注册 PLAYER_LEVEL_UP 事件")
check(pump and pump.registered["SUPER_TRACKING_CHANGED"] == true, "Core 注册 SUPER_TRACKING_CHANGED 事件")

-- 初始化 SavedVariables
local okLoaded, errLoaded = pump:Fire("ADDON_LOADED", "TaskTrackingSort")
check(okLoaded, "ADDON_LOADED 初始化不抛错：" .. tostring(errLoaded))
check(type(ns.db) == "table" and ns.db.enabled == true, "默认启用状态初始化")

----------------------------------------------------------------
-- 场景 1：50 级初始布局 → 升级 55 → 安全链路零插件代码 → 自身定时器重排
----------------------------------------------------------------

difficultyLevels = {
  [601] = 55, -- 50 级：红；55 级：黄（level 55）
  [602] = 54, -- 50 级：橙；55 级：黄（level 54）
  [603] = 48, -- 50 级：黄；55 级：灰
  [604] = 45, -- 50 级：绿；55 级：灰
  [605] = 40, -- 灰
}
questTitles = { [601] = "Q601", [602] = "Q602", [603] = "Q603", [604] = "Q604", [605] = "Q605" }

local module = newModule({
  makeQuest(601), makeQuest(602), makeQuest(603), makeQuest(604), makeQuest(605),
})
_G.QuestObjectiveTracker = module

local okLogin, errLogin = pump:Fire("PLAYER_LOGIN")
check(okLogin, "PLAYER_LOGIN 不抛错：" .. tostring(errLogin))
check(Adapter.installed == true and Adapter.channel == "A2", "PLAYER_LOGIN 后接入 A2")
check(Adapter.module == module, "接入默认任务追踪模块")

-- 0.1.4 遗留：TryInstall 安装 hooksecurefunc(module.Update)；0.1.5 要求零 hook
check(#secureHooks == 0, "不安装任何 hooksecurefunc（尤其不得 hook module.Update），实际=" .. tostring(#secureHooks))
check(module.Update ~= nil, "module.Update 保持可调用")

-- 清掉 PLAYER_LOGIN / 首次安装触发的去抖刷新与轮询定时器（不改变状态）
flushTimers(0.2)

-- 初始 Blizzard 原生布局（模块按观察列表顺序布局）
module:Update()
check(nativeChainString(module) == "601,602,603,604,605",
  "初始原生块链=601..605，实际=" .. nativeChainString(module))

-- 触发插件自身布局同步路径（0.1.4 由 hook 的 0 延迟回调；0.1.5 由自身定时器 tick 调度）
if type(Adapter.TickVisualWatch) == "function" then
  Adapter:TickVisualWatch()
end
flushTimers(0)
check(visualOrderString(module) == "605,604,603,602,601",
  "50 级初始视觉顺序（灰→绿→黄→橙→红），实际=" .. visualOrderString(module))
check(nativeChainString(module) == "601,602,603,604,605", "初始重排后原生块链不变")
check(Adapter.stats.errors == 0, "初始重排无内部错误")

local k601Before = QD:BuildKey(601)
local k603Before = QD:BuildKey(603)
check(k601Before and k601Before.color == E.RED, "50 级 q601 颜色=红，实际=" .. tostring(k601Before and k601Before.color))
check(k603Before and k603Before.color == E.YELLOW, "50 级 q603 颜色=黄，实际=" .. tostring(k603Before and k603Before.color))

----------------------------------------------------------------
-- 角色升级到 55：【每次升级弹错】的回归核心
----------------------------------------------------------------

playerLevel = 55
local dirtyBefore = module.markDirtyCount
local updateBefore = module.updateCount
resetTimers()

local okLevel, errLevel = pump:Fire("PLAYER_LEVEL_UP", 55)
check(okLevel, "PLAYER_LEVEL_UP 事件处理不抛错：" .. tostring(errLevel))
check(ns.lastEventError == nil, "PLAYER_LEVEL_UP 无被捕获事件异常：" .. tostring(ns.lastEventError))
check(pendingTimers(0.2) == 1, "PLAYER_LEVEL_UP 安排一次 0.2s 去抖刷新，实际=" .. tostring(pendingTimers(0.2)))
check(module.markDirtyCount == dirtyBefore, "去抖窗口内不立即 MarkDirty")

flushTimers(0.2)
check(module.markDirtyCount == dirtyBefore, "去抖结束绝不调用 MarkDirty（不写暴雪脏标记）")
check(module.isDirty == false and module.addonTainted == false, "去抖后不污染追踪器状态")
check(pendingTimers(0) == 1, "去抖后只调度下一帧视觉重排，实际=" .. tostring(pendingTimers(0)))
check(pendingTimers(0.2) == 0, "去抖回调不重复安排 0.2s")

-- 等级变化后缓存代际刷新：颜色档位按 55 级重算
local k601After = QD:BuildKey(601)
local k602After = QD:BuildKey(602)
local k603After = QD:BuildKey(603)
local k605After = QD:BuildKey(605)
check(k601After and k601After.color == E.YELLOW,
  "55 级 q601 颜色=黄（红→黄），实际=" .. tostring(k601After and k601After.color))
check(k602After and k602After.color == E.YELLOW,
  "55 级 q602 颜色=黄（橙→黄），实际=" .. tostring(k602After and k602After.color))
check(k603After and k603After.color == E.GREY,
  "55 级 q603 颜色=灰（黄→灰），实际=" .. tostring(k603After and k603After.color))
check(k605After and k605After.color == E.GREY,
  "55 级 q605 颜色=灰，实际=" .. tostring(k605After and k605After.color))

flushTimers(0)
check(module.markDirtyCount == dirtyBefore, "视觉重排不调用 MarkDirty")
check(module.addonTainted == false, "视觉重排不污染追踪器状态")
local expected55 = "605,604,603,602,601"
-- 55 级：灰(605 lvl40,604 lvl45,603 lvl48) → 黄(602 lvl54,601 lvl55)
check(visualOrderString(module) == expected55,
  "55 级升级后视觉顺序正确，实际=" .. visualOrderString(module))
check(nativeChainString(module) == "601,602,603,604,605", "55 级升级重排后原生块链不变")
check(Adapter.stats.errors == 0 and Adapter.lastError == nil,
  "55 级升级链路无内部错误：" .. tostring(Adapter.lastError))

-- 模拟等级升级时 Blizzard 在 EditMode 安全链路内同步更新任务追踪器：
-- UpdateLayoutInfo → InvokeOnAnyEditModeSystemAnchorChanged → secureexecuterange → module.Update
local timersBeforeSecure = totalPendingTimers()
local okSecure, errSecure = runSecureTrackerLayout(module)
check(okSecure, "等级升级安全链路不报错/无 secret aura taint：" .. tostring(errSecure))
check(taintedByPlugin == false, "安全链路内未执行任何插件代码（taint=false）")
check(securePluginCalls == 0, "安全链路内插件代码/API 调用数=0，实际=" .. tostring(securePluginCalls))
check(totalPendingTimers() == timersBeforeSecure, "安全链路内未安排任何插件定时器")
check(module.updateCount == updateBefore + 1, "安全链路内 Blizzard 原生布局已执行")
check(nativeChainString(module) == "601,602,603,604,605", "安全链路布局后原生块链不变")
check(module.markDirtyCount == dirtyBefore, "安全链路后 MarkDirty 计数不增长")
check(module.addonTainted == false, "安全链路后追踪器未被污染")

-- 安全链路结束后，插件自身定时器（非 Blizzard 回调栈）检测到视觉顺序漂移并重排
if type(Adapter.TickVisualWatch) == "function" then
  Adapter:TickVisualWatch()
end
check(pendingTimers(0) >= 1, "自身布局同步调度下一帧视觉重排")
flushTimers(0)
check(module.markDirtyCount == dirtyBefore, "安全链路后 watch 重排不调用 MarkDirty")
check(visualOrderString(module) == expected55,
  "安全链路后视觉顺序恢复正确，实际=" .. visualOrderString(module))
check(nativeChainString(module) == "601,602,603,604,605", "安全链路后重排原生块链不变")
check(Adapter.stats.errors == 0 and Adapter.lastError == nil,
  "安全链路后重排无内部错误：" .. tostring(Adapter.lastError))

----------------------------------------------------------------
-- 连续再次升级到 60：每次升级都不应弹错/不应污染安全链路
----------------------------------------------------------------

playerLevel = 60
resetTimers()
local dirtyBefore2 = module.markDirtyCount
local updateBefore2 = module.updateCount
local okLevel2, errLevel2 = pump:Fire("PLAYER_LEVEL_UP", 60)
check(okLevel2, "第二次 PLAYER_LEVEL_UP 不抛错：" .. tostring(errLevel2))
check(ns.lastEventError == nil, "第二次 PLAYER_LEVEL_UP 无被捕获事件异常：" .. tostring(ns.lastEventError))
check(pendingTimers(0.2) == 1, "第二次升级同样安排 0.2s 去抖刷新")
check(module.markDirtyCount == dirtyBefore2, "第二次升级去抖窗口内不调用 MarkDirty")
flushTimers(0.2)
check(module.markDirtyCount == dirtyBefore2, "第二次升级去抖结束绝不调用 MarkDirty")
check(module.isDirty == false and module.addonTainted == false, "第二次升级去抖后不污染追踪器状态")
check(pendingTimers(0) == 1, "第二次升级去抖后只调度下一帧视觉重排，实际=" .. tostring(pendingTimers(0)))

local k601Lv60 = QD:BuildKey(601)
local k602Lv60 = QD:BuildKey(602)
check(k601Lv60 and k601Lv60.color == E.GREEN,
  "60 级 q601 颜色=绿，实际=" .. tostring(k601Lv60 and k601Lv60.color))
check(k602Lv60 and k602Lv60.color == E.GREY,
  "60 级 q602 颜色=灰，实际=" .. tostring(k602Lv60 and k602Lv60.color))

flushTimers(0)
check(module.markDirtyCount == dirtyBefore2, "第二次升级视觉重排不调用 MarkDirty")
check(module.addonTainted == false, "第二次升级视觉重排不污染追踪器状态")
check(visualOrderString(module) == "605,604,603,602,601",
  "60 级升级后视觉顺序正确，实际=" .. visualOrderString(module))
check(nativeChainString(module) == "601,602,603,604,605", "60 级升级后原生块链不变")
check(Adapter.stats.errors == 0 and Adapter.lastError == nil,
  "第二次升级链路无内部错误：" .. tostring(Adapter.lastError))

local okSecure2, errSecure2 = runSecureTrackerLayout(module)
check(okSecure2, "第二次升级安全链路不报错：" .. tostring(errSecure2))
check(taintedByPlugin == false and securePluginCalls == 0, "第二次升级安全链路无 taint")
check(module.updateCount == updateBefore2 + 1, "第二次升级安全链路内 Blizzard 原生布局已执行")
check(module.markDirtyCount == dirtyBefore2 and module.addonTainted == false,
  "第二次升级安全链路后仍无 MarkDirty/无污染")
check(nativeChainString(module) == "601,602,603,604,605", "第二次升级安全链路布局后原生块链不变")
if type(Adapter.TickVisualWatch) == "function" then
  Adapter:TickVisualWatch()
end
check(pendingTimers(0) >= 1, "第二次升级安全链路后自身定时器调度下一帧视觉重排")
flushTimers(0)
check(module.markDirtyCount == dirtyBefore2, "第二次升级安全链路后 watch 重排不调用 MarkDirty")
check(visualOrderString(module) == "605,604,603,602,601",
  "第二次升级安全链路后视觉顺序正确，实际=" .. visualOrderString(module))
check(nativeChainString(module) == "601,602,603,604,605", "第二次升级安全链路后重排原生块链不变")
check(Adapter.stats.errors == 0 and Adapter.lastError == nil, "连续升级后内部错误计数仍为 0")

----------------------------------------------------------------
-- 选中（超级追踪）任务置顶：SUPER_TRACKING_CHANGED → 下一帧视觉重排
----------------------------------------------------------------

resetTimers()
local dirtyBeforeSuper = module.markDirtyCount
superTrackedQuestID = 603
local okSuper, errSuper = pump:Fire("SUPER_TRACKING_CHANGED")
check(okSuper, "SUPER_TRACKING_CHANGED 事件处理不抛错：" .. tostring(errSuper))
check(ns.lastEventError == nil, "SUPER_TRACKING_CHANGED 无被捕获事件异常：" .. tostring(ns.lastEventError))
check(pendingTimers(0.2) == 1, "SUPER_TRACKING_CHANGED 安排一次 0.2s 去抖刷新")
check(pendingTimers(0) == 0, "SUPER_TRACKING_CHANGED 去抖前不提前重排")
check(module.markDirtyCount == dirtyBeforeSuper, "SUPER_TRACKING_CHANGED 不调用 MarkDirty")

local k603Sel = QD:BuildKey(603)
local k605Unsel = QD:BuildKey(605)
check(k603Sel and k603Sel.selected == true, "选中任务 q603 key.selected=true")
check(k605Unsel and k605Unsel.selected == false, "未选中任务 q605 key.selected=false")
check(E.Compare(k603Sel, k605Unsel), "选中的任务 q603 必须排在灰任务 q605 之前")
check(not E.Compare(k605Unsel, k603Sel), "未选中任务 q605 不得排在选中任务之前")

flushTimers(0.2)
check(module.markDirtyCount == dirtyBeforeSuper, "SUPER_TRACKING_CHANGED 去抖结束绝不调用 MarkDirty")
check(module.isDirty == false and module.addonTainted == false, "SUPER_TRACKING_CHANGED 去抖后不污染追踪器状态")
check(pendingTimers(0) == 1, "SUPER_TRACKING_CHANGED 去抖后只调度下一帧视觉重排，实际=" .. tostring(pendingTimers(0)))
flushTimers(0)
check(module.markDirtyCount == dirtyBeforeSuper, "选中重排不调用 MarkDirty")
check(module.addonTainted == false, "选中重排不污染追踪器状态")
check(visualOrderString(module) == "603,605,604,602,601",
  "选中任务置顶后的视觉顺序，实际=" .. visualOrderString(module))
check(nativeChainString(module) == "601,602,603,604,605", "选中重排后原生块链不变")

-- 取消超级追踪：恢复原有本图/颜色排序
resetTimers()
local dirtyBeforeCancel = module.markDirtyCount
superTrackedQuestID = nil
local okCancel, errCancel = pump:Fire("SUPER_TRACKING_CHANGED")
check(okCancel, "取消超级追踪事件不抛错：" .. tostring(errCancel))
check(ns.lastEventError == nil, "取消超级追踪无被捕获事件异常：" .. tostring(ns.lastEventError))
check(pendingTimers(0.2) == 1, "取消超级追踪安排一次 0.2s 去抖刷新")
check(module.markDirtyCount == dirtyBeforeCancel, "取消超级追踪不调用 MarkDirty")
flushTimers(0.2)
check(module.markDirtyCount == dirtyBeforeCancel, "取消超级追踪去抖结束绝不调用 MarkDirty")
check(module.isDirty == false and module.addonTainted == false, "取消超级追踪去抖后不污染追踪器状态")
check(pendingTimers(0) == 1, "取消超级追踪去抖后只调度下一帧视觉重排，实际=" .. tostring(pendingTimers(0)))
flushTimers(0)
check(module.markDirtyCount == dirtyBeforeCancel, "取消超级追踪重排不调用 MarkDirty")
check(visualOrderString(module) == "605,604,603,602,601",
  "取消超级追踪后恢复原视觉顺序，实际=" .. visualOrderString(module))
check(nativeChainString(module) == "601,602,603,604,605", "取消超级追踪重排后原生块链不变")
check(Adapter.stats.errors == 0 and Adapter.lastError == nil,
  "选中/取消超级追踪链路无内部错误：" .. tostring(Adapter.lastError))

----------------------------------------------------------------
-- 事件泵异常兜底：内部异常被 pcall 捕获，不向客户端冒泡弹窗
----------------------------------------------------------------

do
  local origRequestRefresh = Adapter.RequestRefresh
  Adapter.RequestRefresh = function()
    error("mock adapter failure in PLAYER_LEVEL_UP", 0)
  end
  local okGuard, errGuard = pump:Fire("PLAYER_LEVEL_UP", 61)
  Adapter.RequestRefresh = origRequestRefresh
  check(okGuard, "事件处理器内部异常不向客户端冒泡：" .. tostring(errGuard))
  check(type(ns.lastEventError) == "string" and ns.lastEventError:find("mock adapter failure", 1, true) ~= nil,
    "事件异常被记录到 ns.lastEventError，实际=" .. tostring(ns.lastEventError))
end

print(string.format("Level-up / Core event tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
