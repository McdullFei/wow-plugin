# TaskTrackingSort 技术方案（《魔兽世界：无限》/ 1.60.1.71309 / Interface 16001）

| 项目 | 内容 |
|---|---|
| 文档状态 | M0 方案定稿（本轮仅设计，不实现代码） |
| 日期 | 2026-12-08 |
| 适用客户端 | 官方正版授权的《魔兽世界：无限》（WoW: Forever）国服客户端，wowf 产品线 1.60.1.71309，插件接口号 `Interface: 16001`，现代 `C_*` API + Lua 5.1 子集 |
| 插件目录名 | `TaskTrackingSort`（中文显示名「任务追踪排序」） |
| 项目硬约束 | 合规与安全底线（暴雪插件政策、文件边界、零 taint、只读测试），见 §2，不可协商 |
| 上游结构基线 | Gethe/wow-ui-source，分支 `live`，commit `440c243e015489ff216f2f57a92530ee10643c2d`（参照零售 12.x 代码族；1.60.1 为国服专属产品版本，其 UI 可能与该上游存在结构差异，需按 §10.2 探针实机复核） |

---

## 1. 背景与目标

### 1.1 背景

官方任务追踪面板（ObjectiveTrackerFrame）的任务排序由暴雪内部逻辑决定：默认按"是否 Calling → 是否 overrideSortOrder → 观察（watch）顺序"，且进入新区域时客户端会调用 `C_QuestLog.SortQuestWatches()` 按暴雪自己的规则重排观察列表。玩家进入一张地图后，往往要在一长串混有外地图任务的列表里手工寻找"本地图、低难度"的任务，效率很低。

### 1.2 功能需求（用户原文要点）

1. 进入一张地图/区域后，**当前地点可做的任务排在最上方**；
2. 该地点的任务再按任务优先级排序：默认按**难度颜色 灰 → 绿 → 黄 → 橙 → 红**排序（灰色最优先；未知颜色排在红之后，停用最后，见 §3.3）；同色内需定义次级排序。

### 1.3 非目标（Scope 边界）

- 不修改任务日志界面、不改任务接受/放弃/交付逻辑，不改变任何游戏状态（不调用 `AddQuestWatch/RemoveQuestWatch/SortQuestWatches` 改变观察列表本身）。
- 不做地图插件、任务数据库（Questie 类）或导航增强。
- 不重绘默认追踪器的视觉（字体、材质、动画、编辑模式位置均保持原样）。
- MVP 不覆盖 Campaign（战役）、World Quest（世界任务）、Bonus Objective 模块的排序；只处理 Quests 模块（可后续扩展，见 §9 M4）。
- 不承诺支持除 16001 外的其他客户端版本；其他版本仅做"探测失败安全禁用"。

### 1.4 验收总纲（AC）

| 编号 | 验收标准 |
|---|---|
| AC-1 | 当前地图可做任务全部排在非当前地图任务之前（同一时刻可逐项检查） |
| AC-2 | 当前地图任务组内部按颜色优先级：灰 < 绿 < 黄 < 橙 < 红；未知颜色排在红之后；停用（disabled）最后 |
| AC-3 | 同色内：难度等级升序；等级相同按任务 ID 升序，结果确定、可复现 |
| AC-4 | 未知颜色 / 信息缺失任务的归位符合 §3.3、§3.6 的定义，不得报错 |
| AC-5 | 除顺序外视觉零变化：header、计数、折叠、右键菜单、物品按钮、超追踪、动画、编辑模式锚点均与原版一致 |
| AC-6 | 刷新及时性：区域事件后在一次布局内生效（含 ≤0.25s 去抖）；无事件跨区移动由 ≤1.5s 低频轮询兜底；等级变化后下一次布局生效；任务增删后至少下一次布局生效 |
| AC-7 | 无 Lua 报错（`/console scriptErrors 1`）；无 taint 相关报错或受保护动作失败 |
| AC-8 | 排序确定性：同一输入两次结果完全一致；无实质顺序变化时不得触发额外重排（无闪烁） |
| AC-9 | 回退可用：`/tts off` 立即恢复暴雪原生排序；删除插件目录后行为完全回到原版 |
| AC-10 | 合规与安全硬约束（§2）全部满足，发布门禁（§2.5）检查通过 |

---

## 2. 合规与安全硬约束（项目硬约束）

本节为项目**不可协商的底线要求**：任何实现、配置、发布行为与本节冲突时，以本节为准。对应验收项 AC-10（§1.4），发布门禁见 §2.5。

### 2.1 合规：遵循暴雪对官方客户端的插件政策

- 本插件仅为**本地 UI 排序/展示增强**：读取客户端公开 API，调整默认任务追踪器的显示顺序。
- 明确禁止：自动化操作（自动接/交任务、自动移动或施法）、外挂/透视/读取或修改进程内存、RMT（真实货币交易）及任何付费代练/代打功能、修改客户端核心文件或 CASC/Data 资源、绕过或削弱游戏安全机制。
- 纯本地运行：无网络通信，不采集、不上传任何玩家数据。

### 2.2 文件边界：只写插件目录

- 工程与安装阶段只在插件目录内写文件：即 `_forever_/Interface/AddOns/task-tracking-sort/`（安装目录按 TOC 命名为 `TaskTrackingSort/`）。
- 严禁修改客户端其他任何文件与目录（含 CASC/Data、WTF、游戏可执行文件与启动器）。插件代码不直接读写任何文件；`SavedVariables` 由客户端按官方机制落盘，属暴雪既有插件机制，且不改动 WTF 中其他文件。
- 卸载 = 删除插件目录，默认行为完全恢复、无残留、无持久注入；删除对应 SavedVariables 为可选项，不影响客户端。

### 2.3 运行期安全：零 taint、不中断 UI

- 只操作非保护帧：不注册 secure snippet、不 hook 或替换受保护函数、不向安全执行路径传入 API 返回值、不执行任何受保护动作。
- 所有 hook（A1/A2）以能力探测为前提并以 pcall 包裹；hook 失效、API 缺失或运行异常时按 A1 → A2 → 静默禁用自动降级，绝不抛出未捕获错误、绝不中断游戏 UI（对应 AC-7）。
- 诊断仅驻留内存（`/tts status`），不写日志文件；不修改任何 CVar。

### 2.4 测试验证：只读探针

- M1/M3–M5 的所有验证只使用只读探针（`/run print(...)`、`/fstack`、`/tts status|debug|verify`）读取状态；探针不得写入游戏状态（不自动接/交/放弃任务、不改观察列表、不改 CVar、不改追踪器折叠/位置等设置）。
- 测试期间游戏状态的任何变化只能来自测试者手动正常游玩操作。

### 2.5 发布门禁（硬约束落地检查）

| 硬约束 | 检查方式 | 门禁节点 |
|---|---|---|
| 合规功能边界 | 功能清单评审；确认无网络/自动化/内存读写代码 | M5 发布前 |
| 文件边界 | 安装/卸载演练：仅插件目录增减；客户端文件哈希比对（只读）确认无改动 | M5 发布前 |
| 运行期安全 | `/console scriptErrors 1` 全矩阵回归 + 降级演练（模拟 A1 缺失）+ 可选 taintLog | M3–M5 |
| 只读探针 | 审核探针脚本仅含读取调用 | M1、M5 |

