-- tools/BossMeterSelfTest/modmain.lua
-- Interactive + Headless automated self-test harness for BossMeter on the dev server.
--
-- In-game chat commands (run as any player on Master or Caves):
--   /bmtest            -> teleport to arena and run full Boss suite while spectating
--   /bmtest all        -> same as /bmtest
--   /bmtest <prefab>   -> teleport to arena and test a single Boss (e.g. /bmtest beequeen)
--   /bmtest list       -> print all supported Boss prefabs
--   /bmtest stop       -> abort running test and clean up arena
--
-- Server console API:
--   BossMeterTest.Start()          -> run full suite
--   BossMeterTest.RunBoss(prefab)  -> run single Boss
--   BossMeterTest.Stop()           -> abort & clean up

local GLOBAL = GLOBAL

local FULL_BOSS_LIST = {
    "deerclops",
    "bearger",
    "moose",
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
    "mutateddeerclops",
    "mutatedbearger",
}

local HEADLESS_SKIP = {
    deerclops = true,
    moose = true,
    mutateddeerclops = true,
}

local active_run = nil

local function log_test(fmt, ...)
    local msg = string.format("[BossMeterTest] " .. fmt, ...)
    print(msg)
    return msg
end

local function announce(fmt, ...)
    local msg = log_test(fmt, ...)
    if GLOBAL.TheNet and GLOBAL.TheNet.SystemMessage then
        GLOBAL.TheNet:SystemMessage(msg)
    end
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

local function make_bot(uid, name, x, z)
    local bot = GLOBAL.SpawnPrefab("pigman")
    if not bot then
        return nil
    end
    bot.Transform:SetPosition(x, 0, z)
    if bot.entity and bot.entity.SetCanSleep then
        bot.entity:SetCanSleep(false)
    end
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
    local ents = GLOBAL.TheSim:FindEntities(x, 0, z, 28)
    for _, ent in ipairs(ents) do
        if ent and ent:IsValid() and not (keep_set and keep_set[ent]) and not ent:HasTag("player") then
            if ent.components and (ent.components.inventoryitem or ent:HasTag("epic") or ent:HasTag("monster") or ent:HasTag("hostile") or ent:HasTag("corpse")) then
                ent:Remove()
            end
        end
    end
end

local function find_report_for_boss_id(boss_id)
    local reports = GLOBAL.BossMeter and GLOBAL.BossMeter._Debug and GLOBAL.BossMeter._Debug.GetServerReports() or {}
    for _, r in ipairs(reports) do
        if r.boss_id == boss_id then
            return r
        end
    end
    return nil
end

local function restore_spectator(run)
    local sp = run and run.spectator
    if sp and sp:IsValid() and sp.components and sp.components.health and run.spectator_prev_invincible ~= nil then
        sp.components.health:SetInvincible(run.spectator_prev_invincible)
        run.spectator_prev_invincible = nil
    end
end

local function stop_active_run(reason)
    if not active_run then
        return false
    end
    local run = active_run
    run.cancelled = true
    active_run = nil

    if run.current_boss and run.current_boss:IsValid() then
        run.current_boss:Remove()
    end
    for _, bot in ipairs(run.bots or {}) do
        if bot and bot:IsValid() then
            bot:Remove()
        end
    end
    if run.ax and run.az then
        cleanup_around(run.ax + 4, run.az, nil)
    end
    restore_spectator(run)
    if reason then
        announce("%s", reason)
    end
    return true
end

