-- TaskTrackingSort: 默认追踪器接入（A2 布局后视觉重排，唯一通道）
-- 安全约束（0.1.6）：
--   1. 不覆盖/改写任何暴雪函数、模块字段与全局变量，也不安装任何 hooksecurefunc；
--   2. 插件代码绝不进入 Blizzard 的 Update / LayoutContents / EditMode secureexecuterange 调用栈
--      （实机 0.1.4 升级后 taint 证明连 hook 回调里的 C_Timer.After 调度也不可在安全链路内执行）；
--   3. 绝不调用 module:MarkDirty / module:Update 或写 module/block 字段（0.1.5 残留 MarkDirty 会
--      污染 Blizzard 的 dirtyCallback，随后 Update → ShouldShowMawBuffs 访问 secret aura 报错）；
--   4. 仅通过插件自己的 C_Timer 低频定时器/事件去抖在普通上下文调度视觉重排与视觉恢复原生顺序；
--   5. 编辑模式期间完全跳过重排/刷新/轮询/恢复，退出后由插件自身定时器恢复；
--   6. 不读写受保护或 secret 值（不访问 aura 等）。
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local Adapter = {}
ns.Adapter = Adapter

Adapter.channel = "none" -- none | A2
Adapter.installed = false
Adapter.module = nil
Adapter.a2Retry = false
Adapter.a2Module = nil
Adapter.autoDisabled = false
Adapter.a2Errors = 0
Adapter.pending = false
Adapter.lastPulseSig = nil
Adapter.lastDebugMsg = nil
Adapter.lastError = nil
Adapter.warnedNoChannel = false
Adapter.stats = { a2Calls = 0, reorders = 0, errors = 0 }
Adapter.zonePollStarted = false
Adapter.zonePollMode = nil -- timer | update
Adapter.zonePollInterval = 1.5
Adapter.restoreNativeOnExit = false
Adapter.restoreRetry = false
Adapter.visualWatchStarted = false
Adapter.visualWatchMode = nil -- timer
Adapter.visualWatchInterval = 0.5
Adapter.editModeWasActive = false

