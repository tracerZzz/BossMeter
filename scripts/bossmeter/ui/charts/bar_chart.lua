-- scripts/bossmeter/ui/charts/bar_chart.lua
-- Built-in scrollable horizontal bar chart Widget using standard DST assets.

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local Text = require "widgets/text"
local ScrollableList = require "widgets/scrollablelist"
local I18n = require("bossmeter/core/i18n")

local DEFAULT_PALETTE = {
    { 0.92, 0.40, 0.34, 0.92 },
    { 0.36, 0.70, 0.96, 0.92 },
    { 0.42, 0.84, 0.50, 0.92 },
    { 0.96, 0.74, 0.30, 0.92 },
    { 0.76, 0.52, 0.94, 0.92 },
    { 0.35, 0.86, 0.86, 0.92 },
}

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

local BarChart = Class(Widget, function(self, width, height)
    Widget._ctor(self, "BossMeterBarChart")
    self.width = width or 480
    self.height = height or 140
    self.rows_root = self:AddChild(Widget("RowsRoot"))
    self.empty_text = self:AddChild(Text(BODYTEXTFONT, 19, I18n.T("chart_bar_empty")))
    self.empty_text:SetColour(0.74, 0.72, 0.68, 0.85)
    self.empty_text:Hide()
end)

function BarChart:SetData(items)
    self.rows_root:KillAllChildren()

    if not items or #items == 0 then
        self.empty_text:Show()
        return
    end
    self.empty_text:Hide()

    local max_val = 0
    for i = 1, #items do
        if (items[i].value or 0) > max_val then
            max_val = items[i].value
        end
    end
    if max_val <= 0 then
        max_val = 1
    end

    local row_h = 24
    local bar_h = 14
    local content_w = self.width - 26 -- reserve right space for gold scrollbar when needed
    local label_w = 104
    local value_w = 104
    local bar_area_w = math.max(80, content_w - label_w - value_w - 16)
    local bar_left_x = -(content_w / 2) + label_w + 8

    local row_widgets = {}
    for i, item in ipairs(items) do
        local row = Widget("BarRow" .. i)

        local lbl = row:AddChild(Text(BODYTEXTFONT, 16, tostring(item.label or "")))
        lbl:SetHAlign(ANCHOR_RIGHT)
        lbl:SetRegionSize(label_w, row_h)
        lbl:SetPosition(-(content_w / 2) + label_w / 2, 0, 0)
        lbl:SetColour(0.95, 0.93, 0.88, 1)

        local bg = row:AddChild(Image("images/global.xml", "square.tex"))
        bg:SetSize(bar_area_w, bar_h)
        bg:SetPosition(bar_left_x + bar_area_w / 2, 0, 0)
        bg:SetTint(0.15, 0.14, 0.13, 0.78)

        local ratio = math.max(0.02, math.min(1, (item.value or 0) / max_val))
        local fill_w = bar_area_w * ratio
        local fill = row:AddChild(Image("images/global.xml", "square.tex"))
        fill:SetSize(fill_w, bar_h)
        fill:SetPosition(bar_left_x + fill_w / 2, 0, 0)
        local c = item.color or DEFAULT_PALETTE[((i - 1) % #DEFAULT_PALETTE) + 1]
        fill:SetTint(c[1], c[2], c[3], c[4] or 0.92)

        local val_str = item.value_text or string.format("%.0f", item.value or 0)
        if item.share then
            val_str = val_str .. string.format(" (%.0f%%)", item.share * 100)
        end
        local val_txt = row:AddChild(Text(BODYTEXTFONT, 15, val_str))
        val_txt:SetHAlign(ANCHOR_LEFT)
        val_txt:SetRegionSize(value_w, row_h)
        val_txt:SetPosition(bar_left_x + bar_area_w + value_w / 2 + 8, 0, 0)
        val_txt:SetColour(0.92, 0.88, 0.78, 1)

        table.insert(row_widgets, row)
    end

    local scroll = self.rows_root:AddChild(ScrollableList(
        row_widgets,
        content_w,
        self.height,
        row_h,
        4,
        nil,
        nil,
        content_w / 2,
        nil,
        nil,
        nil,
        nil,
        nil,
        "GOLD"
    ))
    scroll:SetPosition(-8, 0, 0)
    attach_wheel_scroll(scroll)
end

return BarChart
