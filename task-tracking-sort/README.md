# TaskTrackingSort（任务追踪排序）

为《魔兽世界：无限》（WoW: Forever）国服官方客户端定制的任务追踪面板排序插件：**选中（超级追踪）的任务始终排在最上方**；其余任务中，**当前地点可做的任务优先**（地区分组优先），组内按**难度颜色 灰 → 绿 → 黄 → 橙 → 红**排序（灰色最优先），未知颜色排在红之后，停用（disabled）最后。

- **客户端**：官方正版授权的《魔兽世界：无限》（WoW: Forever）国服客户端，wowf 产品线 1.60.1.71309（Interface `16001`，现代 `C_*` API、Lua 5.1 子集）
- **开发状态**：v0.1.6 已实现；静态检查、Lua 5.1 语法编译与离线行为测试通过，**待 16001 实机复验**（重点复验角色升级不再出现 secret aura taint 报错、编辑模式 taint 不回退，以及选中（超级追踪）任务置顶；探针清单见 [DESIGN.md §10.2](docs/DESIGN.md)）
- **设计原则**：只重排、不重绘；不改变任何游戏状态；可一键回退原生排序

## 功能目标

1. **选中（超级追踪）任务置顶（最优先）**：排序前只读 `C_SuperTrack.GetSuperTrackedQuestID()` 得到当前超级追踪任务 ID，命中该 ID 的任务 `selected=true` 并排在最前；不调用任何改变超级追踪状态的 API。监听 `SUPER_TRACKING_CHANGED` 事件，切换/取消选中后经 0.2s 去抖重排。
2. **当前地图优先（其余任务的第一排序键）**：使用多级只读信号判定任务是否属于当前地图：
   - `C_QuestLog.IsOnMap(questID)` 权威布尔（主信号）；
   - `C_QuestLog.GetInfo(C_QuestLog.GetLogIndexForQuestID(questID)).isOnMap` 兜底；
   - 旧 `GetQuestLogTitle(i)` 的 `isOnMap`（始终作为独立兜底）；
   - `GetQuestUiMapID(questID)` 的精确匹配 + 局部地图多级父子容差；
   - `C_TaskQuest.GetQuestZoneID(questID)`（`MayReturnNothing`）；
   - `C_QuestLog.GetQuestsOnMap(bestMapID)` **仅作正向补充**：在有效集合中判本图，缺席不判外图。
3. **组内难度颜色**：本图任务组内按 灰(琐碎) → 绿(易) → 黄(标准) → 橙(困难) → 红(极难) 排序；未知颜色排在红之后，disabled 最后。
4. **地区优先于颜色（选中任务之后）**：其余任务先按 `zone`（0 本图 / 1 未判定 / 2 确认外图）分组，再比颜色。因此本图灰任务会压过外图绿/黄/红任务，不会退化成全局纯颜色排序。
5. **同色次级排序**：难度等级升序 → 任务 ID 升序，保证结果确定、无抖动。完整排序键：`selected → prio → zone → color → level → questID`。
6. **原生体验不变**：header、折叠、右键菜单、物品按钮、动画、编辑模式、手柄导航全部保留原样，仅改变顺序。
7. **跨区及时刷新**：逐事件 pcall 注册 `ZONE_CHANGED` / `ZONE_CHANGED_INDOORS` / `ZONE_CHANGED_NEW_AREA` / `PLAYER_ENTERING_WORLD` / `PLAYER_LEVEL_UP` / `SUPER_TRACKING_CHANGED`，失效地图/难度/选中缓存后经 0.2s 去抖重排；对不触发事件的飞行/跑图跨区，每 1.5s 只读比较一次 `C_Map.GetBestMapForUnit`，仅在地图 ID 变化时重排；滑动动画中短暂延迟重试；编辑模式期间完全跳过重排/刷新/轮询/恢复，退出后由插件自身的低频视觉 watch 恢复。事件分发整体 `pcall` 兜底，异常写入 `ns.lastEventError` 不向客户端冒泡。
8. **布局与 taint 安全（0.1.6）**：仅保留 A2 布局后视觉重排，**不覆盖任何暴雪函数、模块字段或全局变量，完全不使用 `hooksecurefunc`，也绝不调用 `module:MarkDirty` / `module:Update` 或写 module/block 字段**。0.1.6 定位到 0.1.5 仍残留 3 处 `pcall(module.MarkDirty, module)`（停用恢复、请求刷新签名变化、停用开关）：写模块 `isDirty` 并挂 Blizzard 自己的 `dirtyCallback` 会污染 `ObjectiveTrackerFrame:Update → LayoutContents → ShouldShowMawBuffs → GetAuraDataByIndex` 的 secret 访问链路，角色升级时仍报 taint。因此 0.1.6 将 `MarkDirty` 全部移除：启用时由插件自身 0.5s 低频 `C_Timer.After` 视觉 watch 调度下一帧视觉重排；停用/退出编辑模式后不刷新 Blizzard 布局，而是按原生 `firstBlock → nextBlock` 链只做**纯视觉恢复原生顺序**（只重锚块，不写任何模块/块字段、不增长重排计数，滑动/缓存时 0.2s 延迟重试）；重排前检测视觉幂等、统一 `ClearAllPoints`、做依赖环检测拒绝自锚/环锚并 `pcall` 设置 `SetPoint`；保留缓存期间暂缓（无 cached 守卫覆盖）、97534/1707 成环回归保护，以及编辑模式跳过/退出恢复逻辑。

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
│   └── TrackerAdapter.lua   # 默认追踪器接入（A2 布局后视觉重排）
├── tests/
│   ├── test_sort_engine.lua   # 纯排序引擎离线单测
│   ├── test_questdata_map.lua # QuestData + SortEngine + TrackerAdapter 地图/颜色/区域轮询测试
│   ├── test_layout_cycle.lua  # A2 视觉重排 / 两入口 EditMode taint / 视觉 watch / 选中置顶 / 纯视觉恢复 / ClearAllPoints / 环锚检测回归测试
│   └── test_level_up.lua      # PLAYER_LEVEL_UP 颜色刷新 / 安全链路零插件代码 / 零 MarkDirty / SUPER_TRACKING_CHANGED / 事件 pcall 回归测试
└── dist/
    └── TaskTrackingSort-0.1.6.zip  # 可安装包（压缩包根目录为 TaskTrackingSort/）
