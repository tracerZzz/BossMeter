-- scripts/bossmeter/core/i18n.lua
-- Lightweight multi-language (zh / en) module for BossMeter UI, awards, and chat notices.
-- Game entities, items, and Boss names always prefer official DST STRINGS.NAMES first.

local I18n = {}

local current_lang = nil
local forced_lang = nil

local function detect_dst_lang()
    -- 1. Official DST LanguageTranslator
    local lt = rawget(_G, "LanguageTranslator")
    if type(lt) == "table" and type(lt.defaultlang) == "string" and lt.defaultlang ~= "" then
        local code = string.lower(lt.defaultlang)
        if code:find("^zh") then
            return "zh"
        end
        return "en"
    end
    -- 2. Official DST LOC module / TheNet
    local loc = rawget(_G, "LOC")
    if type(loc) == "table" and type(loc.GetLocaleCode) == "function" then
        local ok, code = pcall(loc.GetLocaleCode)
        if ok and type(code) == "string" and code ~= "" then
            if string.lower(code):find("^zh") then
                return "zh"
            end
            return "en"
        end
    end
    local net = rawget(_G, "TheNet")
    if type(net) == "table" and type(net.GetLanguageCode) == "function" then
        local ok, code = pcall(net.GetLanguageCode, net)
        if ok and type(code) == "string" and code ~= "" then
            if string.lower(code):find("^zh") then
                return "zh"
            end
            return "en"
        end
    end
    -- Default fallback (e.g. headless LuaJIT unit tests)
    return "zh"
end

function I18n.SetLanguage(lang)
    if lang == "zh" or lang == "en" then
        forced_lang = lang
        current_lang = lang
    else
        forced_lang = nil
        current_lang = nil
    end
end

function I18n.GetLanguage()
    if forced_lang then
        return forced_lang
    end
    if not current_lang then
        current_lang = detect_dst_lang()
    end
    return current_lang
end

function I18n.ResetCache()
    current_lang = nil
end

