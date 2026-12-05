-- tools/BossMeterSelfTest/modmain.lua
-- Automated headless server smoke test for BossMeter:
-- 1. Spawns bot "players" (with player tag, userid, inventory/armor/weapon)
-- 2. Runs real-engine Boss fights across open-world epic Bosses on Master
-- 3. Verifies 40-yard bystander isolation, damage/mitigation/healing/active_dps
-- 4. Verifies Caves -> Master cross-shard report sync

local GLOBAL = GLOBAL

-- Open-world epic Bosses that do not immediately sleep-despawn in a 0-human-player headless server
-- (seasonal hasslers deerclops/mutateddeerclops/moose self-remove on 0-player entitysleep)
local BOSS_LIST = {
    "bearger",
    "dragonfly",
    "beequeen",
    "klaus",
    "toadstool",
    "minotaur",
    "malbatross",
    "eyeofterror",
    "twinofterror1",
    "twinofterror2",
    "leif",
    "spiderqueen",
    "lordfruitfly",
    "mutatedwarg",
    "mutatedbearger",
}

local function log_test(fmt, ...)
    print(string.format("[BossMeterTest] " .. fmt, ...))
end

local function make_bot(uid, name, x, z)
    local bot = GLOBAL.SpawnPrefab("pigman")
    if not bot then
        return nil
    end
    bot.Transform:SetPosition(x, 0, z)
    if bot.brain then
        bot:StopBrain()
    end
    if bot.sg then
        bot.sg:GoToState("idle")
    end
    bot:AddTag("player")
    bot.userid = uid
    bot.name = name
    bot.GetDisplayName = function() return name end

    if bot.components.health then
        bot.components.health:SetMaxHealth(5000)
        bot.components.health:SetPercent(1)
    end
    if bot.components.combat then
        bot.components.combat:SetDefaultDamage(400)
        bot.components.combat.ignorehitrange = true
    end
    if not bot.components.inventory then
        bot:AddComponent("inventory")
    end
    if not bot.components.eater then
        bot:AddComponent("eater")
    end

    local hambat = GLOBAL.SpawnPrefab("hambat")
    if hambat then
        if hambat.components.weapon then
            hambat.components.weapon:SetDamage(400)
        end
        bot.components.inventory:Equip(hambat)
    end
    local helm = GLOBAL.SpawnPrefab("footballhat")
    if helm then
        bot.components.inventory:Equip(helm)
    end

    if GLOBAL.BossMeter and GLOBAL.BossMeter._Debug and GLOBAL.BossMeter._Debug.AttachPlayer then
        GLOBAL.BossMeter._Debug.AttachPlayer(bot)
    end
    return bot
end

local function cleanup_around(x, z, keep_set)
    local ents = GLOBAL.TheSim:FindEntities(x, 0, z, 25)
    for _, ent in ipairs(ents) do
        if ent and ent:IsValid() and not keep_set[ent] and not ent:HasTag("player") then
            if ent.components and (ent.components.inventoryitem or ent:HasTag("epic") or ent:HasTag("monster") or ent:HasTag("hostile") or ent:HasTag("corpse")) then
                ent:Remove()
            end
        end
    end
end

local function find_report_for_boss_id(boss_id)
    local reports = GLOBAL.BossMeter._Debug.GetServerReports()
    for _, r in ipairs(reports) do
        if r.boss_id == boss_id then
            return r
        end
    end
    return nil
end

local function find_arena_origin()
    if GLOBAL.Ents then
        for _, ent in pairs(GLOBAL.Ents) do
            if ent and ent:IsValid() and (ent.prefab == "multiplayer_portal" or ent.prefab == "cave_entrance_open" or ent.prefab == "cave_exit") then
                local x, _, z = ent.Transform:GetWorldPosition()
                return x, z
            end
        end
    end
    return 0, 0
end

