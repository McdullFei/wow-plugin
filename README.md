# wow-plugin

面向《魔兽世界：无限》（WoW: Forever）国服官方客户端（wowf `1.60.1.71309` / Interface `16001`）的自研插件集合，后续会持续扩充。每个插件独立成目录，分别维护自己的 README、源码、测试、设计文档与发布包。

当前包含两个插件：

- **TaskTrackingSort**：默认任务追踪器排序增强，当前地图任务优先，组内按难度颜色排序，跨区域自动重排。
- **CollectibleGuide**：采集/拾取点指引，内置 Waypoint Tracker 坐标库，提供世界地图 Pin、屏幕方向提示与用户补点。

> 两个插件均已通过离线静态检查与 Lua 5.1 测试，但**尚未完成 16001 实机验收**。在实机验证完成前，请按“离线测试通过、待实机验证”的版本状态使用；安装、升级和卸载均由用户手动完成。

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
| **TaskTrackingSort** | 0.1.2 | 默认任务追踪器排序：当前地图任务置顶；组内按难度颜色 **灰 → 绿 → 黄 → 橙 → 红** 排序（未知颜色在红后，停用最后）；飞行/跑图跨区域后自动重排；A1/A2 双通道接入与自动降级。 | 离线静态检查与 Lua 5.1 测试通过；待 16001 实机验证。 | [task-tracking-sort/README.md](task-tracking-sort/README.md) |
| **CollectibleGuide** | 0.2.0 | 内置 Waypoint Tracker 1.6.0 坐标库（9,779 条条目 / 53 张地图）；当前地图原生同款 Pin；唯一用户路点；屏幕星光与屏幕外边缘箭头；`/cg here` 补充手记；`/cg scan` 扫描任务目标。 | 离线静态检查、编译与 250 条断言通过；待 16001 实机验证。 | [collectible-guide/README.md](collectible-guide/README.md) |

### 发布包

| 插件 | 当前发布包 | 大小 | SHA-256 |
|---|---|---|---|
| TaskTrackingSort | [`dist/TaskTrackingSort-0.1.2.zip`](task-tracking-sort/dist/TaskTrackingSort-0.1.2.zip) | 17,698 字节 | `cbdf36c5439fd97e1af07feabd06be06c51a9283e06d8ad92d2703c59dcaf701` |
| CollectibleGuide | [`dist/CollectibleGuide-0.2.0.zip`](collectible-guide/dist/CollectibleGuide-0.2.0.zip) | 235,286 字节 | `ce7f8a9e9b19a556f5552a7a74191e840f00396a9d0e3ba4ad66eac134c4bdc5` |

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
│   │   └── TrackerAdapter.lua         # 默认追踪器接入（A1 源排序 / A2 布局后重锚）
│   ├── docs/
│   │   ├── DESIGN.md                  # TaskTrackingSort 技术方案与验收设计
│   │   └── COLLECTIBLE_GUIDE.md       # CollectibleGuide 可行性方案与 MVP 验收
│   ├── tests/
│   │   ├── test_sort_engine.lua       # 纯排序引擎离线测试
│   │   └── test_questdata_map.lua     # 地图判定、颜色排序、区域轮询测试
│   └── dist/
│       ├── TaskTrackingSort-0.1.2.zip # 当前发布包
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
    │   ├── test_map_screen_math.lua
    │   ├── test_nav.lua
    │   ├── test_progress.lua
    │   ├── test_runtime_smoke.lua
    │   └── test_util.lua
    └── dist/
        └── CollectibleGuide-0.2.0.zip # 当前发布包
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
   - **TaskTrackingSort**：将 `TaskTrackingSort-0.1.2.zip` 解压到 `AddOns/`，确认路径为 `AddOns/TaskTrackingSort/TaskTrackingSort.toc`。也可直接复制仓库内的 `task-tracking-sort/TaskTrackingSort/` 文件夹。
   - **CollectibleGuide**：将 `CollectibleGuide-0.2.0.zip` 解压后，把其中的 `CollectibleGuide/` 文件夹放入 `AddOns/`，确认路径为 `AddOns/CollectibleGuide/CollectibleGuide.toc`。压缩包根目录的 `LICENSE` 与 `THIRD_PARTY_NOTICES.md` 不需要放入 `AddOns/`，可保留在解压目录中。