local DICT = {
    zh = {
        -- Worlds & outcomes
        world_master = "地上",
        world_caves = "地下",
        outcome_victory = "击杀",
        outcome_timeout = "脱战",
        outcome_despawn = "消失",

        -- Built-in metric names & units
        metric_damage_total = "总伤害",
        metric_damage_taken = "承受伤害",
        metric_mitigation = "护甲减伤",
        metric_deaths = "死亡/濒死",
        metric_healing_done = "治疗/回血",
        metric_consumables_used = "食物/药品消耗",
        unit_count = "次",

        -- HUD indicator
        hud_hover_default = "BossMeter 记录中\n左键拖动 | 右键重置位置",
        hud_hover_boss = "BossMeter 记录中：%s\n左键拖动 | 右键重置位置",

        -- Chat notices
        chat_start = "[BossMeter] 开始记录 Boss 战：%s",
        chat_end = "[BossMeter] %s 战斗结束（%s · 耗时 %s · 总伤 %.0f），按 [%s] 查看战报",

        -- Review panel titles & navigation
        panel_title = "BossMeter 战报记录",
        panel_history_title = "BossMeter 战报历史列表",
        panel_empty_meta = "暂无历史记录",
        panel_empty_body = "暂无 Boss 战记录\n\n击败或遭遇任意 Boss 后将自动统计并同步战报\n（支持伤害、承伤、减伤、死亡、治疗与消耗品全维度分析）",
        btn_back_list = "返回战报列表",
        btn_close = "关闭面板",
        btn_first_page = "首页",
        btn_first_page_hover = "跳至第 1 页",
        btn_prev_page = "上一页",
        btn_next_page = "下一页",
        btn_last_page = "末页",
        btn_last_page_hover = "跳至最后一页",
        btn_reset_filter = "重置筛选",
        btn_reset_filter_hover = "清空所有列筛选条件",
        page_fmt = "第 %d / %d 页",
        day_single = "第 %d 天",
        day_range = "第 %d-%d 天",
        history_meta_filtered = "筛选出 %d / %d 场（上限 %d 场）· 点击任意场次查看详细战报",
        history_meta_all = "已存 %d / %d 场（超出自动淘汰最早记录）· 点击表头漏斗可筛选",
        history_no_match = "未找到匹配筛选条件的战报，请切换筛选项或点击右下角「重置筛选」",
        detail_meta = "%s耗时 %s   ·   团队总伤 %s   ·   参战 %d 人",
        player_count_fmt = "%d 人",

        -- History table headers & filter options
        col_boss = "Boss",
        col_outcome = "结果",
        col_day = "游戏天数",
        col_players = "参战人数",
        col_duration = "耗时",
        col_team_dmg = "团队总伤",
        col_team_taken = "团队承伤",
        col_team_heal = "团队治疗",
        filter_hover_boss = "点击按 Boss 筛选",
        filter_hover_outcome = "点击按战斗结果筛选",
        filter_hover_day = "点击按游戏天数筛选",
        filter_hover_player = "点击按参战玩家筛选",
        filter_all_boss = "全部 Boss",
        filter_all_outcome = "全部结果",
        filter_all_day = "全部天数",
        filter_all_player = "全部玩家",
        filter_count_fmt = "%d场",

        -- Primary tabs & Overview table
        tab_overview = "战绩总览",
        tab_charts = "时间线",
        col_player_header = "玩家 / 高光称号",
        active_dps_fmt = "活跃 DPS: %s/s",
        active_dps_none = "活跃 DPS: -",
        hdr_damage = "总伤害与占比 · 活跃 DPS\n活跃 DPS = 总伤害 / 有效输出秒数（两次命中间隔 ≤ 5 秒视为连续活跃）\n点击按总伤害切换升序/降序",
        hdr_taken = "承受伤害\n点击切换升序/降序",
        hdr_mitigation = "护甲/坐骑减伤（护甲吸收、坐骑替抗、格挡及位面/阵营减伤合计）\n点击切换升序/降序",
        hdr_healing = "治疗/回血\n点击切换升序/降序",
        hdr_deaths = "死亡/濒死次数\n点击切换升序/降序",
        hdr_consumables = "食物/药品消耗次数\n点击切换升序/降序",
        tooltip_title_fmt = "【%s】%s",
        tooltip_buff_prefix = "增益:",
        tooltip_empty = "暂无详细来源记录",
        tooltip_empty_with_buff = "战斗中无额外道具消耗",
        buff_chili = "辣椒粉",
        buff_garlic = "蒜粉",
        buff_voltgoat = "羊冻",

        -- Timeline & Charts
        chart_title_default = "时间轴趋势",
        chart_title_fmt = "%s · 游戏时间线（↑/↓ 切换指标 · 点击玩家显隐 · 悬停查看详情）",
        overview_hint = "点击表头图标排序 · 悬停单元格或称号查看明细 · 方向键 ← / → 切换视图",
        no_player_data = "本场暂无玩家数据",
        chart_empty = "暂无趋势数据",
        chart_bar_empty = "暂无数据",
        chart_gap_label = "脱战",
        chart_cum_fmt = "%s%s  (累计 %s)",
        chart_time_day = "第%d天 %02d:%02d",
        chart_time_elapsed = "战斗时间 %s ~ %s",
        chart_time_range = "%s ~ %s  (%s)",
        chart_legend_show = "点击显示 %s 曲线",
        chart_legend_hide = "点击隐藏 %s 曲线",
        chart_metric_unit_hp = "伤害/血量",

        -- Awards
        award_mvp_damage_title = "输出核心",
        award_mvp_damage_hover = "【输出核心】全场伤害最高 (%.0f · %.0f%%)",
        award_iron_wall_title = "铜墙铁壁",
        award_iron_wall_hover = "【铜墙铁壁】护甲/坐骑减伤最高 (%.0f)",
        award_field_medic_title = "战地医官",
        award_field_medic_hover = "【战地医官】治疗回血最高 (%.0f)",
        award_frontline_tank_title = "抗压先锋",
        award_frontline_tank_hover = "【抗压先锋】承受伤害最高 (%.0f)",
        award_ghost_visitor_title = "灵魂常客",
        award_ghost_visitor_hover = "【灵魂常客】本场阵亡最多 (%.0f 次)",
        award_gourmet_title = "干饭大王",
        award_gourmet_hover = "【干饭大王】消耗食物/药品最多 (%.0f 次)",

        -- Generic / environmental source fallbacks (only when no official STRINGS.NAMES exists)
        src_fire = "火焰",
        src_cold = "严寒",
        src_hot = "过热",
        src_hunger = "饥饿",
        src_darkness = "黑暗",
        src_lightning = "闪电",
        src_regen = "自然恢复",
        src_unarmed = "徒手/技能",
        src_weapon = "武器",
        src_minion = "随从/召唤物",
        src_mount = "坐骑",
        src_mount_absorb = "坐骑吸收",
        src_armor = "护甲减伤",
        src_boss_attack = "Boss攻击",
        src_env_damage = "环境/持续伤害",
        src_heal = "治疗恢复",
        src_food = "食物",
        src_heal_item = "治疗道具",
        src_death = "阵亡",
        src_unknown = "未知来源",

        -- Client preferences popup & detail fallback
        btn_settings_hover = "个人设置（仅本机生效）",
        prefs_title = "个人设置（仅本机生效）",
        prefs_language = "界面语言",
        prefs_lang_auto = "跟随游戏",
        prefs_lang_zh = "简体中文",
        prefs_lang_en = "English",
        prefs_hotkey = "面板快捷键",
        prefs_key_prompt = "请按任意键 (Esc取消)",
        prefs_hud_rec = "战斗录制图标",
        prefs_chat_notice = "聊天栏提醒",
        prefs_on = "开启",
        prefs_off = "关闭",
        prefs_reset = "恢复服主默认",
        detail_unavailable = "该场战报详情已超出服务端保留上限，仅可查看汇总数据。",
    },

    en = {
        -- Worlds & outcomes
        world_master = "Forest",
        world_caves = "Caves",
        outcome_victory = "Victory",
        outcome_timeout = "Timeout",
        outcome_despawn = "Despawn",

        -- Built-in metric names & units
        metric_damage_total = "Damage",
        metric_damage_taken = "Taken",
        metric_mitigation = "Mitigated",
        metric_deaths = "Deaths",
        metric_healing_done = "Healing",
        metric_consumables_used = "Items Used",
        unit_count = "x",

        -- HUD indicator
        hud_hover_default = "BossMeter Recording\nLeft-drag to move | Right-click to reset",
        hud_hover_boss = "BossMeter Recording: %s\nLeft-drag to move | Right-click to reset",

        -- Chat notices
        chat_start = "[BossMeter] Recording Boss fight: %s",
        chat_end = "[BossMeter] %s ended (%s · %s · Total DMG %.0f). Press [%s] to view report",

        -- Review panel titles & navigation
        panel_title = "BossMeter Reports",
        panel_history_title = "BossMeter Fight History",
        panel_empty_meta = "No fight records yet",
        panel_empty_body = "No Boss fight records yet\n\nEngage or defeat any Boss to automatically record & sync stats\n(Damage, Taken, Mitigated, Deaths, Healing & Consumables)",
        btn_back_list = "Back to History",
        btn_close = "Close",
        btn_first_page = "First",
        btn_first_page_hover = "Jump to Page 1",
        btn_prev_page = "Prev Page",
        btn_next_page = "Next Page",
        btn_last_page = "Last",
        btn_last_page_hover = "Jump to Last Page",
        btn_reset_filter = "Reset",
        btn_reset_filter_hover = "Clear all column filters",
        page_fmt = "Page %d / %d",
        day_single = "Day %d",
        day_range = "Day %d-%d",
        history_meta_filtered = "Showing %d / %d fights (Cap %d) · Click any row for details",
        history_meta_all = "Stored %d / %d fights (FIFO cap) · Click column headers to filter",
        history_no_match = "No reports match the current filters. Change filters or click Reset.",
        detail_meta = "%sDuration %s   ·   Team DMG %s   ·   %d Players",
        player_count_fmt = "%dP",

        -- History table headers & filter options
        col_boss = "Boss",
        col_outcome = "Result",
        col_day = "Day",
        col_players = "Players",
        col_duration = "Time",
        col_team_dmg = "Team DMG",
        col_team_taken = "Team Taken",
        col_team_heal = "Team Heal",
        filter_hover_boss = "Click to filter by Boss",
        filter_hover_outcome = "Click to filter by Result",
        filter_hover_day = "Click to filter by Day",
        filter_hover_player = "Click to filter by Player",
        filter_all_boss = "All Bosses",
        filter_all_outcome = "All Results",
        filter_all_day = "All Days",
        filter_all_player = "All Players",
        filter_count_fmt = "%d",

        -- Primary tabs & Overview table
        tab_overview = "Overview",
        tab_charts = "Timeline",
        col_player_header = "Player / Highlights",
        active_dps_fmt = "Active DPS: %s/s",
        active_dps_none = "Active DPS: -",
        hdr_damage = "Total Damage & Share · Active DPS\nActive DPS = Damage / Active Seconds (hits <= 5s apart count as continuous)\nClick to sort by Total Damage",
        hdr_taken = "Damage Taken\nClick to sort",
        hdr_mitigation = "Mitigated Damage (Armor, Mount absorption, Block & Planar/Alignment)\nClick to sort",
        hdr_healing = "Healing Done\nClick to sort",
        hdr_deaths = "Deaths\nClick to sort",
        hdr_consumables = "Food & Healing Items Used\nClick to sort",
        tooltip_title_fmt = "[%s] %s",
        tooltip_buff_prefix = "Buffs:",
        tooltip_empty = "No source breakdown",
        tooltip_empty_with_buff = "No items consumed during fight",
        buff_chili = "Chili",
        buff_garlic = "Garlic",
        buff_voltgoat = "VoltJelly",

        -- Timeline & Charts
        chart_title_default = "Timeline",
        chart_title_fmt = "%s · Timeline (Up/Down metric · Click legend to toggle · Hover for details)",
        overview_hint = "Click headers to sort · Hover cells or badges for details · Left/Right to switch tab",
        no_player_data = "No player stats recorded",
        chart_empty = "No timeline data",
        chart_bar_empty = "No data",
        chart_gap_label = "Pause",
        chart_cum_fmt = "%s%s  (Total %s)",
        chart_time_day = "D%d %02d:%02d",
        chart_time_elapsed = "Elapsed %s ~ %s",
        chart_time_range = "%s ~ %s  (%s)",
        chart_legend_show = "Click to show %s",
        chart_legend_hide = "Click to hide %s",
        chart_metric_unit_hp = "HP",

        -- Awards
        award_mvp_damage_title = "Top DPS",
        award_mvp_damage_hover = "[Top DPS] Highest Damage (%.0f · %.0f%%)",
        award_iron_wall_title = "Iron Wall",
        award_iron_wall_hover = "[Iron Wall] Most Mitigated (%.0f)",
        award_field_medic_title = "Field Medic",
        award_field_medic_hover = "[Field Medic] Most Healing (%.0f)",
        award_frontline_tank_title = "Frontline",
        award_frontline_tank_hover = "[Frontline] Most Damage Taken (%.0f)",
        award_ghost_visitor_title = "Frequent Ghost",
        award_ghost_visitor_hover = "[Frequent Ghost] Most Deaths (%.0f)",
        award_gourmet_title = "Big Eater",
        award_gourmet_hover = "[Big Eater] Most Items Used (%.0f)",

        -- Generic / environmental source fallbacks
        src_fire = "Fire",
        src_cold = "Freezing",
        src_hot = "Overheating",
        src_hunger = "Starvation",
        src_darkness = "Darkness",
        src_lightning = "Lightning",
        src_regen = "Regeneration",
        src_unarmed = "Unarmed / Skill",
        src_weapon = "Weapon",
        src_minion = "Minion / Summon",
        src_mount = "Mount",
        src_mount_absorb = "Mount Absorb",
        src_armor = "Armor Mitigation",
        src_boss_attack = "Boss Attack",
        src_env_damage = "Environmental",
        src_heal = "Healing",
        src_food = "Food",
        src_heal_item = "Healing Item",
        src_death = "Death",
        src_unknown = "Unknown",

        -- Client preferences popup & detail fallback
        btn_settings_hover = "Preferences (Local Only)",
        prefs_title = "Preferences (Local Only)",
        prefs_language = "Language",
        prefs_lang_auto = "Auto",
        prefs_lang_zh = "简体中文",
        prefs_lang_en = "English",
        prefs_hotkey = "Panel Hotkey",
        prefs_key_prompt = "Press key (Esc cancel)",
        prefs_hud_rec = "Combat REC Badge",
        prefs_chat_notice = "Chat Notices",
        prefs_on = "On",
        prefs_off = "Off",
        prefs_reset = "Reset Defaults",
        detail_unavailable = "Full timeline details were evicted on the server; summary stats only.",
    },
}

