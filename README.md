# BossMeter

**BossMeter** is a lightweight, DST-native Boss fight analytics and post-combat review mod for **Don't Starve Together**.

[中文说明](#中文说明) | [English](#english)

---

<a id="中文说明"></a>
## 中文说明

### 核心特性

- **6 项核心战斗指标**
  - **伤害输出 (`damage_total`)**：精确统计对 Boss 的真实伤害（自动钳位斩杀溢出）、伤害占比与**活跃 DPS**（按 5 秒连续命中间隔计算），支持武器、投射物、随从（阿比盖尔/暗影决斗者等）、坐骑+鞍具（如皮弗娄牛 + 战争鞍）细分。
  - **承受伤害 (`damage_taken`)**：基于 `damageresolved` 与 `Health:DoFireDamage` 精确统计 Boss 攻击、召唤物、火焰/环境伤害，排除骑牛转移与重复计数。
  - **护甲/坐骑减伤 (`mitigation`)**：统计物理护甲、位面/阵营减伤、抵抗装备与坐骑替抗吸收量，多件装备按吸收权重分摊。
  - **死亡次数 (`deaths`)**：统计战斗中阵亡次数与致死来源。
  - **治疗/回血 (`healing_done`)**：按有效回血量统计（自动钳位满血溢出），支持队友使用药膏/喂食归属与旺达怀表回溯。
  - **消耗品与大厨增益 (`consumables_used`)**：统计战斗中消耗的食物与治疗道具，并在悬浮提示中展示生效的沃利大厨增益（辣椒粉 / 蒜粉 / 羊冻）。
- **饥荒原生风战报回顾面板**
  - **历史战报列表**：8 列汇总 + 表头下拉筛选（Boss / 结果 / 游戏天数 / 参战玩家）+ 分页，由服主 `history_limit` 统一控制 FIFO 滑动窗口容量。
  - **战绩总览**：图鉴图标表头双向排序、单元格悬浮图文明细（自动匹配原版与模组物品图标）、战后高光称号徽章（输出核心 / 铜墙铁壁 / 战地医官 / 抗压先锋 / 灵魂常客 / 干饭大王）。
  - **交互式游戏时间轴折线图**：5 秒分桶压缩传输、支持点击图例显隐玩家曲线、悬停查看即时/累计数值、标记脱战恢复区间（180 秒脱战重开合并窗口）。
- **跨分片汇总与持久化**
  - Master 与 Caves 双向实时同步战报并随世界存档持久化；摘要增量同步 + 详情按需拉取，大服低带宽占用。
- **完整中英文国际化 & 局内个人设置**
  - 服务端数据 100% 语言无关，客户端实时按游戏官方 `STRINGS.NAMES` 渲染所有 Boss、武器、护甲、食物与坐骑名称；
  - 面板右上角提供**个人设置**弹窗，每个玩家可在不依赖服主的情况下独立覆盖 **界面语言 / 面板快捷键 / REC 录制图标 / 本地聊天栏提醒**，实时生效。
- **特殊 Boss 完整兼容**
  - 支持克劳斯一阶段复活合并二阶段、梦魇疯猪 / 拾荒疯猪 / 大霜鲨 `minhealth` 投降判胜，以及可选是否记录常见高频小 Boss（树精守卫、蜘蛛女王、座狼等）。

### 默认操作

- **打开 / 关闭面板**：默认按 `K` 键（可在面板右上角个人设置或 `modinfo` 中修改）
- **关闭面板**：`Esc`、右键空白处或点击面板外区域
- **快捷导航**：鼠标位于面板内时，方向键 `←` / `→` 切换页签或翻页，`↑` / `↓` 切换时间线指标
- **战斗录制图标（REC）**：战斗中自动显示，支持左键拖动保存位置、右键重置默认位置

### 模组配置项（`modinfo.lua`）

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `language` | `auto` | 默认界面语言（`auto` 跟随游戏 / `zh` / `en`；客户端可在面板内独立覆盖） |
| `hud_indicator` | `true` | 战斗中是否显示精简 REC 录制图标（客户端可独立覆盖） |
| `toggle_key` | `KEY_K` | 默认面板快捷键（`K` / `F8` / `F9` / `F10` / `B` / `P`；客户端可独立覆盖） |
| `hud_position` | `top_right` | REC 录制图标默认停靠位置 |
| `history_limit` | `50` | 服务端最多保留的历史战报数量（`10` / `20` / `30` / `50` / `100` / `200`） |
| `combat_timeout` | `30` | 脱战超时秒数（`15` / `30` / `60`） |
| `include_minibosses` | `true` | 是否记录常见高频小 Boss（树精守卫、蜘蛛女王、座狼等） |
| `chat_notices` | `true` | 开战与战报产出时是否在本地聊天栏提醒（客户端可独立覆盖） |

### 外部模组扩展 & 开发文档

- 外部模组自定义指标 API：[docs/api.md](docs/api.md)
- 总体架构与同步协议：[docs/architecture.md](docs/architecture.md)
- 统计边界规范：[docs/session_boundaries.md](docs/session_boundaries.md)
- 变更日志：[docs/CHANGELOG.md](docs/CHANGELOG.md)

### 测试与打包

```bash
# 运行纯 Lua 单元测试（需安装 luajit）
luajit tests/run_tests.lua

# 导出纯净的 Steam 创意工坊发布包至 dist/BossMeter/
bash tools/package_release.sh
```

---

<a id="english"></a>
## English

### Highlights

- **6 Core Combat Metrics**:
  - **Damage (`damage_total`)**: Overkill-clamped Boss damage, team share, **Active DPS** (5-second continuous-hit window), and full breakdown across weapons, projectiles, minions (Abigail, Shadow Duelists, etc.), and mounted combat (`Beefalo (War Saddle)`).
  - **Damage Taken (`damage_taken`)**: Accurate incoming damage from Bosses, minions, fire (`Health:DoFireDamage`), and environmental hazards without double counting.
  - **Mitigation (`mitigation`)**: Physical armor, planar/alignment defense, resistance gear, and mount-redirected damage absorption.
  - **Deaths (`deaths`)**: Player deaths and fatal sources during the Boss fight.
  - **Healing (`healing_done`)**: Overheal-clamped effective healing with teammate attribution (poultices, feeding, Wanda OldAger).
  - **Consumables & Warly Buffs (`consumables_used`)**: Food and healing items used, plus active Warly combat food buffs (Chili Flakes, Garlic Powder, Volt Goat Chaud-Froid).
- **DST-Native Review Panel**:
  - Filterable, paginated 8-column history list with server-owned FIFO `history_limit`.
  - Sortable overview scoreboard with official game icons in hover tooltips and highlight awards (*Top DPS*, *Iron Wall*, *Field Medic*, *Frontline*, *Frequent Ghost*, *Big Eater*).
  - Interactive game-time timeline chart with 5-second bucket compression, clickable player legends, hover crosshair, and out-of-combat pause bands (180-second resume window).
- **Cross-Shard Sync & Persistence**:
  - Real-time Master ↔ Caves report sync, world save persistence (dirty-cached `OnSave`), summary-only incremental sync, and on-demand full detail fetching with server RPC rate limiting.
- **Full `zh` / `en` Localization & Per-Client Preferences**:
  - Language-neutral server storage with client-side resolution via official DST `STRINGS.NAMES`.
  - Built-in **Preferences** popup in the panel header so each player can independently override language, hotkey, REC badge visibility, and local chat notices on any server.
- **Special Boss Compatibility**:
  - Merges Klaus phase 1 & unchained phase 2 into a single report, detects `minhealth` surrender victories (Nightmare Werepig, Scavenger Werepig, Frostjaw), and supports toggling frequent mini-bosses.

### Controls

- **Toggle Panel**: `K` by default (customizable per-client inside the panel Preferences popup)
- **Dismiss Panel**: `Esc`, right-click, or click outside
- **Keyboard Navigation**: `←` / `→` switch tabs or flip history pages; `↑` / `↓` switch timeline metrics
- **REC Badge**: Drag with left-click to reposition (saved locally), right-click to reset

### Documentation & Development

- External Mod Extension API: [docs/api.md](docs/api.md)
- Architecture & Sync Protocol: [docs/architecture.md](docs/architecture.md)
- Session Boundaries Spec: [docs/session_boundaries.md](docs/session_boundaries.md)
- Changelog: [docs/CHANGELOG.md](docs/CHANGELOG.md)

```bash
# Run unit tests (requires luajit)
luajit tests/run_tests.lua

# Build clean Steam Workshop release directory in dist/BossMeter/
bash tools/package_release.sh
```

## License

[MIT](LICENSE) © 2026 tracerZzz
