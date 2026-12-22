-- TaskTrackingSort: 任务数据层（等级/颜色/地图归属/标题），带代际缓存与自校验
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local QuestData = {}
ns.QuestData = QuestData

local UNKNOWN = {} -- zoneCache 的三态哨兵：未知

local function call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a = pcall(fn, ...)
  if ok then return a end
  return nil
end

local function isLocalMapType(mapInfo)
  if type(mapInfo) ~= "table" then return true end
  local mt = tonumber(mapInfo.mapType)
  if not mt then return true end
  if type(Enum) == "table" and type(Enum.UIMapType) == "table" then
    local T = Enum.UIMapType
    if (T.Cosmic and mt == T.Cosmic) or (T.World and mt == T.World) or (T.Continent and mt == T.Continent) then
      return false
    end
    return true
  end
  -- 无 Enum 时的近似判断：UIMapType 中 0=Cosmic, 1=World, 2=Continent, 3=Zone 起为局部地图
  if mt < 3 then return false end
  return true
end

-- 地图层级匹配：仅在局部地图（Zone/Dungeon/Micro 等）内向上下探索，禁止扩散到 Continent/World。
-- 例：玩家在洞穴/子区域，任务属于父区域；或玩家在区域图，任务目标在子地图。
local MAX_MAP_HOPS = 8
local function isWithinMapHierarchy(qd, ancestorID, descendantID, ctx)
  if type(ancestorID) ~= "number" or type(descendantID) ~= "number" then return false end
  if ancestorID <= 0 or descendantID <= 0 then return false end

  local cursor = descendantID
  local hops = 0
  while type(cursor) == "number" and cursor > 0 and hops <= MAX_MAP_HOPS do
    if cursor == ancestorID then return true end

    local info = qd:GetMapInfoCached(cursor, ctx)
    if type(info) ~= "table" or not isLocalMapType(info) then return false end

    local parent = tonumber(info.parentMapID)
    if not parent or parent <= 0 or parent == cursor then return false end
    cursor = parent
    hops = hops + 1
  end
  return false
end

function QuestData:GetPlayerLevel()
  local level = call(UnitEffectiveLevel, "player")
  if type(level) ~= "number" then level = call(UnitLevel, "player") end
  if type(level) ~= "number" or level <= 0 then level = 0 end
  return level
end

function QuestData:GetCurrentMapID()
  local mapID = call(C_Map and C_Map.GetBestMapForUnit, "player")
  if type(mapID) ~= "number" or mapID <= 0 then return nil end
  return mapID
end

function QuestData:GetTrivialRange()
  local range = call(UnitQuestTrivialLevelRange, "player")
  if type(range) ~= "number" then range = call(UnitQuestTrivialLevelRange) end
  if type(range) ~= "number" then range = 5 end
  return range
end

function QuestData:MarkStale()
  self.stale = true
end

-- 选中/超级追踪任务 ID：只读 C_SuperTrack.GetSuperTrackedQuestID（缺失/异常/<=0 回退 nil）。
function QuestData:GetSuperTrackedQuestID()
  local cst = C_SuperTrack
  if type(cst) ~= "table" or type(cst.GetSuperTrackedQuestID) ~= "function" then return nil end
  local id = call(cst.GetSuperTrackedQuestID)
  if type(id) ~= "number" or id <= 0 then return nil end
  return id
end

function QuestData:IsSuperTrackedQuest(questID)
  if type(questID) ~= "number" or questID <= 0 then return false end
  local tracked = self:GetSuperTrackedQuestID()
  return tracked ~= nil and tracked == questID
end

local function buildSignature(mapID, level, count, superID)
  return tostring(mapID or "nil") .. ":" .. tostring(level) .. ":" .. tostring(count) .. ":" .. tostring(superID or 0)
end

function QuestData:QuickSignature()
  local mapID = self:GetCurrentMapID()
  local level = self:GetPlayerLevel()
  local count = call(C_QuestLog and C_QuestLog.GetNumQuestLogEntries) or 0
  local superID = self:GetSuperTrackedQuestID() or 0
  return buildSignature(mapID, level, count, superID)
