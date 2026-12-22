-- 离线集成测试：地图分桶 / 当前地图识别 / 颜色权重组合
-- 在仓库根目录执行 `lua tests/test_questdata_map.lua`
-- 通过 mock WoW API 驱动真实的 QuestData + SortEngine 源码。

local ns = { db = { enabled = true, debug = false } }
local caps = {}
ns.Compat = {
  caps = caps,
  GetCaps = function() return caps end,
}

local function loadAddon(path)
  local chunk = assert(loadfile(path))
  chunk("TaskTrackingSort", ns)
end

loadAddon("TaskTrackingSort/SortEngine.lua")
loadAddon("TaskTrackingSort/QuestData.lua")
loadAddon("TaskTrackingSort/TrackerAdapter.lua")

local E = assert(ns.SortEngine, "SortEngine 未加载")
local QD = assert(ns.QuestData, "QuestData 未加载")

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
-- Mock 数据
----------------------------------------------------------------

local mapInfos = {
  [1] = { name = "Continent", mapType = 2, parentMapID = 0 },
  [100] = { name = "ZoneA", mapType = 3, parentMapID = 1 },
  [101] = { name = "CaveA", mapType = 5, parentMapID = 100 },
  [102] = { name = "DeepCaveA", mapType = 5, parentMapID = 101 },
  [200] = { name = "ZoneB", mapType = 3, parentMapID = 1 },
  [201] = { name = "CaveB", mapType = 5, parentMapID = 200 },
}

local currentMapID = 100
local isOnMapResults = {}
local questMapIDs = {}
local taskZoneIDs = {}
local legacyRows = {}
local logIndexes = {}
local infoByIndex = {}
local getQuestsOnMapResult = {}
local difficultyLevels = {}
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

C_QuestLog = {
  GetNumQuestLogEntries = function()
    return 20, 20
  end,
  GetQuestsOnMap = function()
    return getQuestsOnMapResult
  end,
  GetQuestDifficultyLevel = function(questID)
    return difficultyLevels[questID]
  end,
  IsOnMap = function(questID)
    local value = isOnMapResults[questID]
    if value == "error" then error("mock IsOnMap failure") end
    return value
  end,
  GetLogIndexForQuestID = function(questID)
    return logIndexes[questID]
  end,
  GetInfo = function(index)
    return infoByIndex[index]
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

GetQuestUiMapID = function(questID)
  return questMapIDs[questID]
end

C_TaskQuest = {
  GetQuestZoneID = function(questID)
    return taskZoneIDs[questID]
  end,
}

local function newSuperTrackMock()
  return {
    GetSuperTrackedQuestID = function()
      if superTrackedQuestID == "error" then error("mock super track failure") end
      return superTrackedQuestID
    end,
  }
end
C_SuperTrack = newSuperTrackMock()

GetQuestLogTitle = function(index)
  return unpack(legacyRows[index] or {})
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
  caps.questIsOnMap = type(C_QuestLog.IsOnMap) == "function"
  caps.getQuestLogInfo = type(C_QuestLog.GetInfo) == "function"
  caps.getLogIndexForQuestID = type(C_QuestLog.GetLogIndexForQuestID) == "function"
  caps.getQuestsOnMap = type(C_QuestLog.GetQuestsOnMap) == "function"
  caps.getQuestUiMapID = type(GetQuestUiMapID) == "function"
  caps.taskQuestZoneID = type(C_TaskQuest) == "table" and type(C_TaskQuest.GetQuestZoneID) == "function"
  caps.getQuestDifficultyLevel = type(C_QuestLog.GetQuestDifficultyLevel) == "function"
  caps.getQuestDifficultyColor = type(GetQuestDifficultyColor) == "function"
  caps.superTrackQuestID = type(C_SuperTrack) == "table" and type(C_SuperTrack.GetSuperTrackedQuestID) == "function"
  caps.colorScheme = "modern"
  ns.Compat.caps = caps
end

local function reset()
  currentMapID = 100
  isOnMapResults = {}
  questMapIDs = {}
  taskZoneIDs = {}
  legacyRows = {}
  logIndexes = {}
  infoByIndex = {}
  getQuestsOnMapResult = {}
  difficultyLevels = {}
  superTrackedQuestID = nil
  C_SuperTrack = newSuperTrackMock()

  C_QuestLog.GetQuestsOnMap = function()
    return getQuestsOnMapResult
  end
  C_QuestLog.IsOnMap = function(questID)
    local value = isOnMapResults[questID]
    if value == "error" then error("mock IsOnMap failure") end
    return value
  end
  C_QuestLog.GetLogIndexForQuestID = function(questID)
    return logIndexes[questID]
  end
  C_QuestLog.GetInfo = function(index)
    return infoByIndex[index]
  end
  GetQuestUiMapID = function(questID)
    return questMapIDs[questID]
  end
  C_TaskQuest = {
    GetQuestZoneID = function(questID)
      return taskZoneIDs[questID]
    end,
  }
  GetQuestLogTitle = nil

  QD.ctx = nil
  QD.stale = true
  probeCaps()
end

local function key(questID)
  local k = QD:BuildKey(questID)
  assert(type(k) == "table", "BuildKey 返回非表：" .. tostring(questID))
  return k
end

local function expectKey(questID, zone, color, label)
  local k = key(questID)
  check(k.zone == zone,
    string.format("%s: q%d zone=%s want %s", label or "", questID, tostring(k.zone), tostring(zone)))
  if color ~= nil then
    check(k.color == color,
      string.format("%s: q%d color=%s want %s", label or "", questID, tostring(k.color), tostring(color)))
  end
end

----------------------------------------------------------------
-- 1) IsOnMap 主力信号 + 地区优先于颜色 + 灰最优先
----------------------------------------------------------------
reset()
currentMapID = 100
isOnMapResults = {
  [1] = true,  -- 本图·绿
  [2] = false, -- 外图·黄
  [3] = true,  -- 本图·灰
  [4] = false, -- 外图·绿
  [5] = false, -- 外图·橙
  [6] = false, -- 外图·红
  [7] = false, -- 外图·灰
  [8] = false, -- 外图·未知
}
difficultyLevels = {
  [1] = 55, [2] = 60, [3] = 40, [4] = 55,
  [5] = 65, [6] = 70, [7] = 40,
}
expectKey(1, 0, E.GREEN, "本图绿")
expectKey(2, 2, E.YELLOW, "外图黄")
expectKey(3, 0, E.GREY, "本图灰")
expectKey(8, 2, E.UNKNOWN, "外图未知")

