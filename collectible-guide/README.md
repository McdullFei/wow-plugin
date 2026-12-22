# CollectibleGuide（采集 / 拾取点指引）

面向《魔兽世界：无限》国服官方客户端（wowf 1.60.1.71309 / Interface `16001`）的本地 UI 插件：内置 Waypoint Tracker 坐标数据，把**任务要求拾取/收集的对象**标在当前地图，并在世界地图与屏幕上给出指引。

- 插件版本：`0.2.3`
- 插件本体目录：`CollectibleGuide/`
- 设计文档：[task-tracking-sort/docs/COLLECTIBLE_GUIDE.md](../task-tracking-sort/docs/COLLECTIBLE_GUIDE.md)
- 发布包：`dist/CollectibleGuide-0.2.3.zip`
- 许可证：GPL-3.0，见 [`LICENSE`](LICENSE)；第三方来源与署名见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)

## 功能

- **内置坐标数据**：从 Waypoint Tracker 1.6.0 转换 **463 条任务目标对象坐标**，覆盖 29 张地图；只保留任务 `needs` 明确要求的 `object` 目标，不再内置草药/矿石、宝箱、书籍或图书馆馆藏等非任务对象。打开地图即可看到当前任务相关目标，不需要先执行 `/cg here`。
- **覆盖缺口诊断**：`/cg status` 显示当前地图、内置/用户条目数、状态分布、任务日志中每个任务的收录条数与最近目标距离；`/cg find <任务名|任务ID>` 按任务名或 ID 查收录；`/cg near` 列出当前地图最近的未完成目标。上游任务存在但内置库没有坐标时，会直接提示用 `/cg here` 补点。
- **世界地图 Pin**：在当前地图画布上显示条目，复用原生 Ctrl+左键用户标记图集（`Waypoint-MapPin-Tracked` / `Waypoint-MapPin-Untracked`）。点击 Pin 选中目标，鼠标悬停显示标签、坐标与状态。挂接地图显示/隐藏、切换、画布缩放与尺寸变化，并在世界地图打开后延迟重试一次，避免首次打开时画布尚未布局完成。
- **状态样式**：选中使用 Tracked 图集；可拾取使用 Untracked；已拾取半透明去饱和；已完成隐藏；未知状态半透明。
- **唯一用户路点**：选中条目后写入原生用户路点，并在下一帧尝试超追踪；失败自动重试一次。`/cg clear` 只在用户没有手动改过路点时恢复原路点。
- **屏幕方向提示**：选中条目后，优先锚定 `C_Navigation.GetFrame()` 并显示竖向光柱；导航帧不可用时按玩家与目标的同地图坐标差绘制屏幕边缘箭头。插件无法直接在世界空间创建星光/光柱，这两类效果都依赖客户端原生导航帧；没有选中条目或没有创建用户路点时不会显示。不依赖 `GetTargetState()`，避免目标在屏幕内却因暴雪内部状态不可见而消失。
- **完成度**：支持任务完成、任务目标完成、背包物品数量与手动完成。`picked`（已拾取/目标完成）与 `done`（任务完成或手动完成）严格区分。内置条目在缺少任务/物品数据时按可指引处理，不会因“未知”而隐藏屏幕提示。
- **字符隔离**：`/cg here` 生成的用户记录按角色保存；默认列表只显示当前角色，`/cg list all` 才查看全部角色。
- **性能**：内置数据加载时建立“按地图 / 按 ID”索引；当前地图最多显示 240 个普通 Pin，选中项不受上限限制、始终可见；屏幕提示与地图 Pin 独立。
- **安全降级**：所有可能缺失的 API 都先探测再调用，写入类 API 全部 `pcall` 保护；缺 `C_Navigation`、`SetUserWaypoint`、图集或事件时只降级，不报错。`/cg status` 会输出 Pin 刷新原因（`no-canvas`、`no-map`、`no-entries`、`all-hidden`、`pin-error` 等），便于区分数据缺失与渲染问题。

## 安装