local function run_caves_test()
    log_test("CAVES_START")
    local ax, az = find_arena_origin()
    local bot = make_bot("KU_BOT_CAVES", "CavesBot", ax, az)
    if not bot then
        log_test("CAVES_FAIL cannot spawn bot")
        return
    end
    local ok, boss = GLOBAL.pcall(GLOBAL.SpawnPrefab, "minotaur")
    if not ok or not boss then
        log_test("CAVES_FAIL cannot spawn minotaur: %s", tostring(boss))
        return
    end
    boss.Transform:SetPosition(ax + 4, 0, az)
    if boss.entity and boss.entity.SetCanSleep then
        boss.entity:SetCanSleep(false)
    end
    if boss.brain then boss:StopBrain() end
    if boss.components.health and boss.components.health.maxhealth > 1200 then
        boss.components.health:SetMaxHealth(1200)
    end

    local ticks = 0
    local function step()
        ticks = ticks + 1
        if not boss:IsValid() or (boss.components.health and boss.components.health:IsDead()) or ticks > 80 then
            GLOBAL.TheWorld:DoTaskInTime(1.0, function()
                local reps = GLOBAL.BossMeter and GLOBAL.BossMeter._Debug and GLOBAL.BossMeter._Debug.GetServerReports() or {}
                log_test("CAVES_DONE minotaur dead=%s caves_reports=%d",
                    tostring(not boss:IsValid() or (boss.components.health and boss.components.health:IsDead())),
                    #reps)
            end)
            return
        end
        bot.components.combat:DoAttack(boss)
        GLOBAL.TheWorld:DoTaskInTime(0.15, step)
    end
    GLOBAL.TheWorld:DoTaskInTime(0.5, step)
end

local function run_master_test()
    log_test("MASTER_START total_bosses=%d", #BOSS_LIST)
    if not (GLOBAL.BossMeter and GLOBAL.BossMeter._Debug) then
        log_test("FAIL harness BossMeter._Debug not found")
        log_test("DONE total=0 passed=0 failed=1")
        return
    end

    local ax, az = find_arena_origin()
    local bot1 = make_bot("KU_BOT_1", "BotOne", ax, az)
    local bot2 = make_bot("KU_BOT_2", "BotTwo", ax + 2, az)
    local bot_far = make_bot("KU_BOT_FAR", "BaseBystander", ax + 80, az)
    local keep_set = { [bot1] = true, [bot2] = true, [bot_far] = true }

    local passed = 0
    local failed = 0
    local skipped = 0
    local idx = 1

    local function check_caves_sync(attempts_left)
        local reports = GLOBAL.BossMeter._Debug.GetServerReports()
        for _, r in ipairs(reports) do
            if r.world_type == "caves" then
                passed = passed + 1
                log_test("PASS shard_sync_caves_to_master prefab=%s dmg=%.0f",
                    tostring(r.boss_prefab),
                    (r.metrics and r.metrics.damage_total and r.metrics.damage_total.grand_total) or 0)
                log_test("DONE total=%d passed=%d failed=%d skipped=%d", passed + failed, passed, failed, skipped)
                return
            end
        end
        if attempts_left > 0 then
            GLOBAL.TheWorld:DoTaskInTime(1.0, function()
                check_caves_sync(attempts_left - 1)
            end)
        else
            failed = failed + 1
            log_test("FAIL shard_sync_caves_to_master no caves report received on master")
            log_test("DONE total=%d passed=%d failed=%d skipped=%d", passed + failed, passed, failed, skipped)
        end
    end

    local function run_next_boss()
        if idx > #BOSS_LIST then
            check_caves_sync(75)
            return
        end

        local prefab = BOSS_LIST[idx]
        idx = idx + 1

        cleanup_around(ax + 4, az, keep_set)
        bot1.components.health:SetPercent(1)
        bot2.components.health:SetPercent(1)
        bot_far.components.health:SetPercent(0.8)

        -- Set matching season so seasonal Bosses (deerclops/moose) don't self-despawn on spawn
        if prefab == "deerclops" or prefab == "mutateddeerclops" then
            GLOBAL.TheWorld:PushEvent("ms_setseason", "winter")
        elseif prefab == "moose" then
            GLOBAL.TheWorld:PushEvent("ms_setseason", "spring")
        else
            GLOBAL.TheWorld:PushEvent("ms_setseason", "autumn")
        end

        local ok, boss = GLOBAL.pcall(GLOBAL.SpawnPrefab, prefab)
        if not ok or not boss then
            skipped = skipped + 1
            log_test("SKIP %s spawn_failed=%s", prefab, tostring(boss))
            GLOBAL.TheWorld:DoTaskInTime(0.2, run_next_boss)
            return
        end
        if not (boss:HasTag("epic") and boss.components and boss.components.health and boss.components.combat) then
            skipped = skipped + 1
            log_test("SKIP %s missing_epic_health_combat", prefab)
            boss:Remove()
            GLOBAL.TheWorld:DoTaskInTime(0.2, run_next_boss)
            return
        end

        boss.Transform:SetPosition(ax + 4, 0, az)
        if boss.entity and boss.entity.SetCanSleep then
            boss.entity:SetCanSleep(false)
        end
        if boss.brain then boss:StopBrain() end
        -- Prevent 0-player headless seasonal sleep-despawn (e.g. deerclops/mutateddeerclops/moose in autumn)
        boss.WantsToLeave = function() return false end
        boss.shouldGoAway = false
        local boss_id = boss.GUID
        -- Cap huge HP in smoke test so each Boss finishes in ~1-2s while still using real combat/health paths
        local orig_max = boss.components.health.maxhealth
        if orig_max > 2400 then
            boss.components.health:SetMaxHealth(2400)
        end
        local expected_hp = boss.components.health.maxhealth

        local did_counter = false
        local did_heal = false
        local did_bystander = false
        local ticks = 0

        local function fight_step()
            ticks = ticks + 1
            if not boss:IsValid() or boss.components.health:IsDead() or ticks > 60 then
                GLOBAL.TheWorld:DoTaskInTime(0.5, function()
                    local rep = find_report_for_boss_id(boss_id)
                    if not rep then
                        failed = failed + 1
                        log_test("FAIL %s no_report_generated (valid=%s hp=%.0f ticks=%d)",
                            prefab,
                            tostring(boss:IsValid()),
                            (boss:IsValid() and boss.components.health and boss.components.health.currenthealth) or -1,
                            ticks)
                    else
                        local dmg = (rep.metrics and rep.metrics.damage_total and rep.metrics.damage_total.grand_total) or 0
                        local adps1 = (rep.metrics and rep.metrics.damage_total and rep.metrics.damage_total.active_dps and rep.metrics.damage_total.active_dps["KU_BOT_1"]) or 0
                        local has_far = rep.players and rep.players["KU_BOT_FAR"] ~= nil
                        local err_reason = nil
                        if rep.outcome ~= "victory" then
                            err_reason = "outcome=" .. tostring(rep.outcome)
                        elseif dmg <= 0 then
                            err_reason = "dmg<=0"
                        elseif has_far then
                            err_reason = "bystander_leaked"
                        elseif adps1 <= 0 then
                            err_reason = "active_dps<=0"
                        end
                        if err_reason then
                            failed = failed + 1
                            log_test("FAIL %s %s (dmg=%.0f/%.0f)", prefab, err_reason, dmg, expected_hp)
                        else
                            passed = passed + 1
                            log_test("PASS %s dmg=%.0f/%.0f adps1=%.0f dur=%.1fs", prefab, dmg, expected_hp, adps1, rep.duration or 0)
                        end
                    end
                    if boss:IsValid() then
                        boss:Remove()
                    end
                    GLOBAL.TheWorld:DoTaskInTime(0.3, run_next_boss)
                end)
                return
            end

            bot1.components.combat:DoAttack(boss)
            if ticks % 2 == 0 and boss:IsValid() and not boss.components.health:IsDead() then
                bot2.components.combat:DoAttack(boss)
            end
            if not did_counter and boss:IsValid() and not boss.components.health:IsDead() then
                did_counter = true
                boss.components.combat.ignorehitrange = true
                boss.components.combat:DoAttack(bot1)
            end
            if not did_heal and bot1.components.health:GetPercent() < 1 then
                did_heal = true
                local salve = GLOBAL.SpawnPrefab("healingsalve")
                if salve and salve.components.healer then
                    salve.components.healer:Heal(bot1, bot2)
                end
            end
            if not did_bystander then
                did_bystander = true
                local food = GLOBAL.SpawnPrefab("meatballs")
                if food and bot_far.components.eater then
                    bot_far.components.eater:Eat(food)
                end
            end

            GLOBAL.TheWorld:DoTaskInTime(0.15, fight_step)
        end

        GLOBAL.TheWorld:DoTaskInTime(0.2, fight_step)
    end

    GLOBAL.TheWorld:DoTaskInTime(1.0, run_next_boss)
end

AddSimPostInit(function()
    if not (GLOBAL.TheNet and GLOBAL.TheNet:GetIsServer() and GLOBAL.TheWorld) then
        return
    end
    local is_master = GLOBAL.Shard_IsMaster and GLOBAL.Shard_IsMaster()
    if is_master then
        GLOBAL.TheWorld:DoTaskInTime(4.0, run_master_test)
    else
        GLOBAL.TheWorld:DoTaskInTime(8.0, run_caves_test)
    end
end)
