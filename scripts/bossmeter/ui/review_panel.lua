-- scripts/bossmeter/ui/review_panel.lua
-- DST native scoreboard-styled BossMeter review panel:
--   * History List view (with game day start/end, outcome, duration, total damage)
--   * Detail view with LoL-style "战绩总览" (Scoreboard + 7 hover icon chips) & polished "数据图表" (BarChart + interactive LineChart)
--   * Icon-only top navigation (History / Prev / Next / Close) with hover tooltips

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local ImageButton = require "widgets/imagebutton"
local Text = require "widgets/text"
local PlayerBadge = require "widgets/playerbadge"
local TEMPLATES = require "widgets/redux/templates"

local BarChart = require("bossmeter/ui/charts/bar_chart")
local LineChart = require("bossmeter/ui/charts/line_chart")
local NativeAssets = require("bossmeter/ui/native_assets")

local CATEGORIES = {
    { id = "damage",   label = "伤害输出" },
    { id = "survival", label = "生存承伤" },
    { id = "support",  label = "辅助治疗" },
    { id = "resource", label = "资源消耗" },
    { id = "custom",   label = "扩展指标" },
}

local OUTCOME_STYLE = {
    victory = { label = "击杀", color = { 1.00, 0.84, 0.32, 1 } },
    timeout = { label = "脱战", color = { 0.95, 0.58, 0.28, 1 } },
    despawn = { label = "消失", color = { 0.68, 0.76, 0.86, 1 } },
}

local PLAYER_COLOURS = {
    { 0.92, 0.40, 0.34, 1 },
    { 0.36, 0.70, 0.96, 1 },
    { 0.42, 0.84, 0.50, 1 },
    { 0.96, 0.74, 0.30, 1 },
    { 0.76, 0.52, 0.94, 1 },
    { 0.35, 0.86, 0.86, 1 },
}

local function format_duration(sec)
    local s = math.floor(sec or 0)
    return string.format("%02d:%02d", math.floor(s / 60), s % 60)
end

local function format_day_range(report)
    local sd = report and report.start_day
    local ed = report and report.end_day
    if sd and ed then
        if sd == ed then
            return string.format("第 %d 天", sd)
        else
            return string.format("第 %d-%d 天", sd, ed)
        end
    elseif sd then
        return string.format("第 %d 天", sd)
    end
    return nil
end

local function format_num(val)
    if not val or val == 0 then
        return "0"
    end
    if val >= 10000 then
        return string.format("%.1fk", val / 1000)
    end
    return string.format("%.0f", val)
end

local function get_metric_val(report, metric_id, pid)
    local m = report and report.metrics and report.metrics[metric_id]
    return (m and m.totals and m.totals[pid]) or 0
end

