# BossMeter 变更与验证记录 (CHANGELOG)

本文档记录 `BossMeter` 模组的功能里程碑、主要变更与测试验证状态。

---

## [Unreleased] - 完整国际化（zh/en）、5 秒分桶压缩与体验打磨

- **完整中英文国际化与零硬编码清理**（`core/i18n.lua` / `modinfo.lua` / `modmain.lua` / `metrics/*.lua` / `ui/*.lua` / `core/*.lua` / `tests/`）：
  - 新增 `scripts/bossmeter/core/i18n.lua` 与 `modinfo.lua` `language` 配置项（`auto` 自动跟随客户端语言 / `zh` / `en`）。
  - 服务端数据采集层全面改为语言无关：所有 Boss、武器、护甲、食物、随从、坐骑与 Boss 武器统一存官方 `prefab`、复合键（`mount:<mount>:<saddle>`、`boss_weapon:<boss>:<weapon>`）或语义键（`fire`、`darkness`、`lightning`、`src_*`），彻底移除服务端 `STRINGS.NAMES` 查找、静态 `CAUSE_LABELS` / `SOURCE_ALIASES` / `world_label` 等硬编码中文，并由客户端实时按官方 `STRINGS.NAMES` 渲染实体显示名，实现跨语言联机无缝显示。
  - 全部 UI 文案、奖项、表头、提示与聊天播报均走 `I18n.T`，单测补齐 `tests/test_i18n.lua` 并清理全部测试文件中的硬编码中文断言（312/312 通过）。
- **5 秒分桶序列压缩与全零曲线省略**（`core/session.lua` / `ui/charts/line_chart.lua` / `ui/review_panel.lua` / `net/sync.lua`）：结算时先按 1 秒分辨率计算 `active_dps`，再对时长 >= 6 秒的战斗将 `series` 降采样为 5 秒分桶（`bucket_seconds = 5`）并省略全零玩家曲线，长战战报体积减少 50%–80%。
- **移除冗余指标「护甲耐久损耗 (`armor_loss`)」**（`metrics/init.lua` / `metrics/resource.lua` / `awards.lua` / `review_panel.lua` / `mock_data.lua` / `tests/`）：鉴于常规护甲耐久消耗与「护甲减伤 (`mitigation`)」高度重合且后者更统一（HP 量纲且覆盖格挡与位面/阵营减伤），移除 `armor_loss` 采集钩子、指标注册及「碎甲狂魔」称号；战绩总览与时间线精简为 6 项核心指标并重新均匀分配列宽，同时在「护甲减伤」表头悬停提示中补充口径说明。
- **地上/地下战报统一汇总与跨分片同步**（`session.lua` / `sync.lua` / `modmain.lua` / `review_panel.lua` / `test_sync.lua`）：
  - 为每条战报生成全局唯一 `report_id` 与来源世界元信息（`shard_id` / `world_type` / `world_label`「地上 / 地下」），并在详情副标题中展示来源世界。
  - 新增服务端历史存储与去重逻辑（`Sync.NewServerStore` / `Sync.GetReportId` / `Sync.ExportReportsOldestFirst`），以及 `ShardSyncReport` / `ShardRequestHistory` 跨分片 Shard ModRPC，实现 Master 与 Caves 战报实时双向汇总与自动补齐。
  - 新增 `RequestHistorySync` 服务端 RPC，客户端每次加载/切换世界分片时自动拉取完整战报列表；同时在 Master `world` 挂载 `OnSave` / `OnLoad` 持久化历史战报，确保上下洞穴与重进存档后数据完全一致。
- **图鉴风边框、表头下拉筛选分页、总览防溢出与专注游戏时间轴折线图重构**（`review_panel.lua` / `line_chart.lua` / `native_assets.lua` / `session.lua` / `metrics/init.lua` / `history_query.lua` / `modmain.lua` / `modinfo.lua`）：
  - **外框与图标精简**：面板改用官方图鉴 `TEMPLATES.RectangleWindow` 简洁金边 + 半透明深棕底区别于 Tab 界面；简化列表与详情 Boss 图标去掉多余三层套框；关闭按钮改用矢量交叉 `X` 图标；修复相邻单元格滑动时悬浮卡片偶发消失的问题。
  - **历史列表（8 列 + 4 列筛选 + 分页 + 滑动窗口上限可调）**：标题居中，新增「团队承伤」「团队治疗」两列，在表头集成「Boss / 结果 / 游戏天数 / 参战人数（按玩家）」漏斗下拉筛选与「重置筛选」按钮；每页 7 条分页；`modinfo.lua` 配置项改为「最大保存记录数」（`10/20/30/50(默认)/100/200` 场），历史列表左下角新增局内「上限」快捷设置弹层（支持常用预设与 ±5 微调，范围 `5–500` 场，本地持久化），采用 FIFO 滑动窗口机制（新战报插队首、超出上限或调低上限时自动淘汰最旧记录），并修复 `SeedMockReports` 绕过上限覆写 `store.limit` 的测试偏差。
  - **详情顶栏与战绩总览**：收紧顶栏标题与头像尺寸；修正 `ScrollableList` 按 `math.ceil` 计算行数导致第 8 行溢出面板底边的问题（严格约束为 7 行不越界）；一级 Tab（「战绩总览 / 时间线」）与左侧 7 项指标 Tab 全面改用饥荒原生 `button_carny_long` / `button_carny_xlong` 四态雕花底板（未选中深棕雕花 + 金字、悬停温润铜金 + 1.05x 缩放 + 白字、按下位移 + 压下贴图、选中全亮奶油金底板 + 四角高光 + 纯黑字，历史行叠加官方 `serverlist_listitem_hover.tex` 悬停金框），严格对齐游戏原生交互并支持方向键 `←` / `→` 与 `↑` / `↓` 切换。
  - **时间线（左侧 7 指标 + 游戏时间轴交互折线图）**：将「数据图表」更名为「时间线」，移除与总览重复的柱状图与来源明细；左侧改用竖排 7 项核心指标二级 Tab（支持方向键 `↑` / `↓` 切换，全部 7 项指标启用 `track_timeseries` 采集）；右侧全宽展示交互式游戏时间轴折线图（记录 `start_day_time`，横轴默认按 **5 秒** 间隔聚合采样并对齐 5 秒整倍刻度，超长战斗自动按 5 秒整倍缩放，纵轴自动预留 15% 顶部余量避免峰值顶格，鼠标悬停任意时间段弹出十字准星、高亮节点与该时段即时/累计数值悬浮卡片）。