---

## 3. 排序规则精确定义

### 3.1 术语

- **当前地图（current map）**：`C_Map.GetBestMapForUnit("player")` 返回的 mapID 所代表的区域；在副本/地下堡内即副本地图。
- **当前地图可做任务**：任务归属地图被判定为"当前地图"（判定算法见 §3.2），且未完成或已完成但可交（追踪器本身已做显示过滤，我们不额外过滤）。
- **难度等级（difficultyLevel）**：`C_QuestLog.GetQuestDifficultyLevel(questID)` 的返回值——即客户端用于渲染难度颜色的等级（对等级缩放任务，客户端内部折算到玩家等效等级）。
- **难度颜色档位（colorRank）**：由客户端的 `GetQuestDifficultyColor` 结果（颜色表身份/近似 RGB）映射到固定档位，见 §3.3。

### 3.2 "当前地图"判定算法

按“确认信号优先、缺席不判负”的原则判定：只有明确的布尔值或可比较的地图归属才能确认“外图”；仅仅“不在某个集合中”不构成否定证据。信号按以下顺序尝试，命中即停：

1. **客户端权威布尔**：`C_QuestLog.IsOnMap(questID)`（16001 二进制已证存在，返回 `onMap, hasLocalPOI`）。`onMap == true` → 当前地图；`onMap == false` → 外图；非布尔或调用异常 → 继续下一信号。
2. **QuestInfo 布尔兜底**：`C_QuestLog.GetInfo(C_QuestLog.GetLogIndexForQuestID(questID))` 的 `isOnMap` 字段（仅当任务 ID 匹配且值为布尔时采用）。
3. **旧版 isOnMap**：`GetQuestLogTitle(i)` 的第 11 个返回值若为布尔，采用之。该路径**始终作为独立兜底**，不因现代 API 存在而禁用。
4. **任务 UI 地图归属**：`GetQuestUiMapID(questID)` 与当前 `bestMapID` 比较：
   - 相等 → 当前地图；
   - 任务图与当前图处于同一局部地图层级链（父/子/更深层级，最多 8 跳）→ 当前地图；
   - 两端都是可解析的局部地图且互不相关 → 外图；
   - 涉及 Continent/World/Cosmic 或任一端无法解析 → 未知（不判负）。
5. **世界任务区域（可选补充）**：`C_TaskQuest.GetQuestZoneID(questID)` 按与第 4 条相同的地图比较规则处理；`MayReturnNothing`，返回 nil 时跳过。
6. **地图任务集合（仅正向补充）**：`C_QuestLog.GetQuestsOnMap(bestMapID)` 返回 POI 集合（每条含 `questID`，另有 `x/y/isMapIndicatorQuest`）。任务在**有效集合**中 → 当前地图；**缺席不判负**（该集合可能只覆盖 POI/周边可见任务，不能作为“外图”的权威否定）。空表或形态不符（无有效 `questID`）视为无集合，不启用该信号。

判定结果为三态：`zone = 0` 确认本图、`zone = 1` 未判定/无法解析（保守放在本图之后、确认外图之前）、`zone = 2` 确认外图。若上述地图信号全部不可用 → 无法判定地图，**降级为仅按颜色排序**（组内排序仍生效），并在 `/tts status` 中明确提示。

判定结果按“刷新代际”缓存（§5.4），不是每次比较都实时调用所有 API。

### 3.3 颜色档位与归位策略

客户端颜色表有两套键名血统：现代（`impossible/verydifficult/difficult/standard/trivial/disabled`）与经典（`easy/standard/difficult/hard/trivial`）。16001 客户端具体键名待实机确认，方案采用**双方案身份比较 + RGB 近似兜底**，两种血统映射如下：

| 档位 | 语义 | 现代键 | 经典键 | 排序权重 colorRank | 说明 |
|---|---|---|---|---|---|
| 1 | 灰（琐碎 trivial） | trivial | trivial | 1 | **最优先**。用户明确要求灰任务排最前；灰任务不再垫底 |
| 2 | 绿（易） | standard | easy | 2 | 灰之后 |
| 3 | 黄（标准） | difficult | standard | 3 | |
| 4 | 橙（困难） | verydifficult | difficult | 4 | 用户“绿→黄→红”之间的中间档，保留在黄之后、红之前 |
| 5 | 红（极难） | impossible | hard | 5 | |
| 6 | 未知 | — | — | 6 | 颜色/难度无法判定时：排在红之后、停用之前 |
| 7 | 停用（disabled） | disabled | —（不存在） | 7 | 客户端明确禁用显示的颜色，永远最后 |

**组合规则**：先按地区分组（`zone` 0 本图 / 1 未判定 / 2 外图），再在组内按上述颜色权重排序；因此本图灰任务整体先于本图绿任务，且本图任意颜色整体先于外图任意颜色。未知颜色只影响组内位置，不改变地区分组。

RGB 兜底识别规则（仅当身份比较失败）：`r≈g≈b` → 灰；`g` 最大 → 绿；`r≈g` 且 `b` 明显小 → 黄；`r` 大 `g` 中等 → 橙；`r` 大 `g` 小 → 红；否则未知。

若 `GetQuestDifficultyColor` 整体不可用，则按客户端血统公式回退计算（仅排序用，不显示）：
- 现代公式：`diff = difficultyLevel - playerEffectiveLevel`；`diff ≥ 5` 红；`≥ 3` 橙；`≥ -4` 黄；`-diff ≤ UnitQuestTrivialLevelRange()` 绿；否则灰。
- 经典公式：`playerLevel - questLevel ≥ 5` 灰；`≥ 2` 绿；`≥ -2` 黄；`≥ -4` 橙；否则红。
- 血统探测依据：存在 `UnitQuestTrivialLevelRange` 或 `GetQuestDifficultyColor` 返回表 → 现代。

### 3.4 排序键与比较器（唯一权威定义）

排序键为四元组，严格按序比较（地区分组永远先于颜色）：

```lua
-- 伪代码：键构造
-- zone: 0=确认本图，1=未判定/无法解析，2=确认外图
-- color: 1=灰，2=绿，3=黄，4=橙，5=红，6=未知，7=disabled
key(quest) = {
  zone  = currentMapState(quest),                -- 第 1 键：本图 → 未判定 → 外图
  color = colorRank(quest),                      -- 第 2 键：组内 灰→绿→黄→橙→红，未知/disabled 在后
  level = difficultyLevel(quest) or math.huge,   -- 第 3 键：升序（同色内由易到难）
  id    = questID,                               -- 第 4 键：升序（保证全序、结果确定）
}

-- 伪代码：比较器（必须构成严格全序，禁止相等返回 true）
less(a, b):
  if a.zone  ~= b.zone  then return a.zone  < b.zone  end
  if a.color ~= b.color then return a.color < b.color end
  if a.level ~= b.level then return a.level < b.level end
  return a.id < b.id
```

**组合语义**：`zone` 是第一个有效排序键；只有在同一 `zone` 组内，才比较 `color`。所以“本图灰任务”会压过“外图绿/黄/红任务”，不会出现全局纯颜色排序。实现中 `zone` 不再用 `isCurrentMap and 0 or 1` 的二值写法，而是保留三态：`0` 本图、`1` 未判定、`2` 外图。