4. 启动游戏，在角色选择界面的「插件」列表中确认对应插件已启用。
5. 进入游戏后执行 `/reload`；首次登录时也可能已直接生效。
6. 建议先执行 `/console scriptErrors 1`，便于发现客户端 API 差异或 Lua 错误。

### 升级

1. 退出游戏。
2. 删除 `AddOns/` 下对应的旧插件目录。
3. 解压新版发布包，保持 `AddOns/<插件名>/<插件名>.toc` 结构。
4. 重新进入游戏并执行 `/reload`。

升级时先删除旧目录，是为了避免旧版本残留文件、已删除模块或旧数据文件混入新版本。`SavedVariables` 由客户端标准机制保存；按上述步骤升级不会丢失用户配置。

CollectibleGuide 从 0.1.0 升级到 0.2.0 时，必须完整替换插件目录，确保新增的 `DataBuiltin.lua` 随插件复制；不要只覆盖部分文件。

### 临时停用与完全卸载

- TaskTrackingSort：`/tts off` 立即恢复原生顺序（不重载）；完全卸载时退出游戏后删除 `AddOns/TaskTrackingSort/`。
- CollectibleGuide：先 `/cg clear` 恢复插件占用过的用户路点，再 `/cg off` 停用 Pin 与屏幕提示；完全卸载时退出游戏后删除 `AddOns/CollectibleGuide/`。
- 可选：删除客户端生成的 `WTF/.../SavedVariables/TaskTrackingSort.lua`、`CollectibleGuide.lua` 及角色级保存文件。它们只是客户端配置缓存，删除不影响默认功能；不删除也不会阻止插件被移除。
- 删除插件目录后，客户端恢复默认行为，无其他文件残留。

## 常用命令速查

### TaskTrackingSort

| 命令 | 作用 |
|---|---|
| `/tts status` | 显示接入通道（A1/A2/未接入）、模块来源、区域轮询状态、地图上下文与错误计数。 |
| `/tts verify` | 只读诊断：能力探测、当前地图上下文、当前观察任务的排序键（前 10 条）。 |
| `/tts debug` | 开/关调试输出，打印实际排序结果与排序键。 |
| `/tts on` / `/tts off` | 启用/停用排序；`off` 立即恢复原生顺序。 |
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
| `/cg scan` | 列出任务日志中的 object/item 目标，并显示是否匹配内置数据。 |
| `/cg delete <id>` | 删除当前角色的用户记录；内置记录不可删。 |
| `/cg done <id>` / `/cg undo <id>` | 手动标记完成 / 撤销手动完成。 |
| `/cg on` / `/cg off` | 启用 / 停用地图 Pin 与屏幕提示；`off` 会恢复路点。 |
| `/cg waypoint on\|off` | 是否占用原生唯一用户路点；关闭后仍可选中并显示 Pin/屏幕提示。 |
| `/cg status` | 显示版本、启用状态、能力探测、当前地图、内置/用户条目数与选中状态。 |
| `/cg debug` | 开/关调试输出。 |
| `/cg export` | 把当前角色的用户记录以 Lua 表打印到聊天框。 |
| `/cg probe` | 运行实机 P0 探针：能力矩阵、API、图集、事件、导航帧与可逆路点往返。 |

斜杠别名：`/cg`、`/cguide`。完整说明见 [collectible-guide/README.md](collectible-guide/README.md)。

## 合规与安全

