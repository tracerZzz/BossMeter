-- tests/test_session.lua

local Collector = require("bossmeter/core/collector")
local Attribution = require("bossmeter/metrics/attribution")
local Sync = require("bossmeter/net/sync")

return function(T)
    local c = Collector.New()
    c:RegisterMetric("damage_total", {
        name = "Total Damage",
        category = "damage",
        unit = "HP",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 10,
    })
    c:RegisterMetric("healing_done", {
        name = "Healing Done",
        category = "support",
        unit = "HP",
        aggregation = "sum",
        chart_type = "bar",
        order = 20,
    })

    local started_count = 0
    local ended_count = 0
    c:OnSessionStart(function() started_count = started_count + 1 end)
    c:OnSessionEnd(function() ended_count = ended_count + 1 end)

    -- Start session (idempotent)
    local s1 = c:StartBossSession(1001, "deerclops", "Deerclops", 100.0, 4000)
    local s1_again = c:StartBossSession(1001, "deerclops", "Deerclops", 101.0, 4000)
    T.assert_eq(s1, s1_again, "StartBossSession is idempotent")
    T.assert_eq(started_count, 1, "OnSessionStart fired once")

    -- Record values across seconds and sources
    T.assert_true(c:Record("damage_total", 1001, "KU_P1", "Wilson", 150, "hambat", 100.2, "wilson"))
    T.assert_true(c:Record("damage_total", 1001, "KU_P1", "Wilson", 50, "abigail", 102.5, "wilson"))
    T.assert_true(c:Record("damage_total", 1001, "KU_P2", "Wolfgang", 600, "nightsword", 103.1, "wolfgang"))
    T.assert_true(c:Record("healing_done", 1001, "KU_P1", "Wilson", 40, "healingsalve", 103.5, "wilson"))

    -- Invalid value / unregistered metric
    local bad_val = c:Record("damage_total", 1001, "KU_P1", "Wilson", 0 / 0, "x", 104.0)
    T.assert_true(not bad_val, "reject NaN value")
    local bad_metric = c:Record("nonexistent", 1001, "KU_P1", "Wilson", 10, "x", 104.0)
    T.assert_true(not bad_metric, "reject unregistered metric")

    -- End session and verify summary
    local summary = c:EndBossSession(1001, 104.0, "victory")
    T.assert_eq(ended_count, 1, "OnSessionEnd fired once")
    T.assert_eq(summary.boss_prefab, "deerclops", "boss_prefab matches")
    T.assert_near(summary.duration, 4.0, 1e-4, "duration is 4.0s")

    local dmg = summary.metrics["damage_total"]
    T.assert_eq(dmg.grand_total, 800, "grand_total damage is 800")
    T.assert_eq(dmg.totals["KU_P1"], 200, "P1 total damage is 200")
    T.assert_eq(dmg.totals["KU_P2"], 600, "P2 total damage is 600")
    T.assert_near(dmg.rates["KU_P2"], 150.0, 1e-4, "P2 DPS is 150")
    T.assert_near(dmg.shares["KU_P1"], 0.25, 1e-4, "P1 share is 25%")
    T.assert_eq(dmg.sources["KU_P1"]["hambat"], 150, "P1 source breakdown")
    T.assert_eq(dmg.series["KU_P1"][1], 150, "bucket 1 has 150")
    T.assert_eq(dmg.series["KU_P1"][3], 50, "bucket 3 has 50")
    T.assert_eq(dmg.series["KU_P2"][4], 600, "bucket 4 has 600")

    -- Timeout pruning test: non-renewing events don't extend timeout, and end_time == last_activity_time
    c:StartBossSession(2002, "dragonfly", "Dragonfly", 200.0, 27500)
    c:Record("damage_total", 2002, "KU_P1", "Wilson", 100, "hambat", 205.0, "wilson", {
        touch_activity = true,
        combat_interaction = true,
    })
    -- Non-renewing healing at 225.0 should NOT reset timeout
    c:Record("healing_done", 2002, "KU_P1", "Wilson", 20, "src_food", 225.0, "wilson", {
        touch_activity = false,
    })
    local pruned_early = c:PruneTimeouts(220.0, 30)
    T.assert_eq(#pruned_early, 0, "not timed out at +15s")
    local pruned_late = c:PruneTimeouts(236.0, 30)
    T.assert_eq(#pruned_late, 1, "timed out at +31s despite non-renewing heal at 225s")
    T.assert_eq(pruned_late[1].outcome, "timeout", "outcome is timeout")
    T.assert_near(pruned_late[1].end_time, 205.0, 1e-4, "timeout end_time uses last_activity_time (205.0)")
    T.assert_near(pruned_late[1].duration, 5.0, 1e-4, "timeout duration excludes idle 31s")

    -- Attribution range & combat isolation test
    local boss_a = { GUID = 3001, IsValid = function() return true end }
    local boss_b = { GUID = 3002, IsValid = function() return true end }
    c:StartBossSession(3001, "deerclops", "Deerclops", 300.0, 4000, boss_a)
    c:StartBossSession(3002, "beequeen", "Bee Queen", 301.0, 22500, boss_b)
    c:Record("damage_total", 3001, "KU_P1", "Wilson", 100, "spear", 302.0, "wilson", {
        touch_activity = true,
        combat_interaction = true,
    })

    local player_p1 = {
        userid = "KU_P1",
        IsValid = function() return true end,
        GetDistanceSqToInst = function(_, ent) return ent == boss_a and 100 or 2500 end,
    }
    local player_base = {
        userid = "KU_BASE",
        IsValid = function() return true end,
        GetDistanceSqToInst = function() return 10000 end, -- 100 units away (> 40)
    }
    T.assert_eq(Attribution.ResolveRelevantBoss(player_p1, c), 3001, "P1 resolves to engaged boss 3001")
    T.assert_eq(Attribution.ResolveRelevantBoss(player_p1, c, 3002), 3002, "explicit attacker overrides")
    T.assert_eq(Attribution.ResolveRelevantBoss(player_base, c), nil, "distant base player is isolated")
    c:EndBossSession(3001, 310.0, "victory")
    c:EndBossSession(3002, 310.0, "victory")

    -- Sync multi-boss HUD state & trivial report filtering
    local store = Sync.NewClientStore(5)
    Sync.SetBossState(store, "start", "Deerclops", 3001)
    Sync.SetBossState(store, "start", "Bee Queen", 3002)
    T.assert_eq(store.active_boss_name, "Bee Queen", "active_boss_name set on start")
    Sync.SetBossState(store, "end", "Deerclops", 3001)
    T.assert_true(store.active_boss_name ~= nil, "ending one boss keeps other active boss HUD")
    Sync.SetBossState(store, "end", "Bee Queen", 3002)
    T.assert_eq(store.active_boss_name, nil, "HUD clears only when all bosses end")

    T.assert_true(not Sync.ShouldBroadcastReport({
        outcome = "timeout",
        duration = 1.0,
        metrics = { damage_total = { grand_total = 34 } },
    }), "filter out stray 1-hit timeout report")
    T.assert_true(Sync.ShouldBroadcastReport({
        outcome = "timeout",
        duration = 5.0,
        metrics = { damage_total = { grand_total = 300 } },
    }), "keep meaningful timeout report")
    T.assert_true(Sync.ShouldBroadcastReport({
        outcome = "victory",
        duration = 1.0,
        metrics = {},
    }), "always keep victory report")

    -- Sliding-window history storage & runtime limit adjustment
    T.assert_eq(Sync.NormalizeHistoryLimit(1), Sync.MIN_HISTORY_LIMIT, "clamp limit below min to 5")
    T.assert_eq(Sync.NormalizeHistoryLimit(9999), Sync.MAX_HISTORY_LIMIT, "clamp limit above max to 500")
    T.assert_eq(Sync.NormalizeHistoryLimit("invalid", 30), 30, "invalid limit falls back")

    local win_store = Sync.NewClientStore(5)
    for i = 1, 8 do
        Sync.AddReport(win_store, { session_id = i, boss_name = "Boss" .. i })
    end
    T.assert_eq(#win_store.reports, 5, "sliding window caps stored reports at limit 5")
    T.assert_eq(win_store.reports[1].session_id, 8, "newest report stays at index 1")
    T.assert_eq(win_store.reports[5].session_id, 4, "oldest surviving report is #4 (1..3 evicted)")

    local limit_cb_fired = 0
    table.insert(win_store.on_limit_callbacks, function() limit_cb_fired = limit_cb_fired + 1 end)

    -- Raising limit preserves existing reports and allows further growth
    local raised, evicted_up = Sync.SetHistoryLimit(win_store, 10, false)
    T.assert_eq(raised, 10, "limit raised to 10")
    T.assert_eq(evicted_up, 0, "raising limit evicts 0 reports")
    T.assert_eq(#win_store.reports, 5, "existing 5 reports preserved")
    T.assert_eq(limit_cb_fired, 1, "limit callback fired on raise")

    for i = 9, 12 do
        Sync.AddReport(win_store, { session_id = i, boss_name = "Boss" .. i })
    end
    T.assert_eq(#win_store.reports, 9, "store grows cleanly up to new limit")
    T.assert_eq(win_store.reports[1].session_id, 12, "newest is #12")

    -- Lowering limit immediately evicts oldest tail entries
    local lowered, evicted_down = Sync.SetHistoryLimit(win_store, 6, false)
    T.assert_eq(lowered, 6, "limit lowered to 6")
    T.assert_eq(evicted_down, 3, "3 oldest reports immediately evicted")
    T.assert_eq(#win_store.reports, 6, "store trimmed to 6")
    T.assert_eq(win_store.reports[1].session_id, 12, "newest #12 kept after trim")
    T.assert_eq(win_store.reports[6].session_id, 7, "oldest surviving is #7 (4..6 evicted)")

    -- Active DPS calculation: continuous hits within <= 5s bridge gap; > 5s starts new burst
    local SessionManager = require("bossmeter/core/session")
    local adps, asec = SessionManager.CalcActiveDps(
        { p1 = 1000, p2 = 600 },
        {
            -- p1 hits at s=1, s=4 (gap=3 <= 5 -> +3=4s), s=20 (gap=16 > 5 -> +1=5s) => 5s active => 200 DPS
            p1 = { 400, 0, 0, 300, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 300 },
            -- p2 hits at s=1, s=3 (gap=2 <= 5 -> +2=3s) => 3s active => 200 DPS
            p2 = { 300, 0, 300 },
        },
        5
    )
    T.assert_eq(asec.p1, 5, "p1 active seconds = 5")
    T.assert_eq(adps.p1, 200, "p1 active DPS = 200")
    T.assert_eq(asec.p2, 3, "p2 active seconds = 3")
    T.assert_eq(adps.p2, 200, "p2 active DPS = 200")

    -- Timeout resume window: pause on timeout, resume if Boss not full HP, exclude gap from duration
    local rc = Collector.New()
    rc:RegisterMetric("damage_total",
        { name = "Total Damage", category = "damage", unit = "HP", track_timeseries = true })
    local mock_boss = {
        GUID = 999,
        IsValid = function() return true end,
        components = { health = { GetPercent = function() return 0.5 end } },
    }
    rc:StartBossSession(999, "beequeen", "Bee Queen", 100, 22500, mock_boss)
    rc:Record("damage_total", 999, "p1", "Wilson", 1000, "hambat", 110, "wilson")
    -- At t=145 (last_activity=110, timeout=30), enters pending instead of finalizing
    local ended1, paused1 = rc:PruneTimeouts(145, 30, 180)
    T.assert_eq(#ended1, 0, "not finalized immediately when resume_window=180")
    T.assert_eq(#paused1, 1, "entered pending_timeout_sessions")
    T.assert_true(rc:GetPendingSession(999) ~= nil, "pending session exists")

    -- Re-engage at t=200 (within 180s window, Boss at 50% HP)
    rc:StartBossSession(999, "beequeen", "Bee Queen", 200, 22500, mock_boss)
    rc:Record("damage_total", 999, "p1", "Wilson", 2000, "hambat", 220, "wilson")
    local resumed_summary = rc:EndBossSession(999, 220, "victory")
    T.assert_true(resumed_summary ~= nil, "resumed session finalized on victory")
    T.assert_eq(resumed_summary.metrics["damage_total"].totals.p1, 3000, "combined damage across resume = 3000")
    T.assert_true(resumed_summary.pause_gaps and #resumed_summary.pause_gaps == 1, "recorded 1 pause gap")
    -- Raw span = 220 - 100 = 120s; gap = 200 - 110 = 90s; active duration = 30s
    T.assert_eq(resumed_summary.duration, 30, "duration excludes out-of-combat gap (120 - 90 = 30s)")

    -- Pending session expires after resume_window if not resumed
    rc:StartBossSession(1000, "deerclops", "Deerclops", 300, 4000, mock_boss)
    rc:Record("damage_total", 1000, "p1", "Wilson", 500, "hambat", 305, "wilson")
    rc:PruneTimeouts(340, 30, 180)
    local ended_before = rc:PruneTimeouts(400, 30, 180)
    T.assert_eq(#ended_before, 0, "still pending before 180s window expires")
    local ended_after = rc:PruneTimeouts(525, 30, 180)
    T.assert_eq(#ended_after, 1, "finalized after 180s window expires")
    T.assert_eq(ended_after[1].outcome, "timeout", "expired pending finalizes as timeout")
    T.assert_eq(ended_after[1].end_time, 305, "expired pending end_time uses last_activity_time")

    -- 5-second bucket downsampling & omitting all-zero player curves (fights >= 6s)
    local dc = Collector.New()
    dc:RegisterMetric("damage_total",
        { name = "Total Damage", category = "damage", unit = "HP", track_timeseries = true })
    dc:RegisterMetric("healing_done",
        { name = "Healing Done", category = "support", unit = "HP", track_timeseries = true })
    dc:StartBossSession(2001, "beequeen", "Bee Queen", 100, 22500)
    -- p1 hits at t=100 (s=1), t=102 (s=3), t=108 (s=9); p2 only heals (0 damage)
    dc:Record("damage_total", 2001, "p1", "Wilson", 100, "hambat", 100)
    dc:Record("damage_total", 2001, "p1", "Wilson", 200, "hambat", 102)
    dc:Record("damage_total", 2001, "p1", "Wilson", 300, "hambat", 108)
    dc:Record("healing_done", 2001, "p2", "Wortox", 50, "wortox_soul", 105)
    local ds = dc:EndBossSession(2001, 110, "victory")
    T.assert_eq(ds.bucket_seconds, 5, "fights >= 6s downsample series to 5s buckets")
    T.assert_eq(#ds.metrics["damage_total"].series["p1"], 2, "10s fight produces 2 five-second buckets")
    T.assert_eq(ds.metrics["damage_total"].series["p1"][1], 300, "bucket 1 (s=1..5) sums 100 + 200 = 300")
    T.assert_eq(ds.metrics["damage_total"].series["p1"][2], 300, "bucket 2 (s=6..10) has 300")
    T.assert_true(ds.metrics["damage_total"].series["p2"] == nil,
        "all-zero player curve omitted from damage_total.series")
    T.assert_true(ds.metrics["healing_done"].series["p1"] == nil,
        "all-zero player curve omitted from healing_done.series")
    -- Active DPS must still be computed at 1-second resolution: s=1, s=3 (+2=3s), s=9 (gap=6 > 5 -> +1=4s) => 600 / 4 = 150
    T.assert_eq(ds.metrics["damage_total"].active_seconds["p1"], 4,
        "active_seconds preserves 1s resolution before downsampling")
    T.assert_eq(ds.metrics["damage_total"].active_dps["p1"], 150, "active_dps preserves 1s resolution = 150")
end