实现注意：Lua 5.1 的 `table.sort` 不稳定，第 4 键（唯一 ID）确保任意输入下输出确定（AC-8）。

**同色内次级排序建议（默认）**：难度等级升序 → 任务 ID 升序。
- 等级升序 = 同色内继续"由易到难"，与主需求语义一致；
- 任务 ID 升序作为确定性尾键，避免不稳定排序导致抖动；
- 可配置备选（默认关闭，M4 提供）：按任务名 UTF-8 字节序、按观察序号；不默认使用观察序号，因为它会被暴雪 `SortQuestWatches()` 改写，不稳定。

**暴雪特殊优先级（Calling / overridesSortOrder）处理**：默认**让位于本需求**（当前地图为第 1 键）。配置项 `respectBlizzardTopPriority`（默认 `false`）开启后，在 zone 键之前插入 calling/overridesSortOrder 两键，尊重暴雪置顶语义。二者行为都写入验收（AC-1 默认口径）。

### 3.5 排序示例

玩家 60 级，位于地图 M：

| 任务 | 地图 | 颜色 | 等级 |
|---|---|---|---|
| A | 其他地图 | 绿 | 55 |
| B | M | 橙 | 62 |
| C | M | 黄 | 60 |
| D | M | 灰 | 50 |
| E | M | 红 | 66 |
| F | M | 绿 | 58 |
| G | M | 未知 | — |

排序结果：`D(灰) → F(绿) → C(黄) → B(橙) → E(红) → G(未知) → A(其他地图·绿)`。

注意：其他地图的任务不会因为颜色更“简单”而排到本图任务之前；本图灰任务也整体先于外图绿任务。

### 3.6 特殊状态处理

- 自动弹出的任务弹窗块（AutoQuestPopup 系）不属于任务模块正文排序对象，保持原位置（A1 通道天然不受影响，见 §5.2）。
- `isTask / isBounty / Campaign` 任务：默认已被暴雪 `ShouldDisplayQuest` 过滤，不进入本次排序；不修改该过滤。
- 已折叠模块：排序照常进行（无可见副作用）；展开后顺序已就绪。
- 竞技场/限制区域：模块自身逻辑不显示任务，本插件不做特殊处理，仅保证不报错。

---

## 4. 默认任务追踪器调研

### 4.1 现代客户端结构（上游基线源码实证）

以下结构以 wow-ui-source `live@440c243e`（参照基线）为准（文件均位于 `Interface/AddOns/Blizzard_ObjectiveTracker/`）；1.60.1 为国服专属产品版本，实际 UI 结构以 M1 实机探针（§10.2）结果为准：

```
ObjectiveTrackerFrame（RightManagedFrameTemplate + EditModeObjectiveTrackerSystemTemplate
                      + ObjectiveTrackerContainerTemplate，mixin=ObjectiveTrackerFrameMixin）
└── 模块容器（ObjectiveTrackerManager 管理）
    ├── CampaignObjectiveTracker
    ├── QuestObjectiveTracker        ← 本插件唯一处理对象
    ├── WorldQuestObjectiveTracker（成就/世界任务等）
    └── ...（Achievement/Bonus/Scenario 等）

QuestObjectiveTracker = XML 全局命名帧
  mixin = QuestObjectiveTrackerMixin（= CreateFromMixins(ObjectiveTrackerModuleMixin, settings, AutoQuestPopupTrackerMixin)）
  inherits = ObjectiveTrackerModuleTemplate
```

关键机制（均为已读源码确证）：

1. **加载时序**：`ObjectiveTrackerManager.Init` 通过 `EventUtil.ContinueAfterAllEvents(..., "PLAYER_ENTERING_WORLD", "VARIABLES_LOADED")` 延迟执行；随后按 `orderedModules`（含 QuestObjectiveTracker）`SetModuleContainer` 注册模块。
2. **模块-块模型**：`ObjectiveTrackerModuleMixin` 维护 `usedBlocks[template][id]`、`firstBlock/lastBlock/nextBlock` 单向链；块由 `GetBlock(template, id)` 复用或 `InternalAddBlock` 新建；布局时 `LayoutBlock(block)` → `AnchorBlock` 按 `SetPoint("TOP", 上一块或 header, "BOTTOM", 0, -10)` 数学锚定（`headerHeight=25`、`blockOffsetX=20`、`fromBlockOffsetY=-10`）。`BeginLayout/EndLayout` 包裹**视觉顺序即块链顺序**。
3. **任务模块事件**：`QuestObjectiveTrackerMixin.settings.events = { QUEST_LOG_UPDATE, QUEST_WATCH_LIST_CHANGED, QUEST_AUTOCOMPLETE, SUPER_TRACKING_CHANGED, QUEST_TURNED_IN, QUEST_POI_UPDATE, SUPER_TRACKING_PATH_UPDATED }`，事件 → `MarkDirty()` → 容器 `Update()` → 模块 `Update()` → `BeginLayout → LayoutContents → EndLayout`。
4. **排序插入点**：`LayoutContents()` 内依次 `AddAutoQuestObjectives → HasSkippedBlocks → WatchMoney(false) → EnumQuestWatchData(self.UpdateSingle)`；`EnumQuestWatchData` 遍历 `BuildQuestWatchInfos()` 的返回列表，逐条 `UpdateSingle`（其中 `block.id = questID`，标题颜色用 `SetQuestTitleLevelAndDifficultyColor` = `GetQuestDifficultyColor(C_QuestLog.GetQuestDifficultyLevel(...))`）。
5. **默认排序**：`BuildQuestWatchInfos()` 遍历 `C_QuestLog.GetNumQuestWatches()/GetQuestIDForQuestWatchIndex(i)` + `QuestCache:Get(questID)` 构造 `{quest, index}`，`CompareQuestWatchInfos` 依次比较 `quest:IsCalling() → quest.overridesSortOrder → index`。
6. **暴雪自己的区域重排**：`ObjectiveTrackerFrameMixin.OnEvent` 在 `ZONE_CHANGED_NEW_AREA` 直接调用 `C_QuestLog.SortQuestWatches()`；在 `ZONE_CHANGED` 时比较 `C_Map.GetBestMapForUnit` 与 `lastSortMapID` 再调用。**该行为只改观察序号，不改变我们的接入点语义**——A1 在观察序号生成后重排 infos，因此与它天然不冲突。
7. **手柄导航**：SmartNavigation 的 `UpdateSmartNavigationOverrides` 同样使用 `QuestObjectiveTracker.firstBlock` 与 `BuildQuestWatchInfos()`——A1 让手柄读取到同一顺序，A2 需同步块链（§5.2）。

### 4.2 能否安全重排？

结论：**可以**，理由：

- ObjectiveTrackerFrame 整棵帧树均非受保护帧（无 `SecureActionButtonTemplate`/secure snippet 参与任务块），`SetPoint`/块链重排属于普通 Lua 帧操作，不触发保护限制；
- 任务块的 `id` 即 questID，模块复用与清理逻辑不依赖块顺序（依赖 `usedBlocks` 表与链端点）；
- 唯一"顺序消费者"是布局遍历与手柄导航，二者都用 `firstBlock→nextBlock` 链，重排后保持链一致性即可（A2 的核心约束）。

