# TaskTrackingSort 技术方案（《魔兽世界：无限》/ 1.60.1.71309 / Interface 16001）

| 项目 | 内容 |
|---|---|
| 文档状态 | M0 方案定稿；2026-12-22 同步到 v0.1.6（零 MarkDirty / 纯视觉恢复 + 选中超级追踪任务置顶） |
| 日期 | 2026-12-08（2026-12-18 更新 v0.1.4；2026-12-19 更新 v0.1.5；2026-12-22 更新 v0.1.6） |
| 适用客户端 | 官方正版授权的《魔兽世界：无限》（WoW: Forever）国服客户端，wowf 产品线 1.60.1.71309，插件接口号 `Interface: 16001`，现代 `C_*` API + Lua 5.1 子集 |
| 插件目录名 | `TaskTrackingSort`（中文显示名「任务追踪排序」） |
| 项目硬约束 | 合规与安全底线（暴雪插件政策、文件边界、零 taint、只读测试），见 §2，不可协商 |
| 上游结构基线 | Gethe/wow-ui-source，分支 `live`，commit `440c243e015489ff216f2f57a92530ee10643c2d`（参照零售 12.x 代码族；1.60.1 为国服专属产品版本，其 UI 可能与该上游存在结构差异，需按 §10.2 探针实机复核） |

---

## 1. 背景与目标

### 1.1 背景

官方任务追踪面板（ObjectiveTrackerFrame）的任务排序由暴雪内部逻辑决定：默认按"是否 Calling → 是否 overrideSortOrder → 观察（watch）顺序"，且进入新区域时客户端会调用 `C_QuestLog.SortQuestWatches()` 按暴雪自己的规则重排观察列表。玩家进入一张地图后，往往要在一长串混有外地图任务的列表里手工寻找"本地图、低难度"的任务，效率很低。

### 1.2 功能需求（用户原文要点）

1. **选中（超级追踪）的任务默认排在最上方**（通过只读 `C_SuperTrack.GetSuperTrackedQuestID()` 判定，监听 `SUPER_TRACKING_CHANGED` 刷新）；
2. 进入一张地图/区域后，**当前地点可做的任务排在最上方**（选中任务除外，其永远第一）；
3. 其余任务按任务优先级排序：默认按**难度颜色 灰 → 绿 → 黄 → 橙 → 红**排序（灰色最优先；未知颜色排在红之后，停用最后，见 §3.3）；同色内需定义次级排序。

### 1.3 非目标（Scope 边界）

- 不修改任务日志界面、不改任务接受/放弃/交付逻辑，不改变任何游戏状态（不调用 `AddQuestWatch/RemoveQuestWatch/SortQuestWatches` 改变观察列表本身）。
- 不做地图插件、任务数据库（Questie 类）或导航增强。
- 不重绘默认追踪器的视觉（字体、材质、动画、编辑模式位置均保持原样）。
- MVP 不覆盖 Campaign（战役）、World Quest（世界任务）、Bonus Objective 模块的排序；只处理 Quests 模块（可后续扩展，见 §9 M4）。
- 不承诺支持除 16001 外的其他客户端版本；其他版本仅做"探测失败安全禁用"。

### 1.4 验收总纲（AC）

| 编号 | 验收标准 |
|---|---|
| AC-1 | 选中（超级追踪）任务恒排第一；其余任务中，当前地图可做任务全部排在非当前地图任务之前（同一时刻可逐项检查） |
| AC-2 | 当前地图任务组内部按颜色优先级：灰 < 绿 < 黄 < 橙 < 红；未知颜色排在红之后；停用（disabled）最后 |
| AC-3 | 同色内：难度等级升序；等级相同按任务 ID 升序，结果确定、可复现 |
| AC-4 | 未知颜色 / 信息缺失任务的归位符合 §3.3、§3.6 的定义，不得报错 |
| AC-5 | 除顺序外视觉零变化：header、计数、折叠、右键菜单、物品按钮、超追踪、动画、编辑模式锚点均与原版一致 |
| AC-6 | 刷新及时性：区域事件后在一次布局内生效（含 ≤0.25s 去抖）；无事件跨区移动由 ≤1.5s 低频轮询兜底；等级变化后下一次布局生效；任务增删后至少下一次布局生效 |
| AC-7 | 无 Lua 报错（`/console scriptErrors 1`）；无 taint 相关报错或受保护动作失败 |
| AC-8 | 排序确定性：同一输入两次结果完全一致；无实质顺序变化时不得触发额外重排（无闪烁） |
| AC-9 | 回退可用：`/tts off` 恢复暴雪原生视觉顺序（纯视觉恢复，不调用 `MarkDirty`/`Update`）；删除插件目录后行为完全回到原版 |
| AC-10 | 合规与安全硬约束（§2）全部满足，发布门禁（§2.5）检查通过 |
| AC-11 | 选中（超级追踪）变化（切换/取消）后下一次刷新即置顶/归位，且不写观察列表、不调用 `MarkDirty` |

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
- 不覆盖/改写暴雪函数、模块字段或全局变量（禁止直接替换 `BuildQuestWatchInfos` / `CheckCachedBlocks` / `UpdateLayoutInfo` / `InvokeOnAnyEditModeSystemAnchorChanged` 等）；**完全不使用 `hooksecurefunc`**，允许的接入方式只有只读观察与插件自身 `C_Timer.After` 普通上下文调度。
- 插件代码绝不在 EditMode 的 `secureexecuterange` / 布局回调栈内同步执行；编辑模式期间完全推迟/跳过重排/刷新/轮询，退出后由插件自身的低频视觉 watch 在普通上下文调度下一帧恢复。
- 不读写受保护或 secret 值（不访问 aura API，不把 API 返回值写入安全框架/宏）。能力/API 缺失或运行异常时按 A2 → 静默禁用自动降级（连续异常 ≥3 次静默停用），事件与去抖入口全部 `pcall` 兜底，绝不抛出未捕获错误、绝不中断游戏 UI（对应 AC-7）。
- **零 `MarkDirty`、零 `module.Update`、不写模块/块字段**：不调用 `pcall(module.MarkDirty, module)`（`MarkDirty` 会写 `isDirty` 并调度 Blizzard `DirtiableMixin` 的 `dirtyCallback`，使 `module` 表被插件污染，导致随后 Blizzard 自己的 `Update → LayoutContents → ShouldShowMawBuffs → GetAuraDataByIndex` 在 secret 访问上因 `Lua Taint: TaskTrackingSort` 报错）；停用/编辑模式退出的原生顺序恢复也只做纯视觉重锚（`RestoreNativeVisualOrder`），不触碰模块表。
- 诊断仅驻留内存（`/tts status`），不写日志文件；不修改任何 CVar。

### 2.4 测试验证：只读探针

- M1/M3–M5 的所有验证只使用只读探针（`/run print(...)`、`/fstack`、`/tts status|debug|verify`）读取状态；探针不得写入游戏状态（不自动接/交/放弃任务、不改观察列表、不改 CVar、不改追踪器折叠/位置等设置）。
- 测试期间游戏状态的任何变化只能来自测试者手动正常游玩操作。

### 2.5 发布门禁（硬约束落地检查）

| 硬约束 | 检查方式 | 门禁节点 |
|---|---|---|
| 合规功能边界 | 功能清单评审；确认无网络/自动化/内存读写代码 | M5 发布前 |
| 文件边界 | 安装/卸载演练：仅插件目录增减；客户端文件哈希比对（只读）确认无改动 | M5 发布前 |
| 运行期安全 | `/console scriptErrors 1` 全矩阵回归 + 降级演练（模拟 `C_Timer.After` 不可用/模块结构不符）+ 角色升级/编辑模式开关/移动/`/reload` 回归 + 可选 taintLog | M3–M5 |
| 只读探针 | 审核探针脚本仅含读取调用 | M1、M5 |

---

## 3. 排序规则精确定义

### 3.1 术语

- **当前地图（current map）**：`C_Map.GetBestMapForUnit("player")` 返回的 mapID 所代表的区域；在副本/地下堡内即副本地图。
- **当前地图可做任务**：任务归属地图被判定为"当前地图"（判定算法见 §3.2），且未完成或已完成但可交（追踪器本身已做显示过滤，我们不额外过滤）。
- **难度等级（difficultyLevel）**：`C_QuestLog.GetQuestDifficultyLevel(questID)` 的返回值——即客户端用于渲染难度颜色的等级（对等级缩放任务，客户端内部折算到玩家等效等级）。
- **难度颜色档位（colorRank）**：由客户端的 `GetQuestDifficultyColor` 结果（颜色表身份/近似 RGB）映射到固定档位，见 §3.3。
- **选中（超级追踪）任务（selected）**：`C_SuperTrack.GetSuperTrackedQuestID()` 返回的当前超级追踪任务 ID（0.1.6 新增，只读）；对应任务块 `selected = true`，恒排第一。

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

排序键为六元组（0.1.6：`selected` 与可选 `prio` 为前置键），严格按序比较（`selected` 永远第一，其后才是暴雪可选优先级与地区分组；地区分组永远先于颜色）：

