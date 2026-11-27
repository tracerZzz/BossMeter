-- scripts/bossmeter/core/history_query.lua
-- Pure-Lua filtering and pagination helpers for BossMeter history report list.

local HistoryQuery = {}

local OUTCOME_LABELS = {
    victory = "击杀",
    timeout = "脱战",
    despawn = "消失",
}

local function trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function tokenize_query(query)
    local q = trim(query)
    if q == "" then
        return {}
    end
    local tokens = {}
    for tok in string.gmatch(string.lower(q), "%S+") do
        table.insert(tokens, tok)
    end
    return tokens
end

local function build_search_haystack(report, resolve_boss_name_fn)
    local parts = {}
    local function push(val)
        if type(val) == "string" and val ~= "" then
            table.insert(parts, string.lower(val))
        elseif type(val) == "number" then
            table.insert(parts, tostring(val))
        end
    end

    if type(resolve_boss_name_fn) == "function" then
        push(resolve_boss_name_fn(report.boss_prefab, report.boss_name))
    end
    push(report.boss_name)
    push(report.boss_prefab)

    push(report.outcome)
    if report.outcome and OUTCOME_LABELS[report.outcome] then
        push(OUTCOME_LABELS[report.outcome])
    end

    local sd, ed = report.start_day, report.end_day
    if sd and ed then
        if sd == ed then
            push(string.format("第%d天", sd))
            push(string.format("第 %d 天", sd))
        else
            push(string.format("第%d-%d天", sd, ed))
            push(string.format("第 %d-%d 天", sd, ed))
        end
        push(sd)
        push(ed)
    elseif sd then
        push(string.format("第%d天", sd))
        push(string.format("第 %d 天", sd))
        push(sd)
    end

    for pid, pinfo in pairs(report.players or {}) do
        push(pid)
        if type(pinfo) == "table" then
            push(pinfo.name)
            push(pinfo.prefab)
        end
    end

    return table.concat(parts, " ")
end

--- Filter reports by space-separated AND keywords across Boss name/prefab, outcome, day range, and players.
-- Preserves original index in `reports` so clicking a filtered row opens the exact report.
function HistoryQuery.Filter(reports, query, resolve_boss_name_fn)
    local out = {}
    if type(reports) ~= "table" then
        return out
    end
    local tokens = tokenize_query(query)
    if #tokens == 0 then
        for i, r in ipairs(reports) do
            table.insert(out, { index = i, report = r })
        end
        return out
    end

    for i, r in ipairs(reports) do
        local hay = build_search_haystack(r, resolve_boss_name_fn)
        local matched = true
        for _, tok in ipairs(tokens) do
            if not string.find(hay, tok, 1, true) then
                matched = false
                break
            end
        end
        if matched then
            table.insert(out, { index = i, report = r })
        end
    end
    return out
end

local OUTCOME_ORDER = { victory = 1, timeout = 2, despawn = 3 }

local function get_boss_key_and_label(report, resolve_boss_name_fn)
    local prefab = (type(report.boss_prefab) == "string" and report.boss_prefab ~= "") and report.boss_prefab or nil
    local label = nil
    if type(resolve_boss_name_fn) == "function" then
        label = resolve_boss_name_fn(prefab, report.boss_name)
    end
    if type(label) ~= "string" or label == "" then
        label = report.boss_name or prefab or "Boss"
    end
    local key = prefab or label
    return key, label, prefab
end

