-- scripts/bossmeter/core/session.lua
-- Boss fight session lifecycle management and per-second bucket aggregation.

local SessionManager = {}
SessionManager.__index = SessionManager

local function get_world_day()
    local world = rawget(_G, "TheWorld")
    if world and world.state and type(world.state.cycles) == "number" then
        return world.state.cycles + 1
    end
    return nil
end

local function get_world_day_time()
    local world = rawget(_G, "TheWorld")
    if world and world.state and type(world.state.time) == "number" then
        return world.state.time
    end
    return nil
end

local function get_world_shard_info()
    local shard = rawget(_G, "TheShard")
    local world = rawget(_G, "TheWorld")
    local shard_id = (shard and shard.GetShardId and shard:GetShardId()) or "1"
    local world_type = "master"

    if world and world.HasTag and world:HasTag("cave") then
        world_type = "caves"
    elseif shard and shard.IsSecondary and shard:IsSecondary() then
        world_type = "caves"
    end

    return tostring(shard_id), world_type
end

--- Create a new SessionManager.
-- @param registry Registry instance
function SessionManager.New(registry)
    local self = setmetatable({}, SessionManager)
    self.registry = registry
    self.active_sessions = {}
    self.pending_timeout_sessions = {}
    self.next_session_seq = 1
    return self
end

--- Compute active DPS per player from 1-second damage buckets.
-- Counts hit seconds; consecutive hits within gap_threshold seconds bridge the gap as continuous combat.
-- @param totals table [player_id] -> total damage
-- @param series table|nil [player_id] -> array of 1-second bucket values
-- @param gap_threshold number|nil Max gap in seconds treated as continuous active combat (default 5)
-- @return table active_dps, table active_seconds
function SessionManager.CalcActiveDps(totals, series, gap_threshold)
    local max_gap = gap_threshold or 5
    local active_dps = {}
    local active_seconds = {}
    if type(totals) ~= "table" then
        return active_dps, active_seconds
    end
    for pid, total_val in pairs(totals) do
        local arr = series and series[pid]
        local active_sec = 0
        if type(arr) == "table" then
            local prev_b = nil
            for b = 1, #arr do
                if (arr[b] or 0) > 0 then
                    if prev_b == nil then
                        active_sec = 1
                    else
                        local diff = b - prev_b
                        if diff <= max_gap then
                            active_sec = active_sec + diff
                        else
                            active_sec = active_sec + 1
                        end
                    end
                    prev_b = b
                end
            end
        end
        if active_sec <= 0 and (total_val or 0) > 0 then
            active_sec = 1
        end
        active_seconds[pid] = active_sec
        active_dps[pid] = active_sec > 0 and ((total_val or 0) / active_sec) or 0
    end
    return active_dps, active_seconds
end