1. 退出游戏。
2. 解压 `dist/CollectibleGuide-0.2.3.zip`，把压缩包内的 `CollectibleGuide` 文件夹放到客户端的 `Interface/AddOns/` 下：
   - macOS：`/Applications/World of Warcraft/_forever_/Interface/AddOns/CollectibleGuide/`
   - Windows：`...\_forever_\Interface\AddOns\CollectibleGuide\`
3. 最终结构必须是 `AddOns/CollectibleGuide/CollectibleGuide.toc`，不能多套一层目录。压缩包根目录的 `LICENSE`、`THIRD_PARTY_NOTICES.md` 不需要放进 `AddOns/`，保留在解压目录即可。
4. 启动游戏，在角色选择界面确认 `CollectibleGuide` 已启用；进入游戏后执行 `/reload`。

本仓库不会写入游戏安装目录；复制、升级和卸载都由用户手动完成。

## 命令

| 命令 | 作用 |
|---|---|
| `/cg` / `/cg help` | 显示帮助 |
| `/cg here [标签]` | 记录当前地图 / 当前站位为一条用户采集点；省略标签时自动生成 |
| `/cg list [all]` | 列出当前地图条目（含内置数据）；`all` 列出全部角色与地图 |
| `/cg pin <id\|序号>` | 选中条目并设置唯一用户路点；也可用 `/cg select` |
| `/cg clear` | 取消选中并恢复原路点；不删除数据 |
| `/cg scan` | 列出任务日志中的 object/item 目标，按 `questIDs` / `objectiveQuestIDs` 匹配内置数据；无覆盖时提示 `/cg here` |
| `/cg find <任务名\|任务ID\|条目名>` | 按任务名、任务 ID 或条目名搜索；输出收录条数、所在地图与条目列表，0 条时给出 `/cg here` 提示 |
| `/cg near [数量]` | 按当前地图与玩家坐标列出最近的未完成目标（默认 5 条），距离用地图跨度百分比表示 |
| `/cg delete <id>` | 删除当前角色的用户记录（内置记录不可删） |
| `/cg done <id>` / `/cg undo <id>` | 手动标记完成 / 撤销手动完成 |
| `/cg on` / `/cg off` | 启用 / 停用地图 Pin 与屏幕提示；`off` 会恢复路点 |
| `/cg waypoint on\|off` | 是否占用原生唯一用户路点；关闭后仍可选中并显示 Pin/屏幕提示 |
| `/cg status` | 显示版本、启用状态、能力探测、当前地图/父地图、内置/用户条目数、状态分布、任务日志收录、最近目标距离、Pin 渲染诊断与屏幕提示原因 |
| `/cg debug` | 开 / 关调试输出 |
| `/cg export` | 把当前角色的用户记录以 Lua 表打印到聊天框 |
| `/cg probe` | 运行实机 P0 探针：能力矩阵、API、图集、事件、导航帧与可逆路点往返 |

斜杠别名：`/cg`、`/cguide`。

内置条目 ID 形如 `wt:o:138492:1417:625:338`，可用 `/cg list` 查看当前地图的前
50 条，或 `/cg list all` 后按标签/ID 选中。0.2.3 沿用 0.2.2 的过滤规则，只生成任务
`needs` 直接引用的 `wt:o:*` 条目，不生成 `wt:q:*` 任务区域条目；旧存档中已选中的
`wt:q:*` ID 升级后自然失效，不影响其他记录。

## 内置数据

0.2.3 的内置数据与 0.2.2 相同，由 [`tools/import_waypointtracker.py`](tools/import_waypointtracker.py)
从 Waypoint Tracker 1.6.0 的 `WaypointTracker_Data` 生成，产物为
`CollectibleGuide/DataBuiltin.lua`，加载时调用 `Data:SetBuiltin`，运行时**不依赖**
Waypoint Tracker。

当前统计（`tools/import_report.json`）：

| 项目 | 数量 |
|---|---|
| 对象记录 ID | 2571（其中 2347 个有坐标） |
| 任务 `needs` 中的 object 目标 ID | 477（其中 83 个有坐标且名称有效） |
| 内置任务目标条目 | 463 |
| 剔除对象 | 2264 个对象 / 8046 个坐标条目 |
| 任务记录 ID | 6029（其中 1151 个有区域坐标） |
| 任务区域条目 | 0（1270 个区域条目全部剔除） |
| 物品记录 ID | 7158 |
| 覆盖地图 | 29 |
| 重复 ID / 无效记录 | 0 / 0 |

分类分布：

| 分类 | 条目数 |
|---|---|
| 任务目标对象 `quest-object` | 463 |

过滤规则依据：

- 上游 WTL1 的 `O`（object）记录**没有显式子类型**，唯一可靠的任务语义是
  `Q` 记录的字段 9（`needs`）。只有在该字段中以 `O` 引用的对象才会保留：
  **任务要求交互/拾取的对象目标**。
- 仅出现在 giver（字段 4）/ ender（字段 5）中的对象不保留；任务区域（字段 6）
  不生成任何条目。
- `I` 记录可以识别“对象 → 任务物品”来源，但实测会把 39 个图书馆书籍对象、
  草药/矿石等非直接任务对象一并带回；为保持“任务目标驱动、越少越干净”，
  本版本**不使用物品来源扩展**。
- 无名 `Object #<id>` 对象不保留；图书馆书籍、信件/卷轴、宝箱等不再作为分类
  保留。若某个草药/矿石/书籍本身被任务 `needs` 直接引用为 object 目标，则按
  `quest-object` 保留（以任务为准），例如 Copper Vein。
