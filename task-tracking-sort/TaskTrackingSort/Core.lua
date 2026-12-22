-- TaskTrackingSort: 初始化、事件泵、命令与诊断入口
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

ns.name = ADDON_NAME or "TaskTrackingSort"
ns.version = "0.1.6"
ns.PREFIX = "|cff33ff99TaskTrackingSort|r"

local defaults = {
  enabled = true,
  debug = false,
  respectBlizzardTopPriority = false,
}

local function InitDB()
  if type(TaskTrackingSortDB) ~= "table" then TaskTrackingSortDB = {} end
  for k, v in pairs(defaults) do
    if TaskTrackingSortDB[k] == nil then TaskTrackingSortDB[k] = v end
  end
  ns.db = TaskTrackingSortDB
end

function ns:Print(msg)
  print(ns.PREFIX .. ": " .. tostring(msg))
end

function ns:Debug(msg)
  if ns.db and ns.db.debug then
    print(ns.PREFIX .. " [debug] " .. tostring(msg))
  end
end

function ns:SafeCall(fn, ...)
  if type(fn) ~= "function" then return false, nil end
  local ok, a, b, c = pcall(fn, ...)
  if ok then return true, a, b, c end
  return false, nil
end

----------------------------------------------------------------
-- bench：纯 CPU 排序基准（只读）
----------------------------------------------------------------

local function nowMs()
  if type(debugprofilestop) == "function" then return debugprofilestop() end
  if type(GetTime) == "function" then return GetTime() * 1000 end
  return 0
end

function ns:RunBench()
  local engine = ns.SortEngine
  if type(engine) ~= "table" then
    ns:Print("排序引擎未就绪")
    return
  end
  local N = 1000
  local list = {}
  for i = 1, N do
    list[i] = engine.MakeKey((i % 3 == 0) and 1 or 0, (i % 7) + 0.5, 60 + (i % 20), i)
  end
  local start = nowMs()
  for _ = 1, 100 do
    table.sort(list, engine.Compare)
  end
  local elapsed = nowMs() - start
  ns:Print(string.format("bench：100 次排序 × %d 键 = %.2f ms", N, elapsed))
end

----------------------------------------------------------------
-- 事件泵
----------------------------------------------------------------

local pump = CreateFrame("Frame", "TaskTrackingSortEventFrame")
ns.pump = pump

local QUEST_EVENTS = {
  "QUEST_LOG_UPDATE",
  "QUEST_ACCEPTED",
  "QUEST_REMOVED",
  "QUEST_WATCH_LIST_CHANGED",
  "SUPER_TRACKING_CHANGED",
}
local ZONE_EVENTS = {
  "ZONE_CHANGED_NEW_AREA",
  "ZONE_CHANGED",
  "ZONE_CHANGED_INDOORS",
  "PLAYER_ENTERING_WORLD",
  "PLAYER_LEVEL_UP",
}

local function registerSafe(frame, event)
  if type(event) ~= "string" then return end
  pcall(frame.RegisterEvent, frame, event)
end

for i = 1, #QUEST_EVENTS do registerSafe(pump, QUEST_EVENTS[i]) end
for i = 1, #ZONE_EVENTS do registerSafe(pump, ZONE_EVENTS[i]) end
registerSafe(pump, "ADDON_LOADED")
registerSafe(pump, "PLAYER_LOGIN")

ns.lastEventError = nil