```

测试可用本机 Lua 5.1 解释器运行；本机无独立 `lua` 时，项目验证使用 `redis-server` 内嵌 Lua 5.1 做语法编译，并用本机 `liblua`（5.2.4，prelude 补 `unpack` 兼容）执行离线行为测试。

## 安装方式

> 本仓库不会写入任何游戏目录；安装/卸载由用户手动完成。

1. 将 `dist/TaskTrackingSort-0.1.6.zip` 解压到插件目录（当前包 20,582 字节，SHA-256 `a57c7650247e19ce06480e992842cf7aead895fdf460c7775274c24b491ab81c`），确认最终路径为 `AddOns/TaskTrackingSort/TaskTrackingSort.toc`：
   - macOS：`/Applications/World of Warcraft/_forever_/Interface/AddOns/`
   - Windows：`...\_forever_\Interface\AddOns\`
   - 也可直接复制本仓库的 `TaskTrackingSort/` 文件夹到上述位置
2. 启动游戏，在角色选择界面「插件」中确认已启用；
3. 进入游戏执行 `/reload`（或首次登录已生效）；
4. 建议先执行 `/console scriptErrors 1` 便于发现问题。

常用命令：`/tts status`、`/tts verify`、`/tts debug`、`/tts on`、`/tts off`、`/tts bench`、`/tts help`；别名 `/ttsort`。

| 命令 | 作用 |
|---|---|
| `/tts status` | 显示编辑模式暂停状态、通道（A2/未接入）、模块来源、区域轮询状态、视觉 watch 状态、地图上下文、地图判定信号与错误计数 |
| `/tts verify` | 只读诊断：能力探测（含 `C_SuperTrack.GetSuperTrackedQuestID`）+ 当前地图上下文 + 选中任务 ID + 当前观察任务排序键（前 10 条，选中项标 `sel=1`） |
| `/tts debug` | 开/关调试输出（打印实际排序结果与排序键，便于验收） |
| `/tts on` / `/tts off` | 启用/停用排序；非编辑模式下 `off` 立即恢复暴雪原生顺序（不重载），编辑模式中退出后再恢复 |
| `/tts bench` | 排序引擎 CPU 基准（只读） |

`/tts verify` 的排序键格式为 `z0/z1/z2`：`z0` = 确认本图，`z1` = 未判定（无法可靠识别地图），`z2` = 确认外图；`c` 为颜色权重（1 灰、2 绿、3 黄、4 橙、5 红、6 未知、7 disabled）；选中（超级追踪）任务额外标 `sel=1`，该任务始终排最前。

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
- `/tts verify` — 查看当前观察任务的 `z/c/lv(/sel=1)` 排序键，快速判断地图分组与选中置顶是否生效
- **0.1.6 实机复验要点**：`/console scriptErrors 1` 后执行：① **确认已完整替换为 0.1.6**（退出游戏后删除旧 `AddOns/TaskTrackingSort/` 再解压 0.1.6，避免残留 0.1.4/0.1.5 文件）；② **角色等级升级**（例如打怪/交任务升 1 级）瞬间观察聊天框/弹窗与任务难度颜色：不再出现 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`（包括 `secureexecuterange → EditModeManager → UpdateLayoutInfo` 与 `ObjectiveTrackerFrame:Update → ScenarioObjectiveTracker:LayoutContents → ShouldShowMawBuffs` 两种栈），追踪列表颜色与排序在一次刷新后更新，`/tts status` 错误计数不增长；③ **选中（超级追踪）任务置顶**：在任务追踪器中选中/切换/取消超级追踪任务，选中任务应立即排第一（`/tts verify` 标 `sel=1`），其余任务仍按 本图→外图、灰→绿→黄→橙→红 排列；取消选中后恢复原有排序；④ 打开编辑模式 → 移动任务追踪器 → 关闭编辑模式，反复多次并在开关期间观察任务列表/切图；⑤ 非编辑模式执行 `/tts off` 应立即纯视觉恢复暴雪原生顺序（不弹错、不重建布局），`/tts on` 恢复排序；编辑模式中 `off/on` 退出后由 0.5s 视觉 watch 生效；⑥ `/reload` 后重复上述操作。确认两个入口（`EditModeManager:UpdateLayoutInfo` 与 `EditModeManagerFrame` 的 `OnUpdate`）均不再出现 taint 报错；编辑模式中排序暂停且不抖动、退出后恢复排序，追踪器位置不漂移；`/tts status` 查看“编辑模式：是（排序已暂停）/否”、通道 A2、视觉 watch 状态、`A2/重排/错误`计数与“最近内部错误”。继续回归 97534/1707 等 cached 场景，确认不再出现 `Blizzard_ObjectiveTrackerModule.lua:442: Action[SetPoint] failed because[Cannot anchor to a region dependent on it]`，并回归跨区、接交任务、滑动与 `/reload`。

