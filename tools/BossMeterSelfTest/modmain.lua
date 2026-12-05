-- tools/BossMeterSelfTest/modmain.lua
-- Realistic Territory + Spectator automated Boss fight test harness for BossMeter.
--
-- Features:
--   * Locates each Boss's natural territory (dragonfly_spawner, beequeenhive, klaus_sack,
--     toadstool_cap, minotaur_spawner, moose_nesting_ground, etc.) and teleports spectator + bots there.
--   * Keeps real Boss AI/Brain active so Bosses actually cast skills, summon minions, and fight back!
--   * Spawns a 3-bot realistic raid team (Main DPS with Chili+VoltGoat buffs, Tank with Ruins gear+Garlic buff,
--     Support healer using salves/meatballs) + 1 80-yard BaseBystander for 40-yard isolation verification.
--   * Tuned combat pacing (~10-20s per Boss) so Timeline charts, Active DPS, mitigation, healing, and
--     Warly buff badges all populate realistically.
--
-- In-game chat commands (Y chat, no client mod needed):
--   #bmtest            -> teleport to each Boss territory and run full suite while spectating
--   #bmtest <prefab>   -> test a single Boss in its territory (e.g. #bmtest dragonfly / #bmtest beequeen)
--   #bmtest list       -> list all supported Boss prefabs
--   #bmtest stop       -> abort running test and clean up
--
-- Server console API (Remote):
--   bmtest() / bmtest("dragonfly") / bmtest("stop") / bmtest("list")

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

