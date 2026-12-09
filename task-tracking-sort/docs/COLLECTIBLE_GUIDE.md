# 任务拾取物提示与地图标记（Collectible Guide）可行性方案

- 文档状态：可行性评估 / 方案设计，**未实现代码**
- 目标客户端：《魔兽世界：无限》（WoW: Forever）国服 wowf `1.60.1.71309`，Interface `16001`，Lua 5.1 子集
- 编写日期：2026-12-09
- 关联项目：`task-tracking-sort/`（TaskTrackingSort 0.1.2）
- 本轮约束：只写文档；不修改 TaskTrackingSort 代码；不修改 `/Applications/World of Warcraft` 下任何文件；本机插件与客户端文件只读检查
- 结论：**建议做成 wow-plugin 仓库中的独立新插件**，工作名 `CollectibleGuide`（中文可称「拾遗指引」），不并入 TaskTrackingSort

> 本文档暂时放在 `task-tracking-sort/docs/`，是因为需求从 TaskTrackingSort 延伸而来。若 M1 立项，建议将本文档迁移为 `collectible-guide/docs/DESIGN.md`，TaskTrackingSort 继续只做任务追踪排序。

---

## 0. 结论摘要

### 0.1 产品结论

1. **独立插件更合适**。该功能需要静态拾取物数据、世界地图/小地图 Pin、完成度检测、屏幕指针、独立 SavedVariables 与设置页；这些都不属于“只重排、不重绘”的 TaskTrackingSort。
2. **MVP 不做“自动发现所有拾取物坐标”**。1.60.1 现有任务 API 能识别“拾取/交互物”类目标，但不能稳定给出每个可拾取物自身的世界坐标。MVP 采用“内置精选数据 + 用户就地记录 + 任务 POI 兜底候选”的组合。
3. **地图标点可以复用本服 Ctrl+左键用户标记的图标外观**，但不能同时存在多个“真正的用户标记”。做法是：自建地图 Pin，使用 `Waypoint-MapPin-Tracked` / `Waypoint-MapPin-Untracked` 图集；同一时刻仍只让一个目标占用真正的 `C_Map.SetUserWaypoint`。
4. **屏幕星光可以做，但要区分两种东西**：
   - 游戏里书本自身的金色闪光/光柱是**世界模型/粒子效果**，插件 API 不能创建、复制或修改；
   - 插件能做的是**屏幕空间 UI 覆盖层**：在 `C_Navigation.GetFrame()` 给出的目标屏幕位置绘制星芒、光晕、边缘箭头和可选“UI 光柱”。它看起来像提示，但不是世界光源，不会被墙体遮挡。
5. **原生超追踪可作为底座，但不可完全依赖**。`C_Navigation.GetFrame()` 能给出目标屏幕区域，Blizzard 的 `SuperTrackedFrame` 也用它；但 Forever 上存在“`GetTargetState()` 返回 Invalid、Blizzard 标记 alpha 为 0”的已知现象。因此推荐“自绘光晕 + 原生 Pin/箭头”的组合，而不是把体验完全押在 Blizzard 标记上。
6. **本轮没有实机运行**。下文所有运行时行为都标为【待验·实机】，M1 探针通过前不应进入实现。

### 0.2 MVP 一句话

> 进入地图后，插件把当前地图上“已知的、任务要求拾取/交互的物品点”用本服用户标记同款图标标在世界地图上；选中一个点后，设置唯一用户路点，并在屏幕上用星芒/光晕/边缘箭头指向它；拾取或任务完成后自动隐藏。

### 0.3 明确不做

- 不自动跑路、不自动交互、不自动拾取、不调用任何改变角色/物品/任务状态的 API。
- 不修改世界模型、粒子、GameObject、CASC/Data、WTF 或客户端文件。
- 不读内存、不做屏幕像素识别、不做网络通信、不上传数据。
- 不承诺“任何拾取任务都能自动找到精确坐标”。
- 不把 Books on Map Forever 的代码或数据直接复制进本仓库。

---

## 1. 需求与边界

### 1.1 用户需求

针对“搜集/拾取物品”类任务（例如找某块石板、找书这种在地图上拾取交互物的任务，不是打怪掉落），希望：

1. 主界面/屏幕上对可收集物品给出星光提示效果；参考游戏内书本的金色闪光；如果客户端 UI 能提供光柱/光束效果也想要。
2. 地图上标点，图标使用本服自带的地图标记样式，即打开地图后 `Ctrl + 鼠标左键` 放置的用户标记图标。
3. 评估该功能并进 TaskTrackingSort 还是做成 wow-plugin 仓库中的新插件。

### 1.2 范围

**纳入 MVP：**

- 识别当前任务日志中“拾取/交互物”类目标（能识别则识别，不能识别则依赖数据集）。
- 内置一份小型、可维护的拾取物数据集（首批建议书籍/石板等单点交互物）。
- 用户在当前站位记录拾取点（`/cg here`），形成自己的数据。
- 世界地图自建 Pin，图标复用用户标记图集。
- 选中目标后设置唯一用户路点，并提供屏幕星芒/光晕/边缘箭头。
- 完成度检测：任务完成、目标完成、物品已拾取。
- 独立开关、清理、回退。

**不纳入 MVP：**

- 全地图、全任务、全物品的自动坐标数据库。
- 小地图 Pin（可作为 M2 可选）。
- 自动导入 QuestieDB / 社区数据库（涉及数据许可与字段映射，先不做）。
- 副本内精确导航、跨地图路径规划、飞行路径规划。
- 世界空间 3D 星光/光柱。
- 与 TaskTrackingSort 的深度联动（最多做“检测到已安装”的状态提示）。

### 1.3 术语

| 术语 | 含义 |
|---|---|
| 精确拾取点 | 可拾取物/交互物自身所在的地图坐标，通常来自人工记录或可靠数据集 |
| 任务 POI | 客户端/服务端给任务的一个地图关注点，可能是任务区域、目标点或交付点，不保证是拾取物自身 |
| 任务区域 | 任务允许完成的大致范围，可能包含多个目标 |
| 交付点 | 交任务的 NPC/地点，与本功能的“拾取点”不是一回事 |
| 用户路点 | `C_Map.SetUserWaypoint` 设置的唯一地图标记，Ctrl+左键同款 |
| 原生标记 | Blizzard `SuperTrackedFrame` 绘制的屏幕内导航图标/边缘箭头 |

---

## 2. 证据等级与判定口径

本轮没有进入游戏，因此必须把“API 存在”与“运行时行为”分开。

| 标记 | 含义 | 本轮来源 |
|---|---|---|
| 【已证·API】 | 函数/字段在客户端导出的 API 文档中存在，签名与返回结构可读 | Gethe/wow-ui-source `forever` 分支的 `Blizzard_APIDocumentationGenerated` |
| 【已证·源码】 | Blizzard UI 源码或已安装插件源码中实际调用了该 API/使用了该结构 | 同上；本机 `_forever_/Interface/AddOns` 只读检查 |
| 【已证·本机】 | 本机已安装插件中确实出现该调用，不代表运行时一定成功 | 本机插件源码只读 |
| 【外部实测】 | 第三方 Forever API 笔记或玩家实测记录，未在本机复跑 | ForeverPlusPlus `docs/forever-api.md` 等 |
| 【待验·实机】 | 必须在 1.60.1.71309 游戏内用探针确认 | 本轮未运行游戏 |

> 特别注意：即使标为【已证·源码】，也只证明“代码这样写/API 这样定义”，不证明 71309 运行时一定返回预期值。所有关键路径都要过 M1 探针。

---

## 3. 1.60.1 任务与 POI API 调研

### 3.1 能否识别“拾取/交互物”类任务目标

**能识别到“目标类型/文本”层面，但不能只凭它拿到物品坐标。**

`C_QuestLog.GetQuestObjectives(questID)` 的返回结构【已证·API】：

```lua
-- QuestObjectiveInfo
{
    text          = string,  -- 目标文本，本地化
    type          = string,  -- 目标类型字符串，例如 monster/object/item/reputation
    finished      = bool,
    numFulfilled  = number,
    numRequired   = number,
    objectiveType = Enum.QuestObjectiveType?, -- 可能为 nil
}
```

已安装的 `DungeonsForever/Core/DungeonUI.lua` 读取 `o.text`、`o.numFilled`、`o.numRequired`，说明该结构在 16001 插件生态中被使用【已证·本机】。

`type` 的具体字符串集合、`objectiveType` 的枚举值在 71309 上尚未逐项确认。第三方 Forever API 笔记称任务插件按 `monster`、`object`、`item`、`reputation` 读取【外部实测】，但本轮不把它当作已证。设计上应：

- 把 `type` 当作**可配置的候选分类**，而不是硬编码唯一真相；
- 用 `questID` + 数据集匹配作为主判据；
- 用 `type` / `objectiveType` / 目标文本作为“发现候选、提示记录”的辅助判据；
- 不依赖英文或中文动词解析（本地化会变）。