### 4.3 方案对比

| 维度 | A. 拦截/重排默认追踪器任务列表 | B. 隐藏默认任务模块并自建追踪器 | C. 混合（隐藏部分 + 自建/复用） |
|---|---|---|---|
| 改动面 | 小：一个实例方法（A1）或一次布局后重锚（A2） | 大：完整复刻任务行渲染、进度条、物品按钮、路径、计时器、超追踪、动画、编辑模式、手柄导航 | 中偏大：两套状态需同步 |
| 视觉/交互一致性 | 100% 原生 | 需长期对齐，极易漂移 | 部分漂移 |
| 隐藏默认模块的额外风险 | 无 | 需对抗模块自身 Show/布局逻辑，且 Campaign 等相邻模块联动未知 | 同左，局部存在 |
| 产品 UI 定制/封装差异风险 | 集中在单一函数/布局阶段，可探测降级 | 任何渲染细节变化都破坏体验 | 面更大 |
| 维护成本 | 低 | 高 | 中高 |
| 与皮肤类插件兼容 | 好（A1 从源头排序，皮肤仅改样式） | 差（自建帧不受皮肤管理） | 中 |
| 结论 | **推荐（主方案）** | 不推荐 | 作为后续可选（M4+） |

**推荐方案 A**，分双层通道：

- **A1 主通道（首选）**：包装 `QuestObjectiveTracker.BuildQuestWatchInfos` —— 调用原函数拿到暴雪构造好的 `infos`（保留其过滤、`quest` 对象、自动弹窗逻辑），用 §3.4 比较器重排后返回。排序发生在"源"，任何下游布局、动画、手柄导航自动继承；与皮肤插件天然兼容。
- **A2 兜底通道**：若实例上不存在 `BuildQuestWatchInfos`（该产品 UI 定制导致的函数面缺口），则 `hooksecurefunc(module, "Update", ...)`，在原生布局完成后按 `firstBlock→nextBlock` 收集块（`block.id` 即 questID），对"可判定块"重新锚定，并同步 `firstBlock/lastBlock/nextBlock` 链；不可判定块（无任务元数据/弹窗块）保留相对顺序并置于顶部。仅在检测到顺序变化且无滑动动画时执行，否则 `C_Timer.After(0.2)` 重试一次。

不选 B 的关键原因：需求本质是**排序**而非渲染。默认模块免费提供 10+ 项交互与状态（见上表），自建等于重写半个追踪器，在 UI 存在定制/封装差异的官方产品上维护成本不可接受。C 留作将来若要"跨模块统一排序（Quests + Campaign + WorldQuest）"的演进方向。

**实现注意（重要）**：`QuestObjectiveTrackerMixin` 在 `CreateFromMixins` 时把方法**拷贝**到实例，修改原型表不会影响已创建的实例。因此必须 hook **实例** `_G.QuestObjectiveTracker`，而不是 mixin 原型表。发现顺序：`_G.QuestObjectiveTracker` → 遍历 `ObjectiveTrackerFrame` 子帧匹配 `GetTag()=="quest"` 或 header 文本 == `TRACKER_HEADER_QUESTS` → `ObjectiveTrackerManager.containers/moduleToContainerMap` 枚举；全部失败 → 安全禁用并输出诊断（`/tts status`）。

---

## 5. 关键技术点

### 5.1 任务数据 API（按 16001 核实状态分级）

证据等级：**【已证】** = 本机 16001 插件代码/配置实证；**【上游】** = 参照上游 wow-ui-source（零售 12.x 代码族）的源码实证；**【待验】** = 需进游戏探针（§10.2）。

| API | 用途 | 证据 | 降级 |
|---|---|---|---|
| `C_QuestLog.GetQuestDifficultyLevel(questID)` | 难度等级（排序第 3 键） | 【已证】DungeonsForever `DG.QuestLevel` 在 16001 调用 | 返回 nil → 解析 `GetQuestLink` 的 `|Hquest:id:level|h`；再不行 → nil（进 math.huge） |
| `GetQuestDifficultyColor(level[, isScaling])` | 颜色档位 | 【已证】16001 返回颜色表（`c.r` 可用） | 缺省 → 公式回退（§3.3） |
| `QuestDifficultyColors`（常量表） | 颜色身份比较 | 【上游】定义于 `Blizzard_FrameXMLBase/Constants.lua` | 缺失 → RGB 近似兜底 |
| `C_QuestLog.IsOnMap(questID)` | 当前地图权威布尔（主信号） | 【已证】16001 二进制含该 API；返回 `onMap, hasLocalPOI` | 非布尔/异常 → 下一信号 |
| `C_QuestLog.GetInfo(logIndex).isOnMap` | 当前地图布尔兜底 | 【已证】16001 二进制含 `GetInfo`；QuestInfo 含 `isOnMap` | `GetLogIndexForQuestID` 缺失/索引无效 → 下一信号 |
| `C_QuestLog.GetLogIndexForQuestID(questID)` | 由任务 ID 找日志索引 | 【已证】16001 二进制含该 API | 缺失 → 跳过 GetInfo 路径 |
| `C_Map.GetBestMapForUnit("player")` | 当前地图 | 【已证】DungeonsForever `ZoneHint` 以 pcall 使用 | nil（加载中/特殊场景）→ 本轮不判地图（沿用上次或全按组 1） |
| `C_QuestLog.GetQuestsOnMap(mapID)` | 本图任务集合（仅正向补充） | 【上游】POI 数据 `{questID, x, y, isMapIndicatorQuest}`；可能含周边可见任务 | `MayReturnNothing`；空表/形态不符不启用；**缺席不判负** |
| `GetQuestUiMapID(questID)` | 任务 UI 地图归属 | 【已证】16001 二进制含该 API；上游用于“忽略周边地图任务”过滤 | 缺失 → 仍走 IsOnMap/GetInfo/旧 isOnMap；本地图层级不可用 |
| `C_TaskQuest.GetQuestZoneID(questID)` | 世界任务区域（地图归属补充） | 【上游】文档标注 `MayReturnNothing`（SecretArguments: AllowedWhenUntainted） | pcall 保护；nil → 跳级；按局部地图层级比较 |
| `C_QuestLog.GetTitleForQuestID(questID)` | 标题（调试/可选名称排序） | 【已证】DF 使用 | nil → 显示 `quest:<id>` |
| `C_QuestLog.GetNumQuestWatches()` / `GetQuestIDForQuestWatchIndex(i)` | 观察列表枚举（A1 原函数内部使用，我们只透传） | 【上游】 | 若 A1 包装时 infos 已含 questID 则无需直接调；探测失败 → A2 |
| `QuestCache:Get(questID)` | 现代任务对象（`IsCalling/overridesSortOrder` 等） | 【上游】 | 缺失 → 视为无特殊标记；仅影响可选优先级键 |
| `GetQuestLogTitle(i)`（旧） | 兜底 `isOnMap` / 等级 | 【待验】旧接口在 12.x 系是否保留 | 缺失 → 无影响；存在时始终作为独立兜底，不因现代 API 存在而禁用 |
| `C_QuestLog.SortQuestWatches()` | 暴雪自身区域重排（**不调用**） | 【上游】追踪器自身行为 | — |
| `GetBuildInfo()` | 版本族判定（16001 分支逻辑） | 【已证】DF `IsForever=(ver>=16000 and ver<17000)` | — |

