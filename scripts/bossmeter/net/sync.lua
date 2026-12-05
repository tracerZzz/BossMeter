-- scripts/bossmeter/net/sync.lua
-- ModRPC synchronization layer: lightweight BossState heartbeat + chunked post-combat report push.

local Serializer = require("bossmeter/core/serializer")

local Sync = {}

local RPC_NAMESPACE = "BossMeter"
local CHUNK_SIZE = 4096
local MAX_KNOWN_IDS_BYTES = 16384
local MAX_REPORT_ID_BYTES = 128
local HISTORY_SYNC_COOLDOWN = 3.0
local DETAIL_REQ_COOLDOWN = 0.5

Sync.MIN_HISTORY_LIMIT = 5
Sync.MAX_HISTORY_LIMIT = 500
Sync.DEFAULT_HISTORY_LIMIT = 50

--- Clamp and integer-normalize a history limit into [MIN_HISTORY_LIMIT, MAX_HISTORY_LIMIT].
function Sync.NormalizeHistoryLimit(limit, fallback)
    local n = tonumber(limit)
    if not n or n ~= n then
        n = tonumber(fallback) or Sync.DEFAULT_HISTORY_LIMIT
    end
    n = math.floor(n + 0.5)
    if n < Sync.MIN_HISTORY_LIMIT then
        n = Sync.MIN_HISTORY_LIMIT
    elseif n > Sync.MAX_HISTORY_LIMIT then
        n = Sync.MAX_HISTORY_LIMIT
    end
    return n
end

function Sync.GetReportId(summary)
    if type(summary) ~= "table" then
        return ""
    end
    if type(summary.report_id) == "string" and summary.report_id ~= "" then
        return summary.report_id
    end
    return string.format("%s:%s:%s:%.2f",
        tostring(summary.shard_id or "local"),
        tostring(summary.session_id or 0),
        tostring(summary.boss_id or 0),
        tonumber(summary.end_time or 0) or 0
    )
end

local function ensure_report_id_index(store)
    if not store.report_ids then
        store.report_ids = {}
        for _, r in ipairs(store.reports or {}) do
            store.report_ids[Sync.GetReportId(r)] = true
        end
    end
    return store.report_ids
end

function Sync.NewClientStore(history_limit)
    return {
        limit = Sync.NormalizeHistoryLimit(history_limit, Sync.DEFAULT_HISTORY_LIMIT),
        reports = {},
        report_ids = {},
        unavailable_details = {},
        active_boss_name = nil,
        active_boss_prefab = nil,
        active_bosses = {},
        on_report_callbacks = {},
        on_state_callbacks = {},
        on_limit_callbacks = {},
    }
end

function Sync.NewServerStore(history_limit)
    return {
        limit = Sync.NormalizeHistoryLimit(history_limit, Sync.DEFAULT_HISTORY_LIMIT),
        reports = {},
        report_ids = {},
        _cached_save_json = nil,
        _save_dirty = true,
    }
end

--- Update the sliding-window history limit in memory, immediately evicting oldest records if over cap.
function Sync.SetHistoryLimit(store, new_limit)
    if not store then
        return Sync.DEFAULT_HISTORY_LIMIT, 0
    end
    local limit = Sync.NormalizeHistoryLimit(new_limit, store.limit)
    store.limit = limit
    local id_index = ensure_report_id_index(store)
    local evicted = 0
    while #store.reports > store.limit do
        local removed = table.remove(store.reports)
        if removed then
            id_index[Sync.GetReportId(removed)] = nil
        end
        evicted = evicted + 1
    end
    if evicted > 0 then
        store._save_dirty = true
    end
    for _, cb in ipairs(store.on_limit_callbacks or {}) do
        cb(limit, evicted, store)
    end
    return limit, evicted
end

--- Return cached JSON representation of server_store for O(1) world:OnSave when unchanged.
function Sync.SerializeServerStore(server_store)
    if not server_store or #server_store.reports == 0 then
        return nil
    end
    if not server_store._save_dirty and type(server_store._cached_save_json) == "string" then
        return server_store._cached_save_json
    end
    local ok, encoded = pcall(Serializer.Encode, Sync.ExportReportsOldestFirst(server_store))
    if ok and type(encoded) == "string" then
        server_store._cached_save_json = encoded
        server_store._save_dirty = false
        return encoded
    end
    return nil