- 每个条目保留 `questIDs`（全部关联任务）与 `objectiveQuestIDs`（直接要求该
  对象的任务），便于后续按任务关联显示。

说明：

- 上游坐标为 0–1000（0.1% 单位），已转换为插件使用的 0–100；对象 ID、
  名称与关联关系保留。
- 同一对象跨 `World` / `Curated` / `Forever` / `ReferenceData` 去重，
  坐标取并集；名称按 `community > att > world` 取非空值。
- 内置标签沿用上游英文名称，本版本不做本地化；可用 `/cg here` 记录自己的
  中文标签，用户记录优先显示在列表中。
- 数据集只有任务目标一类，因此不提供分类开关。最密集的地图 1433 有 85 条，
  地图 2521 有 81 条，均低于 240 个普通 Pin 的展示上限；上限逻辑保留作为兜底。

### 覆盖缺口与兜底（样例：奈兹里奥克 / Q585）

0.2.3 的内置库只包含现代 store 能提供的坐标，**不是所有任务目标都能自动出 Pin**。
以用户反馈的「奈兹里奥克」为例：

- 上游 Waypoint Tracker 1.6.0 中存在该任务（Q585，英文 `Speaking with Nezzliok`），
  `Curated.lua` 的 `needs` 字段直接引用 `O2891`、`O2892`、`O2893` 三个 object。
- 但这三个 object 在 `World.lua` / `Curated.lua` / `Forever.lua` /
  `ReferenceData.lua` 四个现代 store 中**没有 O 记录**，只有旧版合并库
  `Data.lua` 里的旧 zone 33（荆棘谷）坐标；当前导入脚本不读取旧库，也没有
  旧 zone → 现代 uiMapID 的可靠映射，因此 0.2.3 不会为 Q585 生成 `wt:o:*` 条目。
  荆棘谷现代地图 1434 只有 1 条内置条目（Bloodsail Trunk，29.8 / 71.0）。
- 统计上，477 个 `Q.needs` 直接 object 目标里，306 个在四个现代 store 中没有
  O 记录，其中 304 个只在旧 `Data.lua` 有坐标（涉及 228 个任务）；按当前
  可导入数据计算，约 394 个目标没有内置条目（涉及 317 个任务）。因此遇到任务
  目标没有 Pin 时，先判断是数据缺口还是渲染问题。

判断与补点流程：

