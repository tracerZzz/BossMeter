-- scripts/bossmeter/metrics/survival.lua
-- Player survival metrics: damage taken (combat & non-combat) and deaths during active Boss sessions.

local Attribution = require("bossmeter/metrics/attribution")

local SurvivalCollector = {}

local NON_RENEWING_OPTS = { touch_activity = false }

function SurvivalCollector.AttachPlayer(player, collector)
    -- Combat attacks (use damageresolved when available to reflect actual HP lost after mitigation/redirect)
    player:ListenForEvent("attacked", function(inst, data)
        if not data then
            return
        end
        local dmg = (data.damageresolved ~= nil) and data.damageresolved or data.damage
        if type(dmg) ~= "number" or dmg <= 0 then
            return
        end
        local attacker_id = data.attacker and data.attacker.GUID
        local boss_id = Attribution.ResolveRelevantBoss(inst, collector, attacker_id)
        if not boss_id then
            return
        end
        local is_direct_boss = (attacker_id ~= nil and attacker_id == boss_id)
        local pid, pname, pprefab = Attribution.GetPlayerInfo(inst)
        local src = Attribution.GetSourceName(data.attacker, "Boss攻击")
        collector:Record("damage_taken", boss_id, pid, pname, dmg, src, GetTime(), pprefab, {
            touch_activity = is_direct_boss,
            combat_interaction = is_direct_boss,
        })
    end)

    -- Non-combat damage taken during Boss fights (e.g. Dragonfly lava/fire, overheating, poison)
    player:ListenForEvent("healthdelta", function(inst, data)
        if not data or inst._bossmeter_attack_ctx then
            return
        end
        local actual_delta = Attribution.CalcActualHealthDelta(inst, data)
        if actual_delta >= 0 then
            return
        end
        local dmg = -actual_delta
        if dmg <= 0 then
            return
        end
        local afflicter_id = data.afflicter and data.afflicter.GUID
        local boss_id = Attribution.ResolveRelevantBoss(inst, collector, afflicter_id)
        if not boss_id then
            return
        end
        local pid, pname, pprefab = Attribution.GetPlayerInfo(inst)
        local src = Attribution.GetSourceName(data.afflicter or data.cause, "环境/持续伤害")
        collector:Record("damage_taken", boss_id, pid, pname, dmg, src, GetTime(), pprefab, NON_RENEWING_OPTS)
    end)

    player:ListenForEvent("death", function(inst, data)
        local afflicter_id = data and data.afflicter and data.afflicter.GUID
        local boss_id = Attribution.ResolveRelevantBoss(inst, collector, afflicter_id)
        if not boss_id then
            return
        end
        local pid, pname, pprefab = Attribution.GetPlayerInfo(inst)
        local src = Attribution.GetSourceName((data and data.afflicter) or (data and data.cause), "阵亡")
        collector:Record("deaths", boss_id, pid, pname, 1, src, GetTime(), pprefab, NON_RENEWING_OPTS)
    end)
end

return SurvivalCollector
