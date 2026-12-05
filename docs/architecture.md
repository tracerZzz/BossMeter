# BossMeter 模组架构设计

本文档描述《饥荒联机版》（DST）Boss 战数据统计与可视化模组 **`BossMeter`** 当前生效的总体架构、核心模块与目录结构。

---

## 1. 核心能力与统计维度

1. **4 大统计类别 / 6 项核心指标**：
   - **伤害输出（`damage`）**：`damage_total`（总伤害、占比、5 秒连续窗口活跃 DPS、武器/投射物/随从/坐骑+鞍具来源归属及时间轴趋势）。
   - **生存承伤（`survival`）**：`damage_taken`（Boss 本体/随从/火焰/环境承伤细分）、`mitigation`（物理护甲、位面/阵营、抵抗装备及坐骑替抗吸收量）、`deaths`（阵亡次数与致死来源）。
   - **辅助治疗（`support`）**：`healing_done`（有效回血，钳位满血溢出，支持队友药膏/喂食与旺达怀表归属）。
   - **资源消耗（`resource`）**：`consumables_used`（食物与治疗道具消耗，并附带沃利大厨增益标签展示）。
2. **双态 UI 与客户端个人设置**：
   - **战斗中**：显示精简可拖动的正方形「Boss 图鉴图标 + REC」录制角标（`hud_indicator.lua`），默认停靠右上角避开史诗血量条，支持左键拖动持久化与右键重置；开战与战报产出时由客户端按本地语言与本地快捷键写入本地聊天栏（`ChatHistory:OnSystemMessage`）。
   - **战后**：默认不自动弹窗，按快捷键（默认 `K`）呼出图鉴风半透明金边回顾面板（`review_panel.lua`）：支持 8 列历史列表（表头 4 列下拉筛选 + 分页）、战绩总览（6 枚图标表头双向排序 + 单元格图文悬停明细 + 战后高光称号勋章）、交互式游戏时间轴折线图（5 秒分桶曲线 + 脱战恢复区间标记 + 点击图例显隐）以及顶栏「个人设置」弹窗（本地独立覆盖界面语言、快捷键、REC 图标与聊天提醒开关并实时生效）。
3. **跨语言联机架构**：
   - 服务端所有采集器只存储语言无关的官方 `prefab`、复合键（`mount:<mount>:<saddle>`、`boss_weapon:<boss>:<weapon>`）或语义键（`fire`、`darkness`、`lightning`、`src_*`）。
   - 客户端在渲染时按自身游戏语言实时查官方 `STRINGS.NAMES` 解析实体与物品名称，模组自有 UI 文案走 `i18n.lua` 的 `zh` / `en` 词典。

---

## 2. 技术选型与数据流

- **采集阶段（服务端内存）**：战斗期间所有事件采集与每秒时间桶采样仅在服务端内存中完成，不进行高频网络同步；结算时先以 1 秒分辨率计算 `active_dps`，再对时长 `>= 6` 秒的战斗降采样为 5 秒分桶（`bucket_seconds = 5`）并省略全零玩家曲线。
- **状态心跳（`BossState` RPC）**：会话开始/暂停/结束时向客户端发送轻量状态通知，驱动 HUD 录制角标与本地开战提醒；携带 `boss_id` 以支持多 Boss 同场，迟到或切分片玩家同步历史时自动补发活跃状态。
- **战后结算与增量同步（`SyncChunk` / `RequestHistorySync` / `RequestReportDetail` / `DetailUnavailable`）**：
  - 实时产出的战报经 `Sync.ShouldBroadcastReport` 过滤后，使用无 `loadstring` 依赖的 JSON 编解码器（`serializer.lua`）序列化并按 4096 字节分片推送给客户端；`Reassembler` 内置 60 秒超时与容量淘汰清理。
  - 客户端进服/切换分片时通过 `RequestHistorySync` 仅增量拉取缺失战报的轻量摘要（`known_ids` 上限 500，按帧节流发送），打开具体详情时通过 `RequestReportDetail` 按需拉取完整时间轴与来源明细（若已被服务端 FIFO 淘汰则返回 `DetailUnavailable`）。
  - 服务端对 `RequestHistorySync`（3 秒冷却 + 16 KB 上限）与 `RequestReportDetail`（0.5 秒冷却 + 128 字节上限）实施按玩家限流与入参长度校验。
