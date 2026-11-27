-- tests/test_collectors.lua
-- End-to-end unit tests for all 7 built-in BossMeter metric collectors and DST component hooks.

local Collector = require("bossmeter/core/collector")
local MetricsInit = require("bossmeter/metrics/init")
local DamageCollector = require("bossmeter/metrics/damage")
local SurvivalCollector = require("bossmeter/metrics/survival")
local SupportCollector = require("bossmeter/metrics/support")
local ResourceCollector = require("bossmeter/metrics/resource")
local Attribution = require("bossmeter/metrics/attribution")

local function make_entity(opts)
    local listeners = {}
    local ent = {
        GUID = opts.GUID,
        userid = opts.userid,
        prefab = opts.prefab or "entity",
        name = opts.name,
        tags = opts.tags or {},
        components = opts.components or {},
        _dist_sq = opts.dist_sq or 25,
    }
    function ent:HasTag(tag)
        return self.tags[tag] == true
    end
    function ent:IsValid()
        return true
    end
    function ent:GetDisplayName()
        return self.name or self.prefab
    end
    function ent:GetDistanceSqToInst()
        return self._dist_sq
    end
    function ent:ListenForEvent(event, fn)
        listeners[event] = listeners[event] or {}
        table.insert(listeners[event], fn)
    end
    function ent:PushEvent(event, data)
        local list = listeners[event]
        if list then
            for _, fn in ipairs(list) do
                fn(self, data)
            end
        end
    end
    return ent
end

local function make_mock_env()
    local hooks = {}
    return {
        AddComponentPostInit = function(name, fn)
            hooks[name] = hooks[name] or {}
            table.insert(hooks[name], fn)
        end,
        ApplyComponent = function(name, comp)
            for _, fn in ipairs(hooks[name] or {}) do
                fn(comp)
            end
            return comp
        end,
    }
end

