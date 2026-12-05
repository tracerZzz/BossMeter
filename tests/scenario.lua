-- tests/scenario.lua
-- Declarative timeline scenario runner built on EngineShim (real DST components)
-- for automated multiplayer, multi-Boss, and boundary-rule replay testing.

local Collector = require("bossmeter/core/collector")
local MetricsInit = require("bossmeter/metrics/init")
local EngineShim = require("real/engine_shim")

local Scenario = {}

local SLOT_MAP = {
    hands = "HANDS",
    head = "HEAD",
    body = "BODY",
    beard = "BEARD",
}

local function equip_weapon(shim, player, prefab, dmg)
    local w = shim:SpawnEntity({ prefab = prefab })
    local wc = w:AddComponent("weapon")
    wc:SetDamage(dmg or 50)
    w:AddComponent("inventoryitem")
    local eq = w:AddComponent("equippable")
    eq.equipslot = EQUIPSLOTS.HANDS
    player.components.inventory:Equip(w)
    return w
end

local function equip_armor(shim, player, prefab, slot_key, cond, absorb)
    local a = shim:SpawnEntity({ prefab = prefab })
    local ac = a:AddComponent("armor")
    ac:InitCondition(cond or 450, absorb or 0.8)
    a:AddComponent("inventoryitem")
    local eq = a:AddComponent("equippable")
    local slot_const = SLOT_MAP[slot_key or "body"] or "BODY"
    eq.equipslot = EQUIPSLOTS[slot_const]
    player.components.inventory:Equip(a)
    return a
end

--- Run a declarative combat scenario and return { reports = {...}, collector = ..., bosses = ..., players = ... }.
function Scenario.Run(spec)
    assert(EngineShim.IsAvailable(), "EngineShim requires ../dst_scripts/scripts")

    local shim = EngineShim.New()
    local result = { reports = {}, paused = {} }

    local ok, err = pcall(function()
        local collector = Collector.New()
        MetricsInit.RegisterBuiltins(collector)

        collector:OnSessionEnd(function(summary)
            table.insert(result.reports, summary)
        end)
        collector:OnSessionPause(function(session)
            table.insert(result.paused, session.boss_id)
        end)

        local env = shim:CreateModEnv()
        MetricsInit.AttachServerHooks(env, collector, { combat_timeout = spec.combat_timeout or 30 })

        local bosses = {}
        for key, bspec in pairs(spec.bosses or {}) do
            local b = shim:SpawnEntity({
                is_boss = true,
                prefab = bspec.prefab or "deerclops",
                name = bspec.name or bspec.prefab,
                x = bspec.x or 0,
                z = bspec.z or 0,
            })
            local h = b:AddComponent("health")
            h:SetMaxHealth(bspec.hp or 1000)
            local c = b:AddComponent("combat")
            c:SetDefaultDamage(bspec.dmg or 75)
            c.ignorehitrange = true
            bosses[key] = shim:FinalizeEntity(b)
        end

        local players = {}
        for key, pspec in pairs(spec.players or {}) do
            local p = shim:SpawnEntity({
                is_player = true,
                userid = pspec.userid or ("KU_" .. key),
                name = pspec.name or key,
                prefab = pspec.prefab or "wilson",
                x = pspec.x or 2,
                z = pspec.z or 0,
            })
            local h = p:AddComponent("health")
            h:SetMaxHealth(pspec.hp or 150)
            local c = p:AddComponent("combat")
            c:SetDefaultDamage(pspec.dmg or 10)
            c.ignorehitrange = true
            p:AddComponent("inventory")
            p:AddComponent("eater")
            shim:FinalizeEntity(p)

            if pspec.weapon then
                equip_weapon(shim, p, pspec.weapon[1], pspec.weapon[2])
            end
            for _, arm in ipairs(pspec.armor or {}) do
                equip_armor(shim, p, arm[1], arm[2], arm[3], arm[4])
            end
            players[key] = p
        end

        local base_t = shim.now
        for _, ev in ipairs(spec.events or {}) do
            if ev.t then
                shim:SetTime(base_t + ev.t)
            end

            if ev.move then
                local who = players[ev.move.who] or bosses[ev.move.who]
                if who then
                    who.Transform:SetPosition(ev.move.x or 0, 0, ev.move.z or 0)
                end
            elseif ev.hit then
                local p = players[ev.hit.by]
                local b = bosses[ev.hit.boss]
                if ev.hit.weapon then
                    equip_weapon(shim, p, ev.hit.weapon[1], ev.hit.weapon[2])
                end
                if ev.hit.minion then
                    local m = shim:SpawnEntity({
                        prefab = ev.hit.minion,
                        name = ev.hit.minion_name or ev.hit.minion,
                        x = 1,
                        z = 0,
                    })
                    local mc = m:AddComponent("combat")
                    mc:SetDefaultDamage(ev.hit.dmg or 40)
                    mc.ignorehitrange = true
                    m.components.follower = { GetLeader = function() return p end }
                    mc:DoAttack(b)
                else
                    p.components.combat:DoAttack(b)
                end
            elseif ev.boss_attack then
                local b = bosses[ev.boss_attack.boss]
                local p = players[ev.boss_attack.target]
                b.components.combat:DoAttack(p)
            elseif ev.fire then
                local p = players[ev.fire.target]
                local b = ev.fire.boss and bosses[ev.fire.boss] or nil
                p.components.health:DoFireDamage(ev.fire.dmg or 15, b, true)
            elseif ev.eat then
                local p = players[ev.eat.who]
                local food = shim:SpawnEntity({ prefab = ev.eat.food or "meatballs" })
                local ed = food:AddComponent("edible")
                ed.foodtype = FOODTYPE.MEAT
                ed.healthvalue = ev.eat.heal or 20
                ed.hungervalue = ev.eat.hunger or 50
                p.components.eater:Eat(food)
            elseif ev.heal then
                local doer = players[ev.heal.by]
                local target = players[ev.heal.target]
                local item = shim:SpawnEntity({ prefab = ev.heal.item or "healingsalve" })
                local hc = item:AddComponent("healer")
                hc:SetHealthAmount(ev.heal.amount or 20)
                hc:Heal(target, doer)
            elseif ev.boss_set_hp_pct then
                local b = bosses[ev.boss_set_hp_pct.boss]
                b.components.health:SetPercent(ev.boss_set_hp_pct.pct)
            elseif ev.kill_player then
                local p = players[ev.kill_player.who]
                local b = ev.kill_player.boss and bosses[ev.kill_player.boss] or nil
                p.components.health:DoDelta(-(p.components.health.currenthealth + 50), false, b and b.prefab or "boss", true, b, true)
            elseif ev.kill_boss then
                local b = bosses[ev.kill_boss.boss]
                local p = players[ev.kill_boss.by]
                local rem = b.components.health.currenthealth
                equip_weapon(shim, p, ev.kill_boss.weapon or "darksword", math.max(rem + 10, 50))
                p.components.combat:DoAttack(b)
            elseif ev.remove_boss then
                local b = bosses[ev.remove_boss.boss]
                b:Remove()
            elseif ev.prune then
                collector:PruneTimeouts(shim.now, ev.prune.timeout or 30, ev.prune.resume_window or 180)
            end
        end

        shim:AdvanceTime(0.1)
    end)

    shim:Teardown()
    if not ok then
        error(err, 0)
    end
    return result
end

return Scenario