local function handleEvent(event, arg1)
  if event == "ADDON_LOADED" then
    if arg1 == ns.name then
      InitDB()
      return
    end
    if arg1 == "Blizzard_ObjectiveTracker" then
      if ns.Adapter then
        ns.Adapter:TryInstall("Blizzard_ObjectiveTracker")
        ns.Adapter:RequestRefresh("Blizzard_ObjectiveTracker")
      end
    end
    return
  end

  if not ns.db then InitDB() end

  if event == "PLAYER_LOGIN" then
    if ns.Compat then ns.Compat:Probe() end
    if ns.Adapter then
      ns.Adapter:TryInstall("PLAYER_LOGIN")
      -- 跨区移动不一定触发区域事件，启动低频地图轮询作为补充。
      if ns.Adapter.StartVisualWatch then ns.Adapter:StartVisualWatch() end
      ns.Adapter:StartZonePoll()
    end
    ns:Print("v" .. ns.version .. " 已加载（/tts help 查看命令）")
    return
  end

  if event == "QUEST_LOG_UPDATE" or event == "QUEST_ACCEPTED" or event == "QUEST_WATCH_LIST_CHANGED" then
    if ns.QuestData then ns.QuestData:MarkStale() end
    return
  end

  if event == "QUEST_REMOVED" then
    if ns.QuestData then ns.QuestData:MarkStale() end
    if ns.Adapter then ns.Adapter:RequestRefresh("QUEST_REMOVED") end
    return
  end

  if event == "SUPER_TRACKING_CHANGED" then
    if ns.QuestData then ns.QuestData:MarkStale() end
    if ns.Adapter then ns.Adapter:RequestRefresh("SUPER_TRACKING_CHANGED") end
    return
  end

  if event == "ZONE_CHANGED_NEW_AREA" or event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS"
    or event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_LEVEL_UP" then
    if ns.QuestData then ns.QuestData:MarkStale() end
    if ns.Adapter then
      ns.Adapter:TryInstall(event)
      ns.Adapter:RequestRefresh(event)
    end
  end
end

-- 事件处理统一 pcall 兜底：即使插件侧或临时异常也不向客户端抛错弹窗。
pump:SetScript("OnEvent", function(_, event, arg1)
  local ok, err = pcall(handleEvent, event, arg1)
  if ok then
    ns.lastEventError = nil
  else
    ns.lastEventError = tostring(err)
    if ns.db and ns.db.debug then
      ns:Print("事件处理异常（已捕获）：" .. tostring(err))
    end
  end
end)

----------------------------------------------------------------
-- 斜杠命令（只读诊断；on/off 仅切换本插件行为）
----------------------------------------------------------------

local HELP_LINES = {
  "/tts status  - 显示运行状态（通道/模块/上下文/兼容性）",
  "/tts verify  - 能力探测 + 当前地图上下文 + 观察任务排序键（只读）",
  "/tts debug   - 开/关调试输出（只读）",
  "/tts on|off  - 启用/停用排序（off 立即恢复暴雪原生顺序）",
  "/tts bench   - 排序引擎 CPU 基准（只读）",
  "/tts help    - 帮助",
}

local function printHelp()
  ns:Print("命令：")
  for i = 1, #HELP_LINES do
    print("  " .. HELP_LINES[i])
  end
end

local function handleCommand(msg)
  if not ns.db then InitDB() end
  msg = tostring(msg or "")
  msg = string.gsub(msg, "^%s+", "")
  msg = string.gsub(msg, "%s+$", "")
  local cmd = string.lower(string.match(msg, "^(%S*)") or "")

  if cmd == "" or cmd == "help" then
    printHelp()
  elseif cmd == "status" then
    if ns.Adapter then ns.Adapter:PrintStatus() end
  elseif cmd == "verify" then
    if ns.Adapter then ns.Adapter:PrintVerify() end
  elseif cmd == "debug" then
    ns.db.debug = not ns.db.debug
    TaskTrackingSortDB.debug = ns.db.debug
    ns:Print("调试输出：" .. (ns.db.debug and "开" or "关"))
  elseif cmd == "on" or cmd == "off" then
    if ns.Adapter then ns.Adapter:SetEnabled(cmd == "on") end
  elseif cmd == "bench" then
    ns:RunBench()
  else
    ns:Print("未知命令：" .. cmd .. "，输入 /tts help 查看帮助")
  end
end

SLASH_TASKTRACKINGSORT1 = "/tts"
SLASH_TASKTRACKINGSORT2 = "/ttsort"
SlashCmdList["TASKTRACKINGSORT"] = handleCommand

return ns