--- Start or retrieve an active Boss fight session.
-- @param boss_id string|number Unique Boss identifier (e.g. GUID)
-- @param boss_prefab string Prefab name (e.g. "deerclops")
-- @param boss_name string Display name
-- @param start_time number Current world/game time in seconds
-- @param boss_max_hp number|nil Optional max HP
function SessionManager:StartSession(boss_id, boss_prefab, boss_name, start_time, boss_max_hp, boss_entity, pre_hit_hp_pct)
    if boss_id == nil then
        return nil, "boss_id is required"
    end
    local existing = self.active_sessions[boss_id]
    if existing then
        if boss_entity and not existing.entity then
            existing.entity = boss_entity
        end
        return existing, nil
    end

    local now = start_time or 0
    local expired_pending = nil
    local pending = self.pending_timeout_sessions[boss_id]
    if pending then
        local ent = boss_entity or pending.entity
        local is_full_hp = false
        local pct = pre_hit_hp_pct
        if pct == nil and ent and ent.IsValid and ent:IsValid() and ent.components and ent.components.health and ent.components.health.GetPercent then
            pct = ent.components.health:GetPercent()
        end
        if type(pct) == "number" and pct >= 0.999 then
            is_full_hp = true
        end
        self.pending_timeout_sessions[boss_id] = nil
        if not is_full_hp then
            -- Resume the timed-out session; record out-of-combat gap without counting it toward active duration
            local paused_at = pending.paused_at or pending.last_activity_time or now
            if now > paused_at then
                pending.paused_duration = (pending.paused_duration or 0) + (now - paused_at)
                pending.pause_gaps = pending.pause_gaps or {}
                table.insert(pending.pause_gaps, {
                    start_offset = math.max(0, paused_at - pending.start_time),
                    end_offset = math.max(0, now - pending.start_time),
                })
            end
            pending.paused_at = nil
            pending.timeout_at = nil
            pending.last_activity_time = math.max(pending.last_activity_time or 0, now)
            if boss_entity and not pending.entity then
                pending.entity = boss_entity
            end
            self.active_sessions[boss_id] = pending
            return pending, nil, true, nil
        else
            -- Boss healed to full: finalize previous timed-out session before starting a new one
            expired_pending = self:_FinalizeSession(pending, pending.paused_at or pending.last_activity_time, "timeout")
        end
    end

    local session = {
        session_id = self.next_session_seq,
        boss_id = boss_id,
        boss_prefab = boss_prefab or "unknown",
        boss_name = boss_name or boss_prefab or "Unknown Boss",
        boss_max_hp = boss_max_hp or 0,
        entity = boss_entity,
        start_time = now,
        start_day = get_world_day(),
        start_day_time = get_world_day_time(),
        last_activity_time = now,
        paused_duration = 0,
        pause_gaps = {},
        combat_players = {}, -- [player_id] = last_combat_time
        players = {},       -- [player_id] = { id = player_id, name = player_name, prefab = ... }
        player_buffs = {},  -- [player_id] = { [buff_id] = true }
        metrics = {},       -- [metric_id] = { totals = { [player_id] = num }, sources = { [player_id] = { [src] = num } }, buckets = { [sec_idx] = { [player_id] = num } } }
        source_icons = {},  -- [source_name] = { prefab = ..., atlas = ..., image = ..., tex = ... }
    }
    self.next_session_seq = self.next_session_seq + 1
    self.active_sessions[boss_id] = session
    return session, nil, false, expired_pending
end

function SessionManager:GetPendingSession(boss_id)
    return self.pending_timeout_sessions[boss_id]
end

function SessionManager:GetSession(boss_id)
    return self.active_sessions[boss_id]
end

function SessionManager:GetActiveSessions()
    return self.active_sessions
end

function SessionManager:RecordPlayerBuff(boss_id, player_id, buff_id)
    local session = self.active_sessions[boss_id]
    if not session or not player_id or not buff_id then
        return
    end
    local pid = tostring(player_id)
    session.player_buffs = session.player_buffs or {}
    session.player_buffs[pid] = session.player_buffs[pid] or {}
    session.player_buffs[pid][tostring(buff_id)] = true
end

function SessionManager:TouchSession(boss_id, current_time, player_id)
    local session = self.active_sessions[boss_id]
    if not session then
        return
    end
    local now = current_time or session.last_activity_time
    if current_time and current_time > session.last_activity_time then
        session.last_activity_time = current_time
    end
    if player_id then
        local pid = tostring(player_id)
        local prev = session.combat_players[pid] or -1
        if now > prev then
            session.combat_players[pid] = now
        end
    end
end

