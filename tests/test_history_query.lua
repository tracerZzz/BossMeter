-- tests/test_history_query.lua
-- Unit tests for BossMeter history list search filtering and pagination.

local HistoryQuery = require("bossmeter/core/history_query")
local I18n = require("bossmeter/core/i18n")

return function(T)
    local reports = {
        {
            boss_prefab = "dragonfly",
            boss_name = "Dragonfly",
            outcome = "victory",
            start_day = 12,
            end_day = 12,
            players = { KU_1 = { name = "Wilson", prefab = "wilson" }, KU_2 = { name = "Wolfgang", prefab = "wolfgang" } },
        },
        {
            boss_prefab = "deerclops",
            boss_name = "Deerclops",
            outcome = "timeout",
            start_day = 31,
            end_day = 32,
            players = { KU_3 = { name = "Wigfrid", prefab = "wathgrithr" } },
        },
        {
            boss_prefab = "dragonfly",
            boss_name = "Dragonfly",
            outcome = "timeout",
            start_day = 45,
            end_day = 46,
            players = { KU_1 = { name = "Wilson", prefab = "wilson" }, KU_4 = { name = "Wortox", prefab = "wortox" } },
        },
        {
            boss_prefab = "beequeen",
            boss_name = "Bee Queen",
            outcome = "victory",
            start_day = 60,
            end_day = 60,
            players = { KU_4 = { name = "Wortox", prefab = "wortox" } },
        },
    }

    -- Empty/whitespace query returns all with preserved original indices
    local all = HistoryQuery.Filter(reports, "   ")
    T.assert_eq(#all, 4, "empty query returns all reports")
    T.assert_eq(all[3].index, 3, "preserves original report index")

    -- Boss name match
    local dfly = HistoryQuery.Filter(reports, "dragonfly")
    T.assert_eq(#dfly, 2, "search by boss name finds 2 dragonfly reports")
    T.assert_eq(dfly[1].index, 1, "first dragonfly keeps index 1")
    T.assert_eq(dfly[2].index, 3, "second dragonfly keeps index 3")

    -- Multi-token AND query (boss + localized outcome)
    local dfly_timeout = HistoryQuery.Filter(reports, "dragonfly " .. I18n.OutcomeLabel("timeout"))
    T.assert_eq(#dfly_timeout, 1, "multi-token query intersects boss and outcome")
    T.assert_eq(dfly_timeout[1].index, 3, "matched report keeps original index 3")

    -- Case-insensitive player name & prefab search
    local by_player = HistoryQuery.Filter(reports, "wortox")
    T.assert_eq(#by_player, 2, "case-insensitive player name search matches 2 reports")
    T.assert_eq(by_player[2].index, 4, "matched beequeen report keeps original index 4")

    -- Day number search
    local by_day = HistoryQuery.Filter(reports, "32")
    T.assert_eq(#by_day, 1, "search by end_day number matches deerclops")
    T.assert_eq(by_day[1].index, 2, "matched deerclops report keeps original index 2")

    -- Resolver callback support (e.g. localized Boss name differs from stored boss_name)
    local by_resolved = HistoryQuery.Filter(reports, "Royal Hive", function(prefab, fallback)
        if prefab == "beequeen" then
            return "Royal Hive"
        end
        return fallback
    end)
    T.assert_eq(#by_resolved, 1, "resolver display name is searchable")
    T.assert_eq(by_resolved[1].index, 4, "resolver match preserves original index 4")

    -- Zero matches
    local none = HistoryQuery.Filter(reports, "klaus")
    T.assert_eq(#none, 0, "unmatched query returns empty list")

    -- Pagination tests
    local big = {}
    for i = 1, 14 do
        table.insert(big, { index = i })
    end
    local p1 = HistoryQuery.Paginate(big, 1, 6)
    T.assert_eq(p1.page, 1, "page 1 clamped correctly")
    T.assert_eq(p1.total_pages, 3, "14 items @ 6/page = 3 pages")
    T.assert_eq(#p1.items, 6, "page 1 has 6 items")
    T.assert_eq(p1.items[1].index, 1, "page 1 starts at 1")
    T.assert_eq(p1.items[6].index, 6, "page 1 ends at 6")

    local p3 = HistoryQuery.Paginate(big, 99, 6)
    T.assert_eq(p3.page, 3, "out-of-range high page clamps to last page 3")
    T.assert_eq(#p3.items, 2, "page 3 has remaining 2 items")
    T.assert_eq(p3.items[1].index, 13, "page 3 starts at 13")
    T.assert_eq(p3.items[2].index, 14, "page 3 ends at 14")

    local p0 = HistoryQuery.Paginate(big, -5, 6)
    T.assert_eq(p0.page, 1, "out-of-range low page clamps to 1")

    local p_empty = HistoryQuery.Paginate({}, 2, 6)
    T.assert_eq(p_empty.page, 1, "empty pagination stays on page 1")
    T.assert_eq(p_empty.total_pages, 1, "empty pagination has 1 total_pages")
    T.assert_eq(#p_empty.items, 0, "empty pagination returns 0 items")

    -- Column dropdown options extraction & multi-column filtering
    local opts = HistoryQuery.GetFilterOptions(reports)
    T.assert_eq(#opts.bosses, 3, "3 distinct bosses extracted")
    T.assert_eq(opts.bosses[1].value, "dragonfly", "most frequent boss sorted first")
    T.assert_eq(opts.bosses[1].count, 2, "dragonfly count is 2")
    T.assert_eq(#opts.outcomes, 2, "2 distinct outcomes extracted")
    T.assert_eq(opts.outcomes[1].value, "victory", "victory ordered before timeout")
    T.assert_eq(#opts.days, 6, "6 distinct game days extracted across single and multi-day fights")
    T.assert_eq(opts.days[1].value, 60, "days sorted newest first (day 60 first)")
    T.assert_eq(#opts.players, 4, "4 distinct participating players extracted")

    local col_boss = HistoryQuery.FilterByColumns(reports, { boss = "dragonfly" })
    T.assert_eq(#col_boss, 2, "column boss filter matches 2 dragonfly reports")

    local col_day = HistoryQuery.FilterByColumns(reports, { day = 32 })
    T.assert_eq(#col_day, 1, "column day filter matches multi-day fight spanning day 32")
    T.assert_eq(col_day[1].index, 2, "day 32 match preserves original index 2")

    local col_combo = HistoryQuery.FilterByColumns(reports,
        { boss = "dragonfly", outcome = "timeout", day = 46, player = "Wortox" })
    T.assert_eq(#col_combo, 1, "multi-column AND filter intersects boss + outcome + day + player")
    T.assert_eq(col_combo[1].index, 3, "multi-column match preserves original index 3")

    local col_none = HistoryQuery.FilterByColumns(reports, { boss = "beequeen", outcome = "timeout" })
    T.assert_eq(#col_none, 0, "unmatched column combination returns empty")
end