-- Map language-neutral semantic keys (environmental causes & generic fallbacks) to i18n keys
local SOURCE_KEY_MAP = {
    fire = "src_fire",
    cold = "src_cold",
    hot = "src_hot",
    hunger = "src_hunger",
    DARKNESS = "src_darkness",
    darkness = "src_darkness",
    lightning = "src_lightning",
    regen = "src_regen",
    src_unarmed = "src_unarmed",
    src_weapon = "src_weapon",
    src_minion = "src_minion",
    src_mount = "src_mount",
    src_mount_absorb = "src_mount_absorb",
    src_armor = "src_armor",
    src_boss_attack = "src_boss_attack",
    src_env_damage = "src_env_damage",
    src_heal = "src_heal",
    src_food = "src_food",
    src_heal_item = "src_heal_item",
    src_death = "src_death",
    src_unknown = "src_unknown",
}

function I18n.T(key, ...)
    local lang = I18n.GetLanguage()
    local tbl = DICT[lang] or DICT.en
    local val = tbl[key] or DICT.en[key] or tostring(key)
    if select("#", ...) > 0 then
        return string.format(val, ...)
    end
    return val
end

function I18n.LookupOfficialName(prefab)
    if type(prefab) ~= "string" or prefab == "" then
        return nil
    end
    local strings = rawget(_G, "STRINGS")
    if strings and strings.NAMES then
        local localized = strings.NAMES[string.upper(prefab)]
        if type(localized) == "string" and localized ~= "" then
            return localized
        end
    end
    return nil
