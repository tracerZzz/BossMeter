-- scripts/bossmeter/metrics/survival.lua
-- Player survival metrics: damage taken (Boss, minions, fire/env) and deaths.

local Attribution = require("bossmeter/metrics/attribution")

local SurvivalCollector = {}

local function resolve_noncombat_source(inst, data, is_direct_boss, fallback_label)
    local fire_ctx = inst._bossmeter_fire_ctx
    local cause = data and data.cause
    if fire_ctx or cause == "fire" then
        return Attribution.GetSourceName("fire", "火焰"), { tex = "icon_burnable.tex" }
    end
    if cause == "lightning" then
        return Attribution.GetSourceName("lightning", "闪电"), nil
    end
    local fire_doer = fire_ctx and fire_ctx.doer
    local afflicter = (data and data.afflicter) or fire_doer
    if afflicter then
        return Attribution.ResolveAttackSource(afflicter, fallback_label, nil, is_direct_boss)
    end
    local icon_meta = nil
    if type(cause) == "string" and cause ~= "" then
        icon_meta = { prefab = cause }
    end
    return Attribution.GetSourceName(cause, fallback_label), icon_meta
end

--- Wrap Health:DoFireDamage to tag fire/lava burn healthdelta events with their exact doer.
function SurvivalCollector.AttachHealthFireHook(env)
    env.AddComponentPostInit("health", function(health)
        if not health or type(health.DoFireDamage) ~= "function" then
            return
        end
        local orig_fire = health.DoFireDamage
        health.DoFireDamage = function(self, amount, doer, instant)
            local inst = self and self.inst
            local prev_ctx = inst and inst._bossmeter_fire_ctx
            if inst then
                inst._bossmeter_fire_ctx = { doer = doer }
            end
            local ok, r1, r2 = pcall(orig_fire, self, amount, doer, instant)
            if inst then
                inst._bossmeter_fire_ctx = prev_ctx
            end
            if not ok then
                error(r1, 0)
            end
            return r1, r2
        end
    end)
end

function SurvivalCollector.AttachPlayer(player, collector)
    -- Combat attacks: use damageresolved & official attacker/weapon names
    player:ListenForEvent("attacked", function(inst, data)
        if not data then
            return
        end
        local attacker_id = data.attacker and data.attacker.GUID
        local boss_id = Attribution.ResolveRelevantBoss(inst, collector, attacker_id)
        if not boss_id then
            return
        end
        local now = GetTime()
        local is_direct_boss = (attacker_id ~= nil and attacker_id == boss_id)
        local pid, pname, pprefab = Attribution.GetPlayerInfo(inst)
        Attribution.RecordActiveCombatBuffs(inst, boss_id, collector)

        -- Mounted damage redirected to beefalo/mount: record as mount mitigation (player HP unchanged)
        if data.redirected ~= nil then
            local redirected_dmg = data.original_damage or data.damage or 0
            if type(redirected_dmg) == "number" and redirected_dmg > 0 then
                local mount_name = Attribution.GetSourceName(data.redirected, "坐骑吸收")
                local mount_icon = Attribution.ExtractIconMeta(data.redirected)
                collector:Record("mitigation", boss_id, pid, pname, redirected_dmg, mount_name, now, pprefab, {
                    touch_activity = is_direct_boss,
                    combat_interaction = is_direct_boss,
                    source_icon = mount_icon,
                })
            end
            return
        end

        local dmg = (data.damageresolved ~= nil) and data.damageresolved or data.damage
        if type(dmg) ~= "number" or dmg <= 0 then
            return
        end
        local src, icon_meta
        if not data.attacker and data.stimuli == "darkness" then
            src = Attribution.GetSourceName("darkness", "黑暗")
            icon_meta = { tex = "icon_sanity.tex" }
        elseif not data.attacker and data.stimuli == "electric" then
            src = Attribution.GetSourceName("lightning", "闪电")
            icon_meta = nil
        else
            src, icon_meta = Attribution.ResolveAttackSource(data.attacker, "Boss攻击", data, is_direct_boss)
        end
        collector:Record("damage_taken", boss_id, pid, pname, dmg, src, now, pprefab, {
            touch_activity = is_direct_boss,
            combat_interaction = is_direct_boss,
            source_icon = icon_meta,
        })
    end)

    -- Non-combat damage taken during Boss fights (e.g. fire/lava burn, overheating, freezing)
    player:ListenForEvent("healthdelta", function(inst, data)
        if not data or inst._bossmeter_attack_ctx or data.amount == 0 then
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

        local fire_ctx = inst._bossmeter_fire_ctx
        local fire_doer = fire_ctx and fire_ctx.doer
        local afflicter = data.afflicter or fire_doer
        local afflicter_id = afflicter and afflicter.GUID
        local boss_id = Attribution.ResolveRelevantBoss(inst, collector, afflicter_id)
        if not boss_id then
            return
        end

        local is_direct_boss = (afflicter_id ~= nil and afflicter_id == boss_id)
        local pid, pname, pprefab = Attribution.GetPlayerInfo(inst)
        local src, icon_meta = resolve_noncombat_source(inst, data, is_direct_boss, "环境/持续伤害")

        collector:Record("damage_taken", boss_id, pid, pname, dmg, src, GetTime(), pprefab, {
            touch_activity = false,
            source_icon = icon_meta,
        })
    end)

    player:ListenForEvent("death", function(inst, data)
        local fire_ctx = inst._bossmeter_fire_ctx
        local fire_doer = fire_ctx and fire_ctx.doer
        local afflicter = (data and data.afflicter) or fire_doer
        local afflicter_id = afflicter and afflicter.GUID
        local boss_id = Attribution.ResolveRelevantBoss(inst, collector, afflicter_id)
        if not boss_id then
            return
        end
        local is_direct_boss = (afflicter_id ~= nil and afflicter_id == boss_id)
        local pid, pname, pprefab = Attribution.GetPlayerInfo(inst)
        local src, icon_meta = resolve_noncombat_source(inst, data, is_direct_boss, "阵亡")
        collector:Record("deaths", boss_id, pid, pname, 1, src, GetTime(), pprefab, {
            touch_activity = false,
            source_icon = icon_meta,
        })
    end)
end

return SurvivalCollector
