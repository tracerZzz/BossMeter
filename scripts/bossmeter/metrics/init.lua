-- scripts/bossmeter/metrics/init.lua
-- Registers all 4 built-in metric categories and wires DST server event hooks.

local Attribution = require("bossmeter/metrics/attribution")
local DamageCollector = require("bossmeter/metrics/damage")
local SurvivalCollector = require("bossmeter/metrics/survival")
local SupportCollector = require("bossmeter/metrics/support")
local ResourceCollector = require("bossmeter/metrics/resource")
local I18n = require("bossmeter/core/i18n")

local MetricsInit = {}

--- Register built-in metrics in the Collector registry.
function MetricsInit.RegisterBuiltins(collector)
    -- 1. Damage Output
    collector:RegisterMetric("damage_total", {
        name = I18n.T("metric_damage_total"),
        category = "damage",
        unit = "HP",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 10,
        description = "Total damage dealt to Boss",
    })

    -- 2. Survival / Damage Taken
    collector:RegisterMetric("damage_taken", {
        name = I18n.T("metric_damage_taken"),
        category = "survival",
        unit = "HP",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 10,
        description = "Total damage taken during Boss fight",
    })
    collector:RegisterMetric("mitigation", {
        name = I18n.T("metric_mitigation"),
        category = "survival",
        unit = "HP",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 15,
        description = "Damage absorbed by armor and mounts",
    })
    collector:RegisterMetric("deaths", {
        name = I18n.T("metric_deaths"),
        category = "survival",
        unit = I18n.T("unit_count"),
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 20,
        description = "Deaths during Boss fight",
    })

    -- 3. Support / Healing
    collector:RegisterMetric("healing_done", {
        name = I18n.T("metric_healing_done"),
        category = "support",
        unit = "HP",
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 10,
        description = "Effective healing applied during Boss fight",
    })

    -- 4. Resource Consumption
    collector:RegisterMetric("consumables_used", {
        name = I18n.T("metric_consumables_used"),
        category = "resource",
        unit = I18n.T("unit_count"),
        aggregation = "sum",
        chart_type = "bar",
        track_timeseries = true,
        order = 20,
        description = "Food and healing items consumed during Boss fight",
    })
end

--- Attach DST server-side hooks for Boss entities and Players.
function MetricsInit.AttachServerHooks(env, collector, config)
    local timeout = (config and config.combat_timeout) or 30

    -- Attach component-level hooks for accurate combat, fire, mitigation, and healer tracking
    DamageCollector.AttachCombatHook(env)
    SurvivalCollector.AttachHealthFireHook(env)
    SupportCollector.AttachInventoryHook(env, collector)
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
                if collector:GetSession(inst.GUID) or collector:GetPendingSession(inst.GUID) then
                    -- Wait for the synchronous killing-blow healthdelta (fired right after "death" in DST)
                    -- to record the final hit; fallback on next tick in case no healthdelta follows.
                    local death_time = GetTime()
                    if inst.DoTaskInTime then
                        inst:DoTaskInTime(0, function()
                            if collector:GetSession(inst.GUID) or collector:GetPendingSession(inst.GUID) then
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
                elseif collector:GetPendingSession(inst.GUID) then
                    local outcome = inst._bossmeter_dead and "victory" or "timeout"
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
                collector:PruneTimeouts(now, timeout, 180)
            end)
        end
    end)
end

return MetricsInit