local function safeCall(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a = pcall(fn, ...)
  if ok then return a end
  return nil
end

local function noteError(err)
  Adapter.lastError = tostring(err)
  Adapter.stats.errors = Adapter.stats.errors + 1
end

local function objectInEditMode(obj)
  if type(obj) ~= "table" then return false end
  if type(obj.IsEditModeActive) == "function" then
    local ok, active = pcall(obj.IsEditModeActive, obj)
    if ok and active then return true end
  end
  if type(obj.IsInEditMode) == "function" then
    local ok, active = pcall(obj.IsInEditMode, obj)
    if ok and active then return true end
  end
  return obj.isInEditMode == true or obj.editModeActive == true
end

-- 只读检测编辑模式（不访问任何受保护/secret 数据）。
local function isEditModeActive()
  if objectInEditMode(_G.EditModeManagerFrame) then return true end
  if objectInEditMode(_G.ObjectiveTrackerFrame) then return true end
  if type(C_EditMode) == "table" and type(C_EditMode.IsInEditMode) == "function" then
    local ok, active = pcall(C_EditMode.IsInEditMode)
    if ok and active then return true end
  end
  return false
end

----------------------------------------------------------------
-- 模块发现（只读）
----------------------------------------------------------------

local function looksLikeQuestModule(m)
  if type(m) ~= "table" then return false end
  if type(m.BuildQuestWatchInfos) == "function" then return true end
  if type(m.LayoutBlock) == "function" or type(m.AnchorBlock) == "function" then return true end
  return false
end

function Adapter:FindModule()
  local named = _G.QuestObjectiveTracker
  if looksLikeQuestModule(named) then return named, "global" end

  local frame = _G.ObjectiveTrackerFrame
  if type(frame) == "table" then
    local direct = rawget(frame, "QuestObjectiveTracker")
    if looksLikeQuestModule(direct) then return direct, "frame-field" end

    local okChildren, children = pcall(function() return { frame:GetChildren() } end)
    if okChildren and type(children) == "table" then
      for i = 1, #children do
        local child = children[i]
        if type(child) == "table" then
          local okTag, tag = pcall(child.GetTag, child)
          if okTag and tag == "quest" and looksLikeQuestModule(child) then
            return child, "child-tag"
          end
        end
      end
    end
  end

  local manager = _G.ObjectiveTrackerManager
  if type(manager) == "table" and type(manager.orderedModules) == "table" then
    local modules = manager.orderedModules
    for i = 1, #modules do
      local cand = modules[i]
      if looksLikeQuestModule(cand) then return cand, "manager" end
    end
  end

  return nil, nil
end

----------------------------------------------------------------
-- 任务优先级与调试
----------------------------------------------------------------

function Adapter:GetQuestObjectPriority(quest)
  if type(quest) ~= "table" then return nil end
  local calling = false
  if type(quest.IsCalling) == "function" then
    local ok, v = pcall(quest.IsCalling, quest)
    calling = (ok and v) and true or false
  end
  if calling then return 0 end
  if quest.overridesSortOrder then return 1 end
  return 2
end

function Adapter:GetQuestObjectPriorityByID(questID)
  if type(questID) ~= "number" then return nil end
  if type(QuestCache) ~= "table" or type(QuestCache.Get) ~= "function" then return nil end
  local ok, quest = pcall(QuestCache.Get, QuestCache, questID)
  if not ok or type(quest) ~= "table" then return nil end
  return self:GetQuestObjectPriority(quest)
end

function Adapter:DebugSorted(items)
  if not (ns.db and ns.db.debug) then return end
  local parts = {}
  local maxShow = math.min(#items, 8)
  for i = 1, maxShow do
    local item = items[i]
    local qid = item.questID or 0
    local key = item.key
    local title = (ns.QuestData and ns.QuestData:GetTitle(qid)) or ("q" .. tostring(qid))
    parts[#parts + 1] = string.format("%s(z%s,c%s,l%s%s)", title, tostring(key.zone), tostring(key.color), tostring(key.level), key.selected and ",sel" or "")
  end
  local msg = table.concat(parts, " → ")
  if msg ~= self.lastDebugMsg then
    self.lastDebugMsg = msg
    ns:Debug("排序：" .. msg)
  end
end

----------------------------------------------------------------
-- 依赖检测与安全锚点
----------------------------------------------------------------

-- 依赖检测：frame 是否直接/间接锚定到 ancestor（避免重锚形成依赖环）
function Adapter:IsFrameDependent(frame, ancestor)
  if type(frame) ~= "table" or type(ancestor) ~= "table" then return false end
  if frame == ancestor then return true end

  local seen = {}
  local function walk(f, depth)
    if type(f) ~= "table" then return false end
    if f == ancestor then return true end
    if depth > 64 or seen[f] then return false end
    seen[f] = true
    if type(f.GetNumPoints) == "function" and type(f.GetPoint) == "function" then
      local ok, n = pcall(f.GetNumPoints, f)
      n = tonumber(n) or 0
      if ok then
        for i = 1, n do
          local okPoint, _, relativeTo = pcall(f.GetPoint, f, i)
          if okPoint and relativeTo ~= nil then
            if relativeTo == ancestor then return true end
            if walk(relativeTo, depth + 1) then return true end
          end
        end
      end
    end
    return false
  end

  return walk(frame, 0)
end

function Adapter:WouldCreateAnchorCycle(block, anchor)
  if type(block) ~= "table" or type(anchor) ~= "table" then return false end
  if block == anchor then return true end
  return self:IsFrameDependent(anchor, block)
end

local function getFramePoint(frame, pointName)
  if type(frame) ~= "table" then return nil end
  if type(frame.GetNumPoints) ~= "function" or type(frame.GetPoint) ~= "function" then return nil end
  local ok, n = pcall(frame.GetNumPoints, frame)
  n = tonumber(n) or 0
  if not ok then return nil end
  for i = 1, n do
    local okPoint, p, rel, relP, x, y = pcall(frame.GetPoint, frame, i)
    if okPoint and p == pointName then
      return rel, relP, x, y
    end
  end
  return nil
end

-- 检查当前视觉锚点（仅 TOP 点）是否已经满足期望顺序；满足时跳过 ClearAllPoints/SetPoint，
-- 避免重复回调/重复调用造成无谓的锚点抖动与重排计数增长。
function Adapter:HasDesiredAnchors(module, blocks)
  if type(module) ~= "table" or type(blocks) ~= "table" or #blocks < 1 then return false end
  local contentsFrame = module.ContentsFrame
  if type(contentsFrame) ~= "table" then return false end
  local fromHeaderOffsetY = tonumber(module.fromHeaderOffsetY) or -10
  local fromBlockOffsetY = tonumber(module.fromBlockOffsetY) or -10

  for i = 1, #blocks do
    local blk = blocks[i]
    if type(blk) ~= "table" then return false end
    local anchor = (i == 1) and contentsFrame or blocks[i - 1]
    local expectedRelP = (i == 1) and "TOP" or "BOTTOM"
    local expectedY = (i == 1) and fromHeaderOffsetY or fromBlockOffsetY
    local rel, relP, x, y = getFramePoint(blk, "TOP")
    if rel ~= anchor or relP ~= expectedRelP then return false end
    if (tonumber(x) or 0) ~= 0 or tonumber(y) ~= expectedY then return false end
  end
  return true
end

function Adapter:AnchorBlockSafely(module, block, anchor, relativePoint, offsetY)
  if type(block) ~= "table" or type(block.SetPoint) ~= "function" then
    self.lastError = "块缺少 SetPoint，无法重锚"
    return false
  end
  local blockOffsetX = tonumber(module.blockOffsetX) or 20
  local leftX = tonumber(block.offsetX) or blockOffsetX

  local ok, err = pcall(block.SetPoint, block, "TOP", anchor, relativePoint, 0, offsetY)
  if not ok then
    self.lastError = tostring(err)
    return false
  end
  ok, err = pcall(block.SetPoint, block, "LEFT", leftX, 0)
  if not ok then
    self.lastError = tostring(err)
    return false
  end
  if not block.fixedWidth then
    ok, err = pcall(block.SetPoint, block, "RIGHT")
    if not ok then
      self.lastError = tostring(err)
      return false
    end
  end
  return true
end

function Adapter:RunReorderGuarded(module)
  if isEditModeActive() then return false end
  local ok, err = pcall(Adapter.ReorderBlocks, Adapter, module)
  if ok then
    self.a2Errors = 0
    return true
  end
  noteError(err)
  self.a2Errors = self.a2Errors + 1
  if self.a2Errors >= 3 and not self.autoDisabled then
    self.autoDisabled = true
    self.channel = "none"
    self.installed = false
    ns:Print("A2 通道连续异常，已静默停用排序（原生追踪不受影响）")
  end
  return false
end

function Adapter:ScheduleReorderRetry(module, delay)
  if isEditModeActive() then return false end
  if self.a2Retry then return false end
  if type(module) ~= "table" then return false end
  if self.channel ~= "A2" or self.autoDisabled or not (ns.db and ns.db.enabled) then
    return false
  end
  delay = tonumber(delay)
  if not delay or delay < 0 then delay = 0.2 end
  if type(C_Timer) ~= "table" or type(C_Timer.After) ~= "function" then
    return false
  end

  self.a2Retry = true
  local function retry()
    self.a2Retry = false
    if isEditModeActive() then return end
    if self.channel ~= "A2" or self.autoDisabled then return end
    if not (ns.db and ns.db.enabled) then return end
    if module ~= self.module then return end
    Adapter:RunReorderGuarded(module)
  end

  local ok = pcall(C_Timer.After, delay, retry)
  if not ok then
    self.a2Retry = false
    return false
  end
  return true
end

----------------------------------------------------------------
-- A2：布局后视觉重锚（不改块链、不改模块字段）
----------------------------------------------------------------

-- 只在下一帧执行；只读取原生 firstBlock/nextBlock 链，仅调整视觉锚点。
function Adapter:ReorderBlocks(module)
  if isEditModeActive() then return false end
  if type(module) ~= "table" or self.channel ~= "A2" then return false end
  if self.autoDisabled or not (ns.db and ns.db.enabled) then return false end
  self.stats.a2Calls = self.stats.a2Calls + 1

  local blocks = {}
  local seen = {}
  local cursor = module.firstBlock
  while type(cursor) == "table" do
    if seen[cursor] or #blocks >= 200 then
      return false
    end
    seen[cursor] = true
    blocks[#blocks + 1] = cursor
    cursor = cursor.nextBlock
  end
  if #blocks < 2 then return false end

  local sliding = false
  if type(module.IsSliding) == "function" then
    local ok, v = pcall(module.IsSliding, module)
    sliding = (ok and v) and true or false
  end
  if not sliding then
    sliding = module.sliding == true or module.isSliding == true
  end
  if not sliding then
    for i = 1, #blocks do
      local blk = blocks[i]
      local blockSliding = false
      if type(blk.IsSliding) == "function" then
        local ok, v = pcall(blk.IsSliding, blk)
        blockSliding = (ok and v) and true or false
      end
      if not blockSliding then
        blockSliding = blk.slideInfo ~= nil or blk.sliding == true or blk.isSliding == true
      end
      if blockSliding then
        sliding = true
        break
      end
    end
  end
  -- 滑动动画中不重锚，避免任务块抖动；结束后再重试。
  if sliding then
    self:ScheduleReorderRetry(module, 0.2)
    return false
  end

  -- cached 块布局期间不重锚（否则与 Blizzard 缓存顺序/CheckCachedBlocks 冲突）。
  -- 注意 cachedOrderList 在 RemoveBlockFromCache 后、下一次 BeginLayout 前可能残留旧表；
  -- 只有 numCachedBlocks>0 或列表中仍有 cached=true 的块时才视为缓存中。
  local hasActiveCache = (tonumber(module.numCachedBlocks) or 0) > 0
  if not hasActiveCache then
    local cacheOrder = module.cachedOrderList
    if type(cacheOrder) == "table" then
      for i = 1, #cacheOrder do
        local item = cacheOrder[i]
        if type(item) == "table" and item.cached then
          hasActiveCache = true
          break
        end
      end
    end
  end
  if hasActiveCache then
    self:ScheduleReorderRetry(module, 0.2)
    return false
  end

  local engine = ns.SortEngine
  local qd = ns.QuestData
  if type(engine) ~= "table" or type(qd) ~= "table" then return false end
  local respectPrio = ns.db and ns.db.respectBlizzardTopPriority

  local classified = {}
  local questItems = {}
  for i = 1, #blocks do
    local blk = blocks[i]
    local qid = tonumber(blk.id)
    local key
    if qid then
      local ok, k = pcall(qd.BuildKey, qd, qid)
      if ok and type(k) == "table" then
        key = k
        if respectPrio then
          local prio = self:GetQuestObjectPriorityByID(qid)
          if prio then key.prio = prio end
        end
      end
    end
    if key then
      classified[i] = true
      questItems[#questItems + 1] = { block = blk, key = key, questID = qid, index = i }
    end
  end
  if #questItems < 2 then return false end

  table.sort(questItems, function(a, b)
    if engine.Compare(a.key, b.key) then return true end
    if engine.Compare(b.key, a.key) then return false end
    return a.index < b.index
  end)

  -- 非任务块（如 AutoQuestPopUp 字符串 id）固定在原槽位，任务块按排序结果填入其余槽位。
  local newOrder = {}
  local questCursor = 1
  for i = 1, #blocks do
    if classified[i] then
      newOrder[i] = questItems[questCursor].block
      questCursor = questCursor + 1
    else
      newOrder[i] = blocks[i]
    end
  end

  local changed = false
  for i = 1, #blocks do
    if newOrder[i] ~= blocks[i] then
      changed = true
      break
    end
  end
  if not changed then return true end

  local contentsFrame = module.ContentsFrame
  if type(contentsFrame) ~= "table" then
    self.lastError = "ContentsFrame 不可用，跳过重排"
    return false
  end
  for i = 1, #newOrder do
    local blk = newOrder[i]
    if type(blk) ~= "table" or type(blk.ClearAllPoints) ~= "function" or type(blk.SetPoint) ~= "function" then
      self.lastError = "块缺少 ClearAllPoints/SetPoint，跳过重排"
      return false
    end
  end

  -- 已处于期望视觉顺序时直接返回，避免重复 ClearAllPoints/SetPoint 与计数增长。
  if self:HasDesiredAnchors(module, newOrder) then
    return true
  end

  -- 先统一清理所有块锚点，消除旧依赖，再做环锚检测/重锚。
  for i = 1, #newOrder do
    local blk = newOrder[i]
    local ok, err = pcall(blk.ClearAllPoints, blk)
    if not ok then
      noteError(err)
      return false
    end
  end

  local fromHeaderOffsetY = tonumber(module.fromHeaderOffsetY) or -10
  local fromBlockOffsetY = tonumber(module.fromBlockOffsetY) or -10
  for i = 1, #newOrder do
    local blk = newOrder[i]
    local anchor, relativePoint, offsetY
    if i == 1 then
      anchor = contentsFrame
      relativePoint = "TOP"
      offsetY = fromHeaderOffsetY
    else
      anchor = newOrder[i - 1]
      relativePoint = "BOTTOM"
      offsetY = fromBlockOffsetY
    end
    if self:WouldCreateAnchorCycle(blk, anchor) then
      self.lastError = string.format("拒绝环锚：块 %s 锚到 %s 会形成依赖环",
        tostring(blk.id), tostring(type(anchor) == "table" and anchor.id or anchor))
      return false
    end
    local ok, err = self:AnchorBlockSafely(module, blk, anchor, relativePoint, offsetY)
    if not ok then
      noteError(err or self.lastError or "AnchorBlockSafely 失败")
      return false
    end
  end

  -- 仅视觉重锚：不写 blk.prevBlock/nextBlock，也不写 module.firstBlock/lastBlock。
  self.stats.reorders = self.stats.reorders + 1

  if ns.db and ns.db.debug then
    self:DebugSorted(questItems)
  end
  return true
end

-- 纯视觉恢复暴雪原生顺序（0.1.6）：
-- 只读取 module.firstBlock → nextBlock 链并按该链重新锚定各块的 TOP/LEFT/RIGHT，
-- 不调用 module:MarkDirty / module:Update，不写任何 module/block 字段，不增长 reorders。
-- 返回 true 表示已处于原生顺序或恢复完成；false 表示编辑模式/滑动/缓存/异常需后续重试。
function Adapter:RestoreNativeVisualOrder(module)
  if isEditModeActive() then
    self.restoreNativeOnExit = true
    return false
  end
  if type(module) ~= "table" then return false end
  if self.autoDisabled or not self.installed or self.channel ~= "A2" then return true end

  local blocks = {}
  local seen = {}
  local cursor = module.firstBlock
  while type(cursor) == "table" do
    if seen[cursor] or #blocks >= 200 then
      self.lastError = "原生块链损坏，跳过恢复原生顺序"
      return false
    end
    seen[cursor] = true
    blocks[#blocks + 1] = cursor
    cursor = cursor.nextBlock
  end
  if #blocks < 2 then return true end

  local sliding = false
  if type(module.IsSliding) == "function" then
    local okSlide, v = pcall(module.IsSliding, module)
    if okSlide and v then sliding = true end
  end
  if module.sliding or module.isSliding then sliding = true end
  if not sliding then
    for i = 1, #blocks do
      local blk = blocks[i]
      if type(blk) == "table" then
        if type(blk.IsSliding) == "function" then
          local okSlide, v = pcall(blk.IsSliding, blk)
          if okSlide and v then sliding = true; break end
        end
        if blk.slideInfo or blk.sliding or blk.isSliding then sliding = true; break end
      end
    end
  end
  if sliding then
    self:ScheduleRestoreRetry(0.2)
    return false
  end

  local hasActiveCache = (tonumber(module.numCachedBlocks) or 0) > 0
  if not hasActiveCache and type(module.cachedOrderList) == "table" then
    for i = 1, #module.cachedOrderList do
      local item = module.cachedOrderList[i]
      if type(item) == "table" and item.cached then hasActiveCache = true; break end
    end
  end
  if hasActiveCache then
    self:ScheduleRestoreRetry(0.2)
    return false
  end

  local contentsFrame = module.ContentsFrame
  if type(contentsFrame) ~= "table" then
    self.lastError = "ContentsFrame 不可用，跳过恢复原生顺序"
    return false
  end
  for i = 1, #blocks do
    local blk = blocks[i]
    if type(blk) ~= "table" or type(blk.ClearAllPoints) ~= "function" or type(blk.SetPoint) ~= "function" then
      self.lastError = "块缺少 ClearAllPoints/SetPoint，跳过恢复原生顺序"
      return false
    end
  end

  if self:HasDesiredAnchors(module, blocks) then
    return true
  end

  for i = 1, #blocks do
    local blk = blocks[i]
    local ok, err = pcall(blk.ClearAllPoints, blk)
    if not ok then
      noteError(err)
      return false
    end
  end

  local fromHeaderOffsetY = tonumber(module.fromHeaderOffsetY) or -10
  local fromBlockOffsetY = tonumber(module.fromBlockOffsetY) or -10
  for i = 1, #blocks do
    local blk = blocks[i]
    local anchor, relativePoint, offsetY
    if i == 1 then
      anchor = contentsFrame
      relativePoint = "TOP"
      offsetY = fromHeaderOffsetY
    else
      anchor = blocks[i - 1]
      relativePoint = "BOTTOM"
      offsetY = fromBlockOffsetY
    end
    if self:WouldCreateAnchorCycle(blk, anchor) then
      self.lastError = string.format("拒绝环锚：恢复原生顺序时块 %s 锚到 %s 会形成依赖环",
        tostring(blk.id), tostring(type(anchor) == "table" and anchor.id or anchor))
      return false
    end
    local ok, err = self:AnchorBlockSafely(module, blk, anchor, relativePoint, offsetY)
    if not ok then
      noteError(err or self.lastError or "AnchorBlockSafely 失败")
      return false
    end
  end
  return true
end

-- 恢复原生顺序遇到滑动/缓存时延迟重试（仅插件自身定时器，普通上下文）。
function Adapter:ScheduleRestoreRetry(delay)
  if isEditModeActive() then
    self.restoreNativeOnExit = true
    return false
  end
  if self.restoreRetry then return false end
  if ns.db and ns.db.enabled then return false end
  if self.channel ~= "A2" or self.autoDisabled or not self.installed then return false end
  delay = tonumber(delay)
  if not delay or delay < 0 then delay = 0.2 end
  if type(C_Timer) ~= "table" or type(C_Timer.After) ~= "function" then return false end
  self.restoreRetry = true
  local function retry()
    self.restoreRetry = false
    if isEditModeActive() then
      self.restoreNativeOnExit = true
      return
    end
    if ns.db and ns.db.enabled then return end
    if self.channel ~= "A2" or self.autoDisabled or not self.installed then return end
    local module = self.module
    if type(module) ~= "table" then return end
    local ok, restored = pcall(Adapter.RestoreNativeVisualOrder, Adapter, module)
    if not ok then
      noteError(restored)
    elseif restored then
      Adapter.restoreNativeOnExit = false
    end
  end
  local ok = pcall(C_Timer.After, delay, retry)
  if not ok then
    self.restoreRetry = false
    return false
  end
  return true
end

-- A2 接入本身不触碰模块方法：不调用/不 hook module.Update，只记录模块引用。
function Adapter:InstallA2(module)
  if type(module) ~= "table" or type(module.Update) ~= "function" then return false end
  if type(module.AnchorBlock) ~= "function" and type(module.LayoutBlock) ~= "function" then return false end
  if type(C_Timer) ~= "table" or type(C_Timer.After) ~= "function" then return false end
  if self.a2Module == module then return true end
  self.a2Module = module
  return true
end

----------------------------------------------------------------
-- 插件自身布局同步：只由插件自己的定时器/事件在普通上下文调用
----------------------------------------------------------------

-- 每个 tick 只调度一次下一帧（delay=0）重排；重排前会做视觉幂等/次序检测。
-- 绝不在本函数内修改 Blizzard 帧或调用 Blizzard 的 Update 链路。
function Adapter:TickVisualWatch()
  local editing = isEditModeActive()
  if editing then
    self.editModeWasActive = true
    return false
  end
  if self.editModeWasActive then
    self.editModeWasActive = false
  end

  if self.channel ~= "A2" or self.autoDisabled or not self.installed then return false end
  local module = self.module
  if type(module) ~= "table" then return false end

  if not (ns.db and ns.db.enabled) then
    if self.restoreNativeOnExit and not self.restoreRetry then
      local ok, restored = pcall(self.RestoreNativeVisualOrder, self, module)
      if not ok then
        noteError(restored)
      elseif restored then
        self.restoreNativeOnExit = false
      end
    end
    return false
  end

  self.restoreNativeOnExit = false
  if self.pending or self.a2Retry then return false end
  return self:ScheduleReorderRetry(module, 0)
end

function Adapter:StartVisualWatch()
  if self.visualWatchStarted then return true end
  if type(C_Timer) ~= "table" or type(C_Timer.After) ~= "function" then return false end
  self.visualWatchStarted = true
  self.visualWatchMode = "timer"

  local function tick()
    if not self.visualWatchStarted then return end
    pcall(Adapter.TickVisualWatch, Adapter)
    if self.visualWatchMode ~= "timer" then return end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
      if not pcall(C_Timer.After, Adapter.visualWatchInterval, tick) then
        Adapter.visualWatchStarted = false
      end
    else
      Adapter.visualWatchStarted = false
    end
  end

  if not pcall(C_Timer.After, self.visualWatchInterval, tick) then
    self.visualWatchStarted = false
    self.visualWatchMode = nil
    return false
  end
  return true
end

----------------------------------------------------------------
-- 安装/刷新/开关
----------------------------------------------------------------

function Adapter:TryInstall(reason)
  if self.autoDisabled then return false end
  if self.installed then
    self:StartVisualWatch()
    return true
  end
  if not (ns.db and ns.db.enabled) then return false end

  local module, source = self:FindModule()
  if not module then
    if reason == "PLAYER_LOGIN" then
      ns:Debug("未找到 QuestObjectiveTracker（等待 Blizzard_ObjectiveTracker 加载）")
    end
    return false
  end

  self.module = module
  self.moduleSource = source

  if self:InstallA2(module) then
    self.channel = "A2"
    self.installed = true
    self.warnedNoChannel = false
    ns:Print("已接入默认任务追踪器（A2 布局后视觉重排，无暴雪函数 hook）")
    self.lastPulseSig = nil
    self:StartVisualWatch()
    self:RequestRefresh("install-A2")
    return true
  end

  self.channel = "none"
  if not self.warnedNoChannel then
    self.warnedNoChannel = true
    ns:Print("警告：已找到任务追踪器，但无法安全接入（C_Timer 不可用或模块结构不符），本次会话停用排序")
  end
  return false
end

function Adapter:RequestRefresh(reason)
  if isEditModeActive() then return false end
  if self.pending then return false end
  if not (ns.db and ns.db.enabled) then return false end
  self.pending = true

  local function run()
    self.pending = false
    local ok, err = pcall(function()
      if isEditModeActive() then return end
      if not (ns.db and ns.db.enabled) then return end

      if not self.installed then
        self:TryInstall(reason or "refresh")
      end
      if not self.installed then return end

      local qd = ns.QuestData
      local sig = qd and qd:QuickSignature() or nil
      if sig ~= self.lastPulseSig then
        self.lastPulseSig = sig
        local module = self.module
        if module then
          self:ScheduleReorderRetry(module, 0)
        end
      end
    end)
    if not ok then noteError(err) end
  end
  if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
    pcall(C_Timer.After, 0.2, run)
  else
    run()
  end
  return true
end

-- 轻量周期检查：只比较 C_Map.GetBestMapForUnit，变化时才去抖重排。
function Adapter:CheckMapChange()
  if isEditModeActive() then return false end
  local qd = ns.QuestData
  if not qd or type(qd.PollMapChange) ~= "function" then return false end
  local changed = qd:PollMapChange()
  if changed and ns.db and ns.db.enabled then
    self:RequestRefresh("zone-poll")
  end
  return changed
end

function Adapter:StartZonePoll()
  if self.zonePollStarted then return true end
  self.zonePollStarted = true

  local function tick()
    if not self.zonePollStarted then return end
    pcall(Adapter.CheckMapChange, Adapter)
    if self.zonePollMode ~= "timer" then return end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
      if not pcall(C_Timer.After, Adapter.zonePollInterval, tick) then
        Adapter.zonePollStarted = false
      end
    else
      Adapter.zonePollStarted = false
    end
  end

  if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
    self.zonePollMode = "timer"
    if pcall(C_Timer.After, self.zonePollInterval, tick) then
      return true
    end
  end

  -- 极老客户端没有 C_Timer.After 时退化为低频 OnUpdate 检查，不逐帧查地图。
  local frame = ns.pump
  if type(frame) == "table" and type(frame.SetScript) == "function" then
    self.zonePollMode = "update"
    local elapsed = 0
    local ok = pcall(frame.SetScript, frame, "OnUpdate", function(_, dt)
      if not Adapter.zonePollStarted or Adapter.zonePollMode ~= "update" then return end
      elapsed = elapsed + (tonumber(dt) or 0)
      if elapsed >= Adapter.zonePollInterval then
        elapsed = 0
        pcall(Adapter.CheckMapChange, Adapter)
      end
    end)
    if ok then return true end
  end

  self.zonePollStarted = false
  return false
end

function Adapter:SetEnabled(enabled)
  if not ns.db then return end
  enabled = enabled and true or false
  ns.db.enabled = enabled
  if TaskTrackingSortDB then TaskTrackingSortDB.enabled = enabled end

  local editing = isEditModeActive()
  if enabled then
    self.autoDisabled = false
    self.a2Errors = 0
    self.lastPulseSig = nil
    self.restoreNativeOnExit = false
    -- 复用已接入模块；不安装任何 hook
    if self.a2Module then
      self.module = self.a2Module
      self.channel = "A2"
      self.installed = true
    else
      self:TryInstall("enable")
    end
    self:StartVisualWatch()
    self:StartZonePoll()
    if editing then
      ns:Print("已启用排序（编辑模式中，重排将在退出编辑模式后生效）")
    else
      self:RequestRefresh("enable")
      ns:Print("已启用排序")
    end
  else
    if editing then
      self.restoreNativeOnExit = true
      ns:Print("已停用排序（编辑模式中，退出后恢复暴雪原生顺序）")
    else
      self.restoreNativeOnExit = false
      ns:Print("已停用排序，恢复暴雪原生顺序")
      local module = self.module
      if module then
        local ok, restored = pcall(self.RestoreNativeVisualOrder, self, module)
        if not ok then
          noteError(restored)
        elseif not restored and self.restoreRetry then
          self.restoreNativeOnExit = true
        end
      end
    end
  end
end

----------------------------------------------------------------
-- 诊断（只读）
----------------------------------------------------------------

local function channelText(channel)
  if channel == "A2" then return "A2（布局后视觉重排，不改暴雪函数与块链）" end
  return "未接入"
end

function Adapter:PrintStatus()
  local enabledText = (ns.db and ns.db.enabled) and "|cff20ff20启用|r" or "|cffff2020停用|r"
  ns:Print("状态：" .. enabledText)
  ns:Print("编辑模式：" .. (isEditModeActive() and "是（排序已暂停）" or "否"))
  ns:Print("通道：" .. channelText(self.channel))
  ns:Print(string.format("区域轮询：%s（间隔 %ss）；视觉同步：%s（间隔 %ss）",
    self.zonePollStarted and "运行中" or "未启动",
    tostring(self.zonePollInterval or 1.5),
    self.visualWatchStarted and "运行中" or "未启动",
    tostring(self.visualWatchInterval or 0.5)))
  ns:Print(string.format("模块：%s（来源：%s）；计数：A2=%d 重排=%d 错误=%d",
    self.module and "已找到" or "未找到",
    tostring(self.moduleSource or "-"),
    self.stats.a2Calls, self.stats.reorders, self.stats.errors))

  if ns.QuestData then
    local ctx = ns.QuestData:EnsureFresh()
    if ctx then
      ns:Print(string.format("上下文：地图=%s(%s) 等级=%s 本图任务=%s/%s 判定=%s 信号=%s 颜色=%s 代际=%s",
        tostring(ctx.mapID or "?"), tostring(ctx.mapName or "?"), tostring(ctx.level),
        tostring(ctx.onMapCount or 0), tostring(ctx.onMapRawCount or 0),
        ctx.zoneCapable and "可用" or "降级（仅颜色）",
        tostring(ctx.zoneSignals or "?"),
        tostring(ctx.colorScheme or "?"), tostring(ctx.generation)))
    else
      ns:Print("上下文：不可用")
    end
  end

  if ns.Compat then ns:Print("兼容：" .. ns.Compat:Summary()) end
  if self.lastError then ns:Print("最近内部错误（已捕获）：" .. tostring(self.lastError)) end
end

function Adapter:PrintVerify()
  if ns.Compat then ns.Compat:PrintReport() end
  if ns.QuestData then ns.QuestData:PrintReport() end
  self:PrintStatus()

  local qd = ns.QuestData
  if qd and type(C_QuestLog) == "table" and type(C_QuestLog.GetNumQuestWatches) == "function" then
    local count = safeCall(C_QuestLog.GetNumQuestWatches) or 0
    if count > 0 then
      ns:Print(string.format("当前观察任务排序键（前 %d 条，只读；z0=本图 z1=未判定 z2=外图）：", math.min(count, 10)))
      for i = 1, math.min(count, 10) do
        local qid = safeCall(C_QuestLog.GetQuestIDForQuestWatchIndex, i)
        if type(qid) == "number" then
          local key = qd:BuildKey(qid)
          if key then
            ns:Print(string.format("  #%d q%d z%s c%s lv%s%s %s",
              i, qid, tostring(key.zone), tostring(key.color), tostring(key.level),
              key.selected and " sel=1" or "",
              tostring(qd:GetTitle(qid) or "")))
          end
        end
      end
    end
  end

  ns:Print("提示：以上均为只读查询，不写入游戏状态；M1 探针清单见 DESIGN.md §10.2。")
end

return Adapter