**结论：**

- 可以列出“这个任务有一个 object/item 类型的目标”；
- 不能从 `GetQuestObjectives` 直接得到“目标物品在世界上的 x/y”；
- 不能保证 `object` 一定是“地上可拾取物”，也可能是“使用某物体”“与某物体交互”。

### 3.2 能否拿到目标物品/交互物坐标

**没有发现可靠的“物品自身坐标”API。**

| API | 返回 | 能否当拾取物坐标 | 证据 |
|---|---|---|---|
| `C_QuestLog.GetQuestObjectives(questID)` | 文本、类型、进度 | 否，无坐标 | 【已证·API】 |
| `C_QuestLog.GetQuestsOnMap(uiMapID)` | `QuestPOIMapInfo` 列表：`questID`、`x`、`y`、`isMapIndicatorQuest` | **不一定**，更像任务 POI；可能是任务区域/交付点 | 【已证·源码】Blizzard `QuestDataProvider.lua` 消费 `info.questID/info.x/info.y/info.isMapIndicatorQuest` |
| `C_QuestLog.GetNextWaypoint(questID)` | `mapID, x, y` | **不一定**，是任务下一站，不是物品自身 | 【已证·API】 |
| `C_QuestLog.GetNextWaypointForMap(questID, uiMapID)` | `x, y` | 同上 | 【已证·API】 |
| `C_QuestLog.GetMapForQuestPOIs()` | 当前任务 POI 地图 ID | 只是地图，不是点 | 【已证·API】 |
| `C_Map.GetMapPins(...)` | 未在本客户端导出的 `C_Map` 文档中出现 | 不应依赖 | 【已证·API】导出文档无此函数 |
| `C_GameObject` / 对象枚举 | 未在本机插件/导出文档中发现 | 不应依赖 | 本机只读检查未发现 |
| `WorldToScreen` / `C_WorldToScreen` | 未在本机插件/导出文档中发现 | 不应依赖；屏幕位置走 `C_Navigation` | 本机只读检查未发现 |

补充说明：

- `GetQuestsOnMap` 的 `x/y` 是归一化地图坐标（Blizzard `QuestDataProvider` 直接 `pin:SetPosition(x, y)`），不是世界坐标【已证·源码】。
- 该方法对每个任务通常只给一个 POI；一个任务若有多个拾取物，不能指望它给出多个点。
- 第三方笔记称 1.60.1 的客户端任务 POI 表只覆盖 23 个 Forever 自有任务，Classic 任务大量没有表数据【外部实测】。这意味着“完全靠客户端自动坐标”不可行。
- `GetNextWaypoint` 对“去某地找物品”的任务可能给出任务区域，但不保证是物品脚下。

**结论：**

1. 精确拾取点必须主要来自**人工维护的数据**或**用户就地记录**。
2. 任务 POI/NextWaypoint 只能作为**候选/区域兜底**，不能标成“精确拾取点”。
3. 不应向用户承诺“插件自动知道所有拾取物在哪”。

### 3.3 任务日志遍历

可用链：

- `C_QuestLog.GetNumQuestLogEntries()` → `numShownEntries, numQuests`【已证·API】
- `C_QuestLog.GetQuestIDForLogIndex(i)` → `questID` 或 `nil`（header 为 nil）【已证·API】
- `C_QuestLog.GetInfo(i)` → `QuestInfo` 表，含 `title/questID/level/isOnMap/hasLocalPOI` 等【已证·API】
- `C_QuestLog.GetQuestObjectives(questID)` → 目标列表【已证·API】
- `C_QuestLog.GetTitleForQuestID(questID)` → 标题【已证·API】
- `C_QuestLog.IsQuestFlaggedCompleted(questID)` → 角色完成标记【已证·API】
- `C_QuestLog.IsQuestFlaggedCompletedOnAccount(questID)` → 账号完成标记【已证·API】

设计上遍历时要用 `pcall` 包裹每个任务/目标，避免某个任务数据异常中断整个扫描。

### 3.4 任务 POI 的一个关键细节

Blizzard 的 `QuestDataProviderMixin:RefreshAllData` 逻辑【已证·源码】：

```lua
local questsOnMap = GetQuestsOnMapCached(mapID)
for i, info in ipairs(questsOnMap) do
    CheckAddQuest(info.questID, info.x, info.y, info.isMapIndicatorQuest, i)
end

local waypointQuestID = QuestMapFrame_GetFocusedQuestID() or C_SuperTrack.GetSuperTrackedQuestID()
if waypointQuestID then
    local x, y = C_QuestLog.GetNextWaypointForMap(waypointQuestID, mapID)
    if x and y then
        CheckAddQuest(waypointQuestID, x, y, false, #questsOnMap + 1, true)
    end
end
```

这说明：

- 地图上同一个任务可能同时有“任务 POI”和“下一路点”两个点；
- 两者都不是“所有拾取物”的枚举；
- 若我们复用这两个来源，必须标明置信度为“任务区域/下一站”，不能标“精确拾取点”。

---

## 4. 数据策略

### 4.1 分层策略

| 层级 | 来源 | 置信度 | MVP | 说明 |
|---|---|---|---|---|
| T0 内置精选 | 人工整理/自录，随插件发布 | 精确 | 是 | 首批书籍、石板、单点交互物；每条有 mapID/x/y |
| T1 用户记录 | `/cg here` 当前站位 | 精确（用户负责） | 是 | 解决“数据没有覆盖”的长尾 |
| T2 任务候选 | `GetQuestsOnMap` / `GetNextWaypoint` / 目标类型 | 区域/候选 | M2 可选 | 只做“可能有拾取物”的提示，不冒充精确点 |
| T3 外部导入 | QuestieDB、社区数据、用户导出 | 取决于来源 | 否 | 需先解决许可、字段映射、版本漂移 |

### 4.2 数据集字段

建议使用 Lua 表，坐标用 0–100 便于人工维护，运行时除以 100：

```lua
-- 概念示例，不是最终文件
{
    id       = "elwynn_book_01",   -- 全局唯一，稳定不变
    questID  = 79092,              -- 可空；任务 ID 是最可靠的匹配键
    itemID   = 203755,             -- 可空；用于“已拾取”检测
    mapID    = 1429,               -- uiMapID
    x        = 65.4,               -- 0-100
    y        = 70.1,               -- 0-100
    label    = "阿佐拉之塔的书",     -- 用户可见
    kind     = "book",             -- book/tablet/chest/object/other
    confidence = "exact",          -- exact/area
    source   = "builtin",          -- builtin/user/import
    note     = "",                 -- 可选
}
```

约束：

- `id` 唯一；用户记录不得覆盖 builtin 的 `id`，应使用 `user:<timestamp>:<index>` 之类的前缀。
- `mapID` 必须是 `uiMapID`，不是 `areaID`、不是 `mapID` 文件编号。
- `x/y` 统一 0–100；运行时 `x/100`、`y/100`。
- `questID` 优先于 `itemID` 用于匹配；`label` 只用于显示，不参与匹配。
- `confidence = "area"` 的条目不能绘制成“精确点”样式，应使用半透明/虚线/不同 tooltip。

### 4.3 匹配优先级

1. `questID` 完全匹配（最可靠）。
2. `itemID` 完全匹配（适合“任务要求收集某物品”）。
3. `mapID + 目标文本` 的模糊匹配（仅用于提示候选，不自动定位）。
4. 无匹配 → 显示“可记录此点”的提示（如果当前有 object/item 目标）。

不按目标文本做多语言关键词硬匹配；文本只用于展示和人工确认。

### 4.4 完成度状态

建议状态机：

| 状态 | 判定 | 地图 Pin | 屏幕提示 |
|---|---|---|---|
| `unknown` | 没有任务/物品数据 | 可选显示灰色 | 不显示 |
| `available` | 任务在日志中，目标未完成 | 正常显示 | 可显示 |
| `picked` | 物品已在背包，或目标 `finished=true`，任务未完成 | 半透明/勾选 | 默认不显示（可设置显示交付提示） |
| `done` | `IsQuestFlaggedCompleted(questID)` 为 true | 隐藏 | 不显示 |
| `disabled` | 用户手动隐藏 | 隐藏 | 不显示 |

注意：

- `IsQuestFlaggedCompleted` 是角色维度；`IsQuestFlaggedCompletedOnAccount` 是账号维度。书籍/石板若每个角色只能拾取一次，用角色维度；若账号共享，用账号维度。MVP 默认角色维度，设置里允许切换。
- 物品在背包不一定代表任务可交付；`picked` 不是 `done`，不要提前隐藏交付点。
- 若没有 `questID`/`itemID`，只靠用户手动标记“已拾取”，写入 `CollectibleGuideCharDB.completed[id] = true`。

### 4.5 数据维护与许可

