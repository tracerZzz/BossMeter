# AGENTS.md

本文件用于约束本仓库（`BossMeter`）的 AI 辅助开发规范与工程约定。

## 1. 文档维护约定 (`docs/`)

- `docs/` 目录仅用于沉淀**面向项目本身的持久设计、规范与当前生效状态**，不按 AI 会话堆砌一次性的 `plan` 或 `walkthrough` 文件。
- `docs/` 当前维护 4 份核心文档：`docs/architecture.md`（总体架构）、`docs/session_boundaries.md`（统计边界规范）、`docs/api.md`（外部扩展 API）、`docs/CHANGELOG.md`（变更与验证记录）。
- 每次代码变更若涉及架构、公共 API、配置项或统计边界的调整，应同步更新 `docs/` 下对应的现有文档，保持文档与代码现状一致。

## 2. 核心统计边界约束

改动采集器（`scripts/bossmeter/metrics/`）、会话管理（`scripts/bossmeter/core/session.lua`）或网络同步（`scripts/bossmeter/net/sync.lua`）时，需遵守以下边界：

- **参战隔离**：玩家侧指标（承伤、治疗、护甲、消耗品）必须通过 `Attribution.ResolveRelevantBoss` 判定归属（40 码内或存在直接战斗交互），禁止无条件归入全服最近活跃 Boss。
- **脱战续期**：仅对 Boss 造成伤害、Boss 直接攻击玩家、以及 Boss `combat.target` 仍为玩家时续期 `last_activity_time`；纯玩家侧回血、吃东西、护甲损耗等传入 `{ touch_activity = false }`。
- **超时时长**：`timeout` 结束时的 `end_time` 必须取 `session.last_activity_time`，不得把脱战等待时间计入战斗时长。
- **多 Boss 与微战报**：`BossState` 须携带 `boss_id`；`timeout` / `despawn` 战报需经过 `Sync.ShouldBroadcastReport` 过滤。

## 3. 验证要求

- 任何核心逻辑或采集/同步逻辑改动后，必须运行纯 Lua 单元测试并确保全部通过：
  ```bash
  /usr/local/bin/luajit tests/run_tests.lua
  ```
- 若新增/修改了边界规则或核心流程，需在 `tests/` 中补充对应单元测试。
- 部署脚本 `./tools/deploy.sh` 已内置**本地单测并先于同步执行**，部署前**无需单独再跑一遍** `run_tests.lua`；仅调 UI 时用 `./tools/deploy.sh --local` 快速通道（单测 + 同步本机游戏目录，不推 `oci-dev`、不重启服务端）。

## 5. 减少重复开销的工作约定

- 官方源码（`../dst_scripts/scripts/`）中查到的、会被反复用到的 UI 接口结论（如 `widgets/redux/templates.lua`、`scrollablelist` 的用法），应沉淀到 `docs/` 对应文档，避免后续会话重复通读几千行源码。
- `docs/CHANGELOG.md` 在一个功能做完后一次性更新，不要每个小改动都编辑一次。
- 一个独立功能 commit 后，建议新开会话继续，避免上下文累积过大。

## 4. 本地开发环境与 DST 官方源码查阅约定

- **推荐本地工具链**：本机安装 `luajit`（运行 `tests/run_tests.lua` 单测），IDE（Antigravity IDE / VS Code / Cursor）安装扩展 `sumneko.lua`（已在 `.vscode/extensions.json` 中声明推荐，自动读取根目录 `.luarc.json`）。
- **DST 官方源码参考**：如需核对《饥荒联机版》原生组件（`components/`）、Boss（`prefabs/`）、UI（`widgets/`、`screens/`）或事件签名，优先查阅与本仓库同级的 `../dst_scripts/scripts/`（已在 `.luarc.json` 中配置为 `workspace.library`，不纳入 Git 仓库）。
- 若新设备尚未准备该目录，可从本机 Steam 客户端的 `Don't Starve Together/.../data/databundles/scripts.zip` 解压至 `../dst_scripts/`。

## 5. UI 视觉与原生交互动画约定 (`scripts/bossmeter/ui/`)

- **按钮交互对齐游戏原生效果**：界面中所有按钮、页签（Tab）、翻页控件与可交互元素的正常态、悬停态（Hover）、按下态（Down）、选中态（Selected）、禁用态（Disabled）、缩放/点击位移及交互音效，须统一对齐《饥荒联机版》原生 UI 控件实现（参考 `../dst_scripts/scripts/widgets/redux/templates.lua` 与 `widgets/imagebutton.lua`），避免低对比度纯色块或无反馈的静态按钮。
  - **操作按钮**：优先使用 `TEMPLATES.StandardButton`（`button_carny_long` / `button_carny_square` 原生四态贴图）。对 `ForceImageSize` 按钮设置悬停缩放时，**严禁在 `ForceImageSize` 之后调用 `SetNormalScale()` / `SetFocusScale()`**（该方法会直接把 `self.image` 重设为原始 1.0 贴图尺寸导致巨图爆炸），应直接赋值 `btn.ignore_standard_scaling = true`、`btn.scale_on_focus = false`、`btn.normal_scale = {1,1,1}`、`btn.focus_scale = {1.06,1.06,1}` 后再调用 `ForceImageSize(w, h)`；同时确保禁用态文字在深色禁用贴图上保持清晰对比度。
  - **页签（Tab）与侧栏选项**：严禁使用 `square.tex` 方框叠加在手绘原生边框下（会产生尖锐直角穿帮）；应直接基于官方 `images/global_redux.xml` 的 `button_carny_long` / `button_carny_xlong` 四态雕花底板（未选中 `_disabled.tex` + `UICOLOURS.GOLD_CLICKABLE`、悬停 `_normal.tex` + 1.05x 缩放 + `UICOLOURS.WHITE`、按下 `_down.tex` + `clickoffset`、选中 `_hover.tex` 亮金底板 + `UICOLOURS.BLACK` 黑字；图鉴 `icon_*.tex` 与角色头像本身自带深色圆形描边，选中态直接保留原色，严禁额外叠套 `circle.tex` 底托或用极深 `SetTint` 乘法压暗导致图标重影或发黑），或官方 `images/frontend_redux.xml` 的 `list_tabs_*` / `serverlist_listitem_hover.tex`。因 `ImageButton:OnSelect()` 切换贴图时不会重算尺寸，须在 `SetOnSelect` 中显式调用 `image:ScaleToSize(w, h)`；同时**禁止对 `blank.tex` 调用 `ForceImageSize` 后再挂载 `UseFocusOverlay` 或 `Select()`**（否则极小的 `blank.tex` 放大倍率会传递到叠加层引发全屏巨图）。
  - **图标/箭头按钮**：优先选用官方多态贴图（如 `arrow2_left/right` 四态贴图）并保留悬停态贴图切换与缩放动画；按钮内部装饰性图标与文字须显式调用 `SetClickable(false)`，避免拦截点击或引起焦点抖动。
  - **悬浮卡片与点击防竞态**：若按钮有自定义文本并同时调用 `SetHoverText`，应避免触发 `Widget:SetHoverText` 在非空 `btn.text` 上生成拦截点击的子覆盖层；共享自定义悬浮卡片须记录归属并在 `OnLoseFocus` 校验归属，防止 DST 焦点切换时序导致卡片误关。
  - **窗口外框**：优先使用官方 `TEMPLATES.RectangleWindow` 等原生图鉴风九宫格边框并保持内容区适度半透明。