1. 执行 `/cg status`：看“当前地图”是否在内置覆盖的 29 张图内、当前地图内置
   条目数、任务日志中该任务的“收录”条数，以及“地图 Pin”的 `原因=`。
   `原因=ok` 且有可见条目说明渲染链正常；`收录 0 条` 说明数据缺口。
2. 执行 `/cg find 奈兹里奥克`（或 `/cg find 585`）：若显示“收录 0 条”，
   即内置库没有该任务目标坐标。
3. 走到任务目标旁执行 `/cg here 奈兹里奥克`，再用 `/cg list` / `/cg pin <id>`
   选中该用户记录。用户记录按角色保存，可正常显示地图 Pin 与屏幕提示。
4. 若 `/cg status` 的 Pin 原因不是 `ok`（如 `no-canvas`、`no-map`、`pin-error`），
   则是渲染/API 问题，请把该行与 `/cg probe` 输出一并反馈。

自动标与手动补点的边界：

- **能自动标**：现代 store 中有 O 坐标、且被任务 `needs` 直接引用的 83 个对象，
  共 463 条坐标，覆盖 29 张地图。
- **不能自动标**：上游只有旧 `Data.lua` 坐标、或四个现代 store 完全没有 O 记录
  的任务对象；这些任务仍可用 `/cg here` 现场补点，插件不会凭空生成坐标。

### 重新生成数据

```bash
cd collectible-guide
python3 tools/import_waypointtracker.py
python3 tools/import_waypointtracker.py --check   # 只校验现有产物是否一致
```

脚本只读取 `tools/upstream/WaypointTracker-v1.6.0.zip`，不访问插件运行时代码；
如果 ZIP 不存在，会打印官方下载地址。更新上游版本时需要同时更新脚本内的
来源版本、测试中的统计值与 `THIRD_PARTY_NOTICES.md` 的版本记录。

### 用户记录（推荐补充）

1. 走到目标点，执行 `/cg here 任务名或目标名`。
2. 用 `/cg list` 找到记录，再执行 `/cg pin <id>` 选中。
3. 选中后如果需要取消：`/cg clear`。

用户记录保存在账号级 `CollectibleGuideDB.userEntries` 中，通过 `character`
字段区分角色；手动完成状态保存在角色级 `CollectibleGuideCharDB.completed` 中。

## 升级与回退

### 升级

1. 退出游戏。
2. 删除 `AddOns/CollectibleGuide/` 旧目录。
3. 解压新版发布包，保持 `AddOns/CollectibleGuide/CollectibleGuide.toc` 结构。
4. 重新进入游戏并执行 `/reload`。

`SavedVariables` 由客户端标准机制保存，按上述步骤升级不会丢失用户记录。
0.2.3 的 `DataBuiltin.lua` 与 0.2.2 完全一致；0.2.3 只增加诊断与兜底命令，
不改变内置条目。旧版中的草药、矿石、宝箱与图书馆书籍 Pin 不会回来。

### 完全回退

1. 执行 `/cg clear` 和 `/cg off`，恢复插件占用过的用户路点。
2. 退出游戏，删除 `AddOns/CollectibleGuide/`。
3. 如需连同配置一起清除，再删除客户端生成的 `WTF/.../SavedVariables/CollectibleGuide.lua`
   与 `CollectibleGuideCharDB` 相关保存文件；不删除也不影响客户端默认功能。

删除插件目录后，客户端恢复默认行为；插件不修改任何客户端核心文件、CASC/Data
或 WTF 以外由客户端自行维护的内容。

## 测试

离线检查器沿用仓库现有方式：静态扫描 + 通过 `redis-server` 内嵌 Lua 5.1
编译/执行测试。

```bash
cd collectible-guide
python3 tests/run_checks.py                # 静态 + 编译 + 全部 Lua 5.1 测试
python3 tests/run_checks.py --static-only  # 只做静态检查
```

当前结果（0.2.3）：