local function start_suite(boss_list, spectator, is_headless)
    if not (GLOBAL.BossMeter and GLOBAL.BossMeter._Debug) then
        announce("FAIL harness BossMeter._Debug not found")
        return
    end
    if active_run then
        stop_active_run("已中止上一轮测试，准备开始新测试...")
    end

    local ax, az = find_arena_origin()
    local run = {
        cancelled = false,
        ax = ax,
        az = az,
        spectator = spectator,
        bots = {},
        current_boss = nil,
    }
    active_run = run

    -- Teleport spectator player to a safe vantage point (14 yards away: clear view, inside 40-yard HUD range)
    if spectator and spectator:IsValid() then
        if spectator.Physics then
            spectator.Physics:Teleport(ax + 4, 0, az + 14)
        else
            spectator.Transform:SetPosition(ax + 4, 0, az + 14)
        end
        if spectator.components and spectator.components.health then
            run.spectator_prev_invincible = spectator.components.health:IsInvincible()
            spectator.components.health:SetInvincible(true)
        end
    end

    local bot1 = make_bot("KU_BOT_1", "BotOne", ax, az)
    local bot2 = make_bot("KU_BOT_2", "BotTwo", ax + 2, az)
    local bot_far = make_bot("KU_BOT_FAR", "BaseBystander", ax + 80, az)
    run.bots = { bot1, bot2, bot_far }
    local keep_set = { [bot1] = true, [bot2] = true, [bot_far] = true }
    if spectator then
        keep_set[spectator] = true
    end

    local step_interval = is_headless and 0.15 or 0.28
    local between_delay = is_headless and 0.30 or 1.40

    local passed = 0
    local failed = 0
    local skipped = 0
    local total = #boss_list
    local idx = 1

    announce("START total_bosses=%d%s", total, spectator and "（已传送至观战位并开启临时无敌，输入 /bmtest stop 可中止）" or "")

    local function finish_run()
        if run.cancelled then return end
        for _, bot in ipairs(run.bots) do
            if bot and bot:IsValid() then
                bot:Remove()
            end
        end
        cleanup_around(ax + 4, az, nil)
        restore_spectator(run)
        active_run = nil
        announce("DONE total=%d passed=%d failed=%d skipped=%d", passed + failed, passed, failed, skipped)
    end

    local function run_next_boss()
        if run.cancelled then return end
        if idx > total then
            finish_run()
            return
        end

        local prefab = boss_list[idx]
        local seq = idx
        idx = idx + 1

        if is_headless and HEADLESS_SKIP[prefab] then
            skipped = skipped + 1
            log_test("SKIP %s headless_seasonal_despawn", prefab)
            GLOBAL.TheWorld:DoTaskInTime(0.1, run_next_boss)
            return
        end

        cleanup_around(ax + 4, az, keep_set)
        bot1.components.health:SetPercent(1)
        bot2.components.health:SetPercent(1)
        bot_far.components.health:SetPercent(0.8)

        -- Set matching season so seasonal Bosses (deerclops/moose) don't self-despawn
        if prefab == "deerclops" or prefab == "mutateddeerclops" then
            GLOBAL.TheWorld:PushEvent("ms_setseason", "winter")
        elseif prefab == "moose" then
            GLOBAL.TheWorld:PushEvent("ms_setseason", "spring")
        end

        if spectator then
            announce("(%d/%d) 正在测试: %s ...", seq, total, prefab)
        end

        local ok, boss = GLOBAL.pcall(GLOBAL.SpawnPrefab, prefab)
        if not ok or not boss then
            skipped = skipped + 1
            announce("SKIP %s spawn_failed=%s", prefab, tostring(boss))
            GLOBAL.TheWorld:DoTaskInTime(0.2, run_next_boss)
            return
        end
        if not (boss:HasTag("epic") and boss.components and boss.components.health and boss.components.combat) then
            skipped = skipped + 1
            announce("SKIP %s missing_epic_health_combat", prefab)
            boss:Remove()
            GLOBAL.TheWorld:DoTaskInTime(0.2, run_next_boss)
            return
        end

        run.current_boss = boss
        boss.Transform:SetPosition(ax + 4, 0, az)
        if boss.entity and boss.entity.SetCanSleep then
            boss.entity:SetCanSleep(false)
        end
        if boss.brain then boss:StopBrain() end
        boss.WantsToLeave = function() return false end
        boss.shouldGoAway = false
        local boss_id = boss.GUID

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
            if run.cancelled then return end
            ticks = ticks + 1
            if not boss:IsValid() or boss.components.health:IsDead() or ticks > 60 then
                GLOBAL.TheWorld:DoTaskInTime(0.5, function()
                    if run.cancelled then return end
                    local rep = find_report_for_boss_id(boss_id)
                    if not rep then
                        failed = failed + 1
                        announce("FAIL %s no_report_generated (valid=%s hp=%.0f ticks=%d)",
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
                            announce("FAIL %s %s (dmg=%.0f/%.0f)", prefab, err_reason, dmg, expected_hp)
                        else
                            passed = passed + 1
                            announce("PASS %s dmg=%.0f/%.0f adps1=%.0f dur=%.1fs", prefab, dmg, expected_hp, adps1, rep.duration or 0)
                        end
                    end
                    if boss:IsValid() then
                        boss:Remove()
                    end
                    run.current_boss = nil
                    GLOBAL.TheWorld:DoTaskInTime(between_delay, run_next_boss)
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

            GLOBAL.TheWorld:DoTaskInTime(step_interval, fight_step)
        end

        GLOBAL.TheWorld:DoTaskInTime(0.25, fight_step)
    end

    GLOBAL.TheWorld:DoTaskInTime(0.5, run_next_boss)
end

-- Public server console API
GLOBAL.BossMeterTest = {
    Start = function(spectator)
        local has_players = spectator ~= nil or (GLOBAL.AllPlayers and #GLOBAL.AllPlayers > 0)
        start_suite(FULL_BOSS_LIST, spectator, not has_players)
    end,
    RunBoss = function(prefab, spectator)
        if not prefab or prefab == "" then
            announce("用法: /bmtest <boss_prefab>（如 /bmtest beequeen）")
            return
        end
        local has_players = spectator ~= nil or (GLOBAL.AllPlayers and #GLOBAL.AllPlayers > 0)
        start_suite({ prefab }, spectator, not has_players)
    end,
    Stop = function()
        if not stop_active_run("测试已手动中止并清理场地。") then
            announce("当前没有运行中的测试。")
        end
    end,
    List = function()
        announce("支持测试的 Boss (%d): %s", #FULL_BOSS_LIST, table.concat(FULL_BOSS_LIST, ", "))
    end,
}

-- Register in-game chat command: /bmtest [all | stop | list | <boss_prefab>]
if AddUserCommand then
    AddUserCommand("bmtest", {
        prettyname = "BossMeter Test",
        desc = "触发 BossMeter 自动化 Boss 战测试并传送观战：/bmtest [all|stop|list|<prefab>]",
        permission = GLOBAL.COMMAND_PERMISSION.USER,
        slash = true,
        usermenu = false,
        servermenu = false,
        params = { "arg" },
        paramsoptional = { true },
        vote = false,
        serverfn = function(params, caller)
            local arg = params and params.arg and string.lower(tostring(params.arg)) or "all"
            if arg == "" or arg == "all" then
                GLOBAL.BossMeterTest.Start(caller)
            elseif arg == "stop" then
                GLOBAL.BossMeterTest.Stop()
            elseif arg == "list" then
                GLOBAL.BossMeterTest.List()
            else
                GLOBAL.BossMeterTest.RunBoss(arg, caller)
            end
        end,
    })
end
