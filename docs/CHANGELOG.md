# Changelog

All notable changes to **BossMeter** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [1.0.0]

### Added
- **Full Internationalization (`zh` / `en`) & Per-Client Preferences**:
  - Added `scripts/bossmeter/core/i18n.lua`, `scripts/bossmeter/core/client_prefs.lua`, and `language` / `chat_notices` mod options.
  - Server-side collectors store language-neutral keys (`prefab`, `mount:<mount>:<saddle>`, `boss_weapon:<boss>:<weapon>`, `fire`, `darkness`, `lightning`, `src_*`), while clients dynamically resolve all entity, item, mount, and Boss display names from DST's official `STRINGS.NAMES`.
  - Added an in-panel **Preferences** popup so each player can independently override UI language, panel hotkey, in-combat REC badge visibility, and local chat notices (applied immediately and persisted locally, inheriting server defaults when unset).
  - Moved fight start/end chat notices to localized client-side `ChatHistory:OnSystemMessage`, preventing cross-language mismatch on dedicated servers and avoiding chat spam during history sync.
- **Special Boss Compatibility & Mini-Boss Toggle**:
  - Added Klaus phase-1 fake-death handling so chained phase 1 and unchained phase 2 merge into a single Boss fight report.
  - Added `minhealth` surrender victory detection for Bosses that never fire `death` (Nightmare Werepig, Scavenger Werepig, Frostjaw).
  - Added `include_minibosses` configuration option (enabled by default) to optionally exclude frequent mini-bosses (Treeguard, Spider Queen, Varg, Lord of the Fruit Flies, Gnarwail).
- **Active DPS & Combat Resume Window**:
  - Added `CalcActiveDps` (5-second continuous-hit window) displayed in the damage column and overview tooltips.
  - Added a 180-second pending-timeout resume window so re-engaging a non-full-HP Boss merges into the same report and marks the out-of-combat interval (`pause_gaps`) on the timeline chart.
- **Beefalo Riding & Warly Food Buffs**:
  - Tracked mounted melee offense (`mount:<mount>:<saddle>`) and mount-redirected mitigation, plus active Warly combat food buffs (`buff_attack`, `buff_playerabsorption`, `buff_electricattack`) shown in consumables tooltips.
- **Cross-Shard Sync, Persistence & Server Hardening**:
  - Added globally unique `report_id`, shard metadata (`shard_id`, `world_type`), Master/Caves bidirectional Shard ModRPC sync (`ShardSyncReport`, `ShardRequestHistory`), Master `OnSave` / `OnLoad` persistence with dirty-cached JSON serialization (`SerializeServerStore`), summary-only incremental history sync (up to 500 known IDs), on-demand full report detail fetching, late-joiner active `BossState` sync, `DetailUnavailable` fallback, per-player RPC rate limiting & payload size validation, and stale-chunk pruning in `Serializer.NewReassembler`.
- **History Filtering, Pagination & Highlight Awards**:
  - Added 8-column history list with header dropdown filters (Boss, outcome, day, player), pagination, server-controlled FIFO `history_limit`, post-combat highlight awards (`core/awards.lua`), and multi-player `ScrollableList` support.
- **Steam Workshop & Open-Source Packaging**:
  - Added hand-drawn DST-styled `modicon.tex` / `modicon.xml`, bilingual `README.md`, MIT `LICENSE`, and `tools/package_release.sh` to build clean release directories.
- **Automated Verification Suite**:
  - Added real DST component shim (`tests/real/engine_shim.lua`), multiplayer scenario replay (`tests/scenario.lua`, `tests/test_scenarios.lua`), `tests/test_i18n.lua`, and `tests/test_v1_release.lua`.

### Changed
- **5-Second Bucket Downsampling**: Combat timelines (`>= 6s`) compute `active_dps` at 1-second resolution and then downsample `series` to 5-second buckets (`bucket_seconds = 5`) while omitting all-zero player curves, reducing long-fight report size by 50%–80%.
- **DST-Native UI & Controls**: Rebuilt the review panel with `TEMPLATES.RectangleWindow`, native `button_carny_long` / `button_carny_xlong` tab states, hover-gated keyboard navigation (`←`/`→`, `↑`/`↓`), `Esc` / right-click / outside-click dismissal, iconized sortable overview headers, and a full-width interactive game-time timeline chart.
- **Generic Multi-Signal Damage Taken Attribution**: Unified Boss/minion/fire/AoE damage attribution via entity metadata, `Health:DoFireDamage`, and `GroundPounder` hooks without per-Boss hardcoding; added custom mod `source_icons` metadata and minimap icon fallback.

### Removed
- Removed the redundant `armor_loss` metric and its associated award in favor of unified `mitigation` (covering physical, planar, block, and mount absorption).
- Removed client-side history limit override popover (now strictly server-owned via `history_limit`).

---

## [0.1.2]

### Added
- Square draggable HUD recording indicator (`inv_slot.tex` + `REC` badge) with persisted position, `K` keybind toggle, `hud_position` config option, and global chat notifications via `TheNet:SystemMessage`.
- History report list with in-game start/end day tracking and dual-view review panel (Overview / Timeline).

### Fixed
- **Armor Mitigation**: Replaced nonexistent `armordamage` event listener with `Inventory:ApplyDamage` hook to accurately track physical, planar, and alignment mitigation across equipped armor pieces.
- **Healing & Consumables**: Hooked `Healer:Heal(target, doer)` and `oneat` (`feeder`) for teammate attribution, clamping effective healing to `(newpercent - oldpercent) * maxhealth` to prevent overheal inflation.
- **Damage & Death Ordering**: Hooked `Combat:GetAttacked_Internal` for accurate first-hit weapon attribution and weapon-swap tracking; handled DST's `death`-before-`healthdelta` event order to prevent duplicate reports and dropped killing blows.
- **Projectile Attribution**: Extended `ResolvePlayer` to trace `projectile.owner` and `complexprojectile.attacker`.

---

## [0.1.1]

### Changed
- Unified mod name, repository naming, public global namespace (`GLOBAL.BossMeter`), RPC namespace (`BossMeter`), and module directory (`scripts/bossmeter/`) to **BossMeter**.

---

## [0.1.0]

### Added
- Initial MVP: configuration (`modinfo.lua`), dual-side entry (`modmain.lua`), core engine (`registry.lua`, `session.lua`, `collector.lua`, `serializer.lua`), 4 metric collector modules (`damage.lua`, `survival.lua`, `support.lua`, `resource.lua`), attribution (`attribution.lua`), chunked RPC sync (`sync.lua`), HUD indicator, and review panel UI.
- Session boundaries: 40-yard + direct-combat participation isolation (`ResolveRelevantBoss`), non-renewing passive events (`touch_activity = false`), `timeout` end-time anchored to `last_activity_time`, multi-Boss HUD tracking, and trivial report filtering (`Sync.ShouldBroadcastReport`).