end

-- 周期检查专用：只比较 C_Map.GetBestMapForUnit，地图变化时使缓存失效。
-- 暂不可用（加载/传送中）返回 false，不把 nil 当作真实跨区，避免误抖动。
function QuestData:PollMapChange()
  local current = self:GetCurrentMapID()
  if type(current) ~= "number" then return false end

  local previous = self.lastPolledMapID
  if type(previous) ~= "number" then
    self.lastPolledMapID = current
    return false
  end
  if current == previous then return false end

  self.lastPolledMapID = current
  self:MarkStale()
  return true
end

function QuestData:BuildContext(mapID, level, count, sig)
  local caps = ns.Compat and ns.Compat:GetCaps() or {}
  local ctx = {
    sig = sig,
    generation = (self.ctx and self.ctx.generation or 0) + 1,
    mapID = (type(mapID) == "number") and mapID or nil,
    mapName = nil,
    mapType = nil,
    level = level,
    questCount = count,
    trivialRange = self:GetTrivialRange(),
    colorScheme = caps.colorScheme or "none",
    onMapSet = nil,
    onMapRawCount = 0,
    onMapCount = 0,
    hasOnMapSet = false,
    parentMapID = nil,
    parentMatchAllowed = false,
    zoneCapable = false,
    zoneSignals = "无",
    useLegacyOnMap = false,
    levelCache = {},
    colorCache = {},
    zoneCache = {},
    questMapCache = {},
    mapInfoCache = {},
  }

  local mapInfo = call(C_Map and C_Map.GetMapInfo, ctx.mapID)
  if type(mapInfo) == "table" then
    ctx.mapName = mapInfo.name
    ctx.mapType = mapInfo.mapType
    if type(mapInfo.parentMapID) == "number" and mapInfo.parentMapID ~= 0 then
      ctx.parentMapID = mapInfo.parentMapID
      local parentInfo = call(C_Map and C_Map.GetMapInfo, mapInfo.parentMapID)
      -- 仅允许"子区域 → 父区域（区域级）"的容差，不向大陆/世界扩散
      ctx.parentMatchAllowed = isLocalMapType(parentInfo)
    end
  end

  if ctx.mapID and type(C_QuestLog) == "table" and type(C_QuestLog.GetQuestsOnMap) == "function" then
    local list = call(C_QuestLog.GetQuestsOnMap, ctx.mapID)
    if type(list) == "table" then
      ctx.onMapRawCount = #list
      local set = {}
      local valid = 0
      for i = 1, #list do
        local entry = list[i]
        local qid
        if type(entry) == "table" then
          qid = entry.questID
          if type(qid) ~= "number" then qid = entry.questId end
        end
        if type(qid) == "number" and qid > 0 then
          set[qid] = true
          valid = valid + 1
        end
      end
      -- 空表/形态不符（无有效 questID）不构成“本图任务集合”，更不能作为“非本图”的否定证据。
      if valid > 0 then
        ctx.onMapSet = set
        ctx.onMapCount = valid
        ctx.hasOnMapSet = true
      end
    end
  end

  -- 旧 isOnMap 始终作为兜底信号，不再被“现代 API 存在”提前禁用。
  ctx.useLegacyOnMap = type(GetQuestLogTitle) == "function"

  local signals = {}
  if caps.questIsOnMap then signals[#signals + 1] = "IsOnMap" end
  if caps.getQuestLogInfo and caps.getLogIndexForQuestID then signals[#signals + 1] = "GetInfo" end
  if ctx.hasOnMapSet then signals[#signals + 1] = "Set" end
  if caps.getQuestUiMapID then signals[#signals + 1] = "UiMap" end
  if caps.taskQuestZoneID then signals[#signals + 1] = "Zone" end
  if ctx.useLegacyOnMap then signals[#signals + 1] = "Legacy" end
  ctx.zoneSignals = #signals > 0 and table.concat(signals, "/") or "无"

  ctx.zoneCapable = ctx.mapID ~= nil
    and (caps.questIsOnMap or (caps.getQuestLogInfo and caps.getLogIndexForQuestID)
      or ctx.hasOnMapSet or caps.getQuestUiMapID or caps.taskQuestZoneID or ctx.useLegacyOnMap)

  -- 事件驱动的重建也作为轮询基线，避免同一张地图被周期检查重复触发。
  if type(ctx.mapID) == "number" and ctx.mapID > 0 then
    self.lastPolledMapID = ctx.mapID
  end
  return ctx
end

function QuestData:EnsureFresh()
  if ns.Compat and not ns.Compat.caps then ns.Compat:Probe() end
  local mapID = self:GetCurrentMapID()
  local level = self:GetPlayerLevel()
  local count = call(C_QuestLog and C_QuestLog.GetNumQuestLogEntries) or 0
  local superID = self:GetSuperTrackedQuestID() or 0
  local sig = buildSignature(mapID, level, count, superID)
  local ctx = self.ctx
  if (not ctx) or self.stale or ctx.sig ~= sig then
    self.stale = false
    ctx = self:BuildContext(mapID, level, count, sig)
    self.ctx = ctx
  end
  return ctx
end

function QuestData:GetContext()
  return self:EnsureFresh()
end

function QuestData:GetMapInfoCached(mapID, ctx)
  if type(mapID) ~= "number" then return nil end
  ctx = ctx or self:EnsureFresh()
  if not ctx then return nil end
  local cached = ctx.mapInfoCache[mapID]
  if cached ~= nil then
    if cached == false then return nil end
    return cached
  end
  local info = call(C_Map and C_Map.GetMapInfo, mapID)
  if type(info) ~= "table" then
    ctx.mapInfoCache[mapID] = false
    return nil
  end
  ctx.mapInfoCache[mapID] = info
  return info
end

function QuestData:GetQuestMapID(questID, ctx)
  if type(questID) ~= "number" then return nil end
  ctx = ctx or self:EnsureFresh()
  if not ctx then return nil end
  local cached = ctx.questMapCache[questID]
  if cached ~= nil then
    if cached == false then return nil end
    return cached
  end
  local qMap = call(GetQuestUiMapID, questID)
  if type(qMap) ~= "number" then
    ctx.questMapCache[questID] = false
    return nil
  end
  ctx.questMapCache[questID] = qMap
  return qMap
end

-- 任务地图 vs 当前地图：true=当前（含局部层级容差）/ false=确认外图 / nil=无法判定或非局部地图。
function QuestData:CompareQuestMap(qMap, ctx)
  if type(qMap) ~= "number" or qMap <= 0 then return nil end
  if type(ctx.mapID) ~= "number" or ctx.mapID <= 0 then return nil end
  if qMap == ctx.mapID then return true end

  local qInfo = self:GetMapInfoCached(qMap, ctx)
  local pInfo = self:GetMapInfoCached(ctx.mapID, ctx)
  if type(qInfo) ~= "table" or type(pInfo) ~= "table" then return nil end

  -- 只对局部地图做层级比较；Continent/World/Cosmic 级不参与，避免“整块大陆都算本地”。
  if not isLocalMapType(qInfo) or not isLocalMapType(pInfo) then return nil end

  -- 任务图在当前图的子树（任务目标在子区域），或当前图在任务图的子树（玩家在洞穴/子区域）。
  if isWithinMapHierarchy(self, ctx.mapID, qMap, ctx) then return true end
  if isWithinMapHierarchy(self, qMap, ctx.mapID, ctx) then return true end

  -- 两边都可解析为互不相关的局部地图：可靠地判定为外图。
  return false
end

-- 16001 二进制已确认存在 C_QuestLog.IsOnMap(questID) -> onMap, hasLocalPOI。
function QuestData:DirectIsOnMap(questID)
  local cq = C_QuestLog
  if type(cq) ~= "table" or type(cq.IsOnMap) ~= "function" then return nil end
  local ok, onMap = pcall(cq.IsOnMap, questID)
  if ok and type(onMap) == "boolean" then return onMap end
  return nil
end

-- 兼容路径：C_QuestLog.GetInfo(logIndex).isOnMap。QuestInfo 中 isOnMap 为 bool。
function QuestData:GetInfoIsOnMap(questID)
  local cq = C_QuestLog
  if type(cq) ~= "table" then return nil end
  if type(cq.GetLogIndexForQuestID) ~= "function" or type(cq.GetInfo) ~= "function" then return nil end

  local idx = call(cq.GetLogIndexForQuestID, questID)
  if type(idx) ~= "number" or idx <= 0 then return nil end

  local info = call(cq.GetInfo, idx)
  if type(info) ~= "table" then return nil end
  if type(info.questID) == "number" and info.questID ~= questID then return nil end
  if type(info.isOnMap) ~= "boolean" then return nil end
  return info.isOnMap
end

function QuestData:LegacyIsOnMap(questID)
  if type(GetQuestLogTitle) ~= "function" then return nil end
  local count = call(C_QuestLog and C_QuestLog.GetNumQuestLogEntries) or 0
  if count <= 0 then return nil end
  for i = 1, count do
    local packed = { pcall(GetQuestLogTitle, i) }
    if packed[1] then
      local qid = tonumber(packed[9]) -- GetQuestLogTitle 第 8 个返回值（packed 第 9 项）
      if qid == questID and type(packed[12]) == "boolean" then
        return packed[12] -- 第 11 个返回值 isOnMap（packed 第 12 项）
      end
    end
  end
  return nil
end

-- 返回 true（当前地图）/ false（确认外图）/ nil（无法判定）。
-- 关键原则：只有“确认”信号才产生 false；“不在 GetQuestsOnMap 集合中”不是否定证据。
function QuestData:IsCurrentMap(questID, ctx)
  if type(questID) ~= "number" then return nil end
  ctx = ctx or self:EnsureFresh()
  if not ctx or not ctx.zoneCapable then return nil end

  local cached = ctx.zoneCache[questID]
  if cached ~= nil then
    if cached == UNKNOWN then return nil end
    return cached
  end

  local result = nil

  -- 1) 客户端权威布尔：C_QuestLog.IsOnMap(questID)
  result = self:DirectIsOnMap(questID)

  -- 2) QuestInfo.isOnMap（C_QuestLog.GetInfo）
  if result == nil then
    result = self:GetInfoIsOnMap(questID)
  end

  -- 3) 旧版 isOnMap（始终作为独立兜底，不因现代 API 存在而禁用）
  if result == nil and ctx.useLegacyOnMap then
    result = self:LegacyIsOnMap(questID)
  end

  -- 4) GetQuestUiMapID：精确匹配 + 多级局部父子容差，可给出可靠的“外图”否定
  if result == nil then
    local qMap = self:GetQuestMapID(questID, ctx)
    if type(qMap) == "number" then
      result = self:CompareQuestMap(qMap, ctx)
    end
  end

  -- 5) C_TaskQuest.GetQuestZoneID（世界任务补充；MayReturnNothing，值为 nil 时跳过）
  if result == nil and type(C_TaskQuest) == "table" and type(C_TaskQuest.GetQuestZoneID) == "function" then
    local zoneID = call(C_TaskQuest.GetQuestZoneID, questID)
    if type(zoneID) == "number" then
      result = self:CompareQuestMap(zoneID, ctx)
    end
  end

  -- 6) GetQuestsOnMap 只作正向补充：在集合中 → 当前地图；缺席不判负。
  if result == nil and ctx.onMapSet and ctx.onMapSet[questID] then
    result = true
  end

  if result == nil then
    ctx.zoneCache[questID] = UNKNOWN
    return nil
  end
  ctx.zoneCache[questID] = result
  return result
