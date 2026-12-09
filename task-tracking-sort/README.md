# TaskTrackingSort（任务追踪排序）

为《魔兽世界：无限》（WoW: Forever）国服官方客户端定制的任务追踪面板排序插件：进入一张地图后，让**当前地点可做的任务排在默认任务追踪器（ObjectiveTrackerFrame）最上方**；地区分组优先，组内按**难度颜色 灰 → 绿 → 黄 → 橙 → 红**排序（灰色最优先），未知颜色排在红之后，停用（disabled）最后。

- **客户端**：官方正版授权的《魔兽世界：无限》（WoW: Forever）国服客户端，wowf 产品线 1.60.1.71309（Interface `16001`，现代 `C_*` API、Lua 5.1 子集）
- **开发状态**：v0.1.2 已实现；静态检查与离线 Lua 5.1 测试通过，**待 16001 实机验证**（探针清单见 [DESIGN.md §10.2](docs/DESIGN.md)）
- **设计原则**：只重排、不重绘；不改变任何游戏状态；可一键回退原生排序

## 功能目标

1. **当前地图置顶（第一排序键）**：使用多级只读信号判定任务是否属于当前地图：
   - `C_QuestLog.IsOnMap(questID)` 权威布尔（主信号）；
   - `C_QuestLog.GetInfo(C_QuestLog.GetLogIndexForQuestID(questID)).isOnMap` 兜底；
   - 旧 `GetQuestLogTitle(i)` 的 `isOnMap`（始终作为独立兜底）；
   - `GetQuestUiMapID(questID)` 的精确匹配 + 局部地图多级父子容差；
   - `C_TaskQuest.GetQuestZoneID(questID)`（`MayReturnNothing`）；
   - `C_QuestLog.GetQuestsOnMap(bestMapID)` **仅作正向补充**：在有效集合中判本图，缺席不判外图。
2. **组内难度颜色**：本图任务组内按 灰(琐碎) → 绿(易) → 黄(标准) → 橙(困难) → 红(极难) 排序；未知颜色排在红之后，disabled 最后。
3. **地区优先于颜色**：先按 `zone`（0 本图 / 1 未判定 / 2 确认外图）分组，再比颜色。因此本图灰任务会压过外图绿/黄/红任务，不会退化成全局纯颜色排序。
4. **同色次级排序**：难度等级升序 → 任务 ID 升序，保证结果确定、无抖动。
5. **原生体验不变**：header、折叠、右键菜单、物品按钮、动画、编辑模式、手柄导航全部保留原样，仅改变顺序。
6. **跨区及时刷新**：逐事件 pcall 注册 `ZONE_CHANGED` / `ZONE_CHANGED_INDOORS` / `ZONE_CHANGED_NEW_AREA` / `PLAYER_ENTERING_WORLD` / `PLAYER_LEVEL_UP`，失效地图缓存后经 0.2s 去抖重排；对不触发事件的飞行/跑图跨区，每 1.5s 只读比较一次 `C_Map.GetBestMapForUnit`，仅在地图 ID 变化时重排。滑动动画或编辑模式中 A2 推迟重锚，避免任务块抖动。

## 目录结构

```
task-tracking-sort/
├── README.md            # 本文件
├── docs/
│   └── DESIGN.md        # 技术方案（排序规则、追踪器调研、A/B/C 方案对比、风险与验收）
├── TaskTrackingSort/    # 插件本体（直接复制/解压到 AddOns）
│   ├── TaskTrackingSort.toc
│   ├── Core.lua             # 命名空间、DB、事件泵、/tts 命令
│   ├── Compat.lua           # 客户端 API 能力探测与降级选择
│   ├── QuestData.lua        # 任务元数据、地图判定与代际缓存
│   ├── SortEngine.lua       # 纯排序键与严格全序比较器
│   └── TrackerAdapter.lua   # 默认追踪器接入（A1 源排序 / A2 布局后重锚）
├── tests/
│   ├── test_sort_engine.lua   # 纯排序引擎离线单测
│   └── test_questdata_map.lua # QuestData + SortEngine + TrackerAdapter 地图/颜色/区域轮询测试
└── dist/
    └── TaskTrackingSort-0.1.2.zip  # 可安装包（压缩包根目录为 TaskTrackingSort/）
```

测试可用本机 Lua 5.1 解释器运行；本机无独立 `lua` 时，项目验证使用 `redis-server` 内嵌 Lua 5.1（与 WoW Lua 5.1 同代）执行。

## 安装方式