```lua
-- 伪代码：键构造
-- selected: true=当前超级追踪（选中）任务，false=其余
-- zone: 0=确认本图，1=未判定/无法解析，2=确认外图
-- color: 1=灰，2=绿，3=黄，4=橙，5=红，6=未知，7=disabled
-- prio: 仅 respectBlizzardTopPriority=true 时有意义（calling/overridesSortOrder），默认 0
key(quest) = {
  selected = (questID == superTrackedQuestID),   -- 第 1 键：true 在前（恒置顶）
  prio  = blizzardTopPriority(quest),            -- 第 2 键：默认关闭时为 0（可选）
  zone  = currentMapState(quest),                -- 第 3 键：本图 → 未判定 → 外图
  color = colorRank(quest),                      -- 第 4 键：组内 灰→绿→黄→橙→红，未知/disabled 在后
  level = difficultyLevel(quest) or math.huge,   -- 第 5 键：升序（同色内由易到难）
  id    = questID,                               -- 第 6 键：升序（保证全序、结果确定）
}

-- 伪代码：比较器（必须构成严格全序，禁止相等返回 true）
less(a, b):
  if a.selected ~= b.selected then return a.selected end   -- true 在前
  if a.prio ~= b.prio then return a.prio < b.prio end
  if a.zone  ~= b.zone  then return a.zone  < b.zone  end
  if a.color ~= b.color then return a.color < b.color end
  if a.level ~= b.level then return a.level < b.level end
  return a.id < b.id
```

**组合语义**：`selected` 是最高优先级，选中任务无论地区/颜色/等级恒排第一；其余任务中 `zone` 是第一个有效排序键，只有在同一 `zone` 组内才比较 `color`。所以“选中任务”压过“本图灰任务”，“本图灰任务”压过“外图绿/黄/红任务”，不会出现全局纯颜色排序。实现中 `zone` 不再用 `isCurrentMap and 0 or 1` 的二值写法，而是保留三态：`0` 本图、`1` 未判定、`2` 外图。

实现注意：Lua 5.1 的 `table.sort` 不稳定，第 6 键（唯一 ID）确保任意输入下输出确定（AC-8）；`KeysEqual` 同步比较 `selected`/`prio`，`QuestData` 的 `QuickSignature`/`EnsureFresh` 把超级追踪 ID 纳入签名，`SUPER_TRACKING_CHANGED` 触发去抖刷新。

**同色内次级排序建议（默认）**：难度等级升序 → 任务 ID 升序。
- 等级升序 = 同色内继续"由易到难"，与主需求语义一致；
- 任务 ID 升序作为确定性尾键，避免不稳定排序导致抖动；
- 可配置备选（默认关闭，M4 提供）：按任务名 UTF-8 字节序、按观察序号；不默认使用观察序号，因为它会被暴雪 `SortQuestWatches()` 改写，不稳定。

**暴雪特殊优先级（Calling / overridesSortOrder）处理**：默认**让位于本需求**（`selected` → 当前地图 → 颜色）；配置项 `respectBlizzardTopPriority`（默认 `false`）开启后，在 `selected` 之后、zone 键之前插入 calling/overridesSortOrder 优先级（`prio`），尊重暴雪置顶语义。二者行为都写入验收（AC-1 默认口径）。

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
| H | M | 黄 | 61 |（当前选中/超级追踪） |

排序结果：`H(选中·黄) → D(灰) → F(绿) → C(黄) → B(橙) → E(红) → G(未知) → A(其他地图·绿)`。

注意：选中任务恒排第一（即使颜色更“难”）；其他地图的任务不会因为颜色更“简单”而排到本图任务之前；本图灰任务也整体先于外图绿任务。

### 3.6 特殊状态处理

- 自动弹出的任务弹窗块（AutoQuestPopup 系）不属于任务模块正文排序对象，固定在原槽位（A2 视觉重排时非任务块保持原槽位，见 §5.2）。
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
6. **暴雪自己的区域重排**：`ObjectiveTrackerFrameMixin.OnEvent` 在 `ZONE_CHANGED_NEW_AREA` 直接调用 `C_QuestLog.SortQuestWatches()`；在 `ZONE_CHANGED` 时比较 `C_Map.GetBestMapForUnit` 与 `lastSortMapID` 再调用。**该行为只改观察序号，不改变我们的接入点语义**——0.1.6 的 A2 只读取原生块链做视觉重排，不写观察列表、不改块链，与它天然不冲突。
7. **手柄导航**：SmartNavigation 的 `UpdateSmartNavigationOverrides` 同样使用 `QuestObjectiveTracker.firstBlock` 与 `BuildQuestWatchInfos()`——A2 不覆盖 `BuildQuestWatchInfos`、不改 `firstBlock→nextBlock` 链，因此手柄读取原生顺序；视觉顺序仅通过块锚点体现（0.1.6 取舍）。
8. **EditMode 安全链路（0.1.4 实机证据，0.1.5/0.1.6 沿用约束）**：`EditModeManager` 的 `UpdateLayoutInfo` 与 `OnUpdate` 两处入口都会汇聚到 `InvokeOnAnyEditModeSystemAnchorChanged`，通过 `pcall(function() secureexecuterange(self.registeredSystemFrames, ... systemFrame:OnAnyEditModeSystemAnchorChanged()) end)` 同步调用 ObjectiveTracker 系统回调 → `ObjectiveTrackerFrame:Update → module.Update`。因此 `module.Update` 的同步调用栈属于安全执行上下文，插件不得在其中同步执行任何插件代码（包括 `hooksecurefunc` 回调本身），详见 §6.5。
9. **角色升级链路（0.1.5 实机证据）**：`PLAYER_LEVEL_UP` 触发后插件 `MarkStale → RequestRefresh` 刷新等级/难度颜色；Blizzard 自身的布局刷新在 EditMode/系统回调路径中同样可能经 `secureexecuterange` 同步调用 `ObjectiveTrackerFrame:Update → module.Update`。若插件仍挂有 Update hook，其回调在安全栈内执行即 taint 随后同链路访问 secret aura 的 `GetAuraDataByIndex`，导致升级后约 39ms 弹错。
10. **`DirtiableMixin` 污染链路（0.1.6 实机证据）**：模块 `Update` 由 `MixinUtil.lua:341` 的 dirtyCallback 触发；若插件调用过 `module.MarkDirty`（即使 `pcall` 包裹），会写 `module.isDirty` 并调度 dirtyCallback，把模块表与调度上下文标记为受 `TaskTrackingSort` 污染；随后 Blizzard 安全链执行 `ObjectiveTrackerFrame:Update → ScenarioObjectiveTracker:LayoutContents → ShouldShowMawBuffs → GetAuraDataByIndex` 时即报 `Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`。故 0.1.6 起全插件零 `MarkDirty`。详见 §6.5。

### 4.2 能否安全重排？

结论：**可以**，理由：

- ObjectiveTrackerFrame 整棵帧树均非受保护帧（无 `SecureActionButtonTemplate`/secure snippet 参与任务块），`SetPoint` 属于普通 Lua 帧操作，不触发保护限制；
- 但 ObjectiveTracker 是 EditMode 注册系统：打开/关闭编辑模式时 Blizzard 的 `InvokeOnAnyEditModeSystemAnchorChanged` 通过 `secureexecuterange` 同步调用 `ObjectiveTrackerFrame:Update`（§6.5）。因此插件绝不能覆盖 `Update` 链路中的暴雪方法，也不能在 `Update` 同步栈内执行任何插件代码（包括 `hooksecurefunc` 回调），也不能调用会写模块表/调度 Blizzard dirtyCallback 的 `MarkDirty`；0.1.6 完全不使用 hook、不调用 `MarkDirty`/`module.Update`、不写模块/块字段，仅由自身 0.5s 视觉 watch 在普通上下文调度，并在编辑模式期间完全跳过。
- 任务块的 `id` 即 questID，模块复用与清理逻辑依赖 `usedBlocks` 表与原生 `firstBlock→nextBlock` 链；A2 不修改原生链与端点字段，只调整块的视觉锚点（`TOP`/`LEFT`/`RIGHT`）。
- 视觉顺序由块锚点决定；手柄导航等读取原生链的消费者仍按暴雪原生顺序（A2 的已知取舍）。

### 4.3 方案对比

| 维度 | A. 拦截/重排默认追踪器任务列表 | B. 隐藏默认任务模块并自建追踪器 | C. 混合（隐藏部分 + 自建/复用） |
|---|---|---|---|
| 改动面 | 小：一次布局后视觉重锚（A2，现行 0.1.6 唯一通道） | 大：完整复刻任务行渲染、进度条、物品按钮、路径、计时器、超追踪、动画、编辑模式、手柄导航 | 中偏大：两套状态需同步 |
| 视觉/交互一致性 | 100% 原生 | 需长期对齐，极易漂移 | 部分漂移 |
| 隐藏默认模块的额外风险 | 无 | 需对抗模块自身 Show/布局逻辑，且 Campaign 等相邻模块联动未知 | 同左，局部存在 |
| 产品 UI 定制/封装差异风险 | 集中在单一函数/布局阶段，可探测降级 | 任何渲染细节变化都破坏体验 | 面更大 |
| 维护成本 | 低 | 高 | 中高 |
| 与皮肤类插件兼容 | 好（A2 不覆盖暴雪方法/字段，只调整块视觉锚点；皮肤只改样式） | 差（自建帧不受皮肤管理） | 中 |
| 结论 | **推荐（主方案）** | 不推荐 | 作为后续可选（M4+） |

**推荐方案 A（现行 0.1.6：仅 A2 布局后视觉重排，无任何 hook，零 MarkDirty，不写模块/块字段）**：