- 内置数据集每条记录建议带 `source`、`note`、`datasetVersion`，便于升级时迁移。
- 不直接复制 Books on Map Forever 的 38 条书籍数据；它只能作为“字段设计/行为”的参考。若未来要引入社区数据，必须先确认许可与署名要求。
- 用户记录默认只存本地；`/cg export` 只打印到聊天框，由用户自行决定是否分享。
- 数据集升级不覆盖用户记录；用户记录优先级高于内置记录（同一 `questID` 时可选择“用户点优先”）。

---

## 5. 用户地图标记与内置图标

### 5.1 可用 API

| API | 作用 | 证据 |
|---|---|---|
| `C_Map.CanSetUserWaypointOnMap(uiMapID)` → `canSet` | 该地图是否允许用户路点 | 【已证·API】 |
| `C_Map.SetUserWaypoint(UiMapPoint)` → `wasSet` | 设置唯一用户路点 | 【已证·API】；本机多个插件 pcall 调用【已证·本机】 |
| `C_Map.ClearUserWaypoint()` | 清除用户路点 | 【已证·API】 |
| `C_Map.GetUserWaypoint()` → `UiMapPoint?` | 读取当前用户路点 | 【已证·API】 |
| `C_Map.GetUserWaypointPositionForMap(uiMapID)` → `vector2?` | 当前路点在指定地图的投影坐标 | 【已证·API】 |
| `C_Map.HasUserWaypoint()` → `bool` | 是否有用户路点 | 【已证·API】 |
| `UiMapPoint.CreateFromCoordinates(mapID, x, y)` | 构造路点 | 【已证·源码】Blizzard `WaypointLocationDataProvider.lua` |
| `C_SuperTrack.SetSuperTrackedUserWaypoint(bool)` | 追踪/取消追踪用户路点 | 【已证·源码】 |
| `C_SuperTrack.IsSuperTrackingUserWaypoint()` | 是否正在追踪用户路点 | 【已证·源码】 |
| `C_SuperTrack.GetSuperTrackedQuestID()` | 当前追踪的任务 | 【已证·源码】 |
| `C_SuperTrack.SetSuperTrackedQuestID(questID)` | 恢复任务追踪 | 【已证·源码】 |
| `C_SuperTrack.ClearAllSuperTracked()` | 清除所有超追踪 | 【已证·源码】 |

注意：

- `SetUserWaypoint` 在所有本机插件中都用 `pcall` 包裹【已证·本机】，说明调用方普遍不信任其返回值/异常行为；我们也必须 pcall + 检查 `wasSet`。
- `GetUserWaypoint()` 返回的 `position` 在 Forever 上被报告为普通 `{x, y}` 表，没有 `GetXY()`；而 `GetUserWaypointPositionForMap()` 返回带 `GetXY` 的 vector2【外部实测】。代码里统一用 `.x/.y` 读取，并对 `GetXY` 做 pcall 探测。
- `SetUserWaypoint` 不是“只读探针”，会改变用户当前路点。插件必须做快照/恢复，不能让用户的原路点无故丢失。

### 5.2 原生 Ctrl+左键的完整行为

Blizzard `WaypointLocationDataProvider.lua`【已证·源码】：

```lua
local uiMapPoint = UiMapPoint.CreateFromCoordinates(mapID, cursorX, cursorY);
C_Map.SetUserWaypoint(uiMapPoint);
C_SuperTrack.SetSuperTrackedUserWaypoint(false); -- 原生 Ctrl+点击后默认不追踪
```

Pin 的图标【已证·源码】：

```lua
if C_SuperTrack.IsSuperTrackingUserWaypoint() then
    self.Icon:SetAtlas("Waypoint-MapPin-Tracked");
else
    self.Icon:SetAtlas("Waypoint-MapPin-Untracked");
end
```

左键点击 Pin 才会切换追踪【已证·源码】：

```lua
local shouldSuperTrack = not C_SuperTrack.IsSuperTrackingUserWaypoint();
C_SuperTrack.SetSuperTrackedUserWaypoint(shouldSuperTrack);
```

这带来两个重要结论：

1. **图标可以复用**：自建 Pin 使用同名图集，就能得到与用户标记同款的外观。
2. **“原生 Ctrl+左键”默认不追踪**：如果用户希望设置后立即出现屏幕指针，插件需要在设置后主动调用 `SetSuperTrackedUserWaypoint(true)`，并且要处理调用时机。

### 5.3 多标记限制

- 真正的用户路点只有一个：`C_Map.SetUserWaypoint` 会覆盖旧路点。
- 因此：
  - **地图上的多个拾取点**：自建 Pin，不占用用户路点；
  - **屏幕指针只指向一个目标**：选中的目标才设置用户路点；
  - 其他点只显示地图 Pin，不设置路点。
- 自建 Pin 使用 `Waypoint-MapPin-Tracked`（选中/追踪）和 `Waypoint-MapPin-Untracked`（未选中），视觉上与原生一致或高度接近；具体像素/缩放需 M1 实机对照。
- 自建 Pin 不能复用 `WaypointLocationPinTemplate` 的全部原生交互（分享链接、原生 ping、Ctrl+点击删除），这些行为由 Blizzard 的 provider 管理。MVP 只需要“点击选中 + 设置路点 + tooltip”，不必复制原生分享功能。

### 5.4 用户路点快照/恢复

推荐流程：

```text
选中目标 A：
  1. 读取当前用户路点 W0（C_Map.GetUserWaypoint）
  2. 记录 W0 到内存（不写盘，除非用户要求）
  3. 设置 W_A
  4. 下一帧尝试 SetSuperTrackedUserWaypoint(true)，失败则重试一次
  5. 记住“当前路点由本插件设置”

取消选中 / /cg off / 登出：
  1. 如果当前路点仍是 W_A（坐标匹配），恢复 W0
  2. 如果用户已手动改成别的路点，不覆盖
  3. 如果 W0 不存在，ClearUserWaypoint()
```

注意：

- 恢复前必须比较当前路点坐标，避免覆盖用户在插件之外新设的标记。
- 登出时是否恢复，取决于产品选择；MVP 建议“登出保留当前路点”，下次登录由用户决定；`/cg off` 明确恢复。
- 若 `GetUserWaypoint()` 返回结构异常，降级为“只清除本插件设置的路点，不恢复旧路点”，并在调试日志说明。

### 5.5 地图 Pin 的技术路线

**路线 A（推荐）：`WorldMapFrame:AddDataProvider`**

Blizzard 自己的 `QuestDataProvider` / `WaypointLocationDataProvider` 都是：

```lua
local provider = CreateFromMixins(MapCanvasDataProviderMixin)
provider:GetPinTemplate() -- 返回自定义 Pin 模板名
WorldMapFrame:AddDataProvider(provider)
```

`RefreshAllData` / `RemoveAllData` / `OnShow` / `OnHide` 由地图调用【已证·源码】。Leatrix Maps 在 Forever 上也用这个模式【外部实测】。

优点：与地图生命周期一致，不用自己 hook 大量 OnShow/OnMapChanged；缺点：自定义 Pin 模板需要正确注册/继承 `MapCanvasPinMixin`，M1 需要小探针验证。

**路线 B（兜底）：Canvas 子帧**

本机 `DungeonsForever/Core/MapOnWorld.lua` 的做法【已证·本机】：

- `CreateFrame("Button", nil, WorldMapFrame:GetCanvas())`
- 用 `canvas:GetWidth() * x / 100`、`-canvas:GetHeight() * y / 100` 定位
- hook `WorldMapFrame.OnMapChanged` / `OnShow` / `OnCanvasScaleChanged` / `OnCanvasSizeChanged` / `OnHide`
- 重新布局/缩放

优点：不依赖 `AddDataProvider`；缺点：要自己处理地图切换、缩放、层级、显隐。若路线 A 在 71309 不可用，用路线 B。

**Pin 视觉规格（MVP 建议）：**

- 图标：`Waypoint-MapPin-Untracked`（普通）/ `Waypoint-MapPin-Tracked`（选中）
- 尺寸：优先用 `C_Texture.GetAtlasInfo` 取原始尺寸；取不到时 24×32 或 32×32 兜底
- 缩放限制：参考 `WaypointLocationPinMixin:OnLoad` 的 `SetScalingLimits(1, 1.0, 1.2)`【已证·源码】
- 帧层级：若用 `MapCanvasPinMixin`，`UseFrameLevelType("PIN_FRAME_LEVEL_WAYPOINT_LOCATION")`；若用 Canvas 子帧，`canvas:GetFrameLevel() + 2000`
- 交互：左键选中并设置路点；右键取消选中；Shift+左键可复制 `/mappin <mapID> <x> <y>`；tooltip 显示标签、任务、物品、坐标、状态
- 状态：`available` 正常；`picked` 半透明；`done` 隐藏；`area` 置信度使用不同透明度/后缀“（区域）”

**地图切换：**