- 静态检查：13 个 Lua 文件，0 失败
- Lua 编译：13 个文件，0 失败
- 单元/集成测试：8 个文件，336 个断言，0 失败
  - `test_builtin_data.lua`：48（任务目标统计、分类、索引、抽样、任务元数据）
  - `test_data_store.lua`：47（含内置提供者、地图索引、降级）
  - `test_diagnostics.lua`：32（任务日志匹配、任务名/ID 查询、最近目标、状态/来源统计）
  - `test_map_screen_math.lua`：60（含 Pin 上限、选中优先、成功渲染路径、地图脚本钩子、屏幕状态与导航位置判定）
  - `test_nav.lua`：29
  - `test_progress.lua`：18
  - `test_runtime_smoke.lua`：64（含内置条目无 `/cg here` 选中、真实数据集成、`/cg status`/`find`/`near`/`scan` 诊断、世界地图打开延迟刷新）
  - `test_util.lua`：38

静态检查覆盖：TOC 版本/Interface/SavedVariables/X-License、TOC 文件清单、
UTF-8/CRLF、自动化/网络/CVar/文件系统等禁用模式、核心版本号、`Compat.lua`
路点 API 的 `pcall` 保护。

数据完整性测试会核对：任务目标过滤前后统计、单一 `quest-object` 分类、
`DataBuiltin.lua` 的 29 张地图索引、无 `Object #` 无名条目、无 `wt:q:*` 任务区域、
无图书馆分组、每个条目的 `objectiveQuestIDs`、Shards of Myzrael / Copper Vein /
Sealed Barrel / Dropped Pouch 样本，以及非任务草药、图书馆书籍与物品来源对象的
剔除。诊断测试覆盖 Q585 这类“上游有任务、内置库 0 条”的零覆盖路径。

## 合规与安全

- 只做本地 UI 增强：地图 Pin、屏幕箭头、命令输出与用户路点读写。
- 不包含自动化、外挂、RMT、战斗施法/移动/目标选择、网络通信或文件系统调用。
- 不修改客户端核心文件、内存或 CASC/Data；只写插件自身目录，以及客户端标准
  `SavedVariables`。