check(E.Compare(key(1), key(2)), "同地图绿必须压过外地图黄")
check(E.Compare(key(3), key(2)), "同地图灰必须压过外地图黄")
check(E.Compare(key(3), key(4)), "本图灰必须压过外图绿")
check(E.Compare(key(3), key(5)), "本图灰必须压过外图橙")
check(E.Compare(key(3), key(6)), "本图灰必须压过外图红")
check(E.Compare(key(3), key(7)), "本图灰必须压过外图灰")
check(E.Compare(key(3), key(8)), "本图灰必须压过外图未知")
check(E.Compare(key(3), key(1)), "组内灰必须压过绿")
for _, other in ipairs({ 2, 4, 5, 6, 7, 8 }) do
  check(E.Compare(key(1), key(other)), "本图绿必须压过外图任意颜色 q" .. tostring(other))
end

----------------------------------------------------------------
-- 2) 空/形态不符的 GetQuestsOnMap 不能把本图任务判成外图
----------------------------------------------------------------
reset()
currentMapID = 100
isOnMapResults = { [11] = true, [12] = false }
getQuestsOnMapResult = {}
expectKey(11, 0, nil, "空集合+IsOnMap")
expectKey(12, 2, nil, "空集合+IsOnMap")

reset()
currentMapID = 100
C_QuestLog.IsOnMap = nil
C_QuestLog.GetInfo = nil
C_QuestLog.GetLogIndexForQuestID = nil
GetQuestLogTitle = nil
getQuestsOnMapResult = { { foo = "bar" }, { questId = "not-a-number" } }
questMapIDs = { [21] = 100, [22] = 200, [23] = nil }
difficultyLevels = { [21] = 55, [22] = 60, [23] = 40 }
probeCaps()
QD.ctx = nil
QD.stale = true
expectKey(21, 0, E.GREEN, "形态不符+UiMap 本图")
expectKey(22, 2, E.YELLOW, "形态不符+UiMap 外图")
expectKey(23, 1, E.GREY, "形态不符+UiMap 未知")

----------------------------------------------------------------
-- 3) GetQuestsOnMap 只作正向补充，缺席不判负
----------------------------------------------------------------
reset()
currentMapID = 100
C_QuestLog.IsOnMap = nil
C_QuestLog.GetInfo = nil
C_QuestLog.GetLogIndexForQuestID = nil
GetQuestUiMapID = nil
C_TaskQuest = nil
GetQuestLogTitle = nil
getQuestsOnMapResult = { { questID = 31 }, { questID = 32 } }
difficultyLevels = { [31] = 55, [33] = 60 }
probeCaps()
QD.ctx = nil
QD.stale = true
expectKey(31, 0, E.GREEN, "集合命中")
expectKey(33, 1, E.YELLOW, "集合缺席不判负")