end

function QuestData:GetDifficultyLevel(questID, ctx)
  if type(questID) ~= "number" then return nil end
  ctx = ctx or self:EnsureFresh()
  if not ctx then return nil end

  local cached = ctx.levelCache[questID]
  if cached ~= nil then
    if cached == false then return nil end
    return cached
  end

  local level = call(C_QuestLog and C_QuestLog.GetQuestDifficultyLevel, questID)
  if type(level) ~= "number" or level <= 0 then
    local link = call(GetQuestLink, questID)
    if type(link) == "string" then
      local lv = tonumber(string.match(link, "|Hquest:%d+:(%d+)"))
      if lv and lv > 0 then level = lv end
    end
  end

  if type(level) ~= "number" or level <= 0 then
    ctx.levelCache[questID] = false
    return nil
  end
  ctx.levelCache[questID] = level
  return level
end

local function classifyColorTable(color, scheme)
  local qdc = QuestDifficultyColors
  if type(qdc) ~= "table" or type(color) ~= "table" then return nil end

  local function same(key)
    local v = qdc[key]
    return type(v) == "table" and v == color
  end

  if scheme == "legacy" then
    if same("easy") then return ns.SortEngine.GREEN end
    if same("standard") then return ns.SortEngine.YELLOW end
    if same("difficult") then return ns.SortEngine.ORANGE end
    if same("hard") then return ns.SortEngine.RED end
  else
    -- 现代血统（含 mixed/unknown 的优先尝试）
    if same("standard") then return ns.SortEngine.GREEN end
    if same("difficult") then return ns.SortEngine.YELLOW end
    if same("verydifficult") then return ns.SortEngine.ORANGE end
    if same("impossible") then return ns.SortEngine.RED end
  end

  if same("trivial") then return ns.SortEngine.GREY end
  if same("disabled") then return ns.SortEngine.DISABLED end
  return nil