local function get_top_sources_multiline(report, metric_id, pid, limit)
    local m = report and report.metrics and report.metrics[metric_id]
    local src_map = m and m.sources and m.sources[pid]
    if not src_map or next(src_map) == nil then
        return "无记录"
    end
    local list = {}
    for sname, sval in pairs(src_map) do
        table.insert(list, { name = sname, val = sval })
    end
    table.sort(list, function(a, b) return a.val > b.val end)
    local parts = {}
    for i = 1, math.min(#list, limit or 4) do
        table.insert(parts, string.format("• %s: %.0f", list[i].name, list[i].val))
    end
    return table.concat(parts, "\n")
end

--- Create a clean custom pill tab button with reliable active background & bottom gold indicator bar.
local function create_tab_button(parent, label, w, h, onclick)
    local root = parent:AddChild(Widget("TabBtn"))

    local bg = root:AddChild(ImageButton("images/global.xml", "square.tex"))
    bg:ForceImageSize(w, h)
    bg.scale_on_focus = false
    bg.clickoffset = Vector3(0, 0, 0)
    bg:SetOnClick(onclick)
    root.bg = bg

    local underline = root:AddChild(Image("images/global.xml", "square.tex"))
    underline:SetSize(w - 8, 3)
    underline:SetPosition(0, -h / 2 + 1.5, 0)
    underline:SetTint(0.98, 0.82, 0.34, 1)
    underline:SetClickable(false)
    root.underline = underline

    local txt = root:AddChild(Text(HEADERFONT, 18, label))
    txt:SetPosition(0, 1, 0)
    root.txt = txt

    function root:SetActive(active)
        if active then
            self.bg:SetImageNormalColour(0.36, 0.28, 0.14, 0.92)
            self.bg:SetImageFocusColour(0.42, 0.33, 0.17, 0.96)
            self.txt:SetColour(1.0, 0.88, 0.42, 1)
            self.underline:Show()
        else
            self.bg:SetImageNormalColour(0.12, 0.11, 0.09, 0.65)
            self.bg:SetImageFocusColour(0.22, 0.20, 0.16, 0.82)
            self.txt:SetColour(0.76, 0.74, 0.70, 0.92)
            self.underline:Hide()
        end
    end

    root:SetActive(false)
    return root
end

local ReviewPanel = Class(Widget, function(self, store)
    Widget._ctor(self, "BossMeterReviewPanel")
    self.store = store
    self.report_idx = 1
    self.page_mode = "history" -- "history" (Boss fight list) | "detail" (Overview / Charts)
    self.view_mode = "overview" -- "overview" | "charts"
    self.active_category = "damage"
    self.active_metric_id = nil
    self.selected_pid = nil

    -- Official DST Tab-screen translucent scoreboard frame (1:1 scale & transparency with PlayerStatusScreen)
    self.bg = self:AddChild(Image("images/scoreboard.xml", "scoreboard_frame.tex"))
    self.bg:SetScale(0.96, 0.92)

    -- =========================================================================
    -- Top Header Bar (shared by History & Detail, with icon-only nav controls)
    -- =========================================================================
    local banner_y = 212

    self.boss_badge = self:AddChild(NativeAssets.CreateBossIconBadge(nil, 52))
    self.boss_badge:SetPosition(-392, banner_y, 0)

    self.outcome_txt = self:AddChild(Text(HEADERFONT, 22, ""))
    self.outcome_txt:SetHAlign(ANCHOR_LEFT)
    self.outcome_txt:SetRegionSize(80, 28)
    self.outcome_txt:SetPosition(-318, banner_y + 12, 0)

    self.boss_title_txt = self:AddChild(Text(HEADERFONT, 26, "BossMeter 战报记录"))
    self.boss_title_txt:SetHAlign(ANCHOR_LEFT)
    self.boss_title_txt:SetRegionSize(360, 32)
    self.boss_title_txt:SetPosition(-116, banner_y + 12, 0)
    self.boss_title_txt:SetColour(0.98, 0.94, 0.84, 1)

    self.meta_txt = self:AddChild(Text(BODYTEXTFONT, 16, ""))
    self.meta_txt:SetHAlign(ANCHOR_LEFT)
    self.meta_txt:SetRegionSize(500, 22)
    self.meta_txt:SetPosition(-106, banner_y - 13, 0)
    self.meta_txt:SetColour(0.80, 0.78, 0.72, 0.95)

    -- Icon-only navigation buttons (hover to reveal labels; disable auto-scaling to prevent texture blowup)
    self.list_btn = self:AddChild(TEMPLATES.StandardButton(function()
        self.page_mode = "history"
        self:Refresh()
    end, "", { 34, 34 }))
    self.list_btn:SetPosition(222, banner_y + 4, 0)
    self.list_btn:SetHoverText("返回战报列表", { offset_y = -32 })
    local list_ic = self.list_btn:AddChild(Image("images/scrapbook.xml", "sort1.tex"))
    list_ic:ScaleToSize(20, 20)
    list_ic:SetClickable(false)

    self.prev_btn = self:AddChild(ImageButton("images/global_redux.xml", "arrow2_left.tex", "arrow2_left_over.tex", "arrow_left_disabled.tex", "arrow2_left_down.tex"))
    self.prev_btn.scale_on_focus = false
    self.prev_btn.ignore_standard_scaling = true
    self.prev_btn:ForceImageSize(22, 28)
    self.prev_btn:SetPosition(264, banner_y + 4, 0)
    self.prev_btn:SetHoverText("上一场战报", { offset_y = -32 })
    self.prev_btn:SetOnClick(function()
        self:SelectReport(self.report_idx + 1)
    end)

    self.page_txt = self:AddChild(Text(HEADERFONT, 18, "0 / 0"))
    self.page_txt:SetPosition(306, banner_y + 4, 0)
    self.page_txt:SetColour(0.92, 0.86, 0.70, 1)

    self.next_btn = self:AddChild(ImageButton("images/global_redux.xml", "arrow2_right.tex", "arrow2_right_over.tex", "arrow_right_disabled.tex", "arrow2_right_down.tex"))
    self.next_btn.scale_on_focus = false
    self.next_btn.ignore_standard_scaling = true
    self.next_btn:ForceImageSize(22, 28)
    self.next_btn:SetPosition(348, banner_y + 4, 0)
    self.next_btn:SetHoverText("下一场战报", { offset_y = -32 })
    self.next_btn:SetOnClick(function()
        self:SelectReport(self.report_idx - 1)
    end)

    self.close_btn = self:AddChild(TEMPLATES.StandardButton(function()
        self:Hide()
    end, "✕", { 34, 34 }))
    self.close_btn:SetPosition(396, banner_y + 4, 0)
    self.close_btn:SetHoverText("关闭面板", { offset_y = -32 })

    self.banner_div = self:AddChild(NativeAssets.CreateDivider(835))
    self.banner_div:SetPosition(0, banner_y - 36, 0)

    -- =========================================================================
    -- Page 1: History List View (click any Boss fight to open Detail)
    -- =========================================================================
    self.history_root = self:AddChild(Widget("HistoryRoot"))

    local h_hdr_bg = self.history_root:AddChild(Image("images/global.xml", "square.tex"))
    h_hdr_bg:SetSize(830, 26)
    h_hdr_bg:SetPosition(0, 152, 0)
    h_hdr_bg:SetTint(0.16, 0.14, 0.11, 0.85)

    local h_cols = {
        { label = "Boss",     x = -305, w = 220, align = ANCHOR_LEFT },
        { label = "结果",     x = -125, w = 80,  align = ANCHOR_MIDDLE },
        { label = "游戏天数", x = -10,  w = 130, align = ANCHOR_MIDDLE },
        { label = "战斗耗时", x = 115,  w = 100, align = ANCHOR_MIDDLE },
        { label = "团队总伤", x = 235,  w = 110, align = ANCHOR_MIDDLE },
        { label = "参战人数", x = 355,  w = 90,  align = ANCHOR_MIDDLE },
    }
    for _, col in ipairs(h_cols) do
        local t = self.history_root:AddChild(Text(HEADERFONT, 16, col.label))
        t:SetHAlign(col.align)
        t:SetRegionSize(col.w, 22)
        t:SetPosition(col.x, 152, 0)
        t:SetColour(0.92, 0.82, 0.56, 1)
    end

    self.history_rows_root = self.history_root:AddChild(Widget("HistoryRows"))

    -- =========================================================================
    -- Page 2: Detail View (View Switcher + Scoreboard Overview + Polished Charts)
    -- =========================================================================
    self.detail_root = self:AddChild(Widget("DetailRoot"))

    local mode_y = 152
    self.overview_tab = create_tab_button(self.detail_root, "战绩总览", 124, 32, function()
        self.view_mode = "overview"
        self:Refresh()
    end)
    self.overview_tab:SetPosition(-352, mode_y, 0)

    self.charts_tab = create_tab_button(self.detail_root, "数据图表", 124, 32, function()
        self.view_mode = "charts"
        self:Refresh()
    end)
    self.charts_tab:SetPosition(-218, mode_y, 0)

    self.view_hint_txt = self.detail_root:AddChild(Text(BODYTEXTFONT, 15, "点击玩家行切换底部明细 · 悬停图标查看详情"))
    self.view_hint_txt:SetHAlign(ANCHOR_RIGHT)
    self.view_hint_txt:SetRegionSize(380, 22)
    self.view_hint_txt:SetPosition(225, mode_y, 0)
    self.view_hint_txt:SetColour(0.74, 0.72, 0.66, 0.9)

    -- -------------------------------------------------------------------------
    -- Detail Sub-view A: Overview (LoL Post-Game Scoreboard)
    -- -------------------------------------------------------------------------
    self.overview_root = self.detail_root:AddChild(Widget("OverviewRoot"))

    local hdr_y = 114
    local hdr_bg = self.overview_root:AddChild(Image("images/global.xml", "square.tex"))
    hdr_bg:SetSize(830, 26)
    hdr_bg:SetPosition(0, hdr_y, 0)
    hdr_bg:SetTint(0.16, 0.14, 0.11, 0.88)

    local cols = {
        { label = "玩家",         x = -326, w = 172, align = ANCHOR_LEFT },
        { label = "总伤害 / DPS", x = -152, w = 150, align = ANCHOR_MIDDLE },
        { label = "承受伤害",     x = -34,  w = 82,  align = ANCHOR_MIDDLE },
        { label = "护甲减伤",     x = 52,   w = 82,  align = ANCHOR_MIDDLE },
        { label = "治疗/回血",    x = 138,  w = 82,  align = ANCHOR_MIDDLE },
        { label = "死亡",         x = 210,  w = 56,  align = ANCHOR_MIDDLE },
        { label = "护甲损耗",     x = 282,  w = 82,  align = ANCHOR_MIDDLE },
        { label = "消耗品",       x = 368,  w = 78,  align = ANCHOR_MIDDLE },
    }
    for _, col in ipairs(cols) do
        local t = self.overview_root:AddChild(Text(HEADERFONT, 16, col.label))
        t:SetHAlign(col.align)
        t:SetRegionSize(col.w, 22)
        t:SetPosition(col.x, hdr_y, 0)
        t:SetColour(0.92, 0.82, 0.56, 1)
    end

    self.rows_root = self.overview_root:AddChild(Widget("ScoreboardRows"))

    -- Bottom Selected Player Breakdown Icon Bar (all 7 core metrics, hover for details)
    local detail_div = self.overview_root:AddChild(NativeAssets.CreateDivider(830))
    detail_div:SetPosition(0, -140, 0)

    local detail_bg = self.overview_root:AddChild(Image("images/global.xml", "square.tex"))
    detail_bg:SetSize(830, 82)
    detail_bg:SetPosition(0, -188, 0)
    detail_bg:SetTint(0.06, 0.05, 0.04, 0.45)

    self.detail_title = self.overview_root:AddChild(Text(HEADERFONT, 16, "来源明细"))
    self.detail_title:SetHAlign(ANCHOR_LEFT)
    self.detail_title:SetRegionSize(800, 20)
    self.detail_title:SetPosition(0, -160, 0)
    self.detail_title:SetColour(0.96, 0.85, 0.52, 1)

    self.detail_icons_root = self.overview_root:AddChild(Widget("DetailIconsRoot"))

    -- -------------------------------------------------------------------------
    -- Detail Sub-view B: Polished Charts (LoL Graphs with Cards & Interactive Legend)
    -- -------------------------------------------------------------------------
    self.charts_root = self.detail_root:AddChild(Widget("ChartsRoot"))

    -- Category pill bar
    self.cat_buttons = {}
    for i, cat in ipairs(CATEGORIES) do
        local cbtn = create_tab_button(self.charts_root, cat.label, 114, 28, function()
            self.active_category = cat.id
            self.active_metric_id = nil
            self:Refresh()
        end)
        cbtn.txt:SetSize(16)
        cbtn:SetPosition(-356 + (i - 1) * 122, 114, 0)
        self.cat_buttons[cat.id] = cbtn
    end

    -- Sub-metric pill row
    self.submetric_root = self.charts_root:AddChild(Widget("SubMetricRoot"))

    -- Left Top Card: Player Comparison Bar Chart
    local bar_card = self.charts_root:AddChild(Image("images/global.xml", "square.tex"))
    bar_card:SetSize(512, 158)
    bar_card:SetPosition(-158, -12, 0)
    bar_card:SetTint(0.06, 0.05, 0.04, 0.52)

    local bar_hdr = self.charts_root:AddChild(Text(HEADERFONT, 15, "玩家对比排行"))
    bar_hdr:SetHAlign(ANCHOR_LEFT)
    bar_hdr:SetRegionSize(220, 20)
    bar_hdr:SetPosition(-294, 54, 0)
    bar_hdr:SetColour(0.92, 0.82, 0.54, 1)

    self.bar_chart = self.charts_root:AddChild(BarChart(492, 132))
    self.bar_chart:SetPosition(-158, -22, 0)

    -- Left Bottom Card: Interactive Multi-Series Trend Line Chart
    local line_card = self.charts_root:AddChild(Image("images/global.xml", "square.tex"))
    line_card:SetSize(512, 162)
    line_card:SetPosition(-158, -178, 0)
    line_card:SetTint(0.06, 0.05, 0.04, 0.52)

    local line_hdr = self.charts_root:AddChild(Text(HEADERFONT, 15, "时间轴趋势（点击玩家名显隐曲线）"))
    line_hdr:SetHAlign(ANCHOR_LEFT)
    line_hdr:SetRegionSize(340, 20)
    line_hdr:SetPosition(-234, -108, 0)
    line_hdr:SetColour(0.92, 0.82, 0.54, 1)

    self.line_chart = self.charts_root:AddChild(LineChart(492, 140))
    self.line_chart:SetPosition(-158, -186, 0)

    -- Right Card: Source Breakdown Top
    local bd_bg = self.charts_root:AddChild(Image("images/global.xml", "square.tex"))
    bd_bg:SetSize(304, 328)
    bd_bg:SetPosition(262, -95, 0)
    bd_bg:SetTint(0.06, 0.05, 0.04, 0.52)

    self.breakdown_title = self.charts_root:AddChild(Text(HEADERFONT, 18, "来源明细 (Top)"))
    self.breakdown_title:SetPosition(262, 50, 0)
    self.breakdown_title:SetColour(0.95, 0.84, 0.54, 1)

    local bd_div = self.charts_root:AddChild(NativeAssets.CreateDivider(270))
    bd_div:SetPosition(262, 34, 0)

    self.breakdown_txt = self.charts_root:AddChild(Text(BODYTEXTFONT, 15, ""))
    self.breakdown_txt:SetHAlign(ANCHOR_LEFT)
    self.breakdown_txt:SetVAlign(ANCHOR_TOP)
    self.breakdown_txt:SetRegionSize(278, 272)
    self.breakdown_txt:SetPosition(262, -112, 0)
    self.breakdown_txt:SetColour(0.90, 0.88, 0.84, 1)

    -- Empty state text
    self.empty_txt = self:AddChild(Text(HEADERFONT, 24, "尚无 Boss 战记录\n击败 Boss 后将自动生成战报"))
    self.empty_txt:SetColour(0.84, 0.80, 0.70, 0.92)
    self.empty_txt:SetPosition(0, -25, 0)
    self.empty_txt:Hide()

    self:Hide()
end)

function ReviewPanel:Toggle()
    if self:IsVisible() then
        self:Hide()
    else
        self:Show()
        self:Refresh()
    end
end

function ReviewPanel:SelectReport(idx, open_detail)
    local count = #self.store.reports
    if count == 0 then
        self.report_idx = 1
    else
        self.report_idx = math.max(1, math.min(count, idx))
    end
    self.selected_pid = nil
    if open_detail then
        self.page_mode = "detail"
    end
    self:Refresh()
end

function ReviewPanel:BuildSortedPlayers(report)
    local list = {}
    for pid, pinfo in pairs(report.players or {}) do
        local dmg = get_metric_val(report, "damage_total", pid)
        table.insert(list, {
            pid = pid,
            name = (pinfo and pinfo.name) or pid,
            prefab = (pinfo and pinfo.prefab) or "",
            damage = dmg,
            taken = get_metric_val(report, "damage_taken", pid),
            mitigation = get_metric_val(report, "mitigation", pid),
            healing = get_metric_val(report, "healing_done", pid),
            deaths = get_metric_val(report, "deaths", pid),
            armor_loss = get_metric_val(report, "armor_loss", pid),
            consumables = get_metric_val(report, "consumables_used", pid),
        })
    end
    table.sort(list, function(a, b)
        if a.damage ~= b.damage then
            return a.damage > b.damage
        end
        return a.name < b.name
    end)
    return list
end

function ReviewPanel:RefreshHistory(reports)
    self.history_rows_root:KillAllChildren()

    local max_rows = math.min(#reports, 8)
    local row_h = 46
    local top_y = 112

    for i = 1, max_rows do
        local r = reports[i]
        local y = top_y - (i - 1) * row_h

        local row_btn = self.history_rows_root:AddChild(ImageButton("images/global.xml", "square.tex"))
        row_btn:ForceImageSize(830, row_h - 4)
        row_btn:SetPosition(0, y, 0)
        row_btn.scale_on_focus = false
        row_btn.clickoffset = Vector3(0, 0, 0)
        if i % 2 == 1 then
            row_btn:SetImageNormalColour(0.11, 0.10, 0.09, 0.68)
        else
            row_btn:SetImageNormalColour(0.08, 0.07, 0.07, 0.50)
        end
        row_btn:SetImageFocusColour(0.28, 0.23, 0.14, 0.88)
        row_btn:SetOnClick(function()
            self:SelectReport(i, true)
        end)

        -- Boss square icon
        local badge = self.history_rows_root:AddChild(NativeAssets.CreateBossIconBadge(r.boss_prefab, 36))
        badge:SetPosition(-392, y, 0)

        -- Boss name
        local boss_name = NativeAssets.ResolveBossDisplayName(r.boss_prefab, r.boss_name)
        local name_txt = self.history_rows_root:AddChild(Text(HEADERFONT, 19, tostring(boss_name)))
        name_txt:SetHAlign(ANCHOR_LEFT)
        name_txt:SetRegionSize(185, 26)
        name_txt:SetPosition(-274, y, 0)
        name_txt:SetColour(0.96, 0.92, 0.84, 1)

        -- Outcome
        local ostyle = OUTCOME_STYLE[r.outcome] or { label = tostring(r.outcome), color = { 0.9, 0.9, 0.9, 1 } }
        local out_txt = self.history_rows_root:AddChild(Text(HEADERFONT, 17, ostyle.label))
        out_txt:SetPosition(-125, y, 0)
        out_txt:SetColour(ostyle.color[1], ostyle.color[2], ostyle.color[3], 1)

        -- Game day range
        local day_str = format_day_range(r) or "—"
        local day_txt = self.history_rows_root:AddChild(Text(BODYTEXTFONT, 17, day_str))
        day_txt:SetPosition(-10, y, 0)
        day_txt:SetColour(0.92, 0.86, 0.72, 1)

        -- Duration
        local dur_txt = self.history_rows_root:AddChild(Text(BODYTEXTFONT, 17, format_duration(r.duration)))
        dur_txt:SetPosition(115, y, 0)
        dur_txt:SetColour(0.86, 0.84, 0.80, 1)

        -- Team total damage
        local team_dmg = (r.metrics and r.metrics["damage_total"] and r.metrics["damage_total"].grand_total) or 0
        local dmg_txt = self.history_rows_root:AddChild(Text(BODYTEXTFONT, 17, format_num(team_dmg)))
        dmg_txt:SetPosition(235, y, 0)
        dmg_txt:SetColour(0.98, 0.80, 0.68, 1)

        -- Player count
        local pcnt = 0
        for _ in pairs(r.players or {}) do pcnt = pcnt + 1 end
        local p_txt = self.history_rows_root:AddChild(Text(BODYTEXTFONT, 17, tostring(pcnt) .. " 人"))
        p_txt:SetPosition(355, y, 0)
        p_txt:SetColour(0.82, 0.86, 0.90, 1)
    end
end

function ReviewPanel:RefreshOverview(report)
    self.rows_root:KillAllChildren()

    local players = self:BuildSortedPlayers(report)
    if #players == 0 then
        self.detail_title:SetString("本场暂无玩家数据")
        self.detail_icons_root:KillAllChildren()
        return
    end

    local found_selected = false
    for _, p in ipairs(players) do
        if p.pid == self.selected_pid then
            found_selected = true
            break
        end
    end
    if not found_selected then
        self.selected_pid = players[1].pid
    end

    local dmg_metric = report.metrics and report.metrics["damage_total"]
    local max_dmg = math.max(1, players[1].damage)
    local duration = math.max(1, report.duration or 1)
    local max_rows = math.min(#players, 6)
    local row_h = 37
    local top_y = 80

    for i = 1, max_rows do
        local p = players[i]
        local y = top_y - (i - 1) * row_h
        local is_selected = (p.pid == self.selected_pid)
        local pcolor = PLAYER_COLOURS[((i - 1) % #PLAYER_COLOURS) + 1]

        local row_btn = self.rows_root:AddChild(ImageButton("images/global.xml", "square.tex"))
        row_btn:ForceImageSize(830, row_h - 3)
        row_btn:SetPosition(0, y, 0)
        row_btn.scale_on_focus = false
        row_btn.clickoffset = Vector3(0, 0, 0)
        if is_selected then
            row_btn:SetImageNormalColour(0.28, 0.23, 0.14, 0.85)
            row_btn:SetImageFocusColour(0.32, 0.27, 0.17, 0.90)
        elseif i % 2 == 1 then
            row_btn:SetImageNormalColour(0.11, 0.10, 0.09, 0.68)
            row_btn:SetImageFocusColour(0.19, 0.17, 0.13, 0.80)
        else
            row_btn:SetImageNormalColour(0.08, 0.07, 0.07, 0.50)
            row_btn:SetImageFocusColour(0.19, 0.17, 0.13, 0.80)
        end
        row_btn:SetOnClick(function()
            self.selected_pid = p.pid
            self:RefreshOverview(report)
        end)

        local badge = self.rows_root:AddChild(PlayerBadge(p.prefab, pcolor, false, 0))
        badge:SetScale(0.36)
        badge:SetPosition(-394, y, 0)

        local display_name = (i == 1 and p.damage > 0) and ("★ " .. p.name) or p.name
        local name_txt = self.rows_root:AddChild(Text(BODYTEXTFONT, 17, display_name))
        name_txt:SetHAlign(ANCHOR_LEFT)
        name_txt:SetRegionSize(144, 26)
        name_txt:SetPosition(-300, y, 0)
        if i == 1 and p.damage > 0 then
            name_txt:SetColour(1.0, 0.86, 0.36, 1)
        else
            name_txt:SetColour(0.95, 0.93, 0.88, 1)
        end

        local share = (dmg_metric and dmg_metric.shares and dmg_metric.shares[p.pid]) or 0
        local dps = p.damage / duration
        local dmg_str = string.format("%s (%.0f%% · %.1f/s)", format_num(p.damage), share * 100, dps)
        local dmg_txt = self.rows_root:AddChild(Text(BODYTEXTFONT, 15, dmg_str))
        dmg_txt:SetHAlign(ANCHOR_MIDDLE)
        dmg_txt:SetRegionSize(156, 18)
        dmg_txt:SetPosition(-152, y + 6, 0)
        dmg_txt:SetColour(0.98, 0.82, 0.72, 1)

        local bar_w = 132
        local bar_bg = self.rows_root:AddChild(Image("images/global.xml", "square.tex"))
        bar_bg:SetSize(bar_w, 5)
        bar_bg:SetPosition(-152, y - 8, 0)
        bar_bg:SetTint(0.20, 0.18, 0.16, 0.85)

        local ratio = math.max(0.02, math.min(1, p.damage / max_dmg))
        local fill_w = bar_w * ratio
        local bar_fill = self.rows_root:AddChild(Image("images/global.xml", "square.tex"))
        bar_fill:SetSize(fill_w, 5)
        bar_fill:SetPosition(-152 - (bar_w - fill_w) / 2, y - 8, 0)
        bar_fill:SetTint(pcolor[1], pcolor[2], pcolor[3], 0.95)

        local cells = {
            { val = format_num(p.taken),           x = -34, col = { 0.95, 0.56, 0.52, 1 } },
            { val = format_num(p.mitigation),      x = 52,  col = { 0.65, 0.82, 0.98, 1 } },
            { val = format_num(p.healing),         x = 138, col = { 0.52, 0.92, 0.58, 1 } },
            { val = tostring(math.floor(p.deaths)), x = 210, col = p.deaths > 0 and { 0.98, 0.35, 0.32, 1 } or { 0.72, 0.72, 0.72, 0.9 } },
            { val = format_num(p.armor_loss),      x = 282, col = { 0.92, 0.80, 0.52, 1 } },
            { val = tostring(math.floor(p.consumables)), x = 368, col = { 0.86, 0.86, 0.82, 1 } },
        }
        for _, cell in ipairs(cells) do
            local ct = self.rows_root:AddChild(Text(BODYTEXTFONT, 16, cell.val))
            ct:SetPosition(cell.x, y, 0)
            ct:SetColour(cell.col[1], cell.col[2], cell.col[3], cell.col[4])
        end
    end

    -- Selected player 7-metric icon bar at bottom (all 7 metrics including deaths; hover for details)
    local sel_player = players[1]
    for _, p in ipairs(players) do
        if p.pid == self.selected_pid then
            sel_player = p
            break
        end
    end
    self.detail_title:SetString(string.format("【%s】来源明细（悬停图标查看详情）", tostring(sel_player.name)))
    self.detail_icons_root:KillAllChildren()

    local icon_specs = {
        {
            tex = "icon_damage.tex",
            tint = { 1.0, 0.88, 0.72, 1 },
            val = format_num(sel_player.damage),
            hover = "输出伤害构成\n" .. get_top_sources_multiline(report, "damage_total", sel_player.pid, 5),
        },
        {
            tex = "icon_health.tex",
            tint = { 0.98, 0.45, 0.42, 1 },
            val = format_num(sel_player.taken),
            hover = "承受伤害来源\n" .. get_top_sources_multiline(report, "damage_taken", sel_player.pid, 5),
        },
        {
            tex = "icon_armor.tex",
            tint = { 0.68, 0.85, 1.0, 1 },
            val = format_num(sel_player.mitigation),
            hover = "护甲减伤明细\n" .. get_top_sources_multiline(report, "mitigation", sel_player.pid, 5),
        },
        {
            tex = "icon_health.tex",
            tint = { 0.48, 0.94, 0.56, 1 },
            val = format_num(sel_player.healing),
            hover = "治疗/回血来源\n" .. get_top_sources_multiline(report, "healing_done", sel_player.pid, 5),
        },
        {
            atlas = "images/avatars.xml",
            tex = "avatar_ghost_wilson.tex",
            tint = sel_player.deaths > 0 and { 0.98, 0.40, 0.36, 1 } or { 0.78, 0.78, 0.80, 0.9 },
            val = tostring(math.floor(sel_player.deaths)),
            hover = "死亡/濒死记录\n" .. get_top_sources_multiline(report, "deaths", sel_player.pid, 5),
        },
        {
            tex = "icon_uses.tex",
            tint = { 0.94, 0.82, 0.50, 1 },
            val = format_num(sel_player.armor_loss),
            hover = "护甲耐久损耗\n" .. get_top_sources_multiline(report, "armor_loss", sel_player.pid, 5),
        },
        {
            tex = "icon_food.tex",
            tint = { 0.94, 0.90, 0.80, 1 },
            val = tostring(math.floor(sel_player.consumables)),
            hover = "食物/药品消耗\n" .. get_top_sources_multiline(report, "consumables_used", sel_player.pid, 5),
        },
    }

    local start_x = -354
    local step_x = 118
    for idx, spec in ipairs(icon_specs) do
        local cx = start_x + (idx - 1) * step_x
        local cy = -200

        local chip = self.detail_icons_root:AddChild(ImageButton("images/global.xml", "square.tex"))
        chip:ForceImageSize(110, 40)
        chip:SetPosition(cx, cy, 0)
        chip.scale_on_focus = false
        chip.clickoffset = Vector3(0, 0, 0)
        chip:SetImageNormalColour(0.14, 0.12, 0.10, 0.70)
        chip:SetImageFocusColour(0.26, 0.22, 0.15, 0.92)
        chip:SetHoverText(spec.hover, { offset_y = 48 })

        local ic
        if spec.atlas then
            ic = chip:AddChild(Image(spec.atlas, spec.tex))
            ic:ScaleToSize(26, 26)
            ic:SetTint(spec.tint[1], spec.tint[2], spec.tint[3], spec.tint[4] or 1)
        else
            ic = chip:AddChild(NativeAssets.CreateStatIcon(spec.tex, 26, spec.tint))
        end
        ic:SetPosition(-30, 0, 0)
        ic:SetClickable(false)

        local vt = chip:AddChild(Text(HEADERFONT, 19, spec.val))
        vt:SetHAlign(ANCHOR_LEFT)
        vt:SetRegionSize(60, 26)
        vt:SetPosition(16, 0, 0)
        vt:SetColour(spec.tint[1], spec.tint[2], spec.tint[3], 1)
    end
end

function ReviewPanel:RefreshCharts(report)
    for cat_id, cbtn in pairs(self.cat_buttons) do
        cbtn:SetActive(cat_id == self.active_category)
    end

    local matching_defs = {}
    for _, def in pairs(report.metric_defs or {}) do
        local is_custom_tab = (self.active_category == "custom" and def.is_custom)
        local is_cat_match = (def.category == self.active_category and not def.is_custom)
        if is_custom_tab or is_cat_match then
            table.insert(matching_defs, def)
        end
    end
    table.sort(matching_defs, function(a, b)
        if (a.order or 100) ~= (b.order or 100) then
            return (a.order or 100) < (b.order or 100)
        end
        return a.id < b.id
    end)

    self.submetric_root:KillAllChildren()
    if #matching_defs == 0 then
        self.bar_chart:SetData({})
        self.line_chart:SetData({}, report.duration)
        self.breakdown_txt:SetString("本场战斗无该分类数据")
        return
    end

    local selected_def = matching_defs[1]
    for _, d in ipairs(matching_defs) do
        if d.id == self.active_metric_id then
            selected_def = d
            break
        end
    end
    self.active_metric_id = selected_def.id

    for i, d in ipairs(matching_defs) do
        local sub_btn = self.submetric_root:AddChild(ImageButton("images/global.xml", "square.tex"))
        sub_btn:ForceImageSize(118, 24)
        sub_btn:SetPosition(-354 + (i - 1) * 126, 82, 0)
        sub_btn.scale_on_focus = false
        sub_btn.clickoffset = Vector3(0, 0, 0)
        local is_sel = (d.id == selected_def.id)
        if is_sel then
            sub_btn:SetImageNormalColour(0.22, 0.34, 0.44, 0.90)
            sub_btn:SetImageFocusColour(0.28, 0.42, 0.54, 0.95)
        else
            sub_btn:SetImageNormalColour(0.11, 0.10, 0.09, 0.60)
            sub_btn:SetImageFocusColour(0.20, 0.19, 0.16, 0.80)
        end
        sub_btn:SetOnClick(function()
            self.active_metric_id = d.id
            self:Refresh()
        end)

        local st = sub_btn:AddChild(Text(BODYTEXTFONT, 15, d.name))
        if is_sel then
            st:SetColour(0.76, 0.94, 1.0, 1)
        else
            st:SetColour(0.76, 0.74, 0.70, 0.9)
        end
    end

    local mdata = report.metrics and report.metrics[selected_def.id]
    if not mdata then
        self.bar_chart:SetData({})
        self.line_chart:SetData({}, report.duration)
        self.breakdown_txt:SetString("暂无明细")
        return
    end

    local bar_items = {}
    for pid, val in pairs(mdata.totals or {}) do
        local pinfo = report.players and report.players[pid]
        local pname = (pinfo and pinfo.name) or pid
        local rate_txt = nil
        if selected_def.id == "damage_total" and mdata.rates and mdata.rates[pid] then
            rate_txt = string.format("%.1f/s", mdata.rates[pid])
        end
        table.insert(bar_items, {
            pid = pid,
            label = pname,
            value = val,
            share = mdata.shares and mdata.shares[pid],
            rate_text = rate_txt,
        })
    end
    table.sort(bar_items, function(a, b) return a.value > b.value end)
    self.bar_chart:SetData(bar_items)

    local series_list = {}
    if mdata.series then
        for idx, item in ipairs(bar_items) do
            local arr = mdata.series[item.pid]
            if arr then
                table.insert(series_list, {
                    name = item.label,
                    values = arr,
                    color = PLAYER_COLOURS[((idx - 1) % #PLAYER_COLOURS) + 1],
                })
            end
        end
    end
    self.line_chart:SetData(series_list, report.duration)

    local lines = {}
    for _, item in ipairs(bar_items) do
        local src_map = mdata.sources and mdata.sources[item.pid]
        if src_map and next(src_map) ~= nil then
            table.insert(lines, string.format("【%s】", item.label))
            local src_list = {}
            for sname, sval in pairs(src_map) do
                table.insert(src_list, { name = sname, val = sval })
            end
            table.sort(src_list, function(a, b) return a.val > b.val end)
            for j = 1, math.min(#src_list, 5) do
                table.insert(lines, string.format("  • %s: %.0f", src_list[j].name, src_list[j].val))
            end
        end
    end
    self.breakdown_txt:SetString(#lines > 0 and table.concat(lines, "\n") or "无来源明细")
end

function ReviewPanel:Refresh()
    local reports = self.store.reports
    local count = #reports
    if count == 0 then
        self.boss_badge:Hide()
        self.outcome_txt:SetString("")
        self.boss_title_txt:SetPosition(-390, 224, 0)
        self.boss_title_txt:SetString("BossMeter 战报记录")
        self.meta_txt:SetPosition(-390, 199, 0)
        self.meta_txt:SetString("暂无历史记录")
        self.list_btn:Hide()
        self.prev_btn:Hide()
        self.page_txt:Hide()
        self.next_btn:Hide()
        self.history_root:Hide()
        self.detail_root:Hide()
        self.empty_txt:Show()
        return
    end

    self.empty_txt:Hide()

    if self.page_mode == "history" then
        self.boss_badge:Hide()
        self.outcome_txt:SetString("")
        self.boss_title_txt:SetPosition(-230, 224, 0)
        self.boss_title_txt:SetString("BossMeter 战报历史列表")
        self.meta_txt:SetPosition(-160, 199, 0)
        self.meta_txt:SetString(string.format("共保留最近 %d 场记录 · 点击任意场次查看详细战报", count))
        self.list_btn:Hide()
        self.prev_btn:Hide()
        self.page_txt:Hide()
        self.next_btn:Hide()
        self.detail_root:Hide()
        self.history_root:Show()
        self:RefreshHistory(reports)
        return
    end

    -- Detail mode
    self.history_root:Hide()
    self.detail_root:Show()
    self.boss_badge:Show()
    self.list_btn:Show()
    self.prev_btn:Show()
    self.page_txt:Show()
    self.next_btn:Show()

    if self.report_idx > count then self.report_idx = count end
    local report = reports[self.report_idx]

    local boss_display = NativeAssets.ResolveBossDisplayName(report.boss_prefab, report.boss_name)
    self.boss_badge:SetBoss(report.boss_prefab)

    local ostyle = OUTCOME_STYLE[report.outcome] or { label = tostring(report.outcome), color = { 0.9, 0.9, 0.9, 1 } }
    self.outcome_txt:SetString("[" .. ostyle.label .. "]")
    self.outcome_txt:SetColour(ostyle.color[1], ostyle.color[2], ostyle.color[3], ostyle.color[4])
    self.boss_title_txt:SetPosition(-116, 224, 0)
    self.boss_title_txt:SetString(tostring(boss_display))

    local team_dmg = (report.metrics and report.metrics["damage_total"] and report.metrics["damage_total"].grand_total) or 0
    local dur = math.max(1, report.duration or 1)
    local player_cnt = 0
    for _ in pairs(report.players or {}) do player_cnt = player_cnt + 1 end
    local day_str = format_day_range(report)
    local meta_prefix = day_str and (day_str .. "   ·   ") or ""
    self.meta_txt:SetPosition(-106, 199, 0)
    self.meta_txt:SetString(string.format("%s耗时 %s   ·   团队总伤 %s   ·   团队 DPS %.1f/s   ·   %d 人",
        meta_prefix, format_duration(report.duration), format_num(team_dmg), team_dmg / dur, player_cnt))
    self.page_txt:SetString(string.format("%d / %d", self.report_idx, count))

    if self.view_mode == "overview" then
        self.overview_tab:SetActive(true)
        self.charts_tab:SetActive(false)
        self.overview_root:Show()
        self.charts_root:Hide()
        self.view_hint_txt:Show()
        self:RefreshOverview(report)
    else
        self.overview_tab:SetActive(false)
        self.charts_tab:SetActive(true)
        self.overview_root:Hide()
        self.charts_root:Show()
        self.view_hint_txt:Hide()
        self:RefreshCharts(report)
    end
end

return ReviewPanel