return function(T)
    local now = 100.0
    local orig_get_time = rawget(_G, "GetTime")
    local orig_strings = rawget(_G, "STRINGS")
    local orig_world = rawget(_G, "TheWorld")
    rawset(_G, "GetTime", function() return now end)
    rawset(_G, "TheWorld", { state = { cycles = 11, time = 0.25 } })
    rawset(_G, "STRINGS", {
        NAMES = {
            PIEROGI = "波兰水饺",
            BANDAGE = "蜂蜜药膏",
            DEERCLOPS = "独眼巨鹿",
        },
    })

    local ok, err = pcall(function()
        local collector = Collector.New()
        MetricsInit.RegisterBuiltins(collector)

        local env = make_mock_env()
        DamageCollector.AttachCombatHook(env)
        SurvivalCollector.AttachHealthFireHook(env)
        SurvivalCollector.AttachGroundPoundHook(env)
        SupportCollector.AttachInventoryHook(env, collector)
        ResourceCollector.AttachArmorHook(env, collector)
        ResourceCollector.AttachHealerHook(env, collector)

        -- Entities
        local boss = make_entity({
            GUID = 5001,
            prefab = "deerclops",
            name = "独眼巨鹿",
            tags = { epic = true },
            components = {
                health = { maxhealth = 4000, currenthealth = 4000 },
                combat = {},
            },
        })
        -- Simulate DST Combat:GetAttacked_Internal exact event order:
        -- Health:SetVal fires "death" BEFORE Health:DoDelta fires "healthdelta", then "attacked"
        boss.components.health.IsDead = function(self) return self.currenthealth <= 0 end
        boss.components.combat.inst = boss
        boss.components.combat.GetAttacked_Internal = function(self, attacker, damage, weapon)
            local hp = self.inst.components.health
            local old_hp = hp.currenthealth
            local old_pct = hp.currenthealth / hp.maxhealth
            hp.currenthealth = math.max(0, hp.currenthealth - damage)
            local new_pct = hp.currenthealth / hp.maxhealth
            if old_hp > 0 and hp.currenthealth <= 0 then
                self.inst:PushEvent("death", { afflicter = attacker, cause = attacker and attacker.prefab or "NIL" })
            end
            self.inst:PushEvent("healthdelta", {
                oldpercent = old_pct,
                newpercent = new_pct,
                amount = -damage,
                afflicter = attacker,
                cause = attacker and attacker.prefab or "NIL",
            })
            self.inst:PushEvent("attacked", {
                attacker = attacker,
                damage = damage,
                damageresolved = damage,
                weapon = weapon,
            })
        end
        env.ApplyComponent("combat", boss.components.combat)

        local p1 = make_entity({
            GUID = 101,
            userid = "KU_P1",
            prefab = "wilson",
            name = "Wilson",
            tags = { player = true },
            dist_sq = 16,
            components = {
                health = { maxhealth = 150, currenthealth = 150 },
                combat = {},
            },
        })
        p1.components.combat.inst = p1
        p1.components.combat.GetAttacked_Internal = function(self, attacker, damage, weapon, stimuli, spdamage, resolved)
            local actual = resolved ~= nil and resolved or damage
            local hp = self.inst.components.health
            local old_pct = hp.currenthealth / hp.maxhealth
            hp.currenthealth = math.max(0, hp.currenthealth - actual)
            local new_pct = hp.currenthealth / hp.maxhealth
            if actual > 0 then
                self.inst:PushEvent("healthdelta", {
                    oldpercent = old_pct,
                    newpercent = new_pct,
                    amount = -actual,
                    afflicter = attacker,
                    cause = attacker and attacker.prefab or "NIL",
                })
            end
            self.inst:PushEvent("attacked", {
                attacker = attacker,
                damage = damage,
                damageresolved = actual,
                weapon = weapon,
                stimuli = stimuli,
                spdamage = spdamage,
            })
        end
        env.ApplyComponent("combat", p1.components.combat)

        local p2 = make_entity({
            GUID = 102,
            userid = "KU_P2",
            prefab = "wortox",
            name = "Wortox",
            tags = { player = true },
            dist_sq = 25,
            components = {
                health = { maxhealth = 200, currenthealth = 200 },
            },
        })

        local p_far = make_entity({
            GUID = 103,
            userid = "KU_FAR",
            prefab = "wendy",
            name = "Wendy",
            tags = { player = true },
            dist_sq = 10000, -- 100 units away
            components = {
                health = { maxhealth = 150, currenthealth = 150 },
            },
        })

        DamageCollector.AttachBoss(boss, collector)
        for _, p in ipairs({ p1, p2, p_far }) do
            SurvivalCollector.AttachPlayer(p, collector)
            SupportCollector.AttachPlayer(p, collector)
            ResourceCollector.AttachPlayer(p, collector)
        end

        local hambat = make_entity({ GUID = 9001, prefab = "hambat", name = "火腿棒" })
        local darksword = make_entity({ GUID = 9002, prefab = "nightsword", name = "暗影剑" })

        -- 1. First hit weapon attribution & weapon swap accuracy (healthdelta fires before attacked)
        now = 100.0
        boss.components.combat:GetAttacked_Internal(p1, 59.5, hambat)
        now = 101.0
        boss.components.combat:GetAttacked_Internal(p1, 68.0, darksword)

        -- 2. Non-combat fire damage on Boss should NOT inherit previous weapon
        now = 102.0
        boss:PushEvent("healthdelta", {
            oldpercent = boss.components.health.currenthealth / 4000,
            newpercent = (boss.components.health.currenthealth - 20) / 4000,
            amount = -20,
            afflicter = p1,
            cause = "fire",
        })
        boss.components.health.currenthealth = boss.components.health.currenthealth - 20

        -- 3. Projectile attribution via projectile.owner
        local arrow = make_entity({
            GUID = 9003,
            prefab = "blowdart_pipe",
            name = "吹箭",
            components = { projectile = { owner = p2 } },
        })
        T.assert_eq(Attribution.ResolvePlayer(arrow), p2, "projectile resolves to owner player")

        -- 4. Damage taken: damageresolved reflects mitigation & avoids double count with healthdelta
        now = 103.0
        p1.components.combat:GetAttacked_Internal(boss, 75, nil, nil, nil, 15) -- 60 mitigated, 15 resolved
        -- Mounted redirect: damage=75, damageresolved=0 -> should record 0
        now = 103.5
        p1.components.combat:GetAttacked_Internal(boss, 75, nil, nil, nil, 0)
        -- Non-combat fire damage on player -> recorded once, non-renewing
        now = 104.0
        local p1_hp = p1.components.health
        local p1_old = p1_hp.currenthealth / p1_hp.maxhealth
        p1_hp.currenthealth = p1_hp.currenthealth - 10
        p1:PushEvent("healthdelta", {
            oldpercent = p1_old,
            newpercent = p1_hp.currenthealth / p1_hp.maxhealth,
            amount = -10,
            cause = "fire",
        })

        -- 5. Armor mitigation (Inventory:ApplyDamage) & durability loss (Armor:TakeDamage)
        local helmet = make_entity({
            GUID = 9101,
            prefab = "footballhat",
            name = "橄榄球头盔",
            components = {
                inventoryitem = { owner = p1 },
                armor = {
                    condition = 315,
                    maxcondition = 315,
                    absorb_percent = 0.8,
                    GetAbsorption = function(self) return self.absorb_percent end,
                    TakeDamage = function(self, dmg)
                        self.condition = math.max(0, self.condition - dmg)
                    end,
                },
            },
        })
        helmet.components.armor.inst = helmet
        env.ApplyComponent("armor", helmet.components.armor)

        local indestructible_armor = make_entity({
            GUID = 9102,
            prefab = "armor_voidcloth",
            name = "虚空风帽",
            components = {
                inventoryitem = { owner = p1 },
                armor = {
                    indestructible = true,
                    condition = 100,
                    maxcondition = 100,
                    TakeDamage = function() end,
                },
            },
        })
        indestructible_armor.components.armor.inst = indestructible_armor
        env.ApplyComponent("armor", indestructible_armor.components.armor)

        local inv = {
            inst = p1,
            equipslots = { head = helmet },
            ApplyDamage = function(self, damage, attacker, weapon, spdamage)
                local absorbed = damage * 0.8
                helmet.components.armor:TakeDamage(absorbed)
                local out_sp = nil
                if spdamage and spdamage.planar then
                    -- Suppose planar defense absorbs 10 planar damage
                    local left = math.max(0, spdamage.planar - 10)
                    out_sp = left > 0 and { planar = left } or nil
                end
                return damage - absorbed, out_sp
            end,
        }
        env.ApplyComponent("inventory", inv)

        now = 105.0
        inv:ApplyDamage(75, boss, nil, { planar = 15 }) -- 60 physical + 10 planar absorbed = 70 mitigation; 60 armor_loss
        indestructible_armor.components.armor:TakeDamage(50) -- indestructible -> 0 armor_loss

        -- 6. Healing (overheal clamp + teammate Healer:Heal attribution) & Consumables
        now = 106.0
        -- p1 currently at 125/150 HP; teammate p2 uses bandage (+30 theoretical -> +25 effective)
        local bandage = make_entity({
            GUID = 9201,
            prefab = "bandage",
            name = "蜂蜜药膏",
            components = {
                healer = {
                    Heal = function(self, target, doer)
                        local hp = target.components.health
                        local old_p = hp.currenthealth / hp.maxhealth
                        hp.currenthealth = math.min(hp.maxhealth, hp.currenthealth + 30)
                        local new_p = hp.currenthealth / hp.maxhealth
                        target:PushEvent("healthdelta", {
                            oldpercent = old_p,
                            newpercent = new_p,
                            amount = 30,
                            cause = "bandage",
                        })
                        return true
                    end,
                },
            },
        })
        bandage.components.healer.inst = bandage
        env.ApplyComponent("healer", bandage.components.healer)
        bandage.components.healer:Heal(p1, p2)

        -- Failed heal should NOT count as consumable used
        local failed_salve = make_entity({
            GUID = 9202,
            prefab = "healingsalve",
            name = "治疗药膏",
            components = {
                healer = { Heal = function() return false end },
            },
        })
        failed_salve.components.healer.inst = failed_salve
        env.ApplyComponent("healer", failed_salve.components.healer)
        failed_salve.components.healer:Heal(p1, p2)

        -- p1 is now full (150/150); eating pierogi should count consumable but 0 effective healing
        now = 107.0
        p1:PushEvent("healthdelta", {
            oldpercent = 1.0,
            newpercent = 1.0,
            amount = 40,
            cause = "pierogi",
        })
        p1:PushEvent("oneat", { food = { prefab = "pierogi" }, feeder = p1 })

        -- 7. Deaths
        now = 108.0
        p1:PushEvent("death", { afflicter = boss, cause = "deerclops" })

        -- 8. Killing blow order: death -> healthdelta -> attacked -> onremove (corpse erode)
        -- Must produce exactly ONE victory summary containing the clamped 20 HP killing blow,
        -- and ZERO duplicate despawn summaries.
        local ended_summaries = {}
        collector:OnSessionEnd(function(s) table.insert(ended_summaries, s) end)
        boss:ListenForEvent("death", function()
            boss._bossmeter_dead = true
        end)
        boss:ListenForEvent("onremove", function()
            if collector:GetSession(boss.GUID) then
                collector:EndBossSession(boss.GUID, now, boss._bossmeter_dead and "victory" or "despawn")
            end
        end)

        now = 109.0
        rawget(_G, "TheWorld").state.cycles = 12
        boss.components.health.currenthealth = 20
        boss.components.combat:GetAttacked_Internal(p1, 100, darksword)
        now = 111.0
        boss:PushEvent("onremove")

        T.assert_eq(#ended_summaries, 1, "killing blow + corpse onremove produces exactly 1 session summary")
        T.assert_eq(ended_summaries[1].outcome, "victory", "single summary outcome is victory")
        local summary = ended_summaries[1]
        T.assert_eq(summary.start_day, 12, "start_day recorded from TheWorld.state.cycles + 1")
        T.assert_near(summary.start_day_time, 0.25, 1e-4, "start_day_time recorded from TheWorld.state.time")
        T.assert_eq(summary.end_day, 13, "end_day recorded when fight crosses into next day")
        for _, mid in ipairs({ "damage_total", "damage_taken", "mitigation", "deaths", "healing_done", "armor_loss", "consumables_used" }) do
            T.assert_true(summary.metrics[mid] and summary.metrics[mid].series ~= nil, "all 7 core metrics record timeseries: " .. mid)
        end

        -- Assertions for all 7 metrics
        local dmg = summary.metrics["damage_total"]
        T.assert_near(dmg.totals["KU_P1"], 59.5 + 68.0 + 20.0 + 20.0, 1e-4, "damage_total clamps overkill and sums accurately")
        T.assert_near(dmg.sources["KU_P1"]["火腿棒"], 59.5, 1e-4, "first hit attributed to hambat")
        T.assert_near(dmg.sources["KU_P1"]["暗影剑"], 88.0, 1e-4, "weapon swap + clamped killing blow attributed to darksword")
        T.assert_near(dmg.sources["KU_P1"]["火焰"], 20.0, 1e-4, "fire damage localized and not misattributed to weapon")

        local taken = summary.metrics["damage_taken"]
        T.assert_near(taken.totals["KU_P1"], 25.0, 1e-4, "damage_taken uses damageresolved (15) + fire (10), ignores redirect (0) and no double count")
        T.assert_near(taken.sources["KU_P1"]["独眼巨鹿"], 15.0, 1e-4, "combat damage_taken attributed to boss")
        T.assert_near(taken.sources["KU_P1"]["火焰灼烧"], 10.0, 1e-4, "non-combat fire damage_taken categorized as fire burn")

        local deaths = summary.metrics["deaths"]
        T.assert_eq(deaths.totals["KU_P1"], 1, "deaths recorded")
        T.assert_eq(deaths.sources["KU_P1"]["独眼巨鹿"], 1, "death source attributed to boss")

        local heal = summary.metrics["healing_done"]
        T.assert_near(heal.totals["KU_P2"], 25.0, 1e-4, "teammate healing attributed to doer (P2) and clamped against overheal")
        T.assert_eq(heal.totals["KU_P1"], nil, "full-HP overheal pierogi records 0 healing")
        T.assert_near(heal.sources["KU_P2"]["蜂蜜药膏"], 25.0, 1e-4, "healing source from healer item")

        local mit = summary.metrics["mitigation"]
        T.assert_eq(summary.metric_defs["mitigation"].category, "survival", "mitigation is categorized under survival")
        T.assert_near(mit.totals["KU_P1"], 70.0, 1e-4, "mitigation captures physical (60) + planar (10) absorption")
        T.assert_near(mit.sources["KU_P1"]["橄榄球头盔"], 70.0, 1e-4, "mitigation attributed to equipped armor")

        local armor = summary.metrics["armor_loss"]
        T.assert_near(armor.totals["KU_P1"], 60.0, 1e-4, "armor_loss captures real durability loss and ignores indestructible armor")
        T.assert_near(armor.sources["KU_P1"]["橄榄球头盔"], 60.0, 1e-4, "armor_loss attributed to helmet")

        local cons = summary.metrics["consumables_used"]
        T.assert_eq(cons.totals["KU_P2"], 1, "successful Healer:Heal counts as consumable for doer, failed heal ignored")
        T.assert_eq(cons.sources["KU_P2"]["蜂蜜药膏"], 1, "healer consumable source name")
        T.assert_eq(cons.totals["KU_P1"], 1, "oneat counts as consumable")
        T.assert_eq(cons.sources["KU_P1"]["波兰水饺"], 1, "food prefab localized via STRINGS.NAMES")

        -- 9. Generic Boss-agnostic damage_taken breakdown (GroundPounder, DoFireDamage, weapons, stimuli, SG semantics) + Mod icon metadata
        local dfly = make_entity({
            GUID = 6001,
            prefab = "dragonfly",
            name = "龙蝇",
            tags = { epic = true },
            components = {
                health = { maxhealth = 27500, currenthealth = 27500, IsDead = function(s) return s.currenthealth <= 0 end },
                combat = {},
                groundpounder = {},
            },
        })
        dfly.sg = { currentstate = { name = "attack" } }
        dfly.components.combat.inst = dfly
        dfly.components.combat.GetAttacked_Internal = function(self, attacker, damage, weapon)
            local hp = self.inst.components.health
            local old_pct = hp.currenthealth / hp.maxhealth
            hp.currenthealth = math.max(0, hp.currenthealth - damage)
            self.inst:PushEvent("healthdelta", {
                oldpercent = old_pct,
                newpercent = hp.currenthealth / hp.maxhealth,
                amount = -damage,
                afflicter = attacker,
                cause = attacker and attacker.prefab or "NIL",
            })
            self.inst:PushEvent("attacked", { attacker = attacker, damage = damage, damageresolved = damage, weapon = weapon })
        end
        dfly.components.groundpounder.inst = dfly
        dfly.components.groundpounder.DestroyRing = function(self, target)
            target.components.combat:GetAttacked_Internal(self.inst, 150, nil, nil, nil, 40)
        end
        env.ApplyComponent("combat", dfly.components.combat)
        env.ApplyComponent("groundpounder", dfly.components.groundpounder)
        DamageCollector.AttachBoss(dfly, collector)

        -- Wire DoFireDamage on p1 health component
        p1.components.health.inst = p1
        p1.components.health.currenthealth = 150
        p1.components.health.DoFireDamage = function(self, amount, doer)
            local old_pct = self.currenthealth / self.maxhealth
            self.currenthealth = math.max(0, self.currenthealth - amount)
            self.inst:PushEvent("healthdelta", {
                oldpercent = old_pct,
                newpercent = self.currenthealth / self.maxhealth,
                amount = -amount,
                afflicter = doer,
                cause = doer and doer.prefab or "fire",
            })
        end
        env.ApplyComponent("health", p1.components.health)

        local mod_sword = make_entity({
            GUID = 9901,
            prefab = "custom_flame_blade",
            name = "烈焰魔剑",
            components = {
                inventoryitem = { atlasname = "images/mod_weapons.xml", imagename = "flame_blade" },
            },
        })
        local lavae = make_entity({ GUID = 6002, prefab = "lavae", name = "岩浆虫" })
        lavae.sg = { currentstate = { name = "attack" } } -- Non-epic minion should stay clean ("岩浆虫")

        now = 200.0
        dfly.components.combat:GetAttacked_Internal(p1, 100, mod_sword)
        -- Dragonfly normal attack
        dfly.enraged = false
        dfly.sg.currentstate.name = "attack"
        p1.components.combat:GetAttacked_Internal(dfly, 75, nil, nil, nil, 15)
        -- Dragonfly enraged attack + burn
        dfly.enraged = true
        dfly.sg.currentstate.name = "attack"
        p1.components.combat:GetAttacked_Internal(dfly, 150, nil, nil, nil, 30)
        p1.components.health:DoFireDamage(5, dfly, true)
        -- Dragonfly GroundPounder outer ring hitting even after SG transitioned to idle!
        dfly.sg.currentstate.name = "idle"
        dfly.components.groundpounder:DestroyRing(p1)
        -- Minion lavae hit (non-epic, should NOT append "·普通攻击")
        p1.components.combat:GetAttacked_Internal(lavae, 50, nil, nil, nil, 12)

        local df_summary = collector:EndBossSession(6001, 210.0, "victory")
        local df_taken = df_summary.metrics["damage_taken"].sources["KU_P1"]
        T.assert_near(df_taken["龙蝇·普通攻击"], 15.0, 1e-4, "dragonfly normal attack categorized")
        T.assert_near(df_taken["龙蝇·暴怒普攻"], 30.0, 1e-4, "dragonfly enraged attack categorized")
        T.assert_near(df_taken["龙蝇·震地冲击"], 40.0, 1e-4, "groundpounder hook classifies outer shockwave ring generically")
        T.assert_near(df_taken["龙蝇·火焰灼烧"], 5.0, 1e-4, "dragonfly fire burn categorized")
        T.assert_near(df_taken["岩浆虫"], 12.0, 1e-4, "minion stays clean without generic attack suffix")

        T.assert_eq(df_summary.source_icons["烈焰魔剑"].atlas, "images/mod_weapons.xml", "mod item atlasname recorded in source_icons")
        T.assert_eq(df_summary.source_icons["烈焰魔剑"].image, "flame_blade", "mod item imagename recorded in source_icons")
        T.assert_eq(df_summary.source_icons["龙蝇·震地冲击"].prefab, "dragonfly", "boss move carries boss prefab icon meta")
        T.assert_eq(df_summary.source_icons["龙蝇·火焰灼烧"].tex, "icon_burnable.tex", "fire burn carries burnable icon meta")

        -- 10. Arbitrary unknown Mod Boss: zero per-Boss config required
        local mod_boss = make_entity({
            GUID = 7001,
            prefab = "mod_void_titan",
            name = "虚空巨像",
            tags = { epic = true },
            components = {
                health = { maxhealth = 10000, currenthealth = 10000, IsDead = function(s) return s.currenthealth <= 0 end },
                combat = {},
                groundpounder = {},
            },
        })
        mod_boss.sg = { currentstate = { name = "idle" } }
        mod_boss.components.combat.inst = mod_boss
        mod_boss.components.combat.GetAttacked_Internal = dfly.components.combat.GetAttacked_Internal
        mod_boss.components.groundpounder.inst = mod_boss
        mod_boss.components.groundpounder.DestroyRing = function(self, target)
            target.components.combat:GetAttacked_Internal(self.inst, 100, nil, nil, nil, 25)
        end
        env.ApplyComponent("combat", mod_boss.components.combat)
        env.ApplyComponent("groundpounder", mod_boss.components.groundpounder)
        DamageCollector.AttachBoss(mod_boss, collector)

        local boss_spear = make_entity({
            GUID = 7002,
            prefab = "mod_void_spear",
            name = "虚空长枪",
            components = { inventoryitem = { atlasname = "images/void.xml", imagename = "void_spear" } },
        })

        now = 300.0
        p1.components.health.currenthealth = 150
        mod_boss.components.combat:GetAttacked_Internal(p1, 200, hambat)
        -- GroundPounder on unknown state name
        mod_boss.sg.currentstate.name = "custom_weird_xyz"
        mod_boss.components.groundpounder:DestroyRing(p1)
        -- Generic StateGraph patterns (laser, charge, butt-over-run priority, combo-over-attack priority, fallback)
        mod_boss.sg.currentstate.name = "laser_cannon_loop"
        p1.components.combat:GetAttacked_Internal(mod_boss, 50, nil, nil, nil, 10)
        mod_boss.sg.currentstate.name = "charge_rush"
        p1.components.combat:GetAttacked_Internal(mod_boss, 50, nil, nil, nil, 11)
        mod_boss.sg.currentstate.name = "running_butt_pre"
        p1.components.combat:GetAttacked_Internal(mod_boss, 50, nil, nil, nil, 12)
        mod_boss.sg.currentstate.name = "attack_combo2"
        p1.components.combat:GetAttacked_Internal(mod_boss, 50, nil, nil, nil, 13)
        -- Electric stimuli
        mod_boss.sg.currentstate.name = "attack"
        p1.components.combat:GetAttacked_Internal(mod_boss, 50, nil, "electric", nil, 14)
        -- Distinct named weapon
        p1.components.combat:GetAttacked_Internal(mod_boss, 50, boss_spear, nil, nil, 16)
        -- Unknown exotic state name falls back cleanly to Boss name
        mod_boss.sg.currentstate.name = "phase_omega_xyz"
        p1.components.combat:GetAttacked_Internal(mod_boss, 50, nil, nil, nil, 17)

        local mb_summary = collector:EndBossSession(7001, 310.0, "victory")
        local mb_taken = mb_summary.metrics["damage_taken"].sources["KU_P1"]
        T.assert_near(mb_taken["虚空巨像·震地冲击"], 25.0, 1e-4, "mod boss groundpounder detected generically")
        T.assert_near(mb_taken["虚空巨像·远程技能"], 10.0, 1e-4, "mod boss laser state classified as ranged skill")
        T.assert_near(mb_taken["虚空巨像·冲锋突袭"], 11.0, 1e-4, "mod boss charge state classified as rush")
        T.assert_near(mb_taken["虚空巨像·飞跃重压"], 12.0, 1e-4, "running_butt_pre prioritizes leap/butt over run")
        T.assert_near(mb_taken["虚空巨像·连击"], 13.0, 1e-4, "attack_combo2 prioritizes combo over normal attack")
        T.assert_near(mb_taken["虚空巨像·电击"], 14.0, 1e-4, "electric stimuli classified generically")
        T.assert_near(mb_taken["虚空巨像·虚空长枪"], 16.0, 1e-4, "distinct named boss weapon classified with weapon name")
        T.assert_eq(mb_summary.source_icons["虚空巨像·虚空长枪"].atlas, "images/void.xml", "boss weapon icon meta preserved")
        T.assert_near(mb_taken["虚空巨像"], 17.0, 1e-4, "unknown exotic state falls back cleanly to boss name")
    end)

    rawset(_G, "GetTime", orig_get_time)
    rawset(_G, "STRINGS", orig_strings)
    rawset(_G, "TheWorld", orig_world)

    if not ok then
        error(err, 0)
    end
end