## 开发路线

| 阶段 | 内容 | 状态 |
|---|---|---|
| M0 | 方案设计与文档 | 已完成（docs/DESIGN.md） |
| M1 | 16001 实机 API/结构探针，确认接入通道 | 待实机验证（探针清单见 DESIGN.md §10.2） |
| M2 | 数据层 + 排序引擎（`/tts verify`、`/tts debug`，不改追踪器） | 代码完成；离线行为测试通过，待实机 |
| M3 | A2 接入：0.1.6 完全移除 hooksecurefunc 与 MarkDirty，由插件自身 0.5s 视觉 watch 在普通上下文调度下一帧视觉重排，停用/退出编辑模式走纯视觉恢复原生顺序（保留环检测/视觉幂等/cached 暂缓）；选中（超级追踪）任务置顶 | 代码完成；待实机确认 watch 调度、角色升级与编辑模式零 taint、选中置顶与布局稳定 |
| M4 | 配置项、边缘场景、区域轮询、编辑模式跳过、可选分隔线 | 代码完成（A2/配置/区域事件+1.5s 轮询/编辑模式全跳过/运行期异常降级）；分隔线未实现（可选项），待实机 |
| M5 | 全量验收（AC 清单）与发布 | 待实机 |

### 本地已完成的验证

- Python 静态检查 217 项 0 失败：TOC 版本/文件清单、UTF-8/LF/无 BOM、禁用 API 与文件系统调用 0 命中、全插件无任何 `hooksecurefunc` 调用、无 `module.Update(` 直调、**全插件零 `MarkDirty` 调用/引用**、`TrackerAdapter` 不覆盖 `module`/`blk`/`block`/`_G`/`EditModeManagerFrame` 字段、不覆盖 `BuildQuestWatchInfos`/`CheckCachedBlocks`/`UpdateLayoutInfo`/`InvokeOnAnyEditModeSystemAnchorChanged`、`InstallA2` 只读校验并记录模块、`TickVisualWatch`/`StartVisualWatch` 存在且带 `pcall`/编辑模式跳过/`restoreNativeOnExit`/`restoreRetry`/0.5s 间隔/pending 去重、`TryInstall`/`SetEnabled` 启动 watch、`RequestRefresh` 签名变化后只调度下一帧视觉重排、`SetEnabled(false)`/编辑模式退出走 `RestoreNativeVisualOrder` 纯视觉恢复、`RestoreNativeVisualOrder`/`ScheduleRestoreRetry` 含环检测/安全锚定/不增长重排计数、`Core.lua` 版本 0.1.6 且事件分发整体 `pcall(handleEvent, event, arg1)` 并记录 `ns.lastEventError`、`PLAYER_LEVEL_UP`/`SUPER_TRACKING_CHANGED` 注册与缓存失效链路、`QuestData` 读取 `C_SuperTrack.GetSuperTrackedQuestID` 并传入 `selected`、`SortEngine` 比较器 `selected` 最前、`Compat` 探测超追踪 API、测试覆盖 PLAYER_LEVEL_UP/安全链路零插件代码/`Auras cannot be accessed when secret`/零 `MarkDirty`/选中置顶、文档版本 0.1.6 与 zip 的 TOC/Lua 内容逐字节一致。
- Lua 5.1 语法编译：由 `redis-server` 内嵌 Lua 5.1 `loadstring` 完成，5 个插件文件 + 4 个测试文件共 9 文件 0 失败。
- `tests/test_sort_engine.lua`：53 项断言 0 失败，覆盖选中（超级追踪）最前（先于地区/颜色/prio）、地区分组优先、灰→绿→黄→橙→红、未知颜色在红后、disabled 最后、prio、nil 等级、`KeysEqual` 区分 `selected` 与严格全序。
- `tests/test_questdata_map.lua`：123 项断言 0 失败，使用 mock WoW API 驱动真实 `QuestData` + `SortEngine` + `TrackerAdapter`，覆盖：
  - 同地图绿任务压过外地图黄任务；本图灰任务压过外图任意颜色；
  - `C_QuestLog.IsOnMap` 主信号、`GetInfo().isOnMap` 兜底、旧 `GetQuestLogTitle` 兜底；
  - `GetQuestsOnMap` 空表/形态不符不判负、集合命中只作正向补充；
  - `GetQuestUiMapID` 多级父子容差、大陆级不判负；`C_TaskQuest.GetQuestZoneID` 补充；
  - 地图信号全缺失时降级为 `zone=1` 且仍按组内颜色排序，不报错；
  - 选中（超级追踪）：`BuildKey` 为命中 `C_SuperTrack.GetSuperTrackedQuestID()` 的任务写入 `selected=true`，API 缺失/抛错/返回 ≤0 时安全回退 `nil`；`QuickSignature` 含超级追踪 ID（切换/取消选中触发签名变化）；
  - 区域轮询 `QuestData:PollMapChange` 与 `Adapter:CheckMapChange`（A2 通道）0.2s 去抖后仅调度下一帧重排（不调用 `MarkDirty`）、`StartZonePoll` 1.5s tick。
