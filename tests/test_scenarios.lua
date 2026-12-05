-- tests/test_scenarios.lua
-- L1+L2 multiplayer, multi-Boss, and boundary replay scenarios built on tests/scenario.lua.

local EngineShim = require("real/engine_shim")
local Scenario = require("scenario")
local Sync = require("bossmeter/net/sync")

local function count_keys(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end

return function(T)
    if not EngineShim.IsAvailable() then
        print("  [SKIP] ../dst_scripts/scripts not found; skipping scenario replay tests")
        return
    end

    -- =========================================================================
    -- Scenario 1: 6-player raid (5 fighters + 1 base bystander > 40 yards away)
    -- =========================================================================
    do
        local res = Scenario.Run({
            bosses = {
                bq = { prefab = "beequeen", name = "Bee Queen", hp = 500, dmg = 50, x = 0, z = 0 },
            },
            players = {
                p1 = { name = "Wilson",   x = 2,  z = 0, weapon = { "hambat", 60 } },
                p2 = { name = "Wolfgang", x = 3,  z = 0, weapon = { "darksword", 80 }, armor = { { "footballhat", "head", 450, 0.8 } } },
                p3 = { name = "Wendy",    x = 4,  z = 0, weapon = { "hambat", 50 } },
                p4 = { name = "Wigfrid",  x = 2,  z = 2, weapon = { "hambat", 60 } },
                p5 = { name = "Wortox",   x = 5,  z = 0, weapon = { "hambat", 40 } },
                base = { name = "BaseCook", x = 60, z = 0, weapon = { "hambat", 50 } },
            },
            events = {
                { t = 1, hit = { by = "p1", boss = "bq" } },
                { t = 2, hit = { by = "p2", boss = "bq" } },
                { t = 3, boss_attack = { boss = "bq", target = "p2" } },
                { t = 4, hit = { by = "p3", boss = "bq" } },
                { t = 5, hit = { by = "p4", boss = "bq" } },
                { t = 6, hit = { by = "p5", boss = "bq" } },
                -- Bystander at 60 yards eats and takes fire damage: must be isolated out
                { t = 6, fire = { target = "base", dmg = 20 } },
                { t = 7, eat = { who = "base", food = "meatballs", heal = 20 } },
                -- Active fighter p5 heals p2
                { t = 8, heal = { by = "p5", target = "p2", item = "healingsalve", amount = 20 } },
                { t = 10, kill_boss = { boss = "bq", by = "p2" } },
            },
        })

        T.assert_eq(#res.reports, 1, "S1: 1 raid report")
        local r = res.reports[1]
        T.assert_eq(r.outcome, "victory", "S1: outcome victory")
        T.assert_eq(count_keys(r.players), 5, "S1: exactly 5 participating players (base bystander excluded)")
        T.assert_true(r.players["KU_base"] == nil, "S1: base bystander not in report.players")
        T.assert_near(r.metrics["damage_total"].grand_total, 500, 0.01, "S1: total damage == boss max_hp 500")
        T.assert_near(r.metrics["mitigation"].totals["KU_p2"], 40, 0.01, "S1: p2 mitigated 40 (80% of 50)")
        T.assert_near(r.metrics["healing_done"].totals["KU_p5"], 10, 0.01, "S1: p5 healed p2 for 10 (clamped to missing HP)")
    end

    -- =========================================================================
    -- Scenario 2: Dual Bosses concurrent (Deerclops & Bearger in separate areas)
    -- =========================================================================
    do
        local res = Scenario.Run({
            bosses = {
                dc = { prefab = "deerclops", name = "Deerclops", hp = 200, dmg = 60, x = 0, z = 0 },
                bg = { prefab = "bearger",   name = "Bearger",   hp = 300, dmg = 80, x = 100, z = 0 },
            },
            players = {
                p1 = { name = "TeamA", x = 2,   z = 0, weapon = { "hambat", 100 } },
                p2 = { name = "TeamB", x = 102, z = 0, weapon = { "darksword", 150 } },
            },
            events = {
                { t = 1, hit = { by = "p1", boss = "dc" } },
                { t = 2, hit = { by = "p2", boss = "bg" } },
                { t = 3, boss_attack = { boss = "dc", target = "p1" } },
                { t = 4, boss_attack = { boss = "bg", target = "p2" } },
                { t = 5, kill_boss = { boss = "dc", by = "p1" } },
                { t = 6, kill_boss = { boss = "bg", by = "p2" } },
            },
        })

        T.assert_eq(#res.reports, 2, "S2: 2 separate Boss reports")
        local dc_rep = res.reports[1].boss_prefab == "deerclops" and res.reports[1] or res.reports[2]
        local bg_rep = res.reports[1].boss_prefab == "bearger" and res.reports[1] or res.reports[2]
        T.assert_eq(count_keys(dc_rep.players), 1, "S2: Deerclops has only TeamA")
        T.assert_eq(count_keys(bg_rep.players), 1, "S2: Bearger has only TeamB")
        T.assert_near(dc_rep.metrics["damage_taken"].totals["KU_p1"], 60, 0.01, "S2: TeamA taken attributed to Deerclops")
        T.assert_near(bg_rep.metrics["damage_taken"].totals["KU_p2"], 80, 0.01, "S2: TeamB taken attributed to Bearger")
    end

    -- =========================================================================
    -- Scenario 3: Timeout -> Resume within 180s -> Victory (with pause gap)
    -- =========================================================================
    do
        local res = Scenario.Run({
            bosses = {
                bq = { prefab = "beequeen", name = "Bee Queen", hp = 300, dmg = 50, x = 0, z = 0 },
            },
            players = {
                p1 = { name = "Wilson", x = 2, z = 0, weapon = { "hambat", 100 } },
            },
            events = {
                { t = 0,   hit = { by = "p1", boss = "bq" } },
                { t = 10,  hit = { by = "p1", boss = "bq" } },
                { t = 45,  prune = { timeout = 30, resume_window = 180 } }, -- paused at t=10
                { t = 100, hit = { by = "p1", boss = "bq" } },              -- resumed after 90s gap (kills boss)
            },
        })

        T.assert_eq(#res.paused, 1, "S3: session paused once on timeout")
        T.assert_eq(#res.reports, 1, "S3: resumed fight produces 1 combined victory report")
        local r = res.reports[1]
        T.assert_eq(r.outcome, "victory", "S3: combined outcome is victory")
        T.assert_near(r.metrics["damage_total"].grand_total, 300, 0.01, "S3: combined damage = 300")
        T.assert_true(r.pause_gaps and #r.pause_gaps == 1, "S3: recorded 1 pause_gap")
        T.assert_near(r.duration, 10, 0.5, "S3: duration excludes 90s out-of-combat gap (100 - 90 = 10s)")
    end

    -- =========================================================================
    -- Scenario 4: Timeout -> Boss heals to full HP -> Re-engage starts fresh report
    -- =========================================================================
    do
        local res = Scenario.Run({
            bosses = {
                dc = { prefab = "deerclops", name = "Deerclops", hp = 200, dmg = 50, x = 0, z = 0 },
            },
            players = {
                p1 = { name = "Wilson", x = 2, z = 0, weapon = { "hambat", 100 } },
            },
            events = {
                { t = 0,  hit = { by = "p1", boss = "dc" } },
                { t = 5,  hit = { by = "p1", boss = "dc" } }, -- wait: 200 HP -> would kill! Let's use 100 on 300 HP below
            },
        })
        -- Quick sanity check: 2 hits of 100 killed 200 HP boss
        T.assert_eq(#res.reports, 1, "S4a: 2x100 kills 200 HP boss")
    end

    do
        local res = Scenario.Run({
            bosses = {
                dc = { prefab = "deerclops", name = "Deerclops", hp = 400, dmg = 50, x = 0, z = 0 },
            },
            players = {
                p1 = { name = "Wilson", x = 2, z = 0, weapon = { "hambat", 100 } },
            },
            events = {
                { t = 0,  hit = { by = "p1", boss = "dc" } },
                { t = 5,  hit = { by = "p1", boss = "dc" } },
                { t = 40, prune = { timeout = 30, resume_window = 180 } },
                { t = 60, boss_set_hp_pct = { boss = "dc", pct = 1.0 } }, -- Boss healed to 100%
                { t = 65, hit = { by = "p1", boss = "dc" } },
                { t = 66, kill_boss = { boss = "dc", by = "p1" } },
            },
        })

        T.assert_eq(#res.reports, 2, "S4b: full-HP Boss splits into timeout + fresh victory")
        T.assert_eq(res.reports[1].outcome, "timeout", "S4b: first report finalized as timeout")
        T.assert_eq(res.reports[2].outcome, "victory", "S4b: second report is fresh victory")
        T.assert_near(res.reports[2].metrics["damage_total"].grand_total, 400, 0.01, "S4b: fresh victory has full 400 damage")
    end

    -- =========================================================================
    -- Scenario 5: Minion / Follower attribution + Player death tracking
    -- =========================================================================
    do
        local res = Scenario.Run({
            bosses = {
                dc = { prefab = "deerclops", name = "Deerclops", hp = 200, dmg = 50, x = 0, z = 0 },
            },
            players = {
                p1 = { name = "Wendy",  x = 3, z = 0, weapon = { "hambat", 50 } },
                p2 = { name = "Wilson", x = 2, z = 0, weapon = { "hambat", 60 } },
            },
            events = {
                { t = 1, hit = { by = "p1", boss = "dc", minion = "abigail", minion_name = "Abigail", dmg = 80 } },
                { t = 2, kill_player = { who = "p1", boss = "dc" } },
                { t = 3, kill_boss = { boss = "dc", by = "p2" } },
            },
        })

        T.assert_eq(#res.reports, 1, "S5: minion + death report emitted")
        local r = res.reports[1]
        T.assert_near(r.metrics["damage_total"].sources["KU_p1"]["abigail"], 80, 0.01, "S5: minion damage attributed to Wendy")
        T.assert_eq(r.metrics["deaths"].totals["KU_p1"], 1, "S5: player death recorded")
    end

    -- =========================================================================
    -- Scenario 6: Stray accidental hit filtered out by ShouldBroadcastReport
    -- =========================================================================
    do
        local res = Scenario.Run({
            bosses = {
                dc = { prefab = "deerclops", name = "Deerclops", hp = 4000, dmg = 50, x = 0, z = 0 },
            },
            players = {
                p1 = { name = "Passerby", x = 2, z = 0, weapon = { "hambat", 50 } },
            },
            events = {
                { t = 0,  hit = { by = "p1", boss = "dc" } }, -- single accidental hit (duration = 1s < 3s)
                { t = 35, prune = { timeout = 30, resume_window = 0 } },
            },
        })

        T.assert_eq(#res.reports, 1, "S6: raw timeout summary produced")
        T.assert_true(not Sync.ShouldBroadcastReport(res.reports[1]), "S6: stray 1s accidental hit filtered out")
    end
end
