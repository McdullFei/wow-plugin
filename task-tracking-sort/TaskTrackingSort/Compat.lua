-- TaskTrackingSort: 客户端能力探测（只读，不调用任何改变游戏状态的 API）
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local Compat = {}
ns.Compat = Compat

Compat.caps = nil

local function isFunction(v)
  return type(v) == "function"
end

local function detectColorScheme()
  local hasTrivialRange = type(UnitQuestTrivialLevelRange) == "function"
  local colors = QuestDifficultyColors
  if type(colors) ~= "table" then
    -- 设计 §3.3：UnitQuestTrivialLevelRange 存在即视为现代血统
    return hasTrivialRange and "modern" or "none"
  end
  local hasEasy = colors.easy ~= nil
  local hasModern = (colors.verydifficult ~= nil) or (colors.impossible ~= nil)
  if hasEasy and hasModern then return "mixed" end
  if hasEasy then return "legacy" end
  if hasModern then return "modern" end
  if colors.standard ~= nil or colors.trivial ~= nil then return "modern" end
  return hasTrivialRange and "modern" or "unknown"
end

function Compat:Probe()
  local caps = {}
  local cq = C_QuestLog
  local cm = C_Map
  local ct = C_TaskQuest

  caps.build = 0
  if type(GetBuildInfo) == "function" then
    local ok, _, _, _, toc = pcall(GetBuildInfo)
    if ok then caps.build = tonumber(toc) or 0 end
  end
  caps.isForever = (caps.build >= 16000 and caps.build < 17000)

  caps.getQuestsOnMap = type(cq) == "table" and isFunction(cq.GetQuestsOnMap)
  caps.questIsOnMap = type(cq) == "table" and isFunction(cq.IsOnMap)
  caps.getQuestLogInfo = type(cq) == "table" and isFunction(cq.GetInfo)
  caps.getQuestDifficultyLevel = type(cq) == "table" and isFunction(cq.GetQuestDifficultyLevel)
  caps.getNumQuestLogEntries = type(cq) == "table" and isFunction(cq.GetNumQuestLogEntries)
  caps.getNumQuestWatches = type(cq) == "table" and isFunction(cq.GetNumQuestWatches)
  caps.getQuestIDForQuestWatchIndex = type(cq) == "table" and isFunction(cq.GetQuestIDForQuestWatchIndex)
  caps.getTitleForQuestID = type(cq) == "table" and isFunction(cq.GetTitleForQuestID)
  caps.getLogIndexForQuestID = type(cq) == "table" and isFunction(cq.GetLogIndexForQuestID)

  caps.getQuestDifficultyColor = isFunction(GetQuestDifficultyColor)
  caps.questDifficultyColors = type(QuestDifficultyColors) == "table"
  caps.getQuestUiMapID = isFunction(GetQuestUiMapID)
  caps.getQuestLink = isFunction(GetQuestLink)
  caps.getQuestLogTitle = isFunction(GetQuestLogTitle)
  caps.questCache = type(QuestCache) == "table" and isFunction(QuestCache.Get)

  caps.mapBestUnit = type(cm) == "table" and isFunction(cm.GetBestMapForUnit)
  caps.mapInfo = type(cm) == "table" and isFunction(cm.GetMapInfo)
  caps.taskQuestZoneID = type(ct) == "table" and isFunction(ct.GetQuestZoneID)
  caps.superTrackQuestID = type(C_SuperTrack) == "table" and isFunction(C_SuperTrack.GetSuperTrackedQuestID)

  caps.unitEffectiveLevel = isFunction(UnitEffectiveLevel)
  caps.unitQuestTrivialLevelRange = isFunction(UnitQuestTrivialLevelRange)

  caps.cTimer = type(C_Timer) == "table" and isFunction(C_Timer.After)
  caps.hooksecurefunc = isFunction(hooksecurefunc)

  caps.colorScheme = detectColorScheme()

  self.caps = caps
  return caps
end

function Compat:GetCaps()
  if not self.caps then self:Probe() end
  return self.caps or {}
end

function Compat:Summary()
  local c = self:GetCaps()
  local function yn(v) if v then return "有" end return "无" end
  return string.format("build=%s 颜色血统=%s 地图API=%s/%s 任务本图API=%s/%s 难度API=%s 观察API=%s 超追踪API=%s 手柄钩子=%s",
    tostring(c.build or 0), tostring(c.colorScheme or "?"),
    yn(c.mapBestUnit), yn(c.mapInfo),
    yn(c.questIsOnMap), yn(c.getQuestLogInfo and c.getLogIndexForQuestID),
    yn(c.getQuestDifficultyLevel),
    yn(c.getNumQuestWatches and c.getQuestIDForQuestWatchIndex),
    yn(c.superTrackQuestID),
    yn(c.hooksecurefunc))
end

function Compat:PrintReport()
  local c = self:GetCaps()
  ns:Print("能力探测（只读）：")
  local rows = {
    { "客户端 build", tostring(c.build or 0) .. (c.isForever and "（16001 产品线）" or "") },
    { "颜色血统", tostring(c.colorScheme or "?") },
    { "C_Map.GetBestMapForUnit", c.mapBestUnit and "可用" or "缺失" },
    { "C_Map.GetMapInfo", c.mapInfo and "可用" or "缺失" },
    { "C_QuestLog.IsOnMap", c.questIsOnMap and "可用" or "缺失" },
    { "C_QuestLog.GetInfo", c.getQuestLogInfo and "可用" or "缺失" },
    { "C_QuestLog.GetQuestsOnMap", c.getQuestsOnMap and "可用" or "缺失" },
    { "GetQuestUiMapID", c.getQuestUiMapID and "可用" or "缺失" },
    { "C_TaskQuest.GetQuestZoneID", c.taskQuestZoneID and "可用" or "缺失" },
    { "C_SuperTrack.GetSuperTrackedQuestID", c.superTrackQuestID and "可用" or "缺失" },
    { "C_QuestLog.GetQuestDifficultyLevel", c.getQuestDifficultyLevel and "可用" or "缺失" },
    { "GetQuestDifficultyColor", c.getQuestDifficultyColor and "可用" or "缺失" },
    { "QuestDifficultyColors", c.questDifficultyColors and "可用" or "缺失" },
    { "GetQuestLink", c.getQuestLink and "可用" or "缺失" },
    { "GetQuestLogTitle(旧)", c.getQuestLogTitle and "可用" or "缺失" },
    { "QuestCache", c.questCache and "可用" or "缺失" },
    { "GetNumQuestWatches / GetQuestIDForQuestWatchIndex", (c.getNumQuestWatches and c.getQuestIDForQuestWatchIndex) and "可用" or "缺失" },
    { "GetNumQuestLogEntries", c.getNumQuestLogEntries and "可用" or "缺失" },
    { "C_QuestLog.GetLogIndexForQuestID", c.getLogIndexForQuestID and "可用" or "缺失" },
    { "UnitEffectiveLevel", c.unitEffectiveLevel and "可用" or "缺失" },
    { "UnitQuestTrivialLevelRange", c.unitQuestTrivialLevelRange and "可用" or "缺失" },
    { "C_Timer.After", c.cTimer and "可用" or "缺失" },
    { "hooksecurefunc", c.hooksecurefunc and "可用" or "缺失" },
  }
  for i = 1, #rows do
    ns:Print(string.format("  %-46s %s", rows[i][1], rows[i][2]))
  end
end

return Compat