- **只做本地 UI 增强**：任务追踪排序、地图 Pin、屏幕方向提示、命令输出与用户路点读写；不包含自动化、外挂、RMT、战斗施法/移动/目标选择、网络通信或文件系统调用。
- **文件边界**：不修改客户端核心文件、内存或 CASC/Data；只写插件自身目录，以及客户端标准 `SavedVariables`。不修改游戏安装目录中的其他文件。
- **完全可还原**：删除对应插件目录即可恢复客户端默认行为；`SavedVariables` 删除与否都不影响默认功能。
- **零 taint 与自动降级**：设计目标是不给保护帧/敏感路径引入 taint，异常时不中断游戏 UI。TaskTrackingSort 在 A1 源排序失效时切到 A2，二者均异常时静默停用；CollectibleGuide 对可能缺失的 API 先探测再调用，写入类 API 使用 `pcall`，缺少导航帧、图集、路点 API 或事件时只降级，不报错。
- **待实机确认**：离线测试无法证明真实客户端的 taint 表现、API 返回形态与帧结构；实机验证项分别见两个子 README。
- **无运行时依赖**：CollectibleGuide 的内置数据在构建时生成，运行时不依赖 Waypoint Tracker；两个插件也不依赖其他第三方插件即可工作。
- **只读验证**：`/tts verify`、`/tts status`、`/cg status`、`/cg probe` 等诊断以只读探测为主；`/cg probe` 的路点往返会先快照、写入、读回并恢复原路点。

## 许可与第三方数据

本仓库按插件分别声明许可，不提供覆盖整个仓库的单一许可证。

### CollectibleGuide

- CollectibleGuide 及其生成的派生数据以 **GNU General Public License v3.0（GPL-3.0）** 分发；完整文本见 [collectible-guide/LICENSE](collectible-guide/LICENSE)，插件 TOC 声明 `## X-License: GPL-3.0`。
- 0.2.0 内置坐标数据由 [Waypoint Tracker 1.6.0](https://github.com/sanjaygbhat/wowforever-waypoint-tracker) 的数据包转换而来，作者 sanjaygbhat；上游插件代码为 MIT，数据包内同时包含 GPL-3.0、GPL-2.0、CC BY 4.0、MIT 等不同许可的组件。
- 必须保留的 ForeverDB.net 署名：`Data from ForeverDB.net (https://foreverdb.net)`。这是 ForeverDB.net 数据在 GPL-3.0 第 7(b) 条下的附加署名要求。
- QuestieDB、ForeverCore、Efficient Games、AllTheThings、pfQuest 等来源、版本与许可见 [collectible-guide/THIRD_PARTY_NOTICES.md](collectible-guide/THIRD_PARTY_NOTICES.md)。该文件同时记录了数据格式转换、子集筛选与缺失坐标说明。
- 未导入 PinBook、Arka、ForeverBookCollection、HandyNotes 或其他插件的数据；运行时不依赖 Waypoint Tracker。

### TaskTrackingSort

`task-tracking-sort/` 当前目录中没有 `LICENSE`/`COPYING` 文件，TOC 与 README 也未声明开源许可证。因此本仓库主页**不为该插件指定或推断许可证**；如需复用、修改或再分发其代码，请先与插件作者确认授权。

## 开发、测试与新增插件

### 测试方式

TaskTrackingSort 当前提供两个离线 Lua 测试，需在 `task-tracking-sort/` 目录执行（Lua 5.1）：

```bash
cd task-tracking-sort
lua tests/test_sort_engine.lua
lua tests/test_questdata_map.lua
```

本机没有独立 `lua`/`lua5.1` 时，仓库现有验证方式是通过 `redis-server` 内嵌的 Lua 5.1 执行同一组测试。测试只依赖真实插件源码与 mock WoW API，不写入游戏状态。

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
| TaskTrackingSort 0.1.2 | 静态检查、Lua 5.1 排序引擎与地图/区域轮询测试通过 | 待 16001 实机验证 | A1 `BuildQuestWatchInfos` 是否存在及调用时机；A2 块链字段；地图/颜色 API 返回形态；跨区事件与 1.5s 轮询时序；编辑模式/滑动期间视觉稳定性；taint 表现。 |
| CollectibleGuide 0.2.0 | 12 个 Lua 文件静态检查/编译通过；7 个测试文件、250 条断言通过 | 待 16001 实机验证 | 内置数据加载与 53 张地图覆盖；240 Pin 上限与选中项优先；原生 Pin 图集；用户路点 API 与超追踪；导航帧/边缘箭头；`GetQuestObjectives` 字段；事件与 taint；SavedVariables 持久化；`X-License` 是否被客户端接受。 |

详细实机探针清单与回退方法见：

- [TaskTrackingSort：DESIGN.md §10.2](task-tracking-sort/docs/DESIGN.md)
- [CollectibleGuide：README 的“已知待实机验证项”](collectible-guide/README.md)
