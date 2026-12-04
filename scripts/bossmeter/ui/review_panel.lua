-- scripts/bossmeter/ui/review_panel.lua
-- DST native scoreboard-styled BossMeter review panel:
--   * Scrollable History List (game day start/end, outcome, duration, total damage)
--   * Scrollable Scoreboard Overview:
--       - 7 native icon column headers with bidirectional sort arrows (single-column asc/desc)
--       - Direct per-cell hover tooltips showing source breakdown for that player & metric
--       - Highlight award icon badges beside player avatar (hover for award title & detail)
--       - No DPS/QPS displayed (deferred pending active-DPS design)
--   * Polished Charts view (scrollable BarChart, interactive LineChart, scrollable Top breakdown)

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local ImageButton = require "widgets/imagebutton"
local Text = require "widgets/text"
local PlayerBadge = require "widgets/playerbadge"
local ScrollableList = require "widgets/scrollablelist"
local TEMPLATES = require "widgets/redux/templates"

local Awards = require("bossmeter/core/awards")
local HistoryQuery = require("bossmeter/core/history_query")
local Sync = require("bossmeter/net/sync")
local LineChart = require("bossmeter/ui/charts/line_chart")
local NativeAssets = require("bossmeter/ui/native_assets")

local HISTORY_PAGE_SIZE = 7
local HISTORY_LIMIT_PRESETS = { 10, 20, 30, 50, 100, 200 }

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
    { 0.96, 0.56, 0.74, 1 },
    { 0.74, 0.88, 0.42, 1 },
}

