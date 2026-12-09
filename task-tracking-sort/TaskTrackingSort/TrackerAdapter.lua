-- TaskTrackingSort: 默认追踪器接入（A1 源排序主通道 / A2 布局后重锚兜底）
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local Adapter = {}
ns.Adapter = Adapter

Adapter.channel = "none" -- none | A1 | A2
Adapter.installed = false
Adapter.module = nil
Adapter.origBuildQuestWatchInfos = nil
Adapter.wrapper = nil
Adapter.a2Hooked = false
Adapter.a2Retry = false
Adapter.a2Module = nil
Adapter.noA1 = false          -- A1 运行期连续异常后，本会话不再尝试 A1
Adapter.autoDisabled = false  -- A1/A2 均因运行期异常失效，本会话静默停用
Adapter.a1Errors = 0
Adapter.a2Errors = 0
Adapter.pending = false
Adapter.lastPulseSig = nil
Adapter.lastDebugMsg = nil
Adapter.lastError = nil
Adapter.warnedNoChannel = false
Adapter.stats = { a1Calls = 0, a2Calls = 0, sorts = 0, reorders = 0, errors = 0 }
Adapter.zonePollStarted = false
Adapter.zonePollMode = nil -- timer | update
Adapter.zonePollInterval = 1.5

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
-- 模块发现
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
-- A1：包装 BuildQuestWatchInfos（源排序）
----------------------------------------------------------------

function Adapter:ExtractQuestID(info)
  if type(info) ~= "table" then return nil end
  local quest = info.quest
  if type(quest) == "table" and type(quest.GetID) == "function" then
    local ok, id = pcall(quest.GetID, quest)
    if ok and type(id) == "number" and id > 0 then return id end
  end
  if type(info.questID) == "number" and info.questID > 0 then return info.questID end
  if type(info.questId) == "number" and info.questId > 0 then return info.questId end
  if type(quest) == "number" and quest > 0 then return quest end
  return nil
