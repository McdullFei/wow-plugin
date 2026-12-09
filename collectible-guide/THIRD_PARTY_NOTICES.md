# 第三方来源与许可证声明

CollectibleGuide 0.2.0 内置的 `CollectibleGuide/DataBuiltin.lua` 由
`tools/import_waypointtracker.py` 从 Waypoint Tracker 1.6.0 的数据包转换而来。
本文件记录上游来源、版本、许可证、必须保留的署名，以及本次转换所做的修改。

CollectibleGuide 本身及本仓库生成的派生数据以 **GNU General Public License v3.0**
分发，完整文本见 [`LICENSE`](LICENSE)。上游组件仍适用其各自的许可证；本文件不改变、
也不替代上游许可证。

## 1. 上游包

| 项目 | 值 |
|---|---|
| 插件/数据包 | Waypoint Tracker 1.6.0（`WaypointTracker` + `WaypointTracker_Data`） |
| 作者 | sanjaygbhat |
| 代码 / 数据许可摘要 | 插件代码 MIT；数据按上游内含声明视为 GPL-3.0（数据 TOC 自身标为 MIT，详见下文） |
| 下载地址 | <https://uires.w.163.com/file/b6c809aba3f34d1f9c671aee395480eb/WaypointTracker-v1.6.0.zip> |
| 本地文件 | `tools/upstream/WaypointTracker-v1.6.0.zip` |
| ZIP SHA-256 | `b3156b510cb5d88904833097768afc8dfb04d6469fc98583e35aec879f450564` |
| 插件 TOC 声明 | `## X-License: MIT` |
| 数据 TOC 声明 | `## X-License: MIT` |
| 数据构建 | `1.60.1.71139`，data `2026-12-01.2ac31884` |
| 上游项目页 | <https://github.com/sanjaygbhat/wowforever-waypoint-tracker> |
| CurseForge / Wago | 项目 1722148 / `ZKxOb36k` |

说明：`WaypointTracker_Data.toc` 自身声明 `X-License: MIT`；但数据包内附带的
`WaypointTracker_Data/THIRD-PARTY-LICENSES.txt` 明确列出 ForeverDB.net 数据为
GPL-3.0（含第 7(b) 条署名附加条款），以及 QuestieDB（GPL-3.0）、ForeverCore
（GPL-2.0）、Efficient Games（CC BY 4.0）、AllTheThings（MIT）、pfQuest（MIT）
等来源。本文件按包内实际声明逐项记录，不把上游组件改写为其他许可证。

## 2. 本次实际使用的上游内容

只读取并转换了以下文件中的 WTL1 记录：

- `WaypointTracker_Data/World.lua`（store `world`）
- `WaypointTracker_Data/Curated.lua`（store `att`、`att-source-recovery-v2`）
- `WaypointTracker_Data/Forever.lua`（store `community`）
- `WaypointTracker_Data/ReferenceData.lua`（store `pfquest-references`）
- `WaypointTracker_Data/Items_enUS.lua`（仅用于识别描述中含
  `library's collection` 的图书馆书籍）

没有导入以下内容：插件运行时代码、训练师/路线/邮箱/传送数据、`Sources*.lua`、
`Names*.lua`、`RouteSeeds.lua`、`Client.lua`、`Trainers.lua`、其他语言物品文件，
以及 PinBook、Arka、ForeverBookCollection、HandyNotes 或任何其他插件的数据。
CollectibleGuide 运行时也不依赖 Waypoint Tracker。

### 记录类型与转换

- `O`（object）：保留对象 ID、名称、所有 `map:x,y` 坐标点。
- `Q`（quest）：保留任务 ID、标题、区域 `map:x,y` 坐标。
- `I`（item）：保留物品 ID 与来源对象关联，用于对象条目的 `itemID`/`itemIDs`。
- `N` / `M` / `C`：未导入。
- 上游坐标为 0–1000（0.1% 单位），转换为插件使用的 0–100（除以 10）。
- 条目 ID 形如 `wt:o:<objectID>:<mapID>:<x>:<y>` 与
  `wt:q:<questID>:<mapID>:<x>:<y>`，坐标段保留上游整数，便于回溯。
- 同名对象/任务跨 store 去重：坐标取并集；名称/标题按
  `community > att > att-source-recovery-v2 > world > pfquest-references` 取非空值。
- 对象条目的 `itemIDs` 来自 `I` 记录的 `O<id>` 来源引用；仅当恰好一个物品时写入
  单值 `itemID`。任务条目的 `itemIDs` / `objectIDs` 来自 `Q` 记录的
  giver/ender/needs 引用，仅作关联元数据。
