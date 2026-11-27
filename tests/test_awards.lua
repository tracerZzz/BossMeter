-- tests/test_awards.lua
-- Unit tests for post-combat highlight award calculation (awards.lua).

local Awards = require("bossmeter/core/awards")

local function has_award(list, id)
    for _, a in ipairs(list or {}) do
        if a.id == id then
            return true, a
        end
    end
    return false, nil
end

return function(T)
    -- 1. Multi-player distinct awards across all 7 metrics
    local players = {
        { pid = "P1", name = "Wolfgang", damage = 3200, taken = 50,  mitigation = 200, healing = 20,  deaths = 0, armor_loss = 100, consumables = 1 },
        { pid = "P2", name = "Wigfrid",  damage = 1400, taken = 240, mitigation = 980, healing = 40,  deaths = 0, armor_loss = 650, consumables = 2 },
        { pid = "P3", name = "Wortox",   damage = 800,  taken = 90,  mitigation = 120, healing = 360, deaths = 2, armor_loss = 80,  consumables = 6 },
    }
    local map = Awards.Compute(players, 4)

    local ok_dmg, a_dmg = has_award(map["P1"], "mvp_damage")
    T.assert_true(ok_dmg, "P1 wins mvp_damage")
    T.assert_eq(a_dmg.title, "输出核心", "mvp_damage title matches")

    T.assert_true(has_award(map["P2"], "iron_wall"), "P2 wins iron_wall (mitigation)")
    T.assert_true(has_award(map["P2"], "frontline_tank"), "P2 wins frontline_tank (taken)")
    T.assert_true(has_award(map["P2"], "armor_breaker"), "P2 wins armor_breaker (armor_loss)")

    T.assert_true(has_award(map["P3"], "field_medic"), "P3 wins field_medic (healing)")
    T.assert_true(has_award(map["P3"], "ghost_visitor"), "P3 wins ghost_visitor (deaths)")
    T.assert_true(has_award(map["P3"], "gourmet"), "P3 wins gourmet (consumables >= 2)")

    -- 2. Zero values & threshold guard (consumables < 2 should not win gourmet)
    local low_players = {
        { pid = "Q1", name = "Wilson", damage = 0, taken = 0, mitigation = 0, healing = 0, deaths = 0, armor_loss = 0, consumables = 1 },
    }
    local low_map = Awards.Compute(low_players, 4)
    T.assert_eq(#low_map["Q1"], 0, "no awards granted when all metrics are zero or below min_val")

    -- 3. Per-player badge cap respected in solo fights
    local solo = {
        { pid = "S1", name = "Solo", damage = 4000, taken = 150, mitigation = 900, healing = 120, deaths = 1, armor_loss = 500, consumables = 5 },
    }
    local solo_map = Awards.Compute(solo, 3)
    T.assert_eq(#solo_map["S1"], 3, "solo player awards capped at max_per_player=3")
    T.assert_true(has_award(solo_map["S1"], "mvp_damage"), "highest-priority award kept first")

    -- 4. Ties share awards
    local tied = {
        { pid = "T1", name = "A", damage = 1000, taken = 0, mitigation = 0, healing = 0, deaths = 0, armor_loss = 0, consumables = 0 },
        { pid = "T2", name = "B", damage = 1000, taken = 0, mitigation = 0, healing = 0, deaths = 0, armor_loss = 0, consumables = 0 },
    }
    local tied_map = Awards.Compute(tied, 4)
    T.assert_true(has_award(tied_map["T1"], "mvp_damage"), "T1 shares tied mvp_damage")
    T.assert_true(has_award(tied_map["T2"], "mvp_damage"), "T2 shares tied mvp_damage")
end