**API 探测策略**：登录后一次性构建能力表（存在性 + 首次调用 pcall 结果），之后按能力表选择通道与降级路径；不在每次比较中重复探测。

**Secret 值注意**：标注 `SecretArguments` 的 API（如 `C_TaskQuest.GetQuestZoneID`）只在调用侧污染（tainted）时返回 secret；本插件全部调用发生在普通插件上下文，且不把返回值传入安全框架/宏，无需特殊处理；但仍统一 pcall 包裹，防御该产品函数签名与上游的差异。

### 5.2 接入点设计（A1 / A2 伪代码）

**A1：包装源排序**

```lua
local module = DiscoverQuestModule()          -- §4.3 发现顺序
local orig = module.BuildQuestWatchInfos
module.BuildQuestWatchInfos = function(self)
  local infos = orig(self)                    -- 保留暴雪过滤与任务对象
  local ctx = Context.EnsureFresh()           -- 自校验缓存，见 §5.3
  for _, info in ipairs(infos) do
    local qid = (info.quest and info.quest.GetID and info.quest:GetID()) or info.questID
    info.__ttsKey = BuildSortKey(qid, ctx)    -- 额外字段，暴雪代码忽略
  end
  table.sort(infos, function(a, b) return Less(a.__ttsKey, b.__ttsKey) end)
  return infos
end
```

- 对 `infos` 元素形态做双兼容：`info.quest`（对象，现代）与 `info.questID`（标量，变体）。
- 比较器内部对数据获取全部 pcall + 默认值，保证永不抛错（AC-7）。
- `BuildQuestWatchInfos` 也会被手柄导航调用：排序幂等、无副作用，安全。
- 若模块实例方法已被其他插件包装：在其外层再包一层（顺序由加载顺序决定），仍有效；`/tts status` 展示包装链。

**A2：布局后重锚兜底**

```lua
hooksecurefunc(module, "Update", function(m)
  if not ShouldReorder(m) then return end      -- 顺序未变化 / 正在滑动 → 跳过或延迟
  local blocks, keys = {}, {}
  local b = m.firstBlock
  while b do
    keys[b] = SortKeyOfBlock(b) or engine.MakeKey(1, engine.UNKNOWN, nil, chainIndex)  -- 未判定组，不压过本图
    blocks[#blocks + 1] = b
    b = b.nextBlock
  end
  table.sort(blocks, function(x, y) return Less(keys[x], keys[y]) end)
  for i, blk in ipairs(blocks) do
    blk.prevBlock = blocks[i - 1]
    blk.nextBlock = blocks[i + 1]
    AnchorLikeBlizzard(m, blk, blocks[i - 1])  -- 复刻 AnchorBlock 数学：TOP/BOTTOM 0,-10；LEFT 20
  end
  m.firstBlock, m.lastBlock = blocks[1], blocks[#blocks]
end)
```

- `ShouldReorder`：比较新顺序与当前链顺序（逐块 questID 序列），相同则不动（AC-8）；`m:IsSliding()` 为真或编辑模式激活时推迟重锚（滑动 0.2s、编辑模式 0.5s 延迟重试），避免动画/拖动期间抖动。
- `AnchorLikeBlizzard` 复刻 `ObjectiveTrackerModuleMixin.AnchorBlock`：`headerHeight=25`、`fromHeaderOffsetY=-10`、`blockOffsetX=20`、`fromBlockOffsetY=-10`；首块锚 header，其余锚上一块。
- 只在 A1 不可用时启用；通过能力探测自动选择，不依赖用户配置。

**降级矩阵**

| 探测结果 | 行为 |
|---|---|
| `BuildQuestWatchInfos` 可包装 + questID 可取 | A1 主通道 |
| 无 A1，但 `firstBlock/nextBlock` + `LayoutBlock` 存在 | A2 兜底 |
| 两者皆无 | 只保留数据层与 `/tts` 诊断，禁用排序，明确提示（不改任何界面） |

### 5.3 刷新事件与节流

**事件处理分工**（原则：任务日志类事件交还给模块自身，我们只失效缓存；区域/等级类事件由我们触发重排）：

| 事件 | 处理 | MarkDirty？ |
|---|---|---|
| `QUEST_LOG_UPDATE` | 失效任务元数据缓存（等级/地图归属） | 否（模块自身已监听并会重排；避免双布局闪烁） |
| `QUEST_ACCEPTED` / `QUEST_REMOVED` | 失效缓存 | 否（模块自身处理；若模块未监听 REMOVED，兜底 `C_Timer.After(0.2)` 时检查链并必要时 MarkDirty） |
| `QUEST_WATCH_LIST_CHANGED`（若存在） | 失效缓存 | 否 |
| `ZONE_CHANGED_NEW_AREA` | 失效地图上下文 → 去抖 0.2s → 若 mapID 变化则 `module:MarkDirty()` | 是（去抖后） |
| `ZONE_CHANGED` / `ZONE_CHANGED_INDOORS` | 仅当 `C_Map.GetBestMapForUnit` 结果与上次不同才动作（对齐暴雪的 lastSortMapID 思路） | 是（有变化时） |
| `PLAYER_ENTERING_WORLD` | 重新发现模块（如未获取）、失效全部缓存、MarkDirty | 是 |
| `PLAYER_LEVEL_UP` | 失效难度缓存 → MarkDirty | 是 |
| 1.5s 周期轮询 | 只读 `C_Map.GetBestMapForUnit("player")`，与上次值不同才 `MarkStale` + 去抖重排；nil/0（加载/传送中）不触发 | 是（仅变化时） |

**周期轮询（无事件跨区兜底）**：玩家飞行/跑图跨区时客户端不保证触发区域事件，因此 `PLAYER_LOGIN` 后启动 1.5s 的 `C_Timer.After` 链；每次只比较 `C_Map.GetBestMapForUnit("player")`，不做任务遍历、不逐帧检查。地图 ID 变化时只调用 `QuestData:MarkStale()` 并进入既有 0.2s 去抖窗口；地图暂不可用（nil）不视为跨区，避免加载/传送时误失效。无 `C_Timer.After` 时回退到 `OnUpdate` 内的 1.5s 累加检查（仍在低频执行）；轮询本身不修改游戏状态。

**缓存与自校验（保证事件顺序无关）**：`Context.EnsureFresh()` 每次布局时做三项廉价校验——`bestMapID`、玩家等级（`UnitEffectiveLevel` 或 `UnitLevel`）、`C_QuestLog.GetNumQuestLogEntries()`——任一变化就重建上下文（本图任务集合、level/color 缓存）。这样即便我们的 `QUEST_LOG_UPDATE` 处理器排在模块事件处理器之后（注册顺序不可保证），下一次布局前也会自愈，不依赖事件先后。

**节流**：区域/等级类重排请求进入 0.2s 去抖窗口，窗口内合并；窗口结束后只在"排序输入实际变化"时调用 `module:MarkDirty()`。`BuildQuestWatchInfos` 每次布局 O(w log w)，w ≤ 25，无需进一步性能优化。

### 5.4 缓存设计