- 描述含 `library's collection` 的物品标记为图书馆书籍；对应对象条目写入
  `group = "library-book"`。上游 40 本此类书籍中，39 本有直接来源对象坐标，
  共 39 个对象、41 个坐标点；`215824`（A Luddite's Guide to Caring for Your
  Demonic Pet）在上游没有 `I` 来源对象记录，因此不推断坐标、不写入条目。
- 名称/标题为空时使用 `Object #<id>` / `Quest #<id>` 作为显示名；不修改上游名称。
- 生成的 0.2.0 数据统计：对象记录 2571 个 ID（2347 个有坐标，8509 个坐标点），
  任务记录 6029 个 ID（1151 个有区域，1270 个区域点），物品 7158 个 ID，
  覆盖 53 张地图；重复 ID 0。
- 未写入游戏客户端安装目录；运行时不联网、不写文件，只使用客户端标准的
  `SavedVariables`。

## 3. 必须保留的署名

- **ForeverDB.net**：`Data from ForeverDB.net (https://foreverdb.net)`。
  这是 ForeverDB.net 数据在 GPL-3.0 第 7(b) 条下的附加署名要求。
- **Questie / QuestieDB**：感谢 Questie 与 QuestieDB 贡献者。
- **Efficient Games**：数据来自 Efficient Games（<https://efficient.games>），
  以 CC BY 4.0 授权。
- **AllTheThings**、**pfQuest**：保留其 MIT 版权与许可声明。
- **Blizzard Entertainment**：《魔兽世界》游戏内容仍归 Blizzard 所有；
  上述数据许可证不授予 Blizzard 内容本身的任何权利。

## 4. 上游来源明细

| 来源 | 上游版本/提交 | 许可证 | 用途 |
|---|---|---|---|
| Waypoint Tracker | 1.6.0，sanjaygbhat | MIT（插件 TOC / `LICENSE.txt`） | 数据格式、WTL1 解析参考；未复制运行时代码 |
| ForeverDB.net addon data | build `1.60.1.71139`，data `2026-12-01.2ac31884` | GPL-3.0 + 第 7(b) 条署名 | `World.lua` 的 NPC/对象/任务事实 |
| QuestieDB | `3d6ad7a607cb17a693858dca58f9e08303402aec` | GPL-3.0（`LICENSE.md`；逐文件声明优先） | `World.lua` 中的 Forever traces/corrections |
| ForeverCore（TrinityCore forever 分支） | `fed11fd51575fec66f5a15aa431d5c22491b6823` | GPL-2.0（`COPYING`） | `World.lua` 中无其他来源时的 creature/gameobject 位置 |
| Efficient Games（EG Link output） | `164bd1e2d89579ada4ee5e2de7e5fd4db684a9f1`、`e0f8585914c134d9cb5d76756bd065b1e3e92ece` | CC BY 4.0 | 社区观察、位置修正与补充 |
| AllTheThings | `1c4d146b518a3c2cda6d2488a27be6e2638d5360` | MIT | 精选对象/任务/位置字面量 |
| pfQuest | `104f35678ca39ab1fb78b655f815cc7016f5e0c8` | MIT | `ReferenceData.lua` 命名引用 |
| VMaNGOS core | DB snapshot commit `1fb4909858f3ac558e06613e223f6d7116a9a8fa` | GPL-2.0 | 上游训练师事实交叉核对；本次导入未使用训练师数据 |
| CMaNGOS Classic-DB | `c33f90b8eeb3f8bacb53d5cbfee45075c80b416c` | GPL-3.0 | 上游训练师事实交叉核对；本次导入未使用训练师数据 |
| salty-max/wow-data | `24c719a76202d2b047392972b5d6770e1fc98a11` | MIT | 上游训练师观察；本次导入未使用 |
| Mapzeroth | commit `1976d4f35e0460fdc587dd8361612a1b98095364`（rebuild） | MIT | Waypoint Tracker 路线/旅行数据；本次导入未使用 |
| Blizzard 客户端数据 | build `1.60.1.70862`（Items/AreaTable） | 游戏内容归 Blizzard 所有 | 物品名称/描述与地图事实 |

上游链接：

- ForeverDB.net：<https://foreverdb.net>
- QuestieDB：<https://github.com/Questie/QuestieDB>
- ForeverCore：<https://github.com/advocaite/TrinityCore>
- Efficient Games：<https://efficient.games>，
  <https://github.com/JIVESCORP/eg-link-output-wowf>
