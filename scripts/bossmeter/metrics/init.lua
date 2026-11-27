-- scripts/bossmeter/metrics/init.lua
-- Registers all 4 built-in metric categories and wires DST server event hooks.

local Attribution = require("bossmeter/metrics/attribution")
local DamageCollector = require("bossmeter/metrics/damage")
local SurvivalCollector = require("bossmeter/metrics/survival")
local SupportCollector = require("bossmeter/metrics/support")
local ResourceCollector = require("bossmeter/metrics/resource")

local MetricsInit = {}

--- Register built-in metrics in the Collector registry.
function MetricsInit.RegisterBuiltins(collector)
    -- 1. Damage Output
    collector:RegisterMetric("damage_total", {
        name = "总伤害",
        category = "damage",
        unit = "HP",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 10,
        description = "对 Boss 造成的总伤害量及每秒 DPS 趋势",
    })

    -- 2. Survival / Damage Taken
    collector:RegisterMetric("damage_taken", {
        name = "承受伤害",
        category = "survival",
        unit = "HP",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 10,
        description = "在 Boss 战期间受到的伤害总量",
    })
    collector:RegisterMetric("mitigation", {
        name = "护甲减伤",
        category = "survival",
        unit = "HP",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 15,
        description = "Boss 战期间通过护甲吸收/抵消的伤害量",
    })
    collector:RegisterMetric("deaths", {
        name = "死亡/濒死",
        category = "survival",
        unit = "次",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 20,
        description = "Boss 战期间的死亡次数",
    })

    -- 3. Support / Healing
    collector:RegisterMetric("healing_done", {
        name = "治疗/回血",
        category = "support",
        unit = "HP",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 10,
        description = "Boss 战期间通过药品、食物或技能恢复的生命值",
    })

    -- 4. Resource Consumption
    collector:RegisterMetric("armor_loss", {
        name = "护甲耐久损耗",
        category = "resource",
        unit = "耐久",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 10,
        description = "Boss 战期间护甲消耗的耐久度",
    })
    collector:RegisterMetric("consumables_used", {
        name = "食物/药品消耗",
        category = "resource",
        unit = "次",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 20,
        description = "Boss 战期间消耗的食物与治疗道具次数",
    })
end

--- Attach DST server-side hooks for Boss entities and Players.
function MetricsInit.AttachServerHooks(env, collector, config)
    local timeout = (config and config.combat_timeout) or 30

    -- Attach component-level hooks for accurate combat, fire, groundpound, armor, mitigation, and healer tracking
    DamageCollector.AttachCombatHook(env)
    SurvivalCollector.AttachHealthFireHook(env)
    SurvivalCollector.AttachGroundPoundHook(env)
    SupportCollector.AttachInventoryHook(env, collector)
    ResourceCollector.AttachArmorHook(env, collector)
    ResourceCollector.AttachHealerHook(env, collector)

    -- Attach Boss lifecycle & damage collector to epic entities
    env.AddPrefabPostInitAny(function(inst)
        if not inst or not inst.HasTag then
            return
        end
        if inst:HasTag("epic") and inst.components and inst.components.health and inst.components.combat then
            DamageCollector.AttachBoss(inst, collector)

            inst:ListenForEvent("death", function()
                inst._bossmeter_dead = true
                if collector:GetSession(inst.GUID) then
                    -- Wait for the synchronous killing-blow healthdelta (fired right after "death" in DST)
                    -- to record the final hit; fallback on next tick in case no healthdelta follows.
                    local death_time = GetTime()
                    if inst.DoTaskInTime then
                        inst:DoTaskInTime(0, function()
                            if collector:GetSession(inst.GUID) then
                                collector:EndBossSession(inst.GUID, death_time, "victory")
                            end
                        end)
                    else
                        collector:EndBossSession(inst.GUID, death_time, "victory")
                    end
                end
            end)

            inst:ListenForEvent("onremove", function()
                if collector:GetSession(inst.GUID) then
                    local outcome = inst._bossmeter_dead and "victory" or "despawn"
                    collector:EndBossSession(inst.GUID, GetTime(), outcome)
                end
            end)
        end
    end)

    -- Attach player survival, support, and resource collectors
    env.AddPlayerPostInit(function(player)
        if not player then
            return
        end
        SurvivalCollector.AttachPlayer(player, collector)
        SupportCollector.AttachPlayer(player, collector)
        ResourceCollector.AttachPlayer(player, collector)
    end)

    -- Periodic timeout pruning on server world
    env.AddSimPostInit(function()
        if TheWorld then
            TheWorld:DoPeriodicTask(5, function()
                local now = GetTime()
                -- Keep session alive while Boss still has a player combat target (e.g. kiting)
                for boss_id, session in pairs(collector:GetActiveSessions()) do
                    local ent = session.entity
                    if ent and ent:IsValid() and ent.components and ent.components.combat then
                        local target = ent.components.combat.target
                        local player = target and Attribution.ResolvePlayer(target)
                        if player then
                            local pid = select(1, Attribution.GetPlayerInfo(player))
                            collector:TouchSession(boss_id, now, pid)
                        end
                    end
                end
                collector:PruneTimeouts(now, timeout)
            end)
        end
    end)
end

return MetricsInit