| 缓存 | 键 | 失效时机 | 备注 |
|---|---|---|---|
| 地图上下文（bestMapID、本图任务 set、父链） | 代际 | 区域事件、任务日志计数变化 | 构建一次含 1 次 `GetQuestsOnMap` |
| 任务难度等级 | questID | `PLAYER_LEVEL_UP`、代际变化 | 等级缩放任务随玩家等级变 |
| 颜色档位 | questID + 代际 | 同上 | 复用难度等级结果 |
| 任务 UI 地图归属 | questID | 代际变化 | `GetQuestUiMapID` 结果缓存 |
| 轮询地图基线 | 单值 | 不失效 | `PollMapChange` 每 1.5s 只比较 `C_Map.GetBestMapForUnit`；nil 不覆盖基线 |
| 观察列表快照 | — | 不缓存（A1 透传原函数结果） | 避免与暴雪重排竞争 |

内存规模：≤ 数百 questID 的小表，可忽略。

---

## 6. taint / secure 风险与兼容性

### 6.1 帧保护属性分析

- `ObjectiveTrackerFrame`、模块、任务块均为普通帧（非 secure），无条件保护；重排/重锚不触发 `ADDON_ACTION_BLOCKED`。
- 本插件不使用 `SecureActionButtonTemplate`、不注册 secure snippet、不写宏。
- `SetPoint`、表字段赋值（`nextBlock` 等）均为普通 Lua 操作。

### 6.2 操作面与禁止事项

允许：
- 包装实例方法（A1）；
- `hooksecurefunc` 监听 `Update`（A2）；
- `MarkDirty()` 请求重排；
- 读取 `C_*` 查询类 API。

禁止（防止 taint 与状态副作用）：
- 不调用 `C_QuestLog.AddQuestWatch/RemoveQuestWatch/SortQuestWatches`（改变游戏状态/观察列表）；
- 不修改 secure 模板、不改 `UIParent` 级受保护锚点、不 hook 受保护函数；
- 不把 API 返回值写入安全框架/宏参数；
- 不在战斗状态做任何创建/删除 frame 的操作（MVP 根本不创建可见 frame）。

### 6.3 Secret 值系统

现代客户端对标注 `SecretArguments` 的函数在 tainted 调用侧返回 secret 值。本插件调用面均为普通插件上下文且不进入安全执行路径；统一 pcall + 类型检查防御。若未来接入任何安全框架，再评估 secret 传播。

### 6.4 与其他插件协同

| 场景 | 处理 |
|---|---|
| 皮肤类插件（ElvUI/EllesmereUI 等） | A1 从源头排序，皮肤只改样式；若其包装了 `BuildQuestWatchInfos`，我们位于其外层/内层均可（排序幂等） |
| 拖拽重排类插件 | 若检测到用户手动拖拽（本客户端若存在此能力），提供 `paused` 开关：暂停自动排序，`/tts on` 恢复 |
| 手柄导航 | A1 自动生效；A2 已同步块链，读取顺序一致 |
| 其他追踪器增强 | 若其也 hook `Update` 且 A2 同时启用：以加载顺序决定叠加顺序，重复重锚幂等（同序不动） |
| 自定义 UI 全替换（隐藏 ObjectiveTrackerFrame） | 探测不到模块 → 安全禁用，不报错 |

---

## 7. 展示优化建议（不破坏默认观感的最小改动原则）

1. **纯顺序策略**：默认不新增任何可见元素、不改变颜色/字号/缩进/材质，仅在块链或 infos 顺序上动刀——这是与原生观感零差异的唯一保证。
2. **无动画重排**：A2 重锚不做补间动画；A1 走原生布局动画（与暴雪自身重排一致）。顺序未变化时绝不重锚（AC-8 无闪烁）。
3. **调试可视化（不影响正式观感）**：`/tts debug` 打开时，在每条任务标题后追加灰色小字 `[z c lv]` 排序键（复用标题文本，不新增帧）；`/tts debug` 关闭即恢复。仅用于验收与排障。
4. **可选分隔线（M4，默认关闭）**：在当前地图任务组与其余任务之间插入 1px 线（用模块块间隙实现，需微调下一块的锚点偏移）。因涉及布局数学耦合，默认不启用；若启用需重新验证 AC-5。
5. **不触碰**：header 计数、折叠状态、右键菜单、物品按钮、任务进度条、超追踪、路径点、编辑模式位置、Esc 面板行为。
6. **指令入口**：`/tts status|on|off|debug|verify|bench` 提供运行期诊断与回退，不引入任何常驻 UI。

---

## 8. 文件结构与模块划分

仓库（当前，v0.1.2）：

```
task-tracking-sort/                  # 工程根（非 git 仓库时亦可直接使用）
├── README.md                        # 项目说明、安装/命令/版本记录
├── docs/
│   └── DESIGN.md                    # 本方案
├── TaskTrackingSort/                # ← 安装时整体复制到 AddOns
│   ├── TaskTrackingSort.toc         # Interface 16001；SavedVariables: TaskTrackingSortDB
│   ├── Core.lua                     # ns 命名空间、DB 默认值、事件泵、/tts 命令、日志
│   ├── Compat.lua                   # 能力探测表（API 存在性/颜色血统/版本族）
│   ├── QuestData.lua                # 任务元数据层：等级、颜色档位、地图归属、标题；缓存与代际
│   ├── SortEngine.lua               # 纯比较器与排序键（无 WoW 帧依赖，可离线测试）
│   └── TrackerAdapter.lua           # 模块发现、A1 包装、A2 重锚、诊断输出
├── tests/
│   ├── test_sort_engine.lua         # 排序引擎离线单测
│   └── test_questdata_map.lua       # QuestData/SortEngine/TrackerAdapter 地图、颜色、区域轮询 mock 测试
└── dist/
    └── TaskTrackingSort-0.1.2.zip   # 可安装包（根目录 TaskTrackingSort/）
```

依赖方向：`Core → Compat → QuestData → SortEngine`，`TrackerAdapter` 依赖以上全部，反向无依赖（单向）。`SortEngine` 保持纯函数（输入 key 表，输出布尔），便于用 Lua 解释器做离线单元测试。

TOC 关键字段（拟）：

```
## Interface: 16001
## Title: TaskTrackingSort
## Title-zhCN: 任务追踪排序
## Notes-zhCN: 当前地图任务置顶，按难度颜色排序（灰→绿→黄→橙→红；未知排红后，停用最后）
## Version: 0.1.2
## SavedVariables: TaskTrackingSortDB
```

---

## 9. 开发里程碑

| 里程碑 | 内容 | 交付物 | 退出条件 |
|---|---|---|---|
| M0 方案定稿（本轮） | 本文档 + README | docs/DESIGN.md、README.md | 评审通过 |
| M1 实机探针 | 按 §10.2 清单在 16001 实机执行，记录能力表与追踪器内部结构 | 探针结果记录（回填本文档"待验"项） | 确认 A1/A2 通道与颜色血统 |
| M2 数据层 + 排序引擎 | Compat/QuestData/SortEngine + `/tts verify`、`/tts debug` | 可独立运行的排序键打印（不改追踪器） | 排序键输出符合 §3 验收 |
| M3 A1 接入 | TrackerAdapter A1 包装 + 事件泵 | 实机可见重排 | AC-1/2/3/6/8 通过 |
| M4 A2 兜底 + 配置 + 边缘情况 | A2 重锚、`respectBlizzardTopPriority`、`paused`、分隔线可选 | 完整插件 | AC-4/5/9 通过 |
| M5 验收与发布准备 | §10.3 全矩阵回归、打包 | 发布 zip + README 完善 | 全部 AC 通过 |

