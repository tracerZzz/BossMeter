-- scripts/bossmeter/metrics/init.lua
-- Registers all 4 built-in metric categories and wires DST server event hooks.

local Attribution = require("bossmeter/metrics/attribution")
local DamageCollector = require("bossmeter/metrics/damage")
local SurvivalCollector = require("bossmeter/metrics/survival")
local SupportCollector = require("bossmeter/metrics/support")
local ResourceCollector = require("bossmeter/metrics/resource")
local I18n = require("bossmeter/core/i18n")

local MetricsInit = {}

local MINIBOSS_PREFABS = {
    leif = true,
    leif_sparse = true,
    spiderqueen = true,
    warg = true,
    warglet = true,
    lordfruitfly = true,
    gnarwail = true,
}

--- Determine whether an entity should be tracked as a Boss.
-- @param inst table Entity instance
-- @param include_minibosses boolean|nil Whether to include frequent mini-bosses (default true)
function MetricsInit.IsTrackedBoss(inst, include_minibosses)
    if not (inst and inst.HasTag and inst:HasTag("epic")) then
        return false
    end
    if not (inst.components and inst.components.health and inst.components.combat) then
        return false
    end
    if include_minibosses == false and inst.prefab and MINIBOSS_PREFABS[inst.prefab] then
        return false
    end
    return true
end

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
    local include_minibosses = not (config and config.include_minibosses == false)

    -- Attach component-level hooks for accurate combat, fire, mitigation, and healer tracking
    DamageCollector.AttachCombatHook(env)
    SurvivalCollector.AttachHealthFireHook(env)
    SupportCollector.AttachInventoryHook(env, collector)
    ResourceCollector.AttachHealerHook(env, collector)

    -- Attach Boss lifecycle & damage collector to epic entities
    env.AddPrefabPostInitAny(function(inst)
        if not MetricsInit.IsTrackedBoss(inst, include_minibosses) then
            return
        end
        DamageCollector.AttachBoss(inst, collector)

        local function finalize_victory(finish_time)
            inst._bossmeter_dead = true
            if collector:GetSession(inst.GUID) or collector:GetPendingSession(inst.GUID) then
                -- Wait for synchronous killing-blow healthdelta (fired right after "death"/"minhealth" in DST)
                -- to record the final hit; fallback on next tick in case no healthdelta follows.
                if inst.DoTaskInTime then
                    inst:DoTaskInTime(0, function()
                        if collector:GetSession(inst.GUID) or collector:GetPendingSession(inst.GUID) then
                            collector:EndBossSession(inst.GUID, finish_time, "victory")
                        end
                    end)
                else
                    collector:EndBossSession(inst.GUID, finish_time, "victory")
                end
            end
        end

        inst:ListenForEvent("death", function()
            -- Klaus phase 1 fires "death" then resurrects into unchained phase 2 after 3s;
            -- ignore phase-1 fake death so both phases merge into a single Boss fight report.
            if inst.IsUnchained and not inst:IsUnchained() then
                return
            end
            finalize_victory(GetTime())
        end)

        -- Surrender/defeat-at-minhealth Bosses (e.g. Nightmare Werepig, Scavenger Werepig, Frostjaw)
        -- set minhealth=1 and fire "minhealth" instead of "death".
        inst:ListenForEvent("minhealth", function()
            if not (collector:GetSession(inst.GUID) or collector:GetPendingSession(inst.GUID)) then
                return
            end
            local defeat_time = GetTime()
            local function check_defeated()
                local is_defeated = (inst.defeated == true)
                    or (inst.sg and inst.sg.HasStateTag and inst.sg:HasStateTag("defeated"))
                if is_defeated then
                    finalize_victory(defeat_time)
                end
            end
            if inst.DoTaskInTime then
                inst:DoTaskInTime(0, check_defeated)
            else
                check_defeated()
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