- `tests/test_layout_cycle.lua`：1812 项断言 0 失败，使用 mock 模块/块链/SetPoint 依赖环检测、`secureexecuterange` 与 taint 探针、插件自身 0.5s watch tick，覆盖：
  - 安全接入契约：已删除 A1/cached guard 符号与 `a2Hooked`/`HandleDeferredUpdate`；全插件 0 次 `hooksecurefunc`、0 次 `MarkDirty`（mock `MarkDirty` 会设 `addonTainted`，全部断言计数不增长且 `addonTainted/isDirty == false`）；不覆盖 `BuildQuestWatchInfos`/`CheckCachedBlocks`/`LayoutBlock`/`AnchorBlock`/`MarkDirty`/`GetBlock`；`module.Update` 保持原函数；`TryInstall` 启动 0.5s watch；`module.Update` 在 `secureexecuterange` 内执行时插件调用与 taint 均为 0、不产生定时器、统计不变；
  - A2 基础排序 + 选中（超级追踪）置顶：本图+灰→绿→黄→橙→红，选中任务始终视觉第一（即使外图红/本图灰对比），原生块链 `first/last/next/prev` 不变；视觉幂等（已满足时不再 `ClearAllPoints`/`SetPoint`，重排计数不增长）；`watchTick` 调度下一帧视觉重排；切换/取消超级追踪后仅视觉顺序变化，原生链不变；
  - 停用/启用（纯视觉恢复）：非编辑模式 `off` 立即通过 `RestoreNativeVisualOrder` 恢复原生视觉顺序（不调用 `MarkDirty`、不增加重排计数、不弹错）；`on` 经 0.2s 去抖后恢复视觉排序，且不产生额外 `MarkDirty`；
  - 97534/1707 cached 翻转回归：cached 期间暂缓重排并安排 0.2s 重试，不成环，原生链保持 `97534,1707`；缓存解除后视觉顺序恢复 `1707,97534` 且链仍不变；
  - 六块多轮原生顺序变化、popup 非任务块固定槽位；
  - module sliding / block slideInfo 延迟重试，编辑模式中到期重试跳过且不再安排新重试；
  - EditMode 两入口（入口 A `UpdateLayoutInfo`、入口 B `OnUpdate` 匿名回调）完整回归：`secureexecuterange` 内插件调用 0、taint false、统计不变、不产生定时器；编辑模式中 watch tick 只记录状态并跳过，不排重试；编辑模式中延迟回调/`RequestRefresh`/`CheckMapChange` 全部跳过；退出 `ExitEditMode` 的同步栈插件 0 调用，退出后 `watchTick` 调度下一帧恢复视觉顺序（`off` 状态恢复原生视觉顺序），退出后跨区补检可触发；
  - 编辑模式中 `off`/`on` 不立即恢复，退出后由 `watchTick` 分别纯视觉恢复原生/视觉排序；
  - 链自环安全拒绝、`ContentsFrame` 依赖首块时的环锚拒绝，记录 `lastError` 不抛错。