- MVP 只在 `entry.mapID == 当前地图 ID` 时显示精确 Pin。
- 大陆/父地图不自动投影，避免把点放错；tooltip 可提示“该点位于某地图”。
- M2 再研究 `C_Map.GetMapRectOnMap` / `GetWorldPosFromMapPos` / `GetMapPosFromWorldPos` 做父子地图投影【已证·API】；是否在 Forever 地图上准确【待验·实机】。

---

## 6. 星光 / 光柱实现路径

### 6.1 先区分：书本的金色闪光是什么

游戏内书本、石板、宝箱自身的金色闪光/光柱，通常来自：

- 世界模型自带的粒子/发光效果；
- 游戏对象的模型/动画/材质；
- 或游戏本身的任务高亮。

这些属于**世界渲染层**。普通插件 API 不能：

- 创建世界空间粒子；
- 给 GameObject 附加模型/光柱；
- 修改世界材质/光照；
- 读取任意 GameObject 的世界坐标。

因此：**不能承诺“复刻书本自身的金色闪光/光柱”**。插件能做的是屏幕空间 UI 提示，以及地图/小地图 Pin。若用户要的是“屏幕上明显看到目标方向”，UI 星芒 + 边缘箭头 + 可选 UI 光柱可以满足；若用户要的是“目标物体本身发光”，只能依赖游戏原有模型效果，插件做不到。

### 6.2 路径 A：借用原生 `SuperTrackedFrame`

Blizzard 的 `SuperTrackedFrame` 已经做了：

- 锚定 `C_Navigation.GetFrame()`；
- 屏幕内显示图标；
- 目标出屏时钳制到椭圆边缘，显示 `Navigation-Tracked-Arrow` 箭头；
- 显示距离文本；
- 用户路点使用 `Waypoint-MapPin-Tracked`，任务使用 `Navigation-Tracked-Icon`。

【已证·源码】`Blizzard_QuestNavigation/SuperTrackedFrame.lua`。

做法：

1. 设置用户路点；
2. 下一帧调用 `C_SuperTrack.SetSuperTrackedUserWaypoint(true)`；
3. 让 Blizzard 的原生标记显示。

优点：零自绘、原生观感、风险最低。
缺点：

- 只有一个目标；
- Forever 上 `GetTargetState()` 可能是 `Invalid`，导致原生标记 alpha 为 0，屏幕上什么都看不到【外部实测】；
- 设置后立刻调用可能不生效，需要下一帧重试【外部实测】；
- 无法自定义星芒/光柱样式；
- 可能与用户当前追踪的任务冲突。

**结论：可作为底座，但不能作为唯一方案。**

### 6.3 路径 B（推荐）：自绘屏幕覆盖层，锚定 `C_Navigation.GetFrame()`

`C_Navigation` 提供【已证·源码/API】：

| API | 作用 |
|---|---|
| `C_Navigation.GetFrame()` | 返回目标在屏幕上的 `ScriptRegion`，没有目标时 nil |
| `C_Navigation.HasValidScreenPosition()` | 是否有有效屏幕位置 |
| `C_Navigation.WasClampedToScreen()` | 是否被钳制到屏幕边缘 |
| `C_Navigation.GetDistance()` | 距离（码） |
| `C_Navigation.GetTargetState()` | `Invalid/Occluded/InRange/Disabled` |
| `C_Navigation.GetNearestPartyMemberToken()` | 队伍成员相关，本功能不用 |

Blizzard 的 `SuperTrackedFrame` 就是：

```lua
self.navFrame = C_Navigation.GetFrame();
self:SetPoint("CENTER", self.navFrame);
```

并按 `WasClampedToScreen()` 决定是否画边缘箭头【已证·源码】。

自绘方案：

- 创建一个高层级 `Frame`（`UIParent` 子帧，`BACKGROUND` 或 `MEDIUM` strata，`frameLevel` 高于世界框但低于弹窗）。
- 目标在屏幕内时：`SetPoint("CENTER", navFrame, "CENTER")`，绘制：
  - 中心星芒（`Waypoint-MapPin-Tracked` 或自绘星形纹理）；
  - 2–3 层低 alpha 光晕（同图集放大 + 加色混合）；
  - 可选 UI 光柱（见 6.5）；
  - 距离文本（`C_Navigation.GetDistance()`）。
- 目标出屏时：根据 `navFrame:GetCenter()` 与屏幕中心计算方向，把箭头钳制到屏幕内椭圆边缘，旋转 `Navigation-Tracked-Arrow` 或使用简单三角纹理。
- `GetTargetState() == Invalid` **不作为隐藏条件**：只要 `HasValidScreenPosition()` 为 true，就显示；这是对 Forever 已知问题的兜底。
- `GetFrame()` 为 nil 或 `HasValidScreenPosition()` 为 false：隐藏星芒，保留地图 Pin，并显示一次聊天提示“屏幕指针不可用，已设置地图标记”。

**与原生标记的协同：**

- 若 `SuperTrackedFrame` 可见且 alpha > 0：我们隐藏自己的中心图标，只保留光晕/光柱，让原生 Pin 作为核心图标，避免双图标。
- 若原生标记因 `Invalid` 不可见：我们显示自己的中心图标 + 光晕，保证用户仍能看到目标。
- 不直接修改 `SuperTrackedFrame` 的 alpha/纹理，避免与 Blizzard 代码/其他插件冲突；只读取其 `IsShown()`/`GetAlpha()` 做协同。

### 6.4 路径 C：只做屏幕边缘箭头

如果 `C_Navigation.GetFrame()` 的屏幕内定位不稳定，可以只做边缘箭头：

- 始终在屏幕边缘显示一个指向目标方向的箭头；
- 距离文本显示在箭头旁；
- 目标在屏幕内时不画中心星芒，只画一个小标记。

优点：实现简单、稳定；缺点：不如星芒直观。可作为设置项 `markerStyle = "arrow"`。

### 6.5 路径 D：UI 空间“光柱”

在目标屏幕位置上方绘制一个竖直渐变纹理：

- 纹理：`Interface\\Buttons\\WHITE8X8` 或自绘 1×64 渐变；
- 尺寸：宽 16–24，高 140–200；
- 颜色：金色 `(1.0, 0.82, 0.25)`，alpha 0.15–0.25；
- 渐变：底部 alpha 高，顶部 alpha 0；
- 位置：锚定在星芒上方，或从星芒向上延伸；
- 只在目标在屏幕内且未被边缘钳制时显示。

这是**屏幕空间光柱**，不是世界光柱：

- 不会被墙体遮挡；
- 不会照亮场景；
- 目标在屏幕外时没有意义，应隐藏；
- 相机俯仰/目标在身后时可能看起来不自然，需用 `HasValidScreenPosition` 和屏幕内判定兜底。

如果用户能接受“UI 光柱”的视觉语义，这是最接近“光柱”且合规的方案。

### 6.6 不可行/不建议的路径

| 路径 | 可行性 | 原因 |
|---|---|---|
| 给 GameObject 附加粒子/光柱 | 不可行 | 无公开 API；修改世界渲染属于客户端修改 |
| 创建世界空间 3D 星光 | 不可行 | 无公开 API；需要改模型/粒子系统 |
| 读取任意 GameObject 世界坐标 | 不可行 | 无对象枚举 API；不能遍历场景 |
| 屏幕像素识别书本金光 | 不建议 | 属于自动化/图像识别，违反“只做 UI 提示”的边界，且不稳定 |
| 修改相机 FOV/朝向 | 不可行 | 无公开读取/设置相机朝向的 API；`C_Camera` 只有模型场景相机 |
| 直接 hook `SuperTrackedFrame` 内部绘制 | 不建议 | 容易与 Blizzard/其他插件冲突，taint 风险高 |

### 6.7 性能与战斗

- 屏幕覆盖层只在有选中目标且地图/目标状态有效时启用；无目标时 `Hide()`，不跑 OnUpdate。
- 脉冲动画用 `OnUpdate` + `GetTime()` 或 0.05s ticker；不要每帧查地图/背包。
- 地图 Pin 只在世界地图打开时刷新；关闭后释放/隐藏。
- 战斗内：
  - `SetUserWaypoint` / `SetSuperTrackedUserWaypoint` 是否被限制【待验·实机】；
  - 若被限制，延后到 `PLAYER_REGEN_ENABLED`，并提示“战斗结束后设置”；
  - 不调用任何保护帧/安全模板；不 hook 安全代码。
- 不在战斗内做背包全扫；完成度检测用事件缓存。

---

## 7. 新插件架构（建议）

### 7.1 目录结构

