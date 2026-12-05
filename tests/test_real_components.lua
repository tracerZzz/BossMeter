-- tests/test_real_components.lua
-- L2 offline tests: loads REAL DST components (health, combat, inventory, armor,
-- healer, eater, weapon, edible) from ../dst_scripts/scripts/ and verifies BossMeter
-- hooks against genuine DST event ordering and component signatures.

local Collector = require("bossmeter/core/collector")
local MetricsInit = require("bossmeter/metrics/init")
local EngineShim = require("real/engine_shim")

return function(T)
    if not EngineShim.IsAvailable() then
        print("  [SKIP] ../dst_scripts/scripts not found; skipping L2 real-component tests")
        return
    end

    local shim = EngineShim.New()
    local ok, err = pcall(function()
        local collector = Collector.New()
        MetricsInit.RegisterBuiltins(collector)

        local ended_reports = {}
        collector:OnSessionEnd(function(summary)
            table.insert(ended_reports, summary)
        end)

        local env = shim:CreateModEnv()
        MetricsInit.AttachServerHooks(env, collector, { combat_timeout = 30 })

        -- Helper: spawn a player with real health, combat, inventory, eater
        local function spawn_player(uid, name, prefab, x, z)
            local p = shim:SpawnEntity({
                is_player = true,
                userid = uid,
                name = name,
                prefab = prefab or "wilson",
                x = x or 0,
                z = z or 0,
            })
            local h = p:AddComponent("health")
            h:SetMaxHealth(150)
            local c = p:AddComponent("combat")
            c:SetDefaultDamage(10)
            p:AddComponent("inventory")
            p:AddComponent("eater")
            return shim:FinalizeEntity(p)
        end

        -- Helper: spawn a weapon item
        local function spawn_weapon(prefab, dmg)
            local w = shim:SpawnEntity({ prefab = prefab })
            local wc = w:AddComponent("weapon")
            wc:SetDamage(dmg)
            w:AddComponent("inventoryitem")
            local eq = w:AddComponent("equippable")
            eq.equipslot = EQUIPSLOTS.HANDS
            return w
        end

        -- Helper: spawn an armor item
        local function spawn_armor(prefab, slot, max_cond, absorb_pct)
            local a = shim:SpawnEntity({ prefab = prefab })
            local ac = a:AddComponent("armor")
            ac:InitCondition(max_cond, absorb_pct)
            a:AddComponent("inventoryitem")
            local eq = a:AddComponent("equippable")
            eq.equipslot = slot
            return a
        end

        -- Helper: spawn a boss with real health & combat
        local function spawn_boss(prefab, name, max_hp, dmg)
            local b = shim:SpawnEntity({
                is_boss = true,
                prefab = prefab,
                name = name,
                x = 2,
                z = 0,
            })
            local h = b:AddComponent("health")
            h:SetMaxHealth(max_hp)
            local c = b:AddComponent("combat")
            c:SetDefaultDamage(dmg or 75)
            return shim:FinalizeEntity(b)
        end

        -- =====================================================================
        -- Test 1: Real Combat:DoAttack -> first hit weapon, weapon swap, killing blow
        -- =====================================================================
        local p1 = spawn_player("KU_REAL_1", "Wilson", "wilson", 0, 0)
        local p2 = spawn_player("KU_REAL_2", "Wolfgang", "wolfgang", 1, 0)
        local boss = spawn_boss("deerclops", "Deerclops", 200, 100)

        local hambat = spawn_weapon("hambat", 60)
        local darksword = spawn_weapon("darksword", 90)
        p1.components.inventory:Equip(hambat)

        -- Hit 1 (first hit ever): must attribute to hambat (not nil/unarmed)
        shim:AdvanceTime(1)
        p1.components.combat:DoAttack(boss)
        T.assert_eq(boss.components.health.currenthealth, 140, "real combat hit 1 reduces boss HP to 140")

        -- Swap weapon to darksword and hit 2
        shim:AdvanceTime(1)
        p1.components.inventory:Equip(darksword)
        p1.components.combat:DoAttack(boss)
        T.assert_eq(boss.components.health.currenthealth, 50, "real combat hit 2 reduces boss HP to 50")

        -- =====================================================================
        -- Test 2: Real Inventory:ApplyDamage + Multi-Armor mitigation + damage_taken
        -- =====================================================================
        local helm = spawn_armor("footballhat", EQUIPSLOTS.HEAD, 450, 0.8)
        local suit = spawn_armor("armorwood", EQUIPSLOTS.BODY, 450, 0.8)
        p2.components.inventory:Equip(helm)
        p2.components.inventory:Equip(suit)

        shim:AdvanceTime(1)
        boss.components.combat:DoAttack(p2)
        -- 100 raw dmg with 80% absorb => 80 mitigated, 20 resolved damage taken
        T.assert_near(p2.components.health.currenthealth, 130, 0.01, "real armor leaves 20 HP damage taken")

        -- =====================================================================
        -- Test 3: Real Healer:Heal (teammate attribution + overheal clamping)
        -- =====================================================================
        local salve = shim:SpawnEntity({ prefab = "healingsalve" })
        local hc = salve:AddComponent("healer")
        hc:SetHealthAmount(30) -- p2 only missing 20 HP -> effective heal must be clamped to 20
        shim:AdvanceTime(1)
        hc:Heal(p2, p1)
        T.assert_near(p2.components.health.currenthealth, 150, 0.01, "real healer restores p2 to full")

        -- =====================================================================
        -- Test 4: Real Health:SetMaxHealth / SetPercent / DeltaPenalty must NOT count as healing or damage_taken
        -- =====================================================================
        shim:AdvanceTime(1)
        p1.components.health:SetPercent(0.5)
        p1.components.health:SetPercent(1.0)
        p1.components.health:SetMaxHealth(200)
        p1.components.health:DeltaPenalty(0.1)
        p1.components.health:DeltaPenalty(-0.1)
        p1.components.health:SetPercent(1.0)

        -- =====================================================================
        -- Test 5: Real Health:DoFireDamage -> damage_taken with fire attribution
        -- =====================================================================
        shim:AdvanceTime(1)
        p1.components.health:DoFireDamage(15, boss, true)
        T.assert_near(p1.components.health.currenthealth, 185, 0.01, "real DoFireDamage deals 15 HP")

        -- =====================================================================
        -- Test 6: Real Eater:Eat -> consumables_used + clamped healing_done
        -- =====================================================================
        local meatballs = shim:SpawnEntity({ prefab = "meatballs" })
        local ed = meatballs:AddComponent("edible")
        ed.foodtype = FOODTYPE.MEAT
        ed.healthvalue = 25 -- p1 only missing 15 HP -> clamped to 15
        ed.hungervalue = 62.5
        shim:AdvanceTime(1)
        p1.components.eater:Eat(meatballs)

        -- =====================================================================
        -- Test 7: Killing blow (overkill 90 on 50 HP) + subsequent boss:Remove()
        -- =====================================================================
        shim:AdvanceTime(1)
        p1.components.combat:DoAttack(boss) -- deals 90, clamped to 50; death fires BEFORE healthdelta in DST
        shim:AdvanceTime(0.1)
        boss:Remove() -- must NOT emit a duplicate despawn report

        T.assert_eq(#ended_reports, 1, "exactly 1 victory report emitted (no duplicate despawn)")
        local rep = ended_reports[1]
        T.assert_eq(rep.outcome, "victory", "real killing blow outcome is victory")

        -- Verify damage_total: 60 (hambat) + 90 (darksword) + 50 (clamped killing blow) = 200
        local dmg_m = rep.metrics["damage_total"]
        T.assert_near(dmg_m.grand_total, 200, 0.01, "total damage equals exact boss max_hp (overkill clamped)")
        T.assert_near(dmg_m.sources["KU_REAL_1"]["hambat"], 60, 0.01, "first hit attributed to hambat")
        T.assert_near(dmg_m.sources["KU_REAL_1"]["darksword"], 140, 0.01, "weapon swap + killing blow attributed to darksword")

        -- Verify mitigation & damage_taken on p2 (no double count!)
        local mit_m = rep.metrics["mitigation"]
        T.assert_near(mit_m.totals["KU_REAL_2"], 80, 0.01, "real inventory ApplyDamage recorded 80 mitigation")
        T.assert_near(mit_m.sources["KU_REAL_2"]["footballhat"], 40, 0.01, "mitigation split 40 to footballhat")
        T.assert_near(mit_m.sources["KU_REAL_2"]["armorwood"], 40, 0.01, "mitigation split 40 to armorwood")

        local taken_m = rep.metrics["damage_taken"]
        T.assert_near(taken_m.totals["KU_REAL_2"], 20, 0.01, "p2 damage_taken is 20 (no healthdelta double count)")
        T.assert_near(taken_m.totals["KU_REAL_1"], 15, 0.01, "p1 damage_taken captured 15 fire damage")

        -- Verify healing_done: p1 healed p2 for 20 (clamped) + ate meatballs for 15 (clamped) = 35; SetPercent/SetMaxHealth = 0
        local heal_m = rep.metrics["healing_done"]
        T.assert_near(heal_m.totals["KU_REAL_1"], 35, 0.01, "p1 healing_done = 20 (salve on p2) + 15 (meatballs), ignoring SetPercent/SetMaxHealth")

        -- Verify consumables_used: p1 used 1 salve + 1 meatballs = 2
        local cons_m = rep.metrics["consumables_used"]
        T.assert_eq(cons_m.totals["KU_REAL_1"], 2, "p1 consumables_used = 2 (salve + meatballs)")

        -- =====================================================================
        -- Test 8: Wanda real OldAger (redirected damage drain + no double count)
        -- =====================================================================
        local boss2 = spawn_boss("bearger", "Bearger", 300, 50)
        local wanda = spawn_player("KU_WANDA", "Wanda", "wanda", 1, 0)
        wanda.components.health:SetMaxHealth(60) -- 60 age-years
        local oldager = wanda:AddComponent("oldager")
        wanda.components.health.redirect = function(inst, amount, overtime, cause, ignore_invincible, afflicter, ignore_absorb)
            return oldager:OnTakeDamage(amount, overtime, cause, ignore_invincible, afflicter, ignore_absorb)
        end
        oldager:AddValidHealingCause("pocketwatch_heal")

        shim:AdvanceTime(1)
        -- Start session & Boss hits Wanda for 50 raw HP -> redirected into oldager (50 * 0.4 = 20 years)
        boss2.components.combat:DoAttack(wanda)
        -- Simulate 5 seconds of OldAger:OnUpdate ticking down the damage_remaining
        for _ = 1, 50 do
            oldager:OnUpdate(0.1)
            shim:AdvanceTime(0.1)
        end
        -- Heal Wanda with pocketwatch_heal (+10 years -> 25 HP equivalent)
        wanda.components.health:DoDelta(25, false, "pocketwatch_heal")
        for _ = 1, 60 do
            oldager:OnUpdate(0.1)
            shim:AdvanceTime(0.1)
        end

        -- =====================================================================
        -- Test 9: Mounted player (Beefalo riding offense + redirected mitigation + Warly food buffs)
        -- =====================================================================
        local rider_p = spawn_player("KU_RIDER", "BeefaloRider", "wilson", 1, 0)
        local beefalo = shim:SpawnEntity({ prefab = "beefalo", name = "Beefalo", x = 1, z = 0 })
        beefalo:AddComponent("health"):SetMaxHealth(1000)
        local bc = beefalo:AddComponent("combat")
        bc:SetDefaultDamage(50)
        local war_saddle = shim:SpawnEntity({ prefab = "saddle_war", name = "War Saddle" })
        war_saddle.components.saddler = { GetBonusDamage = function() return 16 end }
        rider_p.components.rider = {
            IsRiding = function() return true end,
            GetMount = function() return beefalo end,
            GetSaddle = function() return war_saddle end,
        }
        rider_p.components.debuffable = {
            HasDebuff = function(_, id) return id == "buff_attack" or id == "buff_electricattack" end,
        }
        rider_p.components.combat.redirectdamagefn = function() return beefalo end

        shim:AdvanceTime(1)
        boss2.components.combat:DoAttack(rider_p)
        T.assert_near(rider_p.components.health.currenthealth, 150, 0.01, "mounted rider took 0 direct HP damage")
        T.assert_near(beefalo.components.health.currenthealth, 950, 0.01, "beefalo absorbed 50 redirected damage")

        -- Mounted player melee-attacks boss2 -> deals 50 + 16 = 66 attributed to "mount:beefalo:saddle_war"
        shim:AdvanceTime(1)
        rider_p.components.combat:DoAttack(boss2)
        T.assert_near(boss2.components.health.currenthealth, 234, 0.01, "mounted melee attack dealt 66 (beefalo 50 + war saddle 16)")

        -- =====================================================================
        -- Test 10: Real Projectile component attribution (projectile.owner -> player)
        -- =====================================================================
        local proj_ent = shim:SpawnEntity({ prefab = "blowdart_pipe", name = "Blow Dart", x = 1, z = 0 })
        local proj = proj_ent:AddComponent("projectile")
        proj.owner = wanda
        proj.attacker = wanda
        local pw = proj_ent:AddComponent("weapon")
        pw:SetDamage(100)
        shim:AdvanceTime(1)
        boss2.components.combat:GetAttacked(wanda, 100, proj_ent)
        T.assert_near(boss2.components.health.currenthealth, 134, 0.01, "projectile hit dealt 100 to boss2")

        -- =====================================================================
        -- Test 11: Real GroundPounder AoE slam hitting nearby player
        -- =====================================================================
        local gp = boss2:AddComponent("groundpounder")
        gp.groundpounddamagemult = 1
        rider_p.components.combat.redirectdamagefn = nil
        local prev_find = TheSim.FindEntities
        TheSim.FindEntities = function() return { rider_p } end
        shim:AdvanceTime(1)
        gp:DestroyPoints({ boss2:GetPosition() }, false, true, false, false, false)
        TheSim.FindEntities = prev_find
        T.assert_true(rider_p.components.health.currenthealth < 150, "real GroundPounder damaged dismounted player")

        -- Finish boss2
        shim:AdvanceTime(1)
        boss2.components.combat:GetAttacked(wanda, 250, proj_ent)
        shim:AdvanceTime(0.1)

        T.assert_eq(#ended_reports, 2, "second boss report emitted")
        local rep2 = ended_reports[2]
        -- Wanda took ~20 age-years of damage (not 50+20 double counted) and healed ~10 age-years
        local w_taken = rep2.metrics["damage_taken"].totals["KU_WANDA"] or 0
        local w_heal = rep2.metrics["healing_done"].totals["KU_WANDA"] or 0
        T.assert_true(w_taken >= 19 and w_taken <= 22, "Wanda oldager damage_taken captured without double-count (got " .. tostring(w_taken) .. ")")
        T.assert_true(w_heal >= 9 and w_heal <= 11, "Wanda pocketwatch_heal captured via oldager (got " .. tostring(w_heal) .. ")")

        -- Rider's damage_taken should ONLY be the GroundPounder hit (50), while mount absorption (50) is in mitigation
        local r_taken = rep2.metrics["damage_taken"].totals["KU_RIDER"] or 0
        T.assert_near(r_taken, 50, 0.01, "rider damage_taken excludes beefalo-redirected hit and includes GroundPounder hit")
        T.assert_near(rep2.metrics["mitigation"].totals["KU_RIDER"], 50, 0.01, "beefalo-redirected 50 damage recorded in rider mitigation")
        T.assert_near(rep2.metrics["mitigation"].sources["KU_RIDER"]["beefalo"], 50, 0.01, "mount mitigation source attributed to beefalo")
        T.assert_near(rep2.metrics["damage_total"].sources["KU_RIDER"]["mount:beefalo:saddle_war"], 66, 0.01, "mounted melee attack attributed to mount:beefalo:saddle_war")

        -- Warly combat buffs recorded on rider_p
        T.assert_true(rep2.player_buffs and rep2.player_buffs["KU_RIDER"] and rep2.player_buffs["KU_RIDER"]["buff_attack"] == true, "Warly buff_attack recorded")
        T.assert_true(rep2.player_buffs and rep2.player_buffs["KU_RIDER"] and rep2.player_buffs["KU_RIDER"]["buff_electricattack"] == true, "Warly buff_electricattack recorded")

        -- Projectile damage attributed to Wanda (100 + 134 clamped = 234)
        T.assert_near(rep2.metrics["damage_total"].totals["KU_WANDA"], 234, 0.01, "projectile damage attributed to Wanda")
        T.assert_near(rep2.metrics["damage_total"].sources["KU_WANDA"]["blowdart_pipe"], 234, 0.01, "projectile source name attributed to blowdart_pipe")
    end)

    shim:Teardown()
    if not ok then
        error(err, 0)
    end
end