--- Record a metric value into an active session.
-- @param boss_id string|number
-- @param metric_id string
-- @param player_id string
-- @param player_name string
-- @param value number
-- @param source_name string|nil Optional breakdown source (e.g. weapon/food name)
-- @param timestamp number|nil Event timestamp in seconds
-- @param player_prefab string|nil Optional player prefab
-- @param options table|nil Optional { touch_activity = bool (default true), combat_interaction = bool }
function SessionManager:RecordValue(boss_id, metric_id, player_id, player_name, value, source_name, timestamp, player_prefab, options)
    local session = self.active_sessions[boss_id]
    if not session then
        return false, "no active session for boss_id: " .. tostring(boss_id)
    end
    if type(value) ~= "number" or value ~= value then -- nil or NaN check
        return false, "invalid numeric value"
    end

    local metric_def = self.registry and self.registry:GetMetric(metric_id)
    if not metric_def then
        return false, "unregistered metric: " .. tostring(metric_id)
    end

    local pid = tostring(player_id or "unknown")
    if not session.players[pid] then
        session.players[pid] = {
            id = pid,
            name = player_name or pid,
            prefab = player_prefab or "",
        }
    elseif player_name and player_name ~= "" then
        session.players[pid].name = player_name
    end

    local now = timestamp or session.last_activity_time or session.start_time
    local should_touch = not options or options.touch_activity ~= false
    if should_touch and now > session.last_activity_time then
        session.last_activity_time = now
    end
    if options and options.combat_interaction then
        local prev_combat = session.combat_players[pid] or -1
        if now > prev_combat then
            session.combat_players[pid] = now
        end
    end

    local mdata = session.metrics[metric_id]
    if not mdata then
        mdata = {
            totals = {},
            sources = {},
            buckets = {},
        }
        session.metrics[metric_id] = mdata
    end

    -- Aggregate total
    local prev = mdata.totals[pid] or 0
    if metric_def.aggregation == "max" then
        if value > prev then
            mdata.totals[pid] = value
        end
    else
        mdata.totals[pid] = prev + value
    end

    -- Source breakdown + optional deduplicated icon metadata for vanilla/Mod logos
    if source_name and source_name ~= "" then
        mdata.sources[pid] = mdata.sources[pid] or {}
        if metric_def.aggregation == "max" then
            local prev_src = mdata.sources[pid][source_name] or 0
            if value > prev_src then
                mdata.sources[pid][source_name] = value
            end
        else
            mdata.sources[pid][source_name] = (mdata.sources[pid][source_name] or 0) + value
        end
        if options and type(options.source_icon) == "table" and not session.source_icons[source_name] then
            session.source_icons[source_name] = options.source_icon
        end
    end

    -- 1-second time-series bucket (1-indexed second offset from start_time)
    if metric_def.track_timeseries then
        local elapsed = math.max(0, now - session.start_time)
        local bucket_idx = math.floor(elapsed) + 1
        mdata.buckets[bucket_idx] = mdata.buckets[bucket_idx] or {}
        if metric_def.aggregation == "max" then
            local prev_b = mdata.buckets[bucket_idx][pid] or 0
            if value > prev_b then
                mdata.buckets[bucket_idx][pid] = value
            end
        else
            mdata.buckets[bucket_idx][pid] = (mdata.buckets[bucket_idx][pid] or 0) + value
        end
    end

    return true
end

