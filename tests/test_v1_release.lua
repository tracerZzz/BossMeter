-- tests/test_v1_release.lua
-- Unit tests for v1.0.0 release features:
--   * Klaus phase-1 fake death & unchained phase-2 merging
--   * minhealth surrender Boss victory (daywalker / daywalker2 / sharkboi)
--   * include_minibosses filter toggle
--   * ClientPrefs local override, cycling, persistence & reset
--   * Reassembler stale-entry pruning & capacity cap
--   * Sync.SerializeServerStore dirty cache, RPC rate-limit, DetailUnavailable & late-joiner BossState

local Collector = require("bossmeter/core/collector")
local MetricsInit = require("bossmeter/metrics/init")
local ClientPrefs = require("bossmeter/core/client_prefs")
local Serializer = require("bossmeter/core/serializer")
local Sync = require("bossmeter/net/sync")

local function make_entity(opts)
    local ent = {
        GUID = opts.GUID,
        prefab = opts.prefab,
        userid = opts.userid,
        tags = opts.tags or {},
        components = opts.components or {},
        _listeners = {},
        _tasks = {},
        _is_valid = true,
    }
    function ent:IsValid() return self._is_valid end
    function ent:HasTag(tag) return self.tags[tag] == true end
    function ent:GetDisplayName() return opts.name or self.prefab end
    function ent:DoTaskInTime(_, fn)
        table.insert(self._tasks, fn)
    end
    function ent:FlushTasks()
        local q = self._tasks
        self._tasks = {}
        for _, fn in ipairs(q) do
            fn()
        end
    end
    function ent:ListenForEvent(ev, fn)
        self._listeners[ev] = self._listeners[ev] or {}
        table.insert(self._listeners[ev], fn)
    end
    function ent:PushEvent(ev, data)
        for _, fn in ipairs(self._listeners[ev] or {}) do
            fn(self, data)
        end
    end
    return ent
end

local function make_mock_env()
    local prefab_inits = {}
    local client_handlers = {}
    local server_handlers = {}
    local sent_to_client = {}
    return {
        _prefab_inits = prefab_inits,
        _client_handlers = client_handlers,
        _server_handlers = server_handlers,
        _sent_to_client = sent_to_client,
        AddComponentPostInit = function() end,
        AddPrefabPostInitAny = function(fn) table.insert(prefab_inits, fn) end,
        AddPlayerPostInit = function() end,
        AddSimPostInit = function() end,
        AddPrefabPostInit = function() end,
        AddClientModRPCHandler = function(ns, name, fn) client_handlers[ns .. ":" .. name] = fn end,
        AddModRPCHandler = function(ns, name, fn) server_handlers[ns .. ":" .. name] = fn end,
        GetClientModRPC = function(ns, name) return ns .. ":" .. name end,
        GetModRPC = function(ns, name) return ns .. ":" .. name end,
        SendModRPCToClient = function(rpc, uid, ...)
            table.insert(sent_to_client, { rpc = rpc, uid = uid, args = { ... } })
            local fn = client_handlers[rpc]
            if fn then
                fn(...)
            end
        end,
        SendModRPCToServer = function(rpc, ...)
            local fn = server_handlers[rpc]
            if fn then
                fn({ userid = "KU_CLIENT_1" }, ...)
            end
        end,
        InitPrefab = function(inst)
            for _, fn in ipairs(prefab_inits) do
                fn(inst)
            end
        end,
    }
end

