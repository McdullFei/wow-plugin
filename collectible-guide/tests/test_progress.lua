-- 离线单元测试：任务/物品完成度解析（通过注入 API，不访问真实游戏全局）
local ns = {}
local chunk = assert(loadfile("CollectibleGuide/Progress.lua"))
chunk("CollectibleGuide", ns)
local P = assert(ns.Progress, "Progress 未加载")

local checks = 0
local failures = 0

local function check(cond, msg)
  checks = checks + 1
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  end
end

local function entry(fields)
  local e = { id = "test", mapID = 100, x = 50, y = 50, label = "Test" }
  for k, v in pairs(fields or {}) do e[k] = v end
  return e
end

----------------------------------------------------------------
-- 无 API / 无数据
----------------------------------------------------------------
P:Init({})
check(P:Resolve(entry({})) == "unknown", "无 API 无数据 -> unknown")
check(P:Resolve(entry({ questID = 1 })) == "unknown", "无 API 有任务 -> unknown")
check(P:Resolve(entry({ itemID = 2 })) == "unknown", "无 API 有物品 -> unknown")

----------------------------------------------------------------
-- 任务完成
----------------------------------------------------------------
local api = {
  IsQuestFlaggedCompleted = function(questID) return questID == 10 end,
  GetQuestObjectives = function() return nil end,
  GetLogIndexForQuestID = function() return 1 end,
  GetItemCount = function() return 0 end,
}
P:Init(api)
check(P:Resolve(entry({ questID = 10 })) == "done", "任务已完成 -> done")
check(P:Resolve(entry({ questID = 11 })) == "available", "任务在日志中 -> available")

----------------------------------------------------------------
-- 物品已拾取
----------------------------------------------------------------
api.IsQuestFlaggedCompleted = function() return false end
api.GetItemCount = function(itemID) return itemID == 20 and 3 or 0 end
P:Init(api)
check(P:Resolve(entry({ itemID = 20 })) == "picked", "物品数量 > 0 -> picked")
check(P:Resolve(entry({ itemID = 21 })) == "unknown", "物品不在背包且无任务 -> unknown")
check(P:Resolve(entry({ questID = 11, itemID = 20 })) == "picked", "任务+已拾取物品 -> picked")

----------------------------------------------------------------
-- 任务目标进度
----------------------------------------------------------------
api.GetItemCount = function() return 0 end
api.GetQuestObjectives = function(questID)
  if questID == 30 then
    return {
      { text = "收集石板", type = "object", finished = true, numFulfilled = 1, numRequired = 1 },
    }
  elseif questID == 31 then
    return {
      { text = "收集石板", type = "object", finished = false, numFulfilled = 0, numRequired = 1 },
    }
  elseif questID == 32 then
    return {
      { text = "击杀怪物", type = "monster", finished = true, numFulfilled = 1, numRequired = 1 },
      { text = "收集石板", type = "object", finished = false, numFulfilled = 0, numRequired = 1 },
    }
  end
  return nil
end
api.GetLogIndexForQuestID = function(questID)
  if questID == 30 or questID == 31 or questID == 32 then return 1 end
  return nil
end
P:Init(api)

check(P:Resolve(entry({ questID = 30 })) == "picked", "全部目标完成 -> picked")
check(P:Resolve(entry({ questID = 31 })) == "available", "目标未完成 -> available")
check(P:Resolve(entry({ questID = 32 })) == "available", "部分目标完成 -> available")

-- 目标文本匹配：只有匹配的目标完成才算 picked
local matchEntry = entry({ questID = 32, objectiveText = "收集石板" })
check(P:Resolve(matchEntry) == "available", "目标文本匹配但未完成 -> available")
local matchDone = entry({ questID = 30, objectiveText = "石板" })
check(P:Resolve(matchDone) == "picked", "目标文本匹配且完成 -> picked")

----------------------------------------------------------------
-- 不在日志
----------------------------------------------------------------
api.GetQuestObjectives = function() return nil end
api.GetLogIndexForQuestID = function() return nil end
P:Init(api)
check(P:Resolve(entry({ questID = 40 })) == "unknown", "任务不在日志 -> unknown")

----------------------------------------------------------------
-- API 抛错：安全降级，不抛出
----------------------------------------------------------------
local broken = {
  IsQuestFlaggedCompleted = function() error("boom") end,
  GetQuestObjectives = function() error("boom") end,
  GetLogIndexForQuestID = function() error("boom") end,
  GetItemCount = function() error("boom") end,
}
P:Init(broken)
local ok, state = pcall(P.Resolve, P, entry({ questID = 50, itemID = 50 }))
check(ok, "API 异常不向调用方抛出")
check(state == "unknown" or state == "available", "API 异常降级")

----------------------------------------------------------------
-- 缓存失效
----------------------------------------------------------------
local calls = 0
local cached = {
  IsQuestFlaggedCompleted = function() return false end,
  GetQuestObjectives = function()
    calls = calls + 1
    return { { text = "x", type = "object", finished = false } }
  end,
  GetLogIndexForQuestID = function() return 1 end,
  GetItemCount = function() return 0 end,
}
P:Init(cached)
P:Resolve(entry({ questID = 60 }))
P:Resolve(entry({ questID = 60 }))
check(calls == 1, "同一轮缓存只查一次目标")
P:Invalidate()
P:Resolve(entry({ questID = 60 }))
check(calls == 2, "Invalidate 后重新查询")

print(string.format("Progress tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
