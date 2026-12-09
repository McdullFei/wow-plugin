-- 离线单元测试：用户路点设置 / 超追踪重试 / 原路点恢复
local ns = {}
local chunk = assert(loadfile("CollectibleGuide/Util.lua"))
chunk("CollectibleGuide", ns)
chunk = assert(loadfile("CollectibleGuide/Nav.lua"))
chunk("CollectibleGuide", ns)
local U = assert(ns.Util, "Util 未加载")
local Nav = assert(ns.Nav, "Nav 未加载")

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

local function makeEnv()
  local env = {
    wp = nil,
    tracked = false,
    quest = 77,
    timers = {},
    setCalls = 0,
    clearCalls = 0,
    superCalls = 0,
    failSet = false,
    combat = false,
  }
  env.api = {
    GetWaypoint = function()
      if not env.wp then return nil end
      return { mapID = env.wp.mapID, x = env.wp.x, y = env.wp.y }
    end,
    SetWaypoint = function(mapID, x, y)
      env.setCalls = env.setCalls + 1
      if env.failSet then return false, false, "mock" end
      env.wp = { mapID = mapID, x = x, y = y }
      return true, true
    end,
    ClearWaypoint = function()
      env.clearCalls = env.clearCalls + 1
      env.wp = nil
    end,
    GetSuperTrackedQuestID = function() return env.quest end,
    SetSuperTrackedQuestID = function(questID) env.quest = questID end,
    SetSuperTrackedUserWaypoint = function(value)
      env.superCalls = env.superCalls + 1
      env.tracked = value and true or false
    end,
    IsSuperTrackingUserWaypoint = function() return env.tracked end,
    IsInCombat = function() return env.combat end,
    After = function(_, fn)
      env.timers[#env.timers + 1] = fn
      return true
    end,
  }
  return env
end

local function flush(env, index)
  local fn = env.timers[index]
  if fn then fn() end
end

----------------------------------------------------------------
-- 正常设置 + 恢复原路点
----------------------------------------------------------------
local env = makeEnv()
env.wp = { mapID = 50, x = 0.2, y = 0.3 }
local db = { useNativeWaypoint = true }
Nav:Init(env.api, db)

local entry = { id = "e1", mapID = 100, x = 50, y = 25, label = "A" }
check(Nav:SetEntry(entry) == true, "SetEntry 成功")
check(env.setCalls == 1, "设置一次路点")
check(env.wp.mapID == 100 and near(env.wp.x, 0.5) and near(env.wp.y, 0.25), "路点坐标 0-1")
check(Nav.original and Nav.original.mapID == 50, "保存原路点")
check(Nav.ours and Nav.ours.mapID == 100, "记录本插件路点")

check(#env.timers == 1, "安排下一帧超追踪")
flush(env, 1)
check(env.tracked == true, "超追踪用户路点")
check(env.superCalls >= 1, "调用 SetSuperTrackedUserWaypoint")

check(Nav:Clear() == true, "Clear 成功")
check(env.wp.mapID == 50 and near(env.wp.x, 0.2) and near(env.wp.y, 0.3), "恢复原路点")
check(env.tracked == false, "停止用户路点超追踪")
check(env.quest == 77, "恢复原任务追踪")
check(Nav.active == nil and Nav.ours == nil, "清理内部状态")

----------------------------------------------------------------
-- 无原路点：Clear 清除
----------------------------------------------------------------
env = makeEnv()
db = { useNativeWaypoint = true }
Nav:Init(env.api, db)
check(Nav:SetEntry({ id = "e2", mapID = 100, x = 10, y = 20 }) == true, "无原路点设置成功")
check(env.wp ~= nil, "路点已设置")
Nav:Clear()
check(env.wp == nil and env.clearCalls >= 1, "无原路点时清除路点")

----------------------------------------------------------------
-- 用户中途改了路点：不覆盖，也不打断用户当前追踪
----------------------------------------------------------------
env = makeEnv()
env.wp = { mapID = 50, x = 0.2, y = 0.3 }
Nav:Init(env.api, { useNativeWaypoint = true })
Nav:SetEntry({ id = "e3", mapID = 100, x = 10, y = 20 })
flush(env, 1)
check(env.tracked == true, "插件先接管超追踪")
env.wp = { mapID = 999, x = 0.9, y = 0.9 }
env.tracked = true
env.quest = 99
Nav:Clear()
check(env.wp.mapID == 999 and near(env.wp.x, 0.9), "不覆盖用户新路点")
check(env.tracked == true, "不取消用户新路点的超追踪")
check(env.quest == 99, "不覆盖用户当前任务追踪")

----------------------------------------------------------------
-- useNativeWaypoint = false：不碰路点
----------------------------------------------------------------
env = makeEnv()
env.wp = { mapID = 50, x = 0.2, y = 0.3 }
Nav:Init(env.api, { useNativeWaypoint = false })
check(Nav:SetEntry({ id = "e4", mapID = 100, x = 10, y = 20 }) == true, "关闭路点仍可选目标")
check(env.setCalls == 0 and env.wp.mapID == 50, "关闭时不设置路点")
Nav:Clear()
check(env.wp.mapID == 50, "关闭时不恢复/清除路点")

----------------------------------------------------------------
-- 设置失败：不进入 active 路点状态
----------------------------------------------------------------
env = makeEnv()
env.failSet = true
env.wp = { mapID = 50, x = 0.2, y = 0.3 }
Nav:Init(env.api, { useNativeWaypoint = true })
local ok = Nav:SetEntry({ id = "e5", mapID = 100, x = 10, y = 20 })
check(ok == false, "设置失败返回 false")
check(env.wp.mapID == 50, "设置失败保留原路点")
check(Nav.ours == nil, "设置失败不记录 ours")

----------------------------------------------------------------
-- 超追踪未生效：重试一次后停止
----------------------------------------------------------------
env = makeEnv()
env.wp = { mapID = 50, x = 0.2, y = 0.3 }
Nav:Init(env.api, { useNativeWaypoint = true })
-- 先让 IsSuperTrackingUserWaypoint 在第一次调用后仍返回 false
local originalTracked = env.tracked
env.api.IsSuperTrackingUserWaypoint = function()
  return originalTracked
end
Nav:SetEntry({ id = "e6", mapID = 100, x = 10, y = 20 })
flush(env, 1)
check(#env.timers == 2, "超追踪失败后安排重试")
flush(env, 2)
check(#env.timers == 2, "重试后不再无限安排")

----------------------------------------------------------------
-- 战斗中：不调用超追踪设置
----------------------------------------------------------------
env = makeEnv()
env.combat = true
env.wp = { mapID = 50, x = 0.2, y = 0.3 }
Nav:Init(env.api, { useNativeWaypoint = true })
Nav:SetEntry({ id = "e7", mapID = 100, x = 10, y = 20 })
local before = env.superCalls
flush(env, 1)
check(env.superCalls == before, "战斗中不调用超追踪")
Nav:Clear()

print(string.format("Nav tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
