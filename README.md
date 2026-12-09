# wow-plugin

本仓库收录面向《魔兽世界：无限》（WoW: Forever）国服官方客户端（wowf 1.60.1.71309 / Interface `16001`）的自研插件，后续会持续扩充更多插件。每个插件独立成目录，并维护自己的 README、源码、测试与发布包。

## 插件列表

| 插件 | 功能简介 | 当前版本 | 详细说明 |
|---|---|---|---|
| TaskTrackingSort | 默认任务追踪器排序增强：当前地图任务优先；组内按难度颜色 灰 → 绿 → 黄 → 橙 → 红 排序；飞行/跑图跨区域后自动重排。 | 0.1.2（离线测试通过，待 16001 实机验证） | [task-tracking-sort/README.md](task-tracking-sort/README.md) |

## 目录结构

```text
wow-plugin/
├── README.md                  # 仓库主页（本文件）
└── task-tracking-sort/        # 插件独立子目录
    ├── README.md              # 插件详细说明：功能、安装、命令、验证与版本记录
    ├── TaskTrackingSort/      # 插件本体（复制/解压到 AddOns）
    │   ├── TaskTrackingSort.toc
    │   └── *.lua
    ├── docs/
    │   └── DESIGN.md          # 技术方案与验收设计
    ├── tests/                 # 离线 Lua 5.1 测试
    └── dist/
        └── TaskTrackingSort-0.1.2.zip
```

后续新增插件时，在仓库根目录建立新的独立子目录即可，例如 `new-plugin/`，并在上方插件列表中登记。

## 安装与升级

本仓库不会写入任何游戏安装目录；安装、升级和卸载均由用户手动完成。

### 首次安装

1. 下载或解压插件的发布包，将压缩包内的插件文件夹放到 `_forever_/Interface/AddOns/` 下。
   - macOS 默认路径：`/Applications/World of Warcraft/_forever_/Interface/AddOns/`
   - Windows 默认路径：`...\_forever_\Interface\AddOns\`
2. 确认最终目录结构为 `AddOns/<插件名>/<插件名>.toc`。以 TaskTrackingSort 为例：`AddOns/TaskTrackingSort/TaskTrackingSort.toc`。
3. 启动游戏，在角色选择界面的「插件」列表中确认插件已启用。
4. 进入游戏后执行 `/reload`；首次登录时插件也可能已直接生效。

### 升级

1. 退出游戏。
2. 删除 `AddOns/` 下对应的旧插件目录。
3. 解压新版发布包，保持 `AddOns/<插件名>/<插件名>.toc` 结构。
4. 重新进入游戏并执行 `/reload`。

升级时先删除旧目录是为了避免旧版本残留文件混入；`SavedVariables` 由客户端标准机制保存，不影响按上述步骤升级。

## 合规与安全

- 本仓库插件只做符合官方插件政策的本地 UI 增强，不包含自动化、外挂、RMT、修改核心文件或内存等违规功能。
- 插件文件仅位于自身插件目录，不修改客户端核心文件，也不改动 CASC/Data、WTF 等其他客户端文件。
- 删除对应插件目录即可完全恢复客户端默认行为；如自行删除客户端生成的 `SavedVariables`，也不影响默认功能。
- 安装前请自行核对发布包与目录结构；本仓库不代用户写入游戏安装目录。

## 新增插件约定

1. 每个插件使用独立子目录，不与其它插件的源码或发布包混放。
2. 子目录必须包含该插件自己的 `README.md`，至少说明功能、安装方式、使用命令、版本与验证状态。
3. 插件本体保持 `AddOns/<插件名>/<插件名>.toc` 的可直接安装结构；测试、设计文档与发布包建议分别放在 `tests/`、`docs/`、`dist/`。
4. 新增插件后，在根 README 的「插件列表」中补充一行，并链接到该插件的 README。
