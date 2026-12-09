# CollectibleGuide（采集 / 拾取点指引）

面向《魔兽世界：无限》国服官方客户端（wowf 1.60.1.71309 / Interface `16001`）的本地 UI 插件：内置 Waypoint Tracker 坐标数据，把采集点、书籍、石板或任务拾取物标在当前地图，并在世界地图与屏幕上给出指引。

- 插件版本：`0.2.0`
- 插件本体目录：`CollectibleGuide/`
- 设计文档：[task-tracking-sort/docs/COLLECTIBLE_GUIDE.md](../task-tracking-sort/docs/COLLECTIBLE_GUIDE.md)
- 发布包：`dist/CollectibleGuide-0.2.0.zip`
- 许可证：GPL-3.0，见 [`LICENSE`](LICENSE)；第三方来源与署名见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)

## 功能

- **内置坐标数据**：从 Waypoint Tracker 1.6.0 转换 8509 个对象坐标与 1270 个任务区域坐标，覆盖 53 张地图；打开地图即可看到已知目标，不需要先执行 `/cg here`。
- **世界地图 Pin**：在当前地图画布上显示条目，复用原生 Ctrl+左键用户标记图集（`Waypoint-MapPin-Tracked` / `Waypoint-MapPin-Untracked`）。点击 Pin 选中目标，鼠标悬停显示标签、坐标与状态。
- **状态样式**：选中使用 Tracked 图集；可拾取使用 Untracked；已拾取半透明去饱和；已完成隐藏；未知状态半透明。
- **唯一用户路点**：选中条目后写入原生用户路点，并在下一帧尝试超追踪；失败自动重试一次。`/cg clear` 只在用户没有手动改过路点时恢复原路点。
- **屏幕方向提示**：优先锚定 `C_Navigation.GetFrame()`；导航帧不可用时按玩家与目标的同地图坐标差绘制屏幕边缘箭头。不依赖 `GetTargetState()`，避免目标在屏幕内却因暴雪内部状态不可见而消失。导航帧可用时附带 UI 竖向光柱。
- **完成度**：支持任务完成、任务目标完成、背包物品数量与手动完成。`picked`（已拾取/目标完成）与 `done`（任务完成或手动完成）严格区分。内置条目在缺少任务/物品数据时按可指引处理，不会因“未知”而隐藏屏幕提示。
- **字符隔离**：`/cg here` 生成的用户记录按角色保存；默认列表只显示当前角色，`/cg list all` 才查看全部角色。
- **性能**：内置数据加载时建立“按地图 / 按 ID”索引；当前地图最多显示 240 个普通 Pin，选中项不受上限限制、始终可见；屏幕提示与地图 Pin 独立。
- **安全降级**：所有可能缺失的 API 都先探测再调用，写入类 API 全部 `pcall` 保护；缺 `C_Navigation`、`SetUserWaypoint`、图集或事件时只降级，不报错。

## 安装

1. 退出游戏。
2. 解压 `dist/CollectibleGuide-0.2.0.zip`，把压缩包内的 `CollectibleGuide` 文件夹放到客户端的 `Interface/AddOns/` 下：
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
| `/cg scan` | 列出任务日志中的 object/item 目标，并显示是否匹配内置数据 |
| `/cg delete <id>` | 删除当前角色的用户记录（内置记录不可删） |
| `/cg done <id>` / `/cg undo <id>` | 手动标记完成 / 撤销手动完成 |
| `/cg on` / `/cg off` | 启用 / 停用地图 Pin 与屏幕提示；`off` 会恢复路点 |
| `/cg waypoint on\|off` | 是否占用原生唯一用户路点；关闭后仍可选中并显示 Pin/屏幕提示 |
| `/cg status` | 显示版本、启用状态、能力探测、当前地图、内置/用户条目数与选中状态 |
| `/cg debug` | 开 / 关调试输出 |
| `/cg export` | 把当前角色的用户记录以 Lua 表打印到聊天框 |
| `/cg probe` | 运行实机 P0 探针：能力矩阵、API、图集、事件、导航帧与可逆路点往返 |

斜杠别名：`/cg`、`/cguide`。

内置条目 ID 形如 `wt:o:386691:1455:757:105`（对象）或
`wt:q:1050:1420:844:339`（任务），可用 `/cg list` 查看当前地图的前 50 条，
或 `/cg list all` 后按标签/ID 选中。

## 内置数据

0.2.0 的内置数据由 [`tools/import_waypointtracker.py`](tools/import_waypointtracker.py)
从 Waypoint Tracker 1.6.0 的 `WaypointTracker_Data` 生成，产物为
`CollectibleGuide/DataBuiltin.lua`，加载时调用 `Data:SetBuiltin`，运行时**不依赖**
Waypoint Tracker。

当前统计（`tools/import_report.json`）：

| 项目 | 数量 |
|---|---|
| 对象记录 ID | 2571（其中 2347 个有坐标） |
| 对象坐标条目 | 8509 |
| 任务记录 ID | 6029（其中 1151 个有区域坐标） |
| 任务区域条目 | 1270 |
| 物品记录 ID | 7158 |
| 覆盖地图 | 53 |
| 图书馆书籍 | 40 本，39 本有坐标，39 个对象、41 个坐标点 |
| 重复 ID / 无效记录 | 0 / 0 |

说明：

- 上游坐标为 0–1000（0.1% 单位），已转换为插件使用的 0–100；对象/任务 ID、
  名称与关联关系保留。
