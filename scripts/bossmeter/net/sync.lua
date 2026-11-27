-- scripts/bossmeter/net/sync.lua
-- ModRPC synchronization layer: lightweight BossState heartbeat + chunked post-combat report push.

local Serializer = require("bossmeter/core/serializer")

local Sync = {}

local RPC_NAMESPACE = "BossMeter"
local CHUNK_SIZE = 4096

Sync.MIN_HISTORY_LIMIT = 5
Sync.MAX_HISTORY_LIMIT = 500
Sync.DEFAULT_HISTORY_LIMIT = 50
Sync.LIMIT_STORAGE_KEY = "bossmeter_history_limit"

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

function Sync.NewClientStore(history_limit)
    return {
        limit = Sync.NormalizeHistoryLimit(history_limit, Sync.DEFAULT_HISTORY_LIMIT),
        reports = {},
        active_boss_name = nil,
        active_boss_prefab = nil,
        active_bosses = {},
        on_report_callbacks = {},
        on_state_callbacks = {},
        on_limit_callbacks = {},
    }
end

--- Update the sliding-window history limit, immediately evicting the oldest records if over cap.
-- @param store table
-- @param new_limit number
-- @param persist boolean|nil Persist locally via TheSim:SetPersistentString (default true)
-- @return number normalized_limit, number evicted_count
function Sync.SetHistoryLimit(store, new_limit, persist)
    if not store then
        return Sync.DEFAULT_HISTORY_LIMIT, 0
    end
    local limit = Sync.NormalizeHistoryLimit(new_limit, store.limit)
    store.limit = limit
    local evicted = 0
    while #store.reports > store.limit do
        table.remove(store.reports)
        evicted = evicted + 1
    end
    if persist ~= false and TheSim and TheSim.SetPersistentString then
        TheSim:SetPersistentString(Sync.LIMIT_STORAGE_KEY, tostring(limit), false)
    end
    for _, cb in ipairs(store.on_limit_callbacks or {}) do
        cb(limit, evicted, store)
    end
    return limit, evicted
end

--- Load locally persisted history limit preference (overrides mod config default once user adjusts it in-panel).
function Sync.LoadSavedHistoryLimit(store)
    if not (store and TheSim and TheSim.GetPersistentString) then
        return
    end
    TheSim:GetPersistentString(Sync.LIMIT_STORAGE_KEY, function(load_success, str)
        if load_success and type(str) == "string" then
            local saved = tonumber(str:match("^%s*(%d+)%s*$"))
            if saved then
                Sync.SetHistoryLimit(store, saved, false)
            end
        end
    end)
end

--- Insert newest report at index 1 and evict oldest tail records beyond store.limit (FIFO sliding window).
function Sync.AddReport(store, summary)
    if not summary then
        return
    end
    table.insert(store.reports, 1, summary)
    while #store.reports > store.limit do
        table.remove(store.reports)
    end
    for _, cb in ipairs(store.on_report_callbacks) do
        cb(summary, store)
    end
end

function Sync.SetBossState(store, state, boss_name, boss_id, boss_prefab)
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
    for _, cb in ipairs(store.on_state_callbacks) do
        cb(notify_state, store.active_boss_name, store)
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

local OUTCOME_LABELS = {
    victory = "击杀",
    timeout = "脱战",
    despawn = "消失",
}

local function format_duration(sec)
    local s = math.floor(sec or 0)
    return string.format("%02d:%02d", math.floor(s / 60), s % 60)
end

local function broadcast_chat_notice(msg)
    if not TheNet or type(msg) ~= "string" or msg == "" then
        return
    end
    if TheNet.SystemMessage then
        TheNet:SystemMessage(msg)
    elseif TheNet.Announce then
        TheNet:Announce(msg)
    end
end

local function format_hotkey_label(toggle_key)
    if type(toggle_key) == "string" and toggle_key:sub(1, 4) == "KEY_" then
        return toggle_key:sub(5)
    end
    return "K"
end

--- Register Client ModRPC handlers and hook Server Collector callbacks.
function Sync.Setup(env, collector, store, config)
    local reassembler = Serializer.NewReassembler()
    local next_msg_id = 1
    local key_label = format_hotkey_label(config and config.toggle_key)

    env.AddClientModRPCHandler(RPC_NAMESPACE, "BossState", function(state, boss_name, boss_id, boss_prefab)
        Sync.SetBossState(store, state, boss_name, boss_id, boss_prefab)
    end)

    env.AddClientModRPCHandler(RPC_NAMESPACE, "SyncChunk", function(msg_id, idx, total, data)
        local full_payload = reassembler:Push(msg_id, idx, total, data)
        if full_payload then
            local ok, summary = Serializer.Decode(full_payload)
            if ok and type(summary) == "table" then
                Sync.AddReport(store, summary)
            end
        end
    end)

    -- Server-side broadcast hooks
    if TheNet and TheNet:GetIsServer() then
        collector:OnSessionStart(function(session)
            env.SendModRPCToClient(
                env.GetClientModRPC(RPC_NAMESPACE, "BossState"),
                nil,
                "start",
                session.boss_name,
                session.boss_id,
                session.boss_prefab
            )
            broadcast_chat_notice(string.format("[BossMeter] 开始记录 Boss 战：%s", tostring(session.boss_name or "Boss")))
        end)

        collector:OnSessionEnd(function(summary)
            env.SendModRPCToClient(
                env.GetClientModRPC(RPC_NAMESPACE, "BossState"),
                nil,
                "end",
                summary.boss_name,
                summary.boss_id,
                summary.boss_prefab
            )

            -- Only push meaningful reports (filter out stray accidental hits)
            if Sync.ShouldBroadcastReport(summary) then
                local outcome_str = OUTCOME_LABELS[summary.outcome] or tostring(summary.outcome)
                local total_dmg = (summary.metrics and summary.metrics["damage_total"] and summary.metrics["damage_total"].grand_total) or 0
                broadcast_chat_notice(string.format(
                    "[BossMeter] %s 战斗结束（%s · 耗时 %s · 总伤 %.0f），按 [%s] 查看战报",
                    tostring(summary.boss_name or "Boss"),
                    outcome_str,
                    format_duration(summary.duration),
                    total_dmg,
                    key_label
                ))

                local encoded = Serializer.Encode(summary)
                local chunks = Serializer.ChunkPayload(encoded, CHUNK_SIZE)
                local msg_id = next_msg_id
                next_msg_id = next_msg_id + 1
                local total = #chunks
                local rpc = env.GetClientModRPC(RPC_NAMESPACE, "SyncChunk")
                for idx, chunk in ipairs(chunks) do
                    env.SendModRPCToClient(rpc, nil, msg_id, idx, total, chunk)
                end
            end
        end)
    end
end

return Sync
