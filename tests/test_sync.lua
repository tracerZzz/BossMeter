-- tests/test_sync.lua
-- Unit tests for deduplication, client history sync, Master <-> Caves shard sync, and world save/load persistence.

local Collector = require("bossmeter/core/collector")
local MetricsInit = require("bossmeter/metrics/init")
local Sync = require("bossmeter/net/sync")

local function create_mock_shard_env(shard_id, is_master, bus)
    local client_handlers = {}
    local server_handlers = {}
    local shard_handlers = {}
    local world_postinits = {}

    local env = {
        AddClientModRPCHandler = function(ns, name, fn)
            client_handlers[ns .. ":" .. name] = fn
        end,
        GetClientModRPC = function(ns, name)
            return { ns = ns, name = name }
        end,
        SendModRPCToClient = function(rpc, target_userid, ...)
            local key = rpc.ns .. ":" .. rpc.name
            bus.deliver_to_client(shard_id, target_userid, key, ...)
        end,
        AddModRPCHandler = function(ns, name, fn)
            server_handlers[ns .. ":" .. name] = fn
        end,
        GetModRPC = function(ns, name)
            return { ns = ns, name = name }
        end,
        SendModRPCToServer = function(rpc, ...)
            local key = rpc.ns .. ":" .. rpc.name
            local fn = server_handlers[key]
            if fn then
                fn(bus.active_player, ...)
            end
        end,
        AddShardModRPCHandler = function(ns, name, fn)
            shard_handlers[ns .. ":" .. name] = fn
        end,
        GetShardModRPC = function(ns, name)
            return { ns = ns, name = name }
        end,
        SendModRPCToShard = function(rpc, target_shard_id, ...)
            local key = rpc.ns .. ":" .. rpc.name
            bus.deliver_to_shard(shard_id, target_shard_id, key, ...)
        end,
        AddPrefabPostInit = function(prefab, fn)
            if prefab == "world" then
                table.insert(world_postinits, fn)
            end
        end,
        _client_handlers = client_handlers,
        _server_handlers = server_handlers,
        _shard_handlers = shard_handlers,
        _world_postinits = world_postinits,
        _is_master = is_master,
    }
    return env
end