- `tests/test_level_up.lua`：99 项断言 0 失败，加载真实 `Core`/`Compat`/`QuestData`/`SortEngine`/`TrackerAdapter`，mock WoW API、模块、`C_Timer`、`hooksecurefunc` 与 `secureexecuterange`，覆盖：
  - 全插件 0 次 `hooksecurefunc` 注册；`module.Update` 未被替换；全链路 `MarkDirty` 调用次数为 0，Blizzard dirty 链不被污染；
  - 角色等级 50→55→60 升级时 `PLAYER_LEVEL_UP` 触发 `MarkStale` → `RequestRefresh`，难度颜色/排序键按新等级重算，去抖后仅调度下一帧重排，不调用 `MarkDirty`；`module.isDirty` 保持 false、`addonTainted` 保持 false；
  - 升级瞬间在 `secureexecuterange` 内执行 `module.Update` 时插件调用为 0、taint 为 false、不产生定时器、不访问 aura；不出现实机同款 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`；
  - `SUPER_TRACKING_CHANGED` 事件驱动选中任务置顶/切换/取消：去抖 0.2s 后下一帧视觉重排，选中任务始终第一，取消后恢复原排序，原生块链保持不变，且全程零 `MarkDirty`；
  - 下一帧 `TickVisualWatch` 恢复视觉排序且原生块链保持不变；
  - 事件处理器内部抛错时被 `pcall` 捕获并写入 `ns.lastEventError`，不会向客户端冒泡弹错。
- 未执行：本机无独立 `lua`/`luacheck`/`luajit`；行为测试由本机已有 `liblua` 5.2.4 独立 state 执行（prelude 提供 `unpack` 兼容）；也未在游戏内实测（见下）。本机无 Live 客户端验证能力，实机结论仍以用户复验为准。

### 已知待实测项（对应 DESIGN §10.2）

- 角色等级升级瞬间（`PLAYER_LEVEL_UP`）不再触发 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'` 或其它 Lua 弹错；升级后任务难度颜色与排序在一次去抖刷新 + 下一帧视觉 watch 内更新正确；确认 0.1.6 零 `MarkDirty` 后 Blizzard 自身 `dirtyCallback` 不再被插件污染。
- 编辑模式两个入口（`EditModeManager:UpdateLayoutInfo`、`EditModeManagerFrame` 的 `OnUpdate`）在 16001 实机打开/关闭编辑模式、移动追踪器、`/reload` 后不再触发 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`。
- 选中（超级追踪）任务置顶：16001 的 `C_SuperTrack.GetSuperTrackedQuestID()` 是否可用及其返回值形态，`SUPER_TRACKING_CHANGED` 事件是否注册成功/触发；切换/取消超级追踪后 0.2s 去抖 + 下一帧视觉重排在实机生效；API 缺失时安全回退为不置顶。
- 编辑模式只读检测信号在 16001 的实际方法名/返回值（`EditModeManagerFrame:IsEditModeActive()` / `ObjectiveTrackerFrame:IsInEditMode()` / `IsEditModeActive()` / `C_EditMode.IsInEditMode()`）；任一命中即跳过排序。
- A2 所需的 `module.Update`、`AnchorBlock`/`LayoutBlock`、`firstBlock → nextBlock` 块链字段是否与上游/现有测试结构一致；`C_Timer.After` 在实机可用（0.1.6 不使用 `hooksecurefunc`，也不调用 `MarkDirty`/`module.Update`）。
- `C_QuestLog.IsOnMap`、`C_QuestLog.GetInfo().isOnMap`、`C_QuestLog.GetLogIndexForQuestID` 的返回形态（布尔/多返回值）。
- `C_QuestLog.GetQuestsOnMap` 的可用性与返回结构（`questID` 字段名、是否含周边地图任务）。
- `GetQuestUiMapID`、`C_TaskQuest.GetQuestZoneID`、`C_QuestLog.GetQuestDifficultyLevel` 在 16001 的可用性。
- `QuestDifficultyColors` 键名血统（现代/经典）与 `GetQuestDifficultyColor` 返回形态（颜色表/三数值）。
- 观察任务对象 `info.quest:GetID()`、`QuestCache.Get`、`C_QuestLog.GetQuestIDForQuestWatchIndex` 的行为。
- `QUEST_WATCH_LIST_CHANGED`、`SUPER_TRACKING_CHANGED` 等事件是否在本客户端注册成功（已逐事件 pcall 保护，事件分发整体 pcall 兜底）。
- 区域事件的实际触发时机与 `C_Map.GetBestMapForUnit` 更新顺序；`C_Timer.After` 是否可用（不可用时回退低频 `OnUpdate`）。
- `module.cachedOrderList` / `numCachedBlocks` 的实际字段形态与生命周期（0.1.6 无 cached 守卫，只做只读检测与缓存期间暂缓重排/恢复；97534/1707 cached 成环回归仍需实机确认无 `SetPoint` 报错）。
- 编辑模式期间任务追踪器位置不漂移、关闭编辑模式后由 0.5s 视觉 watch 调度下一帧恢复视觉顺序；非编辑模式 `/tts off` 纯视觉恢复原生顺序后游戏本身不重建布局/不抖动；退出编辑模式后拖动位置与排序共存。
- A2 视觉重排后，视觉顺序、`/tts status` 的 A2/重排/错误计数与视觉 watch 状态、原生块链（手柄导航读取的原生链）表现是否符合预期。

## 版本记录

### 0.1.6（2026-12-22）

- **修复实机角色升级仍报 taint**（2026-12-22 12:56:03，两处入口重复报错）：
  - `secureexecuterange ← InvokeOnAnyEditModeSystemAnchorChanged ← UpdateLayoutInfo ← EditModeManager.lua:206/192`（`PLAYER_SPECIALIZATION_CHANGED` 触发）；
  - `ShouldShowMawBuffs ← Blizzard_ScenarioObjectiveTracker.lua:187 LayoutContents ← Blizzard_ObjectiveTrackerModule.lua:147 Update ← Blizzard_ObjectiveTrackerContainer.lua:82 Update ← Blizzard_ObjectiveTracker.lua:70/62 ← MixinUtil.lua:341 dirtyCallback`；
  - 两条均报 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`。
  - **根因（双重）**：① 客户端安装目录当时仍是 **0.1.4**（源码含 `hooksecurefunc(module, "Update", ...)`，与 0.1.5 报错根因一致）；② **0.1.5 仍残留 3 处 `pcall(module.MarkDirty, module)`**（`TickVisualWatch` 停用/退出编辑模式分支、`RequestRefresh` 去抖回调签名变化分支、`SetEnabled(false)` 非编辑分支）。`MarkDirty` 会写模块/容器的 `isDirty` 并把 Blizzard 的 `dirtyCallback` 排进 `RunNextFrame`；此后 Blizzard 执行 `ObjectiveTrackerFrame:Update → ScenarioObjectiveTracker:LayoutContents → ShouldShowMawBuffs` 访问 secret aura 时即因插件写入被 taint 而报错。角色升级（`PLAYER_LEVEL_UP` / `PLAYER_SPECIALIZATION_CHANGED`）触发布局刷新正好命中该链路。
  - **修复（完全零 MarkDirty、零 hook）**：
    - 移除 0.1.5 全部 3 处 `MarkDirty` 调用；全插件 0 次 `hooksecurefunc`、0 次 `module.Update` 直调、0 次 `MarkDirty` 调用/引用/写入，绝不写任何 module/block 字段。
    - 新增纯视觉恢复 `Adapter:RestoreNativeVisualOrder(module)`：只读原生 `firstBlock → nextBlock` 链，按链顺序经 `HasDesiredAnchors` 幂等检测、统一 `ClearAllPoints`、`WouldCreateAnchorCycle` 环检测、`AnchorBlockSafely`（`pcall` 设置 `SetPoint`）恢复暴雪原生视觉顺序；不调用 `MarkDirty`/`Update`、不增长 `stats.reorders`；编辑模式中设 `restoreNativeOnExit=true` 并返回；滑动/cached 期间通过 `ScheduleRestoreRetry(0.2)` 延迟重试（纯插件定时器、去重标志 `restoreRetry`）。
    - `SetEnabled(false)` 非编辑模式立即尝试纯视觉恢复；编辑模式中仅标记退出后恢复。`TickVisualWatch` 在停用状态且 `restoreNativeOnExit` 时执行纯视觉恢复。`RequestRefresh` 签名变化后改为 `ScheduleReorderRetry(module, 0)` 调度下一帧视觉重排。
    - `TickVisualWatch` 仍仅在插件自身 0.5s `C_Timer.After` 普通上下文运行；编辑模式期间所有入口继续完全跳过；启动时的 `QuestData` 逻辑继续仅只读、全体 `pcall` 兜底。
  - **新增：选中（超级追踪）任务置顶**（用户反馈“选中跟踪的任务不默认排第一个”）：
    - `SortEngine` 排序键新增最优先级 `selected`（`MakeKey(..., selected)`、`Compare` 先比较 `selected`、`KeysEqual` 比较 `selected`）：`selected → prio → zone → color → level → questID`。
    - `QuestData:GetSuperTrackedQuestID()` 只读 `C_SuperTrack.GetSuperTrackedQuestID()`（API 缺失/抛错/返回值 ≤0 回退 `nil`），`IsSuperTrackedQuest(questID)` 比较当前超级追踪 ID；`BuildKey` 将 `selected` 传入 `MakeKey`；`QuickSignature` 纳入超级追踪 ID，切换/取消选中触发签名变化；`/tts verify` 为选中任务标 `sel=1` 并打印当前选中任务 ID；`Compat` 增加 `C_SuperTrack.GetSuperTrackedQuestID` 能力探测。
    - `Core.lua` 新增注册与分发 `SUPER_TRACKING_CHANGED`：`MarkStale` + `RequestRefresh("SUPER_TRACKING_CHANGED")`，经 0.2s 去抖后由视觉 watch 重排；不调用任何改变超级追踪状态的 API。
  - **测试**：新增/扩展选中置顶、零 `MarkDirty`、纯视觉恢复、`SUPER_TRACKING_CHANGED` 与角色升级 taint 回归。4 个测试文件共 2087 项断言 0 失败（`test_layout_cycle` 1812、`test_questdata_map` 123、`test_level_up` 99、`test_sort_engine` 53）；静态检查 217 项 0 失败（含全插件零 `MarkDirty`、`RestoreNativeVisualOrder`/`ScheduleRestoreRetry` 约束与选中置顶链路）；Lua 5.1 语法编译 9 文件 0 失败。
  - **发布包**：`dist/TaskTrackingSort-0.1.6.zip`（20,582 字节，SHA-256 `a57c7650247e19ce06480e992842cf7aead895fdf460c7775274c24b491ab81c`），已删除 0.1.5 包，`dist/` 仅保留当前包与安装说明。
  - **待实机复验**：完整替换 0.1.6 后，角色升级（`PLAYER_LEVEL_UP` / 专精切换）不再出现两种 taint 栈；选中/切换/取消超级追踪任务置顶生效；编辑模式两入口、`off/on` 纯视觉恢复、97534/1707 cached、跨区/滑动/`/reload` 不回退。

