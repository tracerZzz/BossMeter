-- scripts/bossmeter/core/mock_data.lua
-- Deterministic/randomized realistic mock SessionSummary generator for UI testing in DST console.

local Collector = require("bossmeter/core/collector")
local MetricsInit = require("bossmeter/metrics/init")

local MockData = {}

local BOSS_POOL = {
    {
        prefab = "dragonfly",
        name = "dragonfly",
        max_hp = 27500,
        taken_sources = {
            { name = "dragonfly", icon = { prefab = "dragonfly" } },
            { name = "lavae",     icon = { prefab = "lavae" } },
            { name = "fire",      icon = { tex = "icon_burnable.tex" } },
        },
    },
    {
        prefab = "deerclops",
        name = "deerclops",
        max_hp = 4000,
        taken_sources = {
            { name = "deerclops", icon = { prefab = "deerclops" } },
            { name = "cold",      icon = { tex = "icon_cold.tex" } },
        },
    },
    {
        prefab = "beequeen",
        name = "beequeen",
        max_hp = 22500,
        taken_sources = {
            { name = "beequeen", icon = { prefab = "beequeen" } },
            { name = "beeguard", icon = { prefab = "beeguard" } },
        },
    },
    {
        prefab = "bearger",
        name = "bearger",
        max_hp = 6000,
        taken_sources = {
            { name = "bearger", icon = { prefab = "bearger" } },
        },
    },
    {
        prefab = "antlion",
        name = "antlion",
        max_hp = 6000,
        taken_sources = {
            { name = "sandspike", icon = { prefab = "sandspike" } },
            { name = "hot",       icon = { tex = "icon_heat.tex" } },
        },
    },
    {
        prefab = "klaus",
        name = "klaus",
        max_hp = 10000,
        taken_sources = {
            { name = "klaus", icon = { prefab = "klaus" } },
            { name = "fire",  icon = { tex = "icon_burnable.tex" } },
        },
    },
}

local PLAYER_POOL = {
    { id = "KU_MOCK_1",  name = "Wilson",    prefab = "wilson",       weapons = { "hambat", "nightsword" } },
    { id = "KU_MOCK_2",  name = "Wolfgang",  prefab = "wolfgang",     weapons = { "nightsword", "sword_lunarplant" } },
    { id = "KU_MOCK_3",  name = "Wigfrid",   prefab = "wathgrithr",   weapons = { "spear_wathgrithr_lightning", "spear_wathgrithr" } },
    { id = "KU_MOCK_4",  name = "Wortox",    prefab = "wortox",       weapons = { "tentaclespike", "wortox_soul" } },
    { id = "KU_MOCK_5",  name = "Wendy",     prefab = "wendy",        weapons = { "abigail", "hambat" } },
    { id = "KU_MOCK_6",  name = "Wanda",     prefab = "wanda",        weapons = { "pocketwatch_weapon", "nightsword" } },
    { id = "KU_MOCK_7",  name = "Maxwell",   prefab = "waxwell",      weapons = { "shadowduelist", "nightsword" } },
    { id = "KU_MOCK_8",  name = "WX-78",     prefab = "wx78",         weapons = { "sword_lunarplant", "hambat" } },
    { id = "KU_MOCK_9",  name = "Wicker",    prefab = "wickerbottom", weapons = { "book_tentacles", "firestaff" } },
    { id = "KU_MOCK_10", name = "Woodie",    prefab = "woodie",       weapons = { "wereitem_moose", "lucy" } },
}

local ARMORS = { "footballhat", "armorwood", "armorruins", "armormarble", "armorskeleton" }
local HEAL_SOURCES = { "perogies", "bandage", "healingsalve", "wortox_soul", "blue_cap" }
local CONSUMABLES = { "perogies", "meatballs", "bandage", "bird_egg_cooked", "taffy" }

local function rand_int(lo, hi)
    return math.random(lo, hi)
end

