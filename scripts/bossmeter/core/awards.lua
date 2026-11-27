-- scripts/bossmeter/core/awards.lua
-- Pure-Lua post-combat highlight award calculator for standout player metrics.

local Awards = {}

local AWARD_DEFS = {
    {
        id = "mvp_damage",
        field = "damage",
        min_val = 1,
        title = "输出核心",
        fmt = function(p, total_dmg)
            local pct = (total_dmg and total_dmg > 0) and (p.damage / total_dmg * 100) or 0
            return string.format("【输出核心】全场伤害最高 (%.0f · %.0f%%)", p.damage, pct)
        end,
        tex = "icon_damage.tex",
        tint = { 1.00, 0.84, 0.28, 1 },
    },
    {
        id = "iron_wall",
        field = "mitigation",
        min_val = 1,
        title = "铜墙铁壁",
        fmt = function(p)
            return string.format("【铜墙铁壁】护甲减伤最高 (%.0f)", p.mitigation)
        end,
        tex = "icon_armor.tex",
        tint = { 0.48, 0.82, 1.00, 1 },
    },
    {
        id = "field_medic",
        field = "healing",
        min_val = 1,
        title = "战地医官",
        fmt = function(p)
            return string.format("【战地医官】治疗回血最高 (%.0f)", p.healing)
        end,
        tex = "icon_health.tex",
        tint = { 0.42, 0.96, 0.54, 1 },
    },
    {
        id = "frontline_tank",
        field = "taken",
        min_val = 1,
        title = "抗压先锋",
        fmt = function(p)
            return string.format("【抗压先锋】承受伤害最高 (%.0f)", p.taken)
        end,
        tex = "icon_health.tex",
        tint = { 1.00, 0.42, 0.38, 1 },
    },
    {
        id = "ghost_visitor",
        field = "deaths",
        min_val = 1,
        title = "灵魂常客",
        fmt = function(p)
            return string.format("【灵魂常客】本场阵亡最多 (%.0f 次)", p.deaths)
        end,
        atlas = "images/avatars.xml",
        tex = "avatar_ghost_wilson.tex",
        tint = { 0.98, 0.36, 0.34, 1 },
    },
    {
        id = "armor_breaker",
        field = "armor_loss",
        min_val = 1,
        title = "碎甲狂魔",
        fmt = function(p)
            return string.format("【碎甲狂魔】护甲耐久损耗最高 (%.0f)", p.armor_loss)
        end,
        tex = "icon_wrench.tex",
        tint = { 0.98, 0.72, 0.30, 1 },
    },
    {
        id = "gourmet",
        field = "consumables",
        min_val = 2,
        title = "干饭大王",
        fmt = function(p)
            return string.format("【干饭大王】消耗食物/药品最多 (%.0f 次)", p.consumables)
        end,
        tex = "icon_food.tex",
        tint = { 0.98, 0.88, 0.62, 1 },
    },
}

--- Compute standout highlight awards per player.
-- @param players table Array of player stat records { pid, name, damage, taken, mitigation, healing, deaths, armor_loss, consumables }
-- @param max_per_player number|nil Maximum badge icons displayed per player (default 3)
-- @return table Map of [pid] -> array of { id, title, hover, tex, atlas, tint }
function Awards.Compute(players, max_per_player)
    local result = {}
    if type(players) ~= "table" or #players == 0 then
        return result
    end

    local cap = max_per_player or 3
    local total_dmg = 0
    for _, p in ipairs(players) do
        total_dmg = total_dmg + (p.damage or 0)
        result[p.pid] = {}
    end

    for _, def in ipairs(AWARD_DEFS) do
        local best_val = 0
        for _, p in ipairs(players) do
            local v = p[def.field] or 0
            if v > best_val then
                best_val = v
            end
        end

        if best_val >= def.min_val then
            for _, p in ipairs(players) do
                local v = p[def.field] or 0
                if v == best_val then
                    local list = result[p.pid]
                    if #list < cap then
                        table.insert(list, {
                            id = def.id,
                            title = def.title,
                            hover = def.fmt(p, total_dmg),
                            tex = def.tex,
                            atlas = def.atlas,
                            tint = def.tint,
                        })
                    end
                end
            end
        end
    end

    return result
end

return Awards
