-- CollectibleGuide: /cg probe 实机诊断（能力矩阵 + 可逆路点往返）
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local Probe = {}
ns.Probe = Probe

local function out(message)
  if ns.Print then
    ns:Print(message)
  else
    print(message)
  end
end

local function isTable(value)
  return type(value) == "table"
end

local API_GROUPS = {
  { "C_QuestLog", {
    "GetQuestObjectives", "IsQuestFlaggedCompleted", "IsQuestFlaggedCompletedOnAccount",
    "GetLogIndexForQuestID", "GetNumQuestLogEntries", "GetQuestIDForLogIndex",
    "GetInfo", "GetTitleForQuestID", "GetSelectedQuest", "GetQuestsOnMap",
    "GetNextWaypoint", "GetNextWaypointForMap",
  } },
  { "C_Map", {
    "GetBestMapForUnit", "GetPlayerMapPosition", "GetMapInfo",
    "GetUserWaypoint", "SetUserWaypoint", "ClearUserWaypoint",
    "CanSetUserWaypointOnMap", "GetUserWaypointPositionForMap",
  } },
  { "C_Navigation", {
    "GetFrame", "HasValidScreenPosition", "WasClampedToScreen",
    "GetDistance", "GetTargetState",
  } },
  { "C_SuperTrack", {
    "SetSuperTrackedUserWaypoint", "IsSuperTrackingUserWaypoint",
    "GetSuperTrackedQuestID", "SetSuperTrackedQuestID", "ClearAllSuperTracked",
  } },
  { "C_TaskQuest", { "GetQuestZoneID" } },
  { "C_Item", { "GetItemCount" } },
}

local ATLASES = {
  "Waypoint-MapPin-Tracked",
  "Waypoint-MapPin-Untracked",
  "Navigation-Tracked-Icon",
  "Navigation-Tracked-Arrow",
  "QuestTurnin",
  "QuestNormal",
}

local EVENTS = {
  "QUEST_POI_UPDATE", "USER_WAYPOINT_UPDATED", "NAVIGATION_FRAME_CREATED",
  "NAVIGATION_FRAME_DESTROYED", "SUPER_TRACKING_CHANGED", "QUEST_TURNED_IN",
  "BAG_UPDATE_DELAYED",
}

local function printCaps()
  local caps = ns.Compat:GetCaps()
  local rows = {
    { "build", caps.build },
    { "16001 产品线", caps.isForever },
    { "C_QuestLog.GetQuestObjectives", caps.getQuestObjectives },
    { "C_QuestLog.IsQuestFlaggedCompleted", caps.isQuestFlaggedCompleted },
    { "C_QuestLog.GetLogIndexForQuestID", caps.getLogIndexForQuestID },
    { "C_QuestLog.GetQuestsOnMap", caps.getQuestsOnMap },
    { "C_QuestLog.GetNextWaypoint", caps.getNextWaypoint },
    { "C_Map.GetBestMapForUnit", caps.getBestMapForUnit },
    { "C_Map.GetPlayerMapPosition", caps.getPlayerMapPosition },
    { "C_Map.GetUserWaypoint", caps.getUserWaypoint },
    { "C_Map.SetUserWaypoint", caps.setUserWaypoint },
    { "C_Map.ClearUserWaypoint", caps.clearUserWaypoint },
    { "C_Navigation.GetFrame", caps.navigationGetFrame },
    { "C_Navigation.HasValidScreenPosition", caps.navigationHasPosition },
    { "C_Navigation.GetDistance", caps.navigationDistance },
    { "C_SuperTrack.SetSuperTrackedUserWaypoint", caps.setSuperTrackedUserWaypoint },
    { "C_SuperTrack.IsSuperTrackingUserWaypoint", caps.isSuperTrackingUserWaypoint },
    { "C_Item.GetItemCount", caps.getItemCount },
    { "C_Timer.After", caps.cTimer },
    { "UiMapPoint", caps.uiMapPoint },
    { "CreateVector2D", caps.createVector2D },
    { "WorldMapFrame", caps.worldMapFrame },
    { "hooksecurefunc", caps.hooksecurefunc },
  }
  for index = 1, #rows do
    local value = rows[index][2]
    if type(value) == "boolean" then value = value and "可用" or "缺失" end
    out(string.format("  %-44s %s", rows[index][1], tostring(value)))
  end
