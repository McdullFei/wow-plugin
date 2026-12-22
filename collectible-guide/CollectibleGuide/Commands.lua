-- CollectibleGuide: /cg 命令分发
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local U = ns.Util

local Commands = {}
ns.Commands = Commands

Commands.deps = nil

local function out(message)
  if ns.Print then
    ns:Print(message)
  else
    print(message)
  end
end

local function getDeps()
  return Commands.deps or {}
end

local function yesNo(value)
  return value and "是" or "否"
end

local function countOnMap(entries, mapID)
  local count = 0
  local wanted = tonumber(mapID)
  if not wanted or type(entries) ~= "table" then return count end
  for index = 1, #entries do
    local entry = entries[index]
    if type(entry) == "table" and tonumber(entry.mapID) == wanted then
      count = count + 1
    end
  end
  return count
end

local function countMapBuckets(data)
  local count = 0
  if data and type(data.builtinByMap) == "table" then
    for _ in pairs(data.builtinByMap) do count = count + 1 end
  end
  return count
end

local function entryState(deps, entry)
  if deps.store then return deps.store:GetState(entry) end
  return "unknown"
end

local function printEntryBrief(deps, entry, prefix)
  if type(entry) ~= "table" then return end
  out(string.format("%s%s %s  地图=%s 坐标=%s 状态=%s",
    prefix or "    - ", tostring(entry.id), tostring(entry.label or ""),
    tostring(entry.mapID), U.FormatCoord(entry.x, entry.y), entryState(deps, entry)))
end

function Commands:Init(deps)
  self.deps = type(deps) == "table" and deps or nil
  return self
end

function Commands:Refresh()
  local deps = getDeps()
  if deps.db and deps.db.enabled then
    if deps.mapPins then pcall(deps.mapPins.Refresh, deps.mapPins) end
    if deps.screenMarker then pcall(deps.screenMarker.Update, deps.screenMarker) end
  else
    if deps.mapPins then pcall(deps.mapPins.Disable, deps.mapPins) end
    if deps.screenMarker then pcall(deps.screenMarker.Disable, deps.screenMarker) end
  end
end

function Commands:Help()
  out("CollectibleGuide 命令：")
  out("  /cg here [标签]        记录当前地图 / 站位为用户采集点")
  out("  /cg list [all]         列出当前地图条目（all=全部地图与角色）")
  out("  /cg pin <id|序号>      选中条目并设置唯一用户路点")
  out("  /cg clear              取消选中并恢复原路点（不清除数据）")
  out("  /cg scan               列出任务日志目标并检查内置坐标覆盖")
  out("  /cg find <任务名|ID>   按任务名/任务 ID/条目名搜索覆盖情况")
  out("  /cg near [数量]        列出当前地图最近目标与距离")
  out("  /cg delete <id>        删除自己的用户记录")
  out("  /cg done <id>          手动标记完成；/cg undo <id> 撤销")
  out("  /cg on | /cg off       启用/停用地图 Pin 与屏幕提示")
  out("  /cg waypoint on|off    是否占用唯一用户路点")
  out("  /cg status             显示地图覆盖、任务日志、最近目标与 Pin/屏幕诊断")
  out("  /cg debug              开/关调试输出")
  out("  /cg export             打印当前角色用户记录（Lua 表）")
  out("  /cg probe              实机 P0 探针（含可逆路点往返）")
end