---

## 10. 测试与验收步骤

### 10.1 环境准备

1. 将 `TaskTrackingSort/` 复制到 `/Applications/World of Warcraft/_forever_/Interface/AddOns/`（Windows 为对应 `_forever_\Interface\AddOns`）；
2. 启动游戏，角色选择界面确认插件出现在"插件"列表且无过期提示（`Interface: 16001` 匹配）；
3. 进入游戏后执行 `/console scriptErrors 1`，此后任何 Lua 错误都会弹出；
4. 可选 taint 检查：`/console taintLog 1`，交互后查看客户端目录 `Logs/taint.log`；
5. `/reload` 验证 SavedVariables 与初始化无错。

### 10.2 M1 实机探针清单（进游戏逐条执行，记录输出）

```text
/run print("module:", QuestObjectiveTracker, type(QuestObjectiveTracker and QuestObjectiveTracker.BuildQuestWatchInfos), type(QuestObjectiveTracker and QuestObjectiveTracker.Update))
/run print("chain:", QuestObjectiveTracker and QuestObjectiveTracker.firstBlock ~= nil)
/run print("apis:", type(C_QuestLog.GetQuestsOnMap), type(GetQuestUiMapID), type(C_QuestLog.GetQuestDifficultyLevel), type(C_QuestLog.GetNumQuestWatches))
/run print("mapSignals:", type(C_QuestLog.IsOnMap), type(C_QuestLog.GetInfo), type(C_QuestLog.GetLogIndexForQuestID), type(GetQuestLogTitle))
/run local q = C_QuestLog.GetQuestIDForQuestWatchIndex(1) print("isOnMap:", q, C_QuestLog.IsOnMap and C_QuestLog.IsOnMap(q))
/run print("questCache:", type(QuestCache), QuestCache and type(QuestCache.Get))
/run print("map:", C_Map.GetBestMapForUnit("player"), GetZoneText(), GetSubZoneText())
/run print("zonePoll:", type(C_Map.GetBestMapForUnit), type(C_Timer), C_Timer and type(C_Timer.After), type(ObjectiveTrackerFrame) == "table" and type(ObjectiveTrackerFrame.IsInEditMode), type(EditModeManagerFrame), EditModeManagerFrame and type(EditModeManagerFrame.IsEditModeActive))
/run local c = GetQuestDifficultyColor(UnitLevel("player")) print("colorTable:", type(c) == "table", c and c.r, "modernPair:", QuestDifficultyColors and (QuestDifficultyColors.verydifficult ~= nil or QuestDifficultyColors.easy == nil))
/run for i = 1, C_QuestLog.GetNumQuestWatches() do local q = C_QuestLog.GetQuestIDForQuestWatchIndex(i) print(i, q, C_QuestLog.GetTitleForQuestID(q), C_QuestLog.GetQuestDifficultyLevel(q)) end
/run local n = C_QuestLog.GetNumQuestLogEntries() print("entries:", n)
/run local t = C_QuestLog.GetQuestsOnMap(C_Map.GetBestMapForUnit("player")) print("onMap:", t and #t)
```

辅助：`/framestack`（或 `/fstack`）鼠标悬停任务标题，确认块全局名与模块层级；`/dump QuestObjectiveTracker.settings.events` 确认事件表。

将输出回填 §5.1 的“【待验】”行，据此确定：颜色血统（现代/经典）、A1 是否可行、`C_QuestLog.IsOnMap`/`GetInfo`/`GetQuestUiMapID`/`GetQuestsOnMap` 是否可用，以及地图判定应以哪一级信号为主。

### 10.3 功能用例矩阵（M3+ 每轮回归）

| # | 场景 | 步骤 | 预期 |
|---|---|---|---|
| T1 | 本地图多色 | 站在 A 图，接 5 个不同颜色任务并观察 | 顺序符合 §3.5 规则 |
| T2 | 跨地图混合 | 同时观察 A 图与 B 图任务 | A 图全部在上 |
| T3 | 子区域/洞穴 | 进入 A 图子地图/洞穴 | 父图任务仍判定为当前地图（§3.2 规则 3） |
| T4 | 副本内 | 进入副本 | 副本任务置顶；无信号时降级仅颜色且 `/tts status` 说明 |
| T5 | 等级变化 | 升 1 级 | 颜色档位与顺序在下次布局更新 |
| T6 | 任务增删 | 接受/放弃/完成/交付各 1 次 | 列表正确更新，无报错 |
| T7 | 折叠与编辑模式 | 折叠/展开；编辑模式移动追踪器 | 状态保留，位置不漂移 |
| T8 | `/reload` | 重载界面 | 无报错，顺序立即正确 |
| T9 | 战斗内更新 | 战斗中接任务/区域变化 | 无报错、无受保护动作失败 |
| T10 | 手柄导航（若可用） | 手柄上下移动选择 | 选择顺序与视觉顺序一致 |
| T11 | 停用/恢复 | `/tts off` → `/tts on` | 立即还原/恢复排序，无残留 |
| T12 | 空状态 | 无观察任务/全部灰任务 | 不报错，行为合理 |
| T13 | 灰最优先 + 地区优先 | 本图灰任务与外图绿/黄/红任务同屏 | 本图灰整体在前；外图任意颜色不得压过本图任务 |
| T14 | 无事件跨区 | 飞行/跑图从 A 图进入 B 图，尽量不依赖任务日志事件 | ≤1.5s 内按 B 图重排；`/tts status` 显示区域轮询运行中 |
| T15 | 编辑模式/滑动动画 | 编辑模式移动追踪器；展开/滚动触发滑动 | 重锚被推迟，无任务块抖动；结束后顺序正确 |

### 10.4 性能与稳定性

- `/tts bench`：本地循环 1000 次比较/键构造，目标 < 5ms（far below frame budget）；
- 连续 30 分钟任务活动（区域切换 ≥ 10 次、接/交任务 ≥ 30 次）无错误、无明显卡顿；
- 内存：`/dump collectgarbage("count")` 前后对比，缓存增量 < 100KB。

---

## 11. 风险与回退方案