- 不注册 `hooksecurefunc`、不替换 `module.Update`；`InstallA2(module)` 只读校验 `module.Update`、`AnchorBlock`/`LayoutBlock` 与 `C_Timer.After` 可用后记录模块。由插件自身 `StartVisualWatch()` 建立 0.5s 的 `C_Timer.After` 低频链，每 tick 调用 `TickVisualWatch()`：仅在普通插件上下文运行，编辑模式中记录 `editModeWasActive` 后直接返回；非编辑模式且启用、通道 A2、无 pending/a2Retry 时 `ScheduleReorderRetry(module, 0)`，下一帧 `RunReorderGuarded → ReorderBlocks` 按视觉幂等决定是否重锚。
- `ReorderBlocks` 在非编辑模式且启用时，只读原生 `firstBlock → nextBlock` 链收集块，按块 `id`（questID）使用 §3.4 六元排序键排序（`SortEngine.Compare`，选中/超级追踪任务恒第一）；非任务块（如 AutoQuestPopUp 字符串 id）固定原槽位；仅在视觉顺序变化时执行重排。
- 重排前做视觉幂等检测（各块 `TOP` 锚点已满足期望顺序则直接返回）；否则先统一 `pcall(blk.ClearAllPoints)`，逐块做 `WouldCreateAnchorCycle` 环检测（拒绝自锚/环锚），再 `AnchorBlockSafely` 用 `pcall` 设置 `TOP`/`LEFT`/`RIGHT` 锚点。不写 `blk.prevBlock/nextBlock`，也不写 `module.firstBlock/lastBlock`。
- 编辑模式期间所有入口（watch tick、去抖回执、延迟重试、刷新、轮询）完全跳过；退出编辑模式后由下一次 watch tick 调度下一帧恢复视觉排序。编辑模式中 `/tts off` 只设 `restoreNativeOnExit=true`，退出后由 watch 调用 `RestoreNativeVisualOrder`（或 `ScheduleRestoreRetry(0.2)` 待滑动/cached 结束后重试）纯视觉恢复原生顺序，**不调用 `MarkDirty`**。
- 滑动动画或活跃 cached 期间不重锚，安排 0.2s 延迟重试（编辑模式中到期重试跳过且不再安排新重试）。
- 角色升级/跨区/超级追踪变化触发 `RequestRefresh` 0.2s 去抖：回调整体 `pcall` + `noteError`，在签名变化时只调用 `ScheduleReorderRetry(module, 0)` 由下一帧纯视觉重排，**不调用 `MarkDirty` 也不调用 `module.Update`**。事件泵 `OnEvent` 以 `pcall(handleEvent, event, arg1)` 包裹，异常记录 `ns.lastEventError` 不向客户端冒泡。

**为什么 0.1.5 彻底移除 hooksecurefunc**：0.1.4 已移除 0.1.3 的 A1 覆盖（`BuildQuestWatchInfos` / `CheckCachedBlocks`），并让 `hooksecurefunc(module, "Update", ...)` 回调体只做 `C_Timer.After(0, onDeferred)`；但 2026-12-18 21:23:49.439 角色升级（技能 250→255）后 39ms 仍出现 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`，栈为 `secureexecuterange → InvokeOnAnyEditModeSystemAnchorChanged → UpdateLayoutInfo/OnUpdate → ObjectiveTrackerFrame:Update → module.Update`。原因正是安全链路同步调用 `module.Update` 时**同步执行了 hook 回调本身**，回调进入 Lua 即 taint 安全上下文，随后同链路访问 secret aura 报错。故 0.1.5 不再注册任何 hook，插件代码只存在于自己的 `C_Timer.After` 普通上下文回调中。

**为什么 0.1.6 进一步移除全部 MarkDirty（实机证据）**：0.1.5 已无 `hooksecurefunc`，但 2026-12-22 12:56:03 角色升级瞬间仍复现同一条 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`，并出现两条栈：① `secureexecuterange ← pcall ← InvokeOnAnyEditModeSystemAnchorChanged ← UpdateLayoutInfo ← EditModeManager.lua:206 (PLAYER_SPECIALIZATION_CHANGED)`；② `ShouldShowMawBuffs ← ScenarioObjectiveTracker:LayoutContents ← ObjectiveTrackerModule:Update ← ObjectiveTrackerContainer:Update ← Blizzard_ObjectiveTracker.lua:70 ← MixinUtil.lua:341 dirtyCallback`。根因有两层：a) 实机安装目录仍是 0.1.4（含 `hooksecurefunc`），需用户手动全量替换为 0.1.6；b) 0.1.5 的 `TrackerAdapter` 仍有 3 处 `pcall(module.MarkDirty, module)`（watch 停用恢复、`RequestRefresh` 签名变化、`SetEnabled(false)`）——`MarkDirty` 会写 `isDirty` 并调度 Blizzard `DirtiableMixin` dirtyCallback，使模块表/调度链带上 `TaskTrackingSort` 污染，Blizzard 自己随后的 `Update → LayoutContents → ShouldShowMawBuffs → GetAuraDataByIndex` 因而报错。故 0.1.6 全插件零 `MarkDirty`、零 `hooksecurefunc`、零 `module.Update`、不写模块/块字段：停用/编辑模式退出改为纯视觉 `RestoreNativeVisualOrder`（动画/cached 期间 `ScheduleRestoreRetry(0.2)`），刷新只做自身下一帧视觉重排；同时新增选中超级追踪任务置顶。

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
| `C_SuperTrack.GetSuperTrackedQuestID()` | 选中（超级追踪）任务 ID，用于排序第 1 键 `selected` | 【待验】16001 客户端超级追踪 API（只读；与 `SUPER_TRACKING_CHANGED` 配套） | 缺失/返回 0 或非数字 → 无选中（`selected=false`），退回地区→颜色排序 |
| `C_QuestLog.GetNumQuestWatches()` / `GetQuestIDForQuestWatchIndex(i)` | 观察列表枚举（0.1.6 A2 不参与排序，仅 `/tts verify` 等诊断只读使用） | 【上游】 | 缺失不影响排序；任务块来自原生 `firstBlock → nextBlock` 链 |
| `QuestCache:Get(questID)` | 现代任务对象（`IsCalling/overridesSortOrder` 等） | 【上游】 | 缺失 → 视为无特殊标记；仅影响可选优先级键 |
| `GetQuestLogTitle(i)`（旧） | 兜底 `isOnMap` / 等级 | 【待验】旧接口在 12.x 系是否保留 | 缺失 → 无影响；存在时始终作为独立兜底，不因现代 API 存在而禁用 |
| `C_QuestLog.SortQuestWatches()` | 暴雪自身区域重排（**不调用**） | 【上游】追踪器自身行为 | — |
| `GetBuildInfo()` | 版本族判定（16001 分支逻辑） | 【已证】DF `IsForever=(ver>=16000 and ver<17000)` | — |

**API 探测策略**：登录后一次性构建能力表（存在性 + 首次调用 pcall 结果），之后按能力表选择通道与降级路径；不在每次比较中重复探测。

**Secret 值注意**：标注 `SecretArguments` 的 API（如 `C_TaskQuest.GetQuestZoneID`）只在调用侧污染（tainted）时返回 secret。0.1.6 明确不读取/不写入任何 secret 或受保护值（不调用任何 aura API）；插件全部调用发生在延迟后的普通插件上下文，且不把返回值传入安全框架/宏；但仍统一 pcall 包裹，防御该产品函数签名与上游的差异。

### 5.2 接入点设计（0.1.6：仅 A2 布局后视觉重排，无任何 hook，零 MarkDirty，不写模块/块字段）

**唯一通道 A2：插件自身 0.5s 低频视觉 watch + 下一帧视觉重锚；停用/编辑模式退出用纯视觉 `RestoreNativeVisualOrder` 恢复原生顺序**

```lua
-- TryInstall：发现实例模块后只读校验并记录模块；不 hook、不改任何暴雪方法/字段
function Adapter:InstallA2(module)
  if type(module) ~= "table" or type(module.Update) ~= "function" then return false end
  if type(module.AnchorBlock) ~= "function" and type(module.LayoutBlock) ~= "function" then return false end
  if type(C_Timer) ~= "table" or type(C_Timer.After) ~= "function" then return false end
  if self.a2Module == module then return true end
  self.a2Module = module
  return true
end
-- 接入成功后：StartVisualWatch() + RequestRefresh("install-A2")

-- 插件自身低频 watch（0.5s，普通插件上下文；不进入 Blizzard Update 栈）
function Adapter:TickVisualWatch()
  if isEditModeActive() then self.editModeWasActive = true; return false end
  self.editModeWasActive = false
  if self.channel ~= "A2" or self.autoDisabled or not self.installed then return false end
  local module = self.module
  if type(module) ~= "table" then return false end
  if not (ns.db and ns.db.enabled) then
    if self.restoreNativeOnExit and not self.restoreRetry then
      local ok, restored = pcall(self.RestoreNativeVisualOrder, self, module)
      if ok and restored then self.restoreNativeOnExit = false end
    end
    return false -- 停用态：纯视觉恢复原生顺序，不调用 MarkDirty/Update
  end
  self.restoreNativeOnExit = false
  if self.pending or self.a2Retry then return false end
  return self:ScheduleReorderRetry(module, 0) -- 下一帧 RunReorderGuarded → ReorderBlocks
end

-- RequestRefresh：0.2s 去抖，回调整体 pcall：
--   若 QuickSignature（含超级追踪 ID）变化：ScheduleReorderRetry(module, 0)；
--   不调用 module.MarkDirty，也不直接调用 module.Update。

-- ReorderBlocks(module)
if isEditModeActive() then return false end
-- 1. 只读 module.firstBlock -> cursor.nextBlock 收集 blocks（seen 防环，上限 200）
-- 2. 滑动检测（module.IsSliding / 块 IsSliding / slideInfo 等）或活跃 cached
--    （numCachedBlocks>0 或 cachedOrderList 含 cached=true 表项）：ScheduleReorderRetry(0.2)
-- 3. 任务块（块 id 为 questID）用 QuestData:BuildKey 生成排序键，SortEngine.Compare 排序；
--    选中（超级追踪）任务 key.selected=true 恒第一；
--    可选 respectBlizzardTopPriority 通过 GetQuestObjectPriorityByID 写入 key.prio
--    非任务块（如 AutoQuestPopUp 字符串 id）保持原槽位
-- 4. 视觉顺序无变化：return true（不 ClearAllPoints / SetPoint / 不增计数）
-- 5. HasDesiredAnchors(module, newOrder)：各块 TOP 锚点已满足期望则 return true（视觉幂等）
-- 6. 先统一 pcall(blk.ClearAllPoints)，再逐块 WouldCreateAnchorCycle 环检测，
--    通过后 AnchorBlockSafely（TOP 锚 ContentsFrame/前一块，LEFT，fixedWidth 不设 RIGHT）
-- 7. 仅视觉重锚：不写 blk.prevBlock/nextBlock，也不写 module.firstBlock/lastBlock

-- RestoreNativeVisualOrder(module)（停用/编辑模式退出恢复原生顺序，纯视觉）
-- 1. 编辑模式：置 restoreNativeOnExit=true，return false
-- 2. 只读遍历原生 firstBlock → nextBlock（seen 防环、上限 200，<2 块直接 return true）
-- 3. 滑动或活跃 cached：ScheduleRestoreRetry(0.2)，return false
-- 4. HasDesiredAnchors(module, nativeBlocks) 已满足原生顺序 → return true（幂等）
-- 5. 统一 pcall ClearAllPoints，按原生顺序 WouldCreateAnchorCycle + AnchorBlockSafely
--    重新设置视觉锚点；不写模块/块字段、不调用 MarkDirty/Update、不增 stats.reorders
-- ScheduleRestoreRetry(delay)：编辑模式不排定时器并置 restoreNativeOnExit=true；
--   否则 C_Timer.After 到期重试 RestoreNativeVisualOrder，成功后清 restoreNativeOnExit
```