end

local function classifyByRGB(r, g, b)
  if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then return nil end
  local maxc = math.max(r, g, b)
  local minc = math.min(r, g, b)
  if (maxc - minc) < 0.06 then return ns.SortEngine.GREY end
  if g >= r and g >= b then return ns.SortEngine.GREEN end
  if r >= 0.75 and g >= 0.65 and b < 0.35 then return ns.SortEngine.YELLOW end
  if r >= 0.75 and b <= 0.45 then
    if g >= 0.35 then return ns.SortEngine.ORANGE end
    return ns.SortEngine.RED
  end
  return nil
end

local function computeFormulaRank(level, ctx)
  local engine = ns.SortEngine
  local playerLevel = ctx.level or 0
  if type(level) ~= "number" or level <= 0 or playerLevel <= 0 then return engine.UNKNOWN end

  if ctx.colorScheme == "legacy" then
    local diff = playerLevel - level
    if diff >= 5 then return engine.GREY end
    if diff >= 2 then return engine.GREEN end
    if diff >= -2 then return engine.YELLOW end
    if diff >= -4 then return engine.ORANGE end
    return engine.RED
  end

  local diff = level - playerLevel
  if diff >= 5 then return engine.RED end
  if diff >= 3 then return engine.ORANGE end
  if diff >= -4 then return engine.YELLOW end
  if -diff <= (ctx.trivialRange or 5) then return engine.GREEN end
  return engine.GREY
