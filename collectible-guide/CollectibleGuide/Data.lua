-- CollectibleGuide: 数据定义、校验与内置数据
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local Data = {}
ns.Data = Data

local VALID_CONFIDENCE = {
  exact = true,
  approximate = true,
  unknown = true,
}

local VALID_SOURCE = {
  builtin = true,
  user = true,
  quest = true,
}

local function isFiniteNumber(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function Data:Validate(entry)
  if type(entry) ~= "table" then
    return false, "条目不是表"
  end
  if type(entry.id) ~= "string" or entry.id == "" then
    return false, "缺少 id"
  end
  if not isFiniteNumber(entry.mapID) or entry.mapID <= 0 or entry.mapID ~= math.floor(entry.mapID) then
    return false, "mapID 无效"
  end
  if not isFiniteNumber(entry.x) or entry.x < 0 or entry.x > 100 then
    return false, "x 超出 0-100"
  end
  if not isFiniteNumber(entry.y) or entry.y < 0 or entry.y > 100 then
    return false, "y 超出 0-100"
  end
  if type(entry.label) ~= "string" or entry.label == "" then
    return false, "缺少 label"
  end
  if entry.confidence ~= nil and not VALID_CONFIDENCE[entry.confidence] then
    return false, "未知 confidence：" .. tostring(entry.confidence)
  end
  if entry.source ~= nil and not VALID_SOURCE[entry.source] then
    return false, "未知 source：" .. tostring(entry.source)
  end
  return true
end

function Data:ValidateAll(entries)
  local errors = {}
  if type(entries) ~= "table" then
    errors[#errors + 1] = "数据集合不是表"
    return false, errors
  end
  local seen = {}
  for index = 1, #entries do
    local entry = entries[index]
    local ok, err = self:Validate(entry)
    if not ok then
      errors[#errors + 1] = string.format("#%d %s", index, tostring(err))
    elseif seen[entry.id] then
      errors[#errors + 1] = string.format("#%d 重复 id：%s", index, entry.id)
    else
      seen[entry.id] = true
    end
  end
  return #errors == 0, errors
end

-- MVP 不内置未经实证的采集点，避免给用户错误指引。
-- 0.2.0 起由 DataBuiltin.lua 在加载时调用 SetBuiltin 注入 Waypoint Tracker 转换数据。
Data.builtin = {}
Data.builtinByMap = {}
Data.builtinByID = {}
Data.builtinStats = nil

local EMPTY = {}

-- 仅用于测试与字段示例，不参与内置列表。
Data.example = {
  id = "builtin:example:1",
  source = "builtin",
  mapID = 100,
  mapName = "示例区域",
  x = 50,
  y = 50,
  label = "示例采集点",
  confidence = "exact",
  kind = "object",
  questID = 1,
  itemID = 2,
}

function Data:GetBuiltin()
  return self.builtin
end

-- 重建按地图 / 按 ID 索引；数据量大时避免每次刷新全表扫描。
function Data:RebuildBuiltinIndex()
  local byMap, byID = {}, {}
  local list = self.builtin or {}
  for index = 1, #list do
    local entry = list[index]
    if type(entry) == "table" and type(entry.id) == "string" then
      byID[entry.id] = entry
      local mapID = tonumber(entry.mapID)
      if mapID then
        local bucket = byMap[mapID]
        if not bucket then
          bucket = {}
          byMap[mapID] = bucket
        end
        bucket[#bucket + 1] = entry
      end
    end
  end
  self.builtinByMap = byMap
  self.builtinByID = byID
  return self
end

function Data:SetBuiltin(entries)
  self.builtin = type(entries) == "table" and entries or {}
  return self:RebuildBuiltinIndex()
end

function Data:GetBuiltinForMap(mapID)
  local id = tonumber(mapID)
  if not id then return EMPTY end
  return self.builtinByMap[id] or EMPTY
end

function Data:GetBuiltinByID(entryID)
  if type(entryID) ~= "string" then return nil end
  return self.builtinByID[entryID]
end

function Data:GetEntryByID(entryID)
  return self:GetBuiltinByID(entryID)
end

return Data