- `isEditModeActive()` 只读多信号检测：`_G.EditModeManagerFrame` / `_G.ObjectiveTrackerFrame` 的 `IsEditModeActive`/`IsInEditMode`/`isInEditMode`/`editModeActive` 字段或方法，以及 `C_EditMode.IsInEditMode()`；全部 `pcall` + 只读，任一为真即视为编辑模式。
- 所有入口（`TickVisualWatch`、`RequestRefresh`、`CheckMapChange`、`ReorderBlocks`、`RestoreNativeVisualOrder`、`ScheduleReorderRetry`、`ScheduleRestoreRetry`、`RunReorderGuarded`、`SetEnabled`）在编辑模式期间跳过重排/刷新/轮询；`SetEnabled(false)` 在编辑模式中只设 `restoreNativeOnExit=true`，退出后由下一次 watch tick 调用纯视觉 `RestoreNativeVisualOrder` 恢复原生顺序（滑动/cached 中改为 0.2s 延迟重试），**不调用 `MarkDirty`**；`SetEnabled(true)` 在编辑模式中仅 `Print` 提示，退出后由 watch tick 调度下一帧恢复视觉排序。非编辑模式 `SetEnabled(false)` 立即尝试 `RestoreNativeVisualOrder`，若因滑动/cached 未完成则置 `restoreNativeOnExit=true` 由 watch 继续重试。
- 视觉幂等检测 `HasDesiredAnchors` 仅检查每块 `TOP` 锚点相对 `ContentsFrame`/前一块的锚点名称与 `(0, fromHeaderOffsetY/fromBlockOffsetY)` 偏移（不检查 LEFT/RIGHT，避免真机偏移不确定性），避免重复 watch/重复刷新产生无谓 `ClearAllPoints`/`SetPoint` 抖动。
- 依赖环检测：`IsFrameDependent(frame, ancestor)` 用 `GetNumPoints/GetPoint` 的 `relativeTo` 做 DFS（`seen` 防环、深度上限 64）；`WouldCreateAnchorCycle(block, anchor)` 在 `block == anchor` 或 `IsFrameDependent(anchor, block)` 时拒绝。
- `AnchorBlockSafely` 只在 `pcall(block.SetPoint, ...)` 内设置 `TOP`/`LEFT`/`RIGHT`（`fixedWidth` 不设 `RIGHT`）；`ClearAllPoints` 只在 `ReorderBlocks` 与 `RestoreNativeVisualOrder` 内、视觉幂等检测之后调用；不覆盖任何暴雪函数/模块字段/全局变量，不使用 `hooksecurefunc`，不调用 `MarkDirty`/`module.Update`。
- cached 期间不重锚，也不覆盖 `CheckCachedBlocks`（0.1.5/0.1.6 无 cached 守卫）：原生布局按 `cachedOrderList` 自行完成，插件等待缓存结束（`numCachedBlocks==0` 且 `cachedOrderList` 无 cached 表项）后再视觉重排；97534/1707 回归见 `tests/test_layout_cycle.lua`。
- 能力探测失败（无 `C_Timer.After` / `module.Update` / `AnchorBlock` 或 `LayoutBlock` / 找不到模块）或连续异常 ≥3 次 → 静默停用，只保留数据层与 `/tts` 诊断。

**降级矩阵（0.1.6）**

| 探测结果 | 行为 |
|---|---|
| `module.Update` + (`AnchorBlock` 或 `LayoutBlock`) + `firstBlock→nextBlock` + `C_Timer.After` 可用 | A2 布局后视觉重排（自身 0.5s 视觉 watch 调度） |
| 模块存在但结构/依赖不满足或 `C_Timer.After` 不可用 | 本次会话静默禁用排序，打印一次警告，只保留诊断 |
| 运行期连续异常 ≥3 次 | `autoDisabled=true`、`channel="none"`，静默停用；原生追踪不受影响 |

### 5.3 刷新事件与节流

**事件处理分工**（原则：任务日志类事件交还给模块自身，我们只失效缓存；区域/等级/超级追踪类事件由我们触发 `RequestRefresh`；所有入口在编辑模式期间直接返回；`Core.lua` 的 `OnEvent` 用 `pcall(handleEvent, event, arg1)` 整体兜底，异常写入 `ns.lastEventError` 不向客户端冒泡）：

| 事件 | 处理 | 请求动作（0.1.6：零 MarkDirty） |
|---|---|---|
| `QUEST_LOG_UPDATE` | 失效任务元数据缓存（等级/地图归属） | 否（模块自身已监听并会重排；避免双布局闪烁） |
| `QUEST_ACCEPTED` / `QUEST_WATCH_LIST_CHANGED` | 失效缓存 | 否 |
| `QUEST_REMOVED` | 失效缓存 + `RequestRefresh("QUEST_REMOVED")` | 是（0.2s 去抖后签名变化时 `ScheduleReorderRetry(module, 0)`） |
| `ZONE_CHANGED_NEW_AREA` | 失效地图上下文 → `TryInstall` + `RequestRefresh`（0.2s 去抖后若签名变化触发下一帧视觉重排） | 是（去抖后） |
| `ZONE_CHANGED` / `ZONE_CHANGED_INDOORS` | 失效缓存 + `RequestRefresh`（快速签名比较地图/等级/任务数/超级追踪 ID） | 是（去抖后签名变化时） |
| `PLAYER_ENTERING_WORLD` | 重新发现模块（如未获取）、失效全部缓存、`RequestRefresh` | 是（去抖后） |
| `PLAYER_LEVEL_UP` | 失效难度缓存（`MarkStale`）、`TryInstall`、`RequestRefresh`；玩家等级变化进入 `QuickSignature`，重建上下文并按新等级重算颜色 | 是（去抖后签名变化时） |
| `SUPER_TRACKING_CHANGED` | `QuestData:MarkStale()` + `RequestRefresh("SUPER_TRACKING_CHANGED")`；超级追踪任务 ID 进入签名，选中任务下一次视觉重排置顶，取消后按 zone→color 归位 | 是（去抖后签名变化时） |
| 1.5s 周期轮询 | 只读 `C_Map.GetBestMapForUnit("player")`，与上次值不同才 `MarkStale` + 去抖重排；nil/0（加载/传送中）不触发 | 是（仅变化时） |
| 编辑模式中（任意事件/轮询/watch tick） | `TickVisualWatch` / `RequestRefresh` / `CheckMapChange` / 延迟回调 / 恢复回调直接返回 false；不排重排/恢复定时器、不更新 `lastPolledMapID` | 否 |

**周期轮询（无事件跨区兜底）**：玩家飞行/跑图跨区时客户端不保证触发区域事件，因此 `PLAYER_LOGIN` 后启动 1.5s 的 `C_Timer.After` 链；每次只比较 `C_Map.GetBestMapForUnit("player")`，不做任务遍历、不逐帧检查。地图 ID 变化时只调用 `QuestData:MarkStale()` 并进入既有 0.2s 去抖窗口；地图暂不可用（nil）不视为跨区，避免加载/传送时误失效。无 `C_Timer.After` 时回退到 `OnUpdate` 内的 1.5s 累加检查（仍在低频执行）；轮询本身不修改游戏状态。

**缓存与自校验（保证事件顺序无关）**：`Context.EnsureFresh()` 每次布局时做四项廉价校验——`bestMapID`、玩家等级（`UnitEffectiveLevel` 或 `UnitLevel`）、`C_QuestLog.GetNumQuestLogEntries()`、超级追踪任务 ID（`GetSuperTrackedQuestID`）——任一变化就重建上下文（本图任务集合、level/color 缓存、selected）。这样即便我们的 `QUEST_LOG_UPDATE` 处理器排在模块事件处理器之后（注册顺序不可保证），下一次布局前也会自愈，不依赖事件先后。

**节流**：区域/等级/超级追踪类重排请求进入 0.2s 去抖窗口，窗口内合并；窗口结束后只在“排序输入实际变化”（`QuickSignature` 含 `superTrackedQuestID`）时调用 `ScheduleReorderRetry(module, 0)`，由下一帧 `RunReorderGuarded → ReorderBlocks` 执行纯视觉重排（**不调用 `module.MarkDirty`、不调用 `module.Update`**）。A2 另由自身 0.5s 视觉 watch 兜底调度下一帧，每次调用 `QuestData:BuildKey` O(w) + `table.sort` O(w log w)，w ≤ 25；视觉幂等时跳过重锚。