end

--- Build a lightweight summary-only copy of a SessionSummary (strips per-second series & source breakdowns).
function Sync.BuildSummaryOnly(summary)
    if type(summary) ~= "table" then
        return summary
    end
    local slim = {
        report_id = summary.report_id,
        shard_id = summary.shard_id,
        world_type = summary.world_type,
        session_id = summary.session_id,
        boss_id = summary.boss_id,
        boss_prefab = summary.boss_prefab,
        boss_name = summary.boss_name,
        boss_max_hp = summary.boss_max_hp,
        start_time = summary.start_time,
        end_time = summary.end_time,
        start_day = summary.start_day,
        start_day_time = summary.start_day_time,
        end_day = summary.end_day,
        duration = summary.duration,
        bucket_seconds = summary.bucket_seconds,
        pause_gaps = summary.pause_gaps,
        outcome = summary.outcome,
        players = summary.players,
        player_buffs = summary.player_buffs,
        metric_defs = summary.metric_defs,
        metrics = {},
        _is_summary_only = true,
    }
    for metric_id, m in pairs(summary.metrics or {}) do
        slim.metrics[metric_id] = {
            grand_total = m.grand_total,
            totals = m.totals,
            rates = m.rates,
            shares = m.shares,
            active_dps = m.active_dps,
            active_seconds = m.active_seconds,
        }
    end
    return slim
end

--- Insert newest report at index 1 with deduplication, evicting oldest tail records beyond store.limit.
-- If an existing entry is summary-only and the incoming report is full, upgrades it in-place.
-- @param is_live boolean|nil True when pushed live right after combat ends (vs history/detail sync)
-- @return boolean added_or_upgraded
function Sync.AddReport(store, summary, is_live)
    if not store or type(summary) ~= "table" then
        return false
    end
    local id_index = ensure_report_id_index(store)
    local rid = Sync.GetReportId(summary)
    if id_index[rid] then
        if not summary._is_summary_only then
            for i, existing in ipairs(store.reports) do
                if Sync.GetReportId(existing) == rid and existing._is_summary_only then
                    store.reports[i] = summary
                    store._save_dirty = true
                    if store.unavailable_details then
                        store.unavailable_details[rid] = nil
                    end
                    for _, cb in ipairs(store.on_report_callbacks or {}) do
                        cb(summary, store, is_live == true)
                    end
                    return true
                end
            end
        end
        return false
    end
    id_index[rid] = true
    table.insert(store.reports, 1, summary)
    store._save_dirty = true
    while #store.reports > store.limit do
        local removed = table.remove(store.reports)
        if removed then
            id_index[Sync.GetReportId(removed)] = nil
        end
    end
    for _, cb in ipairs(store.on_report_callbacks or {}) do
        cb(summary, store, is_live == true)
    end
    return true
end

--- Export reports ordered from oldest to newest so sequential AddReport reproduces newest-first order.
function Sync.ExportReportsOldestFirst(store, max_count)
    local out = {}
    if not store or not store.reports then
        return out
    end
    local total = #store.reports
    local count = max_count and math.min(total, max_count) or total
    for i = count, 1, -1 do
        table.insert(out, store.reports[i])
    end
    return out
end

function Sync.SetBossState(store, state, boss_name, boss_id, boss_prefab, is_new)
    local key = boss_id ~= nil and tostring(boss_id) or tostring(boss_name or "Boss")
    store.active_bosses = store.active_bosses or {}
    if state == "start" then
        local display = boss_name or "Boss"
        store.active_bosses[key] = { name = display, prefab = boss_prefab }
        store.active_boss_name = display
        store.active_boss_prefab = boss_prefab
    else
        store.active_bosses[key] = nil
        local _, next_entry = next(store.active_bosses)
        if type(next_entry) == "table" then
            store.active_boss_name = next_entry.name
            store.active_boss_prefab = next_entry.prefab
        else
            store.active_boss_name = next_entry
            store.active_boss_prefab = nil
        end
    end
    local notify_state = store.active_boss_name and "start" or "end"
    local meta = {
        raw_state = state,
        is_new = (is_new == true),
        boss_name = boss_name,
        boss_prefab = boss_prefab,
        boss_id = boss_id,
    }
    for _, cb in ipairs(store.on_state_callbacks) do
        cb(notify_state, store.active_boss_name, store, meta)
    end