end

function QuestData:ComputeColorRank(questID, ctx)
  local engine = ns.SortEngine
  local level = self:GetDifficultyLevel(questID, ctx)

  -- 难度等级缺失：归入"未知"颜色档（排在红之后、disabled 之前），不用玩家等级臆测颜色
  if type(level) ~= "number" or level <= 0 then
    return engine.UNKNOWN
  end

  local colorObj, r, g, b
  if type(GetQuestDifficultyColor) == "function" and type(level) == "number" and level > 0 then
    local ok, c1, c2, c3 = pcall(GetQuestDifficultyColor, level)
    if ok then
      if type(c1) == "table" and type(c1.r) == "number" then
        colorObj, r, g, b = c1, c1.r, c1.g, c1.b
      elseif type(c1) == "number" and type(c2) == "number" then
        r, g, b = c1, c2, c3 or 0
      end
    end
  end

  if colorObj or (r and g and b) then
    local rank = colorObj and classifyColorTable(colorObj, ctx.colorScheme) or nil
    if not rank then rank = classifyByRGB(r, g, b) end
    if rank then return rank end
  end

  return computeFormulaRank(level, ctx)
end

function QuestData:GetColorRank(questID, ctx)
  if type(questID) ~= "number" then return ns.SortEngine.UNKNOWN end
  ctx = ctx or self:EnsureFresh()
  if not ctx then return ns.SortEngine.UNKNOWN end

  local cached = ctx.colorCache[questID]
  if cached ~= nil then return cached end

  local rank = self:ComputeColorRank(questID, ctx)
  ctx.colorCache[questID] = rank
  return rank