### 5.4 缓存设计

| 缓存 | 键 | 失效时机 | 备注 |
|---|---|---|---|
| 地图上下文（bestMapID、本图任务 set、父链） | 代际 | 区域事件、任务日志计数变化 | 构建一次含 1 次 `GetQuestsOnMap` |
| 任务难度等级 | questID | `PLAYER_LEVEL_UP`、代际变化 | 等级缩放任务随玩家等级变 |
| 颜色档位 | questID + 代际 | 同上 | 复用难度等级结果 |
| 任务 UI 地图归属 | questID | 代际变化 | `GetQuestUiMapID` 结果缓存 |
| 轮询地图基线 | 单值 | 不失效 | `PollMapChange` 每 1.5s 只比较 `C_Map.GetBestMapForUnit`；nil 不覆盖基线 |
| 观察列表快照 | — | 不缓存（A2 只读原生块链，不重排枚举顺序） | 避免与暴雪重排竞争 |

内存规模：≤ 数百 questID 的小表，可忽略。

---

## 6. taint / secure 风险与兼容性

### 6.1 帧保护属性与 EditMode 安全链路

- `ObjectiveTrackerFrame`、模块、任务块均为普通帧（非 secure），无条件保护；但 ObjectiveTracker 同时是 EditMode 注册系统。打开/关闭编辑模式时，`EditModeManager` 的 `UpdateLayoutInfo`（入口 A）和 `EditModeManagerFrame` 的 `OnUpdate` 匿名回调（入口 B）都会汇聚到 `InvokeOnAnyEditModeSystemAnchorChanged`，再由 `pcall(function() secureexecuterange(self.registeredSystemFrames, ... systemFrame:OnAnyEditModeSystemAnchorChanged()) end)` 同步执行系统回调 → `ObjectiveTrackerFrame:Update → module.Update`。
- 本插件不使用 `SecureActionButtonTemplate`、不注册 secure snippet、不写宏、不 hook EditModeManager 的 `UpdateLayoutInfo`/`InvokeOnAnyEditModeSystemAnchorChanged`、不注册 EditMode 系统，也**不注册任何 `hooksecurefunc`**。
- 插件不读写受保护或 secret 值；`SetPoint`、只读块链等均在插件自身 `C_Timer.After` 回调（普通插件上下文）中执行，绝不在 `module.Update` / `LayoutContents` / `secureexecuterange` 同步栈中执行；不调用 `MarkDirty`、不写模块/块字段，避免经 `DirtiableMixin` dirtyCallback 污染 Blizzard 自身的 `Update → LayoutContents → ShouldShowMawBuffs → GetAuraDataByIndex` 链路。

### 6.2 操作面与禁止事项（0.1.6 硬约束）

允许：

- 只读查询 `C_*` API（含 `C_SuperTrack.GetSuperTrackedQuestID`）、模块/块链字段与编辑模式状态；
- 使用插件自身 `C_Timer.After` 低频视觉 watch（0.5s）、事件去抖（0.2s）、滑动/cached 重排重试（0.2s）与恢复重试（0.2s），全部在普通插件上下文运行；
- 普通上下文中执行只读状态检查、纯视觉重排 `ReorderBlocks` 与纯视觉原生恢复 `RestoreNativeVisualOrder`（`ClearAllPoints`/`SetPoint` 经 `pcall` + 环检测 + 视觉幂等）；不调用 `MarkDirty`、不调用 `module.Update`；
- 事件入口 `pcall(handleEvent, event, arg1)` 兜底，异常仅记录 `ns.lastEventError`；
- 只读检测编辑模式信号（见 §5.2）。

禁止（防止 taint 与状态副作用）：

- 不覆盖/改写暴雪函数（`BuildQuestWatchInfos`、`CheckCachedBlocks`、`Update`、`UpdateLayoutInfo`、`InvokeOnAnyEditModeSystemAnchorChanged` 等）、不写模块/块/全局/`EditModeManagerFrame` 字段（`module.*`、`block.*`、`blk.*`、`_G.*` 等）；
- 不使用 `hooksecurefunc`、不直接调用 `module.Update`、**不调用 `module.MarkDirty`（即使 `pcall` 包裹）**、不 hook EditModeManager 安全链路、不注册 EditMode 系统、不在 `secureexecuterange` / 布局回调栈内同步执行插件代码（连 hook 回调中的延迟调度也不允许）；
- 不读写 secret / 受保护值（不调用任何 aura API，如 `GetAuraDataByIndex` / `C_UnitAuras` / `SwitchAuraDataProvider` / `ResetAuraDataProvider`），不把 API 返回值写入安全框架/宏；
- 不调用 `C_QuestLog.AddQuestWatch/RemoveQuestWatch/SortQuestWatches`（改变游戏状态/观察列表）；
- 不修改 secure 模板、不改 `UIParent` 级受保护锚点、不 hook 受保护函数；
- 不在战斗状态做任何创建/删除 frame 的操作（MVP 根本不创建可见 frame）。

### 6.3 Secret 值系统

现代客户端对标注 `SecretArguments` 的函数在 tainted 调用侧返回 secret 值；0.1.4 的实机报错是 `hooksecurefunc` 回调在安全栈内污染；0.1.5 的实机报错来自残留 `pcall(module.MarkDirty, module)` 写 `isDirty` 并调度 Blizzard dirtyCallback，使模块表受 `TaskTrackingSort` 污染，随后同链路访问 `GetAuraDataByIndex` 的 secret 数据报错（0.1.6 依据实机双栈定位并移除全部 `MarkDirty`）。插件明确不访问任何 secret/受保护值，不进入安全执行路径、不写模块/块字段；`QuestData` 的查询统一 pcall + 类型检查，且只在延迟后的普通插件上下文运行。若未来接入任何安全框架，再评估 secret 传播。

### 6.4 与其他插件协同

| 场景 | 处理 |
|---|---|
| 皮肤类插件（ElvUI/EllesmereUI 等） | A2 不覆盖暴雪方法/字段，不触碰字体/材质，仅调整块视觉锚点；皮肤插件只改样式，互不覆盖（同序不动、视觉幂等） |
| 拖拽重排类插件 | 若检测到用户手动拖拽（本客户端若存在此能力），可暂停自动排序，`/tts on` 恢复；编辑模式中自动跳过重排 |
| 手柄导航 | A2 不改原生 `firstBlock→nextBlock` 链与 `BuildQuestWatchInfos`，手柄按暴雪原生顺序读取；视觉顺序由块锚点体现（0.1.6 取舍） |
| 其他追踪器增强 | 本插件不 hook 任何函数；其原生布局完成后由本插件自身 0.5s watch 在下一帧检查视觉幂等，同序不重复重锚 |
| 自定义 UI 全替换（隐藏 ObjectiveTrackerFrame） | 探测不到模块 → 安全禁用，不报错 |

### 6.5 EditMode / 角色升级 taint 事故与 0.1.4/0.1.5/0.1.6 修复（实机证据）

- **0.1.4 实机报错**（2026-12-18）：18:31:42（Count 1）与 18:47:17（Count 5）均报 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`；`Lua Taint: TaskTrackingSort`。
  - **入口 A**：`UpdateLayoutInfo:1044 → :206 → :192 → InvokeOnAnyEditModeSystemAnchorChanged → pcall → secureexecuterange`。
  - **入口 B**（用户补充）：`EditModeManager.lua:85-86` 匿名函数/事件入口（`OnUpdate`）直接调用 `InvokeOnAnyEditModeSystemAnchorChanged → pcall → secureexecuterange`。
  - **共同汇聚**：`ObjectiveTrackerFrame` EditMode 系统回调 `OnAnyEditModeSystemAnchorChanged()` 同步进入 `ObjectiveTrackerFrame:Update → module.Update`。
  - **0.1.4 根因**：0.1.3 的 A1 直接覆盖 `module.BuildQuestWatchInfos` 与 `module.CheckCachedBlocks`，A2 `hooksecurefunc(module, "Update", ...)` 回调内同步判断状态并 `ScheduleReorderRetry`。当 EditMode 安全链路在 `secureexecuterange` 中同步执行 `module.Update` 时，上述插件代码在安全执行上下文内运行，污染（taint）了同一安全链路随后访问的 secret aura 数据而报错。
  - **0.1.4 修复**：仅保留 A2 视觉重排；不覆盖暴雪函数/字段/全局变量；`hooksecurefunc` 仅 1 次且目标为 `module.Update`，回调体严格只有 `C_Timer.After(0, onDeferred)`；所有入口在编辑模式期间完全跳过；退出后由 Blizzard `Update` 触发 hook 延迟回调恢复；重排不改原生块链、保留视觉幂等/环检测/安全 `SetPoint`。

- **0.1.5 实机报错**（客户端日志 2026-12-18 21:23:49.439，角色技能 250→255 升级后 39ms）：仍报 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`，栈为 `secureexecuterange ← InvokeOnAnyEditModeSystemAnchorChanged ← UpdateLayoutInfo()`（以及另一个 `OnUpdate` 入口）→ `ObjectiveTrackerFrame:Update → module.Update`；已核实客户端安装目录的 0.1.4 文件哈希与仓库一致。
  - **0.1.5 当时归因（0.1.6 修正补充）**：0.1.4 把 hook 回调体缩到只剩 `C_Timer.After(0, onDeferred)` 仍不够——`hooksecurefunc` 回调本身由 `module.Update` 在 `secureexecuterange` 安全栈内**同步执行**，进入该插件函数即 taint 安全上下文；随后同链路访问 secret aura 数据（`GetAuraDataByIndex`）报错。角色升级触发的布局刷新也会走到这条链路。0.1.6 进一步确认：当时实机安装目录仍是 0.1.4（故仍见 hook 栈），且 0.1.5 虽移除 hook，但残留的 3 处 `MarkDirty` 仍会经 `DirtiableMixin` dirtyCallback 污染模块表，是 0.1.6 双栈报错的另一半根因。
  - **0.1.5 修复**：完全移除 `hooksecurefunc` 与 `module.Update` hook（全插件 0 次 `hooksecurefunc`、0 次 `module.Update` 直调），`InstallA2` 只读校验并记录模块；新增插件自身 0.5s 低频 `C_Timer.After` 视觉 watch（`StartVisualWatch`/`TickVisualWatch`）在普通插件上下文调度下一帧重排；编辑模式中 watch 只记录 `editModeWasActive` 并跳过，退出后由 watch 恢复；`RequestRefresh` 回调整体 `pcall`、`MarkDirty` 以 `pcall` 调用且无直调 `module.Update`；`Core.lua` 事件分发 `pcall(handleEvent, event, arg1)` 并记录 `ns.lastEventError`，异常不冒泡；`PLAYER_LEVEL_UP` 经 `MarkStale → TryInstall → RequestRefresh` 重算难度颜色。离线回归测试与静态检查见 README「本地已完成的验证」。