end

--- Filter out trivial/accidental timeout or despawn reports (e.g. a single stray hit).
function Sync.ShouldBroadcastReport(summary)
    if not summary then
        return false
    end
    if summary.outcome == "victory" then
        return true
    end
    if not summary.metrics or next(summary.metrics) == nil then
        return false
    end
    local dmg = summary.metrics["damage_total"]
    if dmg and (dmg.grand_total or 0) > 0 and (summary.duration or 0) >= 3 then
        return true
    end
    local deaths = summary.metrics["deaths"]
    if deaths and (deaths.grand_total or 0) > 0 then
        return true
    end
    if summary.metric_defs then
        for _, def in pairs(summary.metric_defs) do
            if def.is_custom then
                return true
            end
        end
    end
    return false
end

local function get_local_shard_id()
    local shard = rawget(_G, "TheShard")
    if shard and shard.GetShardId then
        local id = shard:GetShardId()
        if id ~= nil and id ~= "" then
            return tostring(id)
        end
    end
    return "1"
end

local function is_master_shard()
    local fn = rawget(_G, "Shard_IsMaster")
    if type(fn) == "function" then
        return fn()
    end
    local shard = rawget(_G, "TheShard")
    if shard and shard.IsSecondary then
        return not shard:IsSecondary()
    end
    return true
end

local function get_master_shard_id()
    local shard_ids = rawget(_G, "SHARDID")
    return (shard_ids and shard_ids.MASTER) or "1"
end

local function ensure_report_metadata(summary)
    if type(summary) ~= "table" then
        return
    end
    if not summary.shard_id then
        summary.shard_id = get_local_shard_id()
    end
    if not summary.world_type then
        local world = rawget(_G, "TheWorld")
        local shard = rawget(_G, "TheShard")
        if (world and world.HasTag and world:HasTag("cave"))
            or (shard and shard.IsSecondary and shard:IsSecondary()) then
            summary.world_type = "caves"
        else
            summary.world_type = "master"
        end
    end
    if not summary.report_id or summary.report_id == "" then
        summary.report_id = Sync.GetReportId(summary)
    end
end

--- Request incremental history summary sync from the currently connected shard server.
function Sync.RequestHistorySync(env, store)
    if not (env and env.SendModRPCToServer and env.GetModRPC) then
        return
    end
    local rpc = env.GetModRPC(RPC_NAMESPACE, "RequestHistorySync")
    if not rpc then
        return
    end
    local known_json = ""
    if store and store.reports and #store.reports > 0 then
        local ids = {}
        for _, r in ipairs(store.reports) do
            table.insert(ids, Sync.GetReportId(r))
            if #ids >= Sync.MAX_HISTORY_LIMIT then
                break
            end
        end
        known_json = Serializer.Encode(ids)
    end
    env.SendModRPCToServer(rpc, known_json)
end

--- Request full detail payload (series & source breakdowns) for a specific report_id.
function Sync.RequestReportDetail(env, report_id)
    if not (env and env.SendModRPCToServer and env.GetModRPC) or not report_id then
        return
    end
    local rpc = env.GetModRPC(RPC_NAMESPACE, "RequestReportDetail")
    if rpc then
        env.SendModRPCToServer(rpc, tostring(report_id))
    end
end