end

local function printAPIGroups()
  for groupIndex = 1, #API_GROUPS do
    local group = API_GROUPS[groupIndex]
    local tableValue = type(_G) == "table" and _G[group[1]] or nil
    out(string.format("%s = %s", group[1], type(tableValue)))
    for index = 1, #group[2] do
      local name = group[2][index]
      local value = isTable(tableValue) and tableValue[name] or nil
      out(string.format("  %-32s %s", name, type(value)))
    end
  end
  out(string.format("UiMapPoint.CreateFromCoordinates = %s",
    tostring(type(UiMapPoint) == "table" and type(UiMapPoint.CreateFromCoordinates) or "nil")))
  out(string.format("WorldMapFrame.AddDataProvider = %s",
    tostring(type(WorldMapFrame) ~= "nil" and type(WorldMapFrame.AddDataProvider) or "nil")))
  out(string.format("WorldMapFrame.GetCanvas = %s",
    tostring(type(WorldMapFrame) ~= "nil" and type(WorldMapFrame.GetCanvas) or "nil")))
end

local function printAtlases()
  local texture = type(_G) == "table" and _G.C_Texture or nil
  local getAtlasInfo = isTable(texture) and texture.GetAtlasInfo or nil
  if type(getAtlasInfo) ~= "function" then
    out("C_Texture.GetAtlasInfo 缺失，跳过图集检查")
    return
  end
  for index = 1, #ATLASES do
    local atlas = ATLASES[index]
    local ok, info = pcall(getAtlasInfo, atlas)
    if ok and type(info) == "table" then
      out(string.format("  图集 %-32s %sx%s", atlas, tostring(info.width), tostring(info.height)))
    else
      out(string.format("  图集 %-32s 不可用", atlas))
    end
  end
end

local function printEvents()
  if type(CreateFrame) ~= "function" then
    out("CreateFrame 缺失，跳过事件注册检查")
    return
  end
  local ok, frame = pcall(CreateFrame, "Frame")
  if not ok or not frame then
    out("临时事件帧创建失败")
    return
  end
  for index = 1, #EVENTS do
    local event = EVENTS[index]
    local registered, err = pcall(frame.RegisterEvent, frame, event)
    out(string.format("  事件 %-30s %s%s", event, registered and "可注册" or "失败",
      (not registered and err) and ("：" .. tostring(err)) or ""))
  end
  pcall(frame.UnregisterAllEvents, frame)
end

local function printSelectedQuest()
  local questID = ns.Compat:GetSelectedQuestID()
  if not questID then
    out("当前选中任务：无（如需检查，请先在任务日志选中一个任务）")
    return
  end
  out(string.format("当前选中任务：%s %s", tostring(questID),
    tostring(ns.Compat:GetQuestTitle(questID) or "")))
  out(string.format("  IsQuestFlaggedCompleted = %s",
    tostring(ns.Compat:IsQuestFlaggedCompleted(questID))))
  local cq = type(_G) == "table" and _G.C_QuestLog or nil
  if cq and type(cq.IsQuestFlaggedCompletedOnAccount) == "function" then
    local ok, value = pcall(cq.IsQuestFlaggedCompletedOnAccount, questID)
    out(string.format("  IsQuestFlaggedCompletedOnAccount = %s",
      ok and tostring(value) or "调用失败"))
  else
    out("  IsQuestFlaggedCompletedOnAccount = 缺失")
  end
  local objectives = ns.Compat:GetQuestObjectives(questID)
  if type(objectives) ~= "table" or #objectives == 0 then
    out("  任务目标：无数据")
    return
  end
  for index = 1, #objectives do
    local objective = objectives[index]
    if type(objective) == "table" then
      out(string.format("  [%d] type=%s text=%s %s/%s finished=%s",
        index, tostring(objective.type), tostring(objective.text),
        tostring(objective.numFulfilled or 0), tostring(objective.numRequired or 0),
        tostring(objective.finished)))
    else
      out(string.format("  [%d] 目标结构异常：%s", index, type(objective)))
    end
  end
end