- **移除界面 DPS 展示**（`review_panel.lua` / `bar_chart.lua`）：鉴于 Boss 战中走位与休整会稀释简单总伤/总时长的 DPS，暂从顶部横幅、总览总伤害列与柱状图移除 DPS 展示，后续参考泰拉瑞亚活跃窗口方案再议。
- **承受伤害通用多信号细分**（`attribution.lua` / `survival.lua` / `metrics/init.lua`）：零单 Boss 硬编码，基于 4 层通用机制自动细分所有原版与模组 Boss 的承伤来源——① 独立实体（召唤物/陷阱/投射物保留独立名称与图标）；② 引擎组件钩子（`Health:DoFireDamage` 识别火焰灼烧、`GroundPounder:DestroyRing/DestroyPoints/GroundPound_Offscreen` 精确捕获含外环延迟在内的震地冲击）；③ 攻击载荷（独立命名武器/投射物与 `electric`/`fire` 属性刺激）；④ Boss StateGraph 通用语义分类（震地冲击/飞跃重压/连击/远程技能/冲锋突袭/撕咬/横扫重击/范围技能/普通与暴怒普攻，未命中则优雅回退 Boss 原名）。
- **模组物品/Boss 图标兼容与悬浮卡片定位修复**（`session.lua` / `native_assets.lua` / `review_panel.lua`）：战报新增去重 `source_icons` 图标元信息（含老模组 `inventoryitem.atlasname`/`imagename` 与 `prefab`），Boss 图标增加小地图图标回退（`GetMinimapAtlas`）；修复总览图文悬浮卡片跨分辨率漂移问题，改用面板本地精确锚点坐标（0 像素漂移）。
- **总览表头图标化 + 双向排序 + 单元格图文悬浮明细**（`review_panel.lua` / `native_assets.lua`）：移除底部 7 枚重复图标栏与选人步骤；7 个核心指标表头改用官方图鉴图标（护甲耐久损耗更换为 `icon_wrench.tex` 扳手）并配经典双向排序箭头（单列升/降序切换）；鼠标直接悬停任意玩家单元格弹出自定义图文悬浮卡片，每条武器、护甲、食物、药品、随从与 Boss 来源均自动匹配游戏原生物品/图鉴 Logo（图表页右侧 Top 明细同步加图标）。
- **多人滚动列表支持**（`review_panel.lua` / `bar_chart.lua` / `line_chart.lua`）：历史列表、总览计分板、柱状图与图表页右侧明细均接入官方 `ScrollableList`（`GOLD` 风格，拦截滚轮防止误缩放镜头），折线图图例支持双行显示；`mock_data.lua` 扩展至 10 名角色便于测试多人滚动。
- **战后高光称号系统**（`core/awards.lua` / `review_panel.lua`）：根据 7 项指标计算「输出核心 / 铜墙铁壁 / 战地医官 / 抗压先锋 / 灵魂常客 / 碎甲狂魔 / 干饭大王」高光称号，以小图标展示在玩家头像旁，鼠标悬停显示称号名称与具体数值。

---

## [0.1.2] - 7 项核心指标完善与饥荒原生风 LoL 结算 UI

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

- **纯 Lua 单元测试**：`/usr/local/bin/luajit tests/run_tests.lua` — **163 passed, 0 failed**（覆盖 `test_registry_metrics`、`test_session`、`test_serializer`、`test_collectors`、`test_awards`、`test_history_query`）。
- **本地联机 MVP**：已通过 `mods/BossMeter` 在《饥荒联机版》本地环境及 `oci-dev` 测试服跑通。
- **待验证项**：7 项指标修复后的 `oci-dev` 实机验证、多人洞穴（Master + Caves 双分片）跨世界联机稳定性。