> 本仓库不会写入任何游戏目录；安装/卸载由用户手动完成。

1. 将 `dist/TaskTrackingSort-0.1.2.zip` 解压到插件目录，确认最终路径为 `AddOns/TaskTrackingSort/TaskTrackingSort.toc`：
   - macOS：`/Applications/World of Warcraft/_forever_/Interface/AddOns/`
   - Windows：`...\_forever_\Interface\AddOns\`
   - 也可直接复制本仓库的 `TaskTrackingSort/` 文件夹到上述位置
2. 启动游戏，在角色选择界面「插件」中确认已启用；
3. 进入游戏执行 `/reload`（或首次登录已生效）；
4. 建议先执行 `/console scriptErrors 1` 便于发现问题。

常用命令：`/tts status`、`/tts verify`、`/tts debug`、`/tts on`、`/tts off`、`/tts bench`、`/tts help`；别名 `/ttsort`。

| 命令 | 作用 |
|---|---|
| `/tts status` | 显示通道（A1/A2/未接入）、模块来源、区域轮询状态、地图上下文、地图判定信号与错误计数 |
| `/tts verify` | 只读诊断：能力探测 + 当前地图上下文 + 当前观察任务排序键（前 10 条） |
| `/tts debug` | 开/关调试输出（打印实际排序结果与排序键，便于验收） |
| `/tts on` / `/tts off` | 启用/停用排序；`off` 立即恢复暴雪原生顺序（不重载） |
| `/tts bench` | 排序引擎 CPU 基准（只读） |

`/tts verify` 的排序键格式为 `z0/z1/z2`：`z0` = 确认本图，`z1` = 未判定（无法可靠识别地图），`z2` = 确认外图；`c` 为颜色权重（1 灰、2 绿、3 黄、4 橙、5 红、6 未知、7 disabled）。

### 回退方式

1. **临时回退**：`/tts off`（保留插件与 SavedVariables，随时 `/tts on` 恢复）；
2. **完全卸载**：退出游戏后删除 `AddOns/TaskTrackingSort/` 整个目录，原生追踪器行为完全恢复，无残留；
3. 可选：删除 `WTF/.../SavedVariables/TaskTrackingSort.lua`（客户端生成的配置缓存，删除无副作用；不删也不影响默认行为）。

## 常用验证

- `/reload` — 重载界面验证初始化与持久化
- `/console scriptErrors 1` — 开启 Lua 错误弹窗
- `/fstack` — 悬停任务块确认追踪器内部结构（只读排查）
- `/run print(type(C_QuestLog.IsOnMap), type(C_QuestLog.GetInfo), type(GetQuestUiMapID), type(C_QuestLog.GetQuestsOnMap))` — 地图信号探针；完整清单见 DESIGN.md §10.2
- `/run print(type(C_Map.GetBestMapForUnit), type(C_Timer) == "table" and type(C_Timer.After), type(EditModeManagerFrame))` — 区域轮询/编辑模式 API 探针
- `/tts verify` — 查看当前观察任务的 `z/c/lv` 排序键，快速判断地图分组是否生效

## 开发路线

| 阶段 | 内容 | 状态 |
|---|---|---|
| M0 | 方案设计与文档 | 已完成（docs/DESIGN.md） |
| M1 | 16001 实机 API/结构探针，确认接入通道 | 待实机验证（探针清单见 DESIGN.md §10.2） |
| M2 | 数据层 + 排序引擎（`/tts verify`、`/tts debug`，不改追踪器） | 代码完成；离线 Lua 5.1 测试通过，待实机 |
| M3 | A1 接入：包装 `BuildQuestWatchInfos` 实现源排序 | 代码完成；待实机确认方法与调用时机 |
| M4 | A2 兜底、配置项、边缘场景、区域轮询、可选分隔线 | 代码完成（A2/配置/区域事件+1.5s 轮询/运行期异常降级）；分隔线未实现（可选项），待实机 |
| M5 | 全量验收（AC 清单）与发布 | 待实机 |

### 本地已完成的验证

- Python 静态检查 54 项 0 失败：所有 Lua 文件通过 Lua 5.1 `loadstring` 语法编译、UTF-8/LF 检查、TOC 文件清单一致性、版本一致性、禁用 API 扫描（`AddQuestWatch`/`RemoveQuestWatch`/`SortQuestWatches`/`SetCVar`/网络等，插件代码 0 命中）、关键修复模式检查（`IsOnMap`/`GetInfo` 信号存在、无“集合缺席即外图”的否定、区域事件/`PollMapChange`/`CheckMapChange`/`StartZonePoll`/编辑模式保护存在）。
- `tests/test_sort_engine.lua`：37 项断言 0 失败，覆盖地区分组优先、灰→绿→黄→橙→红、未知颜色在红后、disabled 最后、prio、nil 等级和严格全序。
- `tests/test_questdata_map.lua`：95 项断言 0 失败，使用 mock WoW API 驱动真实 `QuestData` + `SortEngine` + `TrackerAdapter`，覆盖：
  - 同地图绿任务压过外地图黄任务；本图灰任务压过外图任意颜色；
  - `C_QuestLog.IsOnMap` 主信号、`GetInfo().isOnMap` 兜底、旧 `GetQuestLogTitle` 兜底；
  - `GetQuestsOnMap` 空表/形态不符不判负、集合命中只作正向补充；
  - `GetQuestUiMapID` 多级父子容差、大陆级不判负；`C_TaskQuest.GetQuestZoneID` 补充；
  - 地图信号全缺失时降级为 `zone=1` 且仍按组内颜色排序，不报错；
  - 区域轮询 `QuestData:PollMapChange`：首次只建基线、同图不触发、跨图失效缓存、地图暂不可用不误触发；`Adapter:CheckMapChange` 触发 0.2s 去抖 `MarkDirty`；`StartZonePoll` 安排 1.5s tick，tick 在地图变化后复用同一去抖重排。
- 未执行：本机无 `lua`/`luacheck`/`luajit`，测试由 `redis-server` 内嵌 Lua 5.1 执行；也未在游戏内实测（见下）。

### 已知待实测项（对应 DESIGN §10.2）

- `QuestObjectiveTracker` 模块的发现路径与 `BuildQuestWatchInfos` 是否存在、调用时机（决定 A1）。
- A2 所需的 `Update` / `AnchorBlock` / `firstBlock → nextBlock` 块链字段是否与上游一致。
- `C_QuestLog.IsOnMap`、`C_QuestLog.GetInfo().isOnMap`、`C_QuestLog.GetLogIndexForQuestID` 的返回形态（布尔/多返回值）。
- `C_QuestLog.GetQuestsOnMap` 的可用性与返回结构（`questID` 字段名、是否含周边地图任务）。
- `GetQuestUiMapID`、`C_TaskQuest.GetQuestZoneID`、`C_QuestLog.GetQuestDifficultyLevel` 在 16001 的可用性。
- `QuestDifficultyColors` 键名血统（现代/经典）与 `GetQuestDifficultyColor` 返回形态（颜色表/三数值）。
- 观察任务对象 `info.quest:GetID()`、`QuestCache.Get`、`C_QuestLog.GetQuestIDForQuestWatchIndex` 的行为。
- `QUEST_WATCH_LIST_CHANGED` 等事件是否在本客户端注册成功（已逐事件 pcall 保护）。
- 区域事件的实际触发时机与 `C_Map.GetBestMapForUnit` 更新顺序；`C_Timer.After` 是否可用（不可用时回退低频 `OnUpdate`）。
- `EditModeManagerFrame:IsEditModeActive()` / `ObjectiveTrackerFrame:IsInEditMode()` 在 16001 的实际方法名与返回值；未知时仅依赖 `IsSliding` 检测。
- 拖动排序、编辑模式、动画/滑动时重排的视觉稳定性（A2 已做 sliding/编辑模式检测与延迟重试）。

## 版本记录

### 0.1.2（2026-12-08）

- **跨区及时刷新**：区域事件（`ZONE_CHANGED` / `ZONE_CHANGED_INDOORS` / `ZONE_CHANGED_NEW_AREA` / `PLAYER_ENTERING_WORLD` / `PLAYER_LEVEL_UP`）逐事件 pcall 注册，失效缓存后进入 0.2s 去抖窗口；新增 1.5s 低频 `C_Map.GetBestMapForUnit` 轮询，覆盖不触发事件的飞行/跑图跨区，只有地图 ID 变化才重排。
- **视觉稳定性**：A2 在 `IsSliding` 动画或编辑模式期间推迟重锚（0.2s/0.5s 延迟重试），避免任务块抖动；A1 源排序不受影响。
- **轮询安全降级**：地图暂不可用（加载/传送中）时 `PollMapChange` 返回 false，不把 nil 当作跨区；无 `C_Timer.After` 时回退低频 `OnUpdate`，不逐帧查询地图。
- **合并交付**：本版本同时包含 0.1.1 的当前地图分组修复与 **灰 → 绿 → 黄 → 橙 → 红** 颜色顺序；安装包 `dist/TaskTrackingSort-0.1.2.zip`（根目录 `TaskTrackingSort/`）。
- 测试：`test_sort_engine.lua` 37 项、`test_questdata_map.lua` 95 项、静态检查 54 项，均 0 失败。

### 0.1.1（2026-12-08）

- **修复当前地图分组失效**：旧实现把 `C_QuestLog.GetQuestsOnMap` 返回的空表/形态不符表也视为“有效本图集合”，并把“任务不在集合中”直接判为外图；同时没有使用 16001 已存在的 `C_QuestLog.IsOnMap` / `GetInfo().isOnMap`，旧 `isOnMap` 又被现代 API 提前禁用，导致所有任务落入同一组、整体退化为纯颜色排序。
- **新判定链**：`IsOnMap` → `GetInfo().isOnMap` → 旧 `isOnMap` → `GetQuestUiMapID` 多级局部层级 → `C_TaskQuest.GetQuestZoneID` → `GetQuestsOnMap` 正向补充；`zone` 改为 0 本图 / 1 未判定 / 2 确认外图，缺席不判负。
- **颜色顺序调整**：按用户要求改为 **灰 → 绿 → 黄 → 橙 → 红**（灰色最优先，不再垫底）；未知颜色排在红之后，disabled 最后。
- 新增 `tests/test_questdata_map.lua`（63 项）并更新 `tests/test_sort_engine.lua`（37 项）；静态检查 47 项通过。
- 当时安装包：`dist/TaskTrackingSort-0.1.1.zip`（已被 0.1.2 合并交付取代）。

### 0.1.0

- 首个可加载版本：A1 源排序 / A2 布局后重锚、事件节流、代际缓存、`/tts status|debug|verify|on|off|bench`、能力探测与自动降级。

## 核心结论摘要

- **推荐方案 A**：拦截/重排默认追踪器任务列表。A1 包装 `QuestObjectiveTracker.BuildQuestWatchInfos` 在数据源头重排；A2 在 A1 不可用时于布局后按块链重锚兜底。不采用自建追踪器（方案 B），因需复刻大量原生交互且维护成本高。
- **组合语义**：地区分组永远先于颜色；组内按 灰→绿→黄→橙→红（未知在红后，disabled 最后）。`GetQuestsOnMap` 只用于“确认本图”，不作为“确认外图”的证据。
- **主要风险**：该官方产品对 UI 的定制/封装差异——1.60.1 是国服专属产品版本，其 UI 仍可能与上游 wow-ui-source 存在结构差异（按 DESIGN.md §10.2 探针在 M1 实机验证 + 双通道降级）；颜色表血统差异（双方案识别 + RGB/公式兜底）；与其他追踪器类插件的协同（A1 源头排序天然兼容，冲突时可 `/tts off` 回退）。
- **零污染**：不改暴雪文件、不调用改变观察列表的 API、不操作安全框架，删除插件即完全恢复原版。

## 文档

- 技术方案：[docs/DESIGN.md](docs/DESIGN.md)

## 兼容性与合规说明

本插件仅面向官方正版授权的《魔兽世界：无限》（WoW: Forever）国服客户端（wowf 产品线，Interface `16001`）设计；其他版本（含暴雪正式服/怀旧服）未做适配，未知版本上应安全禁用而非报错。项目遵守以下硬约束（详见 [DESIGN.md §2](docs/DESIGN.md)）：

1. **合规**：遵循暴雪对官方客户端的插件政策——仅本地 UI 排序/展示增强，不含自动化、外挂、RMT、修改核心文件或内存等违规功能；无网络通信与数据上传。
2. **文件边界**：只在 `_forever_/Interface/AddOns/task-tracking-sort/`（安装目录 `TaskTrackingSort/`）内写文件，不改动客户端其他任何文件（含 CASC/Data、WTF）；卸载（删除插件目录）即完全恢复默认行为，无残留。
3. **运行期安全**：不给保护帧/敏感路径引入 taint；hook 失效或异常时自动降级（A1 → A2 → 静默禁用），不报错中断游戏 UI。
4. **测试只读**：验证只使用只读探针（`/run print`、`/fstack`、`/tts status`），不写入游戏状态。

发布以标准插件压缩包形式提供，遵循暴雪插件政策：免费、无自动化、无交易功能；分发渠道限定为官方产品社区认可的插件目录，不涉及任何其他生态。安装/卸载仅涉及插件目录与客户端官方 `SavedVariables` 机制，不会修改客户端任何文件。