| # | 风险 | 概率/影响 | 缓解 | 回退 |
|---|---|---|---|---|
| R1 | 该官方产品对 UI 的定制/封装差异：1.60.1 是国服专属产品版本，其 UI 仍可能与本项目参照的上游 wow-ui-source 存在结构差异（如 `BuildQuestWatchInfos` 不存在/签名不同） | 中/高 | 按 §10.2 探针在 M1 实机验证；A2 兜底；能力探测自动选择 | 双通道均失败 → 安全禁用，仅诊断 |
| R2 | 颜色表键名为经典血统或混合 | 高/低 | 双方案身份比较 + RGB 兜底 + 公式回退 | 强制公式模式配置 |
| R3 | `GetQuestsOnMap`/`GetQuestUiMapID` 缺失或返回形态不符，地图判定退化 | 中/中 | `C_QuestLog.IsOnMap` → `GetInfo().isOnMap` → 旧 `isOnMap` → UI 地图多级层级 → TaskQuest zone → 集合正向补充；缺席不判负 | 仍有确认信号时正常分组；全部缺失时降级仅颜色排序（仍满足核心需求之一） |
| R4 | 与皮肤/拖拽类插件冲突 | 中/低 | A1 源头排序兼容性最好；检测冲突时提示并可暂停 | `/tts off` 全量还原 |
| R5 | 事件顺序不确定导致一次布局滞后 | 中/低 | `EnsureFresh` 自校验（地图/等级/任务数） | 下一次布局自愈；无需用户操作 |
| R6 | 重排引发视觉闪烁 | 低/中 | 顺序未变不重锚；滑动中延迟重试；A1 走原生布局动画 | 切换纯 A1 或关闭 A2 |
| R7 | taint 报错（未来客户端收紧安全策略） | 低/高 | 全程普通帧 + 不触安全路径 + 禁止事项清单 | 移除钩子，`/reload` 即恢复原版 |
| R8 | 暴雪自身 `SortQuestWatches` 与我们的排序“打架” | 低/低 | 我们不写观察列表，A1 在序号生成后重排，语义隔离 | 无需处理（设计上已解耦） |

**回退操作（用户视角）**：

1. 临时：`/tts off`（恢复原函数引用，立即回到暴雪排序）；`/tts on` 恢复。
2. 彻底：退出游戏，删除 `_forever_/Interface/AddOns/TaskTrackingSort/`，或在角色选择界面取消勾选插件；无需清理 SavedVariables（删除 `WTF/.../SavedVariables/TaskTrackingSort.lua` 可选）。
3. 排查：`/console scriptErrors 1` + `/tts status` + `/tts debug`；taint 场景加 `/console taintLog 1`。

---

## 12. 决策记录（ADR 摘要）

- **ADR-1**：采用面板内重排（方案 A），不自建追踪器——排序需求不应重写渲染层。
- **ADR-2**：排序键默认严格执行需求（当前地图优先于暴雪 Calling/override 置顶）；尊重暴雪优先级的模式作为可选配置。
- **ADR-3**：不依赖静态任务数据库，全部运行时 API + 缓存——该产品 UI 定制差异下更稳、零数据维护。
- **ADR-4**：A1（源排序拦截）为主、A2（布局后重锚）为兜底；以能力探测自动选择，用户无感。
- **ADR-5**：不调用任何改变观察列表/游戏状态的 API；只读数据 + 非安全帧操作。

---

## 13. 附录

### A. 本机证据索引（只读）

- `/Applications/World of Warcraft/_forever_/Interface/AddOns/DungeonsForever/DungeonsForever.toc` — `## Interface` 含 16001/120005/120100 → 16001 与零售 12.x 代码族同源佐证（间接证据，实际结构以 M1 探针为准）。
- `.../DungeonsForever/Core/Core.lua` — `local ver = select(4, GetBuildInfo())`；`ns.IsForever = (ver >= 16000 and ver < 17000)`。
- `.../DungeonsForever/Core/DungeonUI.lua` — `DG.QLFn/QLCall`（C_QuestLog 探测 + pcall）；`DG.QuestLevel` 调 `C_QuestLog.GetQuestDifficultyLevel`；`DG.DifficultyColor` 兼容颜色表与旧三元返回；`DG.QuestLink` 回退 `|Hquest:id:level|h`。
- `.../DungeonsForever/Core/MapUI.lua` — `GetQuestDifficultyColor` 返回颜色表（`c.r`）。
- `.../DungeonsForever/Core/ZoneHint.lua` — `C_Map.GetBestMapForUnit("player")`（pcall）。
- `/Applications/World of Warcraft/_forever_/WTF/Config.wtf` — `CACHE-WQST-QuestV2RecordCount`（现代客户端特征）。

### B. 上游源码证据（wow-ui-source live@440c243e）

- `Blizzard_ObjectiveTracker/Blizzard_QuestObjectiveTracker.lua` — `settings.events`、`LayoutContents`、`BuildQuestWatchInfos`、`CompareQuestWatchInfos`、`UpdateSingle`（`block.id = questID`）、`ShouldDisplayQuest`。
- `Blizzard_ObjectiveTracker/Blizzard_ObjectiveTrackerModule.lua` — `usedBlocks`、`GetBlock`、`LayoutBlock/AnchorBlock`（`headerHeight=25`、`blockOffsetX=20`、`fromHeaderOffsetY=-10`、`fromBlockOffsetY=-10`）、`BeginLayout/EndLayout`、`MarkDirty`、`firstBlock/nextBlock`。
- `Blizzard_ObjectiveTracker/Blizzard_ObjectiveTracker.lua` — `ZONE_CHANGED_NEW_AREA/ZONE_CHANGED → C_QuestLog.SortQuestWatches()`；SmartNavigation 使用 `BuildQuestWatchInfos/firstBlock`。
- `Blizzard_ObjectiveTracker/Blizzard_ObjectiveTrackerManager.lua` — `Init` 经 `EventUtil.ContinueAfterAllEvents(PLAYER_ENTERING_WORLD, VARIABLES_LOADED)`；`orderedModules` 含 `QuestObjectiveTracker`。
- `Blizzard_FrameXMLUtil/Mainline/DifficultyUtil.lua` — 难度阈值（≥5 红、≥3 橙、≥-4 黄、`-diff ≤ UnitQuestTrivialLevelRange` 绿、否则灰）；`SetQuestTitleLevelAndDifficultyColor`。
- `Blizzard_SharedMapDataProviders/QuestDataProvider.lua` — `C_QuestLog.GetQuestsOnMap(mapID)` 返回 `{questID, x, y, isMapIndicatorQuest}`；`GetQuestUiMapID(questID) == mapID` 过滤语义。
- 文档侧：`C_TaskQuest.GetQuestZoneID`（MayReturnNothing）、`C_QuestLog.GetQuestsOnMap`、`C_QuestLog.GetQuestDifficultyLevel`（QuestLogDocumentation）。

### C. 待实机确认清单（16001）

1. `QuestObjectiveTracker` 全局是否存在；`BuildQuestWatchInfos/EnumQuestWatchData/UpdateSingle` 方法名与形态（对象风格）。
2. `QuestCache` 是否可用及任务对象方法集合。
3. `C_QuestLog.GetQuestsOnMap`、`GetQuestUiMapID` 是否存在及返回字段。
4. `C_QuestLog.IsOnMap`、`C_QuestLog.GetInfo().isOnMap`、`C_QuestLog.GetLogIndexForQuestID` 的返回形态（布尔/多返回值）。
5. 观察列表 API（`GetNumQuestWatches/GetQuestIDForQuestWatchIndex`）可用性。
6. `QUEST_WATCH_LIST_CHANGED` 是否触发（vs 旧 `QUEST_WATCH_UPDATE`）。
7. 颜色表键名血统（现代/经典）与 `GetQuestDifficultyColor` 返回形态。
8. Blizzard_ObjectiveTracker 的加载方式（登录即载 vs LoD）对钩子时机的影响。
9. 是否内置拖拽重排/自定义排序 UI（决定 `paused` 开关的默认值）。