end

--- Resolve a display name for any metric source on the client:
-- 1. If icon_meta has mount_prefab/saddle_prefab or prefab, ALWAYS prefer official STRINGS.NAMES.
-- 2. If raw_name matches a prefab in STRINGS.NAMES, use official STRINGS.NAMES.
-- 3. If raw_name matches a generic/environmental semantic key (or legacy zh fallback), translate via I18n.
-- 4. Otherwise preserve raw_name (supports custom Mod display names & legacy saved reports).
function I18n.ResolveSourceDisplayName(raw_name, icon_meta)
    if type(raw_name) == "string" and raw_name:sub(1, 6) == "mount:" then
        local m_prefab, s_prefab = raw_name:match("^mount:([^:]+):?(.*)$")
        local mname = I18n.LookupOfficialName(m_prefab) or I18n.T("src_mount")
        if s_prefab and s_prefab ~= "" then
            local sname = I18n.LookupOfficialName(s_prefab)
            if sname then
                return mname .. " (" .. sname .. ")"
            end
        end
        return mname
    end
    if type(raw_name) == "string" and raw_name:sub(1, 12) == "boss_weapon:" then
        local a_key, w_key = raw_name:match("^boss_weapon:([^:]+):(.+)$")
        if a_key and w_key then
            local aname = I18n.LookupOfficialName(a_key) or a_key
            local wname = I18n.LookupOfficialName(w_key) or w_key
            return aname .. " · " .. wname
        end
    end
    if type(icon_meta) == "table" then
        if type(icon_meta.mount_prefab) == "string" and icon_meta.mount_prefab ~= "" then
            local mname = I18n.LookupOfficialName(icon_meta.mount_prefab) or I18n.T("src_mount")
            if type(icon_meta.saddle_prefab) == "string" and icon_meta.saddle_prefab ~= "" then
                local sname = I18n.LookupOfficialName(icon_meta.saddle_prefab)
                if sname then
                    return mname .. " (" .. sname .. ")"
                end
            end
            return mname
        end
        if type(icon_meta.prefab) == "string" and icon_meta.prefab ~= "" then
            local official = I18n.LookupOfficialName(icon_meta.prefab)
            if official then
                return official
            end
        end
    end
    if type(raw_name) == "string" and raw_name ~= "" then
        local official = I18n.LookupOfficialName(raw_name)
        if official then
            return official
        end
        local mapped = SOURCE_KEY_MAP[raw_name] or SOURCE_KEY_MAP[string.lower(raw_name)]
        if mapped then
            return I18n.T(mapped)
        end
        return raw_name
    end
    return I18n.T("src_unknown")
end

function I18n.WorldLabel(world_type, fallback)
    if world_type == "caves" then
        return I18n.T("world_caves")
    elseif world_type == "master" then
        return I18n.T("world_master")
    end
    return fallback or ""
end

function I18n.OutcomeLabel(outcome)
    if outcome == "victory" then
        return I18n.T("outcome_victory")
    elseif outcome == "timeout" then
        return I18n.T("outcome_timeout")
    elseif outcome == "despawn" then
        return I18n.T("outcome_despawn")
    end
    return tostring(outcome or "")
end

function I18n.MetricName(metric_id, fallback)
    local key = "metric_" .. tostring(metric_id or "")
    local lang = I18n.GetLanguage()
    local tbl = DICT[lang] or DICT.en
    if tbl[key] then
        return tbl[key]
    end
    return fallback or tostring(metric_id or "")
end

return I18n