function Commands:ResolveEntry(token)
  local deps = getDeps()
  local store = deps.store
  if not store or type(token) ~= "string" or token == "" then
    return nil, "缺少条目 ID 或序号"
  end

  local direct = store:GetEntry(token)
  if direct then return direct end

  local number = tonumber(token)
  if number and number >= 1 and number == math.floor(number) then
    local mapID = deps.compat and deps.compat:GetCurrentMapID() or nil
    local entries = mapID and store:GetAllEntries({ mapID = mapID }) or {}
    if #entries == 0 then
      entries = store:GetAllEntries({ allCharacters = true })
    end
    if entries[number] then return entries[number] end
    return nil, "序号超出范围"
  end

  local lowered = string.lower(token)
  local matches = {}
  local entries = store:GetAllEntries({ allCharacters = true })
  for index = 1, #entries do
    local entry = entries[index]
    if type(entry.label) == "string" and string.lower(entry.label) == lowered then
      matches[#matches + 1] = entry
    end
  end
  if #matches == 1 then return matches[1] end
  if #matches > 1 then return nil, "标签匹配到多条，请使用 id 或序号" end
  return nil, "找不到条目：" .. token
end

function Commands:Here(rest)
  local deps = getDeps()
  if not deps.compat or not deps.store then return end
  local mapID = deps.compat:GetCurrentMapID()
  if not mapID then
    out("无法获取当前地图，请进入游戏世界后重试。")
    return
  end
  local x, y = deps.compat:GetPlayerPosition(mapID)
  if not x or not y then
    out("无法获取玩家在地图上的坐标，请稍后重试。")
    return
  end
  local label = U.Trim(rest)
  if label == "" then
    label = "采集点 " .. U.FormatCoord(x * 100, y * 100)
  end
  local mapName = deps.compat:GetMapName(mapID) or ("地图 " .. tostring(mapID))
  local entry, err = deps.store:AddUserEntry({
    mapID = mapID,
    mapName = mapName,
    x = U.Round(x * 100, 1),
    y = U.Round(y * 100, 1),
    label = label,
    confidence = "exact",
    kind = "user",
  })
  if not entry then
    out("记录失败：" .. tostring(err))
    return
  end
  out(string.format("已记录：%s（%s）id=%s", label, U.FormatCoord(entry.x, entry.y), entry.id))
  if deps.db and not deps.db.enabled then
    out("插件当前处于关闭状态；/cg on 后可查看地图 Pin 与屏幕提示。")
  else
    out("使用 /cg pin " .. entry.id .. " 选中并导航。")
  end
  self:Refresh()
end

function Commands:List(rest)
  local deps = getDeps()
  if not deps.store then return end
  local argument = string.lower(U.Trim(rest))
  local options = {}
  local scope
  if argument == "all" then
    options.allCharacters = true
    scope = "全部角色/地图"
  else
    options.mapID = deps.compat and deps.compat:GetCurrentMapID() or nil
    scope = options.mapID and ("当前地图 " .. tostring(options.mapID)) or "当前角色"
  end
  local entries = deps.store:GetAllEntries(options)
  if #entries == 0 then
    out("没有条目（" .. scope .. "）。可用 /cg here 记录当前位置，或 /cg list all 查看全部。")
    return
  end
  local selected = deps.store:GetSelected()
  out(string.format("条目（%s）：%d 条", scope, #entries))
  local limit = math.min(#entries, 50)
  for index = 1, limit do
    local entry = entries[index]
    local marker = selected and selected.id == entry.id and "*" or " "
    local state = deps.store:GetState(entry)
    out(string.format("%s%2d. %-34s %-10s %7s %-8s %s",
      marker, index, tostring(entry.id), tostring(entry.label),
      U.FormatCoord(entry.x, entry.y), tostring(state), tostring(entry.source or "?")))
  end
  if #entries > limit then
    out(string.format("……仅显示前 %d 条，共 %d 条。", limit, #entries))
  end
end

function Commands:Scan()
  local deps = getDeps()
  if not deps.compat or not deps.compat.GetQuestLogEntries then return end
  local quests = deps.compat:GetQuestLogEntries()
  if type(quests) ~= "table" or #quests == 0 then
    out("任务日志为空，或 GetNumQuestLogEntries/GetQuestIDForLogIndex 不可用。")
    return
  end

  local allEntries = deps.store and deps.store:GetAllEntries({ allCharacters = true }) or {}
  local currentMapID = deps.compat:GetCurrentMapID()

  out(string.format("任务日志：%d 条，扫描 object/item 目标与内置坐标", #quests))
  local limit = math.min(#quests, 20)
  for index = 1, limit do
    local quest = quests[index]
    local title = tostring(quest.title or "")
    out(string.format("Q %s %s", tostring(quest.questID), title))

    local matches = deps.diagnostics
      and deps.diagnostics.FindEntriesForQuest(allEntries, quest.questID)
      or {}
    if #matches == 0 then
      out(string.format("  收录：0 条；内置库无该任务目标坐标，可走到目标旁执行 /cg here %s",
        title ~= "" and title or tostring(quest.questID)))
    else
      out(string.format("  收录：%d 条（当前地图 %d 条）", #matches,
        countOnMap(matches, currentMapID)))
      local shown = math.min(#matches, 3)
      for matchIndex = 1, shown do
        printEntryBrief(deps, matches[matchIndex], "    - ")
      end
      if #matches > shown then
        out(string.format("    ……另有 %d 条", #matches - shown))
      end
    end

    local objectives = deps.compat:GetQuestObjectives(quest.questID)
    if type(objectives) ~= "table" or #objectives == 0 then
      out("  （无目标数据）")
    else
      for objectiveIndex = 1, #objectives do
        local objective = objectives[objectiveIndex]
        local kind = tostring(objective.type or objective.objectiveType or "?")
        local text = tostring(objective.text or "")
        local fulfilled = tonumber(objective.numFulfilled) or 0
        local required = tonumber(objective.numRequired) or 0
        local finished = objective.finished == true or (required > 0 and fulfilled >= required)
        out(string.format("  [%s] %s %d/%d finished=%s",
          kind, text, fulfilled, required, tostring(finished)))
      end
    end
  end
  if #quests > limit then
    out(string.format("……仅显示前 %d 个任务，共 %d 个。", limit, #quests))
  end
end

function Commands:Find(text)
  local deps = getDeps()
  local query = U.Trim(text)
  if query == "" then
    out("用法：/cg find <任务名|任务ID|条目名>")
    return
  end
  if not deps.diagnostics then
    out("诊断模块未加载。")
    return
  end

  local allEntries = deps.store and deps.store:GetAllEntries({ allCharacters = true }) or {}
  local questLog = deps.compat and deps.compat:GetQuestLogEntries() or {}
  local currentMapID = deps.compat and deps.compat:GetCurrentMapID() or nil
  local rows = deps.diagnostics.FindQuestRows(questLog, allEntries, query)
  out(string.format("按任务名/ID匹配：%d 个任务", #rows))
  for index = 1, math.min(#rows, 10) do
    local row = rows[index]
    local title = row.title ~= "" and row.title or "（无标题）"
    if row.matchCount == 0 then
      out(string.format("  Q%d %s：收录 0 条；无该任务目标坐标，可 /cg here %s 现场补点",
        row.questID, title, title))
    else
      out(string.format("  Q%d %s：收录 %d 条（当前地图 %d 条）",
        row.questID, title, row.matchCount, countOnMap(row.entries, currentMapID)))
      local shown = math.min(#row.entries, 3)
      for entryIndex = 1, shown do
        printEntryBrief(deps, row.entries[entryIndex])
      end
      if #row.entries > shown then
        out(string.format("    ……另有 %d 条", #row.entries - shown))
      end
    end
  end
  if #rows > 10 then
    out(string.format("  ……仅显示前 10 个任务，共 %d 个。", #rows))
  end

  local labelMatches = deps.diagnostics.FindLabelMatches(allEntries, query)
  out(string.format("按条目名匹配：%d 条", #labelMatches))
  for index = 1, math.min(#labelMatches, 10) do
    printEntryBrief(deps, labelMatches[index])
  end
  if #labelMatches > 10 then
    out(string.format("  ……仅显示前 10 条，共 %d 条。", #labelMatches))
  end

  local wantedQuestID = tonumber(query)
  if wantedQuestID and wantedQuestID == math.floor(wantedQuestID) then
    local direct = deps.diagnostics.FindEntriesForQuest(allEntries, wantedQuestID)
    out(string.format("任务 %d：收录 %d 条", wantedQuestID, #direct))
    for index = 1, math.min(#direct, 10) do
      printEntryBrief(deps, direct[index])
    end
    if #direct == 0 then
      out("  内置库无该任务目标坐标；请走到目标旁执行 /cg here <任务名> 现场补点。")
    end
  end

  if #rows == 0 and #labelMatches == 0 and not wantedQuestID then
    out("未找到匹配的任务或条目。若任务在日志中但无坐标，请 /cg here <任务名> 现场补点。")
  end
end

function Commands:Near(rest)
  local deps = getDeps()
  if not deps.diagnostics or not deps.compat or not deps.store then
    out("诊断模块或兼容层未加载。")
    return
  end
  local currentMapID = deps.compat:GetCurrentMapID()
  if not currentMapID then
    out("无法获取当前地图，请进入游戏世界后重试。")
    return
  end
  local px, py = deps.compat:GetPlayerPosition(currentMapID)
  if not px or not py then
    out("无法获取玩家坐标，请进入游戏世界后重试。")
    return
  end

  local limit = tonumber(U.Trim(rest)) or 5
  if limit < 1 then limit = 1 end
  if limit > 20 then limit = 20 end

  local mapEntries = deps.store:GetAllEntries({ mapID = currentMapID })
  local nearest = deps.diagnostics.FindNearest(mapEntries, px, py, currentMapID, {
    stateFn = function(entry) return deps.store:GetState(entry) end,
    limit = limit,
    skipStates = { done = true, disabled = true },
  })
  out(string.format("附近目标（地图 %s %s，玩家 %s，距离=地图跨度百分比）：",
    tostring(currentMapID), tostring(deps.compat:GetMapName(currentMapID) or ""),
    U.FormatCoord(px * 100, py * 100)))
  if #nearest == 0 then
    out("当前地图没有可显示的未完成目标；可用 /cg list 查看全部，或 /cg here 现场补点。")
    return
  end
  for index = 1, #nearest do
    local item = nearest[index]
    local entry = item.entry
    out(string.format("  %d. %s  %s  距 %s  状态=%s  %s",
      index, tostring(entry.label or ""), U.FormatCoord(entry.x, entry.y),
      deps.diagnostics.FormatDistance(item.distance), tostring(item.state),
      tostring(entry.id)))
  end
end

function Commands:Pin(target)
  local deps = getDeps()
  local entry = target
  if type(target) == "string" then
    local err
    entry, err = self:ResolveEntry(target)
    if not entry then
      out(err or "找不到条目")
      return
    end
  end
  if type(entry) ~= "table" or not deps.store or not deps.nav then
    out("无法选中该条目。")
    return
  end

  local selected = deps.store:Select(entry.id)
  if not selected then
    out("无法选中该条目（可能属于其他角色）。")
    return
  end
  local ok = deps.nav:SetEntry(selected)
  if ok then
    if deps.db and deps.db.useNativeWaypoint == false then
      out(string.format("已选中：%s（用户路点已关闭）", selected.label or selected.id))
    else
      out(string.format("已选中并设置用户路点：%s", selected.label or selected.id))
    end
  else
    out(string.format("已选中：%s；用户路点设置失败，地图 Pin/屏幕提示仍可用。",
      selected.label or selected.id))
  end
  self:Refresh()
end

function Commands:Clear()
  local deps = getDeps()
  if deps.nav then pcall(deps.nav.Clear, deps.nav) end
  if deps.store then deps.store:ClearSelection() end
  if deps.screenMarker then pcall(deps.screenMarker.Clear, deps.screenMarker) end
  self:Refresh()
  out("已取消选中，并恢复原用户路点（如有）。数据未删除。")
end

function Commands:SetEnabled(enabled)
  local deps = getDeps()
  if not deps.db then return end
  deps.db.enabled = enabled and true or false
  if enabled then
    if deps.mapPins then pcall(deps.mapPins.Enable, deps.mapPins) end
    if deps.screenMarker then pcall(deps.screenMarker.Enable, deps.screenMarker) end
    self:Refresh()
    out("CollectibleGuide 已开启。")
  else
    if deps.nav then pcall(deps.nav.Clear, deps.nav) end
    if deps.mapPins then pcall(deps.mapPins.Disable, deps.mapPins) end
    if deps.screenMarker then pcall(deps.screenMarker.Disable, deps.screenMarker) end
    out("CollectibleGuide 已关闭；已恢复原用户路点，数据保留。")
  end
end

function Commands:SetWaypointEnabled(enabled)
  local deps = getDeps()
  if not deps.db then return end
  if not enabled and deps.nav then
    pcall(deps.nav.Clear, deps.nav)
  end
  deps.db.useNativeWaypoint = enabled and true or false
  if enabled then
    out("已启用用户路点：/cg pin 会占用唯一用户路点。")
  else
    out("已关闭用户路点：选中目标只显示地图 Pin/屏幕提示。")
  end
end

function Commands:SetDebug(enabled)
  local deps = getDeps()
  if not deps.db then return end
  deps.db.debug = enabled and true or false
  out("调试输出：" .. (deps.db.debug and "开" or "关"))
end

function Commands:SetDone(target, done)
  local deps = getDeps()
  local entry, err = self:ResolveEntry(target)
  if not entry then
    out(err or "找不到条目")
    return
  end
  if not deps.store then return end
  deps.store:SetManualDone(entry.id, done)
  if deps.progress then deps.progress:Invalidate() end
  out(string.format("%s：%s 已标记为%s", tostring(entry.id), tostring(entry.label),
    done and "完成" or "未完成"))
  self:Refresh()
end

function Commands:Delete(target)
  local deps = getDeps()
  local entry, err = self:ResolveEntry(target)
  if not entry then
    out(err or "找不到条目")
    return
  end
  if entry.source ~= "user" then
    out("内置条目不可删除。")
    return
  end
  local selected = deps.store and deps.store:GetSelected()
  local wasSelected = selected and selected.id == entry.id
  if not deps.store:DeleteEntry(entry.id) then
    out("删除失败：只能删除当前角色的用户记录。")
    return
  end
  if wasSelected and deps.nav then pcall(deps.nav.Clear, deps.nav) end
  if wasSelected and deps.screenMarker then pcall(deps.screenMarker.Clear, deps.screenMarker) end
  self:Refresh()
  out("已删除：" .. tostring(entry.id))
end

local EXPORT_KEYS = {
  "id", "source", "character", "mapID", "mapName", "x", "y", "label",
  "confidence", "kind", "questID", "itemID", "objectiveText", "created", "updated", "note",
}

function Commands:Export()
  local deps = getDeps()
  if not deps.store then return end
  local entries = deps.store:GetEntries({})
  if #entries == 0 then
    out("当前角色没有用户记录。")
    return
  end
  out("CollectibleGuide 用户记录（Lua 表，按需自行保存/分享）：")
  for index = 1, #entries do
    local entry = entries[index]
    local parts = {}
    for keyIndex = 1, #EXPORT_KEYS do
      local key = EXPORT_KEYS[keyIndex]
      local value = entry[key]
      if value ~= nil then
        if type(value) == "string" then
          parts[#parts + 1] = string.format("%s = %q", key, value)
        elseif type(value) == "number" or type(value) == "boolean" then
          parts[#parts + 1] = string.format("%s = %s", key, tostring(value))
        end
      end
    end
    out(string.format("  { %s },", table.concat(parts, ", ")))
  end
end

function Commands:Status()
  local deps = getDeps()
  local db = deps.db or {}
  out(string.format("CollectibleGuide %s  启用=%s 调试=%s 用户路点=%s",
    tostring(ns.version or "?"), yesNo(db.enabled), yesNo(db.debug),
    db.useNativeWaypoint == false and "关" or "开"))
  if deps.compat then
    out("角色：" .. tostring(deps.store and deps.store:GetCurrentCharacter() or "?"))
    out("能力：" .. deps.compat:Summary())
  end

  local currentMapID = deps.compat and deps.compat:GetCurrentMapID() or nil
  local mapInfo = currentMapID and deps.compat and deps.compat:GetMapInfo(currentMapID) or nil
  local mapName = currentMapID and deps.compat and deps.compat:GetMapName(currentMapID) or nil
  if currentMapID then
    local parent = ""
    if type(mapInfo) == "table" and tonumber(mapInfo.parentMapID)
        and tonumber(mapInfo.parentMapID) > 0 then
      parent = " 父地图=" .. tostring(mapInfo.parentMapID)
    end
    out(string.format("当前地图：%s %s%s", tostring(currentMapID), tostring(mapName or ""), parent))
  else
    out("当前地图：无（C_Map.GetBestMapForUnit 不可用或未进入世界）")
  end

  local allEntries = deps.store and deps.store:GetAllEntries({ allCharacters = true }) or {}
  local mapEntries = currentMapID and deps.store
    and deps.store:GetAllEntries({ mapID = currentMapID }) or {}
  local sources = deps.diagnostics and deps.diagnostics.CountSources(mapEntries)
    or { builtin = 0, user = 0, other = 0 }
  local stateCounts, total = { available = 0, picked = 0, done = 0, unknown = 0, disabled = 0 }, 0
  if deps.diagnostics then
    stateCounts, total = deps.diagnostics.SummarizeStates(mapEntries, function(entry)
      return entryState(deps, entry)
    end)
  end
  local builtinTotal = deps.data and #deps.data:GetBuiltin() or 0
  local builtinMaps = countMapBuckets(deps.data)
  out(string.format("覆盖：内置 %d 条 / %d 张图；当前地图 内置 %d / 用户 %d / 合计 %d",
    builtinTotal, builtinMaps, sources.builtin or 0, sources.user or 0, total))
  out(string.format("状态：available=%d picked=%d done=%d unknown=%d disabled=%d",
    stateCounts.available or 0, stateCounts.picked or 0, stateCounts.done or 0,
    stateCounts.unknown or 0, stateCounts.disabled or 0))

  if deps.store then
    local selected = deps.store:GetSelected()
    if selected then
      local mapNote = ""
      if currentMapID and tonumber(selected.mapID) ~= tonumber(currentMapID) then
        mapNote = "（不在当前地图）"
      end
      out(string.format("选中：%s %s 状态=%s 地图=%s%s", tostring(selected.id),
        tostring(selected.label), tostring(deps.store:GetState(selected)),
        tostring(selected.mapID), mapNote))
    else
      out("选中：无")
    end
  end

  local questLog = deps.compat and deps.compat:GetQuestLogEntries() or {}
  if type(questLog) ~= "table" or #questLog == 0 then
    out("任务日志：无（API 不可用或日志为空）")
  else
    out(string.format("任务日志：%d 个", #questLog))
    local rows = deps.diagnostics and deps.diagnostics.MatchQuestLog(allEntries, questLog) or {}
    for index = 1, math.min(#rows, 10) do
      local row = rows[index]
      local title = row.title ~= "" and row.title or "（无标题）"
      if row.matchCount == 0 then
        out(string.format("  Q%d %s：收录 0 条；无该任务目标坐标，可 /cg here %s 现场补点",
          row.questID, title, title))
      else
        out(string.format("  Q%d %s：收录 %d 条（当前地图 %d 条）",
          row.questID, title, row.matchCount, countOnMap(row.entries, currentMapID)))
      end
    end
    if #rows > 10 then
      out(string.format("  ……仅显示前 10 个任务，共 %d 个。", #rows))
    end
  end

  if total == 0 then
    out("最近目标：无（当前地图没有条目；可用 /cg here <标签> 现场补点）")
  elseif deps.diagnostics and currentMapID then
    local px, py = deps.compat:GetPlayerPosition(currentMapID)
    local nearest = {}
    if px and py then
      nearest = deps.diagnostics.FindNearest(mapEntries, px, py, currentMapID, {
        stateFn = function(entry) return entryState(deps, entry) end,
        limit = 1,
        skipStates = { done = true, disabled = true },
      })
    end
    if nearest[1] then
      local item = nearest[1]
      out(string.format("最近目标：%s（%s） 距 %s 状态=%s",
        tostring(item.entry.label or ""), tostring(item.entry.id),
        deps.diagnostics.FormatDistance(item.distance), tostring(item.state)))
    else
      out("最近目标：无（当前地图条目均已完成/禁用、坐标无效或玩家坐标不可用）")
    end
  else
    out("最近目标：无法计算（诊断模块或玩家坐标不可用）")
  end

  local pinDiag = deps.mapPins and deps.mapPins.GetDiagnostics
    and deps.mapPins:GetDiagnostics() or nil
  if type(pinDiag) ~= "table" then
    out("地图 Pin：尚未刷新（世界地图未打开或插件刚加载）")
  else
    local canvasText = yesNo(pinDiag.canvas)
    if pinDiag.width and pinDiag.width > 0 and pinDiag.height and pinDiag.height > 0 then
      canvasText = string.format("%s %dx%d scale=%s", canvasText,
        pinDiag.width, pinDiag.height, tostring(pinDiag.scale or 1))
    end
    local mapText = "无"
    if pinDiag.mapID then
      mapText = string.format("%s（%s）", tostring(pinDiag.mapID), tostring(pinDiag.mapSource or "?"))
    end
    out(string.format("地图 Pin：启用=%s 钩子=%s 画布=%s 地图=%s 条目=%d 可见=%d 渲染=%d 原因=%s",
      yesNo(pinDiag.enabled), yesNo(pinDiag.hooked), canvasText, mapText,
      tonumber(pinDiag.entries) or 0, tonumber(pinDiag.visible) or 0,
      tonumber(pinDiag.rendered) or 0, tostring(pinDiag.reason or "")))
    if pinDiag.error then
      out("  Pin 错误：" .. tostring(pinDiag.error))
    end
  end

  local screenDiag = deps.screenMarker and deps.screenMarker.GetDiagnostics
    and deps.screenMarker:GetDiagnostics() or nil
  if type(screenDiag) ~= "table" then
    out("屏幕提示：未初始化")
  else
    out(string.format("屏幕提示：启用=%s 可见=%s 原因=%s 选中=%s 状态=%s",
      yesNo(screenDiag.enabled), yesNo(screenDiag.visible),
      tostring(screenDiag.reason or ""), tostring(screenDiag.entryID or "无"),
      tostring(screenDiag.state or "unknown")))
  end
end

function Commands:Dispatch(message)
  local command, rest = U.ParseCommand(message)
  if command == "" or command == "help" then
    self:Help()
  elseif command == "here" then
    self:Here(rest)
  elseif command == "list" then
    self:List(rest)
  elseif command == "pin" or command == "select" then
    self:Pin(rest)
  elseif command == "clear" then
    self:Clear()
  elseif command == "scan" then
    self:Scan()
  elseif command == "find" then
    self:Find(rest)
  elseif command == "near" then
    self:Near(rest)
  elseif command == "delete" then
    self:Delete(rest)
  elseif command == "done" then
    self:SetDone(rest, true)
  elseif command == "undo" then
    self:SetDone(rest, false)
  elseif command == "on" then
    self:SetEnabled(true)
  elseif command == "off" then
    self:SetEnabled(false)
  elseif command == "waypoint" then
    local value = string.lower(U.Trim(rest))
    if value == "on" then
      self:SetWaypointEnabled(true)
    elseif value == "off" then
      self:SetWaypointEnabled(false)
    else
      local deps = getDeps()
      out("用户路点：" .. ((deps.db and deps.db.useNativeWaypoint ~= false) and "开" or "关"))
    end
  elseif command == "debug" then
    local deps = getDeps()
    self:SetDebug(not (deps.db and deps.db.debug))
  elseif command == "export" then
    self:Export()
  elseif command == "status" then
    self:Status()
  elseif command == "probe" then
    local deps = getDeps()
    if deps.probe then
      pcall(deps.probe.Run, deps.probe)
    else
      out("Probe 模块未加载。")
    end
  else
    out("未知命令：" .. tostring(command))
    self:Help()
  end
end

function Commands:Handle(message)
  local deps = getDeps()
  if deps.db and deps.db.enabled == false then
    -- 关闭状态下仍允许帮助、开启、状态、记录、列表与清理；只拦截会写路点的动作。
    local command = U.ParseCommand(message)
    if command == "pin" or command == "select" then
      out("插件当前关闭；请先 /cg on，或 /cg waypoint on 后重试。")
      return
    end
  end
  local ok, err = pcall(self.Dispatch, self, message)
  if not ok then
    out("命令执行失败：" .. tostring(err))
  end
end

if type(SlashCmdList) == "table" then
  SLASH_COLLECTIBLEGUIDE1 = "/cg"
  SLASH_COLLECTIBLEGUIDE2 = "/cguide"
  SlashCmdList["COLLECTIBLEGUIDE"] = function(message)
    Commands:Handle(message)
  end
end

return Commands
