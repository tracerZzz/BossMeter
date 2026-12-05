-- scripts/bossmeter/metrics/damage.lua
-- Boss damage output and source attribution collector.

local Attribution = require("bossmeter/metrics/attribution")

local DamageCollector = {}

local function ensure_boss_session(boss, collector, now, pre_hit_hp_pct)
    if collector:GetSession(boss.GUID) then
        return true
    end
    -- Allow resuming a pending-timeout session even on a killing blow (where "death" fires before "healthdelta"),
    -- while still blocking brand-new sessions for already-dead Bosses.
    local is_pending = collector.GetPendingSession and collector:GetPendingSession(boss.GUID) ~= nil
    if not is_pending and (boss._bossmeter_dead or (boss.components.health and boss.components.health.IsDead and boss.components.health:IsDead())) then
        return false
    end
    local max_hp = (boss.components.health and boss.components.health.maxhealth) or 0
    local name = (boss.GetDisplayName and boss:GetDisplayName()) or boss.prefab or "Boss"
    collector:StartBossSession(boss.GUID, boss.prefab, name, now, max_hp, boss, pre_hit_hp_pct)
    return true
end

--- Wrap Combat:GetAttacked_Internal (or GetAttacked) to expose synchronous attack context
-- before Health:DoDelta fires healthdelta. This eliminates first-hit missing weapon and
-- weapon-swap misattribution, and marks combat hits so survival.lua avoids double counting.
function DamageCollector.AttachCombatHook(env)
    env.AddComponentPostInit("combat", function(combat)
        if not combat then
            return
        end
        local method_name = combat.GetAttacked_Internal and "GetAttacked_Internal" or "GetAttacked"
        local orig_fn = combat[method_name]
        if type(orig_fn) ~= "function" then
            return
        end
        combat[method_name] = function(self, attacker, damage, weapon, stimuli, spdamage, ...)
            local inst = self and self.inst
            local prev_ctx = inst and inst._bossmeter_attack_ctx
            if inst then
                inst._bossmeter_attack_ctx = {
                    attacker = attacker,
                    weapon = weapon,
                    stimuli = stimuli,
                }
            end
            local ok, r1, r2, r3 = pcall(orig_fn, self, attacker, damage, weapon, stimuli, spdamage, ...)
            if inst then
                inst._bossmeter_attack_ctx = prev_ctx
            end
            if not ok then
                error(r1, 0)
            end
            return r1, r2, r3
        end
    end)
end

function DamageCollector.AttachBoss(boss, collector)
    boss._bossmeter_last_weapon = {}

    -- Track weapon used in the most recent attack event per attacker (fallback if hook absent)
    boss:ListenForEvent("attacked", function(inst, data)
        if not data or not data.attacker then
            return
        end
        boss._bossmeter_last_weapon[data.attacker] = data.weapon

        local player = Attribution.ResolvePlayer(data.attacker)
        if player then
            ensure_boss_session(inst, collector, GetTime())
        end
    end)

    -- Start session if the Boss hits a player first
    boss:ListenForEvent("onhitother", function(inst, data)
        if data and data.target and data.target:HasTag("player") then
            local now = GetTime()
            ensure_boss_session(inst, collector, now)
            local pid = select(1, Attribution.GetPlayerInfo(data.target))
            collector:TouchSession(inst.GUID, now, pid)
        end
    end)

    -- Record actual HP lost by the Boss (clamped against overkill)
    boss:ListenForEvent("healthdelta", function(inst, data)
        if not data then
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

        local ctx = inst._bossmeter_attack_ctx
        local afflicter = data.afflicter or (ctx and ctx.attacker)
        local player = Attribution.ResolvePlayer(afflicter)
        if not player then
            return
        end

        local now = GetTime()
        if not ensure_boss_session(inst, collector, now, data.oldpercent) then
            return
        end

        local pid, pname, pprefab = Attribution.GetPlayerInfo(player)
        local weapon = nil
        if ctx then
            weapon = ctx.weapon
        elseif not data.cause or data.cause == "" or data.cause == player.prefab then
            weapon = (afflicter and boss._bossmeter_last_weapon[afflicter])
            if not weapon and afflicter == player and player.components and player.components.combat
                and player.components.combat.GetWeapon then
                weapon = player.components.combat:GetWeapon()
            end
        end

        local source_name
        local source_icon
        if weapon then
            source_name = Attribution.GetSourceName(weapon, "src_weapon")
            source_icon = Attribution.ExtractIconMeta(weapon)
        elseif afflicter and afflicter ~= player then
            source_name = Attribution.GetSourceName(afflicter, "src_minion")
            source_icon = Attribution.ExtractIconMeta(afflicter)
        elseif player.components and player.components.rider
            and player.components.rider.IsRiding and player.components.rider:IsRiding() then
            local mount = player.components.rider.GetMount and player.components.rider:GetMount()
            local saddle = player.components.rider.GetSaddle and player.components.rider:GetSaddle()
            local m_prefab = mount and mount.prefab
            local s_prefab = saddle and saddle.prefab
            if m_prefab and s_prefab then
                source_name = "mount:" .. m_prefab .. ":" .. s_prefab
            elseif m_prefab then
                source_name = "mount:" .. m_prefab
            else
                source_name = "src_mount"
            end
            source_icon = (saddle and Attribution.ExtractIconMeta(saddle))
                or (mount and Attribution.ExtractIconMeta(mount))
                or {}
            if m_prefab then
                source_icon.mount_prefab = m_prefab
            end
            if s_prefab then
                source_icon.saddle_prefab = s_prefab
            end
        else
            source_name = Attribution.GetSourceName(data.cause, "src_unarmed")
            if type(data.cause) == "string" and data.cause ~= "" then
                source_icon = { prefab = data.cause }
            end
        end

        collector:Record("damage_total", inst.GUID, pid, pname, dmg, source_name, now, pprefab, {
            touch_activity = true,
            combat_interaction = true,
            source_icon = source_icon,
        })
        Attribution.RecordActiveCombatBuffs(player, inst.GUID, collector)

        -- In DST, Health:SetVal pushes "death" BEFORE Health:DoDelta pushes "healthdelta".
        -- Finalize victory here right after the killing blow is recorded so the last hit is included
        -- and no duplicate "despawn" session can be created on subsequent attacked/onremove events.
        if inst._bossmeter_dead and collector:GetSession(inst.GUID) then
            collector:EndBossSession(inst.GUID, now, "victory")
        end
    end)
end

return DamageCollector