----------------------------------------------------------------
-- 4) GetInfo(logIndex).isOnMap 兜底
----------------------------------------------------------------
reset()
currentMapID = 100
C_QuestLog.IsOnMap = nil
logIndexes = { [41] = 5, [42] = 6 }
infoByIndex = {
  [5] = { questID = 41, isOnMap = true },
  [6] = { questID = 42, isOnMap = false },
}
difficultyLevels = { [41] = 55, [42] = 60 }
probeCaps()
QD.ctx = nil
QD.stale = true
expectKey(41, 0, E.GREEN, "GetInfo 本图")
expectKey(42, 2, E.YELLOW, "GetInfo 外图")

----------------------------------------------------------------
-- 5) 旧 GetQuestLogTitle isOnMap 兜底（不再被现代 API 提前禁用）
----------------------------------------------------------------
reset()
currentMapID = 100
C_QuestLog.IsOnMap = nil
C_QuestLog.GetInfo = nil
C_QuestLog.GetLogIndexForQuestID = nil
legacyRows = {
  -- 用 false 占位而非 nil，避免 unpack 在空洞处截断，确保第 8/11 个返回值可达
  [1] = { "Q51", 55, false, false, false, false, false, 51, false, 51, true, true, false, false, false, false, false },
}
GetQuestLogTitle = function(index)
  return unpack(legacyRows[index] or {})
end
difficultyLevels = { [51] = 55 }
probeCaps()
QD.ctx = nil
QD.stale = true
expectKey(51, 0, E.GREEN, "Legacy 本图")

----------------------------------------------------------------
-- 6) GetQuestUiMapID 多级父子容差与大陆拒绝
----------------------------------------------------------------
reset()
currentMapID = 100
C_QuestLog.IsOnMap = nil
C_QuestLog.GetInfo = nil
C_QuestLog.GetLogIndexForQuestID = nil
questMapIDs = {
  [61] = 101, -- 当前图的子地图
  [62] = 102, -- 当前图的两级子地图
  [63] = 200, -- 独立外图
  [64] = 1,   -- 大陆级：不可判负
}
difficultyLevels = { [61] = 55, [62] = 55, [63] = 60, [64] = 40 }
probeCaps()
QD.ctx = nil
QD.stale = true
expectKey(61, 0, E.GREEN, "UiMap 子图")
expectKey(62, 0, E.GREEN, "UiMap 孙图")
expectKey(63, 2, E.YELLOW, "UiMap 外图")
expectKey(64, 1, E.GREY, "UiMap 大陆不判负")

-- 玩家在子图，任务属于父图
reset()
currentMapID = 101
C_QuestLog.IsOnMap = nil
C_QuestLog.GetInfo = nil
C_QuestLog.GetLogIndexForQuestID = nil
questMapIDs = { [65] = 100 }
difficultyLevels = { [65] = 55 }
probeCaps()
QD.ctx = nil
QD.stale = true
expectKey(65, 0, E.GREEN, "UiMap 父图容差")

----------------------------------------------------------------
-- 7) C_TaskQuest.GetQuestZoneID 补充信号
----------------------------------------------------------------
reset()
currentMapID = 100
C_QuestLog.IsOnMap = nil
C_QuestLog.GetInfo = nil
C_QuestLog.GetLogIndexForQuestID = nil
GetQuestUiMapID = nil
taskZoneIDs = { [71] = 101, [72] = 200, [73] = nil }
difficultyLevels = { [71] = 55, [72] = 60, [73] = 40 }
probeCaps()
QD.ctx = nil
QD.stale = true
expectKey(71, 0, E.GREEN, "Zone 子图")
expectKey(72, 2, E.YELLOW, "Zone 外图")
expectKey(73, 1, E.GREY, "Zone 缺失")

----------------------------------------------------------------
-- 8) IsOnMap 抛错/非布尔时回退 GetInfo
----------------------------------------------------------------
reset()
currentMapID = 100
isOnMapResults = { [81] = "error" }
logIndexes = { [81] = 9 }
infoByIndex = { [9] = { questID = 81, isOnMap = true } }
difficultyLevels = { [81] = 55 }
probeCaps()
QD.ctx = nil
QD.stale = true
expectKey(81, 0, E.GREEN, "IsOnMap 异常回退")