return function(T)
    local now = 100.0
    local orig_get_time = rawget(_G, "GetTime")
    local orig_the_net = rawget(_G, "TheNet")
    local orig_the_sim = rawget(_G, "TheSim")
    rawset(_G, "GetTime", function() return now end)

    local ok, err = pcall(function()
        -- =====================================================================
        -- 1. include_minibosses filter (IsTrackedBoss)
        -- =====================================================================
        local leif = make_entity({
            GUID = 101,
            prefab = "leif",
            tags = { epic = true },
            components = { health = { maxhealth = 3000 }, combat = {} },
        })
        local dfly = make_entity({
            GUID = 102,
            prefab = "dragonfly",
            tags = { epic = true },
            components = { health = { maxhealth = 27500 }, combat = {} },
        })
        T.assert_true(MetricsInit.IsTrackedBoss(leif, true), "leif tracked when include_minibosses=true")
        T.assert_true(not MetricsInit.IsTrackedBoss(leif, false), "leif excluded when include_minibosses=false")
        T.assert_true(MetricsInit.IsTrackedBoss(dfly, false), "major boss dragonfly still tracked when include_minibosses=false")

        -- =====================================================================
        -- 2. Klaus phase-1 fake death -> resurrect -> unchained phase-2 victory
        -- =====================================================================
        local env = make_mock_env()
        local collector = Collector.New()
        MetricsInit.RegisterBuiltins(collector)
        MetricsInit.AttachServerHooks(env, collector, { include_minibosses = true })

        local ended = {}
        collector:OnSessionEnd(function(s) table.insert(ended, s) end)

        local player = make_entity({
            GUID = 1,
            userid = "KU_P1",
            prefab = "wilson",
            name = "Wilson",
            tags = { player = true },
        })

        local unchained = false
        local klaus = make_entity({
            GUID = 500,
            prefab = "klaus",
            name = "Klaus",
            tags = { epic = true },
            components = {
                health = { maxhealth = 10000, currenthealth = 10000, IsDead = function(s) return s.currenthealth <= 0 end },
                combat = {},
            },
        })
        klaus.IsUnchained = function() return unchained end
        env.InitPrefab(klaus)

        -- Phase 1: initial hit establishes session, second hit drops HP to 0 and fires "death" while still chained
        now = 100
        klaus.components.health.currenthealth = 5000
        klaus:PushEvent("healthdelta", { oldpercent = 1.0, newpercent = 0.5, amount = -5000, afflicter = player })
        now = 104
        klaus.components.health.currenthealth = 0
        klaus:PushEvent("death", { afflicter = player })
        klaus:PushEvent("healthdelta", { oldpercent = 0.5, newpercent = 0.0, amount = -5000, afflicter = player })
        T.assert_eq(#ended, 0, "Klaus phase-1 fake death must NOT finalize session")
        T.assert_true(not klaus._bossmeter_dead, "Klaus phase-1 must NOT lock _bossmeter_dead")

        -- Phase 2: resurrects unchained (5000 HP) and player kills him
        now = 108
        unchained = true
        klaus.components.health.currenthealth = 5000
        now = 115
        klaus.components.health.currenthealth = 0
        klaus:PushEvent("death", { afflicter = player })
        klaus:PushEvent("healthdelta", { oldpercent = 0.5, newpercent = 0.0, amount = -5000, afflicter = player })
        klaus:FlushTasks()
        T.assert_eq(#ended, 1, "Klaus unchained phase-2 death finalizes single merged report")
        T.assert_eq(ended[1].outcome, "victory", "Klaus outcome is victory")
        T.assert_near(ended[1].metrics["damage_total"].grand_total, 15000, 1e-2, "Klaus merged damage = 10000 + 5000")

        -- =====================================================================
        -- 3. minhealth surrender Boss (daywalker) triggers victory (no death event)
        -- =====================================================================
        local daywalker = make_entity({
            GUID = 501,
            prefab = "daywalker",
            name = "Nightmare Werepig",
            tags = { epic = true },
            components = {
                health = { maxhealth = 10000, currenthealth = 10000, minhealth = 1, IsDead = function() return false end },
                combat = {},
            },
        })
        env.InitPrefab(daywalker)

        now = 200
        daywalker.components.health.currenthealth = 1
        daywalker:PushEvent("healthdelta", { oldpercent = 1.0, newpercent = 0.0001, amount = -9999, afflicter = player })
        daywalker.defeated = true
        now = 205
        daywalker:PushEvent("minhealth", {})
        daywalker:FlushTasks()
        daywalker:FlushTasks()
        T.assert_eq(#ended, 2, "daywalker minhealth + defeated finalizes victory")
        T.assert_eq(ended[2].outcome, "victory", "daywalker outcome is victory")
        daywalker:PushEvent("onremove")
        T.assert_eq(#ended, 2, "subsequent daywalker fadeout onremove does not emit duplicate despawn")

        -- =====================================================================
        -- 4. ClientPrefs override, cycling, persistence & reset
        -- =====================================================================
        local persisted = {}
        rawset(_G, "TheSim", {
            SetPersistentString = function(_, key, val) persisted[key] = val end,
            GetPersistentString = function(_, key, cb) cb(persisted[key] ~= nil, persisted[key]) end,
        })
        local prefs = ClientPrefs.New({ language = "auto", toggle_key = "KEY_K", hud_indicator = true, chat_notices = true })
        local changes = {}
        prefs:OnChange(function(k) table.insert(changes, k) end)

        T.assert_eq(prefs:Get("language"), "auto", "prefs inherits server default language")
        prefs:Cycle("language", ClientPrefs.LANGUAGE_OPTIONS)
        T.assert_eq(prefs:Get("language"), "zh", "Cycle language auto -> zh")
        prefs:Set("toggle_key", "KEY_F9")
        T.assert_eq(ClientPrefs.FormatHotkeyLabel(prefs:Get("toggle_key")), "F9", "FormatHotkeyLabel strips KEY_")
        T.assert_eq(ClientPrefs.KeyCodeToName(91, { KEY_LBRACKET = 91 }), "KEY_LBRACKET", "KeyCodeToName resolves bracket keycode")
        T.assert_eq(ClientPrefs.FormatHotkeyLabel("KEY_LBRACKET"), "[", "FormatHotkeyLabel formats bracket key")
        T.assert_true(prefs:Set("toggle_key", "KEY_LBRACKET"), "arbitrary valid hotkey accepted")
        prefs:Set("toggle_key", "KEY_F9")
        prefs:Set("chat_notices", false)
        T.assert_true(not prefs:Get("chat_notices"), "chat_notices overridden to false")

        -- Reload into fresh instance verifies persistence
        local prefs2 = ClientPrefs.New({ language = "auto", toggle_key = "KEY_K", hud_indicator = true, chat_notices = true })
        prefs2:Load()
        T.assert_eq(prefs2:Get("language"), "zh", "persisted language restored")
        T.assert_eq(prefs2:Get("toggle_key"), "KEY_F9", "persisted hotkey restored")
        T.assert_true(not prefs2:Get("chat_notices"), "persisted chat_notices restored")

        prefs2:ResetAll()
        T.assert_eq(prefs2:Get("language"), "auto", "ResetAll restores language default")
        T.assert_eq(prefs2:Get("toggle_key"), "KEY_K", "ResetAll restores hotkey default")
        T.assert_true(prefs2:Get("chat_notices"), "ResetAll restores chat_notices default")

        -- =====================================================================
        -- 5. Reassembler stale-entry pruning & max_pending bound
        -- =====================================================================
        local reasm = Serializer.NewReassembler(10, 2)
        reasm:Push("m1", 1, 2, "partA", 100)
        reasm:Push("m2", 1, 2, "partB", 102)
        T.assert_eq(reasm.count, 2, "2 pending messages tracked")
        reasm:Push("m3", 1, 2, "partC", 115) -- m1 & m2 expired (>10s) and pruned
        T.assert_eq(reasm.count, 1, "expired pending entries pruned")
        T.assert_eq(reasm:Push("m3", 2, 2, "partD", 116), "partCpartD", "valid message still reassembles cleanly")
        T.assert_eq(reasm.count, 0, "completed entry removed from pending")

        -- =====================================================================
        -- 6. Sync: SerializeServerStore dirty cache, RPC rate-limit, DetailUnavailable & late-joiner BossState
        -- =====================================================================
        rawset(_G, "TheNet", { GetIsServer = function() return true end })
        local senv = make_mock_env()
        local scol = Collector.New()
        MetricsInit.RegisterBuiltins(scol)
        local cstore = Sync.NewClientStore(50)
        Sync.Setup(senv, scol, cstore, { history_limit = 50 })

        local sstore = cstore._server_store
        Sync.AddReport(sstore, { report_id = "r1", boss_prefab = "deerclops", outcome = "victory", duration = 10, metrics = {} })
        T.assert_true(sstore._save_dirty, "server store marked dirty on AddReport")
        local j1 = Sync.SerializeServerStore(sstore)
        T.assert_true(type(j1) == "string" and #j1 > 0, "SerializeServerStore produces JSON")
        T.assert_true(not sstore._save_dirty, "dirty flag cleared after serialization")
        local j2 = Sync.SerializeServerStore(sstore)
        T.assert_eq(j1, j2, "cached JSON reused when store unchanged")

        -- Start an active Boss session to verify late-joiner BossState sync
        scol:StartBossSession(900, "dragonfly", "Dragonfly", 300, 27500)
        now = 300
        local sent_before = #senv._sent_to_client
        Sync.RequestHistorySync(senv, cstore)
        local sent_after_first = #senv._sent_to_client
        T.assert_true(sent_after_first > sent_before, "first RequestHistorySync succeeds and pushes state/history")
        T.assert_eq(cstore.active_boss_prefab, "dragonfly", "late-joiner receives active BossState")

        -- Immediate repeat within 3s cooldown is rate-limited
        now = 301
        Sync.RequestHistorySync(senv, cstore)
        T.assert_eq(#senv._sent_to_client, sent_after_first, "RequestHistorySync rate-limited within 3s cooldown")

        -- Requesting a missing/evicted report_id returns DetailUnavailable
        now = 310
        Sync.RequestReportDetail(senv, "evicted_report_999")
        T.assert_true(cstore.unavailable_details["evicted_report_999"] == true,
            "missing report_id triggers DetailUnavailable flag on client store")
    end)

    rawset(_G, "GetTime", orig_get_time)
    rawset(_G, "TheNet", orig_the_net)
    rawset(_G, "TheSim", orig_the_sim)

    if not ok then
        error(err, 0)
    end
end