### 0.1.5（2026-12-19）

- **修复实机角色升级瞬间的 taint 报错**：客户端日志 2026-12-18 21:23:49.439（技能 250→255，角色升级）后 39ms 出现 `GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`，栈为 `secureexecuterange ← EditModeManager.lua InvokeOnAnyEditModeSystemAnchorChanged ← UpdateLayoutInfo()`（以及另一个 `OnUpdate` 入口）→ `ObjectiveTrackerFrame:Update → module.Update`；已核实客户端安装目录的 0.1.4 文件哈希与仓库一致。
  - **根因**：0.1.4 虽已移除 A1 覆盖并把 `hooksecurefunc(module, "Update", ...)` 回调体缩到只剩 `C_Timer.After(0, onDeferred)`，但 `hooksecurefunc` 回调本身仍由 `module.Update` 在 `secureexecuterange` 安全栈内**同步执行**；只要安全链路调用了 `module.Update`，执行该回调就会把链路 taint，随后同链路访问 secret aura 即报错。角色升级触发布局刷新也会命中这条链路。
  - **修复**：
    - 完全移除 `hooksecurefunc` 与 `module.Update` hook（全插件 0 次 `hooksecurefunc`、0 次 `module.Update` 直调），`InstallA2` 只读校验并记录模块，不写任何暴雪函数/字段/全局变量。
    - 新增插件自身 0.5s 低频 `C_Timer.After` 视觉 watch（`StartVisualWatch`/`TickVisualWatch`）：仅在普通插件上下文中 tick；编辑模式中只记录 `editModeWasActive` 并跳过；非编辑模式且启用、通道 A2、无 pending/a2Retry 时 `ScheduleReorderRetry(module, 0)`，下一帧 `RunReorderGuarded → ReorderBlocks` 恢复视觉排序；`off` 在编辑模式中设 `restoreNativeOnExit=true`，退出后由 watch `pcall` 调用 `MarkDirty` 一次。
    - `RequestRefresh` 0.2s 去抖回调整体 `pcall` 并写入 `noteError`；`MarkDirty` 以 `pcall` 调用，无 `MarkDirty` 时改为 `ScheduleReorderRetry(module, 0)`，不再直接调用 `module.Update`。
    - `Core.lua` 事件分发提取为 `handleEvent`，`OnEvent` 用 `pcall(handleEvent, event, arg1)` 包裹：成功清空 `ns.lastEventError`，失败记录错误并在 debug 模式打印，不向客户端冒泡；`PLAYER_LEVEL_UP` 仍走 `MarkStale → TryInstall → RequestRefresh` 链路，等级升级后 `QuestData` 重建上下文并按新等级重算难度颜色。
  - **测试**：新增 `tests/test_level_up.lua`（45 项断言）覆盖 PLAYER_LEVEL_UP 颜色刷新、升级瞬间安全链路零插件代码/零 taint、不出现实机同款 secret aura 报错、watch 后视觉排序恢复、事件异常被 pcall 捕获；`tests/test_layout_cycle.lua` 适配为 watch 架构（1460 项断言），保留两入口 EditMode taint / 97534/1707 cached / 环锚 / 视觉幂等回归；4 个测试文件共 1637 项断言 0 失败（`test_layout_cycle` 1460、`test_questdata_map` 95、`test_sort_engine` 37、`test_level_up` 45）；静态检查 187 项 0 失败；Lua 5.1 语法编译 9 文件 0 失败。
  - **发布包**：`dist/TaskTrackingSort-0.1.5.zip`（19,469 字节，SHA-256 `5128221e95179d478028e72abca7bd187104bf5156117b3958656933da1c0c84`），已删除 0.1.4 包，`dist/` 仅保留当前包与安装说明。
  - **待实机复验**：角色升级观察不再弹 taint 错误且颜色排序更新；编辑模式两入口、97534/1707 cached、跨区/滑动/`/reload` 不回退。