end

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
    parts[#parts + 1] = string.format("%s(z%s,c%s,l%s)", title, tostring(key.zone), tostring(key.color), tostring(key.level))
  end
  local msg = table.concat(parts, " → ")
  if msg ~= self.lastDebugMsg then
    self.lastDebugMsg = msg
    ns:Debug("排序：" .. msg)
  end
end

function Adapter:SortInfos(infos)
  local engine = ns.SortEngine
  local qd = ns.QuestData
  if type(engine) ~= "table" or type(qd) ~= "table" or type(infos) ~= "table" then return false end
  if #infos < 2 then return false end

  self.stats.a1Calls = self.stats.a1Calls + 1
  local respectPrio = ns.db and ns.db.respectBlizzardTopPriority

  local decorated = {}
  for i = 1, #infos do
    local info = infos[i]
    local qid = self:ExtractQuestID(info)
    local key
    if qid then
      local ok, k = pcall(qd.BuildKey, qd, qid)
      if ok and type(k) == "table" then
        key = k
        if respectPrio then
          local prio = self:GetQuestObjectPriority(type(info) == "table" and info.quest or nil)
          if prio then key.prio = prio end
        end
      end
    end
    if not key then
      -- 不可判定条目：归入“未判定”地区组，保留相对顺序，不压过已确认本图任务
      key = engine.MakeKey(1, engine.UNKNOWN, nil, i)
    end
    decorated[i] = { info = info, key = key, questID = qid, index = i }
  end

  table.sort(decorated, function(a, b)
    if engine.Compare(a.key, b.key) then return true end
    if engine.Compare(b.key, a.key) then return false end
    return a.index < b.index
  end)

  local changed = false
  for i = 1, #decorated do
    local old = infos[i]
    local new = decorated[i].info
    if old ~= new then changed = true end
    infos[i] = new
  end

  if changed then
    self.stats.sorts = self.stats.sorts + 1
    self:DebugSorted(decorated)
  end
  return true
end

function Adapter:InstallA1(module)
  local orig = module and module.BuildQuestWatchInfos
  if type(orig) ~= "function" then return false end

  local wrapper
  wrapper = function(selfModule, ...)
    if not (ns.db and ns.db.enabled) then
      return orig(selfModule, ...)
    end
    local infos = orig(selfModule, ...)
    if type(infos) == "table" and #infos > 1 then
      local ok, err = pcall(Adapter.SortInfos, Adapter, infos)
      if ok then
        Adapter.a1Errors = 0
      else
        noteError(err)
        Adapter.a1Errors = Adapter.a1Errors + 1
        if Adapter.a1Errors >= 3 then
          Adapter:DemoteA1()
        end
      end
    end
    return infos
  end

  local ok = pcall(function() module.BuildQuestWatchInfos = wrapper end)
  if not ok then return false end

  self.origBuildQuestWatchInfos = orig
  self.wrapper = wrapper
  return true
end

----------------------------------------------------------------
-- A2：布局后按块链重锚（兜底）
----------------------------------------------------------------

function Adapter:AnchorFallback(module, block, anchor)
  if type(block) ~= "table" or type(block.ClearAllPoints) ~= "function" then return end
  if type(anchor) ~= "table" then anchor = module end
  if type(anchor) ~= "table" then return end

  local blockOffsetX = tonumber(module.blockOffsetX) or 20
  local fromHeaderOffsetY = tonumber(module.fromHeaderOffsetY) or -10
  local fromBlockOffsetY = tonumber(module.fromBlockOffsetY) or -10
  local offsetY = (module.header and anchor == module.header) and fromHeaderOffsetY or fromBlockOffsetY

  pcall(block.ClearAllPoints, block)
  pcall(block.SetPoint, block, "TOP", anchor, "BOTTOM", 0, offsetY)
  pcall(block.SetPoint, block, "LEFT", anchor, "LEFT", blockOffsetX, 0)
  pcall(block.SetPoint, block, "RIGHT", anchor, "RIGHT", -blockOffsetX, 0)
end

function Adapter:ScheduleReorderRetry(module, delay)
  if self.a2Retry then return end
  self.a2Retry = true
  delay = tonumber(delay) or 0.2

  local function retry()
    self.a2Retry = false
    if self.channel ~= "A2" then return end
    if not (ns.db and ns.db.enabled) then return end
    pcall(Adapter.ReorderBlocks, Adapter, module)
  end

  if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
    if not pcall(C_Timer.After, delay, retry) then
      self.a2Retry = false
    end
  else
    self.a2Retry = false
  end
end

function Adapter:ReorderBlocks(module)
  if not module or self.channel ~= "A2" then return end
  self.stats.a2Calls = self.stats.a2Calls + 1

  local blocks = {}
  local cursor = module.firstBlock
  local guard = 0
  while type(cursor) == "table" and guard < 200 do
    guard = guard + 1
    blocks[#blocks + 1] = cursor
    cursor = cursor.nextBlock
  end
  if #blocks < 2 then return end

  local sliding = false
  if type(module.IsSliding) == "function" then
    local ok, v = pcall(module.IsSliding, module)
    sliding = (ok and v) and true or false
  else
    sliding = module.sliding == true or module.isSliding == true
  end
  -- 滑动动画/编辑模式中不重锚，避免任务块抖动；动画结束后再重试。
  if sliding or isEditModeActive() then
    self:ScheduleReorderRetry(module, sliding and 0.2 or 0.5)
    return
  end

  local engine = ns.SortEngine
  local qd = ns.QuestData
  if type(engine) ~= "table" then return end
  local respectPrio = ns.db and ns.db.respectBlizzardTopPriority

  local decorated = {}
  local anyClassified = false
  for i = 1, #blocks do
    local blk = blocks[i]
    local qid = tonumber(blk.id)
    local key
    if qid and qd then
      local ok, k = pcall(qd.BuildKey, qd, qid)
      if ok and type(k) == "table" then
        key = k
        anyClassified = true
        if respectPrio then
          local prio = self:GetQuestObjectPriorityByID(qid)
          if prio then key.prio = prio end
        end
      end
    end
    if not key then
      key = engine.MakeKey(1, engine.UNKNOWN, nil, i)
    end
    decorated[i] = { block = blk, key = key, questID = qid, index = i }
  end
  if not anyClassified then return end

  table.sort(decorated, function(a, b)
    if engine.Compare(a.key, b.key) then return true end
    if engine.Compare(b.key, a.key) then return false end
    return a.index < b.index
  end)

  local changed = false
  for i = 1, #decorated do
    if decorated[i].block ~= blocks[i] then
      changed = true
      break
    end
  end
  if not changed then return end

  local anchorMethod = module.AnchorBlock
  local header = module.header
  for i = 1, #decorated do
    local blk = decorated[i].block
    local prev = decorated[i - 1] and decorated[i - 1].block or nil
    local nextBlock = decorated[i + 1] and decorated[i + 1].block or nil
    blk.prevBlock = prev
    blk.nextBlock = nextBlock

    local anchor = prev or header
    local anchored = false
    if type(anchorMethod) == "function" and anchor then
      local ok = pcall(anchorMethod, module, blk, anchor)
      anchored = ok
    end
    if not anchored then
      self:AnchorFallback(module, blk, anchor)
    end
  end
  module.firstBlock = decorated[1].block
  module.lastBlock = decorated[#decorated].block
  self.stats.reorders = self.stats.reorders + 1

  if ns.db and ns.db.debug then
    self:DebugSorted(decorated)
  end
end

function Adapter:InstallA2(module)
  if type(hooksecurefunc) ~= "function" then return false end
  if type(module) ~= "table" or type(module.Update) ~= "function" then return false end
  if type(module.AnchorBlock) ~= "function" and type(module.LayoutBlock) ~= "function" then return false end

  local ok = pcall(hooksecurefunc, module, "Update", function()
    if not (ns.db and ns.db.enabled) then return end
    if Adapter.autoDisabled then return end
    local okRun, err = pcall(Adapter.ReorderBlocks, Adapter, module)
    if okRun then
      Adapter.a2Errors = 0
    else
      noteError(err)
      Adapter.a2Errors = Adapter.a2Errors + 1
      if Adapter.a2Errors >= 3 and not Adapter.autoDisabled then
        Adapter.autoDisabled = true
        Adapter.channel = "none"
        Adapter.installed = false
        ns:Print("A2 通道连续异常，已静默停用排序（原生追踪不受影响）")
      end
    end
  end)
  if not ok then return false end

  self.a2Hooked = true
  self.a2Module = module
  return true
end

-- A1 运行期连续异常：恢复原生方法并尝试切到 A2（§2.3 自动降级）
function Adapter:DemoteA1()
  if self.channel ~= "A1" then return end
  local module = self.module
  self.noA1 = true
  self.a1Errors = 0
  if module and type(self.origBuildQuestWatchInfos) == "function" then
    pcall(function() module.BuildQuestWatchInfos = self.origBuildQuestWatchInfos end)
  end
  self.wrapper = nil
  self.installed = false
  self.channel = "none"
  ns:Print("A1 通道连续异常，已恢复原生方法，尝试 A2 兜底")

  local function retry()
    if ns.db and ns.db.enabled and not Adapter.autoDisabled then
      pcall(Adapter.TryInstall, Adapter, "demote-A1")
    end
  end
  if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
    pcall(C_Timer.After, 0.2, retry)
  else
    retry()
  end
end

----------------------------------------------------------------
-- 安装/刷新/开关
----------------------------------------------------------------

function Adapter:TryInstall(reason)
  if self.autoDisabled then return false end
  if self.installed then return true end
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

  if not self.noA1 and type(module.BuildQuestWatchInfos) == "function" then
    if self:InstallA1(module) then
      self.channel = "A1"
      self.installed = true
      self.warnedNoChannel = false
      ns:Print("已接入默认任务追踪器（A1 源排序通道）")
      self.lastPulseSig = nil
      self:RequestRefresh("install-A1")
      return true
    end
  end

  if self:InstallA2(module) then
    self.channel = "A2"
    self.installed = true
    self.warnedNoChannel = false
    ns:Print("已接入默认任务追踪器（A2 布局后重锚兜底通道）")
    self.lastPulseSig = nil
    self:RequestRefresh("install-A2")
    return true
  end

  self.channel = "none"
  if not self.warnedNoChannel then
    self.warnedNoChannel = true
    ns:Print("警告：已找到任务追踪器，但无可用接入点（A1/A2 均不可用），本次会话停用排序")
  end
  return false
end

function Adapter:RequestRefresh(reason)
  if self.pending then return end
  self.pending = true

  local function run()
    self.pending = false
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
        if type(module.MarkDirty) == "function" then
          local ok, err = pcall(module.MarkDirty, module)
          if not ok then noteError(err) end
        elseif type(module.Update) == "function" then
          pcall(module.Update, module)
        end
      end
    end
  end

  if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
    pcall(C_Timer.After, 0.2, run)
  else
    run()
  end
end

-- 轻量周期检查：只比较 C_Map.GetBestMapForUnit，变化时才去抖重排。
function Adapter:CheckMapChange()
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

  if enabled then
    self.autoDisabled = false
    self.a1Errors = 0
    self.a2Errors = 0
    self.lastPulseSig = nil
    -- 若 A2 钩子已存在（曾运行异常停用），直接复用，避免重复 hook
    if self.a2Hooked and self.a2Module then
      self.module = self.a2Module
      self.channel = "A2"
      self.installed = true
    else
      self:TryInstall("enable")
    end
    self:StartZonePoll()
    self:RequestRefresh("enable")
    ns:Print("已启用排序")
  else
    ns:Print("已停用排序，恢复暴雪原生顺序")
    local module = self.module
    if module and type(module.MarkDirty) == "function" then
      pcall(module.MarkDirty, module)
    end
  end
end

----------------------------------------------------------------
-- 诊断（只读）
----------------------------------------------------------------

local function channelText(channel)
  if channel == "A1" then return "A1（源排序：BuildQuestWatchInfos）" end
  if channel == "A2" then return "A2（布局后重锚兜底）" end
  return "未接入"
end

function Adapter:PrintStatus()
  local enabledText = (ns.db and ns.db.enabled) and "|cff20ff20启用|r" or "|cffff2020停用|r"
  ns:Print("状态：" .. enabledText)
  ns:Print("通道：" .. channelText(self.channel))
  ns:Print(string.format("区域轮询：%s（间隔 %ss）",
    self.zonePollStarted and "运行中" or "未启动",
    tostring(self.zonePollInterval or 1.5)))
  ns:Print(string.format("模块：%s（来源：%s）；计数：A1=%d A2=%d 重排=%d 错误=%d",
    self.module and "已找到" or "未找到",
    tostring(self.moduleSource or "-"),
    self.stats.a1Calls, self.stats.a2Calls, self.stats.reorders, self.stats.errors))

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
            ns:Print(string.format("  #%d q%d z%s c%s lv%s %s",
              i, qid, tostring(key.zone), tostring(key.color), tostring(key.level),
              tostring(qd:GetTitle(qid) or "")))
          end
        end
      end
    end
  end

  ns:Print("提示：以上均为只读查询，不写入游戏状态；M1 探针清单见 DESIGN.md §10.2。")
end

return Adapter