end

function QuestData:BuildKey(questID)
  local engine = ns.SortEngine
  if type(engine) ~= "table" then return nil end
  if type(questID) ~= "number" then return nil end
  local selected = self:IsSuperTrackedQuest(questID)

  local ctx = self:EnsureFresh()
  if not ctx then
    return engine.MakeKey(1, engine.UNKNOWN, nil, questID, nil, selected)
  end

  local color = self:GetColorRank(questID, ctx)
  local level = self:GetDifficultyLevel(questID, ctx)

  -- zone: 0=确认本图；1=未判定（排在本图之后、确认外图之前）；2=确认外图。
  -- 未判定不再与“确认外图”合并，避免地图信号失败时整表退化为纯颜色排序。
  local zone = 1
  local current = self:IsCurrentMap(questID, ctx)
  if current == true then
    zone = 0
  elseif current == false then
    zone = 2
  end

  return engine.MakeKey(zone, color, level, questID, nil, selected)
end

function QuestData:GetTitle(questID)
  if type(questID) ~= "number" then return nil end
  local title = call(C_QuestLog and C_QuestLog.GetTitleForQuestID, questID)
  if type(title) == "string" then return title end
  return nil
end

function QuestData:PrintReport()
  local ctx = self:EnsureFresh()
  local caps = ns.Compat and ns.Compat:GetCaps() or {}
  ns:Print("数据能力（只读）：")
  ns:Print(string.format("  IsOnMap=%s  GetInfo=%s  GetQuestsOnMap=%s  GetQuestUiMapID=%s  GetQuestDifficultyLevel=%s  GetQuestDifficultyColor=%s  QuestCache=%s",
    caps.questIsOnMap and "有" or "无",
    caps.getQuestLogInfo and "有" or "无",
    caps.getQuestsOnMap and "有" or "无",
    caps.getQuestUiMapID and "有" or "无",
    caps.getQuestDifficultyLevel and "有" or "无",
    caps.getQuestDifficultyColor and "有" or "无",
    caps.questCache and "有" or "无"))
  if ctx then
    ns:Print(string.format("  当前地图：%s (%s)，玩家等级 %s，任务日志条目 %s",
      tostring(ctx.mapID or "?"), tostring(ctx.mapName or "?"), tostring(ctx.level), tostring(ctx.questCount)))
    ns:Print(string.format("  地图判定：%s；信号=%s；GetQuestsOnMap 原始=%s 有效=%s；颜色血统=%s；trivialRange=%s",
      ctx.zoneCapable and "可用" or "降级（仅颜色排序）",
      tostring(ctx.zoneSignals or "?"),
      tostring(ctx.onMapRawCount or 0),
      ctx.hasOnMapSet and (tostring(ctx.onMapCount) .. " 条") or "0 条",
      tostring(ctx.colorScheme or "?"), tostring(ctx.trivialRange)))
  else
    ns:Print("  上下文不可用（无法读取地图/任务数据）")
  end
  ns:Print("  选中（超级追踪）任务：" .. tostring(self:GetSuperTrackedQuestID() or "无"))
end

return QuestData