```text
wow-plugin/
├── task-tracking-sort/          # 既有插件，不改
└── collectible-guide/           # 新插件（M1 立项后创建）
    ├── README.md
    ├── docs/
    │   └── DESIGN.md            # 由本文件迁移/细化
    ├── CollectibleGuide/
    │   ├── CollectibleGuide.toc
    │   ├── Core.lua             # 命名空间、DB、事件泵、/cg 命令
    │   ├── Compat.lua           # API 探测与降级
    │   ├── Dataset.lua          # 内置数据加载/校验
    │   ├── Data/
    │   │   └── Books.lua        # 首批书籍/石板数据
    │   ├── Progress.lua         # 任务/物品完成度
    │   ├── QuestWatch.lua       # 任务日志扫描与候选匹配
    │   ├── MapPins.lua          # 世界地图 Pin（provider 或 canvas）
    │   ├── MinimapPins.lua      # 可选，M2
    │   ├── ScreenMarker.lua     # 星芒/光晕/箭头/UI 光柱
    │   ├── Nav.lua              # 用户路点/超追踪/快照恢复
    │   └── Options.lua          # 设置页/开关
    ├── tests/
    │   ├── test_dataset.lua
    │   ├── test_progress.lua
    │   ├── test_map_pins.lua
    │   └── test_screen_marker.lua
    └── dist/
        └── CollectibleGuide-x.y.z.zip
```

### 7.2 模块职责

| 模块 | 职责 | 不做什么 |
|---|---|---|
| `Core.lua` | 命名空间、DB 默认值、事件注册（逐事件 pcall）、`/cg` 分发、模块启停 | 不直接画 UI |
| `Compat.lua` | 探测 `C_QuestLog`/`C_Map`/`C_Navigation`/`C_SuperTrack`/`C_Texture`/`C_Item`/`C_Container` 能力；提供安全调用包装 | 不猜测 API 行为 |
| `Dataset.lua` | 内置数据加载、字段校验、版本迁移、用户数据合并 | 不写文件、不联网 |
| `Progress.lua` | 任务完成、账号/角色完成、物品数量、目标 finished 状态；缓存 | 不自动使用物品 |
| `QuestWatch.lua` | 遍历日志、识别 object/item 目标、匹配数据集、生成候选 | 不硬编码本地化动词 |
| `MapPins.lua` | 世界地图 Pin 创建/复用/刷新/点击；地图切换/缩放 | 不创建真正的多个用户路点 |
| `MinimapPins.lua` | 可选小地图 Pin；低频更新 | 不在 MVP 强制 |
| `ScreenMarker.lua` | 锚定 `C_Navigation.GetFrame()`，星芒/光晕/边缘箭头/UI 光柱 | 不创建世界粒子/模型 |
| `Nav.lua` | 设置/恢复用户路点、超追踪、下一帧重试、任务追踪恢复 | 不覆盖用户新路点 |
| `Options.lua` | 设置页/开关/调试 | 不引入第三方库 |

### 7.3 数据流

```text
任务日志/背包事件
      │
      ▼
Progress.lua ──► 条目状态（available/picked/done）
      │
      ▼
Dataset + QuestWatch ──► 当前地图可见条目
      │
      ├──► MapPins.lua ──► 世界地图 Pin（多个）
      │
      └──► 选中条目
              │
              ├──► Nav.lua ──► 唯一用户路点 + 超追踪
              │
              └──► ScreenMarker.lua ──► 星芒/光晕/箭头/UI 光柱
```

### 7.4 事件

逐事件 `pcall` 注册，避免某个事件不存在导致文件中断：

- `PLAYER_ENTERING_WORLD`
- `ZONE_CHANGED` / `ZONE_CHANGED_INDOORS` / `ZONE_CHANGED_NEW_AREA`
- `QUEST_LOG_UPDATE` / `QUEST_WATCH_LIST_CHANGED` / `QUEST_POI_UPDATE`
- `QUEST_ACCEPTED` / `QUEST_REMOVED` / `QUEST_TURNED_IN`
- `BAG_UPDATE_DELAYED` / `PLAYERBANKSLOTS_CHANGED` / `BANKFRAME_OPENED`（完成度检测）
- `USER_WAYPOINT_UPDATED` / `SUPER_TRACKING_CHANGED`
- `NAVIGATION_FRAME_CREATED` / `NAVIGATION_FRAME_DESTROYED` / `NAVIGATION_DESTINATION_REACHED`
- `WORLD_MAP_OPEN` / `WORLD_MAP_CLOSE`（若 provider 路线不需要，也可用 frame hook）

建议：

- 任务/背包事件 0.2–0.5s 去抖；
- 屏幕标记用 OnUpdate/ticker，但只在可见时；
- 地图 Pin 只在地图打开时刷新。

### 7.5 SavedVariables

```lua
-- 账号级
CollectibleGuideDB = {
    version = 1,
    enabled = true,
    showMapPins = true,
    showMinimapPins = false,
    showScreenMarker = true,
    markerStyle = "halo",        -- halo/beam/arrow/off
    showDistance = true,
    hideCompleted = true,
    autoSelectSuperTrackedQuest = true,
    manageWaypoint = true,
    useAccountCompletion = false,
    maxDistance = 0,             -- 0 = 不限制
    userEntries = {},            -- [id] = entry
    hiddenBuiltin = {},          -- [id] = true
    datasetVersion = 1,
}

-- 角色级
CollectibleGuideCharDB = {
    completed = {},              -- [id] = true（无任务/物品时的手动完成）
    selectedID = nil,
    lastWaypoint = nil,          -- 可选：上次设置的路点
}
```

### 7.6 命令

| 命令 | 作用 |
|---|---|
| `/cg` / `/cg help` | 帮助 |
| `/cg status` | 版本、启用状态、API 能力、数据集数量、当前选中目标 |
| `/cg scan` | 列出当前日志中的 object/item 目标与数据集匹配情况 |
| `/cg here [label]` | 记录当前地图/站位为一个拾取点；可绑定当前任务/光标物品 |
| `/cg list [map|all]` | 列出条目 |
| `/cg pin <id>` | 选中条目并设置路点 |
| `/cg clear` | 取消选中并恢复原路点 |
| `/cg on` / `/cg off` | 启用/停用；off 清理 Pin、恢复路点 |
| `/cg debug` | 开/关调试输出 |
| `/cg export` | 打印当前用户条目/数据集的 Lua 表 |
| `/cg reload` | 重新读取数据集（开发用） |

别名：`/collectibleguide`、`/拾遗`（若客户端允许非 ASCII 斜杠命令；M1 验证，失败则只用 `/cg`）。

### 7.7 与 TaskTrackingSort 的关系

- **不共享代码、不互相依赖。**
- 可选：`C_AddOns.IsAddOnLoaded("TaskTrackingSort")` 仅在 `/cg status` 显示“已安装 TaskTrackingSort 0.1.2”；不影响功能。
- 未来若两者都需要“当前地图/任务日志”工具，再考虑抽公共库；MVP 不预抽，避免耦合。
- 用户可同时安装；`/tts off` 只关排序，`/cg off` 只关拾取提示。

---

## 8. MVP 范围与里程碑

### 8.1 MVP 必须有的功能

1. 内置数据 v1：至少 10–20 条真实可验证的书籍/石板/单点拾取物；每条有 `questID`/`itemID`/`mapID`/`x/y`/`label`。
2. `/cg scan` 能列出当前日志的 object/item 目标，并显示是否匹配数据集。
3. `/cg here` 能记录当前地图/站位，形成用户条目。
4. 世界地图 Pin：当前地图精确条目；同款图标；点击选中；tooltip；完成后隐藏。
5. 选中后设置唯一用户路点，并下一帧尝试超追踪；失败重试一次。
6. 屏幕星芒/光晕：跟随 `C_Navigation.GetFrame()`；目标出屏时边缘箭头；距离文本可选。
7. 完成度：任务完成/目标完成/物品已拾取；`picked` 与 `done` 区分。
8. 设置/开关：`/cg on|off`、`/cg clear`、隐藏已完成、显示屏幕提示、marker 样式。
9. 安全降级：任何 API 缺失/异常都不报错；无 `C_Navigation` 时只保留地图 Pin；无 `SetUserWaypoint` 时只显示地图 Pin。
10. 静态检查 + 离线 Lua 5.1 测试 + 实机验收清单。

### 8.2 里程碑

| 阶段 | 内容 | 产出 | 通过条件 |
|---|---|---|---|
| M0 | 可行性/方案（本文） | 本文档 | 用户确认方向 |
| M1 | 实机 API/结构探针 | 探针结果记录、能力矩阵更新 | 第 10 节关键探针有明确结果 |
| M2 | 数据层 + 完成度 + `/cg` 命令；不画 Pin | 可加载插件、`/cg scan`/`here`/`list` | 离线测试通过；实机命令可用 |
| M3 | 世界地图 Pin + 用户路点/恢复 | 地图可标点、点击设路点 | 图标/坐标/地图切换验收 |
| M4 | 屏幕星芒/光晕/箭头/UI 光柱 | 屏幕提示可用 | 屏幕内/出屏/无 navFrame 降级 |
| M5 | 数据 v1 + 设置 + 验收 + 打包 | `dist/CollectibleGuide-x.y.z.zip` | MVP AC 全过；无 Lua 错误/taint |
| M6（可选） | 小地图 Pin、父子地图投影、候选模式、QuestieDB 导入、TomTom 集成 | 后续版本 | 单独评估 |