--- Register Client, Server, and Shard ModRPC handlers and hook Server Collector callbacks.
function Sync.Setup(env, collector, store, config)
    local client_reassembler = Serializer.NewReassembler()
    local shard_reassembler = Serializer.NewReassembler()
    local next_msg_id = 1
    local history_sync_last = {}
    local detail_req_last = {}

    local server_limit = Sync.NormalizeHistoryLimit(config and config.history_limit, Sync.DEFAULT_HISTORY_LIMIT)
    local server_store = Sync.NewServerStore(server_limit)
    if store then
        store._server_store = server_store
    end

    local function now_sec()
        return (GetTime and GetTime()) or 0
    end

    local function allow_rate_limit(tbl, uid, cooldown)
        if not uid then
            return false
        end
        local t = now_sec()
        local last = tbl[uid]
        if last ~= nil and t >= last and (t - last) < cooldown then
            return false
        end
        tbl[uid] = t
        return true
    end

    local function next_scoped_msg_id()
        local id = string.format("%s:%d", get_local_shard_id(), next_msg_id)
        next_msg_id = next_msg_id + 1
        return id
    end

    local function send_report_to_client(target_userid, summary, is_live)
        if not (env.SendModRPCToClient and env.GetClientModRPC) then
            return
        end
        local rpc = env.GetClientModRPC(RPC_NAMESPACE, "SyncChunk")
        if not rpc then
            return
        end
        local encoded = Serializer.Encode(summary)
        local chunks = Serializer.ChunkPayload(encoded, CHUNK_SIZE)
        local msg_id = next_scoped_msg_id()
        local total = #chunks
        local live_flag = is_live == true
        for idx, chunk in ipairs(chunks) do
            env.SendModRPCToClient(rpc, target_userid, msg_id, idx, total, chunk, live_flag)
        end
    end

    local function send_report_to_shard(target_shard_id, summary)
        if not (env.SendModRPCToShard and env.GetShardModRPC) then
            return
        end
        local rpc = env.GetShardModRPC(RPC_NAMESPACE, "ShardSyncReport")
        if not rpc then
            return
        end
        -- DST C++ SendModRPCToShard accepts nil (all connected shards) or a list table of shard IDs;
        -- passing a bare string triggers "Invalid RPC sender list" on Secondary shards.
        local shard_target = target_shard_id
        if shard_target ~= nil and type(shard_target) ~= "table" then
            shard_target = { tostring(shard_target) }
        end
        local encoded = Serializer.Encode(summary)
        local chunks = Serializer.ChunkPayload(encoded, CHUNK_SIZE)
        local msg_id = next_scoped_msg_id()
        local total = #chunks
        for idx, chunk in ipairs(chunks) do
            env.SendModRPCToShard(rpc, shard_target, msg_id, idx, total, chunk)
        end
    end

    local function forward_report_to_other_shards(summary, exclude_shard_id)
        local get_shards = rawget(_G, "Shard_GetConnectedShards")
        if type(get_shards) == "function" then
            local connected = get_shards() or {}
            local excl = exclude_shard_id ~= nil and tostring(exclude_shard_id) or nil
            for sid, _ in pairs(connected) do
                if tostring(sid) ~= excl then
                    send_report_to_shard(sid, summary)
                end
            end
        elseif exclude_shard_id == nil then
            send_report_to_shard(nil, summary)
        end
    end

    local function sync_history_to_client(player, known_ids_json)
        if not (player and player.userid) then
            return
        end
        -- Notify late-joining / shard-migrating player of any currently active Boss fights (silent, is_new=false)
        if collector and collector.GetActiveSessions and env.SendModRPCToClient and env.GetClientModRPC then
            local state_rpc = env.GetClientModRPC(RPC_NAMESPACE, "BossState")
            if state_rpc then
                for _, session in pairs(collector:GetActiveSessions() or {}) do
                    env.SendModRPCToClient(
                        state_rpc,
                        player.userid,
                        "start",
                        session.boss_name,
                        session.boss_id,
                        session.boss_prefab,
                        false
                    )
                end
            end
        end

        local known_set = {}
        if type(known_ids_json) == "string" and known_ids_json ~= "" and #known_ids_json <= MAX_KNOWN_IDS_BYTES then
            local ok, ids = Serializer.Decode(known_ids_json)
            if ok and type(ids) == "table" then
                for _, rid in ipairs(ids) do
                    known_set[tostring(rid)] = true
                end
            end
        end

        local ordered = Sync.ExportReportsOldestFirst(server_store)
        local missing = {}
        for _, summary in ipairs(ordered) do
            local rid = Sync.GetReportId(summary)
            if not known_set[rid] then
                table.insert(missing, Sync.BuildSummaryOnly(summary))
            end
        end
        if #missing == 0 then
            return
        end

        local world = rawget(_G, "TheWorld")
        if world and world.DoTaskInTime then
            local idx = 1
            local target_uid = player.userid
            local function send_next()
                local item = missing[idx]
                if not item then
                    return
                end
                send_report_to_client(target_uid, item, false)
                idx = idx + 1
                if idx <= #missing then
                    world:DoTaskInTime(0.05, send_next)
                end
            end
            world:DoTaskInTime(0, send_next)
        else
            for _, item in ipairs(missing) do
                send_report_to_client(player.userid, item, false)
            end
        end
    end

    local function sync_history_to_shard(target_shard_id)
        local ordered = Sync.ExportReportsOldestFirst(server_store)
        for _, summary in ipairs(ordered) do
            send_report_to_shard(target_shard_id, summary)
        end
    end

    -- Client-side handlers
    env.AddClientModRPCHandler(RPC_NAMESPACE, "BossState", function(state, boss_name, boss_id, boss_prefab, is_new)
        Sync.SetBossState(store, state, boss_name, boss_id, boss_prefab, is_new)
    end)

    env.AddClientModRPCHandler(RPC_NAMESPACE, "SyncChunk", function(msg_id, idx, total, data, is_live)
        local full_payload = client_reassembler:Push(msg_id, idx, total, data)
        if full_payload then
            local ok, summary = Serializer.Decode(full_payload)
            if ok and type(summary) == "table" then
                Sync.AddReport(store, summary, is_live == true)
            end
        end
    end)

    env.AddClientModRPCHandler(RPC_NAMESPACE, "DetailUnavailable", function(report_id)
        if store and report_id then
            store.unavailable_details = store.unavailable_details or {}
            store.unavailable_details[tostring(report_id)] = true
            for _, cb in ipairs(store.on_report_callbacks or {}) do
                cb(nil, store, false)
            end
        end
    end)

    -- Server-side client-request handlers (rate-limited & size-checked)
    if env.AddModRPCHandler then
        env.AddModRPCHandler(RPC_NAMESPACE, "RequestHistorySync", function(player, known_ids_json)
            local net = rawget(_G, "TheNet")
            if not (net and net:GetIsServer()) or not (player and player.userid) then
                return
            end
            if not allow_rate_limit(history_sync_last, player.userid, HISTORY_SYNC_COOLDOWN) then
                return
            end
            if known_ids_json ~= nil and (type(known_ids_json) ~= "string" or #known_ids_json > MAX_KNOWN_IDS_BYTES) then
                return
            end
            sync_history_to_client(player, known_ids_json)
        end)

        env.AddModRPCHandler(RPC_NAMESPACE, "RequestReportDetail", function(player, report_id)
            local net = rawget(_G, "TheNet")
            if not (net and net:GetIsServer()) or not (player and player.userid) or not report_id then
                return
            end
            if not allow_rate_limit(detail_req_last, player.userid, DETAIL_REQ_COOLDOWN) then
                return
            end
            local rid_str = tostring(report_id)
            if #rid_str == 0 or #rid_str > MAX_REPORT_ID_BYTES then
                return
            end
            for _, summary in ipairs(server_store.reports or {}) do
                if Sync.GetReportId(summary) == rid_str then
                    send_report_to_client(player.userid, summary, false)
                    return
                end
            end
            if env.SendModRPCToClient and env.GetClientModRPC then
                local unavail_rpc = env.GetClientModRPC(RPC_NAMESPACE, "DetailUnavailable")
                if unavail_rpc then
                    env.SendModRPCToClient(unavail_rpc, player.userid, rid_str)
                end
            end
        end)
    end

    -- Server-side cross-shard handlers (Master <-> Caves unified history)
    if env.AddShardModRPCHandler then
        env.AddShardModRPCHandler(RPC_NAMESPACE, "ShardSyncReport", function(sender_shard_id, msg_id, idx, total, data)
            local net = rawget(_G, "TheNet")
            if not (net and net:GetIsServer()) then
                return
            end
            local scoped_id = tostring(sender_shard_id or "remote") .. ":" .. tostring(msg_id)
            local full_payload = shard_reassembler:Push(scoped_id, idx, total, data)
            if not full_payload then
                return
            end
            local ok, summary = Serializer.Decode(full_payload)
            if ok and type(summary) == "table" then
                ensure_report_metadata(summary)
                local added = Sync.AddReport(server_store, summary)
                if added then
                    send_report_to_client(nil, summary, true)
                    if is_master_shard() then
                        forward_report_to_other_shards(summary, sender_shard_id)
                    end
                end
            end
        end)

        env.AddShardModRPCHandler(RPC_NAMESPACE, "ShardRequestHistory", function(sender_shard_id)
            local net = rawget(_G, "TheNet")
            if net and net:GetIsServer() and is_master_shard() and sender_shard_id ~= nil then
                sync_history_to_shard(sender_shard_id)
            end
        end)
    end

    -- Server-side broadcast & world persistence hooks
    local net = rawget(_G, "TheNet")
    if net and net:GetIsServer() then
        if env.AddPrefabPostInit then
            env.AddPrefabPostInit("world", function(inst)
                if is_master_shard() then
                    local prev_onsave = inst.OnSave
                    inst.OnSave = function(w, data)
                        if prev_onsave then
                            prev_onsave(w, data)
                        end
                        if data and #server_store.reports > 0 then
                            local encoded = Sync.SerializeServerStore(server_store)
                            if encoded then
                                data.bossmeter_history_json = encoded
                            end
                        end
                    end

                    local prev_onload = inst.OnLoad
                    inst.OnLoad = function(w, data)
                        if prev_onload then
                            prev_onload(w, data)
                        end
                        if data and type(data.bossmeter_history_json) == "string" then
                            local ok, decoded = Serializer.Decode(data.bossmeter_history_json)
                            if ok and type(decoded) == "table" then
                                for _, summary in ipairs(decoded) do
                                    if type(summary) == "table" then
                                        ensure_report_metadata(summary)
                                        Sync.AddReport(server_store, summary)
                                    end
                                end
                            end
                        end
                    end
                else
                    -- Secondary shard (e.g. Caves): bidirectionally sync with Master on boot and on (re)connect
                    local function sync_with_master()
                        if env.SendModRPCToShard and env.GetShardModRPC then
                            local rpc = env.GetShardModRPC(RPC_NAMESPACE, "ShardRequestHistory")
                            if rpc then
                                env.SendModRPCToShard(rpc, nil)
                            end
                        end
                        sync_history_to_shard(nil)
                    end
                    if inst.DoTaskInTime then
                        inst:DoTaskInTime(1, sync_with_master)
                    else
                        sync_with_master()
                    end
                    if inst.ListenForEvent then
                        inst:ListenForEvent("ms_newmastersessionid", function()
                            if inst.DoTaskInTime then
                                inst:DoTaskInTime(0.5, sync_with_master)
                            else
                                sync_with_master()
                            end
                        end)
                    end
                end
            end)
        end

        collector:OnSessionStart(function(session, resumed)
            env.SendModRPCToClient(
                env.GetClientModRPC(RPC_NAMESPACE, "BossState"),
                nil,
                "start",
                session.boss_name,
                session.boss_id,
                session.boss_prefab,
                not resumed
            )
        end)

        if collector.OnSessionPause then
            collector:OnSessionPause(function(session)
                env.SendModRPCToClient(
                    env.GetClientModRPC(RPC_NAMESPACE, "BossState"),
                    nil,
                    "end",
                    session.boss_name,
                    session.boss_id,
                    session.boss_prefab,
                    false
                )
            end)
        end

        collector:OnSessionEnd(function(summary)
            env.SendModRPCToClient(
                env.GetClientModRPC(RPC_NAMESPACE, "BossState"),
                nil,
                "end",
                summary.boss_name,
                summary.boss_id,
                summary.boss_prefab,
                false
            )

            -- Only push meaningful reports (filter out stray accidental hits)
            if Sync.ShouldBroadcastReport(summary) then
                ensure_report_metadata(summary)
                Sync.AddReport(server_store, summary)
                send_report_to_client(nil, summary, true)

                if is_master_shard() then
                    forward_report_to_other_shards(summary, nil)
                else
                    send_report_to_shard(nil, summary)
                end
            end
        end)
    end
end

return Sync
