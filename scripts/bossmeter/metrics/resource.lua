-- scripts/bossmeter/metrics/resource.lua
-- Player resource consumption metrics: consumables (food / healing items) used.

local Attribution = require("bossmeter/metrics/attribution")

local ResourceCollector = {}

--- Wrap Healer:Heal to track healing item consumption and pass healer & icon context to healthdelta.
function ResourceCollector.AttachHealerHook(env, collector)
    env.AddComponentPostInit("healer", function(healer)
        if not healer or type(healer.Heal) ~= "function" then
            return
        end
        local orig_heal = healer.Heal
        healer.Heal = function(self, target, doer)
            local item_name = Attribution.GetSourceName(self and self.inst, "src_heal_item")
            local item_icon = Attribution.ExtractIconMeta(self and self.inst)
            local prev_doer = target and target._bossmeter_heal_doer
            local prev_src = target and target._bossmeter_heal_source
            local prev_icon = target and target._bossmeter_heal_icon
            if target then
                target._bossmeter_heal_doer = doer
                target._bossmeter_heal_source = item_name
                target._bossmeter_heal_icon = item_icon
            end

            local ok, healed, reason = pcall(orig_heal, self, target, doer)

            if target then
                target._bossmeter_heal_doer = prev_doer
                target._bossmeter_heal_source = prev_src
                target._bossmeter_heal_icon = prev_icon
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
                        collector:Record("consumables_used", boss_id, pid, pname, 1, item_name, GetTime(), pprefab, {
                            touch_activity = false,
                            source_icon = item_icon,
                        })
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
        local food = data and data.food
        local src = Attribution.GetSourceName(food, "src_food")
        local icon_meta = Attribution.ExtractIconMeta(food)
        collector:Record("consumables_used", boss_id, pid, pname, 1, src, GetTime(), pprefab, {
            touch_activity = false,
            source_icon = icon_meta,
        })
    end)
end

return ResourceCollector
