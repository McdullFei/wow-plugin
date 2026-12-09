-- CollectibleGuide: 任务/物品完成度解析（注入 API，离线可测）
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local Progress = {}
ns.Progress = Progress

Progress.api = nil
Progress.objectiveCache = {}
Progress.logIndexCache = {}

local function safeCall(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, result = pcall(fn, ...)
  if ok then return result end
  return nil
end

local function isObjectiveFinished(objective)
  if type(objective) ~= "table" then return false end
  if objective.finished == true or objective.isFinished == true then return true end
  local fulfilled = tonumber(objective.numFulfilled) or 0
  local required = tonumber(objective.numRequired) or 0
  if required > 0 and fulfilled >= required then return true end
  return false
end

function Progress:Init(api)
  self.api = type(api) == "table" and api or {}
  self.objectiveCache = {}
  self.logIndexCache = {}
  return self
end

function Progress:Invalidate()
  self.objectiveCache = {}
  self.logIndexCache = {}
end

function Progress:GetObjectives(questID)
  if self.objectiveCache[questID] ~= nil then
    return self.objectiveCache[questID] or nil
  end
  local result = safeCall(self.api and self.api.GetQuestObjectives, questID)
  if type(result) ~= "table" or #result == 0 then
    self.objectiveCache[questID] = false
    return nil
  end
  self.objectiveCache[questID] = result
  return result
end

function Progress:GetLogIndex(questID)
  if self.logIndexCache[questID] ~= nil then
    return self.logIndexCache[questID] or nil
  end
  local result = safeCall(self.api and self.api.GetLogIndexForQuestID, questID)
  if result == nil then
    self.logIndexCache[questID] = false
    return nil
  end
  self.logIndexCache[questID] = result
  return result
end

function Progress:Resolve(entry)
  if type(entry) ~= "table" then return "unknown" end
  local api = self.api or {}
  local questID = tonumber(entry.questID)
  local itemID = tonumber(entry.itemID)

  if questID then
    local completed = safeCall(api.IsQuestFlaggedCompleted, questID)
    if completed == true then return "done" end
  end

  if itemID then
    local count = tonumber(safeCall(api.GetItemCount, itemID)) or 0
    if count > 0 then return "picked" end
  end

  if questID then
    local objectives = self:GetObjectives(questID)
    if objectives then
      local objectiveText = entry.objectiveText
      if type(objectiveText) == "string" and objectiveText ~= "" then
        local matched
        for index = 1, #objectives do
          local objective = objectives[index]
          if type(objective) == "table" and type(objective.text) == "string"
              and string.find(objective.text, objectiveText, 1, true) then
            matched = objective
            break
          end
        end
        if matched then
          if isObjectiveFinished(matched) then return "picked" end
          return "available"
        end
        -- 文本未匹配时不推断拾取状态，保守视为任务仍在进行。
        return "available"
      end

      local allFinished = true
      for index = 1, #objectives do
        if not isObjectiveFinished(objectives[index]) then
          allFinished = false
          break
        end
      end
      if allFinished then return "picked" end
      return "available"
    end

    local logIndex = self:GetLogIndex(questID)
    if logIndex ~= nil then return "available" end
  end

  return "unknown"
end

return Progress