-- 6 core metric columns in Overview Scoreboard (icon header + sortable + cell hover details)
local METRIC_COLUMNS = {
    {
        key = "damage",
        metric_id = "damage_total",
        label = "总伤害",
        hover_hdr = "总伤害与占比\n点击切换升序/降序",
        tex = "icon_damage.tex",
        tint = { 1.00, 0.86, 0.68, 1 },
        x = -122,
        w = 140,
        is_damage = true,
    },
    {
        key = "taken",
        metric_id = "damage_taken",
        label = "承受伤害",
        hover_hdr = "承受伤害\n点击切换升序/降序",
        tex = "icon_health.tex",
        tint = { 0.96, 0.50, 0.46, 1 },
        x = -4,
        w = 90,
        hide_tooltip_slot = true,
        tooltip_fallback_tex = "icon_damage.tex",
    },
    {
        key = "mitigation",
        metric_id = "mitigation",
        label = "护甲减伤",
        hover_hdr = "护甲减伤（装备抵消的物理与位面伤害，含格挡与减伤）\n点击切换升序/降序",
        tex = "icon_armor.tex",
        tint = { 0.62, 0.84, 1.00, 1 },
        x = 90,
        w = 90,
    },
    {
        key = "healing",
        metric_id = "healing_done",
        label = "治疗/回血",
        hover_hdr = "治疗/回血\n点击切换升序/降序",
        tex = "icon_health.tex",
        tint = { 0.48, 0.94, 0.56, 1 },
        x = 184,
        w = 90,
    },
    {
        key = "deaths",
        metric_id = "deaths",
        label = "死亡/濒死",
        hover_hdr = "死亡/濒死次数\n点击切换升序/降序",
        atlas = "images/avatars.xml",
        tex = "avatar_ghost_wilson.tex",
        tint = { 0.94, 0.46, 0.44, 1 },
        x = 270,
        w = 74,
        is_int = true,
        hide_tooltip_slot = true,
        tooltip_fallback_tex = "icon_damage.tex",
    },
    {
        key = "consumables",
        metric_id = "consumables_used",
        label = "食物/药品消耗",
        hover_hdr = "食物/药品消耗次数\n点击切换升序/降序",
        tex = "icon_food.tex",
        tint = { 0.94, 0.90, 0.80, 1 },
        x = 354,
        w = 86,
        is_int = true,
    },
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

local function get_top_sources_list(report, metric_id, pid, limit)
    local m = report and report.metrics and report.metrics[metric_id]
    local src_map = m and m.sources and m.sources[pid]
    if not src_map or next(src_map) == nil then
        return {}
    end
    local list = {}
    for sname, sval in pairs(src_map) do
        table.insert(list, { name = sname, val = sval })
    end
    table.sort(list, function(a, b) return a.val > b.val end)
    local out = {}
    for i = 1, math.min(#list, limit or 6) do
        out[i] = list[i]
    end
    return out
end

local function create_icon_image(spec, size)
    if spec.atlas then
        local img = Image(spec.atlas, spec.tex)
        img:ScaleToSize(size, size)
        if spec.tint then
            img:SetTint(spec.tint[1], spec.tint[2], spec.tint[3], spec.tint[4] or 1)
        end
        return img
    end
    return NativeAssets.CreateStatIcon(spec.tex, size, spec.tint)
end

--- Create a crisp resolution-independent X cross icon (avoids missing Unicode glyph "?" in DST fonts).
local function create_cross_icon(size, thickness, tint)
    local root = Widget("CrossIcon")
    local s = size or 16
    local th = thickness or 3
    local col = tint or { 0.14, 0.10, 0.06, 0.95 }

    local bar1 = root:AddChild(Image("images/global.xml", "square.tex"))
    bar1:SetSize(s, th)
    bar1:SetRotation(45)
    bar1:SetTint(col[1], col[2], col[3], col[4] or 1)
    bar1:SetClickable(false)

    local bar2 = root:AddChild(Image("images/global.xml", "square.tex"))
    bar2:SetSize(s, th)
    bar2:SetRotation(-45)
    bar2:SetTint(col[1], col[2], col[3], col[4] or 1)
    bar2:SetClickable(false)

    root:SetClickable(false)
    return root
end

--- Create a crisp vector filter funnel icon (3 tapered bars) for filterable table column headers.
local function create_filter_funnel_icon(tint)
    local root = Widget("FilterFunnelIcon")
    local col = tint or { 0.86, 0.78, 0.56, 0.85 }
    local bars = {
        { w = 11, y = 4 },
        { w = 7,  y = 0 },
        { w = 3,  y = -4 },
    }
    root.bars = {}
    for _, spec in ipairs(bars) do
        local b = root:AddChild(Image("images/global.xml", "square.tex"))
        b:SetSize(spec.w, 2)
        b:SetPosition(0, spec.y, 0)
        b:SetTint(col[1], col[2], col[3], col[4] or 1)
        b:SetClickable(false)
        table.insert(root.bars, b)
    end
    function root:SetFunnelTint(r, g, b, a)
        for _, bar in ipairs(self.bars) do
            bar:SetTint(r, g, b, a or 1)
        end
    end
    root:SetClickable(false)
    return root
end

--- UTF-8 safe character truncation (prevents slicing multi-byte Chinese characters in half).
local function truncate_utf8(str, max_chars)
    if type(str) ~= "string" then
        return ""
    end
    local count = 0
    local i = 1
    local len = #str
    while i <= len do
        local b = string.byte(str, i)
        local char_len = (b >= 0xF0 and 4) or (b >= 0xE0 and 3) or (b >= 0xC0 and 2) or 1
        count = count + 1
        if count > max_chars then
            return str:sub(1, i - 1) .. ".."
        end
        i = i + char_len
    end
    return str
end

--- Safely configure hover scale on any ForceImageSize'd ImageButton / StandardButton.
-- Never calls SetNormalScale/SetFocusScale (which overwrite image scale to raw 1.0x and blow up textures).
local function configure_sized_button(btn, w, h, focus_mult)
    local fm = focus_mult or 1.06
    btn.ignore_standard_scaling = true
    btn.scale_on_focus = false
    btn.normal_scale = { 1.0, 1.0, 1.0 }
    btn.focus_scale = { fm, fm, 1.0 }
    btn:ForceImageSize(w, h)
end

--- Create a filterable table column header button with centered label + filter funnel icon.
local function create_filter_header(parent, label, x, y, w, hover_hint, onclick)
    local btn = parent:AddChild(ImageButton("images/global.xml", "square.tex"))
    configure_sized_button(btn, w, 26, 1.0)
    btn:SetPosition(x, y, 0)
    btn.clickoffset = Vector3(0, -1, 0)
    btn:SetHoverText(hover_hint, { offset_y = 28 })
    btn:SetOnClick(onclick)

    local txt = btn:AddChild(Text(HEADERFONT, 16, label))
    txt:SetPosition(-8, 0, 0)
    txt:SetClickable(false)
    btn.label_txt = txt

    local funnel = btn:AddChild(create_filter_funnel_icon())
    funnel:SetPosition(math.min(w / 2 - 14, 34), 0, 0)
    btn.funnel = funnel
    btn.base_label = label
    btn.header_w = w

    function btn:SetFilterState(active_label)
        if active_label and active_label ~= "" then
            local max_c = (self.header_w >= 180) and 8 or 5
            local disp = truncate_utf8(tostring(active_label), max_c)
            self.label_txt:SetString(disp)
            self.label_txt:SetColour(1.00, 0.88, 0.36, 1)
            self.funnel:SetFunnelTint(1.00, 0.86, 0.30, 1)
            self:SetImageNormalColour(0.32, 0.24, 0.12, 0.85)
            self:SetImageFocusColour(0.42, 0.32, 0.16, 0.95)
        else
            self.label_txt:SetString(self.base_label)
            self.label_txt:SetColour(0.92, 0.82, 0.56, 1)
            self.funnel:SetFunnelTint(0.84, 0.78, 0.62, 0.78)
            self:SetImageNormalColour(0.16, 0.14, 0.11, 0.01)
            self:SetImageFocusColour(0.28, 0.23, 0.15, 0.82)
        end
        local tw = 0
        if self.label_txt.GetRegionSize then
            tw = self.label_txt:GetRegionSize() or 0
        end
        local fx = math.min(self.header_w / 2 - 12, math.max(18, tw / 2 + 4))
        self.funnel:SetPosition(fx, 0, 0)
    end

    btn:SetFilterState(nil)
    return btn
end

--- Create a native DST gold-parchment button for pagination & filter reset (首页 / 末页 / 重置筛选).
-- Matches close/list StandardButton styling with clear contrast, hover glow/scale, and hover tooltip.
local function create_page_pill(parent, label, w, h, hover_text, onclick)
    -- Pass empty text to StandardButton so SetHoverText uses the non-blocking OnGainFocus path
    -- instead of spawning a click-intercepting child overlay over btn.text.
    local btn = parent:AddChild(TEMPLATES.StandardButton(onclick, "", { w, h }))
    configure_sized_button(btn, w, h, 1.06)
    if hover_text and hover_text ~= "" then
        btn:SetHoverText(hover_text, { offset_y = 28 })
    end

    local txt = btn:AddChild(Text(HEADERFONT, 15, label))
    txt:SetColour(0.14, 0.10, 0.06, 1)
    txt:SetClickable(false)
    btn.label_txt = txt

    function btn:SetPageEnabled(enabled)
        if enabled then
            self:Enable()
            self.label_txt:SetColour(0.14, 0.10, 0.06, 1)
        else
            self:Disable()
            -- Light muted ivory on dark disabled parchment so label stays crisp & readable
            self.label_txt:SetColour(0.76, 0.73, 0.67, 0.90)
        end
    end

    return btn
end

--- Intercept mouse wheel zoom controls while focused on a scrollable list inside HUD.
local function attach_wheel_scroll(scroll_list)
    if not scroll_list then
        return
    end
    local orig_oncontrol = scroll_list.OnControl
    scroll_list.OnControl = function(self, control, down, force)
        if down and ((self.focus and self.scroll_bar and self.scroll_bar:IsVisible()) or force) then
            if control == CONTROL_ZOOM_IN then
                self:Scroll(-1, true)
                return true
            elseif control == CONTROL_ZOOM_OUT then
                self:Scroll(1, true)
                return true
            end
        end
        return orig_oncontrol(self, control, down, force)
    end
end

--- Create a 100% DST-native tab button using official images/global_redux.xml carny plaques
-- (same carved silhouette & 4-corner ornaments as official DST PauseScreen / StandardButton):
--   * Unselected Normal : dark carved plaque (_disabled.tex) + UICOLOURS.GOLD_CLICKABLE text
--   * Unselected Hover  : warm lit bronze plaque (_normal.tex) + 1.05x hover scale + WHITE text + mouseover sound
--   * Pressed Down      : pressed plaque (_down.tex) + (0, -2, 0) click offset + click_move sound
--   * Selected (Active) : luminous cream-gold plaque (_hover.tex) + crisp BLACK ink text (identical to native DST)
-- opts: { icon_spec = table|nil, font_size = number|nil }
local function create_tab_button(parent, label, w, h, onclick, opts)
    local icon_spec = opts and opts.icon_spec
    local font_size = (opts and opts.font_size) or 17
    local ratio = w / math.max(1, h)
    local prefix = (ratio > 4) and "button_carny_xlong" or "button_carny_long"

    local btn = parent:AddChild(ImageButton(
        "images/global_redux.xml",
        prefix .. "_disabled.tex", -- normal (unselected)
        prefix .. "_normal.tex",   -- focus (unselected hover)
        prefix .. "_disabled.tex", -- disabled
        prefix .. "_down.tex",     -- down (mouse press)
        prefix .. "_hover.tex"     -- selected (active cream-gold plate with 4 glowing corner brackets)
    ))
    configure_sized_button(btn, w, h, 1.05)
    btn.clickoffset = Vector3(0, -2, 0)
    btn:SetImageNormalColour(0.92, 0.88, 0.80, 0.92)
    btn:SetImageFocusColour(0.70, 0.60, 0.44, 0.98)
    btn:SetImageSelectedColour(1.0, 1.0, 1.0, 1.0)
    btn:SetImageDisabledColour(0.85, 0.82, 0.78, 0.85)

    local col_normal = (UICOLOURS and UICOLOURS.GOLD_CLICKABLE) or { 215 / 255, 210 / 255, 157 / 255, 1 }
    local col_focus = (UICOLOURS and UICOLOURS.WHITE) or { 1, 1, 1, 1 }
    local col_selected = (UICOLOURS and UICOLOURS.BLACK) or { 0, 0, 0, 1 }
    local col_disabled = (UICOLOURS and UICOLOURS.GOLD_UNIMPORTANT) or { 213 / 255, 213 / 255, 203 / 255, 1 }

    btn:SetFont(HEADERFONT)
    btn:SetDisabledFont(HEADERFONT)
    btn:SetTextSize(font_size)
    btn:SetTextColour(col_normal)
    btn:SetTextFocusColour(col_focus)
    btn:SetTextSelectedColour(col_selected)
    btn:SetTextDisabledColour(col_disabled)
    btn:SetText(label)
    btn.text:SetClickable(false)

    if icon_spec then
        -- Scrapbook icon_*.tex & avatar_ghost_wilson.tex already include crisp dark circular borders;
        -- render directly at original vibrant tint without stacking extra circle backings.
        local ic = btn:AddChild(create_icon_image(icon_spec, 19))
        ic:SetPosition(-w / 2 + 22, 0, 0)
        ic:SetClickable(false)
        btn.icon = ic

        btn.text:SetHAlign(ANCHOR_LEFT)
        btn.text:SetRegionSize(w - 44, h - 4)
        btn.text:SetPosition(14, 0, 0)
    else
        btn.text:SetHAlign(ANCHOR_MIDDLE)
        btn.text:SetRegionSize(w - 18, h - 4)
        btn.text:SetPosition(0, 0, 0)
    end

    -- ImageButton:OnSelect() swaps texture without calling ScaleToSize; re-apply exact w x h every time
    -- so _hover.tex never stretches or shifts size relative to _normal/_disabled.
    btn:SetOnSelect(function()
        btn.image:ScaleToSize(w, h)
    end)
    btn:SetOnClick(onclick)

    function btn:SetActive(active)
        if active then
            if not self:IsSelected() then
                self:Select()
            else
                self.image:ScaleToSize(w, h)
            end
        else
            if self:IsSelected() then
                self:Unselect()
            else
                self:_RefreshImageState()
            end
        end
    end

    btn:SetActive(false)
    return btn
end

--- Create a sortable icon column header with classic bidirectional up/down arrows.
local function create_sort_header(parent, col, onclick)
    local btn = parent:AddChild(ImageButton("images/global.xml", "square.tex"))
    configure_sized_button(btn, col.w - 4, 30, 1.0)
    btn:SetPosition(col.x, 0, 0)
    btn.clickoffset = Vector3(0, -1, 0)
    btn:SetHoverText(col.hover_hdr, { offset_y = 32 })
    btn:SetOnClick(onclick)

    local ic = btn:AddChild(create_icon_image(col, 22))
    ic:SetPosition(-8, 0, 0)
    ic:SetClickable(false)

    -- Classic bidirectional arrows (native DST gold scrollbar triangle textures)
    local arrow_up = btn:AddChild(Image("images/global_redux.xml", "scrollbar_arrow_up.tex"))
    arrow_up:ScaleToSize(10, 8)
    arrow_up:SetPosition(12, 5, 0)
    arrow_up:SetClickable(false)

    local arrow_down = btn:AddChild(Image("images/global_redux.xml", "scrollbar_arrow_down.tex"))
    arrow_down:ScaleToSize(10, 8)
    arrow_down:SetPosition(12, -5, 0)
    arrow_down:SetClickable(false)

    function btn:SetSortState(is_active, is_desc)
        if is_active then
            self:SetImageNormalColour(0.32, 0.25, 0.13, 0.85)
            self:SetImageFocusColour(0.40, 0.31, 0.16, 0.92)
            if is_desc then
                arrow_up:SetTint(0.45, 0.43, 0.40, 0.40)
                arrow_down:SetTint(1.00, 0.86, 0.30, 1.00)
            else
                arrow_up:SetTint(1.00, 0.86, 0.30, 1.00)
                arrow_down:SetTint(0.45, 0.43, 0.40, 0.40)
            end
        else
            self:SetImageNormalColour(0.16, 0.14, 0.11, 0.60)
            self:SetImageFocusColour(0.26, 0.22, 0.16, 0.82)
            arrow_up:SetTint(0.62, 0.60, 0.56, 0.62)
            arrow_down:SetTint(0.62, 0.60, 0.56, 0.62)
        end
    end

    btn:SetSortState(false, true)
    return btn
end

local ReviewPanel = Class(Widget, function(self, store)
    Widget._ctor(self, "BossMeterReviewPanel")
    self.store = store
    self.report_idx = 1
    self.page_mode = "history"   -- "history" | "detail"
    self.history_filters = { boss = nil, outcome = nil, day = nil, player = nil }
    self.active_filter_col = nil -- currently opened header filter dropdown key
    self.history_page = 1        -- 1-based current page on history list
    self.history_total_pages = 1
    self.view_mode = "overview"  -- "overview" | "charts"
    self.sort_key = "damage"     -- active sortable column key
    self.sort_desc = true        -- true = descending, false = ascending
    self.active_metric_id = "damage_total"

    -- Official DST Scrapbook clean gold rectangular window frame + translucent interior
    self.bg = self:AddChild(TEMPLATES.RectangleWindow(868, 526))
    self.bg:SetPosition(0, -8, 0)
    self.bg:SetBackgroundTint(0.10, 0.08, 0.06, 0.74)

    -- =========================================================================
    -- Compact Top Header Bar (leaves generous vertical space for content below)
    -- =========================================================================
    local banner_y = 222

    self.boss_badge = self:AddChild(NativeAssets.CreateBossIconBadge(nil, 40))
    self.boss_badge:SetPosition(-394, banner_y, 0)

    self.outcome_txt = self:AddChild(Text(HEADERFONT, 19, ""))
    self.outcome_txt:SetHAlign(ANCHOR_LEFT)
    self.outcome_txt:SetRegionSize(74, 24)
    self.outcome_txt:SetPosition(-328, banner_y + 9, 0)

    self.boss_title_txt = self:AddChild(Text(HEADERFONT, 22, "BossMeter 战报记录"))
    self.boss_title_txt:SetHAlign(ANCHOR_MIDDLE)
    self.boss_title_txt:SetRegionSize(500, 28)
    self.boss_title_txt:SetPosition(0, banner_y + 9, 0)
    self.boss_title_txt:SetColour(0.98, 0.94, 0.84, 1)

    self.meta_txt = self:AddChild(Text(BODYTEXTFONT, 14, ""))
    self.meta_txt:SetHAlign(ANCHOR_MIDDLE)
    self.meta_txt:SetRegionSize(620, 20)
    self.meta_txt:SetPosition(0, banner_y - 12, 0)
    self.meta_txt:SetColour(0.80, 0.78, 0.72, 0.95)

    -- Icon-only navigation buttons (Detail view keeps Back-to-List + Close X)
    self.list_btn = self:AddChild(TEMPLATES.StandardButton(function()
        self.page_mode = "history"
        self:Refresh()
    end, "", { 32, 32 }))
    configure_sized_button(self.list_btn, 32, 32, 1.06)
    self.list_btn:SetPosition(354, banner_y, 0)
    self.list_btn:SetHoverText("返回战报列表", { offset_y = -30 })
    local list_ic = self.list_btn:AddChild(Image("images/scrapbook.xml", "sort1.tex"))
    list_ic:ScaleToSize(19, 19)
    list_ic:SetClickable(false)

    self.close_btn = self:AddChild(TEMPLATES.StandardButton(function()
        self:Hide()
    end, "", { 32, 32 }))
    configure_sized_button(self.close_btn, 32, 32, 1.06)
    self.close_btn:SetPosition(396, banner_y, 0)
    self.close_btn:SetHoverText("关闭面板", { offset_y = -30 })
    self.close_btn:AddChild(create_cross_icon(15, 2.8, { 0.14, 0.10, 0.06, 0.95 }))

    self.banner_div = self:AddChild(NativeAssets.CreateDivider(835))
    self.banner_div:SetPosition(0, 194, 0)

    -- =========================================================================
    -- Page 1: History List View (8 Columns + 4 Header Filters + Pagination)
    -- =========================================================================
    self.history_root = self:AddChild(Widget("HistoryRoot"))

    local h_hdr_y = 164
    local h_hdr_bg = self.history_root:AddChild(Image("images/global.xml", "square.tex"))
    h_hdr_bg:SetSize(820, 28)
    h_hdr_bg:SetPosition(0, h_hdr_y, 0)
    h_hdr_bg:SetTint(0.16, 0.14, 0.11, 0.85)
    h_hdr_bg:SetClickable(false)

    -- Filterable column headers (Boss, 结果, 游戏天数, 参战人数)
    self.h_filter_headers = {}
    self.h_filter_headers.boss = create_filter_header(
        self.history_root, "Boss", -324, h_hdr_y, 170, "点击按 Boss 筛选",
        function() self:ToggleFilterDropdown("boss", -310) end
    )
    self.h_filter_headers.outcome = create_filter_header(
        self.history_root, "结果", -202, h_hdr_y, 70, "点击按战斗结果筛选",
        function() self:ToggleFilterDropdown("outcome", -202) end
    )
    self.h_filter_headers.day = create_filter_header(
        self.history_root, "游戏天数", -114, h_hdr_y, 102, "点击按游戏天数筛选",
        function() self:ToggleFilterDropdown("day", -114) end
    )
    self.h_filter_headers.player = create_filter_header(
        self.history_root, "参战人数", 348, h_hdr_y, 122, "点击按参战玩家筛选",
        function() self:ToggleFilterDropdown("player", 316) end
    )

    -- Static numeric/duration column headers (耗时, 团队总伤, 团队承伤, 团队治疗)
    local static_h_cols = {
        { label = "耗时",     x = -26, w = 72 },
        { label = "团队总伤", x = 56,  w = 90 },
        { label = "团队承伤", x = 148, w = 90 },
        { label = "团队治疗", x = 240, w = 90 },
    }
    for _, col in ipairs(static_h_cols) do
        local t = self.history_root:AddChild(Text(HEADERFONT, 15, col.label))
        t:SetHAlign(ANCHOR_MIDDLE)
        t:SetRegionSize(col.w, 22)
        t:SetPosition(col.x, h_hdr_y, 0)
        t:SetColour(0.92, 0.82, 0.56, 1)
        t:SetClickable(false)
    end

    self.history_rows_root = self.history_root:AddChild(Widget("HistoryRows"))

    -- Bottom Pagination Bar for History List
    local pager_y = -226
    self.h_limit_btn = create_page_pill(
        self.history_root,
        string.format("上限: %d 场", (self.store and self.store.limit) or Sync.DEFAULT_HISTORY_LIMIT),
        118,
        28,
        "修改最大保存记录数\n滑动窗口机制：超出上限自动淘汰最早记录",
        function()
            self:ToggleLimitPopover()
        end
    )
    self.h_limit_btn:SetPosition(-350, pager_y, 0)

    self.h_first_btn = create_page_pill(self.history_root, "首页", 62, 28, "跳至第 1 页", function()
        self:SetHistoryPage(1)
    end)
    self.h_first_btn:SetPosition(-130, pager_y, 0)

    self.h_prev_btn = self.history_root:AddChild(ImageButton("images/global_redux.xml", "arrow2_left.tex", "arrow2_left_over.tex", "arrow_left_disabled.tex", "arrow2_left_down.tex"))
    configure_sized_button(self.h_prev_btn, 20, 24, 1.10)
    self.h_prev_btn:SetPosition(-74, pager_y, 0)
    self.h_prev_btn:SetHoverText("上一页", { offset_y = 28 })
    self.h_prev_btn:SetOnClick(function()
        self:SetHistoryPage(self.history_page - 1)
    end)

    self.h_page_txt = self.history_root:AddChild(Text(HEADERFONT, 16, "第 1 / 1 页"))
    self.h_page_txt:SetPosition(0, pager_y, 0)
    self.h_page_txt:SetColour(0.94, 0.88, 0.72, 1)
    self.h_page_txt:SetClickable(false)

    self.h_next_btn = self.history_root:AddChild(ImageButton("images/global_redux.xml", "arrow2_right.tex", "arrow2_right_over.tex", "arrow_right_disabled.tex", "arrow2_right_down.tex"))
    configure_sized_button(self.h_next_btn, 20, 24, 1.10)
    self.h_next_btn:SetPosition(74, pager_y, 0)
    self.h_next_btn:SetHoverText("下一页", { offset_y = 28 })
    self.h_next_btn:SetOnClick(function()
        self:SetHistoryPage(self.history_page + 1)
    end)

    self.h_last_btn = create_page_pill(self.history_root, "末页", 62, 28, "跳至最后一页", function()
        self:SetHistoryPage(self.history_total_pages)
    end)
    self.h_last_btn:SetPosition(130, pager_y, 0)

    self.h_reset_filter_btn = create_page_pill(self.history_root, "重置筛选", 90, 28, "清除所有表头筛选条件", function()
        self:CloseFilterDropdown()
        self.history_filters = { boss = nil, outcome = nil, day = nil, player = nil }
        self.history_page = 1
        self:Refresh()
    end)
    self.h_reset_filter_btn:SetPosition(352, pager_y, 0)
    self.h_reset_filter_btn:Hide()

    -- =========================================================================
    -- Page 2: Detail View (Centered Primary Tabs + Overview + Timeline Charts)
    -- =========================================================================
    self.detail_root = self:AddChild(Widget("DetailRoot"))

    local mode_y = 169
    self.overview_tab = create_tab_button(self.detail_root, "战绩总览", 164, 34, function()
        self.view_mode = "overview"
        self:Refresh()
    end, { font_size = 18 })
    self.overview_tab:SetPosition(-92, mode_y, 0)

    self.charts_tab = create_tab_button(self.detail_root, "时间线", 164, 34, function()
        self.view_mode = "charts"
        self:Refresh()
    end, { font_size = 18 })
    self.charts_tab:SetPosition(92, mode_y, 0)

    local tab_div = self.detail_root:AddChild(NativeAssets.CreateDivider(420, { 0.72, 0.62, 0.40, 0.35 }))
    tab_div:SetPosition(0, 150, 0)
    tab_div:SetClickable(false)

    -- -------------------------------------------------------------------------
    -- Detail Sub-view A: Scrollable Overview Scoreboard (Strictly bounded inside frame)
    -- -------------------------------------------------------------------------
    self.overview_root = self.detail_root:AddChild(Widget("OverviewRoot"))

    local hdr_y = 130
    local hdr_container = self.overview_root:AddChild(Widget("OverviewHeader"))
    hdr_container:SetPosition(-10, hdr_y, 0)

    local hdr_bg = hdr_container:AddChild(Image("images/global.xml", "square.tex"))
    hdr_bg:SetSize(806, 30)
    hdr_bg:SetTint(0.16, 0.14, 0.11, 0.88)
    hdr_bg:SetClickable(false)

    local player_hdr = hdr_container:AddChild(Text(HEADERFONT, 16, "玩家 / 称号"))
    player_hdr:SetHAlign(ANCHOR_LEFT)
    player_hdr:SetRegionSize(185, 24)
    player_hdr:SetPosition(-298, 0, 0)
    player_hdr:SetColour(0.92, 0.82, 0.56, 1)
    player_hdr:SetClickable(false)

    self.sort_headers = {}
    for _, col in ipairs(METRIC_COLUMNS) do
        local sbtn = create_sort_header(hdr_container, col, function()
            if self.sort_key == col.key then
                self.sort_desc = not self.sort_desc
            else
                self.sort_key = col.key
                self.sort_desc = true
            end
            self:Refresh()
        end)
        self.sort_headers[col.key] = sbtn
    end

    self.rows_root = self.overview_root:AddChild(Widget("ScoreboardRows"))

    self.view_hint_txt = self.overview_root:AddChild(Text(BODYTEXTFONT, 14, "点击表头图标排序 · 悬停单元格或称号查看明细 · 方向键 ← / → 切换页签"))
    self.view_hint_txt:SetHAlign(ANCHOR_MIDDLE)
    self.view_hint_txt:SetRegionSize(600, 20)
    self.view_hint_txt:SetPosition(0, -246, 0)
    self.view_hint_txt:SetColour(0.74, 0.72, 0.66, 0.88)
    self.view_hint_txt:SetClickable(false)

    -- -------------------------------------------------------------------------
    -- Detail Sub-view B: Timeline Charts (Left 7 Vertical Metric Tabs + Full Interactive LineChart)
    -- -------------------------------------------------------------------------
    self.charts_root = self.detail_root:AddChild(Widget("ChartsRoot"))

    self.metric_tabs_root = self.charts_root:AddChild(Widget("MetricVerticalTabs"))

    local line_card = self.charts_root:AddChild(Image("images/global.xml", "square.tex"))
    line_card:SetSize(666, 384)
    line_card:SetPosition(78, -54, 0)
    line_card:SetTint(0.06, 0.05, 0.04, 0.56)
    line_card:SetClickable(false)

    self.chart_title_txt = self.charts_root:AddChild(Text(HEADERFONT, 16, "时间轴趋势"))
    self.chart_title_txt:SetHAlign(ANCHOR_LEFT)
    self.chart_title_txt:SetRegionSize(630, 22)
    self.chart_title_txt:SetPosition(78, 120, 0)
    self.chart_title_txt:SetColour(0.95, 0.85, 0.52, 1)
    self.chart_title_txt:SetClickable(false)

    self.line_chart = self.charts_root:AddChild(LineChart(648, 336))
    self.line_chart:SetPosition(78, -66, 0)

    -- Empty state text
    self.empty_txt = self:AddChild(Text(HEADERFONT, 24, "尚无 Boss 战记录\n击败 Boss 后将自动生成战报"))
    self.empty_txt:SetColour(0.84, 0.80, 0.70, 0.92)
    self.empty_txt:SetPosition(0, -25, 0)
    self.empty_txt:Hide()

    -- Top-layer dropdown overlay for History header column filters
    self.filter_dropdown = self:AddChild(Widget("HistoryFilterDropdown"))
    self.filter_dropdown:Hide()

    -- Top-layer rich icon tooltip card for Overview per-cell hover breakdown (weapons/armors/foods with game logos)
    self.rich_tooltip = self:AddChild(Widget("RichCellTooltip"))
    self.rich_tooltip:SetClickable(false)
    self.rich_tooltip:Hide()

    self:Hide()
end)

function ReviewPanel:CloseFilterDropdown()
    self.active_filter_col = nil
    if self.filter_dropdown then
        self.filter_dropdown:Hide()
        self.filter_dropdown:KillAllChildren()
    end
end

function ReviewPanel:HasActiveHistoryFilters()
    local f = self.history_filters
    return f and ((f.boss ~= nil and f.boss ~= "")
        or (f.outcome ~= nil and f.outcome ~= "")
        or (f.day ~= nil)
        or (f.player ~= nil and f.player ~= ""))
end

function ReviewPanel:ToggleFilterDropdown(col_key, anchor_x)
    if self.active_filter_col == col_key then
        self:CloseFilterDropdown()
        return
    end
    self:CloseFilterDropdown()

    local reports = self.store.reports or {}
    if #reports == 0 then
        return
    end

    self.active_filter_col = col_key
    local opts_bundle = HistoryQuery.GetFilterOptions(reports, NativeAssets.ResolveBossDisplayName)
    local all_label = (col_key == "boss" and "全部 Boss")
        or (col_key == "outcome" and "全部结果")
        or (col_key == "day" and "全部天数")
        or "全部玩家"
    local raw_list = (col_key == "boss" and opts_bundle.bosses)
        or (col_key == "outcome" and opts_bundle.outcomes)
        or (col_key == "day" and opts_bundle.days)
        or opts_bundle.players

    local entries = {
        { value = nil, label = all_label, count = #reports, is_all = true },
    }
    for _, opt in ipairs(raw_list or {}) do
        table.insert(entries, opt)
    end

    -- Click-away transparent backdrop covering the panel so clicking outside closes dropdown
    local backdrop = self.filter_dropdown:AddChild(ImageButton("images/global.xml", "square.tex"))
    configure_sized_button(backdrop, 920, 560, 1.0)
    backdrop:SetPosition(0, -8, 0)
    backdrop.clickoffset = Vector3(0, 0, 0)
    backdrop:SetImageNormalColour(0, 0, 0, 0)
    backdrop:SetImageFocusColour(0, 0, 0, 0)
    backdrop:SetOnClick(function()
        self:CloseFilterDropdown()
    end)

    local menu_w = (col_key == "outcome" or col_key == "day") and 148 or 210
    local row_h = 30
    local max_visible = 7
    local visible_rows = math.min(#entries, max_visible)
    local use_scroll = (#entries > max_visible)
    local list_h = visible_rows * row_h + 6
    local card_h = list_h + 8

    local cx = math.max(-416 + menu_w / 2, math.min(416 - menu_w / 2, anchor_x or 0))
    local cy = 148 - card_h / 2

    local card = self.filter_dropdown:AddChild(Widget("DropdownCard"))
    card:SetPosition(cx, cy, 0)

    local rim = card:AddChild(Image("images/global.xml", "square.tex"))
    rim:SetSize(menu_w + 4, card_h + 4)
    rim:SetTint(0.82, 0.68, 0.38, 0.94)
    rim:SetClickable(false)

    local bg = card:AddChild(Image("images/global.xml", "square.tex"))
    bg:SetSize(menu_w, card_h)
    bg:SetTint(0.08, 0.07, 0.06, 0.96)
    bg:SetClickable(false)

    local cur_val = self.history_filters[col_key]
    local item_w = use_scroll and (menu_w - 22) or (menu_w - 8)

    local function build_option_row(opt)
        local is_sel = (opt.value == cur_val)
        local r = Widget("FilterOpt")

        local obtn = r:AddChild(ImageButton("images/global.xml", "square.tex"))
        configure_sized_button(obtn, item_w, row_h - 3, 1.0)
        obtn.clickoffset = Vector3(0, 0, 0)
        if is_sel then
            obtn:SetImageNormalColour(0.34, 0.26, 0.13, 0.92)
            obtn:SetImageFocusColour(0.42, 0.32, 0.16, 0.98)
        else
            obtn:SetImageNormalColour(0.11, 0.10, 0.08, 0.65)
            obtn:SetImageFocusColour(0.26, 0.21, 0.13, 0.92)
        end
        obtn:SetOnClick(function()
            self.history_filters[col_key] = opt.value
            self.history_page = 1
            self:CloseFilterDropdown()
            self:Refresh()
        end)

        local text_left = -item_w / 2 + 10
        if col_key == "boss" and opt.prefab then
            local b_ic = r:AddChild(NativeAssets.CreateBossIconBadge(opt.prefab, 22, { framed = false }))
            b_ic:SetPosition(-item_w / 2 + 18, 0, 0)
            b_ic:SetClickable(false)
            text_left = -item_w / 2 + 34
        end

        local label_w = item_w - (text_left + item_w / 2) - 36
        local ltxt = r:AddChild(Text(BODYTEXTFONT, 15, tostring(opt.label)))
        ltxt:SetHAlign(ANCHOR_LEFT)
        ltxt:SetRegionSize(math.max(40, label_w), 22)
        ltxt:SetPosition(text_left + math.max(40, label_w) / 2, 0, 0)
        ltxt:SetClickable(false)
        if is_sel then
            ltxt:SetColour(1.00, 0.88, 0.36, 1)
        elseif col_key == "outcome" and opt.value and OUTCOME_STYLE[opt.value] then
            local oc = OUTCOME_STYLE[opt.value].color
            ltxt:SetColour(oc[1], oc[2], oc[3], 1)
        else
            ltxt:SetColour(0.94, 0.92, 0.86, 1)
        end

        local ctxt = r:AddChild(Text(BODYTEXTFONT, 14, string.format("(%d)", opt.count or 0)))
        ctxt:SetHAlign(ANCHOR_RIGHT)
        ctxt:SetRegionSize(34, 20)
        ctxt:SetPosition(item_w / 2 - 22, 0, 0)
        ctxt:SetColour(0.72, 0.68, 0.60, 0.90)
        ctxt:SetClickable(false)

        return r
    end

    if use_scroll then
        local widgets = {}
        for _, opt in ipairs(entries) do
            table.insert(widgets, build_option_row(opt))
        end
        local s = card:AddChild(ScrollableList(
            widgets,
            item_w,
            list_h - 4,
            row_h,
            0,
            nil,
            nil,
            item_w / 2,
            nil,
            nil,
            nil,
            nil,
            nil,
            "GOLD"
        ))
        s:SetPosition(-8, 0, 0)
        attach_wheel_scroll(s)
    else
        local top_y = (#entries - 1) * row_h / 2
        for idx, opt in ipairs(entries) do
            local r = card:AddChild(build_option_row(opt))
            r:SetPosition(0, top_y - (idx - 1) * row_h, 0)
        end
    end

    self.filter_dropdown:MoveToFront()
    self.filter_dropdown:Show()
end

--- Open an in-panel popover to configure max saved history records (sliding-window eviction).
function ReviewPanel:ToggleLimitPopover()
    if self.active_filter_col == "_history_limit" then
        self:CloseFilterDropdown()
        return
    end
    self:CloseFilterDropdown()
    self.active_filter_col = "_history_limit"

    -- Click-away transparent backdrop
    local backdrop = self.filter_dropdown:AddChild(ImageButton("images/global.xml", "square.tex"))
    configure_sized_button(backdrop, 920, 560, 1.0)
    backdrop:SetPosition(0, -8, 0)
    backdrop.clickoffset = Vector3(0, 0, 0)
    backdrop:SetImageNormalColour(0, 0, 0, 0)
    backdrop:SetImageFocusColour(0, 0, 0, 0)
    backdrop:SetOnClick(function()
        self:CloseFilterDropdown()
    end)

    local menu_w = 216
    local header_h = 44
    local row_h = 28
    local stepper_h = 36
    local card_h = header_h + #HISTORY_LIMIT_PRESETS * row_h + stepper_h + 12

    local cx = -304
    local cy = -204 + card_h / 2

    local card = self.filter_dropdown:AddChild(Widget("LimitPopoverCard"))
    card:SetPosition(cx, cy, 0)

    local rim = card:AddChild(Image("images/global.xml", "square.tex"))
    rim:SetSize(menu_w + 4, card_h + 4)
    rim:SetTint(0.84, 0.70, 0.38, 0.94)
    rim:SetClickable(false)

    local bg = card:AddChild(Image("images/global.xml", "square.tex"))
    bg:SetSize(menu_w, card_h)
    bg:SetTint(0.08, 0.07, 0.06, 0.97)
    bg:SetClickable(false)

    local top_y = card_h / 2
    local title_t = card:AddChild(Text(HEADERFONT, 16, "最大保存记录数"))
    title_t:SetPosition(0, top_y - 14, 0)
    title_t:SetColour(0.98, 0.86, 0.44, 1)
    title_t:SetClickable(false)

    local sub_t = card:AddChild(Text(BODYTEXTFONT, 12, "滑动窗口 · 超出自动淘汰最早记录"))
    sub_t:SetPosition(0, top_y - 31, 0)
    sub_t:SetColour(0.76, 0.72, 0.64, 0.92)
    sub_t:SetClickable(false)

    local div1 = card:AddChild(NativeAssets.CreateDivider(menu_w - 16))
    div1:SetPosition(0, top_y - header_h + 2, 0)
    div1:SetClickable(false)

    local cur_limit = (self.store and self.store.limit) or Sync.DEFAULT_HISTORY_LIMIT
    local item_w = menu_w - 12

    local function apply_limit(new_val, close_after)
        Sync.SetHistoryLimit(self.store, new_val, true)
        if close_after then
            self:CloseFilterDropdown()
            self:Refresh()
        else
            self:Refresh()
            self:ToggleLimitPopover()
        end
    end

    for idx, preset in ipairs(HISTORY_LIMIT_PRESETS) do
        local is_sel = (cur_limit == preset)
        local ry = top_y - header_h - 4 - (idx - 0.5) * row_h
        local obtn = card:AddChild(ImageButton("images/global.xml", "square.tex"))
        configure_sized_button(obtn, item_w, row_h - 3, 1.0)
        obtn:SetPosition(0, ry, 0)
        obtn.clickoffset = Vector3(0, -1, 0)
        if is_sel then
            obtn:SetImageNormalColour(0.36, 0.27, 0.13, 0.94)
            obtn:SetImageFocusColour(0.44, 0.33, 0.16, 0.98)
        else
            obtn:SetImageNormalColour(0.11, 0.10, 0.08, 0.65)
            obtn:SetImageFocusColour(0.26, 0.21, 0.13, 0.92)
        end
        obtn:SetOnClick(function()
            apply_limit(preset, true)
        end)

        local lbl = obtn:AddChild(Text(BODYTEXTFONT, 15, string.format("%d 场%s", preset, preset == Sync.DEFAULT_HISTORY_LIMIT and " (默认)" or "")))
        lbl:SetHAlign(ANCHOR_LEFT)
        lbl:SetRegionSize(item_w - 42, 20)
        lbl:SetPosition(-10, 0, 0)
        lbl:SetColour(is_sel and 1.00 or 0.94, is_sel and 0.88 or 0.92, is_sel and 0.36 or 0.86, 1)
        lbl:SetClickable(false)

        if is_sel then
            local tag = obtn:AddChild(Text(HEADERFONT, 13, "当前"))
            tag:SetHAlign(ANCHOR_RIGHT)
            tag:SetRegionSize(34, 18)
            tag:SetPosition(item_w / 2 - 22, 0, 0)
            tag:SetColour(1.00, 0.86, 0.32, 1)
            tag:SetClickable(false)
        end
    end

    -- Fine-tuning stepper (-5 / +5) using official DST four-state arrows (range 5..500)
    local step_y = -card_h / 2 + stepper_h / 2 + 4
    local div2 = card:AddChild(NativeAssets.CreateDivider(menu_w - 16))
    div2:SetPosition(0, step_y + stepper_h / 2 - 1, 0)
    div2:SetClickable(false)

    local dec_btn = card:AddChild(ImageButton("images/global_redux.xml", "arrow2_left.tex", "arrow2_left_over.tex", "arrow_left_disabled.tex", "arrow2_left_down.tex"))
    configure_sized_button(dec_btn, 18, 22, 1.10)
    dec_btn:SetPosition(-68, step_y, 0)
    dec_btn:SetHoverText("减少 5 场（下限 5 场）", { offset_y = 26 })
    dec_btn:SetOnClick(function()
        apply_limit(cur_limit - 5, false)
    end)
    if cur_limit <= Sync.MIN_HISTORY_LIMIT then
        dec_btn:Disable()
    end

    local cur_txt = card:AddChild(Text(HEADERFONT, 15, string.format("微调: %d 场", cur_limit)))
    cur_txt:SetPosition(0, step_y, 0)
    cur_txt:SetColour(0.96, 0.90, 0.72, 1)
    cur_txt:SetClickable(false)

    local inc_btn = card:AddChild(ImageButton("images/global_redux.xml", "arrow2_right.tex", "arrow2_right_over.tex", "arrow_right_disabled.tex", "arrow2_right_down.tex"))
    configure_sized_button(inc_btn, 18, 22, 1.10)
    inc_btn:SetPosition(68, step_y, 0)
    inc_btn:SetHoverText("增加 5 场（上限 500 场）", { offset_y = 26 })
    inc_btn:SetOnClick(function()
        apply_limit(cur_limit + 5, false)
    end)
    if cur_limit >= Sync.MAX_HISTORY_LIMIT then
        inc_btn:Disable()
    end

    self.filter_dropdown:MoveToFront()
    self.filter_dropdown:Show()
end

function ReviewPanel:HideRichTooltip(owner)
    -- Guard against DST Widget:SetFocus firing new_cell.OnGainFocus BEFORE old_cell.OnLoseFocus
    -- when sliding directly across adjacent cells.
    if owner ~= nil and self._tooltip_owner ~= owner then
        return
    end
    self._tooltip_owner = nil
    if self.rich_tooltip then
        self.rich_tooltip:Hide()
        self.rich_tooltip:KillAllChildren()
    end
end

function ReviewPanel:ShowRichTooltip(owner, ax, ay, title, sources, col_spec, source_icons)
    if not self.rich_tooltip then
        return
    end
    self._tooltip_owner = owner
    self.rich_tooltip:KillAllChildren()

    local card_w = 276
    local header_h = 30
    local row_h = 28
    local num_rows = math.max(1, #sources)
    local card_h = header_h + num_rows * row_h + 14

    -- Gold outer rim + warm-dark translucent backing
    local border = self.rich_tooltip:AddChild(Image("images/global.xml", "square.tex"))
    border:SetSize(card_w + 4, card_h + 4)
    border:SetTint(0.82, 0.68, 0.38, 0.92)
    border:SetClickable(false)

    local bg = self.rich_tooltip:AddChild(Image("images/global.xml", "square.tex"))
    bg:SetSize(card_w, card_h)
    bg:SetTint(0.08, 0.07, 0.06, 0.96)
    bg:SetClickable(false)

    -- Header title + divider
    local top_y = card_h / 2
    local t_txt = self.rich_tooltip:AddChild(Text(HEADERFONT, 16, tostring(title)))
    t_txt:SetHAlign(ANCHOR_LEFT)
    t_txt:SetRegionSize(card_w - 20, 22)
    t_txt:SetPosition(0, top_y - 16, 0)
    t_txt:SetColour(0.98, 0.86, 0.46, 1)
    t_txt:SetClickable(false)

    local div = self.rich_tooltip:AddChild(NativeAssets.CreateDivider(card_w - 18))
    div:SetPosition(0, top_y - header_h, 0)
    div:SetClickable(false)

    if #sources == 0 then
        local empty = self.rich_tooltip:AddChild(Text(BODYTEXTFONT, 15, "暂无详细来源记录"))
        empty:SetPosition(0, top_y - header_h - row_h / 2 - 4, 0)
        empty:SetColour(0.72, 0.70, 0.66, 0.9)
        empty:SetClickable(false)
    else
        local val_col = (col_spec and col_spec.tint) or { 0.95, 0.92, 0.84, 1 }
        local show_slot = not (col_spec and col_spec.hide_tooltip_slot)
        local fallback_spec = col_spec
        if col_spec and col_spec.tooltip_fallback_tex then
            fallback_spec = { tex = col_spec.tooltip_fallback_tex, tint = col_spec.tint }
        end
        for idx, entry in ipairs(sources) do
            local ry = top_y - header_h - 6 - (idx - 0.5) * row_h
            local icon_meta = source_icons and source_icons[entry.name]

            if show_slot then
                -- Subtle dark slot frame behind each item logo
                local slot_bg = self.rich_tooltip:AddChild(Image("images/hud.xml", "inv_slot.tex"))
                slot_bg:ScaleToSize(24, 24)
                slot_bg:SetPosition(-card_w / 2 + 22, ry, 0)
                slot_bg:SetClickable(false)
            end

            local logo = self.rich_tooltip:AddChild(NativeAssets.CreateSourceIcon(entry.name, 20, fallback_spec, icon_meta))
            logo:SetPosition(-card_w / 2 + 22, ry, 0)
            logo:SetClickable(false)

            local name_t = self.rich_tooltip:AddChild(Text(BODYTEXTFONT, 15, tostring(entry.name)))
            name_t:SetHAlign(ANCHOR_LEFT)
            name_t:SetRegionSize(card_w - 108, 22)
            name_t:SetPosition(-card_w / 2 + 40 + (card_w - 108) / 2, ry, 0)
            name_t:SetColour(0.95, 0.93, 0.88, 1)
            name_t:SetClickable(false)

            local val_t = self.rich_tooltip:AddChild(Text(HEADERFONT, 15, string.format("%.0f", entry.val or 0)))
            val_t:SetHAlign(ANCHOR_RIGHT)
            val_t:SetRegionSize(56, 22)
            val_t:SetPosition(card_w / 2 - 36, ry, 0)
            val_t:SetColour(val_col[1], val_col[2], val_col[3], 1)
            val_t:SetClickable(false)
        end
    end

    -- Anchor directly in ReviewPanel's own local coordinate space (zero drift across all resolutions & HUD scales)
    local tx = math.max(-410 + card_w / 2, math.min(410 - card_w / 2, ax or 0))
    local ty = (ay or 0) + 24 + card_h / 2
    if ty + card_h / 2 > 230 then
        ty = (ay or 0) - 24 - card_h / 2
    end
    ty = math.max(-235 + card_h / 2, math.min(235 - card_h / 2, ty))
    self.rich_tooltip:SetClickable(false)
    self.rich_tooltip:SetPosition(tx, ty, 0)
    self.rich_tooltip:MoveToFront()
    self.rich_tooltip:Show()
end

function ReviewPanel:SetHistoryPage(page)
    self:CloseFilterDropdown()
    self.history_page = math.max(1, math.min(self.history_total_pages or 1, page or 1))
    self:RefreshHistory(self.store.reports)
end

function ReviewPanel:OnNavigateHorizontal(dir)
    if not self:IsVisible() then
        return
    end
    if self.page_mode == "detail" then
        local target_mode = (dir < 0) and "overview" or "charts"
        if target_mode ~= self.view_mode then
            self.view_mode = target_mode
            if TheFrontEnd and TheFrontEnd.GetSound then
                TheFrontEnd:GetSound():PlaySound("dontstarve/HUD/click_move")
            end
            self:Refresh()
        end
    elseif self.page_mode == "history" and (self.history_total_pages or 1) > 1 then
        local target_page = (self.history_page or 1) + ((dir < 0) and -1 or 1)
        if target_page >= 1 and target_page <= self.history_total_pages and target_page ~= self.history_page then
            if TheFrontEnd and TheFrontEnd.GetSound then
                TheFrontEnd:GetSound():PlaySound("dontstarve/HUD/click_move")
            end
            self:SetHistoryPage(target_page)
        end
    end
end

function ReviewPanel:OnNavigateVertical(dir)
    if not self:IsVisible() or self.page_mode ~= "detail" or self.view_mode ~= "charts" then
        return
    end
    local ids = self._metric_tab_ids
    if not ids or #ids < 2 then
        return
    end
    local cur_idx = 1
    for i, mid in ipairs(ids) do
        if mid == self.active_metric_id then
            cur_idx = i
            break
        end
    end
    local next_idx = ((cur_idx - 1 + (dir < 0 and -1 or 1)) % #ids) + 1
    if next_idx ~= cur_idx then
        self.active_metric_id = ids[next_idx]
        if TheFrontEnd and TheFrontEnd.GetSound then
            TheFrontEnd:GetSound():PlaySound("dontstarve/HUD/click_move")
        end
        self:Refresh()
    end
end

function ReviewPanel:Hide()
    self:CloseFilterDropdown()
    self:HideRichTooltip()
    if self.line_chart then
        self.line_chart:ClearHover()
    end
    ReviewPanel._base.Hide(self)
end

function ReviewPanel:Toggle()
    if self:IsVisible() then
        self:Hide()
    else
        self:Show()
        self:Refresh()
    end
end

function ReviewPanel:SelectReport(idx, open_detail)
    self:CloseFilterDropdown()
    local count = #self.store.reports
    if count == 0 then
        self.report_idx = 1
    else
        self.report_idx = math.max(1, math.min(count, idx))
    end
    if open_detail then
        self.page_mode = "detail"
    end
    self:Refresh()
end

function ReviewPanel:BuildSortedPlayers(report, sort_key, sort_desc)
    local key = sort_key or "damage"
    local desc = (sort_desc ~= false)
    local list = {}
    for pid, pinfo in pairs(report.players or {}) do
        table.insert(list, {
            pid = pid,
            name = (pinfo and pinfo.name) or pid,
            prefab = (pinfo and pinfo.prefab) or "",
            damage = get_metric_val(report, "damage_total", pid),
            taken = get_metric_val(report, "damage_taken", pid),
            mitigation = get_metric_val(report, "mitigation", pid),
            healing = get_metric_val(report, "healing_done", pid),
            deaths = get_metric_val(report, "deaths", pid),
            consumables = get_metric_val(report, "consumables_used", pid),
        })
    end
    table.sort(list, function(a, b)
        local va = a[key] or 0
        local vb = b[key] or 0
        if va ~= vb then
            if desc then
                return va > vb
            else
                return va < vb
            end
        end
        if a.damage ~= b.damage then
            return a.damage > b.damage
        end
        return a.name < b.name
    end)
    return list
end

function ReviewPanel:RefreshHistory(reports)
    self.history_rows_root:KillAllChildren()

    local total_all = #(reports or {})
    local f = self.history_filters or {}
    local has_filters = self:HasActiveHistoryFilters()

    -- Update active visual labels on filterable column headers
    if self.h_filter_headers then
        local boss_disp = f.boss and NativeAssets.ResolveBossDisplayName(f.boss, f.boss) or nil
        local out_disp = f.outcome and (OUTCOME_STYLE[f.outcome] and OUTCOME_STYLE[f.outcome].label or f.outcome) or nil
        local day_disp = f.day and string.format("第%d天", tonumber(f.day) or 0) or nil
        self.h_filter_headers.boss:SetFilterState(boss_disp)
        self.h_filter_headers.outcome:SetFilterState(out_disp)
        self.h_filter_headers.day:SetFilterState(day_disp)
        self.h_filter_headers.player:SetFilterState(f.player)
    end
    if self.h_reset_filter_btn then
        if has_filters then
            self.h_reset_filter_btn:Show()
        else
            self.h_reset_filter_btn:Hide()
        end
    end

    local filtered = HistoryQuery.FilterByColumns(reports, f, NativeAssets.ResolveBossDisplayName)
    local page_data = HistoryQuery.Paginate(filtered, self.history_page, HISTORY_PAGE_SIZE)
    self.history_page = page_data.page
    self.history_total_pages = page_data.total_pages

    local cur_limit = (self.store and self.store.limit) or Sync.DEFAULT_HISTORY_LIMIT
    if self.h_limit_btn and self.h_limit_btn.label_txt then
        self.h_limit_btn.label_txt:SetString(string.format("上限: %d 场", cur_limit))
    end

    if self.meta_txt and self.page_mode == "history" then
        if has_filters then
            self.meta_txt:SetString(string.format("筛选出 %d / %d 场（上限 %d 场）· 点击任意场次查看详细战报", page_data.total_items, total_all, cur_limit))
        else
            self.meta_txt:SetString(string.format("已存 %d / %d 场（超出自动淘汰最早记录）· 点击表头漏斗可筛选", total_all, cur_limit))
        end
    end

    if self.h_page_txt then
        self.h_page_txt:SetString(string.format("第 %d / %d 页", page_data.page, page_data.total_pages))
    end
    local can_prev = page_data.page > 1
    local can_next = page_data.page < page_data.total_pages
    if self.h_first_btn then self.h_first_btn:SetPageEnabled(can_prev) end
    if self.h_last_btn then self.h_last_btn:SetPageEnabled(can_next) end
    if self.h_prev_btn then
        if can_prev then self.h_prev_btn:Enable() else self.h_prev_btn:Disable() end
    end
    if self.h_next_btn then
        if can_next then self.h_next_btn:Enable() else self.h_next_btn:Disable() end
    end

    if #page_data.items == 0 then
        local empty = self.history_rows_root:AddChild(Text(BODYTEXTFONT, 20, "未找到符合当前筛选条件的 Boss 战记录"))
        empty:SetPosition(0, -25, 0)
        empty:SetColour(0.76, 0.72, 0.66, 0.92)
        empty:SetClickable(false)
        return
    end

    local list_w = 820
    local row_h = 44
    local row_pitch = 48
    local top_row_y = 122

    for slot_i, entry in ipairs(page_data.items) do
        local orig_idx = entry.index
        local r = entry.report
        local row = self.history_rows_root:AddChild(Widget("HistoryRow" .. slot_i))
        row:SetPosition(0, top_row_y - (slot_i - 1) * row_pitch, 0)

        local row_btn = row:AddChild(ImageButton("images/global.xml", "square.tex"))
        configure_sized_button(row_btn, list_w, row_h, 1.0)
        row_btn.clickoffset = Vector3(0, 0, 0)
        if slot_i % 2 == 1 then
            row_btn:SetImageNormalColour(0.11, 0.10, 0.09, 0.66)
        else
            row_btn:SetImageNormalColour(0.08, 0.07, 0.07, 0.46)
        end
        row_btn:SetImageFocusColour(0.24, 0.20, 0.13, 0.84)
        row_btn:SetOnClick(function()
            self:SelectReport(orig_idx, true)
        end)

        -- Native DST ServerList gold hover frame on history rows (exact matching scale, zero distortion)
        local row_hover = row:AddChild(Image("images/frontend_redux.xml", "serverlist_listitem_hover.tex"))
        row_hover:ScaleToSize(list_w, row_h)
        row_hover:SetClickable(false)
        row_hover:Hide()
        row_btn:SetOnGainFocus(function()
            row_hover:Show()
        end)
        row_btn:SetOnLoseFocus(function()
            row_hover:Hide()
        end)

        -- Clean borderless Boss icon in list rows
        local badge = row:AddChild(NativeAssets.CreateBossIconBadge(r.boss_prefab, 30, { framed = false }))
        badge:SetPosition(-390, 0, 0)
        badge:SetClickable(false)

        local boss_name = NativeAssets.ResolveBossDisplayName(r.boss_prefab, r.boss_name)
        local name_txt = row:AddChild(Text(HEADERFONT, 17, tostring(boss_name)))
        name_txt:SetHAlign(ANCHOR_LEFT)
        name_txt:SetRegionSize(136, 24)
        name_txt:SetPosition(-302, 0, 0)
        name_txt:SetColour(0.96, 0.92, 0.84, 1)
        name_txt:SetClickable(false)

        local ostyle = OUTCOME_STYLE[r.outcome] or { label = tostring(r.outcome), color = { 0.9, 0.9, 0.9, 1 } }
        local out_txt = row:AddChild(Text(HEADERFONT, 15, ostyle.label))
        out_txt:SetPosition(-202, 0, 0)
        out_txt:SetColour(ostyle.color[1], ostyle.color[2], ostyle.color[3], 1)
        out_txt:SetClickable(false)

        local day_str = format_day_range(r) or "—"
        local day_txt = row:AddChild(Text(BODYTEXTFONT, 15, day_str))
        day_txt:SetPosition(-114, 0, 0)
        day_txt:SetColour(0.92, 0.86, 0.72, 1)
        day_txt:SetClickable(false)

        local dur_txt = row:AddChild(Text(BODYTEXTFONT, 15, format_duration(r.duration)))
        dur_txt:SetPosition(-26, 0, 0)
        dur_txt:SetColour(0.86, 0.84, 0.80, 1)
        dur_txt:SetClickable(false)

        local team_dmg = (r.metrics and r.metrics["damage_total"] and r.metrics["damage_total"].grand_total) or 0
        local dmg_txt = row:AddChild(Text(BODYTEXTFONT, 15, format_num(team_dmg)))
        dmg_txt:SetPosition(56, 0, 0)
        dmg_txt:SetColour(0.98, 0.80, 0.68, 1)
        dmg_txt:SetClickable(false)

        local team_taken = (r.metrics and r.metrics["damage_taken"] and r.metrics["damage_taken"].grand_total) or 0
        local taken_txt = row:AddChild(Text(BODYTEXTFONT, 15, format_num(team_taken)))
        taken_txt:SetPosition(148, 0, 0)
        taken_txt:SetColour(0.96, 0.56, 0.52, 1)
        taken_txt:SetClickable(false)

        local team_heal = (r.metrics and r.metrics["healing_done"] and r.metrics["healing_done"].grand_total) or 0
        local heal_txt = row:AddChild(Text(BODYTEXTFONT, 15, format_num(team_heal)))
        heal_txt:SetPosition(240, 0, 0)
        heal_txt:SetColour(0.54, 0.92, 0.60, 1)
        heal_txt:SetClickable(false)

        local pcnt = 0
        for _ in pairs(r.players or {}) do pcnt = pcnt + 1 end
        local p_txt = row:AddChild(Text(BODYTEXTFONT, 15, tostring(pcnt) .. " 人"))
        p_txt:SetPosition(348, 0, 0)
        p_txt:SetColour(0.82, 0.86, 0.90, 1)
        p_txt:SetClickable(false)
    end
end

function ReviewPanel:RefreshOverview(report)
    self.rows_root:KillAllChildren()

    for _, col in ipairs(METRIC_COLUMNS) do
        local sbtn = self.sort_headers[col.key]
        if sbtn then
            sbtn:SetSortState(self.sort_key == col.key, self.sort_desc)
        end
    end

    local players = self:BuildSortedPlayers(report, self.sort_key, self.sort_desc)
    if #players == 0 then
        local empty = self.rows_root:AddChild(Text(BODYTEXTFONT, 20, "本场暂无玩家数据"))
        empty:SetPosition(0, -40, 0)
        empty:SetColour(0.75, 0.72, 0.68, 0.9)
        return
    end

    local awards_map = Awards.Compute(players, 4)
    local dmg_metric = report.metrics and report.metrics["damage_total"]
    local max_dmg = 1
    for _, p in ipairs(players) do
        if p.damage > max_dmg then
            max_dmg = p.damage
        end
    end

    -- Assign stable palette colors by damage rank so bars & avatars match Graphs tab
    local color_by_pid = {}
    local by_dmg = self:BuildSortedPlayers(report, "damage", true)
    for rank, p in ipairs(by_dmg) do
        color_by_pid[p.pid] = PLAYER_COLOURS[((rank - 1) % #PLAYER_COLOURS) + 1]
    end

    local list_w = 806
    -- ScrollableList uses math.ceil(list_h / (row_h + padding)):
    -- 328 / 47 = 6.97 -> exactly 7 rows visible (top +108, bottom -218, safely inside window bottom -271)
    local list_h = 328
    local row_h = 44
    local scroll_x, scroll_y = -10, -58
    local row_widgets = {}

    for i, p in ipairs(players) do
        local row = Widget("PlayerRow" .. i)
        local pcolor = color_by_pid[p.pid] or PLAYER_COLOURS[1]
        local player_awards = awards_map[p.pid] or {}

        -- Zebra background strip
        local row_bg = row:AddChild(Image("images/global.xml", "square.tex"))
        row_bg:SetSize(list_w, row_h - 3)
        if i % 2 == 1 then
            row_bg:SetTint(0.11, 0.10, 0.09, 0.66)
        else
            row_bg:SetTint(0.08, 0.07, 0.07, 0.48)
        end
        row_bg:SetClickable(false)

        -- Official DST character portrait (PlayerBadge)
        local badge = row:AddChild(PlayerBadge(p.prefab, pcolor, false, 0))
        badge:SetScale(0.38)
        badge:SetPosition(-376, 0, 0)

        -- Player name + Highlight award icon badges stacked cleanly beside portrait
        local has_awards = #player_awards > 0
        local name_y = has_awards and 9 or 0
        local name_txt = row:AddChild(Text(BODYTEXTFONT, 17, tostring(p.name)))
        name_txt:SetHAlign(ANCHOR_LEFT)
        name_txt:SetRegionSize(148, 22)
        name_txt:SetPosition(-276, name_y, 0)
        if player_awards[1] and player_awards[1].id == "mvp_damage" then
            name_txt:SetColour(1.00, 0.86, 0.36, 1)
        else
            name_txt:SetColour(0.95, 0.93, 0.88, 1)
        end

        if has_awards then
            for a_idx, award in ipairs(player_awards) do
                local ax = -341 + (a_idx - 1) * 24
                local ay = -10
                local abtn = row:AddChild(ImageButton("images/global.xml", "square.tex"))
                configure_sized_button(abtn, 20, 20, 1.0)
                abtn:SetPosition(ax, ay, 0)
                abtn.clickoffset = Vector3(0, 0, 0)
                abtn:SetImageNormalColour(0.16, 0.14, 0.10, 0.72)
                abtn:SetImageFocusColour(0.34, 0.28, 0.16, 0.95)
                abtn:SetHoverText(award.hover, { offset_y = 30 })

                local aic = abtn:AddChild(create_icon_image(award, 16))
                aic:SetClickable(false)
            end
        end

        -- 7 per-cell hoverable metric cells (rich icon tooltip with weapon/armor/food/boss logos)
        for _, col in ipairs(METRIC_COLUMNS) do
            local val = p[col.key] or 0
            local src_list = get_top_sources_list(report, col.metric_id, p.pid, 6)
            local tooltip_title = string.format("【%s】%s", tostring(p.name), col.label)

            local cell_btn = row:AddChild(ImageButton("images/global.xml", "square.tex"))
            configure_sized_button(cell_btn, col.w - 4, row_h - 5, 1.0)
            cell_btn:SetPosition(col.x, 0, 0)
            cell_btn.clickoffset = Vector3(0, 0, 0)
            cell_btn:SetImageNormalColour(0, 0, 0, 0)
            cell_btn:SetImageFocusColour(0.32, 0.26, 0.14, 0.48)
            cell_btn:SetOnGainFocus(function()
                local row_pos = row:GetPosition()
                local cx = scroll_x + (row_pos and row_pos.x or 0) + col.x
                local cy = scroll_y + (row_pos and row_pos.y or 0)
                self:ShowRichTooltip(cell_btn, cx, cy, tooltip_title, src_list, col, report.source_icons)
            end)
            cell_btn:SetOnLoseFocus(function()
                self:HideRichTooltip(cell_btn)
            end)

            if col.is_damage then
                local share = (dmg_metric and dmg_metric.shares and dmg_metric.shares[p.pid]) or 0
                local dmg_str = string.format("%s (%.0f%%)", format_num(val), share * 100)
                local dmg_txt = cell_btn:AddChild(Text(BODYTEXTFONT, 16, dmg_str))
                dmg_txt:SetPosition(0, 7, 0)
                dmg_txt:SetColour(0.98, 0.84, 0.72, 1)
                dmg_txt:SetClickable(false)

                local bar_w = col.w - 18
                local bar_bg = cell_btn:AddChild(Image("images/global.xml", "square.tex"))
                bar_bg:SetSize(bar_w, 5)
                bar_bg:SetPosition(0, -8, 0)
                bar_bg:SetTint(0.20, 0.18, 0.16, 0.85)
                bar_bg:SetClickable(false)

                local ratio = math.max(0.02, math.min(1, val / max_dmg))
                local fill_w = bar_w * ratio
                local bar_fill = cell_btn:AddChild(Image("images/global.xml", "square.tex"))
                bar_fill:SetSize(fill_w, 5)
                bar_fill:SetPosition(-(bar_w - fill_w) / 2, -8, 0)
                bar_fill:SetTint(pcolor[1], pcolor[2], pcolor[3], 0.95)
                bar_fill:SetClickable(false)
            else
                local txt_val = col.is_int and tostring(math.floor(val)) or format_num(val)
                local ct = cell_btn:AddChild(Text(BODYTEXTFONT, 17, txt_val))
                ct:SetClickable(false)
                if col.key == "deaths" and val <= 0 then
                    ct:SetColour(0.68, 0.68, 0.68, 0.85)
                else
                    ct:SetColour(col.tint[1], col.tint[2], col.tint[3], 1)
                end
            end
        end

        table.insert(row_widgets, row)
    end

    local scroll = self.rows_root:AddChild(ScrollableList(
        row_widgets,
        list_w,
        list_h,
        row_h,
        3,
        nil,
        nil,
        list_w / 2,
        nil,
        nil,
        nil,
        nil,
        nil,
        "GOLD"
    ))
    scroll:SetPosition(scroll_x, scroll_y, 0)
    scroll.onscrollcb = function()
        self:HideRichTooltip()
    end
    attach_wheel_scroll(scroll)
end

function ReviewPanel:RefreshCharts(report)
    self.metric_tabs_root:KillAllChildren()

    -- Strictly build left vertical tabs from the 7 core built-in metrics (+ any custom external metrics)
    local metric_entries = {}
    local seen = {}
    for _, col in ipairs(METRIC_COLUMNS) do
        local def = report.metric_defs and report.metric_defs[col.metric_id]
        table.insert(metric_entries, {
            id = col.metric_id,
            label = col.label,
            unit = (def and def.unit) or "",
            icon_spec = col,
        })
        seen[col.metric_id] = true
    end
    for mid, def in pairs(report.metric_defs or {}) do
        if not seen[mid] and def.is_custom then
            table.insert(metric_entries, {
                id = mid,
                label = def.name or mid,
                unit = def.unit or "",
                icon_spec = { tex = "icon_damage.tex", tint = { 0.84, 0.76, 0.98, 1 } },
            })
        end
    end

    local selected = metric_entries[1]
    for _, entry in ipairs(metric_entries) do
        if entry.id == self.active_metric_id then
            selected = entry
            break
        end
    end
    self.active_metric_id = selected.id

    -- Left vertical secondary tabs (unified 100% DST native carny plaques + ↑/↓ navigation)
    local tab_x = -338
    local tab_w = 152
    local tab_h = 36
    local tab_pitch = 46
    local top_tab_y = 114

    self._metric_tab_ids = {}
    for idx, entry in ipairs(metric_entries) do
        if idx <= 8 then
            table.insert(self._metric_tab_ids, entry.id)
            local mbtn = create_tab_button(
                self.metric_tabs_root,
                entry.label,
                tab_w,
                tab_h,
                function()
                    self.active_metric_id = entry.id
                    self:Refresh()
                end,
                { icon_spec = entry.icon_spec, font_size = 15 }
            )
            mbtn:SetPosition(tab_x, top_tab_y - (idx - 1) * tab_pitch, 0)
            mbtn:SetActive(entry.id == selected.id)
        end
    end

    if self.chart_title_txt then
        self.chart_title_txt:SetString(string.format("%s · 游戏时间线（↑/↓ 切换指标 · 点击玩家显隐 · 悬停查看详情）", selected.label))
    end

    local mdata = report.metrics and report.metrics[selected.id]
    local time_meta = {
        start_day = report.start_day,
        start_day_time = report.start_day_time,
        day_seconds = 480,
    }
    if not mdata or not mdata.series then
        self.line_chart:SetData({}, report.duration, time_meta, selected.unit)
        return
    end

    -- Keep player colors 100% consistent with Overview (sorted by total damage rank)
    local color_by_pid = {}
    local by_dmg = self:BuildSortedPlayers(report, "damage", true)
    for rank, p in ipairs(by_dmg) do
        color_by_pid[p.pid] = PLAYER_COLOURS[((rank - 1) % #PLAYER_COLOURS) + 1]
    end

    -- Order legend & series by current metric total descending
    local ordered_pids = {}
    for pid, pinfo in pairs(report.players or {}) do
        local arr = mdata.series[pid]
        if arr then
            table.insert(ordered_pids, {
                pid = pid,
                name = (pinfo and pinfo.name) or pid,
                total = (mdata.totals and mdata.totals[pid]) or 0,
                arr = arr,
            })
        end
    end
    table.sort(ordered_pids, function(a, b)
        if a.total ~= b.total then return a.total > b.total end
        return a.name < b.name
    end)

    local series_list = {}
    for idx, item in ipairs(ordered_pids) do
        table.insert(series_list, {
            name = item.name,
            values = item.arr,
            color = color_by_pid[item.pid] or PLAYER_COLOURS[((idx - 1) % #PLAYER_COLOURS) + 1],
        })
    end
    self.line_chart:SetData(series_list, report.duration, time_meta, selected.unit)
end

function ReviewPanel:Refresh()
    self:CloseFilterDropdown()
    self:HideRichTooltip()
    if self.line_chart then
        self.line_chart:ClearHover()
    end
    local reports = self.store.reports
    local count = #reports
    if count == 0 then
        self.boss_badge:Hide()
        self.outcome_txt:SetString("")
        self.boss_title_txt:SetHAlign(ANCHOR_MIDDLE)
        self.boss_title_txt:SetRegionSize(500, 28)
        self.boss_title_txt:SetPosition(0, 231, 0)
        self.boss_title_txt:SetString("BossMeter 战报记录")
        self.meta_txt:SetHAlign(ANCHOR_MIDDLE)
        self.meta_txt:SetRegionSize(620, 20)
        self.meta_txt:SetPosition(0, 210, 0)
        self.meta_txt:SetString("暂无历史记录")
        self.list_btn:Hide()
        self.history_root:Hide()
        self.detail_root:Hide()
        self.empty_txt:Show()
        return
    end

    self.empty_txt:Hide()

    if self.page_mode == "history" then
        self.boss_badge:Hide()
        self.outcome_txt:SetString("")
        self.boss_title_txt:SetHAlign(ANCHOR_MIDDLE)
        self.boss_title_txt:SetRegionSize(500, 28)
        self.boss_title_txt:SetPosition(0, 231, 0)
        self.boss_title_txt:SetString("BossMeter 战报历史列表")
        self.meta_txt:SetHAlign(ANCHOR_MIDDLE)
        self.meta_txt:SetRegionSize(620, 20)
        self.meta_txt:SetPosition(0, 210, 0)
        self.list_btn:Hide()
        self.detail_root:Hide()
        self.history_root:Show()
        self:RefreshHistory(reports)
        return
    end

    -- Detail mode (compact left-aligned header beside Boss badge; back-to-list + close only)
    self.history_root:Hide()
    self.detail_root:Show()
    self.boss_badge:Show()
    self.list_btn:Show()

    if self.report_idx > count then self.report_idx = count end
    local report = reports[self.report_idx]

    local boss_display = NativeAssets.ResolveBossDisplayName(report.boss_prefab, report.boss_name)
    self.boss_badge:SetBoss(report.boss_prefab)

    local ostyle = OUTCOME_STYLE[report.outcome] or { label = tostring(report.outcome), color = { 0.9, 0.9, 0.9, 1 } }
    self.outcome_txt:SetString("[" .. ostyle.label .. "]")
    self.outcome_txt:SetColour(ostyle.color[1], ostyle.color[2], ostyle.color[3], ostyle.color[4])
    self.boss_title_txt:SetHAlign(ANCHOR_LEFT)
    self.boss_title_txt:SetRegionSize(440, 28)
    self.boss_title_txt:SetPosition(-86, 231, 0)
    self.boss_title_txt:SetString(tostring(boss_display))

    local team_dmg = (report.metrics and report.metrics["damage_total"] and report.metrics["damage_total"].grand_total) or 0
    local player_cnt = 0
    for _ in pairs(report.players or {}) do player_cnt = player_cnt + 1 end
    local day_str = format_day_range(report)
    local meta_parts = {}
    if type(report.world_label) == "string" and report.world_label ~= "" then
        table.insert(meta_parts, report.world_label)
    end
    if day_str then
        table.insert(meta_parts, day_str)
    end
    local meta_prefix = #meta_parts > 0 and (table.concat(meta_parts, "   ·   ") .. "   ·   ") or ""
    self.meta_txt:SetHAlign(ANCHOR_LEFT)
    self.meta_txt:SetRegionSize(560, 20)
    self.meta_txt:SetPosition(-86, 210, 0)
    self.meta_txt:SetString(string.format("%s耗时 %s   ·   团队总伤 %s   ·   参战 %d 人",
        meta_prefix, format_duration(report.duration), format_num(team_dmg), player_cnt))

    if self.view_mode == "overview" then
        self.overview_tab:SetActive(true)
        self.charts_tab:SetActive(false)
        self.overview_root:Show()
        self.charts_root:Hide()
        self:RefreshOverview(report)
    else
        self.overview_tab:SetActive(false)
        self.charts_tab:SetActive(true)
        self.overview_root:Hide()
        self.charts_root:Show()
        self:RefreshCharts(report)
    end
end

return ReviewPanel
