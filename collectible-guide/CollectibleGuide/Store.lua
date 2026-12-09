-- CollectibleGuide: 用户记录存储、角色过滤、选中与完成状态
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local U = ns.Util
local D = ns.Data

local Store = {}
ns.Store = Store

Store.db = nil
Store.charDB = nil
Store.characterKey = ""
Store.stateResolver = nil
Store.builtinProvider = nil
Store.builtinByIdProvider = nil
Store.builtinMapProvider = nil
Store.now = function() return 0 end

local function ensureTable(value)
  if type(value) ~= "table" then return {} end
  return value
end

function Store:Init(db, charDB, characterKey, nowFn)
  self.db = ensureTable(db)
  self.db.userEntries = ensureTable(self.db.userEntries)
  self.charDB = ensureTable(charDB)
  self.charDB.completed = ensureTable(self.charDB.completed)
  self.characterKey = tostring(characterKey or "")
  if self.characterKey == "" then self.characterKey = "Player" end
  self.now = type(nowFn) == "function" and nowFn or function() return 0 end
  self.stateResolver = nil
  return self
end

function Store:SetBuiltinProvider(provider, byIDProvider)
  self.builtinProvider = type(provider) == "function" and provider or nil
  self.builtinByIdProvider = type(byIDProvider) == "function" and byIDProvider or nil
end

function Store:SetBuiltinMapProvider(provider)
  self.builtinMapProvider = type(provider) == "function" and provider or nil
end

function Store:SetStateResolver(resolver)
  self.stateResolver = type(resolver) == "function" and resolver or nil
end

function Store:GetCurrentCharacter()
  return self.characterKey
end

function Store:GetEntry(entryID)
  if type(entryID) ~= "string" or entryID == "" then return nil end
  if self.db and self.db.userEntries then
    local entry = self.db.userEntries[entryID]
    if entry then return entry end
  end
  if self.builtinByIdProvider then
    local ok, entry = pcall(self.builtinByIdProvider, entryID)
    if ok and type(entry) == "table" then return entry end
  elseif self.builtinProvider then
    local ok, builtins = pcall(self.builtinProvider)
    if ok and type(builtins) == "table" then
      for index = 1, #builtins do
        local entry = builtins[index]
        if type(entry) == "table" and entry.id == entryID then return entry end
      end
    end
  end
  return nil
end

local function copyFields(target, source)
  for key, value in pairs(source) do
    target[key] = value
  end
end

function Store:AddUserEntry(input)
  if type(input) ~= "table" then return nil, "参数不是表" end
  if not self.db or not self.db.userEntries then return nil, "Store 未初始化" end

  local now = 0
  local ok, current = pcall(self.now)
  if ok and type(current) == "number" then now = current end

  local sequence = 1
  local entryID
  repeat
    entryID = U.MakeUserID(self.characterKey, now, sequence)
    sequence = sequence + 1
  until not self.db.userEntries[entryID]

  local entry = {}
  copyFields(entry, input)
  entry.id = entryID
  entry.source = "user"
  entry.character = self.characterKey
  entry.mapID = tonumber(input.mapID)
  entry.x = tonumber(input.x)
  entry.y = tonumber(input.y)
  entry.label = U.Trim(input.label or "")
  entry.mapName = input.mapName or ("地图 " .. tostring(input.mapID or "?"))
  entry.confidence = input.confidence or "exact"
  entry.kind = input.kind or "user"
  entry.created = now
  entry.updated = now

  local valid, err = D:Validate(entry)
  if not valid then return nil, err end

  self.db.userEntries[entryID] = entry
  return entry
end

function Store:GetEntries(options)
  local opts = ensureTable(options)
  local out = {}
  if not self.db or not self.db.userEntries then return out end
  for _, entry in pairs(self.db.userEntries) do
    local matchCharacter = opts.allCharacters or entry.character == self.characterKey
    local matchMap = not opts.mapID or entry.mapID == opts.mapID
    if matchCharacter and matchMap then
      out[#out + 1] = entry
    end
  end
  U.SortEntries(out)
  return out
end

-- 用户记录 + 内置记录，供列表/地图 Pin 使用。
function Store:GetAllEntries(options)
  local opts = ensureTable(options)
  local out = {}
  if self.db and self.db.userEntries then
    for _, entry in pairs(self.db.userEntries) do
      local matchCharacter = opts.allCharacters or entry.character == self.characterKey
      local matchMap = not opts.mapID or entry.mapID == opts.mapID
      if matchCharacter and matchMap then
        out[#out + 1] = entry
      end
    end
  end
  local builtinHandled = false
  if opts.mapID and self.builtinMapProvider then
    local ok, builtins = pcall(self.builtinMapProvider, opts.mapID)
    if ok and type(builtins) == "table" then
      for index = 1, #builtins do
        local entry = builtins[index]
        if type(entry) == "table" and (not opts.mapID or tonumber(entry.mapID) == opts.mapID) then
          out[#out + 1] = entry
        end
      end
      builtinHandled = true
    end
  end
  if not builtinHandled and self.builtinProvider then
    local ok, builtins = pcall(self.builtinProvider)
    if ok and type(builtins) == "table" then
      for index = 1, #builtins do
        local entry = builtins[index]
        if type(entry) == "table" and (not opts.mapID or tonumber(entry.mapID) == opts.mapID) then
          out[#out + 1] = entry
        end
      end
    end
  end
  U.SortEntries(out)
  return out
end

function Store:Select(entryID)
  local entry = self:GetEntry(entryID)
  if not entry then return nil end
  if entry.source == "user" and entry.character ~= self.characterKey then
    return nil
  end
  self.charDB.selected = entry.id
  return entry
end

function Store:GetSelected()
  if not self.charDB or not self.charDB.selected then return nil end
  return self:GetEntry(self.charDB.selected)
end

function Store:ClearSelection()
  self.charDB.selected = nil
end

function Store:SetManualDone(entryID, done)
  if type(entryID) ~= "string" or entryID == "" then return false end
  if not self.charDB or not self.charDB.completed then return false end
  if done then
    self.charDB.completed[entryID] = true
  else
    self.charDB.completed[entryID] = nil
  end
  return true
end

function Store:GetState(entry)
  if type(entry) ~= "table" then return "unknown" end
  if self.charDB and self.charDB.completed and self.charDB.completed[entry.id] then
    return "done"
  end
  if self.stateResolver then
    local ok, state = pcall(self.stateResolver, entry)
    if ok and type(state) == "string" and state ~= "" then
      return state
    end
  end
  return "unknown"
end

function Store:IsDone(entry)
  return self:GetState(entry) == "done"
end

function Store:DeleteEntry(entryID)
  if type(entryID) ~= "string" or entryID == "" then return false end
  if not self.db or not self.db.userEntries then return false end
  local entry = self.db.userEntries[entryID]
  if not entry then return false end
  if entry.source == "user" and entry.character ~= self.characterKey then
    return false
  end
  self.db.userEntries[entryID] = nil
  if self.charDB and self.charDB.selected == entryID then
    self.charDB.selected = nil
  end
  if self.charDB and self.charDB.completed then
    self.charDB.completed[entryID] = nil
  end
  return true
end

return Store