return function(T)
    -- 1. Report deduplication and oldest-first export
    do
        local store = Sync.NewClientStore(5) -- MIN_HISTORY_LIMIT is 5
        local r1 = { report_id = "1:1:10:10.00", boss_name = "Deerclops" }
        local r2 = { report_id = "2:1:20:20.00", boss_name = "Toadstool" }
        local r3 = { report_id = "1:2:30:30.00", boss_name = "Dragonfly" }
        local r4 = { report_id = "2:2:40:40.00", boss_name = "Fuelweaver" }
        local r5 = { report_id = "1:3:50:50.00", boss_name = "Bearger" }
        local r6 = { report_id = "2:3:60:60.00", boss_name = "Beequeen" }

        T.assert_true(Sync.AddReport(store, r1), "first add succeeds")
        T.assert_true(not Sync.AddReport(store, r1), "duplicate report_id rejected")
        T.assert_eq(#store.reports, 1, "still 1 report after duplicate")

        T.assert_true(Sync.AddReport(store, r2), "second add succeeds")
        T.assert_true(Sync.AddReport(store, r3), "third add succeeds")

        local exported = Sync.ExportReportsOldestFirst(store)
        T.assert_eq(#exported, 3, "exported 3 reports")
        T.assert_eq(exported[1].report_id, r1.report_id, "oldest first [1]")
        T.assert_eq(exported[2].report_id, r2.report_id, "oldest first [2]")
        T.assert_eq(exported[3].report_id, r3.report_id, "newest last [3]")

        -- Eviction cleans up report_ids index so evicted report could be re-added if needed
        T.assert_true(Sync.AddReport(store, r4), "fourth add succeeds")
        T.assert_true(Sync.AddReport(store, r5), "fifth add succeeds")
        T.assert_true(Sync.AddReport(store, r6), "sixth add evicts r1")
        T.assert_eq(#store.reports, 5, "capped at limit 5")
        T.assert_eq(store.reports[1].report_id, r6.report_id, "newest is r6")
        T.assert_true(store.report_ids[r1.report_id] == nil, "evicted report_id cleared from index")
    end

    -- 2. End-to-end Master <-> Caves cross-shard & client migration sync
    do
        local prev_net = rawget(_G, "TheNet")
        local prev_shard = rawget(_G, "TheShard")
        local prev_world = rawget(_G, "TheWorld")
        local prev_is_master = rawget(_G, "Shard_IsMaster")
        local prev_get_shards = rawget(_G, "Shard_GetConnectedShards")
        local prev_shardid = rawget(_G, "SHARDID")

        local current_shard_id = "1"
        local current_is_master = true

        _G.SHARDID = { MASTER = "1" }
        _G.TheNet = {
            GetIsServer = function() return true end,
            SystemMessage = function() end,
        }
        _G.TheShard = {
            GetShardId = function() return current_shard_id end,
            IsMaster = function() return current_is_master end,
            IsSecondary = function() return not current_is_master end,
        }
        _G.TheWorld = {
            state = { cycles = 11, time = 0.5 },
            HasTag = function(_, tag)
                if tag == "cave" then
                    return not current_is_master
                end
                return false
            end,
        }
        _G.Shard_IsMaster = function() return current_is_master end
        _G.Shard_GetConnectedShards = function()
            if current_is_master then
                return { ["2"] = { ready = true, shard_name = "Caves" } }
            end
            return { ["1"] = { ready = true, shard_name = "Master" } }
        end

        local master_env, caves_env
        local master_store = Sync.NewClientStore(50)
        local caves_store = Sync.NewClientStore(50)

        local bus
        bus = {
            active_player = { userid = "KU_TEST_1" },
            clients_on_shard = {
                ["1"] = { KU_TEST_1 = master_store },
                ["2"] = {},
            },
            deliver_to_client = function(sid, target_userid, key, ...)
                if sid == "1" then
                    if target_userid == nil or target_userid == "KU_TEST_1" then
                        local fn = master_env._client_handlers[key]
                        if fn and bus.clients_on_shard["1"]["KU_TEST_1"] then
                            fn(...)
                        end
                    end
                elseif sid == "2" then
                    if target_userid == nil or target_userid == "KU_TEST_1" then
                        local fn = caves_env._client_handlers[key]
                        if fn and bus.clients_on_shard["2"]["KU_TEST_1"] then
                            fn(...)
                        end
                    end
                end
            end,
            deliver_to_shard = function(sender_sid, target_sid, key, ...)
                local targets = {}
                if target_sid == nil then
                    if sender_sid == "1" then table.insert(targets, "2") end
                    if sender_sid == "2" then table.insert(targets, "1") end
                else
                    table.insert(targets, tostring(target_sid))
                end
                for _, tid in ipairs(targets) do
                    local saved_sid, saved_master = current_shard_id, current_is_master
                    current_shard_id = tid
                    current_is_master = (tid == "1")
                    local target_env = (tid == "1") and master_env or caves_env
                    local fn = target_env._shard_handlers[key]
                    if fn then
                        fn(sender_sid, ...)
                    end
                    current_shard_id, current_is_master = saved_sid, saved_master
                end
            end,
        }

        master_env = create_mock_shard_env("1", true, bus)
        caves_env = create_mock_shard_env("2", false, bus)

        local master_collector = Collector.New()
        MetricsInit.RegisterBuiltins(master_collector)
        local caves_collector = Collector.New()
        MetricsInit.RegisterBuiltins(caves_collector)

        current_shard_id, current_is_master = "1", true
        Sync.Setup(master_env, master_collector, master_store, { history_limit = 50 })
        T.assert_eq(master_store._server_store.limit, 50, "server_store limit matches configured history_limit (not forced >= 100)")

        current_shard_id, current_is_master = "2", false
        Sync.Setup(caves_env, caves_collector, caves_store, { history_limit = 50 })

        -- Fight 1 happens in Master (Deerclops)
        current_shard_id, current_is_master = "1", true
        master_collector:StartBossSession("boss_1", "deerclops", "Deerclops", 100, 4000)
        master_collector:Record("damage_total", "boss_1", "p1", "Wilson", 4000, "hambat", 105, "wilson")
        master_collector:EndBossSession("boss_1", 110, "victory")

        T.assert_eq(#master_store._server_store.reports, 1, "master server has 1 report")
        T.assert_eq(#caves_store._server_store.reports, 1, "caves server synced report from master")
        T.assert_eq(#master_store.reports, 1, "player on master received report")
        T.assert_eq(master_store.reports[1].world_type, "master", "master report tagged world_type=master")

        -- Fight 2 happens in Caves (Toadstool) while player is still on Master
        current_shard_id, current_is_master = "2", false
        caves_collector:StartBossSession("boss_2", "toadstool", "Toadstool", 200, 52500)
        caves_collector:Record("damage_total", "boss_2", "p2", "Wolfgang", 52500, "darksword", 215, "wolfgang")
        caves_collector:EndBossSession("boss_2", 220, "victory")

        T.assert_eq(#caves_store._server_store.reports, 2, "caves server has 2 reports")
        T.assert_eq(#master_store._server_store.reports, 2, "master server received caves report")
        T.assert_eq(#master_store.reports, 2, "player on master immediately received caves report")
        T.assert_eq(master_store.reports[1].boss_prefab, "toadstool", "newest on master client is toadstool")
        T.assert_eq(master_store.reports[1].world_type, "caves", "caves report tagged world_type=caves")

        -- Player migrates from Master to Caves (client store resets on shard load, then requests sync)
        bus.clients_on_shard["1"]["KU_TEST_1"] = nil
        caves_store = Sync.NewClientStore(50)
        bus.clients_on_shard["2"]["KU_TEST_1"] = caves_store
        -- Rebind caves client handlers to new caves_store (as modmain does on shard reload)
        current_shard_id, current_is_master = "2", false
        local reassembler = require("bossmeter/core/serializer").NewReassembler()
        caves_env._client_handlers["BossMeter:SyncChunk"] = function(msg_id, idx, total, data)
            local full = reassembler:Push(msg_id, idx, total, data)
            if full then
                local ok, summary = require("bossmeter/core/serializer").Decode(full)
                if ok and type(summary) == "table" then
                    Sync.AddReport(caves_store, summary)
                end
            end
        end
        Sync.RequestHistorySync(caves_env)

        T.assert_eq(#caves_store.reports, 2, "migrated client on caves received all 2 reports")
        T.assert_eq(caves_store.reports[1].boss_prefab, "toadstool", "caves client [1] is newest (toadstool)")
        T.assert_eq(caves_store.reports[2].boss_prefab, "deerclops", "caves client [2] is oldest (deerclops)")
        T.assert_true(caves_store.reports[1]._is_summary_only == true, "history sync sends summary-only payload")
        T.assert_true(caves_store.reports[1].metrics["damage_total"].series == nil, "summary-only strips series")
        T.assert_true(caves_store.reports[1].metrics["damage_total"].sources == nil, "summary-only strips sources")

        -- On-demand detail fetch upgrades summary-only entry in-place
        local target_rid = Sync.GetReportId(caves_store.reports[1])
        Sync.RequestReportDetail(caves_env, target_rid)
        T.assert_true(caves_store.reports[1]._is_summary_only == nil, "detail fetch upgraded entry in-place")
        T.assert_true(caves_store.reports[1].metrics["damage_total"].series ~= nil, "detail fetch restored series")
        T.assert_true(caves_store.reports[1].metrics["damage_total"].sources ~= nil, "detail fetch restored sources")

        -- Incremental sync: passing caves_store (already has 2 reports) sends 0 missing reports
        local prev_count = #caves_store.reports
        Sync.RequestHistorySync(caves_env, caves_store)
        T.assert_eq(#caves_store.reports, prev_count, "incremental sync skips already-known reports")

        -- Test Master world OnSave / OnLoad persistence
        local world_save_data = {}
        local mock_world = {}
        for _, fn in ipairs(master_env._world_postinits) do
            current_shard_id, current_is_master = "1", true
            fn(mock_world)
        end
        mock_world.OnSave(mock_world, world_save_data)
        T.assert_true(type(world_save_data.bossmeter_history_json) == "string", "master world saved history json")

        -- Simulate fresh Master restart loading from save, and fresh Caves requesting history
        local master_env2 = create_mock_shard_env("1", true, bus)
        local caves_env2 = create_mock_shard_env("2", false, bus)
        master_env = master_env2
        caves_env = caves_env2
        local master_store2 = Sync.NewClientStore(50)
        local caves_store2 = Sync.NewClientStore(50)

        current_shard_id, current_is_master = "1", true
        Sync.Setup(master_env2, Collector.New(), master_store2, { history_limit = 50 })
        local restored_master_world = {}
        for _, fn in ipairs(master_env2._world_postinits) do
            fn(restored_master_world)
        end
        restored_master_world.OnLoad(restored_master_world, world_save_data)
        T.assert_eq(#master_store2._server_store.reports, 2, "master restored 2 reports from save")

        current_shard_id, current_is_master = "2", false
        Sync.Setup(caves_env2, Collector.New(), caves_store2, { history_limit = 50 })
        local restored_caves_world = {}
        for _, fn in ipairs(caves_env2._world_postinits) do
            fn(restored_caves_world)
        end
        T.assert_eq(#caves_store2._server_store.reports, 2, "caves pulled 2 reports from master on boot")
        T.assert_eq(caves_store2._server_store.reports[1].boss_prefab, "toadstool", "caves boot [1] matches")
        T.assert_eq(caves_store2._server_store.reports[2].boss_prefab, "deerclops", "caves boot [2] matches")

        -- Restore globals
        _G.TheNet = prev_net
        _G.TheShard = prev_shard
        _G.TheWorld = prev_world
        _G.Shard_IsMaster = prev_is_master
        _G.Shard_GetConnectedShards = prev_get_shards
        _G.SHARDID = prev_shardid
    end
end
