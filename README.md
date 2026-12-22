# wow-plugin

面向《魔兽世界：无限》（WoW: Forever）国服官方客户端（wowf `1.60.1.71309` / Interface `16001`）的自研插件集合，后续会持续扩充。每个插件独立成目录，分别维护自己的 README、源码、测试、设计文档与发布包。

当前包含两个插件：

- **TaskTrackingSort**：默认任务追踪器排序增强，选中（超级追踪）任务置顶，当前地图任务优先，组内按难度颜色排序，跨区域自动重排。
- **CollectibleGuide**：采集/拾取点指引，内置 Waypoint Tracker 任务目标对象坐标库，提供世界地图 Pin、屏幕方向提示与用户补点。

> 两个插件均已通过离线静态检查、Lua 5.1 语法编译与离线测试，但**尚未完成 16001 实机验收**。在实机验证完成前，请按“离线测试通过、待实机验证”的版本状态使用；安装、升级和卸载均由用户手动完成。

## 快速开始

仓库实际 remote 为 `git@github.com:McdullFei/wow-plugin.git`：

```bash
git clone git@github.com:McdullFei/wow-plugin.git
cd wow-plugin
```

本仓库不会自动写入游戏安装目录，也不提供安装脚本。请从各插件 `dist/` 目录取得发布包，按[安装与升级](#安装与升级)手动复制到客户端 `AddOns/`。

## 插件一览

| 插件 | 版本 | 功能 | 状态 | 详细说明 |
|---|---|---|---|---|
| **TaskTrackingSort** | 0.1.6 | 默认任务追踪器排序：选中（超级追踪）任务始终置顶；其余任务当前地图优先，组内按难度颜色 **灰 → 绿 → 黄 → 橙 → 红** 排序（未知颜色在红后，停用最后）；飞行/跑图跨区域后自动重排；仅保留 A2 布局后视觉重排（不覆盖暴雪函数/字段、不改块链、不使用 `hooksecurefunc`、不调用 `MarkDirty`/`module.Update`，由插件自身 0.5s 低频视觉 watch 调度下一帧重排，停用/退出编辑模式纯视觉恢复原生顺序）；修复角色升级与编辑模式 `secureexecuterange` 链路上的 secret aura taint 报错。 | 静态检查 217 项、Lua 5.1 语法编译与离线行为测试（4 文件 2087 断言）通过；待 16001 实机复验。 | [task-tracking-sort/README.md](task-tracking-sort/README.md) |
| **CollectibleGuide** | 0.2.3 | 内置 Waypoint Tracker 1.6.0 任务目标对象坐标库（463 条条目 / 29 张地图，只保留任务 `needs` 直接要求的 object 目标，不含草药矿石、宝箱、书籍或任务区域）；当前地图原生同款 Pin（挂接地图切换/缩放并在打开后延迟重试）；唯一用户路点；屏幕星光与屏幕外边缘箭头；`/cg status` 诊断当前地图/任务覆盖/Pin 与屏幕原因；`/cg find` / `/cg near` 查询与补点兜底；`/cg here` 补充手记；`/cg scan` 扫描任务目标。 | 离线静态检查、编译与 336 条断言通过；待 16001 实机验证。 | [collectible-guide/README.md](collectible-guide/README.md) |

### 发布包

| 插件 | 当前发布包 | 大小 | SHA-256 |
|---|---|---|---|
| TaskTrackingSort | [`dist/TaskTrackingSort-0.1.6.zip`](task-tracking-sort/dist/TaskTrackingSort-0.1.6.zip) | 20,582 字节 | `a57c7650247e19ce06480e992842cf7aead895fdf460c7775274c24b491ab81c` |
| CollectibleGuide | [`dist/CollectibleGuide-0.2.3.zip`](collectible-guide/dist/CollectibleGuide-0.2.3.zip) | 61,819 字节 | `458449b68ff20255425e71f43e123a1f23a455864d49a8eccab395c41d7cc4f8` |

两个发布包均已通过 `unzip -t` 校验；插件文件夹均位于压缩包根目录（`<插件名>/<插件名>.toc`）。CollectibleGuide 包根目录还带有 `LICENSE` 与 `THIRD_PARTY_NOTICES.md`，说明见[许可与第三方数据](#许可与第三方数据)。

`dist/` 只保留当前版本发布包；被新版本取代的历史包不随仓库分发。

## 目录结构

```text
wow-plugin/
├── README.md                          # 仓库主页（本文件）
├── task-tracking-sort/
│   ├── README.md                      # TaskTrackingSort 功能、安装、命令、验证与版本记录
│   ├── TaskTrackingSort/              # 插件本体（复制/解压到 AddOns）
│   │   ├── TaskTrackingSort.toc
│   │   ├── Core.lua                   # 命名空间、DB、事件泵、/tts 命令
│   │   ├── Compat.lua                 # 客户端 API 能力探测与降级选择
│   │   ├── QuestData.lua              # 任务元数据、地图判定与代际缓存
│   │   ├── SortEngine.lua             # 纯排序键与严格全序比较器
│   │   └── TrackerAdapter.lua         # 默认追踪器接入（A2 布局后视觉重排）
│   ├── docs/
│   │   ├── DESIGN.md                  # TaskTrackingSort 技术方案与验收设计
│   │   └── COLLECTIBLE_GUIDE.md       # CollectibleGuide 可行性方案与 MVP 验收
│   ├── tests/
│   │   ├── test_sort_engine.lua       # 纯排序引擎离线测试
│   │   ├── test_questdata_map.lua     # 地图判定、颜色排序、区域轮询测试
│   │   ├── test_layout_cycle.lua      # A2 视觉重排 / 两入口 EditMode taint / 视觉 watch / 选中置顶 / 纯视觉恢复 / 环锚检测回归测试
│   │   └── test_level_up.lua          # PLAYER_LEVEL_UP 颜色刷新 / 安全链路零插件代码 / 零 MarkDirty / SUPER_TRACKING_CHANGED / 事件 pcall 回归测试
│   └── dist/
│       ├── TaskTrackingSort-0.1.6.zip # 当前发布包
│       └── 安装说明.md
└── collectible-guide/
    ├── README.md                      # CollectibleGuide 功能、安装、命令、数据与验证
    ├── LICENSE                        # GPL-3.0 全文
    ├── THIRD_PARTY_NOTICES.md         # Waypoint Tracker / ForeverDB 等来源与署名
    ├── CollectibleGuide/              # 插件本体（复制/解压到 AddOns）
    │   ├── CollectibleGuide.toc
    │   ├── Util.lua
    │   ├── Data.lua
    │   ├── DataBuiltin.lua            # 由导入脚本生成的 Waypoint Tracker 数据
    │   ├── Store.lua
    │   ├── Progress.lua
    │   ├── Diagnostics.lua            # 任务日志/条目查询、最近目标与状态统计
    │   ├── Nav.lua
    │   ├── MapPins.lua
    │   ├── ScreenMarker.lua
    │   ├── Compat.lua
    │   ├── Probe.lua
    │   ├── Commands.lua
    │   └── Core.lua
    ├── tools/
    │   ├── import_waypointtracker.py  # 可复现的 WTL1 -> Lua 数据导入脚本
    │   ├── import_report.json         # 数据来源、统计与样本
    │   └── upstream/
    │       └── WaypointTracker-v1.6.0.zip
    ├── tests/
    │   ├── run_checks.py              # 静态扫描 + 编译 + 全部 Lua 测试
    │   ├── test_builtin_data.lua
    │   ├── test_data_store.lua
    │   ├── test_diagnostics.lua
    │   ├── test_map_screen_math.lua
    │   ├── test_nav.lua
    │   ├── test_progress.lua
    │   ├── test_runtime_smoke.lua
    │   └── test_util.lua
    └── dist/
        └── CollectibleGuide-0.2.3.zip # 当前发布包
```

说明：macOS 生成的 `.DS_Store` 等系统文件不属于仓库结构，未列入上树。

## 安装与升级

### 适用客户端

两个插件均面向官方正版授权的《魔兽世界：无限》（WoW: Forever）国服客户端，wowf 产品线 `1.60.1.71309`，Interface `16001`。其他版本（包括暴雪正式服/怀旧服）未做适配；未知版本上应安全禁用，而不是假定兼容。

### 游戏内路径

- macOS：`/Applications/World of Warcraft/_forever_/Interface/AddOns/`
- Windows：`...\_forever_\Interface\AddOns\`

最终目录必须是 `AddOns/<插件名>/<插件名>.toc`。如果解压后出现 `AddOns/<插件名>/<插件名>/<插件名>.toc`，说明多套了一层目录，需要把内层插件文件夹上移。

### 首次安装

1. 退出游戏。
2. 从[发布包](#发布包)下载当前版本。
3. 按插件解压/复制：
   - **TaskTrackingSort**：将 `TaskTrackingSort-0.1.6.zip` 解压到 `AddOns/`，确认路径为 `AddOns/TaskTrackingSort/TaskTrackingSort.toc`。也可直接复制仓库内的 `task-tracking-sort/TaskTrackingSort/` 文件夹。
   - **CollectibleGuide**：将 `CollectibleGuide-0.2.3.zip` 解压后，把其中的 `CollectibleGuide/` 文件夹放入 `AddOns/`，确认路径为 `AddOns/CollectibleGuide/CollectibleGuide.toc`。压缩包根目录的 `LICENSE` 与 `THIRD_PARTY_NOTICES.md` 不需要放入 `AddOns/`，可保留在解压目录中。
4. 启动游戏，在角色选择界面的「插件」列表中确认对应插件已启用。
5. 进入游戏后执行 `/reload`；首次登录时也可能已直接生效。
6. 建议先执行 `/console scriptErrors 1`，便于发现客户端 API 差异或 Lua 错误。

### 升级

1. 退出游戏。
2. 删除 `AddOns/` 下对应的旧插件目录。
3. 解压新版发布包，保持 `AddOns/<插件名>/<插件名>.toc` 结构。
4. 重新进入游戏并执行 `/reload`。

升级时先删除旧目录，是为了避免旧版本残留文件、已删除模块或旧数据文件混入新版本。`SavedVariables` 由客户端标准机制保存；按上述步骤升级不会丢失用户配置。

TaskTrackingSort 从 0.1.5 升级到 0.1.6 时需完整替换插件目录（`dist/` 仅保留当前 `TaskTrackingSort-0.1.6.zip`，旧版 0.1.5/0.1.4 包不再分发）。0.1.6 彻底移除 0.1.5 残留的 `MarkDirty` 并新增纯视觉恢复与选中（超级追踪）置顶，`Core.lua`/`QuestData.lua`/`SortEngine.lua`/`Compat.lua`/`TrackerAdapter.lua` 均有变化，不要与旧文件混用；请先删除旧目录再解压，避免残留 0.1.4 的 Update hook 或 0.1.5 的 `MarkDirty` 代码。

CollectibleGuide 从 0.2.2 升级到 0.2.3 时，必须完整替换插件目录。0.2.3 的
`DataBuiltin.lua` 与 0.2.2 完全相同，只新增 `Diagnostics.lua` 与诊断/兜底命令；
不要与旧版文件混用。旧版中的草药矿石、宝箱、书籍（含图书馆书籍）与全部任务区域
仍不会恢复。

### 临时停用与完全卸载

- TaskTrackingSort：`/tts off` 立即恢复原生顺序（不重载）；完全卸载时退出游戏后删除 `AddOns/TaskTrackingSort/`。
- CollectibleGuide：先 `/cg clear` 恢复插件占用过的用户路点，再 `/cg off` 停用 Pin 与屏幕提示；完全卸载时退出游戏后删除 `AddOns/CollectibleGuide/`。
- 可选：删除客户端生成的 `WTF/.../SavedVariables/TaskTrackingSort.lua`、`CollectibleGuide.lua` 及角色级保存文件。它们只是客户端配置缓存，删除不影响默认功能；不删除也不会阻止插件被移除。
- 删除插件目录后，客户端恢复默认行为，无其他文件残留。

## 常用命令速查

### TaskTrackingSort

| 命令 | 作用 |
|---|---|
| `/tts status` | 显示编辑模式暂停状态、接入通道（A2/未接入）、模块来源、区域轮询状态、地图上下文与错误计数。 |
| `/tts verify` | 只读诊断：能力探测（含超级追踪 API）、当前地图上下文、选中任务 ID 与当前观察任务的排序键（前 10 条，选中项标 `sel=1`）。 |
| `/tts debug` | 开/关调试输出，打印实际排序结果与排序键。 |
| `/tts on` / `/tts off` | 启用/停用排序；非编辑模式下 `off` 立即恢复原生顺序，编辑模式中退出后再恢复。 |
| `/tts bench` | 排序引擎 CPU 基准（只读）。 |
| `/tts help` | 命令帮助。 |

斜杠别名：`/tts`、`/ttsort`。完整说明见 [task-tracking-sort/README.md](task-tracking-sort/README.md)。

### CollectibleGuide

| 命令 | 作用 |
|---|---|
| `/cg` / `/cg help` | 显示帮助。 |
| `/cg here [标签]` | 记录当前地图/站位为一条用户采集点；省略标签时自动生成。 |
| `/cg list [all]` | 列出当前地图条目（含内置数据）；`all` 列出全部角色与地图。 |
| `/cg pin <id\|序号>` | 选中条目并设置唯一用户路点；也可用 `/cg select`。 |
| `/cg clear` | 取消选中并恢复原路点；不删除数据。 |
| `/cg scan` | 列出任务日志中的 object/item 目标，按 `questIDs` / `objectiveQuestIDs` 匹配内置数据；无覆盖时提示 `/cg here`。 |
| `/cg find <任务名\|任务ID\|条目名>` | 按任务名、任务 ID 或条目名搜索；输出收录条数、所在地图与条目列表，0 条时给出 `/cg here` 提示。 |
| `/cg near [数量]` | 按当前地图与玩家坐标列出最近的未完成目标（默认 5 条），距离用地图跨度百分比表示。 |
| `/cg delete <id>` | 删除当前角色的用户记录；内置记录不可删。 |
| `/cg done <id>` / `/cg undo <id>` | 手动标记完成 / 撤销手动完成。 |
| `/cg on` / `/cg off` | 启用 / 停用地图 Pin 与屏幕提示；`off` 会恢复路点。 |
| `/cg waypoint on\|off` | 是否占用原生唯一用户路点；关闭后仍可选中并显示 Pin/屏幕提示。 |
| `/cg status` | 显示版本、能力、当前地图/父地图、内置/用户条目数、状态分布、任务日志收录、最近目标、Pin 渲染诊断与屏幕提示原因。 |
| `/cg debug` | 开/关调试输出。 |
| `/cg export` | 把当前角色的用户记录以 Lua 表打印到聊天框。 |
| `/cg probe` | 运行实机 P0 探针：能力矩阵、API、图集、事件、导航帧与可逆路点往返。 |

斜杠别名：`/cg`、`/cguide`。完整说明见 [collectible-guide/README.md](collectible-guide/README.md)。

## 合规与安全

- **只做本地 UI 增强**：任务追踪排序、地图 Pin、屏幕方向提示、命令输出与用户路点读写；不包含自动化、外挂、RMT、战斗施法/移动/目标选择、网络通信或文件系统调用。
- **文件边界**：不修改客户端核心文件、内存或 CASC/Data；只写插件自身目录，以及客户端标准 `SavedVariables`。不修改游戏安装目录中的其他文件。
- **完全可还原**：删除对应插件目录即可恢复客户端默认行为；`SavedVariables` 删除与否都不影响默认功能。
- **零 taint 与自动降级**：设计目标是不给保护帧/敏感路径引入 taint，异常时不中断游戏 UI。TaskTrackingSort 不覆盖暴雪函数/模块字段/全局变量，不使用 `hooksecurefunc`，不调用 `MarkDirty`/`module.Update`，只以插件自身 `C_Timer.After` 在普通插件上下文调度下一帧视觉重排与纯视觉恢复，编辑模式期间完全跳过重排，事件分发整体 `pcall` 兜底；A2 不可用或连续异常时静默停用。CollectibleGuide 对可能缺失的 API 先探测再调用，写入类 API 使用 `pcall`，缺少导航帧、图集、路点 API 或事件时只降级，不报错。
- **待实机确认**：离线测试无法证明真实客户端的 taint 表现、API 返回形态与帧结构；实机验证项分别见两个子 README。
- **无运行时依赖**：CollectibleGuide 的内置数据在构建时生成，运行时不依赖 Waypoint Tracker；两个插件也不依赖其他第三方插件即可工作。
- **只读验证**：`/tts verify`、`/tts status`、`/cg status`、`/cg probe` 等诊断以只读探测为主；`/cg probe` 的路点往返会先快照、写入、读回并恢复原路点。

## 许可与第三方数据

本仓库按插件分别声明许可，不提供覆盖整个仓库的单一许可证。

### CollectibleGuide

- CollectibleGuide 及其生成的派生数据以 **GNU General Public License v3.0（GPL-3.0）** 分发；完整文本见 [collectible-guide/LICENSE](collectible-guide/LICENSE)，插件 TOC 声明 `## X-License: GPL-3.0`。
- 0.2.3 内置坐标数据与 0.2.2 相同，由 [Waypoint Tracker 1.6.0](https://github.com/sanjaygbhat/wowforever-waypoint-tracker) 的数据包转换而来，作者 sanjaygbhat；只保留任务 `needs` 直接引用的 object 目标并剔除任务区域；上游插件代码为 MIT，数据包内同时包含 GPL-3.0、GPL-2.0、CC BY 4.0、MIT 等不同许可的组件。
- 必须保留的 ForeverDB.net 署名：`Data from ForeverDB.net (https://foreverdb.net)`。这是 ForeverDB.net 数据在 GPL-3.0 第 7(b) 条下的附加署名要求。
- QuestieDB、ForeverCore、Efficient Games、AllTheThings、pfQuest 等来源、版本与许可见 [collectible-guide/THIRD_PARTY_NOTICES.md](collectible-guide/THIRD_PARTY_NOTICES.md)。该文件同时记录了数据格式转换、子集筛选、旧版 `Data.lua` 未导入与缺失坐标说明。
- 未导入 PinBook、Arka、ForeverBookCollection、HandyNotes 或其他插件的数据；运行时不依赖 Waypoint Tracker。

### TaskTrackingSort

`task-tracking-sort/` 当前目录中没有 `LICENSE`/`COPYING` 文件，TOC 与 README 也未声明开源许可证。因此本仓库主页**不为该插件指定或推断许可证**；如需复用、修改或再分发其代码，请先与插件作者确认授权。

## 开发、测试与新增插件

### 测试方式

TaskTrackingSort 当前提供四个离线 Lua 测试，需在 `task-tracking-sort/` 目录执行（Lua 5.1）：

```bash
cd task-tracking-sort
lua tests/test_sort_engine.lua
lua tests/test_questdata_map.lua
lua tests/test_layout_cycle.lua
lua tests/test_level_up.lua
```

本机没有独立 `lua`/`lua5.1` 时，仓库现有验证方式是：通过 `redis-server` 内嵌的 Lua 5.1 做全部插件/测试源码的 `loadstring` 语法编译，并用本机已有 `liblua`（5.2.4，prelude 提供 `unpack` 兼容）独立 state 执行行为测试。测试只依赖真实插件源码与 mock WoW API，不写入游戏状态。

CollectibleGuide 使用仓库统一的 Python 离线检查器：

```bash
cd collectible-guide
python3 tests/run_checks.py                # 静态扫描 + 编译 + 全部 Lua 5.1 测试
python3 tests/run_checks.py --static-only  # 只做静态检查
```

数据重新生成与一致性校验：

```bash
cd collectible-guide
python3 tools/import_waypointtracker.py
python3 tools/import_waypointtracker.py --check
```

导入脚本只读取 `tools/upstream/WaypointTracker-v1.6.0.zip`，产物为 `CollectibleGuide/DataBuiltin.lua` 与 `tools/import_report.json`；更新上游版本时需同步更新统计值、测试期望与 `THIRD_PARTY_NOTICES.md`。

### 发布约定

1. 发布包放在各插件自己的 `dist/`，压缩包第一层为 `<插件名>/`，确保解压后得到 `AddOns/<插件名>/<插件名>.toc`。
2. 发布前运行该插件的全部离线检查；静态扫描、Lua 5.1 编译和测试均应为 0 失败。
3. 用 `unzip -t` 校验压缩包，确认包内无 `.DS_Store`/`__MACOSX`，并核对包内文件哈希与仓库源码一致。
4. CollectibleGuide 发布包根目录同时保留 `LICENSE` 与 `THIRD_PARTY_NOTICES.md`；TaskTrackingSort 当前不附带许可证文件，不擅自添加。
5. `dist/` 只保留当前版本发布包；新版本发布后删除被取代的旧包，并同步更新根 README 的插件一览、发布包和目录结构。

### 新增插件约定

1. 在仓库根目录建立独立插件子目录，不与现有插件源码或发布包混放。
2. 子目录必须包含自己的 `README.md`，至少说明功能、安装方式、使用命令、版本与验证状态。
3. 插件本体保持 `AddOns/<插件名>/<插件名>.toc` 的可直接安装结构；测试、设计文档与发布包分别放在 `tests/`、`docs/`、`dist/`。
4. 如引入第三方代码或数据，必须增加许可证与署名文件，并记录来源、版本、修改内容与必需署名。
5. 新增插件后在根 README 的「插件一览」和「目录结构」中登记，并补充发布包信息。
6. 只使用符合官方插件政策的本地 UI 能力；不引入自动化、网络通信、文件系统调用或修改客户端文件的功能。

## 当前验证状态

| 插件 | 离线检查 | 实机状态 | 主要待验证项 |
|---|---|---|---|
| TaskTrackingSort 0.1.6 | 静态检查 217 项；Lua 5.1 语法编译 9 文件；4 个测试文件 2087 项断言通过（`test_layout_cycle.lua` 1812、`test_questdata_map.lua` 123、`test_level_up.lua` 99、`test_sort_engine.lua` 53） | 待 16001 实机复验 | 完整替换 0.1.6 后，角色等级升级/专精切换不再出现 `GetAuraDataByIndex(): ... tainted by 'TaskTrackingSort'`（零 `MarkDirty`、零 hook）且颜色排序更新；选中/切换/取消超级追踪任务置顶（`C_SuperTrack.GetSuperTrackedQuestID` 与 `SUPER_TRACKING_CHANGED` 实机可用性）；编辑模式打开/关闭、移动任务追踪器、`/reload` 后经 `EditModeManager:UpdateLayoutInfo` 与 `OnUpdate` 两处入口均无 taint，`off/on` 纯视觉恢复原生/排序；cached 块场景（如 97534/1707）不触发 `SetPoint` 成环；反复刷新/切图/交任务/展开收起稳定；A2 所需 `Update`/`AnchorBlock`/块链字段实机形态；地图/颜色 API 返回形态；跨区事件与 1.5s 轮询时序；编辑模式位置与视觉 watch 恢复；滑动期间视觉稳定性。 |
| CollectibleGuide 0.2.3 | 13 个 Lua 文件静态检查/编译通过；8 个测试文件、336 条断言通过 | 待 16001 实机验证 | 内置任务目标数据加载与 29 张地图覆盖；无任务区域 Pin；240 Pin 上限与选中项优先；原生 Pin 图集与地图切换/缩放刷新；Q585「奈兹里奥克」零覆盖与 `/cg find`/`/cg near` 兜底；`/cg status` 的 Pin/屏幕诊断字段；用户路点 API 与超追踪；导航帧/边缘箭头；`GetQuestObjectives` 字段；事件与 taint；SavedVariables 持久化；`X-License` 是否被客户端接受。 |

详细实机探针清单与回退方法见：

- [TaskTrackingSort：DESIGN.md §10.2](task-tracking-sort/docs/DESIGN.md)
- [CollectibleGuide：README 的“已知待实机验证项”](collectible-guide/README.md)