### 0.1.4（2026-12-18）

- **修复实机 EditMode taint 报错**：`GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'TaskTrackingSort'`（18:31:42 Count 1 与 18:47:17 Count 5）。两处报错分别经 `EditModeManager:UpdateLayoutInfo → InvokeOnAnyEditModeSystemAnchorChanged` 与 `EditModeManagerFrame` 的 `OnUpdate` 匿名回调 → `InvokeOnAnyEditModeSystemAnchorChanged`，最终都汇聚到 `pcall(function() secureexecuterange(self.registeredSystemFrames, ... systemFrame:OnAnyEditModeSystemAnchorChanged()) end)`；ObjectiveTracker 系统回调同步进入 `ObjectiveTrackerFrame:Update → module.Update`。
  - **根因**：0.1.3 的 A1 直接覆盖 `module.BuildQuestWatchInfos` 与 `module.CheckCachedBlocks`，A2 的 `hooksecurefunc(module, "Update", ...)` 回调里也同步读取状态、调度重试与调用插件函数。编辑模式的安全链路通过 `secureexecuterange` 同步执行任务追踪器的 `Update`，这些插件代码在安全执行上下文内运行，污染（taint）了随后同链路访问的 secret aura 数据（`SwitchAuraDataProvider` 后的 `GetAuraDataByIndex`）而报错；插件自身不 hook `EditModeManager`、不注册 EditMode 系统、不调用任何 aura API。
  - **修复**：
    - 移除 A1 与 cached 守卫；仅保留 A2 布局后视觉重排；不覆盖任何暴雪函数、模块字段或全局变量（不写 `module.*`/`block.*`/`_G.*`/`EditModeManagerFrame.*`），只读原生 `firstBlock → nextBlock` 链做视觉重锚，不改块链与模块端点字段。
    - `hooksecurefunc` 仅调用一次，目标为 `module.Update`，回调体严格只有 `C_Timer.After(0, onDeferred)`；所有插件状态判断与重排都在延迟回调中执行，且延迟入口再次检查编辑模式。
    - 所有入口（`RequestRefresh`、`CheckMapChange`、`ReorderBlocks`、`HandleDeferredUpdate`、`ScheduleReorderRetry`、`RunReorderGuarded`、`SetEnabled`）在编辑模式期间完全跳过重排/刷新/轮询；退出编辑模式后由暴雪自身的 `ExitEditMode → Invoke… → Update` 触发 hook 延迟回调，在下一帧恢复排序（无需插件额外 hook EditModeManager）。
    - 编辑模式中 `/tts off` 不立即 `MarkDirty`，标记 `restoreNativeOnExit`，退出后延迟回调中恢复原生顺序；编辑模式中 `/tts on` 不排队刷新，退出后恢复视觉排序。
    - 重排前做视觉幂等检测（仅检查各块 `TOP` 锚点是否已满足期望顺序），已满足则跳过 `ClearAllPoints`/`SetPoint` 且不增加重排计数；仍保留统一 `ClearAllPoints`、依赖环检测、`pcall` 安全 `SetPoint`、非任务块固定槽位、滑动/cached 暂缓重试。
  - **测试**：重写 `tests/test_layout_cycle.lua` 加入两入口 EditMode taint 回归（`secureexecuterange` + taint 探针 + `UpdateLayoutInfo`/`OnUpdate` + 退出恢复 + 编辑模式中 `off/on`），并保留 97534/1707 cached、六块多轮、popup 槽位、滑动重试、链/环锚保护回归。静态检查 151 项 0 失败；Lua 5.1 语法编译 8 文件 0 失败；3 个测试文件 1523 项断言 0 失败（`test_layout_cycle.lua` 1391、`test_questdata_map.lua` 95、`test_sort_engine.lua` 37）。
  - **发布包**：`dist/TaskTrackingSort-0.1.4.zip`（19,011 字节，SHA-256 `4ba91e9363fde90318e90d2090394f423e37bed9a99e92ec5afaa86429f9ba72`），已删除 `TaskTrackingSort-0.1.3.zip`，`dist/` 仅保留当前包与安装说明。
  - **待实机复验**：打开/关闭编辑模式、移动任务追踪器、`/reload` 后确认两个入口均不再报 taint；仍需实机验证编辑模式中的位置保持与退出后的排序恢复。

### 0.1.3（2026-12-14）