----------------------------------------------------------------
-- 9) 地图 API 全缺失：全部未判定但不报错，颜色仍可排序
----------------------------------------------------------------
reset()
currentMapID = nil
C_QuestLog.IsOnMap = nil
C_QuestLog.GetInfo = nil
C_QuestLog.GetLogIndexForQuestID = nil
C_QuestLog.GetQuestsOnMap = nil
GetQuestUiMapID = nil
C_TaskQuest = nil
GetQuestLogTitle = nil
difficultyLevels = { [91] = 55, [92] = 60 }
probeCaps()
QD.ctx = nil
QD.stale = true
expectKey(91, 1, E.GREEN, "无地图信号")
expectKey(92, 1, E.YELLOW, "无地图信号")
check(E.Compare(key(91), key(92)), "无地图信号时仍按组内颜色排序")

----------------------------------------------------------------
-- 10) 区域轮询：只在地图变化时标记失效（供 Core/Adapter 周期检查）
----------------------------------------------------------------
reset()
currentMapID = 100
probeCaps()
QD.ctx = nil
QD.stale = true
QD.lastPolledMapID = nil

check(type(QD.GetCurrentMapID) == "function", "QuestData:GetCurrentMapID 存在")
check(type(QD.PollMapChange) == "function", "QuestData:PollMapChange 存在")
if type(QD.GetCurrentMapID) == "function" and type(QD.PollMapChange) == "function" then
  check(QD:GetCurrentMapID() == 100, "获取当前地图 ID")

  local sig100 = QD:QuickSignature()
  local sigBeforeSuper = QD:QuickSignature()
  superTrackedQuestID = 90
  local sigWithSuper = QD:QuickSignature()
  check(sigWithSuper ~= sigBeforeSuper, "超追踪任务变化会改变快速签名")
  superTrackedQuestID = nil
  check(not QD:PollMapChange(), "首次轮询只建立基线")
  QD.stale = false
  check(not QD:PollMapChange(), "同地图不触发")
  check(not QD.stale, "同地图不失效缓存")

  currentMapID = 101
  local sig101 = QD:QuickSignature()
  check(sig101 ~= sig100, "地图变化会改变快速签名")
  check(QD:PollMapChange(), "地图变化触发重排信号")
  check(QD.stale, "地图变化后缓存失效")
  check(not QD:PollMapChange(), "新地图不重复触发")

  currentMapID = nil
  QD.stale = false
  check(not QD:PollMapChange(), "地图暂不可用时不触发")
  check(not QD.stale, "地图暂不可用时不误失效")

  currentMapID = 100
  check(QD:PollMapChange(), "地图从不可用恢复且变化时触发")
  check(QD.stale, "恢复后缓存失效")
end

----------------------------------------------------------------
-- 11) 区域轮询接入：地图变化触发 RequestRefresh，去抖后只调度视觉重排、绝不 MarkDirty
----------------------------------------------------------------
reset()
currentMapID = 100
probeCaps()
QD.ctx = nil
QD.stale = true
QD.lastPolledMapID = nil

local Adapter = assert(ns.Adapter, "TrackerAdapter 未加载")
ns.db = { enabled = true, debug = false }
Adapter.installed = true
Adapter.channel = "A2"
Adapter.autoDisabled = false
Adapter.a2Retry = false
Adapter.a2Errors = 0
Adapter.pending = false
Adapter.stats = { a2Calls = 0, reorders = 0, errors = 0 }
Adapter.lastPulseSig = QD:QuickSignature()
Adapter.zonePollStarted = false
local dirtyCount = 0
Adapter.module = { MarkDirty = function() dirtyCount = dirtyCount + 1 end }

local scheduled = {}
local pollTick = nil
C_Timer = {
  After = function(delay, fn)
    if delay == 1.5 then
      pollTick = fn
    else
      local key = tostring(delay)
      scheduled[key] = scheduled[key] or {}
      table.insert(scheduled[key], fn)
    end
    return true
  end,
}
local function pending(delay)
  local list = scheduled[tostring(delay)]
  return list and #list or 0
end
local function flushTimer(delay)
  local key = tostring(delay)
  local list = scheduled[key]
  scheduled[key] = {}
  if not list then return 0 end
  for i = 1, #list do list[i]() end
  return #list
end