function SessionManager:_FinalizeSession(session, end_time, outcome)
    local finish = end_time or session.last_activity_time or session.start_time
    if finish < session.start_time then
        finish = session.start_time
    end
    local raw_span = math.max(0, finish - session.start_time)
    local paused_dur = session.paused_duration or 0
    local duration = math.max(1, raw_span - paused_dur)

    local shard_id, world_type = get_world_shard_info()
    local report_id = string.format("%s:%s:%s:%.2f",
        shard_id,
        tostring(session.session_id),
        tostring(session.boss_id),
        tonumber(finish) or 0
    )

    local summary = {
        report_id = report_id,
        shard_id = shard_id,
        world_type = world_type,
        session_id = session.session_id,
        boss_id = session.boss_id,
        boss_prefab = session.boss_prefab,
        boss_name = session.boss_name,
        boss_max_hp = session.boss_max_hp,
        start_time = session.start_time,
        end_time = finish,
        start_day = session.start_day,
        start_day_time = session.start_day_time,
        end_day = get_world_day() or session.start_day,
        duration = duration,
        bucket_seconds = (raw_span >= 6) and 5 or 1,
        pause_gaps = (session.pause_gaps and #session.pause_gaps > 0) and session.pause_gaps or nil,
        outcome = outcome or "victory",
        players = session.players,
        player_buffs = (session.player_buffs and next(session.player_buffs) ~= nil) and session.player_buffs or nil,
        metrics = {},
        metric_defs = {},
        source_icons = session.source_icons,
    }

    local bucket_sec = summary.bucket_seconds
    local max_bucket_1s = math.max(1, math.ceil(raw_span))
    local num_out_buckets = math.max(1, math.ceil(max_bucket_1s / bucket_sec))
    for metric_id, mdata in pairs(session.metrics) do
        local def = self.registry:GetMetric(metric_id)
        local grand_total = 0
        for _, val in pairs(mdata.totals) do
            grand_total = grand_total + val
        end

        local rates = {}
        local shares = {}
        for pid, val in pairs(mdata.totals) do
            rates[pid] = val / duration
            shares[pid] = grand_total > 0 and (val / grand_total) or 0
        end

        -- Compute active DPS at exact 1-second resolution before downsampling series
        local active_dps, active_seconds
        if metric_id == "damage_total" then
            local series_1s = {}
            for pid, _ in pairs(session.players) do
                if (mdata.totals[pid] or 0) > 0 then
                    local arr1 = {}
                    for b = 1, max_bucket_1s do
                        local bmap = mdata.buckets[b]
                        arr1[b] = (bmap and bmap[pid]) or 0
                    end
                    series_1s[pid] = arr1
                end
            end
            active_dps, active_seconds = SessionManager.CalcActiveDps(mdata.totals, series_1s, 5)
        end

        -- Downsample sparse 1-second buckets to bucket_sec (5s for fights >= 6s) and omit all-zero player curves
        local series = nil
        if def and def.track_timeseries then
            series = {}
            for pid, _ in pairs(session.players) do
                if (mdata.totals[pid] or 0) > 0 then
                    local arr = {}
                    for ob = 1, num_out_buckets do
                        local s_b = (ob - 1) * bucket_sec + 1
                        local e_b = math.min(max_bucket_1s, ob * bucket_sec)
                        local acc = 0
                        for b = s_b, e_b do
                            local bmap = mdata.buckets[b]
                            local v = bmap and bmap[pid]
                            if v then
                                if def.aggregation == "max" then
                                    if v > acc then acc = v end
                                else
                                    acc = acc + v
                                end
                            end
                        end
                        arr[ob] = acc
                    end
                    series[pid] = arr
                end
            end
        end

        summary.metrics[metric_id] = {
            grand_total = grand_total,
            totals = mdata.totals,
            rates = rates,
            shares = shares,
            active_dps = active_dps,
            active_seconds = active_seconds,
            sources = mdata.sources,
            series = series,
        }

        if def then
            summary.metric_defs[metric_id] = {
                id = def.id,
                name = def.name,
                category = def.category,
                unit = def.unit,
                aggregation = def.aggregation,
                chart_type = def.chart_type,
                order = def.order,
                is_custom = def.is_custom,
            }
        end
    end

    return summary, nil
end

--- End an active or pending-timeout Boss session and build a serializable SessionSummary.
-- @param boss_id string|number
-- @param end_time number
-- @param outcome string "victory" | "timeout" | "despawn"
function SessionManager:EndSession(boss_id, end_time, outcome)
    local session = self.active_sessions[boss_id]
    if session then
        self.active_sessions[boss_id] = nil
        return self:_FinalizeSession(session, end_time, outcome)
    end
    local pending = self.pending_timeout_sessions[boss_id]
    if pending then
        self.pending_timeout_sessions[boss_id] = nil
        local finish = (outcome == "victory") and end_time or (pending.paused_at or pending.last_activity_time or end_time)
        return self:_FinalizeSession(pending, finish, outcome)
    end
    return nil, "no active session"
end

--- End any active sessions that have exceeded combat_timeout without activity.
-- When resume_window > 0, timed-out sessions enter pending_timeout_sessions first and finalize after resume_window.
-- @param current_time number
-- @param timeout_seconds number
-- @param resume_window number|nil Grace window in seconds before finalizing timeout (default 0)
-- @return table ended Array of finalized SessionSummary objects, table paused Array of newly paused session objects
function SessionManager:PruneTimeouts(current_time, timeout_seconds, resume_window)
    local timeout = timeout_seconds or 30
    local grace = resume_window or 0
    local timed_out_ids = {}
    for boss_id, session in pairs(self.active_sessions) do
        if (current_time - session.last_activity_time) >= timeout then
            table.insert(timed_out_ids, boss_id)
        end
    end

    local ended = {}
    local paused = {}
    for _, boss_id in ipairs(timed_out_ids) do
        local session = self.active_sessions[boss_id]
        local finish_time = (session and session.last_activity_time) or current_time
        if grace > 0 and session then
            self.active_sessions[boss_id] = nil
            session.paused_at = finish_time
            session.timeout_at = current_time
            self.pending_timeout_sessions[boss_id] = session
            table.insert(paused, session)
        else
            local summary = self:EndSession(boss_id, finish_time, "timeout")
            if summary then
                table.insert(ended, summary)
            end
        end
    end

    if grace > 0 then
        local expired_ids = {}
        for boss_id, pending in pairs(self.pending_timeout_sessions) do
            if (current_time - (pending.timeout_at or current_time)) >= grace then
                table.insert(expired_ids, boss_id)
            end
        end
        for _, boss_id in ipairs(expired_ids) do
            local pending = self.pending_timeout_sessions[boss_id]
            self.pending_timeout_sessions[boss_id] = nil
            if pending then
                local summary = self:_FinalizeSession(pending, pending.paused_at or pending.last_activity_time, "timeout")
                if summary then
                    table.insert(ended, summary)
                end
            end
        end
    end

    return ended, paused
end

return SessionManager