- 同一对象/任务跨 `World` / `Curated` / `Forever` / `ReferenceData` 去重，
  坐标取并集；名称/标题按 `community > att > world` 取非空值。
- 图书馆书籍按物品描述中的 `library's collection` 识别；物品 `215824`
  在上游没有来源对象记录，因此没有坐标。其余 39 本全部保留。
- 内置标签沿用上游英文名称/标题，本版本不做本地化；可用 `/cg here` 记录自己的
  中文标签，用户记录优先显示在列表中。
- 当前地图超过 240 个普通条目时只显示前 240 个 Pin（选中项始终显示）；这是
  0.2.0 的性能上限，不改变 `/cg pin` 选中与屏幕提示。地图 2521 当前有 650 条，
  属于最密集的地图。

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

1. 走到目标点，执行 `/cg here 书名或物品名`。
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
0.2.0 新增的 `DataBuiltin.lua` 随插件目录一起替换，不会写入客户端其他位置。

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

当前结果（0.2.0）：

- 静态检查：12 个 Lua 文件，0 失败
- Lua 编译：12 个文件，0 失败
- 单元/集成测试：7 个文件，250 个断言，0 失败
  - `test_builtin_data.lua`：38（统计、索引、抽样、图书馆覆盖、关联完整性）
  - `test_data_store.lua`：47（含内置提供者、地图索引、降级）
  - `test_map_screen_math.lua`：33（含 Pin 上限与选中优先）
  - `test_nav.lua`：29
  - `test_progress.lua`：18
  - `test_runtime_smoke.lua`：47（含内置条目无 `/cg here` 选中与真实数据集成）
  - `test_util.lua`：38

静态检查覆盖：TOC 版本/Interface/SavedVariables/X-License、TOC 文件清单、
UTF-8/CRLF、自动化/网络/CVar/文件系统等禁用模式、核心版本号、`Compat.lua`
路点 API 的 `pcall` 保护。

数据完整性测试会核对：统计值、`DataBuiltin.lua` 的 53 张地图索引、
图书馆样本（对象 386691 / 441250 / 441252）、任务 1050 区域样本、
全部条目坐标/ID/关联类型，以及“至少 34 个图书馆坐标”的下限。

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

## 已知待实机验证项（0.2.0）

建议进入游戏后执行 `/cg probe`、`/cg status`，把输出反馈回来，按以下顺序确认：

1. **内置数据加载**：`/cg status` 显示内置条目 9779、覆盖 53 张地图；切换几张地图后
   地图上出现 `wt:o:*` / `wt:q:*` Pin。
2. **Pin 上限与选中**：地图 2521 有 650 条，确认只绘制前 240 个普通 Pin；用
   `/cg list` 找到一个未显示的条目并 `/cg pin <id>`，确认选中项仍显示、屏幕提示正常。
3. **图书馆样本**：对象 386691（地图 1455，75.7 / 10.5）与 441250（地图 1447，
   20.7 / 62.0）是否与实际书籍位置一致；`group=library-book` 仅用于测试/分组，
   不改变 UI。
4. **任务区域样本**：任务 1050（地图 1420，84.4 / 33.9）是否为合理区域中心；
   任务区域使用 `approximate`，不承诺精确点位。
5. **路点 API**：`C_Map.GetUserWaypoint` / `SetUserWaypoint` / `ClearUserWaypoint`
   的实际签名、返回值和 `UiMapPoint` 构造方式；`/cg probe` 会对旧路点做快照、
   写入、读回、恢复。
6. **超追踪**：`C_SuperTrack.SetSuperTrackedUserWaypoint` 是否必须在下一帧调用；
   一次重试是否足够。
7. **导航帧**：`C_Navigation.GetFrame()` 返回的 frame 是否可被 `SetPoint` 锚定；
   `HasValidScreenPosition` 的调用方式与时机；`NAVIGATION_FRAME_CREATED` /
   `DESTROYED` 事件是否存在。
8. **世界地图画布**：`WorldMapFrame:GetCanvas()` 或
   `WorldMapFrame.ScrollContainer.Child` 在本客户端是否可用；Pin 在缩放、拖动、
   切换地图后的位置与层级；240 个 Pin 的帧率。
9. **图集**：`Waypoint-MapPin-Tracked`、`Waypoint-MapPin-Untracked`、
   `Navigation-Tracked-Arrow` 是否存在；去饱和效果是否可见。
10. **完成度**：`C_QuestLog.GetQuestObjectives` 的目标字段（`finished` /
    `numFulfilled` / `numRequired`）与 `GetLogIndexForQuestID` 的实际返回；
    object/item 目标类型字符串；内置对象带 `itemID` 时背包数量判定是否符合预期。
11. **事件与 taint**：运行事件列表中的事件是否被客户端接受；与 Leatrix Maps、
    OpenMap、Books on Map Forever、TomTom、Waypoint Tracker 同时安装时是否报错、
    重复 Pin 或无限刷新。
12. **SavedVariables**：`/reload`、退出重进、切换角色后，用户记录、选中状态与
    手动完成状态是否按预期持久化。
13. **许可证展示**：客户端插件列表是否接受 `X-License: GPL-3.0`；发布包根目录的
    `LICENSE` 与 `THIRD_PARTY_NOTICES.md` 是否随包保留。

在完成上述实机验证前，请把本版本视为“离线测试通过、待实机验收”，不要直接用于
依赖精确导航的场景。
