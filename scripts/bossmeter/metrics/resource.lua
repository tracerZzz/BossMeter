-- scripts/bossmeter/metrics/resource.lua
-- Player resource consumption metrics: armor durability loss & consumables (food / healing items) used.

local Attribution = require("bossmeter/metrics/attribution")

local ResourceCollector = {}

local NON_RENEWING_OPTS = { touch_activity = false }

--- Wrap Armor:TakeDamage to accurately track real armor durability loss.
function ResourceCollector.AttachArmorHook(env, collector)
    env.AddComponentPostInit("armor", function(armor)
        if not armor or type(armor.TakeDamage) ~= "function" then
            return
        end
        local orig_take_damage = armor.TakeDamage
        armor.TakeDamage = function(self, damage_amount)
            local inst = self and self.inst
            local owner = inst and inst.components and inst.components.inventoryitem
                and inst.components.inventoryitem.owner
            local is_player_armor = owner and owner.HasTag and owner:HasTag("player")

            if not is_player_armor or self.indestructible then
                return orig_take_damage(self, damage_amount)
            end

            local prev_condition = (type(self.condition) == "number") and self.condition or 0
            local armor_name = Attribution.GetSourceName(inst, "护甲耐久")

            local r1, r2 = orig_take_damage(self, damage_amount)

            local curr_condition = (type(self.condition) == "number") and self.condition or 0
            local actual_loss = prev_condition - curr_condition
            if actual_loss > 0 then
                local boss_id = Attribution.ResolveRelevantBoss(owner, collector)
                if boss_id then
                    local pid, pname, pprefab = Attribution.GetPlayerInfo(owner)
                    collector:Record("armor_loss", boss_id, pid, pname, actual_loss, armor_name, GetTime(), pprefab, NON_RENEWING_OPTS)
                end
            end

            return r1, r2
        end
    end)
end

--- Wrap Healer:Heal to track healing item consumption and pass healer context to healthdelta.
function ResourceCollector.AttachHealerHook(env, collector)
    env.AddComponentPostInit("healer", function(healer)
        if not healer or type(healer.Heal) ~= "function" then
            return
        end
        local orig_heal = healer.Heal
        healer.Heal = function(self, target, doer)
            local item_name = Attribution.GetSourceName(self and self.inst, "治疗道具")
            local prev_doer = target and target._bossmeter_heal_doer
            local prev_src = target and target._bossmeter_heal_source
            if target then
                target._bossmeter_heal_doer = doer
                target._bossmeter_heal_source = item_name
            end

            local ok, healed, reason = pcall(orig_heal, self, target, doer)

            if target then
                target._bossmeter_heal_doer = prev_doer
                target._bossmeter_heal_source = prev_src
            end
            if not ok then
                error(healed, 0)
            end

            if healed then
                local user = Attribution.ResolvePlayer(doer) or Attribution.ResolvePlayer(target)
                if user then
                    local boss_id = Attribution.ResolveRelevantBoss(user, collector)
                        or (target and Attribution.ResolveRelevantBoss(target, collector))
                    if boss_id then
                        local pid, pname, pprefab = Attribution.GetPlayerInfo(user)
                        collector:Record("consumables_used", boss_id, pid, pname, 1, item_name, GetTime(), pprefab, NON_RENEWING_OPTS)
                    end
                end
            end

            return healed, reason
        end
    end)
end

function ResourceCollector.AttachPlayer(player, collector)
    -- Food / edible consumption (attribute to feeder if another player fed them)
    player:ListenForEvent("oneat", function(inst, data)
        local consumer = Attribution.ResolvePlayer(data and data.feeder) or inst
        local boss_id = Attribution.ResolveRelevantBoss(inst, collector)
            or (consumer ~= inst and Attribution.ResolveRelevantBoss(consumer, collector))
        if not boss_id then
            return
        end
        local pid, pname, pprefab = Attribution.GetPlayerInfo(consumer)
        local src = Attribution.GetSourceName(data and data.food, "食物")
        collector:Record("consumables_used", boss_id, pid, pname, 1, src, GetTime(), pprefab, NON_RENEWING_OPTS)
    end)
end

return ResourceCollector
