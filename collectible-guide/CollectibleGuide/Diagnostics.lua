-- CollectibleGuide: 任务/条目诊断（纯函数，可在离线 Lua 5.1 中测试）
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local Diagnostics = {}
ns.Diagnostics = Diagnostics

local function isFiniteNumber(value)
  return type(value) == "number" and value == value
    and value ~= math.huge and value ~= -math.huge
end

local function addQuestID(list, set, value)
  local id = tonumber(value)
  if id and id > 0 and not set[id] then
    set[id] = true
    list[#list + 1] = id
  end
end

function Diagnostics.GetEntryQuestIDs(entry)
  local list, set = {}, {}
  if type(entry) ~= "table" then return list, set end
  addQuestID(list, set, entry.questID)
  local arrays = { entry.questIDs, entry.objectiveQuestIDs }
  for index = 1, #arrays do
    local values = arrays[index]
    if type(values) == "table" then
      for valueIndex = 1, #values do
        addQuestID(list, set, values[valueIndex])
      end
    end
  end
  return list, set
end

function Diagnostics.GetObjectiveQuestIDs(entry)
  local list, set = {}, {}
  if type(entry) ~= "table" or type(entry.objectiveQuestIDs) ~= "table" then
    return list, set
  end
  for index = 1, #entry.objectiveQuestIDs do
    addQuestID(list, set, entry.objectiveQuestIDs[index])
  end
  return list, set
end

local function buildQuestIndex(entries)
  local byQuest = {}
  if type(entries) ~= "table" then return byQuest end
  for index = 1, #entries do
    local entry = entries[index]
    if type(entry) == "table" then
      local questIDs = Diagnostics.GetEntryQuestIDs(entry)
      for questIndex = 1, #questIDs do
        local questID = questIDs[questIndex]
        local bucket = byQuest[questID]
        if not bucket then
          bucket = {}
          byQuest[questID] = bucket
        end
        bucket[#bucket + 1] = entry
      end
    end
  end
  return byQuest
end

-- 任务日志每一行都返回；无条目覆盖的任务 matchCount = 0。
function Diagnostics.MatchQuestLog(entries, questLog)
  local byQuest = buildQuestIndex(entries)
  local rows, total = {}, 0
  if type(questLog) ~= "table" then return rows, total end
  for index = 1, #questLog do
    local quest = questLog[index]
    local questID = tonumber(quest and quest.questID)
    if questID then
      local matches = byQuest[questID] or {}
      total = total + #matches
      rows[#rows + 1] = {
        questID = questID,
        title = type(quest.title) == "string" and quest.title or "",
        entries = matches,
        matchCount = #matches,
      }
    end
  end
  return rows, total
end

-- 按任务名子串或任务 ID 过滤任务日志行；空查询返回全部。
function Diagnostics.FindQuestRows(questLog, entries, text)
  local rows = Diagnostics.MatchQuestLog(entries, questLog)
  local query = type(text) == "string" and text or ""
  query = query:gsub("^%s+", ""):gsub("%s+$", "")
  if query == "" then return rows end

  local numeric = tonumber(query)
  if numeric and numeric == math.floor(numeric) then
    local out = {}
    for index = 1, #rows do
      if rows[index].questID == numeric then out[#out + 1] = rows[index] end
    end
    return out
  end

  local lowered = string.lower(query)
  local out = {}
  for index = 1, #rows do
    local title = string.lower(rows[index].title)
    if title ~= "" and string.find(title, lowered, 1, true) then
      out[#out + 1] = rows[index]
    end
  end
  return out
end

function Diagnostics.FindEntriesForQuest(entries, questID)
  local out = {}
  local wanted = tonumber(questID)
  if not wanted or type(entries) ~= "table" then return out end
  for index = 1, #entries do
    local entry = entries[index]
    if type(entry) == "table" then
      local _, set = Diagnostics.GetEntryQuestIDs(entry)
      if set[wanted] then out[#out + 1] = entry end
    end
  end
  return out
end

function Diagnostics.FindLabelMatches(entries, text)
  local out = {}
  local query = type(text) == "string" and text or ""
  query = query:gsub("^%s+", ""):gsub("%s+$", "")
  if query == "" or type(entries) ~= "table" then return out end
  local lowered = string.lower(query)
  for index = 1, #entries do
    local entry = entries[index]
    if type(entry) == "table" and type(entry.label) == "string"
        and string.find(string.lower(entry.label), lowered, 1, true) then
      out[#out + 1] = entry
    end
  end
  return out
end

-- 同地图最近目标；distance 为地图跨度百分比（0-100）。
-- options: stateFn, limit, skipStates
function Diagnostics.FindNearest(entries, playerX, playerY, mapID, options)
  local out = {}
  local px = tonumber(playerX)
  local py = tonumber(playerY)
  local wantedMap = tonumber(mapID)
  if not (isFiniteNumber(px) and isFiniteNumber(py) and wantedMap) then return out end
  if type(entries) ~= "table" then return out end

  local opts = type(options) == "table" and options or {}
  local limit = tonumber(opts.limit) or 5
  if limit <= 0 then limit = 5 end
  local skipStates = type(opts.skipStates) == "table" and opts.skipStates or {}
  local stateFn = type(opts.stateFn) == "function" and opts.stateFn or nil

  for index = 1, #entries do
    local entry = entries[index]
    if type(entry) == "table" and tonumber(entry.mapID) == wantedMap then
      local x = tonumber(entry.x)
      local y = tonumber(entry.y)
      if isFiniteNumber(x) and isFiniteNumber(y)
          and x >= 0 and x <= 100 and y >= 0 and y <= 100 then
        local state = "unknown"
        if stateFn then
          local ok, value = pcall(stateFn, entry)
          if ok and type(value) == "string" then state = value end
        end
        if not skipStates[state] then
          local dx = x / 100 - px
          local dy = y / 100 - py
          out[#out + 1] = {
            entry = entry,
            state = state,
            distance = math.sqrt(dx * dx + dy * dy) * 100,
          }
        end
      end
    end
  end

  table.sort(out, function(a, b)
    if a.distance ~= b.distance then return a.distance < b.distance end
    local la = string.lower(tostring(a.entry.label or ""))
    local lb = string.lower(tostring(b.entry.label or ""))
    if la ~= lb then return la < lb end
    return tostring(a.entry.id or "") < tostring(b.entry.id or "")
  end)

  while #out > limit do out[#out] = nil end
  return out
end

function Diagnostics.SummarizeStates(entries, stateFn)
  local counts, total = {}, 0
  if type(entries) ~= "table" then return counts, total end
  for index = 1, #entries do
    local entry = entries[index]
    if type(entry) == "table" then
      local state = "unknown"
      if type(stateFn) == "function" then
        local ok, value = pcall(stateFn, entry)
        if ok and type(value) == "string" and value ~= "" then state = value end
      end
      counts[state] = (counts[state] or 0) + 1
      total = total + 1
    end
  end
  return counts, total
end

function Diagnostics.CountSources(entries)
  local counts = { builtin = 0, user = 0, other = 0 }
  if type(entries) ~= "table" then return counts end
  for index = 1, #entries do
    local entry = entries[index]
    if type(entry) == "table" then
      local source = entry.source
      if source == "builtin" then
        counts.builtin = counts.builtin + 1
      elseif source == "user" then
        counts.user = counts.user + 1
      else
        counts.other = counts.other + 1
      end
    end
  end
  return counts
end

function Diagnostics.FormatDistance(distance)
  local value = tonumber(distance)
  if not isFiniteNumber(value) then return "?" end
  return string.format("%.1f%%", value)
end

return Diagnostics
