-- scripts/bossmeter/core/mock_data.lua
-- Deterministic/randomized realistic mock SessionSummary generator for UI testing in DST console.

local Collector = require("bossmeter/core/collector")
local MetricsInit = require("bossmeter/metrics/init")

local MockData = {}

local BOSS_POOL = {
    { prefab = "deerclops", name = "独眼巨鹿", max_hp = 4000 },
    { prefab = "dragonfly", name = "龙蝇",     max_hp = 27500 },
    { prefab = "beequeen",  name = "蜂后",     max_hp = 22500 },
    { prefab = "bearger",   name = "熊獾",     max_hp = 6000 },
    { prefab = "antlion",   name = "蚁狮",     max_hp = 6000 },
    { prefab = "klaus",     name = "克劳斯",   max_hp = 10000 },
}

local PLAYER_POOL = {
    { id = "KU_MOCK_1", name = "Wilson",   prefab = "wilson",     weapons = { "火腿棒", "暗影剑" } },
    { id = "KU_MOCK_2", name = "Wolfgang", prefab = "wolfgang",   weapons = { "暗影剑", "亮茄剑" } },
    { id = "KU_MOCK_3", name = "Wigfrid",  prefab = "wathgrithr", weapons = { "奔雷矛", "战斗长矛" } },
    { id = "KU_MOCK_4", name = "Wortox",   prefab = "wortox",     weapons = { "触手尖刺", "灵魂跳跃" } },
    { id = "KU_MOCK_5", name = "Wendy",    prefab = "wendy",      weapons = { "阿比盖尔", "火腿棒" } },
}

local ARMORS = { "橄榄球头盔", "木甲", "铥矿甲", "大理石甲", "骨头盔甲" }
local HEAL_SOURCES = { "波兰水饺", "蜂蜜药膏", "治疗药膏", "灵魂治愈", "蓝蘑菇" }
local CONSUMABLES = { "波兰水饺", "肉丸", "蜂蜜药膏", "熟鸟蛋", "太妃糖" }

local function rand_int(lo, hi)
    return math.random(lo, hi)
end

local function pick(arr)
    return arr[math.random(1, #arr)]
end

--- Generate N realistic multi-player Boss fight SessionSummary objects.
function MockData.GenerateReports(count)
    count = math.max(1, math.min(count or 4, 15))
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
        local end_day = (duration > 110) and (start_day + 1) or start_day
        local outcome = (i == 3) and "timeout" or "victory"

        c:StartBossSession(80000 + i, boss.prefab, boss.name, start_t, boss.max_hp)
        local session = c:GetSession(80000 + i)
        if session then
            session.start_day = start_day
        end

        local num_players = rand_int(3, #PLAYER_POOL)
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

                -- Occasional damage taken + armor mitigation + armor durability loss
                if math.random() < 0.28 then
                    local raw = rand_int(45, 95)
                    local armor_name = pick(ARMORS)
                    local absorbed = math.floor(raw * 0.8)
                    local taken = raw - absorbed
                    c:Record("damage_taken", 80000 + i, p.id, p.name, taken, boss.name, ts, p.prefab)
                    c:Record("mitigation", 80000 + i, p.id, p.name, absorbed, armor_name, ts, p.prefab)
                    c:Record("armor_loss", 80000 + i, p.id, p.name, math.floor(absorbed * 0.85), armor_name, ts, p.prefab)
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
            summary.end_day = end_day
            table.insert(reports, summary)
        end
    end

    return reports
end

return MockData
