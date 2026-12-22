-- 离线集成冒烟：mock WoW 全局，加载真实模块并驱动 Core/Commands/Nav/ScreenMarker
--
-- Redis 的 Lua 沙箱把全局表设为只读，无法直接给 C_Map 等全局赋值。
-- 这里给每个模块源码加一段前导 local 声明，用 select(3, ...) 从变参注入 mock；
-- 模块自身的 `local ADDON_NAME, ns = ...` 仍读取第 1/2 个参数，行为不变。
local ns = {}

local rs = readsource

local function loadAddon(path, preamble, values)
  local source = assert(rs(path))
  local chunk = assert(compilesource(preamble .. source, "@" .. path))
  chunk("CollectibleGuide", ns, unpack(values))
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
-- Mock 基础
----------------------------------------------------------------
local messages = {}
local mockChat = {
  AddMessage = function(_, text) messages[#messages + 1] = tostring(text) end,
}

local function newTexture()
  local texture = {}
  function texture:SetAllPoints() end
  function texture:SetAtlas() end
  function texture:SetColorTexture() end
  function texture:SetPoint() end
  function texture:SetSize() end
  function texture:Show() self.shown = true end
  function texture:Hide() self.shown = false end
  function texture:SetDesaturated() end
  return texture
end

local function newFrame()
  local frame = { shown = true, scripts = {}, events = {} }
  function frame:RegisterEvent(event) self.events[event] = true end
  function frame:UnregisterAllEvents() self.events = {} end
  function frame:SetScript(name, fn) self.scripts[name] = fn end
  function frame:GetScript(name) return self.scripts[name] end
  function frame:CreateTexture() return newTexture() end
  function frame:SetSize() end
  function frame:SetPoint() end
  function frame:ClearAllPoints() end
  function frame:SetScale() end
  function frame:SetAlpha() end
  function frame:SetRotation() end
  function frame:SetFrameStrata() end
  function frame:SetFrameLevel() end
  function frame:RegisterForClicks() end
  function frame:GetWidth() return 100 end
  function frame:GetHeight() return 100 end
  function frame:GetScale() return 1 end
  function frame:GetFrameStrata() return "MEDIUM" end
  function frame:GetFrameLevel() return 1 end
  function frame:IsShown() return self.shown end
  function frame:Show() self.shown = true end
  function frame:Hide() self.shown = false end
  function frame:HookScript() end
  return frame
end

local mockCreateFrame = function() return newFrame() end
local mockUIParent = {
  GetWidth = function() return 1000 end,
  GetHeight = function() return 800 end,
}
local mockWorldMapFrame = {}

local mockGameTooltip = {}
function mockGameTooltip:SetOwner() end
function mockGameTooltip:AddLine() end
function mockGameTooltip:Show() end
function mockGameTooltip:Hide() end

local mockSlash = {}

local env = {
  waypoint = { mapID = 50, x = 0.2, y = 0.3 },
  quest = 77,
  tracked = false,
  combat = false,
}

local mockC_Map = {
  GetBestMapForUnit = function() return 100 end,
  GetMapInfo = function(mapID) return { name = "ZoneA", mapID = mapID } end,
  GetPlayerMapPosition = function()
    return { GetXY = function() return 0.25, 0.75 end }
  end,
  GetUserWaypoint = function()
    if not env.waypoint then return nil end
    return {
      uiMapID = env.waypoint.mapID,
      position = { x = env.waypoint.x, y = env.waypoint.y },
    }
  end,
  SetUserWaypoint = function(point)
    env.waypoint = {
      mapID = point.uiMapID,
      x = point.position.x,
      y = point.position.y,
    }
    return true
  end,
  ClearUserWaypoint = function() env.waypoint = nil end,
}

local mockNavigation = {
  GetFrame = function() return nil end,
  HasValidScreenPosition = function() return false end,
  GetDistance = function() return nil end,
}

local mockUiMapPoint = {
  CreateFromCoordinates = function(mapID, x, y)
    return { uiMapID = mapID, position = { x = x, y = y } }
  end,
}

local mockCreateVector2D = function(x, y) return { x = x, y = y } end

local mockSuperTrack = {
  GetSuperTrackedQuestID = function() return env.quest end,
  SetSuperTrackedQuestID = function(questID) env.quest = questID end,
  SetSuperTrackedUserWaypoint = function(value) env.tracked = value and true or false end,
  IsSuperTrackingUserWaypoint = function() return env.tracked end,
}

local mockQuestLog = {
  GetNumQuestLogEntries = function() return 1 end,
  GetQuestIDForLogIndex = function() return 11 end,
  GetTitleForQuestID = function() return "测试任务" end,
  GetQuestObjectives = function()
    return {
      { text = "拾取石板", type = "object", numFulfilled = 0, numRequired = 1, finished = false },
    }
  end,
  IsQuestFlaggedCompleted = function() return false end,
  GetLogIndexForQuestID = function() return 1 end,
  GetSelectedQuest = function() return 11 end,
}

local mockTimer = {
  After = function(_, fn) fn() return true end,
}

local mockUnitName = function() return "Hero" end
local mockUnitAffectingCombat = function() return env.combat end
local mockGetRealmName = function() return "Realm" end
local mockGetBuildInfo = function() return "1.60.1.71309", "71309", "Dec 8 2026", 16001 end
local mockTime = function() return 1700000000 end

local mockAccountDB = {}
local mockCharDB = {}

local realG = _G
local mockG = setmetatable({}, {
  __index = function(_, key) return rawget(realG, key) end,
})
mockG.C_Map = mockC_Map
mockG.C_Navigation = mockNavigation
mockG.C_QuestLog = mockQuestLog
mockG.C_SuperTrack = mockSuperTrack
mockG.C_Timer = mockTimer
mockG.UiMapPoint = mockUiMapPoint
mockG.CreateVector2D = mockCreateVector2D
mockG.UnitName = mockUnitName
mockG.GetRealmName = mockGetRealmName
mockG.UnitAffectingCombat = mockUnitAffectingCombat
mockG.GetBuildInfo = mockGetBuildInfo

local MOCK_NAMES = {
  "_G", "C_Map", "C_Navigation", "C_QuestLog", "C_SuperTrack", "C_Timer",
  "C_Item", "C_Texture", "C_AddOns", "C_Container", "C_TaskQuest",
  "UiMapPoint", "CreateVector2D", "CreateFrame", "UIParent", "WorldMapFrame",
  "GameTooltip", "DEFAULT_CHAT_FRAME", "SlashCmdList",
  "SLASH_COLLECTIBLEGUIDE1", "SLASH_COLLECTIBLEGUIDE2",
  "UnitName", "UnitFullName", "UnitLevel", "UnitAffectingCombat",
  "GetRealmName", "GetBuildInfo", "GetItemCount", "IsAddOnLoaded",
  "hooksecurefunc", "time", "print",
  "CollectibleGuideDB", "CollectibleGuideCharDB",
}

local MOCK_VALUES = {
  mockG, mockC_Map, mockNavigation, mockQuestLog, mockSuperTrack, mockTimer,
  false, false, false, false, false,
  mockUiMapPoint, mockCreateVector2D, mockCreateFrame, mockUIParent, mockWorldMapFrame,
  mockGameTooltip, mockChat, mockSlash,
  false, false,
  mockUnitName, false, false, mockUnitAffectingCombat,
  mockGetRealmName, mockGetBuildInfo, false, false,
  false, mockTime, print,
  mockAccountDB, mockCharDB,
}

local PREAMBLE = "local " .. table.concat(MOCK_NAMES, ", ") .. " = select(3, ...)\n"

----------------------------------------------------------------
-- 加载真实模块（TOC 顺序）
----------------------------------------------------------------
loadAddon("CollectibleGuide/Util.lua", PREAMBLE, MOCK_VALUES)
loadAddon("CollectibleGuide/Data.lua", PREAMBLE, MOCK_VALUES)
loadAddon("CollectibleGuide/Store.lua", PREAMBLE, MOCK_VALUES)
loadAddon("CollectibleGuide/Progress.lua", PREAMBLE, MOCK_VALUES)
loadAddon("CollectibleGuide/Diagnostics.lua", PREAMBLE, MOCK_VALUES)
loadAddon("CollectibleGuide/Nav.lua", PREAMBLE, MOCK_VALUES)
loadAddon("CollectibleGuide/MapPins.lua", PREAMBLE, MOCK_VALUES)
loadAddon("CollectibleGuide/ScreenMarker.lua", PREAMBLE, MOCK_VALUES)
loadAddon("CollectibleGuide/Compat.lua", PREAMBLE, MOCK_VALUES)
loadAddon("CollectibleGuide/Probe.lua", PREAMBLE, MOCK_VALUES)
loadAddon("CollectibleGuide/Commands.lua", PREAMBLE, MOCK_VALUES)
loadAddon("CollectibleGuide/Core.lua", PREAMBLE, MOCK_VALUES)

local Core = assert(ns.Core, "Core 未加载")
local frame = assert(Core.eventFrame, "事件帧未创建")
local onEvent = assert(frame.scripts.OnEvent, "OnEvent 未注册")
onEvent(frame, "ADDON_LOADED", "CollectibleGuide")

check(Core.initialized == true, "Core 初始化")
check(type(ns.db) == "table", "账号 DB 已创建")
check(ns.db.enabled == true, "默认启用")
check(ns.db.useNativeWaypoint == true, "默认占用用户路点")
check(type(ns.charDB.completed) == "table", "角色完成表已创建")
check(ns.Store:GetCurrentCharacter() == "Realm|Hero", "角色键")
check(type(mockSlash["COLLECTIBLEGUIDE"]) == "function", "斜杠命令已注册")
check(#messages > 0, "初始化有提示输出")

-- 世界地图打开时既立即刷新，也延迟重试，避免画布尚未完成布局就放弃。
local refreshCalls = 0
local realRefresh = ns.MapPins.Refresh
ns.MapPins.Refresh = function(...)
  refreshCalls = refreshCalls + 1
  return realRefresh(...)
end
onEvent(frame, "WORLD_MAP_OPEN")
check(refreshCalls >= 2, "WORLD_MAP_OPEN 立即刷新并延迟重试")
ns.MapPins.Refresh = realRefresh

local function run(message)
  mockSlash["COLLECTIBLEGUIDE"](message)
end

----------------------------------------------------------------
-- /cg here -> list -> pin -> clear
----------------------------------------------------------------
run("here 测试点")
local entries = ns.Store:GetEntries({})
check(#entries == 1, "here 生成一条用户记录")
local entry = entries[1]
check(entry and entry.label == "测试点", "here 标签")
check(entry and entry.mapID == 100, "here 地图")
check(entry and math.abs(entry.x - 25) < 0.001 and math.abs(entry.y - 75) < 0.001, "here 坐标")

run("list")
local listFound = false
for index = 1, #messages do
  if string.find(messages[index], "测试点", 1, true) then listFound = true end
end
check(listFound, "list 输出包含记录")

run("pin " .. entry.id)
check(ns.Store:GetSelected() and ns.Store:GetSelected().id == entry.id, "pin 选中")
check(env.waypoint and env.waypoint.mapID == 100, "pin 写入用户路点")
check(math.abs(env.waypoint.x - 0.25) < 0.001 and math.abs(env.waypoint.y - 0.75) < 0.001,
  "pin 路点归一化坐标")
check(ns.Nav.original and ns.Nav.original.mapID == 50, "pin 保存原路点")

run("clear")
check(ns.Store:GetSelected() == nil, "clear 取消选中")
check(env.waypoint and env.waypoint.mapID == 50, "clear 恢复原路点")
check(ns.Nav.ours == nil, "clear 清理 ours")

----------------------------------------------------------------
-- 用户路点开关：关闭时恢复路点但保留选中，开启后可重新 pin
----------------------------------------------------------------
run("pin " .. entry.id)
check(env.waypoint and env.waypoint.mapID == 100, "再次 pin 写入路点")
run("waypoint off")
check(ns.db.useNativeWaypoint == false, "waypoint off 关闭用户路点")
check(env.waypoint and env.waypoint.mapID == 50, "waypoint off 恢复原路点")
check(ns.Store:GetSelected() and ns.Store:GetSelected().id == entry.id, "waypoint off 保留选中")
run("waypoint on")
check(ns.db.useNativeWaypoint == true, "waypoint on 重新开启")
run("clear")
check(ns.Store:GetSelected() == nil, "waypoint 开关后 clear 正常")

----------------------------------------------------------------
-- 手动完成 / 撤销 / 状态
----------------------------------------------------------------
run("done " .. entry.id)
check(ns.Store:GetState(entry) == "done", "done 手动完成")
run("undo " .. entry.id)
check(ns.Store:GetState(entry) == "available", "无任务数据条目默认可指引")

----------------------------------------------------------------
-- 关闭/开启与写路点保护
----------------------------------------------------------------
run("off")
check(ns.db.enabled == false, "off 关闭")
local before = env.waypoint and env.waypoint.mapID
run("pin " .. entry.id)
check(env.waypoint and env.waypoint.mapID == before, "关闭状态下 pin 不写路点")
run("on")
check(ns.db.enabled == true, "on 开启")

----------------------------------------------------------------
-- probe / status / delete
----------------------------------------------------------------
run("probe")
check(true, "probe 不抛错")
local probeQuestFound = false
for index = 1, #messages do
  if string.find(messages[index], "当前选中任务：11", 1, true) then probeQuestFound = true end
end
check(probeQuestFound, "probe 输出选中任务与目标")
run("status")
check(true, "status 不抛错")
run("delete " .. entry.id)
check(#ns.Store:GetEntries({}) == 0, "delete 删除用户记录")

----------------------------------------------------------------
-- 内置条目：不依赖 /cg here，未知完成度也可选中并获得屏幕指引
----------------------------------------------------------------
local builtinEntry = {
  id = "builtin:test:1",
  source = "builtin",
  mapID = 100,
  x = 30,
  y = 40,
  label = "内置测试点",
  confidence = "exact",
  kind = "object",
  objectID = 999,
  itemID = 203754,
}
ns.Data:SetBuiltin({ builtinEntry })
check(ns.Store:GetEntry(builtinEntry.id) == builtinEntry, "内置条目可按 ID 查询")
check(ns.Store:Select(builtinEntry.id) == builtinEntry, "内置条目可选中")
check(ns.Store:GetState(builtinEntry) == "available", "内置条目未知状态按可指引处理")
run("pin " .. builtinEntry.id)
check(ns.Store:GetSelected() and ns.Store:GetSelected().id == builtinEntry.id, "内置条目 pin")
check(env.waypoint and env.waypoint.mapID == 100, "内置条目写入用户路点")
run("clear")
check(ns.Store:GetSelected() == nil, "内置条目 clear")
check(env.waypoint and env.waypoint.mapID == 50, "内置条目 clear 恢复原路点")

----------------------------------------------------------------
-- 真实 DataBuiltin 与 Core 提供者集成
----------------------------------------------------------------
loadAddon("CollectibleGuide/DataBuiltin.lua", PREAMBLE, MOCK_VALUES)
check(#ns.Data:GetBuiltin() == 463, "DataBuiltin 任务目标条目数")
local realBuiltin = ns.Data:GetBuiltinByID("wt:o:138492:1417:625:338")
check(realBuiltin ~= nil, "DataBuiltin 样本存在")
check(ns.Store:GetEntry(realBuiltin.id) == realBuiltin, "Core 提供者读取内置样本")
check(ns.Store:GetState(realBuiltin) == "available", "内置样本状态可指引")
check(#ns.Store:GetAllEntries({ mapID = 1417 }) > 0, "Core 地图提供者读取内置样本")

----------------------------------------------------------------
-- 0.2.3 诊断与兜底：状态 / 任务日志匹配 / 任务名查找 / 最近目标
----------------------------------------------------------------
local diagEntry = {
  id = "builtin:diag:1",
  source = "builtin",
  mapID = 100,
  x = 30,
  y = 60,
  label = "Diag Target",
  confidence = "exact",
  kind = "object",
  questIDs = { 11 },
  objectiveQuestIDs = { 11 },
}
ns.Data:SetBuiltin({ diagEntry })

local diagStart = #messages
local function diagOutput()
  local parts = {}
  for index = diagStart + 1, #messages do
    parts[#parts + 1] = messages[index]
  end
  return table.concat(parts, "\n")
end
local function contains(text, needle)
  return string.find(text, needle, 1, true) ~= nil
end

run("status")
local statusText = diagOutput()
check(contains(statusText, "当前地图：100"), "status 输出当前地图")
check(contains(statusText, "任务日志：1 个"), "status 输出任务日志数")
check(contains(statusText, "Q11 测试任务"), "status 输出任务名")
check(contains(statusText, "收录 1 条"), "status 输出任务收录数")
check(contains(statusText, "最近目标：Diag Target"), "status 输出最近目标")
check(contains(statusText, "地图 Pin："), "status 输出 Pin 诊断")
check(contains(statusText, "屏幕提示："), "status 输出屏幕诊断")

diagStart = #messages
run("find 测试任务")
local findText = diagOutput()
check(contains(findText, "Q11 测试任务"), "find 按任务名匹配任务")
check(contains(findText, "Diag Target"), "find 按条目名列出目标")

diagStart = #messages
run("find 585")
local missingText = diagOutput()
check(contains(missingText, "任务 585"), "find 按任务 ID 查询")
check(contains(missingText, "收录 0 条"), "find 明确无覆盖任务")
check(contains(missingText, "/cg here"), "find 给出补点兜底")

diagStart = #messages
run("near")
local nearText = diagOutput()
check(contains(nearText, "Diag Target"), "near 列出最近目标")
check(contains(nearText, "15.8%"), "near 输出距离")

diagStart = #messages
run("scan")
local scanText = diagOutput()
check(contains(scanText, "Q 11 测试任务"), "scan 输出任务名")
check(contains(scanText, "收录：1 条"), "scan 按 questIDs 匹配条目")

print(string.format("Runtime smoke tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