local function waypointRoundTrip()
  if ns.Compat:IsInCombat() then
    out("路点往返测试：战斗中，已跳过（请在非战斗状态重试）")
    return
  end
  local caps = ns.Compat:GetCaps()
  if not caps.setUserWaypoint or not caps.getUserWaypoint then
    out("路点往返测试：SetUserWaypoint/GetUserWaypoint 缺失，已跳过")
    return
  end
  local mapID = ns.Compat:GetCurrentMapID()
  if not mapID then
    out("路点往返测试：当前地图不可用，已跳过")
    return
  end

  local old = ns.Compat:GetWaypoint()
  if old then
    out(string.format("旧路点：map=%s x=%.4f y=%.4f", tostring(old.mapID), old.x, old.y))
  else
    out("旧路点：无")
  end

  local x, y = ns.Compat:GetPlayerPosition(mapID)
  if not x or not y then x, y = 0.5, 0.5 end
  local setOK = ns.Compat:SetWaypoint(mapID, x, y)
  out(string.format("写入路点：map=%s x=%.4f y=%.4f 返回=%s",
    tostring(mapID), x, y, tostring(setOK)))
  local current = ns.Compat:GetWaypoint()
  if current then
    out(string.format("读回路点：map=%s x=%.4f y=%.4f",
      tostring(current.mapID), current.x, current.y))
  else
    out("读回路点：nil（SetUserWaypoint 可能返回 nil/不可读回）")
  end

  local restored
  if old then
    restored = ns.Compat:SetWaypoint(old.mapID, old.x, old.y)
  else
    restored = ns.Compat:ClearWaypoint()
  end
  local after = ns.Compat:GetWaypoint()
  if old then
    out(string.format("恢复旧路点：返回=%s 当前=%s", tostring(restored),
      after and string.format("map=%s x=%.4f y=%.4f", tostring(after.mapID), after.x, after.y) or "nil"))
  else
    out(string.format("清除测试路点：返回=%s 当前=%s", tostring(restored), after and "仍存在" or "已清除"))
  end
end

function Probe:Run()
  out("=== CollectibleGuide 实机探针 ===")
  out(string.format("版本：%s  角色：%s", tostring(ns.version or "?"), tostring(ns.Compat:GetCharacterKey())))
  local mapID = ns.Compat:GetCurrentMapID()
  local mapName = mapID and ns.Compat:GetMapName(mapID) or nil
  out(string.format("当前地图：%s %s", tostring(mapID), tostring(mapName or "")))
  local px, py = ns.Compat:GetPlayerPosition(mapID)
  out(string.format("玩家坐标：%s", px and string.format("%.4f, %.4f", px, py) or "nil"))

  out("--- 能力矩阵 ---")
  printCaps()
  out("--- API 存在性 ---")
  printAPIGroups()
  out("--- 图集 ---")
  printAtlases()
  out("--- 事件注册 ---")
  printEvents()
  out("--- 任务目标 ---")
  printSelectedQuest()

  out("--- 导航帧 ---")
  local navFrame = ns.Compat:GetNavigationFrame()
  out(string.format("C_Navigation.GetFrame = %s", tostring(navFrame)))
  out(string.format("HasValidScreenPosition = %s", tostring(ns.Compat:NavigationHasScreenPosition(navFrame))))
  out(string.format("GetDistance = %s", tostring(ns.Compat:GetNavigationDistance())))
  out(string.format("IsSuperTrackingUserWaypoint = %s", tostring(ns.Compat:IsSuperTrackingUserWaypoint())))

  out("--- 数据与选中 ---")
  local userCount = #ns.Store:GetEntries({ allCharacters = true })
  local builtinCount = #ns.Data:GetBuiltin()
  local selected = ns.Store:GetSelected()
  out(string.format("用户记录：%d  内置记录：%d", userCount, builtinCount))
  if selected then
    out(string.format("当前选中：%s %s 状态=%s", tostring(selected.id), tostring(selected.label),
      tostring(ns.Store:GetState(selected))))
  else
    out("当前选中：无")
  end

  out("--- 可逆路点往返（仅非战斗） ---")
  waypointRoundTrip()
  out("=== 探针结束，请把以上输出反馈 ===")
end

return Probe
