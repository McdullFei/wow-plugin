-- 离线单元测试：任务日志匹配、条目名称匹配、最近目标与覆盖统计
local ns = {}
local function loadAddon(path)
  local chunk = assert(loadfile(path))
  chunk("CollectibleGuide", ns)
end

loadAddon("CollectibleGuide/Util.lua")
loadAddon("CollectibleGuide/Diagnostics.lua")

local D = assert(ns.Diagnostics, "Diagnostics 未加载")

local checks = 0
local failures = 0

local function check(cond, msg)
  checks = checks + 1
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  end
end

local function near(a, b, eps)
  return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= (eps or 0.0001)
end

local entries = {
  {
    id = "e1", source = "builtin", mapID = 100, x = 60, y = 50,
    label = "Shards of Myzrael", questID = 11,
    questIDs = { 11, 12 }, objectiveQuestIDs = { 11 },
  },
  {
    id = "e2", source = "user", mapID = 100, x = 50, y = 60,
    label = "Sealed Barrel", questIDs = { 12 }, objectiveQuestIDs = { 12 },
  },
  {
    id = "e3", source = "builtin", mapID = 200, x = 10, y = 10,
    label = "Other Map", questID = 13,
  },
  {
    id = "e4", source = "builtin", mapID = 100, x = 50, y = 50,
    label = "Already Done", questID = 14,
  },
}

local questLog = {
  { questID = 11, title = "拾取石板" },
  { questID = 12, title = "Second Quest" },
  { questID = 13, title = "Other Map Quest" },
  { questID = 585, title = "奈兹里奥克" },
}

----------------------------------------------------------------
-- 任务 ID 提取
----------------------------------------------------------------
local ids, idSet = D.GetEntryQuestIDs(entries[1])
check(#ids == 2 and idSet[11] and idSet[12], "合并 questID/questIDs/objectiveQuestIDs")
local objectiveIDs = D.GetObjectiveQuestIDs(entries[1])
check(#objectiveIDs == 1 and objectiveIDs[1] == 11, "只提取直接目标 questID")
check(#D.GetEntryQuestIDs(nil) == 0, "nil 条目返回空任务列表")

----------------------------------------------------------------
-- 任务日志匹配：包含无覆盖任务
----------------------------------------------------------------
local rows, total = D.MatchQuestLog(entries, questLog)
check(#rows == 4, "任务日志每一行都输出")
check(rows[1].questID == 11 and rows[1].matchCount == 1, "Q11 匹配 1 条")
check(rows[2].questID == 12 and rows[2].matchCount == 2, "Q12 匹配 2 条")
check(rows[3].questID == 13 and rows[3].matchCount == 1, "Q13 匹配 1 条")
check(rows[4].questID == 585 and rows[4].matchCount == 0, "Q585 无条目")
check(total == 4, "匹配条目总数")

local byName = D.FindQuestRows(questLog, entries, "奈兹")
check(#byName == 1 and byName[1].questID == 585, "按任务名子串匹配")
local byID = D.FindQuestRows(questLog, entries, "585")
check(#byID == 1 and byID[1].questID == 585, "按任务 ID 匹配")
local byCase = D.FindQuestRows(questLog, entries, "second")
check(#byCase == 1 and byCase[1].questID == 12, "任务名匹配不区分大小写")
check(#D.FindQuestRows(questLog, entries, "不存在") == 0, "无匹配任务返回空")
check(#D.FindQuestRows(questLog, entries, "") == 4, "空查询返回全部任务")

local quest12 = D.FindEntriesForQuest(entries, 12)
check(#quest12 == 2, "按任务 ID 查询条目")
check(#D.FindEntriesForQuest(entries, 585) == 0, "无覆盖任务查询为空")

local labelMatches = D.FindLabelMatches(entries, "barrel")
check(#labelMatches == 1 and labelMatches[1].id == "e2", "按条目名匹配不区分大小写")
check(#D.FindLabelMatches(entries, "Shards") == 1, "按条目名匹配")
check(#D.FindLabelMatches(entries, "") == 0, "空条目名查询返回空")

----------------------------------------------------------------
-- 最近目标：同地图、跳过已完成、按距离排序
----------------------------------------------------------------
local states = { e1 = "available", e2 = "done", e3 = "available", e4 = "done" }
local function stateOf(entry) return states[entry.id] end

local nearest = D.FindNearest(entries, 0.5, 0.5, 100, {
  stateFn = stateOf,
  limit = 3,
  skipStates = { done = true, disabled = true },
})
check(#nearest == 1 and nearest[1].entry.id == "e1", "最近目标跳过 done 与其他地图")
check(near(nearest[1].distance, 10), "距离按地图百分比计算")

local allNearest = D.FindNearest(entries, 0.5, 0.5, 100, { stateFn = stateOf, limit = 10 })
check(#allNearest == 3, "未跳过时返回同地图全部条目")
check(allNearest[1].entry.id == "e4" and near(allNearest[1].distance, 0), "最近条目排序")
check(allNearest[2].entry.id == "e2", "等距条目按名称排序")
check(allNearest[3].entry.id == "e1", "等距条目第三位")
check(#D.FindNearest(entries, nil, nil, 100, {}) == 0, "无玩家坐标返回空")
check(#D.FindNearest(entries, 0.5, 0.5, 999, {}) == 0, "不同地图返回空")

----------------------------------------------------------------
-- 状态与来源统计 / 距离格式
----------------------------------------------------------------
local counts, totalCount = D.SummarizeStates(entries, stateOf)
check(totalCount == 4, "状态统计总数")
check(counts.available == 2 and counts.done == 2, "状态统计计数")

local sources = D.CountSources(entries)
check(sources.builtin == 3 and sources.user == 1, "来源统计")

check(D.FormatDistance(3.2) == "3.2%", "距离格式一位小数")
check(D.FormatDistance(nil) == "?", "距离缺失")

print(string.format("Diagnostics tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