### 8.3 MVP 验收标准（AC）

- **AC1**：在已知书籍任务所在地图打开世界地图，能看到对应 Pin；图标与 Ctrl+左键用户标记同款或肉眼高度接近（M1 对照截图确认）。
- **AC2**：左键点击 Pin，用户路点被设置到该点；`/cg clear` 后恢复点击前的路点（若用户未手动改过）。
- **AC3**：选中目标后，目标在屏幕内时出现星芒/光晕；目标出屏时出现边缘箭头；距离文本（若开启）随距离更新。
- **AC4**：目标在屏幕上但 `GetTargetState()==Invalid` 时，屏幕提示仍然可见（不因 Blizzard alpha 0 而消失）。
- **AC5**：任务完成或物品已拾取后，Pin/屏幕提示按状态隐藏或变灰；`picked` 不误判为 `done`。
- **AC6**：`/cg off` 清理所有自建 Pin、隐藏屏幕提示、恢复路点；`/reload` 后设置持久化。
- **AC7**：没有 `C_Navigation`/`SetUserWaypoint`/图集时，插件不报错，降级为地图 Pin 或只读命令。
- **AC8**：战斗内不调用受限 API；如被限制，延后并提示；无 taint 报错。
- **AC9**：与 Leatrix Maps/OpenMap/Books on Map Forever/TomTom 同时安装时，不出现 Lua 错误或无限刷新；如有重复 Pin，提供关闭内置数据/隐藏本插件 Pin 的开关。
- **AC10**：静态检查 0 失败；离线测试 0 失败；实机验收记录完整。

---

## 9. 风险与缓解

| 风险 | 可能性 | 影响 | 缓解 | 验证 |
|---|---|---|---|---|
| 没有物品自身坐标 API | 高 | 高 | 静态数据 + 用户记录；POI 只作候选 | M1 探针 |
| `GetQuestsOnMap` 只给任务区域/交付点 | 高 | 中 | 标 `confidence=area`，不冒充精确点 | 对比已知任务 |
| 数据集覆盖不足/过期 | 高 | 中 | 用户记录、版本化、导出、后续导入 | `/cg scan` + 用户反馈 |
| 用户路点被覆盖 | 中 | 高 | 快照/恢复；只恢复自己设置的点；`/cg clear` | 单元测试 + 实机 |
| `SetSuperTrackedUserWaypoint` 调用不生效 | 中 | 中 | 下一帧重试；`USER_WAYPOINT_UPDATED` 再试；自绘光晕不依赖它 | M1 探针 |
| `GetTargetState()==Invalid` 导致原生标记不可见 | 高 | 中 | 自绘覆盖层忽略 state，只看 `HasValidScreenPosition` | M1 探针 |
| `C_Navigation.GetFrame()` 为 nil | 中 | 中 | 保留地图 Pin；聊天提示；可选边缘箭头降级 | M1 探针 |
| `WorldMapFrame:AddDataProvider` 不可用/冲突 | 中 | 中 | Canvas 子帧兜底；provider 与 canvas 二选一 | M1 小探针 |
| 图集名称/尺寸不符 | 中 | 低 | `C_Texture.GetAtlasInfo` 探测；多候选图集；纯色/自绘兜底 | 实机截图 |
| 与 Leatrix/OpenMap/Books on Map 重复/冲突 | 中 | 中 | 命名空间、关闭内置数据、隐藏重复 Pin、无全局 hook | 兼容性测试 |
| 战斗限制/taint | 中 | 高 | 不碰保护帧；pcall；延后；不 hook 安全代码 | 战斗测试 |
| 性能问题（每帧查询/背包扫描） | 中 | 中 | 事件驱动 + 去抖；屏幕层只在可见时更新 | 性能测试 |
| 数据许可/版权 | 中 | 高 | 不复制参考插件数据/代码；自录/许可数据；记录来源 | 发布前审查 |
| 用户预期“物体本身发光” | 高 | 中 | 文档/设置说明：UI 星芒不是世界光；不承诺复刻 | 用户验收 |
| 本地化/目标类型字符串差异 | 中 | 中 | 不硬编码文本；type 可配置；questID 主匹配 | M1 探针 |

---

## 10. M1 实机探针清单

> 以下命令只用于诊断。标记“只读”的可以安全执行；标记“可逆写入”的会临时改变用户路点，执行后必须按清理命令恢复。不要在战斗中使用可逆写入探针。

### 10.1 API 存在性（只读）

```lua
/run local f={"GetQuestObjectives","GetNumQuestObjectives","GetQuestsOnMap","GetNextWaypoint","GetNextWaypointForMap","GetMapForQuestPOIs","IsOnMap","IsQuestFlaggedCompleted","IsQuestFlaggedCompletedOnAccount","GetQuestIDForLogIndex","GetNumQuestLogEntries"}; for _,n in ipairs(f) do print("C_QuestLog."..n, type(C_QuestLog and C_QuestLog[n])) end
```

```lua
/run local f={"SetUserWaypoint","GetUserWaypoint","GetUserWaypointPositionForMap","CanSetUserWaypointOnMap","ClearUserWaypoint","HasUserWaypoint","GetMapRectOnMap","GetWorldPosFromMapPos","GetMapPosFromWorldPos","GetMapWorldSize"}; for _,n in ipairs(f) do print("C_Map."..n, type(C_Map and C_Map[n])) end
```

```lua
/run print("C_Navigation",type(C_Navigation)); for _,n in ipairs({"GetFrame","HasValidScreenPosition","WasClampedToScreen","GetDistance","GetTargetState"}) do print("C_Navigation."..n,type(C_Navigation and C_Navigation[n])) end
```

```lua
/run print("C_SuperTrack",type(C_SuperTrack)); for _,n in ipairs({"SetSuperTrackedUserWaypoint","IsSuperTrackingUserWaypoint","GetSuperTrackedQuestID","SetSuperTrackedQuestID","ClearAllSuperTracked"}) do print("C_SuperTrack."..n,type(C_SuperTrack and C_SuperTrack[n])) end
```

```lua
/run print("UiMapPoint",type(UiMapPoint),type(UiMapPoint and UiMapPoint.CreateFromCoordinates),"CreateVector2D",type(CreateVector2D),"C_Texture",type(C_Texture),"GetAtlasInfo",type(C_Texture and C_Texture.GetAtlasInfo))
```

```lua
/run print("WorldMapFrame",type(WorldMapFrame),"AddDataProvider",type(WorldMapFrame and WorldMapFrame.AddDataProvider),"GetCanvas",type(WorldMapFrame and WorldMapFrame.GetCanvas),"MapCanvasDataProviderMixin",type(MapCanvasDataProviderMixin),"MapCanvasPinMixin",type(MapCanvasPinMixin))
```

```lua
/run print("C_Item.GetItemCount",type(C_Item and C_Item.GetItemCount),"C_Container",type(C_Container)); for _,n in ipairs({"GetContainerNumSlots","GetContainerItemLink","GetContainerItemID"}) do print("C_Container."..n,type(C_Container and C_Container[n])) end
```

### 10.2 任务目标类型（只读，需要日志里有任务）

```lua
/run local n=select(1,C_QuestLog.GetNumQuestLogEntries()); for i=1,n do local q=C_QuestLog.GetQuestIDForLogIndex(i); if q then local o=C_QuestLog.GetQuestObjectives(q); print("Q",q,C_QuestLog.GetTitleForQuestID(q)); if o then for j,v in ipairs(o) do print("  ",j,"type="..tostring(v.type),"objType="..tostring(v.objectiveType),"text="..tostring(v.text),tostring(v.numFulfilled).."/"..tostring(v.numRequired),"finished="..tostring(v.finished)) end end end end
```

请重点记录：

- 典型的“找书/找石板”任务，`type` 是什么？`object`、`item` 还是别的？
- `objectiveType` 是否非 nil？数值是多少？
- 文本是否包含物品名？是否本地化？
- 一个任务是否有多个 object 目标？

### 10.3 当前地图 `GetQuestsOnMap`（只读）

```lua
/run local m=C_Map.GetBestMapForUnit("player"); print("map",m); local q=C_QuestLog.GetQuestsOnMap(m); if not q then print("nil") else for i,v in ipairs(q) do print(i,"questID="..tostring(v.questID),"x="..tostring(v.x),"y="..tostring(v.y),"isMapIndicatorQuest="..tostring(v.isMapIndicatorQuest)) end end
```

如果当前地图没有任务，请打开世界地图到任务所在区域后再跑；或把 `m` 换成一个已知 `uiMapID` 再跑。

### 10.4 每个任务的 `GetNextWaypoint`（只读）

```lua
/run local n=select(1,C_QuestLog.GetNumQuestLogEntries()); for i=1,n do local q=C_QuestLog.GetQuestIDForLogIndex(i); if q then local m,x,y=C_QuestLog.GetNextWaypoint(q); if m then print(q,C_QuestLog.GetTitleForQuestID(q),"map="..tostring(m),"x="..tostring(x),"y="..tostring(y)) end end end
```