- **修复实机锚点成环报错**：`Blizzard_ObjectiveTrackerModule.lua:442 AnchorBlock → SetPoint: Cannot anchor to a region dependent on it`。
  - 根因：A1 在存在 cached 块（如 97534）时按难度色序重排 `BuildQuestWatchInfos`，使非 cached 块（如 1707）排到 cached 块之前；暴雪 `LayoutBlock → CheckCachedBlocks` 提前把 cached 块插入块链，随后按新顺序处理该 cached 块时，`AnchorBlock` 锚到依赖它的块，形成 `A↔C` 依赖环。
  - A1 修复：cached 期间按 `module.cachedOrderList` 的 rank 冻结 `infos` 顺序（未入链任务保持原序排后），缓存结束后恢复排序引擎排序。
  - A2 修复：`Update` 钩子只调度下一帧 `C_Timer.After(0, ...)`，不在布局栈内同步改锚点；重排前统一 `ClearAllPoints`，再按首块锚 `ContentsFrame`、后续锚前一块的方式 `pcall` 设置安全 `SetPoint`；增加 `IsFrameDependent` / `WouldCreateAnchorCycle` 拒绝自锚/环锚；非任务块固定原槽位；滑动/编辑模式/活跃 cached 期间延迟重试；并包裹 `CheckCachedBlocks`，避免其提前插入仍被观察的 cached 块。
- **回归测试**：新增 `tests/test_layout_cycle.lua`（891 项断言），总计 3 个测试文件 1023 项断言 0 失败；静态检查 93 项 0 失败；Lua 5.1 语法编译 8 文件 0 失败。
- **发布包**：`dist/TaskTrackingSort-0.1.3.zip`（19,970 字节，SHA-256 `df76419cfe077954c141d776eb4901f6cd87f0b279769f3cfe3cc74d5a180907`），同时取代 `0.1.2.zip`。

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

- **现行方案 A（0.1.6 A2-only + 零 MarkDirty）**：仅对默认任务追踪器做布局后视觉重排——只读原生 `firstBlock → nextBlock` 链，按 §3 排序键（`selected → prio → zone → color → level → questID`）构建视觉顺序，仅调整块锚点；不覆盖 `BuildQuestWatchInfos` / `CheckCachedBlocks`，不改块链、不写模块字段，不使用任何 `hooksecurefunc`，也绝不调用 `MarkDirty` / `module.Update`。0.1.3 的 A1 源排序与 0.1.4 的 Update hook 都在 EditMode `secureexecuterange` 安全链路中被同步执行而引发 taint 报错，已分别移除；0.1.5 残留的 `MarkDirty` 会污染 Blizzard 自己的 `dirtyCallback`（`Update → LayoutContents → ShouldShowMawBuffs → GetAuraDataByIndex` 报 secret taint），0.1.6 已全部移除，改由插件自身 0.5s 低频视觉 watch 在普通插件上下文调度下一帧视觉重排，停用/退出编辑模式时纯视觉恢复原生顺序。不采用自建追踪器（方案 B），因需复刻大量原生交互且维护成本高。
- **组合语义**：选中（超级追踪）任务永远最前；其后地区分组永远先于颜色；组内按 灰→绿→黄→橙→红（未知在红后，disabled 最后）。`GetQuestsOnMap` 只用于“确认本图”，不作为“确认外图”的证据。
- **主要风险**：该官方产品对 UI 的定制/封装差异——1.60.1 是国服专属产品版本，其 UI 仍可能与上游 wow-ui-source 存在结构差异（按 DESIGN.md §10.2 探针在 M1/M5 实机验证，A2 不可用时静默停用）；颜色表血统差异（双方案识别 + RGB/公式兜底）；与其他追踪器类插件的协同（A2 不覆盖暴雪方法、不 hook 任何函数，与其他插件互不侵入；视觉重排幂等；冲突时可 `/tts off` 回退）；原生块链不变时手柄导航仍按暴雪原生顺序读取。
- **零污染**：不改暴雪文件、不覆盖暴雪函数/模块字段/全局变量、不调用改变观察列表的 API、不读取 secret/受保护值、插件代码不进入 EditMode 安全链路，删除插件即完全恢复原版。

## 文档

- 技术方案：[docs/DESIGN.md](docs/DESIGN.md)

## 兼容性与合规说明

本插件仅面向官方正版授权的《魔兽世界：无限》（WoW: Forever）国服客户端（wowf 产品线，Interface `16001`）设计；其他版本（含暴雪正式服/怀旧服）未做适配，未知版本上应安全禁用而非报错。项目遵守以下硬约束（详见 [DESIGN.md §2](docs/DESIGN.md)）：

1. **合规**：遵循暴雪对官方客户端的插件政策——仅本地 UI 排序/展示增强，不含自动化、外挂、RMT、修改核心文件或内存等违规功能；无网络通信与数据上传。
2. **文件边界**：只在 `_forever_/Interface/AddOns/task-tracking-sort/`（安装目录 `TaskTrackingSort/`）内写文件，不改动客户端其他任何文件（含 CASC/Data、WTF）；卸载（删除插件目录）即完全恢复默认行为，无残留。
3. **运行期安全**：不给保护帧/敏感路径引入 taint；不覆盖暴雪函数与全局变量、不使用 `hooksecurefunc`、不调用 `MarkDirty`/`module.Update`、不写模块/块字段；插件仅通过自身 `C_Timer.After` 在普通上下文执行视觉重排与纯视觉恢复；编辑模式期间完全跳过；A2 不可用或连续异常时自动降级（A2 → 静默禁用），不报错中断游戏 UI。
4. **测试只读**：验证只使用只读探针（`/run print`、`/fstack`、`/tts status`），不写入游戏状态。

发布以标准插件压缩包形式提供，遵循暴雪插件政策：免费、无自动化、无交易功能；分发渠道限定为官方产品社区认可的插件目录，不涉及任何其他生态。安装/卸载仅涉及插件目录与客户端官方 `SavedVariables` 机制，不会修改客户端任何文件。