- **0.1.6 实机报错**（2026-12-22 12:56:03，角色升级后再次出现，双栈各 Count 1）：
  - **栈 ①**：`secureexecuterange` ← `pcall` ← `InvokeOnAnyEditModeSystemAnchorChanged` ← `UpdateLayoutInfo` ← `EditModeManager.lua:206`（`PLAYER_SPECIALIZATION_CHANGED`，入口 `:192`）→ 栈 ②。
  - **栈 ②**：`ShouldShowMawBuffs`（`Blizzard_MawBuffs.lua:4` 调 `GetAuraDataByIndex`）← `LayoutContents`（`Blizzard_ScenarioObjectiveTracker.lua:187`）← `Update`（`Blizzard_ObjectiveTrackerModule.lua:147`）← `Update`（`Blizzard_ObjectiveTrackerContainer.lua:82`）← `<Blizzard_ObjectiveTracker.lua:70>`（`:62`）← `MixinUtil.lua:341` `dirtyCallback`。
  - **0.1.6 根因**：a) 实机安装目录仍是 0.1.4（含 `hooksecurefunc`），需用户手动全量替换；b) 0.1.5 的 `TrackerAdapter` 仍有 3 处 `pcall(module.MarkDirty, module)`（watch 停用恢复、`RequestRefresh` 签名变化、`SetEnabled(false)`）——`MarkDirty` 写 `isDirty` 并调度 Blizzard `DirtiableMixin` 的 `dirtyCallback`，使模块表与调度链被 `TaskTrackingSort` 污染，Blizzard 自己的 `Update → LayoutContents → ShouldShowMawBuffs → GetAuraDataByIndex` 随后在 secret 访问上报错；角色升级触发的布局刷新走到这条链路。
  - **0.1.6 修复**：全插件 **0 次 `MarkDirty`、0 次 `hooksecurefunc`、0 次 `module.Update` 调用、0 次模块/块字段写入**；watch 停用恢复、`SetEnabled(false)`、编辑模式退出全部改为纯视觉 `RestoreNativeVisualOrder`（原生顺序 `firstBlock→nextBlock` + 视觉幂等 `HasDesiredAnchors` + 环检测 + `AnchorBlockSafely`），滑动/cached 期间用 `ScheduleRestoreRetry(0.2)` 重试；`RequestRefresh` 签名变化只调用 `ScheduleReorderRetry(module, 0)` 做下一帧视觉重排；另将 `SUPER_TRACKING_CHANGED` 纳入事件与签名、`C_SuperTrack.GetSuperTrackedQuestID()` 作为 `selected` 首选键。离线回归/静态检查/打包证据见 README「本地已完成的验证」与 0.1.6 版本记录。

## 7. 展示优化建议（不破坏默认观感的最小改动原则）

1. **纯顺序策略**：默认不新增任何可见元素、不改变颜色/字号/缩进/材质，仅调整块的视觉锚点顺序（不改块链、不改暴雪函数/字段）——这是与原生观感零差异的唯一保证。
2. **无动画重排**：A2 视觉重锚不做补间动画；顺序未变化或 `HasDesiredAnchors` 已满足时绝不重锚（AC-8 无闪烁）。
3. **调试可视化（不影响正式观感）**：`/tts debug` 打开时，在聊天框打印前 8 条任务的标题与 `z/c/l` 排序键及 `sel=1` 选中标记（不新增帧、不改标题文本）；关闭即停。仅用于验收与排障。
4. **可选分隔线（未实现，默认关闭）**：在当前地图任务组与其余任务之间插入 1px 线（需额外调整视觉槽位/锚点数学）。因涉及布局数学耦合且当前未实现，默认不启用；若启用需重新验证 AC-5。
5. **不触碰**：header 计数、折叠状态、右键菜单、物品按钮、任务进度条、超追踪、路径点、编辑模式位置、Esc 面板行为。
6. **指令入口**：`/tts status|on|off|debug|verify|bench` 提供运行期诊断与回退，不引入任何常驻 UI。

---

## 8. 文件结构与模块划分

仓库（当前，v0.1.6）：

```
task-tracking-sort/                  # 工程根（非 git 仓库时亦可直接使用）
├── README.md                        # 项目说明、安装/命令/版本记录
├── docs/
│   └── DESIGN.md                    # 本方案
├── TaskTrackingSort/                # ← 安装时整体复制到 AddOns
│   ├── TaskTrackingSort.toc         # Interface 16001；Version 0.1.6；SavedVariables: TaskTrackingSortDB
│   ├── Core.lua                     # ns 命名空间、DB 默认值、事件泵（pcall 兜底、SUPER_TRACKING_CHANGED）、/tts 命令、日志
│   ├── Compat.lua                   # 能力探测表（API 存在性/超级追踪/颜色血统/版本族）
│   ├── QuestData.lua                # 任务元数据层：等级、颜色档位、地图归属、选中超级追踪、标题；缓存与代际
│   ├── SortEngine.lua               # 纯比较器与排序键（selected→prio→zone→color→level→id，无 WoW 帧依赖，可离线测试）
│   └── TrackerAdapter.lua           # 模块发现、A2 自身视觉 watch + 下一帧视觉重排（零 hook/零 MarkDirty/不改块链）、纯视觉原生恢复、编辑模式跳过、诊断输出
├── tests/
│   ├── test_sort_engine.lua         # 排序引擎离线单测（含 selected 首选键）
│   ├── test_questdata_map.lua       # QuestData/SortEngine/TrackerAdapter 地图、颜色、超级追踪、区域轮询 mock 测试
│   ├── test_layout_cycle.lua        # A2 视觉重排 / 两入口 EditMode taint / 视觉 watch / 纯视觉恢复 / ClearAllPoints / 环锚/视觉幂等回归测试
│   └── test_level_up.lua            # PLAYER_LEVEL_UP 颜色刷新 / 安全链路零插件代码 / SUPER_TRACKING_CHANGED / 事件 pcall 回归测试
└── dist/
    └── TaskTrackingSort-0.1.6.zip   # 可安装包（根目录 TaskTrackingSort/）
```

依赖方向：`Core → Compat → QuestData → SortEngine`，`TrackerAdapter` 依赖以上全部，反向无依赖（单向）。`SortEngine` 保持纯函数（输入 key 表，输出布尔），便于用 Lua 解释器做离线单元测试。

TOC 关键字段（拟）：

```
## Interface: 16001
## Title: TaskTrackingSort
## Title-zhCN: 任务追踪排序
## Notes-zhCN: 选中（超级追踪）任务置顶；其余任务当前地图置顶，并按难度颜色排序（灰→绿→黄→橙→红；未知排红后，停用最后）
## Version: 0.1.6
## SavedVariables: TaskTrackingSortDB
```

---

## 9. 开发里程碑

