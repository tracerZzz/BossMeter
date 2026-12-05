-- scripts/bossmeter/metrics/support.lua
-- Player support metrics: effective healing done (with healer attribution) and armor/equipment mitigation.

local Attribution = require("bossmeter/metrics/attribution")

local SupportCollector = {}

local NON_RENEWING_OPTS = { touch_activity = false }

local function sum_spdamage(spdamage)
    if type(spdamage) ~= "table" then
        return 0
    end
    local total = 0
    for _, v in pairs(spdamage) do
        if type(v) == "number" and v > 0 then
            total = total + v
        end
    end
    return total
end

--- Collect equipped armor/resistance items and their absorption weights before ApplyDamage runs.
local function snapshot_defenders(inventory, attacker, weapon)
    local defenders = {}
    local total_weight = 0
    if not inventory or not inventory.equipslots then
        return defenders, total_weight
    end
    for _, item in pairs(inventory.equipslots) do
        if item and item.components then
            if item.components.resistance and item.components.resistance.HasResistance
                and item.components.resistance:HasResistance(attacker, weapon)
                and item.components.resistance.ShouldResistDamage
                and item.components.resistance:ShouldResistDamage() then
                return { {
                    name = Attribution.GetSourceName(item, "src_armor"),
                    icon = Attribution.ExtractIconMeta(item),
                    weight = 1,
                } }, 1
            end
            if item.components.armor and item.components.armor.GetAbsorption then
                local absorb = item.components.armor:GetAbsorption(attacker, weapon)
                if type(absorb) == "number" and absorb > 0 then
                    table.insert(defenders, {
                        name = Attribution.GetSourceName(item, "src_armor"),
                        icon = Attribution.ExtractIconMeta(item),
                        weight = absorb,
                    })
                    total_weight = total_weight + absorb
                end
            end
        end
    end
    return defenders, total_weight
end

--- Record armor/equipment damage mitigation for a player (exported for direct unit testing).
function SupportCollector.RecordMitigation(player, collector, absorbed, defenders, total_weight, attacker_id, now)
    if not player or not collector or type(absorbed) ~= "number" or absorbed <= 0 then
        return false
    end
    local boss_id = Attribution.ResolveRelevantBoss(player, collector, attacker_id)
    if not boss_id then
        return false
    end
    local pid, pname, pprefab = Attribution.GetPlayerInfo(player)
    local ts = now or (GetTime and GetTime() or 0)

    if type(defenders) == "table" and #defenders > 0 and (total_weight or 0) > 0 then
        for _, d in ipairs(defenders) do
            local share = absorbed * (d.weight / total_weight)
            if share > 0 then
                collector:Record("mitigation", boss_id, pid, pname, share, d.name, ts, pprefab, {
                    touch_activity = false,
                    source_icon = d.icon,
                })
            end
        end
    else
        local src = (type(defenders) == "string" and defenders ~= "") and defenders or "src_armor"
        collector:Record("mitigation", boss_id, pid, pname, absorbed, src, ts, pprefab, NON_RENEWING_OPTS)
    end
    return true
end

--- Wrap Inventory:ApplyDamage to accurately measure physical & planar damage mitigated by armor/equipment.
function SupportCollector.AttachInventoryHook(env, collector)
    env.AddComponentPostInit("inventory", function(inventory)
        if not inventory or type(inventory.ApplyDamage) ~= "function" then
            return
        end
        local orig_apply = inventory.ApplyDamage
        inventory.ApplyDamage = function(self, damage, attacker, weapon, spdamage)
            local inst = self and self.inst
            if not (inst and inst.HasTag and inst:HasTag("player")) then
                return orig_apply(self, damage, attacker, weapon, spdamage)
            end

            local before_total = (type(damage) == "number" and damage > 0 and damage or 0) + sum_spdamage(spdamage)
            local defenders, total_weight = snapshot_defenders(self, attacker, weapon)

            local leftover_dmg, leftover_spdmg = orig_apply(self, damage, attacker, weapon, spdamage)

            local after_total = (type(leftover_dmg) == "number" and leftover_dmg > 0 and leftover_dmg or 0)
                + sum_spdamage(leftover_spdmg)
            local absorbed = before_total - after_total
            if absorbed > 0 then
                local attacker_id = attacker and attacker.GUID
                SupportCollector.RecordMitigation(inst, collector, absorbed, defenders, total_weight, attacker_id,
                    GetTime())
            end

            return leftover_dmg, leftover_spdmg
        end
    end)
end

function SupportCollector.AttachPlayer(player, collector)
    -- Effective healing received / applied (clamped against overheal, supports teammate healer attribution)
    player:ListenForEvent("healthdelta", function(inst, data)
        if not data or data.amount == 0 then
            return
        end
        local effective_heal = Attribution.CalcActualHealthDelta(inst, data)
        -- Ignore non-healing and tiny passive regen ticks (< 1 HP, with float epsilon for exact +1 HP ticks like Wanda oldager)
        if effective_heal < 0.999 then
            return
        end
        local boss_id = Attribution.ResolveRelevantBoss(inst, collector)
        if not boss_id then
            return
        end
        local healer = Attribution.ResolvePlayer(inst._bossmeter_heal_doer)
            or Attribution.ResolvePlayer(data.afflicter)
            or inst
        local pid, pname, pprefab = Attribution.GetPlayerInfo(healer)
        local src = inst._bossmeter_heal_source or Attribution.GetSourceName(data.cause, "src_heal")
        local icon_meta = inst._bossmeter_heal_icon
        if not icon_meta and type(data.cause) == "string" and data.cause ~= "" then
            icon_meta = { prefab = data.cause }
        end
        collector:Record("healing_done", boss_id, pid, pname, effective_heal, src, GetTime(), pprefab, {
            touch_activity = false,
            source_icon = icon_meta,
        })
    end)
end

return SupportCollector