对比 10.3：同一个任务是否同时出现在两处？`GetNextWaypoint` 的点是不是物品点，还是 NPC/交付点？

### 10.5 用户路点与 `C_Navigation`（可逆写入）

先记录当前路点，执行后清理：

```lua
/run local w=C_Map.GetUserWaypoint(); if w then print("OLD",w.uiMapID,w.position and w.position.x,w.position and w.position.y) else print("OLD none") end; local m=C_Map.GetBestMapForUnit("player"); print("map",m,"can",C_Map.CanSetUserWaypointOnMap(m)); local p=UiMapPoint.CreateFromCoordinates(m,0.5,0.5); print("set",C_Map.SetUserWaypoint(p)); local w2=C_Map.GetUserWaypoint(); print("NEW",w2 and w2.uiMapID,w2 and w2.position and w2.position.x,w2 and w2.position.y)
```

```lua
/run C_Timer.After(0.2,function() C_SuperTrack.SetSuperTrackedUserWaypoint(true); C_Timer.After(0.8,function() local f=C_Navigation.GetFrame(); print("navFrame",f); print("valid",C_Navigation.HasValidScreenPosition(),"clamped",C_Navigation.WasClampedToScreen(),"dist",C_Navigation.GetDistance(),"state",C_Navigation.GetTargetState()); print("tracking",C_SuperTrack.IsSuperTrackingUserWaypoint(),"type",C_SuperTrack.GetHighestPrioritySuperTrackingType()); if f then print("center",f:GetCenter()) end end) end)
```

清理：

```lua
/run C_SuperTrack.ClearAllSuperTracked(); C_Map.ClearUserWaypoint(); print("cleared")
```

请重点记录：

- `SetUserWaypoint` 返回 true 还是 false？
- `GetUserWaypoint().position` 是普通表还是有 `GetXY`？
- 0.2s 后调用 `SetSuperTrackedUserWaypoint(true)` 是否生效？0.8s 后 `IsSuperTrackingUserWaypoint()` 是否为 true？
- `C_Navigation.GetFrame()` 是否非 nil？`HasValidScreenPosition()` 是否 true？`GetTargetState()` 是否是 `Invalid`？
- `GetDistance()` 是否是正数？
- 面向目标/背对目标/目标出屏时，`WasClampedToScreen()` 和 `GetCenter()` 如何变化？

### 10.6 图集与视觉（只读）

```lua
/run for _,a in ipairs({"Waypoint-MapPin-Tracked","Waypoint-MapPin-Untracked","Navigation-Tracked-Icon","Navigation-Tracked-Arrow","QuestTurnin","QuestNormal"}) do local ok,info=pcall(C_Texture.GetAtlasInfo,a); print(a,ok,ok and info and info.width,ok and info and info.height) end
```

如果 `C_Texture.GetAtlasInfo` 不存在，用 `/run print(C_Texture)` 和 `/run print(type(C_Texture.GetAtlasInfo))` 记录，M1 再找替代。

### 10.7 事件注册（只读）

```lua
/run local f=CreateFrame("Frame"); for _,e in ipairs({"QUEST_POI_UPDATE","USER_WAYPOINT_UPDATED","NAVIGATION_FRAME_CREATED","NAVIGATION_FRAME_DESTROYED","SUPER_TRACKING_CHANGED","QUEST_TURNED_IN","BAG_UPDATE_DELAYED"}) do local ok,err=pcall(f.RegisterEvent,f,e); print(e,ok,err) end
```

### 10.8 物品/完成度（只读）

```lua
/run local q=C_QuestLog.GetSelectedQuest(); print("selected",q); if q and q>0 then print("complete",C_QuestLog.IsQuestFlaggedCompleted(q),"account",C_QuestLog.IsQuestFlaggedCompletedOnAccount(q)); local o=C_QuestLog.GetQuestObjectives(q); if o then for i,v in ipairs(o) do print(i,v.type,v.text,v.numFulfilled,v.numRequired,v.finished) end end end
```

如果 `GetSelectedQuest()` 为 0，请先在任务日志里选中一个任务再跑。

### 10.9 M1 通过/失败判据

| 项目 | 通过 | 失败后的降级 |
|---|---|---|
| `GetQuestObjectives` 能列出 object/item 目标 | 有明确 type/objectiveType | 只靠数据集 + 用户记录，不做自动候选 |
| `GetQuestsOnMap` 返回 questID/x/y | 当前地图有至少一条有效记录 | 不用它做候选；只用数据集 |
| `SetUserWaypoint` 返回 true | 设置成功且可读回 | 不设路点，只做地图 Pin |
| `SetSuperTrackedUserWaypoint` 生效 | 0.8s 后 tracking=true | 自绘屏幕层；不依赖原生追踪 |
| `C_Navigation.GetFrame()` 非 nil | 有有效屏幕区域 | 只做地图 Pin + 固定文字提示 |
| 图集存在 | `Waypoint-MapPin-*` 可读 | 用纯色/自绘 Pin，视觉降级 |
| `WorldMapFrame:AddDataProvider` 可用 | 能加自定义 provider | 改用 Canvas 子帧 |
| `C_Texture.GetAtlasInfo` 可用 | 能取尺寸 | 用固定尺寸兜底 |

---

## 11. 参考项目研究：Books on Map Forever（1710228）

### 11.1 基本信息

- CurseForge 项目：`Books on Map Forever`，项目 ID `1710228`
- 本地研究包：v2.4.6，TOC `## Interface: 11508, 11509, 11601, 16001`
- 本机未安装；研究包仅解压到 `/tmp`，未写入游戏目录
- 研究方式：只读源码/数据结构，不复制代码

### 11.2 它怎么做的

| 方面 | 做法 | 证据 |
|---|---|---|
| 数据 | 静态 38 本书数据：`key`、`item`、`quest`、`set`、`icon`、`name`、`locs { mapID, x, y, label }` | `Data/Books.lua` |
| 完成度 | 物品数量 `C_Item.GetItemCount`/legacy；背包扫描 `C_Container.*`；任务完成 `C_QuestLog.IsQuestFlaggedCompleted` | `Core/Detection.lua` |
| 事件 | `BAG_UPDATE_DELAYED`、`BANKFRAME_OPENED`、`PLAYERBANKSLOTS_CHANGED`、`QUEST_TURNED_IN` | `Core/Detection.lua` |
| 世界地图 | 自定义 Pin `CreateFrame("Button", nil, canvas)`；`RefreshMap` 投影坐标、创建/复用 Pin、层级 canvas+2000、按 x/y 锚定；hook `OnMapChanged`/`OnShow`/`OnCanvasScaleChanged` | `modules/Map.lua` |
| 小地图 | 自定义 Button parent 到 `Minimap`；世界坐标转小地图坐标；0.05s OnUpdate 刷新 | `modules/MinimapPins.lua` |
| 附近提示 | 1s ticker、50 码半径、toast + `SOUNDKIT.MAP_PING` | `modules/Nearby.lua` |
| 导航 | 可选 `ShortestPathForever` 或 `TomTom:AddWaypoint`；**没有**使用 `C_Map.SetUserWaypoint` | `Core/Navigation.lua` |
| 星光/光柱 | 没有世界空间星光/光柱；只有地图/小地图图标与 UI 提示 | 全项目检索 |

### 11.3 可借鉴与不可照搬

**可借鉴的概念：**

- 静态数据集 + `questID`/`itemID`/`mapID`/`x/y` 的字段设计；
- 物品数量 + 任务完成 + 背包扫描的组合完成度；
- 地图 Pin 的创建/复用/缩放/地图切换生命周期；
- 附近提示的“进入范围才提醒”产品思路；
- 可选 TomTom/ShortestPath 集成，而不是硬依赖。

**不可照搬：**

- 不复制它的代码或 38 条数据；数据集需要自己整理/记录，或确认许可后使用。
- 它的 0.05s 小地图 OnUpdate 对我们是过度刷新；MVP 先不做小地图。
- 它的 Pin 用自定义 `EntryPin` 纹理，不是本服用户标记图集；我们的需求明确要用户标记同款，应使用 `Waypoint-MapPin-*`。
- 它没有解决“屏幕星光/光柱”；它只做地图/小地图 Pin 与附近提示。我们的屏幕层需要自己设计。
- 它没有把 `GetQuestsOnMap` 当精确物品坐标；它用静态数据。这一点与我们的结论一致。

---

## 12. 待验问题清单（按优先级）

### P0：决定 MVP 能否成立