- 内置数据来自 Waypoint Tracker 1.6.0 的公开数据包；CollectibleGuide 及派生数据
  以 GPL-3.0 分发，上游 MIT/GPL/CC BY 组件保留各自署名，详见
  [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。
- 必须保留的 ForeverDB.net 署名：
  `Data from ForeverDB.net (https://foreverdb.net)`。
- 未导入 PinBook、Arka、ForeverBookCollection、HandyNotes 或其他插件的数据；
  运行时也不依赖 Waypoint Tracker。
- 删除插件目录即可完全还原客户端默认行为。
- 设计目标为零 taint、任何异常不中断 UI；离线测试无法证明实机 taint 表现，
  需按下方清单实机验证。

## 已知待实机验证项（0.2.3）

建议进入游戏后执行 `/cg probe`、`/cg status`，把输出反馈回来，按以下顺序确认：

1. **诊断输出**：`/cg status` 应显示版本 0.2.3、当前地图与父地图、内置覆盖
   （463 条 / 29 张图）、当前地图内置/用户条目数、状态分布、任务日志中每个任务
   的收录条数、最近目标距离，以及“地图 Pin”和“屏幕提示”两行诊断。
2. **Q585 零覆盖样例**：在荆棘谷接到「奈兹里奥克」后执行
   `/cg find 奈兹里奥克` 或 `/cg find 585`，应显示“收录 0 条”并提示
   `/cg here`；地图 1434 在 Pin 原因为 `ok` 时只应显示 Bloodsail Trunk
   （29.8 / 71.0）1 条内置条目。走到目标旁 `/cg here 奈兹里奥克` 后应出现用户
   记录，可 `/cg pin <id>` 选中。
3. **最近目标**：`/cg near` 在当前地图有可用内置条目时列出最近未完成目标，
   距离格式形如 `15.8%`；任务目标都被标记完成后应提示无未完成目标。
4. **地图 Pin 渲染链**：打开世界地图后查看 `/cg status` 的“地图 Pin”行：
   `原因=ok` 表示数据与画布都正常；若为 `no-canvas`、`no-map`、`no-entries`、
   `all-hidden`、`pin-error`，请把该行与 `/cg probe` 输出反馈。切换地图、缩放、
   拖动后 Pin 应刷新且不重复。
5. **屏幕提示前提**：屏幕星光/光柱只在**已选中条目**（内置或用户记录）后出现；
   插件不能凭空在世界空间创建星光/光柱。选中后 `picked` / `unknown` 也会显示，
   `done` / `disabled` 隐藏；导航帧可用时显示图标与竖向光柱，不可用时显示屏幕
   边缘箭头。若站在目标旁但未选中任何条目，主界面不会出现提示，这是预期行为。
6. **内置数据加载**：`/cg status` 显示内置条目 463、覆盖 29 张地图；切换几张地图后
   地图上只出现任务目标 `wt:o:*` Pin，不再出现草药、矿石、宝箱、图书馆书籍或
   任务区域 Pin。
7. **Pin 上限与选中**：最密集的地图 1433 有 85 条、地图 2521 有 81 条，均低于
   240 上限；仍建议用 `/cg list` 找一个条目并 `/cg pin <id>`，确认选中项与屏幕
   提示正常。
8. **任务元数据**：Shards of Myzrael（地图 1417，62.5 / 33.8）应保留
   `objectiveQuestIDs = {656}` 与 `questIDs = {642, 656}`；若后续按任务过滤，
   可直接消费这两个字段。
9. **阿拉希高地抽样**：地图 1417 过滤后 7 条，只应保留 Shards of Myzrael、
   Sealed Barrel 与 Dropped Pouch 三个任务目标；Silver Vein（非任务草药）、
   Anastasia's Stash（仅物品来源）和图书馆书籍不应出现，旧 `wt:q:*` Pin 也不应出现。
10. **路点 API**：`C_Map.GetUserWaypoint` / `SetUserWaypoint` / `ClearUserWaypoint`
    的实际签名、返回值和 `UiMapPoint` 构造方式；`/cg probe` 会对旧路点做快照、
    写入、读回、恢复。
11. **超追踪**：`C_SuperTrack.SetSuperTrackedUserWaypoint` 是否必须在下一帧调用；
    一次重试是否足够。
12. **导航帧**：`C_Navigation.GetFrame()` 返回的 frame 是否可被 `SetPoint` 锚定；
    `HasValidScreenPosition` 的调用方式与时机；`NAVIGATION_FRAME_CREATED` /
    `DESTROYED` 事件是否存在。
13. **世界地图画布**：`WorldMapFrame:GetCanvas()` 或
    `WorldMapFrame.ScrollContainer.Child` 在本客户端是否可用；Pin 在缩放、拖动、
    切换地图后的位置与层级；85 个 Pin 的帧率。
14. **图集**：`Waypoint-MapPin-Tracked`、`Waypoint-MapPin-Untracked`、
    `Navigation-Tracked-Arrow` 是否存在；去饱和效果是否可见。
15. **完成度**：`C_QuestLog.GetQuestObjectives` 的目标字段（`finished` /
    `numFulfilled` / `numRequired`）与 `GetLogIndexForQuestID` 的实际返回；
    object/item 目标类型字符串；内置对象带 `itemID` 时背包数量判定是否符合预期。
16. **事件与 taint**：运行事件列表中的事件是否被客户端接受；与 Leatrix Maps、
    OpenMap、Books on Map Forever、TomTom、Waypoint Tracker 同时安装时是否报错、
    重复 Pin 或无限刷新。
17. **SavedVariables**：`/reload`、退出重进、切换角色后，用户记录、选中状态与
    手动完成状态是否按预期持久化。
18. **许可证展示**：客户端插件列表是否接受 `X-License: GPL-3.0`；发布包根目录的
    `LICENSE` 与 `THIRD_PARTY_NOTICES.md` 是否随包保留。

在完成上述实机验证前，请把本版本视为“离线测试通过、待实机验收”，不要直接用于
依赖精确导航的场景。