- AllTheThings：<https://github.com/ATTWoWAddon/AllTheThings>
- pfQuest：<https://github.com/shagu/pfQuest>
- VMaNGOS：<https://github.com/vmangos/core>
- CMaNGOS Classic-DB：<https://github.com/cmangos/classic-db>
- salty-max/wow-data：<https://github.com/salty-max/wow-data>
- Mapzeroth：<https://github.com/tr0tsky0/Mapzeroth>

## 5. 许可证文本

### 5.1 Waypoint Tracker（MIT）

```text
MIT License

Copyright (c) 2026 sanjaygbhat

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### 5.2 AllTheThings（MIT）

```text
MIT License

Copyright (c) 2026 AllTheThings WoW Addon

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### 5.3 pfQuest（MIT）

```text
MIT License

Copyright (c) 2017-2021 Eric Mauser (Shagu)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### 5.4 Mapzeroth（MIT，本次导入未使用）

```text
MIT License

Copyright (c) 2026 tr0tsky0

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### 5.5 salty-max/wow-data（MIT，本次导入未使用）

```text
MIT License

Copyright (c) 2026 salty-max

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### 5.6 Efficient Games（CC BY 4.0）

数据来自 Efficient Games（<https://efficient.games>），以
Creative Commons Attribution 4.0 International（CC BY 4.0）授权：
<https://creativecommons.org/licenses/by/4.0/>。
源代码与固定提交：<https://github.com/JIVESCORP/eg-link-output-wowf>。
本次转换保留了上游的选择、结构与玩家贡献观察的署名；《魔兽世界》游戏内容
本身仍归 Blizzard Entertainment 所有，CC BY 4.0 不授予 Blizzard 内容的权利。

### 5.7 GPL-3.0 / GPL-2.0

CollectibleGuide 及本仓库生成的派生数据以 GPL-3.0 分发，完整文本见
[`LICENSE`](LICENSE)。GPL-3.0 官方文本：
<https://www.gnu.org/licenses/gpl-3.0.txt>。

ForeverCore 数据按 GPL-2.0 声明，官方文本：
<https://www.gnu.org/licenses/old-licenses/gpl-2.0.txt>。
CMaNGOS Classic-DB 按其仓库实际许可证 GPL-3.0 记录；VMaNGOS 按 GPL-2.0 记录。
本次导入未使用训练师/VMaNGOS/CMaNGOS 专属数据，仅保留上游声明以满足署名与
可追溯性。

### 5.8 Blizzard Entertainment

World of Warcraft、World of Warcraft: Forever 及其客户端数据、名称、文本、
图标等游戏内容归 Blizzard Entertainment 所有。本插件只做本地 UI 增强，
不修改客户端核心文件、内存或 CASC/Data 内容，也不主张对 Blizzard 内容的
任何额外权利。

## 6. 上游数据包内声明摘录

以下为 `WaypointTracker_Data/THIRD-PARTY-LICENSES.txt` 中与本次导入相关的
关键原文（未改动措辞）：

> ForeverDB.net addon data, build 1.60.1.71139 (data 2026-12-01.2ac31884):
> ... Licensed under the GNU General Public License version 3 with an
> additional attribution term (GPL-3.0 section 7(b)): credit
> "Data from ForeverDB.net (https://foreverdb.net)" where the work lists
> its credits and sources.

> QuestieDB ... Commit 3d6ad7a607cb17a693858dca58f9e08303402aec. GPL-3.0
> (LICENSE.md; per-file notices take priority).

> ForeverCore ... Commit fed11fd51575fec66f5a15aa431d5c22491b6823.
> GPL-2.0 (COPYING).

> EG Link output: World of Warcraft: Forever — Efficient Games ... licensed
> under Creative Commons Attribution 4.0 International (CC BY 4.0).

> All The Things ... MIT License ... Copyright (c) 2026 AllTheThings WoW Addon

> pfQuest ... MIT License ... Copyright (c) 2017-2021 Eric Mauser (Shagu)

> World of Warcraft game content remains the property of Blizzard
> Entertainment. The licence covers Efficient Games' selection, structure,
> compilation and player-contributed observations; it grants no rights in
> Blizzard's content.

完整上游声明见数据包内 `WaypointTracker_Data/THIRD-PARTY-LICENSES.txt`
（ZIP 内路径）；本次生成的 `tools/import_report.json` 记录了来源 ZIP 的
SHA-256、数据构建号与转换统计。