--- Collect distinct selectable filter options for Boss, Outcome, Day, and Player columns.
function HistoryQuery.GetFilterOptions(reports, resolve_boss_name_fn)
    local boss_map = {}
    local outcome_map = {}
    local day_map = {}
    local player_map = {}

    for _, r in ipairs(reports or {}) do
        local bkey, blabel, bprefab = get_boss_key_and_label(r, resolve_boss_name_fn)
        if not boss_map[bkey] then
            boss_map[bkey] = { value = bkey, label = blabel, prefab = bprefab, count = 0 }
        end
        boss_map[bkey].count = boss_map[bkey].count + 1

        local out_key = tostring(r.outcome or "unknown")
        if not outcome_map[out_key] then
            outcome_map[out_key] = { value = out_key, label = OUTCOME_LABELS[out_key] or out_key, count = 0 }
        end
        outcome_map[out_key].count = outcome_map[out_key].count + 1

        local sd = tonumber(r.start_day)
        local ed = tonumber(r.end_day) or sd
        if sd then
            if ed < sd then ed = sd end
            for d = sd, ed do
                if not day_map[d] then
                    day_map[d] = { value = d, label = string.format("第 %d 天", d), count = 0 }
                end
                day_map[d].count = day_map[d].count + 1
            end
        end

        local seen_players = {}
        for pid, pinfo in pairs(r.players or {}) do
            local pname = (type(pinfo) == "table" and type(pinfo.name) == "string" and pinfo.name ~= "")
                and pinfo.name or tostring(pid)
            if not seen_players[pname] then
                seen_players[pname] = true
                if not player_map[pname] then
                    player_map[pname] = { value = pname, label = pname, count = 0 }
                end
                player_map[pname].count = player_map[pname].count + 1
            end
        end
    end

    local bosses = {}
    for _, v in pairs(boss_map) do table.insert(bosses, v) end
    table.sort(bosses, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.label < b.label
    end)

    local outcomes = {}
    for _, v in pairs(outcome_map) do table.insert(outcomes, v) end
    table.sort(outcomes, function(a, b)
        local oa = OUTCOME_ORDER[a.value] or 99
        local ob = OUTCOME_ORDER[b.value] or 99
        if oa ~= ob then return oa < ob end
        return a.label < b.label
    end)

    local days = {}
    for _, v in pairs(day_map) do table.insert(days, v) end
    table.sort(days, function(a, b)
        return a.value > b.value -- newest day first
    end)

    local players = {}
    for _, v in pairs(player_map) do table.insert(players, v) end
    table.sort(players, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.label < b.label
    end)

    return {
        bosses = bosses,
        outcomes = outcomes,
        days = days,
        players = players,
    }
end

--- Filter reports by column dropdown selections ({ boss, outcome, day, player }), preserving original indices.
function HistoryQuery.FilterByColumns(reports, filters, resolve_boss_name_fn)
    local out = {}
    if type(reports) ~= "table" then
        return out
    end
    local f_boss = filters and filters.boss
    local f_outcome = filters and filters.outcome
    local f_day = filters and tonumber(filters.day)
    local f_player = filters and filters.player

    for i, r in ipairs(reports) do
        local matched = true
        if f_boss ~= nil and f_boss ~= "" then
            local bkey, blabel = get_boss_key_and_label(r, resolve_boss_name_fn)
            if bkey ~= f_boss and blabel ~= f_boss then
                matched = false
            end
        end
        if matched and f_outcome ~= nil and f_outcome ~= "" then
            if tostring(r.outcome or "unknown") ~= f_outcome then
                matched = false
            end
        end
        if matched and f_day ~= nil then
            local sd = tonumber(r.start_day)
            local ed = tonumber(r.end_day) or sd
            if not sd or f_day < sd or f_day > ed then
                matched = false
            end
        end
        if matched and f_player ~= nil and f_player ~= "" then
            local found_player = false
            for pid, pinfo in pairs(r.players or {}) do
                local pname = (type(pinfo) == "table" and type(pinfo.name) == "string" and pinfo.name ~= "")
                    and pinfo.name or tostring(pid)
                if pname == f_player or pid == f_player then
                    found_player = true
                    break
                end
            end
            if not found_player then
                matched = false
            end
        end
        if matched then
            table.insert(out, { index = i, report = r })
        end
    end
    return out
end

--- Slice an array of items into a 1-based page with clamped bounds.
function HistoryQuery.Paginate(items, page, page_size)
    local list = type(items) == "table" and items or {}
    local size = math.max(1, math.floor(tonumber(page_size) or 6))
    local total_items = #list
    local total_pages = math.max(1, math.ceil(total_items / size))
    local cur_page = math.floor(tonumber(page) or 1)
    if cur_page < 1 then
        cur_page = 1
    elseif cur_page > total_pages then
        cur_page = total_pages
    end

    local slice = {}
    local start_idx = 0
    local end_idx = 0
    if total_items > 0 then
        start_idx = (cur_page - 1) * size + 1
        end_idx = math.min(total_items, start_idx + size - 1)
        for i = start_idx, end_idx do
            table.insert(slice, list[i])
        end
    end

    return {
        items = slice,
        page = cur_page,
        page_size = size,
        total_pages = total_pages,
        total_items = total_items,
        start_idx = start_idx,
        end_idx = end_idx,
    }
end

return HistoryQuery