check(type(Adapter.CheckMapChange) == "function", "Adapter:CheckMapChange 存在")
check(type(Adapter.StartZonePoll) == "function", "Adapter:StartZonePoll 存在")
if type(Adapter.CheckMapChange) == "function" and type(Adapter.StartZonePoll) == "function" then
  check(not Adapter:CheckMapChange(), "首次检查只建立轮询基线")
  check(pending(0) == 0 and pending(0.2) == 0, "同地图不安排重排")

  currentMapID = 101
  check(Adapter:CheckMapChange(), "跨区检查返回已变化")
  check(Adapter.pending, "跨区检查已排队重排")
  check(pending(0.2) == 1, "跨区检查安排 0.2s 去抖回调")
  flushTimer(0.2)
  check(dirtyCount == 0, "去抖后绝不调用 MarkDirty（不写暴雪脏标记）")
  check(not Adapter.pending, "去抖完成后释放 pending")
  check(pending(0) == 1, "去抖后只调度下一帧视觉重排")
  flushTimer(0)
  check(dirtyCount == 0, "视觉重排回调不调用 MarkDirty")
  check(Adapter.stats.errors == 0, "视觉重排无内部错误")

  scheduled = {}
  currentMapID = nil
  check(not Adapter:CheckMapChange(), "地图暂不可用不触发重排")
  check(pending(0) == 0 and pending(0.2) == 0, "地图暂不可用不安排回调")

  check(Adapter.zonePollInterval >= 1 and Adapter.zonePollInterval <= 2, "周期检查间隔为 1–2 秒")
  Adapter.zonePollStarted = false
  scheduled = {}
  check(Adapter:StartZonePoll(), "启动区域周期检查")
  check(Adapter.zonePollStarted, "周期检查标记为运行中")
  check(type(pollTick) == "function", "周期检查已安排下一次 tick")

  currentMapID = 102
  pollTick()
  check(Adapter.pending, "周期 tick 在地图变化后排队重排")
  check(pending(0.2) == 1, "周期 tick 复用 0.2s 去抖")
  flushTimer(0.2)
  check(dirtyCount == 0, "周期 tick 去抖后绝不调用 MarkDirty")
  check(pending(0) == 1, "周期 tick 去抖后只调度下一帧视觉重排")
  flushTimer(0)
  check(dirtyCount == 0, "周期 tick 视觉重排不调用 MarkDirty")
  check(Adapter.stats.errors == 0, "周期 tick 视觉重排无内部错误")
end

----------------------------------------------------------------
-- 12) 选中（超级追踪）任务最高优先：外图/红也排第一；无选中/缺失/异常回退原排序
----------------------------------------------------------------
reset()
currentMapID = 100
probeCaps()
QD.ctx = nil
QD.stale = true
isOnMapResults = {
  [101] = true,  -- 本图·灰
  [102] = true,  -- 本图·绿
  [103] = true,  -- 本图·黄
  [104] = false, -- 外图·红
  [105] = true,  -- 本图·未知
}
difficultyLevels = {
  [101] = 40, [102] = 55, [103] = 60, [104] = 70,
}
superTrackedQuestID = 104
local kSel = key(104)
check(kSel.selected == true, "选中任务 q104 key.selected=true")
check(kSel.zone == 2 and kSel.color == E.RED, "选中任务仍保留外图红属性")
for _, id in ipairs({ 101, 102, 103, 105 }) do
  local k = key(id)
  check(k.selected == false, "未选中任务 q" .. id .. " key.selected=false")
  check(E.Compare(kSel, k), "选中的外图红任务 q104 必须排在本图任务 q" .. id .. " 之前")
  check(not E.Compare(k, kSel), "本图任务 q" .. id .. " 不得排在选中任务之前")
end

superTrackedQuestID = 101
local k101Selected = key(101)
local k104Unselected = key(104)
check(k101Selected.selected == true, "切换选中后 q101 selected=true")
check(k104Unselected.selected == false, "切换选中后 q104 selected=false")
check(E.Compare(k101Selected, k104Unselected), "选中任务 q101 排第一")

superTrackedQuestID = 0
check(key(101).selected == false, "超追踪 ID=0 视为无选中")

superTrackedQuestID = "error"
QD.stale = true
local okErr, kErr = pcall(QD.BuildKey, QD, 101)
check(okErr and type(kErr) == "table" and kErr.selected == false,
  "C_SuperTrack 抛错时回退为未选中：" .. tostring(kErr))

C_SuperTrack = nil
probeCaps()
QD.stale = true
local kNoApi = key(101)
check(kNoApi.selected == false, "C_SuperTrack 缺失时回退为未选中")
check(caps.superTrackQuestID == false, "能力探测记录超级追踪 API 缺失")

print(string.format("QuestData map tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
