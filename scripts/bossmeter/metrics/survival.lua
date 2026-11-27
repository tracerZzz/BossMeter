-- scripts/bossmeter/metrics/survival.lua
-- Player survival metrics: granular damage taken (Boss moves, minions, fire/lava/env) and deaths.

local Attribution = require("bossmeter/metrics/attribution")

local SurvivalCollector = {}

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

--- Wrap GroundPounder damage ring methods so ANY vanilla or Mod Boss using groundpounder
-- is generically classified as shockwave damage (even when outer rings hit after state transition).
function SurvivalCollector.AttachGroundPoundHook(env)
    local function wrap_method(comp, method_name)
        local orig = comp and comp[method_name]
        if type(orig) ~= "function" then
            return
        end
        comp[method_name] = function(self, ...)
            local inst = self and self.inst
            local prev = inst and inst._bossmeter_groundpound
            if inst then
                inst._bossmeter_groundpound = true
            end
            local ok, r1, r2 = pcall(orig, self, ...)
            if inst then
                inst._bossmeter_groundpound = prev
            end
            if not ok then
                error(r1, 0)
            end
            return r1, r2
        end
    end

    env.AddComponentPostInit("groundpounder", function(gp)
        wrap_method(gp, "DestroyRing")
        wrap_method(gp, "DestroyPoints")
        wrap_method(gp, "GroundPound_Offscreen")
    end)
end

function SurvivalCollector.AttachPlayer(player, collector)
    -- Combat attacks: use damageresolved & generic Boss-agnostic move/skill classification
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
        local src, icon_meta = Attribution.ResolveAttackSource(data.attacker, "Boss攻击", data, is_direct_boss)
        collector:Record("damage_taken", boss_id, pid, pname, dmg, src, GetTime(), pprefab, {
            touch_activity = is_direct_boss,
            combat_interaction = is_direct_boss,
            source_icon = icon_meta,
        })
    end)

    -- Non-combat damage taken during Boss fights (e.g. fire/lava burn, overheating, freezing)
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
        local src, icon_meta
        if fire_ctx or data.cause == "fire" then
            if fire_doer and type(fire_doer) == "table" then
                local doer_name = Attribution.GetSourceName(fire_doer, nil)
                src = doer_name and (doer_name .. "·火焰灼烧") or "火焰灼烧"
            else
                src = "火焰灼烧"
            end
            icon_meta = { tex = "icon_burnable.tex" }
        elseif afflicter then
            src, icon_meta = Attribution.ResolveAttackSource(afflicter, "环境/持续伤害", nil, is_direct_boss)
        else
            src = Attribution.GetSourceName(data.cause, "环境/持续伤害")
            if type(data.cause) == "string" and data.cause ~= "" then
                icon_meta = { prefab = data.cause }
            end
        end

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
        local src, icon_meta
        if fire_ctx or (data and data.cause == "fire") then
            if fire_doer and type(fire_doer) == "table" then
                local doer_name = Attribution.GetSourceName(fire_doer, nil)
                src = doer_name and (doer_name .. "·火焰灼烧") or "火焰灼烧"
            else
                src = "火焰灼烧"
            end
            icon_meta = { tex = "icon_burnable.tex" }
        elseif afflicter then
            src, icon_meta = Attribution.ResolveAttackSource(afflicter, "阵亡", nil, is_direct_boss)
        else
            src = Attribution.GetSourceName(data and data.cause, "阵亡")
            if data and type(data.cause) == "string" and data.cause ~= "" then
                icon_meta = { prefab = data.cause }
            end
        end
        collector:Record("deaths", boss_id, pid, pname, 1, src, GetTime(), pprefab, {
            touch_activity = false,
            source_icon = icon_meta,
        })
    end)
end

return SurvivalCollector
