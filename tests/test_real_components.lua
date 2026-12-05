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
        local boss = spawn_boss("deerclops", "独眼巨鹿", 200, 100)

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
        T.assert_near(dmg_m.sources["KU_REAL_1"]["火腿棒"], 60, 0.01, "first hit attributed to hambat")
        T.assert_near(dmg_m.sources["KU_REAL_1"]["暗影刀"], 140, 0.01, "weapon swap + killing blow attributed to darksword")

        -- Verify mitigation & damage_taken on p2 (no double count!)
        local mit_m = rep.metrics["mitigation"]
        T.assert_near(mit_m.totals["KU_REAL_2"], 80, 0.01, "real inventory ApplyDamage recorded 80 mitigation")
        T.assert_near(mit_m.sources["KU_REAL_2"]["橄榄球头盔"], 40, 0.01, "mitigation split 40 to footballhat")
        T.assert_near(mit_m.sources["KU_REAL_2"]["木甲"], 40, 0.01, "mitigation split 40 to armorwood")

        local taken_m = rep.metrics["damage_taken"]
        T.assert_near(taken_m.totals["KU_REAL_2"], 20, 0.01, "p2 damage_taken is 20 (no healthdelta double count)")
        T.assert_near(taken_m.totals["KU_REAL_1"], 15, 0.01, "p1 damage_taken captured 15 fire damage")

        -- Verify healing_done: p1 healed p2 for 20 (clamped) + ate meatballs for 15 (clamped) = 35; SetPercent/SetMaxHealth = 0
        local heal_m = rep.metrics["healing_done"]
        T.assert_near(heal_m.totals["KU_REAL_1"], 35, 0.01, "p1 healing_done = 20 (salve on p2) + 15 (meatballs), ignoring SetPercent/SetMaxHealth")

        -- Verify consumables_used: p1 used 1 salve + 1 meatballs = 2
        local cons_m = rep.metrics["consumables_used"]
        T.assert_eq(cons_m.totals["KU_REAL_1"], 2, "p1 consumables_used = 2 (salve + meatballs)")
    end)

    shim:Teardown()
    if not ok then
        error(err, 0)
    end
end