-- Preferred territory anchor prefabs for territorial Bosses (checked in order; falls back to portal)
local TERRITORY_ANCHORS = {
    dragonfly   = { "dragonfly_spawner", "lava_pond" },
    beequeen    = { "beequeenhivegrown", "beequeenhive" },
    klaus       = { "klaus_sack", "deerspawningground" },
    moose       = { "moose_nesting_ground", "mooseegg" },
    toadstool   = { "toadstool_cap" },
    minotaur    = { "minotaur_spawner", "minotaur" },
    antlion     = { "antlion_spawner", "antlion" },
    spiderqueen = { "spiderden_3", "spiderden_2", "spiderden" },
    leif        = { "evergreen_tall", "evergreen" },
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

local function teleport_entity(ent, x, z)
    if not (ent and ent:IsValid()) then return end
    if ent.Physics then
        ent.Physics:Teleport(x, 0, z)
    elseif ent.Transform then
        ent.Transform:SetPosition(x, 0, z)
    end
end

local function find_prefab_pos(prefab_list)
    if not (GLOBAL.Ents and prefab_list) then
        return nil
    end
    for _, target_prefab in ipairs(prefab_list) do
        for _, ent in pairs(GLOBAL.Ents) do
            if ent and ent:IsValid() and ent.prefab == target_prefab and ent.Transform then
                local x, _, z = ent.Transform:GetWorldPosition()
                if GLOBAL.TheWorld and GLOBAL.TheWorld.Map and GLOBAL.TheWorld.Map:IsPassableAtPoint(x, 0, z) then
                    return x, z, target_prefab
                end
            end
        end
    end
    return nil
end

local function find_boss_arena(boss_prefab)
    local anchors = TERRITORY_ANCHORS[boss_prefab]
    if anchors then
        local tx, tz, matched = find_prefab_pos(anchors)
        if tx then
            return tx, tz, matched
        end
    end
    local px, pz, matched = find_prefab_pos({ "multiplayer_portal", "cave_entrance_open", "cave_exit" })
    if px then
        return px, pz, matched
    end
    return 0, 0, "origin"
end

local function ensure_equip(bot, slot, prefab)
    if not (bot and bot:IsValid() and bot.components and bot.components.inventory) then
        return
    end
    local cur = bot.components.inventory:GetEquippedItem(slot)
    if cur and cur:IsValid() and cur.prefab == prefab then
        if cur.components.armor then
            cur.components.armor:SetPercent(1)
        end
        return cur
    end
    local item = GLOBAL.SpawnPrefab(prefab)
    if item then
        bot.components.inventory:Equip(item)
    end
    return item
end

local function find_passable_near(cx, cz, radius)
    local map = GLOBAL.TheWorld and GLOBAL.TheWorld.Map
    if not map then return cx, cz end
    for i = 0, 15 do
        local ang = (i / 16) * math.pi * 2
        local tx = cx + math.cos(ang) * radius
        local tz = cz + math.sin(ang) * radius
        if map:IsPassableAtPoint(tx, 0, tz) then
            return tx, tz
        end
    end
    return cx, cz
end

local function make_bot(cfg, x, z)
    local bot = GLOBAL.SpawnPrefab("pigman")
    if not bot then
        return nil
    end
    teleport_entity(bot, x, z)
    if bot.entity and bot.entity.SetCanSleep then
        bot.entity:SetCanSleep(false)
    end
    if bot.components.drownable then
        bot.components.drownable.enabled = false
    end
    bot.ScreenFade = function() end
    -- Minimal player-expected component stubs so Boss AIs (e.g. mutatedwarg NumHoundsToSpawn) never nil-index
    if not bot.components.age then
        bot.components.age = {
            GetAgeInDays = function() return 30 end,
            GetAge = function() return 30 * 480 end,
        }
    end
    if bot.brain then
        bot:StopBrain()
    end
    if bot.sg then
        bot.sg:GoToState("idle")
    end
    bot:AddTag("player")
    bot.userid = cfg.uid
    bot.name = cfg.name
    bot.GetDisplayName = function() return cfg.name end

    if bot.components.health then
        bot.components.health:SetMaxHealth(cfg.max_hp or 1500)
        bot.components.health:SetMinHealth(1)
        bot.components.health:SetPercent(1)
        bot.components.health.absorb = cfg.absorb or 0.25
    end
    if bot.components.combat then
        bot.components.combat:SetDefaultDamage(cfg.base_dmg or 60)
        bot.components.combat.damagemultiplier = cfg.dmg_mult or 2.2
        bot.components.combat.ignorehitrange = true
    end
    if not bot.components.inventory then
        bot:AddComponent("inventory")
    end
    if not bot.components.eater then
        bot:AddComponent("eater")
    end

    -- Simulate Warly combat food buffs for realistic buff badge testing
    if cfg.buffs and #cfg.buffs > 0 then
        local buff_set = {}
        for _, b in ipairs(cfg.buffs) do buff_set[b] = true end
        if not bot.components.debuffable then
            bot.components.debuffable = {
                HasDebuff = function(_, id) return buff_set[id] == true end,
            }
        else
            local orig_has = bot.components.debuffable.HasDebuff
            bot.components.debuffable.HasDebuff = function(self, id)
                return buff_set[id] == true or (orig_has and orig_has(self, id))
            end
        end
    end

    if cfg.weapon then ensure_equip(bot, GLOBAL.EQUIPSLOTS.HANDS, cfg.weapon) end
    if cfg.head   then ensure_equip(bot, GLOBAL.EQUIPSLOTS.HEAD,  cfg.head)   end
    if cfg.body   then ensure_equip(bot, GLOBAL.EQUIPSLOTS.BODY,  cfg.body)   end

    if GLOBAL.BossMeter and GLOBAL.BossMeter._Debug and GLOBAL.BossMeter._Debug.AttachPlayer then
        GLOBAL.BossMeter._Debug.AttachPlayer(bot)
    end
    return bot
end

local BOT_CONFIGS = {
    dps = {
        uid = "KU_BOT_DPS",
        name = "Bot主C(辣椒+羊冻)",
        max_hp = 1500,
        absorb = 0.25,
        dmg_mult = 2.4,
        weapon = "nightsword",
        head = "footballhat",
        body = "armorwood",
        buffs = { "buff_attack", "buff_electricattack" },
    },
    tank = {
        uid = "KU_BOT_TANK",
        name = "Bot坦克(蒜粉)",
        max_hp = 2500,
        absorb = 0.45,
        dmg_mult = 1.6,
        weapon = "hambat",
        head = "ruinshat",
        body = "armorruins",
        buffs = { "buff_playerabsorption" },
    },
    support = {
        uid = "KU_BOT_HEAL",
        name = "Bot辅助",
        max_hp = 1500,
        absorb = 0.30,
        dmg_mult = 1.4,
        weapon = "hambat",
        head = "footballhat",
        body = "armorwood",
        buffs = { "buff_attack" },
    },
    far = {
        uid = "KU_BOT_FAR",
        name = "基地挂机(80码外)",
        max_hp = 1500,
        absorb = 0.20,
        dmg_mult = 1.0,
        weapon = "hambat",
    },
}

local function cleanup_around(x, z, keep_set)
    local ents = GLOBAL.TheSim:FindEntities(x, 0, z, 32)
    for _, ent in ipairs(ents) do
        if ent and ent:IsValid() and not (keep_set and keep_set[ent]) and not ent:HasTag("player") then
            if ent:HasTag("epic") or ent:HasTag("corpse") or ent.prefab == "beeguard" or ent.prefab == "lavae" or ent.prefab == "deer_red" or ent.prefab == "deer_blue" then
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
        cleanup_around(run.ax, run.az, nil)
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

    local run = {
        cancelled = false,
        ax = 0,
        az = 0,
        spectator = spectator,
        bots = {},
        current_boss = nil,
    }
    active_run = run

    if spectator and spectator:IsValid() and spectator.components and spectator.components.health then
        run.spectator_prev_invincible = spectator.components.health:IsInvincible()
        spectator.components.health:SetInvincible(true)
    end

    local bot_dps, bot_tank, bot_heal, bot_far = nil, nil, nil, nil
    local keep_set = {}
    if spectator then keep_set[spectator] = true end

    local function ensure_bot(cur, cfg, bx, bz)
        if cur and cur:IsValid() and cur.components and cur.components.health and not cur.components.health:IsDead() then
            teleport_entity(cur, bx, bz)
            cur.components.health:SetPercent(1)
            if cfg.weapon then ensure_equip(cur, GLOBAL.EQUIPSLOTS.HANDS, cfg.weapon) end
            if cfg.head   then ensure_equip(cur, GLOBAL.EQUIPSLOTS.HEAD,  cfg.head)   end
            if cfg.body   then ensure_equip(cur, GLOBAL.EQUIPSLOTS.BODY,  cfg.body)   end
            return cur
        end
        local fresh = make_bot(cfg, bx, bz)
        if fresh then keep_set[fresh] = true end
        return fresh
    end

    local step_interval = is_headless and 0.25 or 0.45
    local between_delay = is_headless and 0.50 or 2.20

    local passed = 0
    local failed = 0
    local skipped = 0
    local total = #boss_list
    local idx = 1

    announce("START 共 %d 个 Boss（领地实战模式%s）",
        total,
        spectator and " · 已开启观战无敌 · 输入 #bmtest stop 可随时中止" or "")

    local function finish_run()
        if run.cancelled then return end
        for _, bot in ipairs(run.bots) do
            if bot and bot:IsValid() then bot:Remove() end
        end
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

        -- Locate Boss territory and teleport spectator + bots there
        local ax, az, anchor_name = find_boss_arena(prefab)
        run.ax, run.az = ax, az

        if spectator and spectator:IsValid() then
            local sx, sz = find_passable_near(ax, az, 14)
            teleport_entity(spectator, sx, sz)
        end

        local fx, fz = find_passable_near(ax, az, 60)
        bot_dps  = ensure_bot(bot_dps,  BOT_CONFIGS.dps,     ax - 3, az + 2)
        bot_tank = ensure_bot(bot_tank, BOT_CONFIGS.tank,    ax + 3, az + 2)
        bot_heal = ensure_bot(bot_heal, BOT_CONFIGS.support, ax,     az - 3)
        bot_far  = ensure_bot(bot_far,  BOT_CONFIGS.far,     fx,     fz)
        run.bots = { bot_dps, bot_tank, bot_heal, bot_far }
        if bot_far and bot_far:IsValid() and bot_far.components.health then
            bot_far.components.health:SetPercent(0.8)
        end

        if prefab == "deerclops" or prefab == "mutateddeerclops" then
            GLOBAL.TheWorld:PushEvent("ms_setseason", "winter")
        elseif prefab == "moose" then
            GLOBAL.TheWorld:PushEvent("ms_setseason", "spring")
        end

        if spectator then
            announce("(%d/%d) 领地[%s] 实战测试: %s ...", seq, total, tostring(anchor_name), prefab)
        end

        local ok, boss = GLOBAL.pcall(GLOBAL.SpawnPrefab, prefab)
        if not ok or not boss then
            skipped = skipped + 1
            announce("SKIP %s spawn_failed=%s", prefab, tostring(boss))
            GLOBAL.TheWorld:DoTaskInTime(0.3, run_next_boss)
            return
        end
        if not (boss:HasTag("epic") and boss.components and boss.components.health and boss.components.combat) then
            skipped = skipped + 1
            announce("SKIP %s missing_epic_health_combat", prefab)
            boss:Remove()
            GLOBAL.TheWorld:DoTaskInTime(0.3, run_next_boss)
            return
        end

        run.current_boss = boss
        teleport_entity(boss, ax, az)
        if boss.entity and boss.entity.SetCanSleep then
            boss.entity:SetCanSleep(false)
        end
        -- Keep real Boss AI/Brain active for authentic skills & counterattacks!
        boss.WantsToLeave = function() return false end
        boss.shouldGoAway = false
        if boss.components.combat and bot_tank then
            boss.components.combat:SetTarget(bot_tank)
        end
        local boss_id = boss.GUID

        -- Cap giant raid Boss HP to 6500 so each realistic fight lasts ~10-20s (rich timeline curves without dragging)
        local orig_max = boss.components.health.maxhealth
        if orig_max > 6500 then
            boss.components.health:SetMaxHealth(6500)
        end
        local expected_hp = boss.components.health.maxhealth

        local ticks = 0
        local did_bystander = false

        local function fight_step()
            if run.cancelled then return end
            ticks = ticks + 1
            if not boss:IsValid() or boss.components.health:IsDead() or ticks > 120 then
                GLOBAL.TheWorld:DoTaskInTime(0.6, function()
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
                        local taken = (rep.metrics and rep.metrics.damage_taken and rep.metrics.damage_taken.grand_total) or 0
                        local mit = (rep.metrics and rep.metrics.mitigation and rep.metrics.mitigation.grand_total) or 0
                        local heal = (rep.metrics and rep.metrics.healing_done and rep.metrics.healing_done.grand_total) or 0
                        local adps = (rep.metrics and rep.metrics.damage_total and rep.metrics.damage_total.active_dps and rep.metrics.damage_total.active_dps["KU_BOT_DPS"]) or 0
                        local has_far = rep.players and rep.players["KU_BOT_FAR"] ~= nil
                        local err_reason = nil
                        if rep.outcome ~= "victory" then
                            err_reason = "outcome=" .. tostring(rep.outcome)
                        elseif dmg <= 0 then
                            err_reason = "dmg<=0"
                        elseif has_far then
                            err_reason = "bystander_leaked"
                        elseif adps <= 0 then
                            err_reason = "active_dps<=0"
                        end
                        if err_reason then
                            failed = failed + 1
                            announce("FAIL %s %s (dmg=%.0f/%.0f)", prefab, err_reason, dmg, expected_hp)
                        else
                            passed = passed + 1
                            announce("PASS %s 耗时%.1fs · 总伤%.0f(活跃DPS %.0f) · 承伤%.0f · 减伤%.0f · 治疗%.0f",
                                prefab, rep.duration or 0, dmg, adps, taken, mit, heal)
                        end
                    end
                    if boss:IsValid() then boss:Remove() end
                    cleanup_around(ax, az, keep_set)
                    run.current_boss = nil
                    GLOBAL.TheWorld:DoTaskInTime(between_delay, run_next_boss)
                end)
                return
            end

            -- Keep bots positioned around the Boss if Boss moved/charged during real AI combat
            local bx, _, bz = boss.Transform:GetWorldPosition()
            if bot_dps and bot_dps:IsValid() and bot_dps:GetDistanceSqToInst(boss) > 36 then
                teleport_entity(bot_dps, bx - 3, bz + 2)
            end
            if bot_tank and bot_tank:IsValid() and bot_tank:GetDistanceSqToInst(boss) > 36 then
                teleport_entity(bot_tank, bx + 3, bz + 2)
            end
            if bot_heal and bot_heal:IsValid() and bot_heal:GetDistanceSqToInst(boss) > 64 then
                teleport_entity(bot_heal, bx, bz - 4)
            end

            -- Keep Boss aggro on Tank (never on spectator!)
            if boss.components.combat and bot_tank and bot_tank:IsValid() then
                if boss.components.combat.target == spectator or boss.components.combat.target == nil then
                    boss.components.combat:SetTarget(bot_tank)
                end
            end

            -- Realistic attack cadence: DPS hits every tick, Tank every 2nd tick, Support every 3rd tick
            if bot_dps and bot_dps:IsValid() and bot_dps.components.combat then
                bot_dps.components.combat:DoAttack(boss)
            end
            if ticks % 2 == 0 and bot_tank and bot_tank:IsValid() and bot_tank.components.combat and boss:IsValid() and not boss.components.health:IsDead() then
                bot_tank.components.combat:DoAttack(boss)
            end
            if ticks % 3 == 0 and bot_heal and bot_heal:IsValid() and bot_heal.components.combat and boss:IsValid() and not boss.components.health:IsDead() then
                bot_heal.components.combat:DoAttack(boss)
            end

            -- Ensure Boss lands at least a few real attacks even if its AI is winding up
            if ticks % 5 == 0 and bot_tank and bot_tank:IsValid() and boss:IsValid() and not boss.components.health:IsDead() then
                boss.components.combat:DoAttack(bot_tank)
            end

            -- Support bot heals any injured teammate with healingsalve; tank eats meatballs when low
            if ticks % 4 == 0 and bot_heal and bot_heal:IsValid() then
                for _, ally in ipairs({ bot_tank, bot_dps, bot_heal }) do
                    if ally and ally:IsValid() and ally.components.health and ally.components.health:GetPercent() < 0.92 then
                        local salve = GLOBAL.SpawnPrefab("healingsalve")
                        if salve and salve.components.healer then
                            salve.components.healer:Heal(ally, bot_heal)
                        end
                        break
                    end
                end
            end
            if ticks % 8 == 0 and bot_tank and bot_tank:IsValid() and bot_tank.components.health:GetPercent() < 0.85 then
                local food = GLOBAL.SpawnPrefab("meatballs")
                if food and bot_tank.components.eater then
                    bot_tank.components.eater:Eat(food)
                end
            end

            -- Far bystander at 80 yards eats meatballs once (verifies 40-yard isolation)
            if not did_bystander and bot_far and bot_far:IsValid() then
                did_bystander = true
                local food = GLOBAL.SpawnPrefab("meatballs")
                if food and bot_far.components.eater then
                    bot_far.components.eater:Eat(food)
                end
            end

            GLOBAL.TheWorld:DoTaskInTime(step_interval, fight_step)
        end

        GLOBAL.TheWorld:DoTaskInTime(0.4, fight_step)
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
            announce("用法: #bmtest <boss_prefab>（如 #bmtest dragonfly）")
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

-- Short console helper: bmtest() / bmtest("dragonfly") / bmtest("stop") / bmtest("list")
GLOBAL.bmtest = function(arg, caller)
    local player = caller or (GLOBAL.AllPlayers and GLOBAL.AllPlayers[1]) or nil
    local cmd = arg and string.lower(tostring(arg)) or "all"
    if cmd == "" or cmd == "all" then
        GLOBAL.BossMeterTest.Start(player)
    elseif cmd == "stop" then
        GLOBAL.BossMeterTest.Stop()
    elseif cmd == "list" then
        GLOBAL.BossMeterTest.List()
    else
        GLOBAL.BossMeterTest.RunBoss(cmd, player)
    end
end

-- Server-only chat hook: works in Y-chat (#bmtest, !bmtest, /bmtest) without client mod
local function find_player_by_userid(userid)
    for _, p in ipairs(GLOBAL.AllPlayers or {}) do
        if p and p.userid == userid then
            return p
        end
    end
    return nil
end

local orig_networking_say = GLOBAL.Networking_Say
GLOBAL.Networking_Say = function(guid, userid, name, prefab, message, colour, whisper, isemote, ...)
    if type(message) == "string" then
        local trimmed = message:match("^%s*(.-)%s*$")
        local rest = trimmed:match("^[#/!]bmtest%s*(.*)$")
        if rest ~= nil then
            local caller = find_player_by_userid(userid)
            GLOBAL.bmtest(rest, caller)
            return
        end
    end
    if orig_networking_say then
        return orig_networking_say(guid, userid, name, prefab, message, colour, whisper, isemote, ...)
    end
end

if AddUserCommand then
    AddUserCommand("bmtest", {
        prettyname = "BossMeter Test",
        desc = "触发 BossMeter 领地实战测试并传送观战：/bmtest [all|stop|list|<prefab>]",
        permission = GLOBAL.COMMAND_PERMISSION.USER,
        slash = true,
        usermenu = false,
        servermenu = false,
        params = { "arg" },
        paramsoptional = { true },
        vote = false,
        serverfn = function(params, caller)
            GLOBAL.bmtest(params and params.arg, caller)
        end,
    })
end