local function pick(arr)
    return arr[math.random(1, #arr)]
end

--- Generate N realistic multi-player Boss fight SessionSummary objects.
-- @param count number|nil Number of reports (default 4)
-- @param player_count number|nil Optional fixed player count per fight (default random 6-10 to exercise scrolling)
function MockData.GenerateReports(count, player_count)
    count = math.max(1, math.min(count or 4, 500))
    local reports = {}
    local base_day = 12

    for i = 1, count do
        local c = Collector.New()
        MetricsInit.RegisterBuiltins(c)

        local boss = BOSS_POOL[((i - 1) % #BOSS_POOL) + 1]
        local duration = rand_int(45, 165)
        local start_t = 1000 + i * 300
        local end_t = start_t + duration
        local start_day = base_day + (i - 1) * 5
        local start_day_time = ((i * 0.23) % 0.85) + 0.05
        local end_total_days = (start_day - 1) + start_day_time + (duration / 480)
        local end_day = math.floor(end_total_days) + 1
        local outcome = (i == 3) and "timeout" or "victory"

        c:StartBossSession(80000 + i, boss.prefab, boss.name, start_t, boss.max_hp)
        local session = c:GetSession(80000 + i)
        if session then
            session.start_day = start_day
            session.start_day_time = start_day_time
        end

        local num_players = player_count and math.max(1, math.min(player_count, #PLAYER_POOL)) or rand_int(6, #PLAYER_POOL)
        local remaining_hp = boss.max_hp
        local steps = math.max(12, math.floor(duration / 4))

        for s = 1, steps do
            local ts = start_t + (s / steps) * duration
            for p_idx = 1, num_players do
                local p = PLAYER_POOL[p_idx]
                -- Damage output across seconds for rich line chart curves
                local base_hit = math.floor((boss.max_hp / (steps * num_players)) * (0.6 + math.random() * 0.9))
                if p_idx == 2 then base_hit = math.floor(base_hit * 1.35) end -- Wolfgang higher DPS
                if remaining_hp > 0 and base_hit > 0 then
                    local dealt = math.min(remaining_hp, base_hit)
                    remaining_hp = remaining_hp - dealt
                    c:Record("damage_total", 80000 + i, p.id, p.name, dealt, pick(p.weapons), ts, p.prefab)
                end

                -- Occasional damage taken (with granular Boss moves/minions/burn) + armor mitigation + armor loss
                if math.random() < 0.28 then
                    local raw = rand_int(45, 95)
                    local armor_name = pick(ARMORS)
                    local absorbed = math.floor(raw * 0.8)
                    local taken = raw - absorbed
                    local tsrc = pick(boss.taken_sources)
                    c:Record("damage_taken", 80000 + i, p.id, p.name, taken, tsrc.name, ts, p.prefab, {
                        source_icon = tsrc.icon,
                    })
                    c:Record("mitigation", 80000 + i, p.id, p.name, absorbed, armor_name, ts, p.prefab)
                end

                -- Occasional healing & consumables
                if math.random() < 0.18 then
                    local h = rand_int(20, 45)
                    c:Record("healing_done", 80000 + i, p.id, p.name, h, pick(HEAL_SOURCES), ts, p.prefab)
                    c:Record("consumables_used", 80000 + i, p.id, p.name, 1, pick(CONSUMABLES), ts, p.prefab)
                end
            end
        end

        -- Guarantee at least one death in mock data for testing the Deaths icon & tooltip
        local unlucky = PLAYER_POOL[math.min(num_players, 3)]
        c:Record("deaths", 80000 + i, unlucky.id, unlucky.name, 1, boss.name, start_t + duration * 0.65, unlucky.prefab)

        local summary = c:EndBossSession(80000 + i, end_t, outcome)
        if summary then
            summary.start_day = start_day
            summary.start_day_time = start_day_time
            summary.end_day = end_day
            table.insert(reports, summary)
        end
    end

    return reports
end

return MockData