| 里程碑 | 内容 | 交付物 | 退出条件 |
|---|---|---|---|
| M0 方案定稿（本轮） | 本文档 + README | docs/DESIGN.md、README.md | 评审通过 |
| M1 实机探针 | 按 §10.2 清单在 16001 实机执行，记录能力表与追踪器内部结构 | 探针结果记录（回填本文档"待验"项） | 确认 A2 接入条件（`Update`/`AnchorBlock`/块链/编辑模式信号）与颜色血统 |
| M2 数据层 + 排序引擎 | Compat/QuestData/SortEngine + `/tts verify`、`/tts debug` | 可独立运行的排序键打印（不改追踪器） | 排序键输出符合 §3 验收 |
| M3 A2 接入 | TrackerAdapter A2（插件自身 0.5s 视觉 watch 调度下一帧视觉重排，无 hook/零 MarkDirty/纯视觉恢复）+ 事件泵 pcall 兜底 + 选中超级追踪置顶 | 实机可见重排、角色升级/编辑模式无 taint | AC-1/2/3/6/7/8/11 通过 |
| M4 配置 + 边缘情况 | 编辑模式全入口跳过、滑动/cached 暂缓、`respectBlizzardTopPriority`、`paused`、分隔线可选 | 完整插件 | AC-4/5/9 通过 |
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
/run print("module:", QuestObjectiveTracker, type(QuestObjectiveTracker and QuestObjectiveTracker.Update), type(QuestObjectiveTracker and QuestObjectiveTracker.AnchorBlock), type(QuestObjectiveTracker and QuestObjectiveTracker.LayoutBlock))
/run print("chain:", QuestObjectiveTracker and QuestObjectiveTracker.firstBlock ~= nil, type(QuestObjectiveTracker and QuestObjectiveTracker.firstBlock and QuestObjectiveTracker.firstBlock.nextBlock))
/run print("cached:", QuestObjectiveTracker and QuestObjectiveTracker.numCachedBlocks, type(QuestObjectiveTracker and QuestObjectiveTracker.cachedOrderList))
/run print("apis:", type(C_QuestLog.GetQuestsOnMap), type(GetQuestUiMapID), type(C_QuestLog.GetQuestDifficultyLevel), type(C_QuestLog.GetNumQuestWatches))
/run print("mapSignals:", type(C_QuestLog.IsOnMap), type(C_QuestLog.GetInfo), type(C_QuestLog.GetLogIndexForQuestID), type(GetQuestLogTitle))
/run local q = C_QuestLog.GetQuestIDForQuestWatchIndex(1) print("isOnMap:", q, C_QuestLog.IsOnMap and C_QuestLog.IsOnMap(q))
/run print("questCache:", type(QuestCache), QuestCache and type(QuestCache.Get))
/run print("map:", C_Map.GetBestMapForUnit("player"), GetZoneText(), GetSubZoneText())
/run print("zonePoll:", type(C_Map.GetBestMapForUnit), type(C_Timer), C_Timer and type(C_Timer.After), type(ObjectiveTrackerFrame) == "table" and type(ObjectiveTrackerFrame.IsInEditMode), type(ObjectiveTrackerFrame) == "table" and type(ObjectiveTrackerFrame.IsEditModeActive), type(EditModeManagerFrame), EditModeManagerFrame and type(EditModeManagerFrame.IsEditModeActive), type(C_EditMode) == "table" and type(C_EditMode.IsInEditMode))
/run print("superTrack:", type(C_SuperTrack), C_SuperTrack and type(C_SuperTrack.GetSuperTrackedQuestID), C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID())
/run local c = GetQuestDifficultyColor(UnitLevel("player")) print("colorTable:", type(c) == "table", c and c.r, "modernPair:", QuestDifficultyColors and (QuestDifficultyColors.verydifficult ~= nil or QuestDifficultyColors.easy == nil))
/run for i = 1, C_QuestLog.GetNumQuestWatches() do local q = C_QuestLog.GetQuestIDForQuestWatchIndex(i) print(i, q, C_QuestLog.GetTitleForQuestID(q), C_QuestLog.GetQuestDifficultyLevel(q)) end
/run local n = C_QuestLog.GetNumQuestLogEntries() print("entries:", n)
/run local t = C_QuestLog.GetQuestsOnMap(C_Map.GetBestMapForUnit("player")) print("onMap:", t and #t)
```

辅助：`/framestack`（或 `/fstack`）鼠标悬停任务标题，确认块全局名与模块层级；`/dump QuestObjectiveTracker.settings.events` 确认事件表。

将输出回填 §5.1 的“【待验】”行，据此确定：颜色血统（现代/经典）、A2 所需 `module.Update`/`AnchorBlock`/`LayoutBlock`/`firstBlock→nextBlock` 与 `C_Timer.After` 是否可用（0.1.6 不需要 `hooksecurefunc`、不调用 `MarkDirty`）、编辑模式检测信号（`EditModeManagerFrame`/`ObjectiveTrackerFrame`/`C_EditMode`）、`C_SuperTrack.GetSuperTrackedQuestID()`/`SUPER_TRACKING_CHANGED` 是否可用、`C_QuestLog.IsOnMap`/`GetInfo`/`GetQuestUiMapID`/`GetQuestsOnMap` 是否可用，以及地图判定应以哪一级信号为主。全部探针仅只读打印，不修改游戏状态。

### 10.3 功能用例矩阵（M3+ 每轮回归）

| # | 场景 | 步骤 | 预期 |
|---|---|---|---|
| T1 | 本地图多色 | 站在 A 图，接 5 个不同颜色任务并观察 | 顺序符合 §3.5 规则 |
| T2 | 跨地图混合 | 同时观察 A 图与 B 图任务 | A 图全部在上 |
| T3 | 子区域/洞穴 | 进入 A 图子地图/洞穴 | 父图任务仍判定为当前地图（§3.2 规则 3） |
| T4 | 副本内 | 进入副本 | 副本任务置顶；无信号时降级仅颜色且 `/tts status` 说明 |
| T5 | 角色等级变化（0.1.5/0.1.6 重点） | `/console scriptErrors 1` 后角色升 1 级（任务难度颜色灰/绿/黄/橙/红随之变化） | 不出现 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`；难度颜色与顺序在 0.2s 去抖刷新 + 下一帧 watch 内更新；`/tts status` 错误计数不增长；安装目录为 0.1.6 |
| T6 | 任务增删 | 接受/放弃/完成/交付各 1 次 | 列表正确更新，无报错 |
| T7 | 折叠与编辑模式 | 折叠/展开；编辑模式移动追踪器 | 状态保留，位置不漂移；编辑模式期间排序暂停、不抖动 |
| T8 | `/reload` | 重载界面 | 无报错，顺序立即正确 |
| T9 | 战斗内更新 | 战斗中接任务/区域变化 | 无报错、无受保护动作失败 |
| T10 | 手柄导航（若可用） | 手柄上下移动选择 | 选择顺序与视觉顺序一致 |
| T11 | 停用/恢复 | `/tts off` → `/tts on` | 立即还原/恢复排序，无残留 |
| T12 | 空状态 | 无观察任务/全部灰任务 | 不报错，行为合理 |
| T13 | 灰最优先 + 地区优先 | 本图灰任务与外图绿/黄/红任务同屏 | 本图灰整体在前；外图任意颜色不得压过本图任务 |
| T14 | 无事件跨区 | 飞行/跑图从 A 图进入 B 图，尽量不依赖任务日志事件 | ≤1.5s 内按 B 图重排；`/tts status` 显示区域轮询运行中 |
| T15 | 编辑模式/滑动动画（0.1.5/0.1.6） | 编辑模式移动追踪器；展开/滚动触发滑动 | 编辑模式期间重排/刷新/轮询/watch/恢复完全跳过，不调用 `ClearAllPoints`/`SetPoint`、无任务块抖动；滑动结束后 0.2s 重试；退出编辑模式后由 0.5s 视觉 watch 调度下一帧恢复正确视觉顺序（零 `MarkDirty`） |
| T16 | cached 块 + 色序反转（0.1.3/0.1.4/0.1.5/0.1.6 回归） | 同时观察多个任务，使其中一个已完成/超追踪任务成为 cached 块（如 97534），并让另一任务（如 1707）颜色变化后应排到其前；反复触发刷新/watch | cached 期间暂缓视觉重排（不覆盖 `CheckCachedBlocks`），原生布局与 `firstBlock→nextBlock` 链保持 `97534,1707`，不再出现 `Blizzard_ObjectiveTrackerModule.lua:442 Cannot anchor to a region dependent on it`；缓存解除后视觉顺序恢复 `1707,97534`，原生链不变 |
| T17 | 多块重复刷新无环（0.1.4/0.1.5/0.1.6 回归） | 非编辑模式反复切图/刷新/展开收起，持续经历多次 watch 与重排 | 下一帧视觉重排先视觉幂等检测，再统一 `ClearAllPoints` 后环检测 + 安全 `SetPoint`；已满足锚点时不再重复设置；重复刷新不累积锚点环，不写块链，`/tts status` 错误计数不增长 |
| T18 | EditMode taint 两入口回归（0.1.4/0.1.5/0.1.6） | `/console scriptErrors 1` 后打开编辑模式 → 移动任务追踪器 → 关闭，反复多次；分别触发 `UpdateLayoutInfo` 与 `EditModeManagerFrame:OnUpdate` 入口；`/reload` 后重复 | 均不再出现 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`；编辑模式内排序暂停、退出后由 0.5s 视觉 watch 恢复视觉排序，追踪器位置不漂移 |
| T19 | 编辑模式中开关排序（0.1.4/0.1.5/0.1.6） | 编辑模式中执行 `/tts off`，退出编辑模式；再次进入编辑模式执行 `/tts on`，退出 | 编辑模式中不调用 `MarkDirty`/`Update`；退出后 `off` 由 watch 纯视觉 `RestoreNativeVisualOrder` 恢复暴雪原生顺序（滑动/cached 时 0.2s 重试），`on` 恢复视觉排序；`/tts status` 显示编辑模式暂停状态、A2 通道与视觉 watch 状态 |
| T20 | 角色升级瞬间 taint 回归（0.1.5/0.1.6） | `/console scriptErrors 1` 后升 1 级，可同时处于任务追踪器刷新/编辑模式系统锚点更新场景；升级后立刻观察任务颜色与 `/tts status`；重复多次并 `/reload` 后重复 | 不再出现 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'` 或 Lua 弹错；`ns.lastEventError`/错误计数不增长；当前地图/颜色顺序按新等级恢复 |
| T21 | 选中（超级追踪）任务置顶（0.1.6） | 对非首个任务执行超级追踪/选中 → 切换到另一任务 → 取消选中；每次观察列表顺序与 `/tts verify` | 选中任务恒排第一（即使在外图或红色）；切换后新选中任务置顶、旧任务按 zone→color 归位；取消后全部按 zone→color 归位；`/tts verify` 中选中项显示 `sel=1`；不写观察列表 |
| T22 | 零 MarkDirty / 纯视觉恢复（0.1.6） | `/tts off` → `/tts on` 各多次（含滑动/cached 期间）；`/console scriptErrors 1` 观察 `ns.lastEventError`/错误计数 | 停用即纯视觉 `RestoreNativeVisualOrder` 恢复原生锚点顺序，不调用 `MarkDirty`/`module.Update`；恢复过程遇滑动/cached 时 0.2s 重试且不抖动、不报错；`/tts on` 下一帧视觉重排恢复；不出现任何 `TaskTrackingSort` taint 报错 |

### 10.4 性能与稳定性

- `/tts bench`：本地循环 1000 次比较/键构造，目标 < 5ms（far below frame budget）；
- 连续 30 分钟任务活动（区域切换 ≥ 10 次、接/交任务 ≥ 30 次）无错误、无明显卡顿；
- 内存：`/dump collectgarbage("count")` 前后对比，缓存增量 < 100KB。

---

## 11. 风险与回退方案

| # | 风险 | 概率/影响 | 缓解 | 回退 |
|---|---|---|---|---|
| R1 | 该官方产品对 UI 的定制/封装差异：1.60.1 是国服专属产品版本，其 UI 仍可能与本项目参照的上游 wow-ui-source 存在结构差异（如 `module.Update`/`AnchorBlock`/`firstBlock→nextBlock` 形态不同，或 `C_Timer.After` 不可用） | 中/高 | 按 §10.2 探针在 M1 实机验证；仅 A2 视觉重排；能力探测失败或连续异常自动静默停用 | A2 不可用 → 安全禁用，只保留诊断 |
| R2 | 颜色表键名为经典血统或混合 | 高/低 | 双方案身份比较 + RGB 兜底 + 公式回退 | 强制公式模式配置 |
| R3 | `GetQuestsOnMap`/`GetQuestUiMapID` 缺失或返回形态不符，地图判定退化 | 中/中 | `C_QuestLog.IsOnMap` → `GetInfo().isOnMap` → 旧 `isOnMap` → UI 地图多级层级 → TaskQuest zone → 集合正向补充；缺席不判负 | 仍有确认信号时正常分组；全部缺失时降级仅颜色排序（仍满足核心需求之一） |
| R4 | 与皮肤/拖拽类插件冲突 | 中/低 | A2 不覆盖暴雪方法/字段，仅调整块视觉锚点；视觉幂等；编辑模式自动跳过；冲突时可 `/tts off` | `/tts off` 还原原生视觉顺序 |
| R5 | 事件顺序不确定导致一次布局滞后 | 中/低 | `EnsureFresh` 自校验（地图/等级/任务数） | 下一次布局自愈；无需用户操作 |
| R6 | 重排引发视觉闪烁 | 低/中 | 顺序未变或 `HasDesiredAnchors` 已满足时不重锚；滑动中延迟重试；编辑模式完全跳过；不改变原生观感 | `/tts off` 还原原生视觉顺序 |
| R7 | taint 报错（未来客户端收紧安全策略；0.1.4/0.1.5/0.1.6 已修复实机 EditMode、角色升级与 DirtiableMixin taint） | 中/高 | 0.1.6：不覆盖暴雪函数/字段/全局变量，完全不使用 `hooksecurefunc`，不调用 `module.Update`、**不调用 `MarkDirty`**；仅自身 `C_Timer.After` 普通上下文调度，停用/编辑模式退出用纯视觉 `RestoreNativeVisualOrder`；编辑模式期间完全跳过；事件/去抖全部 `pcall`；不访问 aura/secret；静态检查 + 两入口/角色升级/dirtyCallback 离线 taint 回归 | `/tts off` 或删除插件目录并 `/reload` 即恢复原版 |
| R8 | 暴雪自身 `SortQuestWatches` 与我们的排序“打架” | 低/低 | 我们不写观察列表、不改块链；A2 在原生布局后仅调视觉锚点，语义隔离 | 无需处理（设计上已解耦） |
| R9 | cached 块布局顺序与重排视觉锚点交错导致 `AnchorBlock` 依赖环（0.1.3 实机已复现并修复；0.1.5/0.1.6 无 cached 守卫） | 中/高 | A2 在活跃 cached（`numCachedBlocks>0` 或 `cachedOrderList` 含 cached 表项）期间暂缓重排/恢复并 0.2s 重试；重排前视觉幂等检测 + 统一 `ClearAllPoints` + 环检测 + 安全 `SetPoint`；不改原生链，原生布局按自身缓存顺序完成 | 错误被 pcall 捕获并计数，连续异常 ≥3 次自动静默停用；`/tts off` 纯视觉恢复原生 |
| R10 | EditMode `secureexecuterange` 安全链路同步执行插件代码，或 `MarkDirty` 污染 `DirtiableMixin` dirtyCallback 导致 taint 与 secret aura 访问报错（0.1.4 编辑模式、0.1.5/0.1.6 角色升级均实机复现并修复） | 中/高 | 0.1.6：完全移除 `hooksecurefunc`、`module.Update` hook 与全部 `MarkDirty`；仅自身 0.5s 视觉 watch 在普通插件上下文调度；停用/退出恢复改用纯视觉 `RestoreNativeVisualOrder`；插件逻辑在所有入口再次检查编辑模式；事件分发 `pcall` 记录 `ns.lastEventError`；不访问 aura/secret；静态检查禁止 `hooksecurefunc`/`module.Update`/`MarkDirty` 与字段写入，离线测试模拟两入口 `UpdateLayoutInfo`/`OnUpdate` + `secureexecuterange` + dirtyCallback + 角色升级 + taint 探针 | `/tts off`；如仍异常，删除插件目录并 `/reload` 恢复原版 |

**回退操作（用户视角）**：

1. 临时：`/tts off`（纯视觉 `RestoreNativeVisualOrder` 恢复暴雪原生锚点顺序，不调用 `MarkDirty`/`Update`；编辑模式中退出编辑模式后恢复；滑动/cached 期间 0.2s 重试）；`/tts on` 恢复视觉排序。
2. 彻底：退出游戏，删除 `_forever_/Interface/AddOns/TaskTrackingSort/`，或在角色选择界面取消勾选插件；无需清理 SavedVariables（删除 `WTF/.../SavedVariables/TaskTrackingSort.lua` 可选）。
3. 排查：`/console scriptErrors 1` + `/tts status` + `/tts debug`；taint 场景加 `/console taintLog 1`。

---

## 12. 决策记录（ADR 摘要）

- **ADR-1**：采用面板内重排（方案 A），不自建追踪器——排序需求不应重写渲染层。
- **ADR-2**（0.1.6 更新）：排序键默认严格执行需求（`selected` 选中超级追踪任务恒第一，其后当前地图优先于暴雪 Calling/override 置顶，再颜色/等级/ID）；尊重暴雪优先级的模式作为可选配置（位于 `selected` 之后、zone 之前）。
- **ADR-3**：不依赖静态任务数据库，全部运行时 API + 缓存——该产品 UI 定制差异下更稳、零数据维护。
- **ADR-4**（0.1.6 更新）：仅保留 A2（布局后视觉重排）；A1 源排序、cached 守卫、0.1.4 的 `module.Update` hook 与 0.1.5 的全部 `MarkDirty` 调用均因在 EditMode `secureexecuterange` 链路或 `DirtiableMixin` dirtyCallback 中污染 Blizzard 安全链引发 taint 报错，已全部移除；停用/编辑模式退出用纯视觉 `RestoreNativeVisualOrder`。
- **ADR-5**：不调用任何改变观察列表/游戏状态的 API；只读数据 + 非安全帧操作。
- **ADR-6**（0.1.6 更新）：不覆盖任何暴雪函数、模块字段或全局变量，**完全不使用 `hooksecurefunc`、不调用 `MarkDirty`/`module.Update`、不写模块/块字段**；接入仅做只读校验并记录模块，重排/恢复调度只由插件自身 `C_Timer.After` 在普通插件上下文完成。
- **ADR-7**（0.1.6 更新）：插件代码绝不在 EditMode `secureexecuterange` / 布局回调栈同步执行；编辑模式期间完全跳过重排/刷新/轮询/watch/恢复；退出后由插件自身 0.5s 视觉 watch 调度下一帧恢复；超级追踪只读 `C_SuperTrack.GetSuperTrackedQuestID()` 并监听 `SUPER_TRACKING_CHANGED`；角色升级/事件链路整体 `pcall` 兜底。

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

1. `QuestObjectiveTracker` 全局是否存在；`Update`/`AnchorBlock`/`LayoutBlock`/`firstBlock → nextBlock` 形态与调用时机（A2 依赖）；`C_Timer.After` 是否可用（0.1.6 不需要 `hooksecurefunc`、不调用 `MarkDirty`）。
2. `QuestCache` 是否可用及任务对象方法集合。
3. `C_QuestLog.GetQuestsOnMap`、`GetQuestUiMapID` 是否存在及返回字段。
4. `C_QuestLog.IsOnMap`、`C_QuestLog.GetInfo().isOnMap`、`C_QuestLog.GetLogIndexForQuestID` 的返回形态（布尔/多返回值）。
5. 观察列表 API（`GetNumQuestWatches/GetQuestIDForQuestWatchIndex`）可用性。
6. `QUEST_WATCH_LIST_CHANGED` 是否触发（vs 旧 `QUEST_WATCH_UPDATE`）。
7. 颜色表键名血统（现代/经典）与 `GetQuestDifficultyColor` 返回形态。
8. Blizzard_ObjectiveTracker 的加载方式（登录即载 vs LoD）对钩子时机的影响。
9. 是否内置拖拽重排/自定义排序 UI（决定 `paused` 开关的默认值）。
10. 编辑模式检测信号：`EditModeManagerFrame:IsEditModeActive()`、`ObjectiveTrackerFrame:IsInEditMode()` / `IsEditModeActive()`、`C_EditMode.IsInEditMode()` 的实际方法与返回值；以及 16001 实机 `UpdateLayoutInfo` 与 `OnUpdate` 两入口在 0.1.6 下不再出现 taint。
11. 角色升级（`PLAYER_LEVEL_UP`）瞬间在 16001 实机不再出现 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`，且难度颜色与排序在刷新后更新。
12. `C_SuperTrack.GetSuperTrackedQuestID()` 是否存在及返回类型；`SUPER_TRACKING_CHANGED` 是否触发；选中（超级追踪）任务在 `/tts verify` 中 `sel=1` 且排在第一位。
