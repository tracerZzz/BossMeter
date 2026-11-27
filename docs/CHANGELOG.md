# BossMeter 变更与验证记录 (CHANGELOG)

本文档记录 `BossMeter` 模组的功能里程碑、主要变更与测试验证状态。

---

## [Unreleased] - 7 项核心指标完善与饥荒原生风 LoL 结算 UI

- **精简正方形可拖动 HUD 录制图标、K 键开关与全局聊天提醒**（`hud_indicator.lua` / `modinfo.lua` / `modmain.lua` / `sync.lua`）：Boss 图标框改为官方 `inv_slot.tex` 正方形边框以贴合图鉴贴图，配合右上角 `REC` 标识，支持左键拖动持久化与右键重置；`modinfo.lua` 新增 `hud_position`（默认右上角避开史诗血量条）、默认快捷键改为 `K` 并彻底移除战后自动弹窗；开战与战报产出时服务端通过 `TheNet:SystemMessage` 发送全局聊天提醒。
- **历史战报列表、游戏天数与精装 LoL 双视图面板**（`review_panel.lua` / `line_chart.lua` / `session.lua` / `native_assets.lua`）：会话记录自动保存游戏内起止天数（`start_day` / `end_day`）；新增「战报历史列表」首页供玩家挑选历史场次进入详情；顶部列表/翻页/关闭全部改用图标按钮（悬停显字）；修复「战绩总览 / 数据图表」Tab 选中高亮态；总览底部补齐全部 7 项核心指标官方图标胶囊（含死亡幽灵图标）；图表页卡片化重做并支持点击折线图玩家图例显隐对应曲线。
- **护甲减伤与耐久损耗修复**（`support.lua` / `resource.lua` / `metrics/init.lua`）：移除 DST 中不存在的 `armordamage` 玩家事件监听，改为通过 `AddComponentPostInit("inventory")` 包装 `Inventory:ApplyDamage` 统计物理/位面/抵抗装备减伤（`mitigation`，多件护甲按吸收权重分摊，并将该指标归类调整至「生存承伤」页签），并通过 `AddComponentPostInit("armor")` 包装 `Armor:TakeDamage` 统计真实耐久损耗（`armor_loss`，自动忽略 `indestructible` 护甲）。
- **治疗道具消耗与队友治疗归属**（`resource.lua` / `support.lua`）：移除无效的 `onuseitem` 监听，改为包装 `Healer:Heal(target, doer)` 统计成功使用的治疗道具消耗（`consumables_used`）并透传治疗者上下文至 `healthdelta`；`oneat` 同步支持队友喂食者（`feeder`）归属；`healing_done` 按 `(newpercent - oldpercent) * maxhealth` 计算真实有效回血，消除满血溢出虚高。
- **伤害输出与承伤精确化**（`damage.lua` / `survival.lua`）：通过 `AddComponentPostInit("combat")` 包装 `Combat:GetAttacked_Internal` 提供同步攻击上下文，解决 `healthdelta` 先于 `attacked` 触发导致的首刀武器缺失与切武器归属错位，并钳位斩杀溢出伤害；`damage_taken` 优先取 `damageresolved`（排除骑牛转移与角色减伤虚高），同时捕获非攻击路径的火焰/环境掉血且避免重复统计。
- **击杀时序与防重复战报修复**（`damage.lua` / `metrics/init.lua`）：适配 DST 中 `death` 早于 `healthdelta` / `attacked` 触发的事件顺序，延迟到致命一击 `healthdelta` 记录完毕后再结算 `victory`（配 `DoTaskInTime(0)` 兜底），并禁止已死亡 Boss 重建会话，彻底消除「击杀 + 消失」双战报及最后一刀漏统计问题。
- **归属链与来源本地化**（`attribution.lua`）：扩展 `ResolvePlayer` 支持投射物（`projectile.owner`、`complexprojectile.attacker`）归属；`GetSourceName` 支持通过 `STRINGS.NAMES` 与常见环境原因映射显示本地化中文名。

---

## [0.1.1] - 统一品牌与项目更名为 BossMeter

- **模组与仓库更名**：模组名称、GitHub 仓库（`tracerZzz/BossMeter`）、公共全局接口（`GLOBAL.BossMeter`）、RPC 命名空间（`BossMeter`）、模块目录（`scripts/bossmeter/`）及 UI 文案统一更名为 `BossMeter`。

---

## [0.1.0] - 统计边界定型与核心 MVP

### 统计边界定型与修复
- **超时与续期边界**：`PruneTimeouts` 改用 `session.last_activity_time` 作为 `timeout` 结束时间；新增 `touch_activity` 与 `combat_interaction` 控制，确保吃食物、回血、护甲消耗等非战斗行为不无限续期脱战计时，并在 5 秒轮询中对仍有玩家仇恨目标的 Boss 调用 `TouchSession`。
- **参战范围与多 Boss 隔离**：在 `attribution.lua` 新增 `ResolveRelevantBoss`（40 码距离 + 直接战斗交互判定），隔离未参战的基地/远距离玩家并防止多 Boss 归因串台。
- **多 Boss HUD 与微战报过滤**：`BossState` RPC 携带 `boss_id`，客户端通过 `active_bosses` 集合维护 HUD 状态；新增 `Sync.ShouldBroadcastReport` 过滤路过擦边产生的无效 `timeout` / `despawn` 微战报。

### 核心 MVP 模块
- **配置与入口**：`modinfo.lua`（5 项联机配置）、`modmain.lua`（双端初始化与 `GLOBAL.BossMeter` 暴露）。
- **核心引擎**：`registry.lua`、`session.lua`、`collector.lua`、`serializer.lua`。
- **4 大类采集器**：`damage.lua`、`survival.lua`、`support.lua`、`resource.lua` 及 `attribution.lua`。
- **网络与 UI**：`sync.lua`（`BossState` + `SyncChunk` 分片推送）、`hud_indicator.lua`、`review_panel.lua`、`bar_chart.lua`、`line_chart.lua`。

---

## 验证状态

- **纯 Lua 单元测试**：`/usr/local/bin/luajit tests/run_tests.lua` — **83 passed, 0 failed**（覆盖 `test_registry_metrics`、`test_session`、`test_serializer`、`test_collectors`）。
- **本地联机 MVP**：已通过 `mods/BossMeter` 在《饥荒联机版》本地环境及 `oci-dev` 测试服跑通。
- **待验证项**：7 项指标修复后的 `oci-dev` 实机验证、多人洞穴（Master + Caves 双分片）跨世界联机稳定性。