- **跨分片汇总与持久化（Master <-> Caves）**：Master 与 Caves 各自采集本地 Boss 战，携带全局唯一 `report_id` 与 `world_type`（`master` / `caves`），通过 `ShardSyncReport` / `ShardRequestHistory` 双向汇总，并由 Master 随 `world` 存档持久化（`Sync.SerializeServerStore` 使用脏标记缓存 JSON）。

---

## 3. 工程目录结构

```text
BossMeter/
├── AGENTS.md                       # 仓库开发规范与核心边界约束
├── LICENSE                         # MIT 开源协议
├── README.md                       # 中英双语项目说明
├── modinfo.lua                     # 模组元信息与联机配置项
├── modmain.lua                     # 双端入口：注册 RPC、加载模块与客户端交互绑定
├── modicon.xml / modicon.tex       # 模组图标图集与 KTEX 贴图
├── docs/
│   ├── architecture.md             # 总体架构与目录结构（本文档）
│   ├── session_boundaries.md       # 统计开始、续期、归因与结束边界规范
│   └── CHANGELOG.md                # 开源变更记录
├── scripts/
│   └── bossmeter/
│       ├── core/
│       │   ├── registry.lua        # 指标注册表与分类管理
│       │   ├── session.lua         # 会话状态机、180s 脱战恢复、活跃 DPS 与 5s 分桶聚合
│       │   ├── collector.lua       # 核心采集门面 (Collector)
│       │   ├── serializer.lua      # JSON 编解码器与带超时清理的 RPC 分片重组器
│       │   ├── i18n.lua            # zh/en 词典与官方 STRINGS.NAMES 名称解析
│       │   ├── client_prefs.lua    # 客户端本地个人设置与持久化
│       │   ├── awards.lua          # 战后高光称号计算
│       │   ├── history_query.lua   # 历史列表筛选与分页切片
│       │   └── mock_data.lua       # 本地控制台按需懒加载的模拟战报生成器
│       ├── metrics/
│       │   ├── init.lua            # 内置指标注册、特殊 Boss 生命周期与服务端钩子总入口
│       │   ├── attribution.lua     # 玩家/随从/武器/大厨增益归属与参战 Boss 判定
│       │   ├── damage.lua          # 伤害输出与来源归因采集器
│       │   ├── survival.lua        # 承伤（含火焰/骑牛转移）与阵亡采集器
│       │   ├── support.lua         # 有效治疗与护甲减伤采集器
│       │   └── resource.lua        # 食物与治疗道具消耗采集器
│       ├── net/
│       │   └── sync.lua            # 客户端/服务端/跨分片 ModRPC 同步、限流与存档缓存
│       └── ui/
│           ├── charts/
│           │   ├── bar_chart.lua   # 横向柱状图 Widget
│           │   └── line_chart.lua  # 游戏时间轴交互折线图 Widget
│           ├── native_assets.lua   # DST 官方图鉴图标、名称解析与原生装饰辅助
│           ├── hud_indicator.lua   # 可拖动、持久化位置的战斗中录制角标
│           └── review_panel.lua    # 历史列表、战绩总览、时间线与个人设置弹窗
├── tests/
│   ├── run_tests.lua               # 纯 Lua 单元测试入口
│   ├── real/engine_shim.lua        # DST 原生组件测试垫片
│   ├── scenario.lua                # 多人/多 Boss 场景回放框架
│   └── test_*.lua                  # 核心引擎、采集器、同步、国际化、场景与发布回归测试
└── tools/
    ├── package_release.sh          # 导出纯净 Steam 创意工坊发布包脚本
    └── BossMeterSelfTest/          # 开发期游戏内自动化实机测试辅助模组
```