- [ ] `C_QuestLog.GetQuestObjectives` 在 71309 上是否返回 `type`/`objectiveType`；“找书/找石板”任务的目标类型是什么？
- [ ] `C_QuestLog.GetQuestsOnMap` 是否返回 `questID/x/y/isMapIndicatorQuest`；这些点更像物品点、任务区域还是交付点？
- [ ] `C_Map.SetUserWaypoint` 是否返回 true 并在 `GetUserWaypoint()` 中读回？
- [ ] `C_SuperTrack.SetSuperTrackedUserWaypoint(true)` 在设置后 0.2–0.8s 是否生效？
- [ ] `C_Navigation.GetFrame()` 是否非 nil；`HasValidScreenPosition()`/`WasClampedToScreen()`/`GetDistance()`/`GetTargetState()` 的实际值？
- [ ] `Waypoint-MapPin-Tracked` / `Waypoint-MapPin-Untracked` 图集是否存在，尺寸/外观是否与 Ctrl+左键一致？
- [ ] `WorldMapFrame:AddDataProvider` + `MapCanvasDataProviderMixin` 是否可在 71309 上添加自定义 Pin？

### P1：影响实现细节

- [ ] `GetUserWaypoint().position` 是普通表还是带 `GetXY` 的 vector2？
- [ ] `GetUserWaypointPositionForMap(mapID)` 是否返回带 `GetXY` 的 vector2？
- [ ] `SetUserWaypoint` 在战斗内是否被限制？
- [ ] `C_Navigation.GetFrame()` 在 `GetTargetState()==Invalid` 时是否仍给出有效区域？
- [ ] `SuperTrackedFrame` 对用户路点是否显示；alpha 是否为 0？
- [ ] `C_SuperTrack.SetSuperTrackedUserWaypoint(true)` 是否会顶掉当前追踪任务；恢复 `SetSuperTrackedQuestID` 是否可行？
- [ ] `C_Texture.GetAtlasInfo` 是否存在；图集尺寸/缩放？
- [ ] `C_Item.GetItemCount` 的签名/返回值；`C_Container` 背包扫描是否可用？
- [ ] `IsQuestFlaggedCompleted` 是角色维度；`IsQuestFlaggedCompletedOnAccount` 是否可用？
- [ ] `GetQuestsOnMap` 是否只覆盖少数任务；对 Classic 任务是否为空？
- [ ] `GetNextWaypoint` 对拾取任务是否返回物品点/区域/交付点？

### P2：兼容性与体验

- [ ] 与 Leatrix Maps / OpenMap 同时安装时，地图 Pin 是否冲突/重叠？
- [ ] 与 Books on Map Forever 同时安装时，是否出现重复 Pin；能否通过关闭内置数据避免？
- [ ] 与 TomTom / Waypoints 同时安装时，用户路点是否被抢/被清？
- [ ] 战斗内屏幕层是否报 taint；`SetUserWaypoint` 是否被限制？
- [ ] 目标在屏幕内/出屏/背后/被遮挡时，`C_Navigation` 的 `GetCenter`/`WasClampedToScreen` 行为？
- [ ] 地图缩放、窗口缩放、编辑模式下 Pin 位置是否稳定？
- [ ] 大陆地图/父地图是否需要投影；`GetMapRectOnMap`/`GetWorldPosFromMapPos` 是否准确？

---

## 13. 决策记录（ADR 摘要）

| 编号 | 决策 | 理由 | 替代方案 |
|---|---|---|---|
| ADR-1 | 做成独立插件 `CollectibleGuide` | 数据、地图 Pin、屏幕层、完成度、SavedVariables 与 TaskTrackingSort 的“纯排序”职责差异大 | 并入 TaskTrackingSort（不推荐） |
| ADR-2 | MVP 用静态数据 + 用户记录，不承诺自动坐标 | 没有可靠的物品自身坐标 API；`GetQuestsOnMap` 不是物品枚举 | 只做自动候选（不可行）；只做静态（覆盖不足） |
| ADR-3 | 地图 Pin 复用 `Waypoint-MapPin-*` 图集 | 满足“本服用户标记同款”要求；不占用唯一用户路点 | 自定义图标（不符合需求）；多个真用户路点（不可能） |
| ADR-4 | 屏幕提示锚定 `C_Navigation.GetFrame()`，不依赖 `GetTargetState` | Forever 上 state 可能为 Invalid，但区域仍有效 | 只靠原生 `SuperTrackedFrame`（可能空白） |
| ADR-5 | 不做世界空间星光/光柱 | 无公开 API；属于世界渲染修改 | 屏幕空间星芒/UI 光柱（已选） |
| ADR-6 | 用户路点快照/恢复 | 避免覆盖用户手动标记 | 直接覆盖（不可接受） |
| ADR-7 | 不复制参考插件代码/数据 | 版权/许可风险 | 参考行为，自己实现/整理 |

---

## 14. 附录

### 14.1 关键 API 签名速查

```lua
-- 任务
C_QuestLog.GetNumQuestLogEntries() -> numShownEntries, numQuests
C_QuestLog.GetQuestIDForLogIndex(i) -> questID?
C_QuestLog.GetInfo(i) -> QuestInfo?
C_QuestLog.GetTitleForQuestID(questID) -> title?
C_QuestLog.GetQuestObjectives(questID) -> QuestObjectiveInfo[]?
C_QuestLog.GetQuestsOnMap(uiMapID) -> QuestPOIMapInfo[]?
C_QuestLog.GetNextWaypoint(questID) -> mapID?, x?, y?
C_QuestLog.GetNextWaypointForMap(questID, uiMapID) -> x?, y?
C_QuestLog.IsQuestFlaggedCompleted(questID) -> bool
C_QuestLog.IsQuestFlaggedCompletedOnAccount(questID) -> bool
C_QuestLog.IsOnMap(questID) -> onMap, hasLocalPOI

-- 地图/路点
C_Map.CanSetUserWaypointOnMap(uiMapID) -> bool
C_Map.SetUserWaypoint(UiMapPoint) -> wasSet
C_Map.ClearUserWaypoint()
C_Map.GetUserWaypoint() -> UiMapPoint?
C_Map.GetUserWaypointPositionForMap(uiMapID) -> vector2?
C_Map.HasUserWaypoint() -> bool
C_Map.GetMapRectOnMap(uiMapID, topUiMapID) -> minX, maxX, minY, maxY?
C_Map.GetWorldPosFromMapPos(uiMapID, vector2) -> continentID, vector2?
C_Map.GetMapPosFromWorldPos(continentID, vector2, overrideUiMapID?) -> uiMapID, vector2?
C_Map.GetMapWorldSize(uiMapID) -> width, height

-- 超追踪/导航
C_SuperTrack.SetSuperTrackedUserWaypoint(bool)
C_SuperTrack.IsSuperTrackingUserWaypoint() -> bool
C_SuperTrack.GetSuperTrackedQuestID() -> questID?
C_SuperTrack.SetSuperTrackedQuestID(questID)
C_SuperTrack.ClearAllSuperTracked()
C_Navigation.GetFrame() -> ScriptRegion?
C_Navigation.HasValidScreenPosition() -> bool
C_Navigation.WasClampedToScreen() -> bool
C_Navigation.GetDistance() -> number?
C_Navigation.GetTargetState() -> Enum.NavigationState

-- 物品
C_Item.GetItemCount(itemID, ...) -> count
C_Container.GetContainerNumSlots(bagID) -> numSlots
C_Container.GetContainerItemLink(bagID, slot) -> link?
```

### 14.2 坐标约定

- 数据集：0–100，便于人工阅读。
- `UiMapPoint.CreateFromCoordinates` / Pin `SetPosition`：0–1。
- 转换：`xNorm = x / 100`、`yNorm = y / 100`。
- 不要把世界坐标（yards）与地图归一化坐标混用；`GetWorldPosFromMapPos` 用于跨地图投影时才用世界坐标。

### 14.3 术语表

- **POI**：Point of Interest，地图关注点。
- **UiMapID**：`C_Map` 使用的地图 ID，不是 AreaID。
- **用户路点**：`C_Map.SetUserWaypoint` 设置的唯一标记。
- **超追踪**：`C_SuperTrack` 管理的高亮追踪目标，原生 `SuperTrackedFrame` 会显示其屏幕标记。
- **精确拾取点**：人工记录/可靠数据给出的物品自身坐标。
- **任务区域**：任务允许完成的大致范围，可能覆盖多个目标。

---

## 15. 本轮结论

1. **独立插件**：建议在 wow-plugin 仓库新建 `collectible-guide/`，工作名 `CollectibleGuide`；TaskTrackingSort 保持纯排序。
2. **可落地 MVP**：静态精选数据 + 用户记录 + 世界地图同款 Pin + 唯一用户路点 + 自绘屏幕星芒/光晕/边缘箭头；不依赖“自动物品坐标”。
3. **星光/光柱边界**：世界模型的金色闪光/光柱不可由插件创建；屏幕空间星芒/UI 光柱可做，且合规。
4. **地图标记边界**：图标可复用 `Waypoint-MapPin-Tracked/Untracked`；真正的用户路点只有一个，多标记必须自建 Pin。
5. **实现前置**：第 10 节 P0 探针全部有结果后再进入 M2；探针失败时按表中降级方案执行，不硬编码猜测。
