-- scripts/bossmeter/ui/charts/line_chart.lua
-- Built-in multi-series time-series line chart Widget with interactive clickable legend to toggle series visibility.

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local ImageButton = require "widgets/imagebutton"
local Text = require "widgets/text"

local DEFAULT_PALETTE = {
    { 0.92, 0.40, 0.34, 1 },
    { 0.36, 0.70, 0.96, 1 },
    { 0.42, 0.84, 0.50, 1 },
    { 0.96, 0.74, 0.30, 1 },
    { 0.76, 0.52, 0.94, 1 },
    { 0.35, 0.86, 0.86, 1 },
}

local LineChart = Class(Widget, function(self, width, height)
    Widget._ctor(self, "BossMeterLineChart")
    self.width = width or 500
    self.height = height or 175
    self.hidden_series = {}
    self._series_list = {}
    self._duration = 0

    self.canvas = self:AddChild(Widget("Canvas"))
    self.empty_text = self:AddChild(Text(BODYTEXTFONT, 19, "该指标无时间序列趋势数据"))
    self.empty_text:SetColour(0.74, 0.72, 0.68, 0.85)
    self.empty_text:Hide()
end)

local function downsample(values, max_points)
    local n = #values
    if n <= max_points then
        return values
    end
    local out = {}
    local step = n / max_points
    for i = 1, max_points do
        local start_idx = math.floor((i - 1) * step) + 1
        local end_idx = math.min(n, math.floor(i * step))
        local sum = 0
        local cnt = 0
        for j = start_idx, end_idx do
            sum = sum + (values[j] or 0)
            cnt = cnt + 1
        end
        out[i] = cnt > 0 and (sum / cnt) or 0
    end
    return out
end

function LineChart:DrawSegment(x1, y1, x2, y2, color, thickness)
    local dx = x2 - x1
    local dy = y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.5 then
        return
    end
    local seg = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
    seg:SetSize(len, thickness or 2.4)
    seg:SetPosition((x1 + x2) / 2, (y1 + y2) / 2, 0)
    local angle_deg = math.deg(math.atan2(dy, dx))
    seg:SetRotation(-angle_deg)
    seg:SetTint(color[1], color[2], color[3], color[4] or 1)
    seg:SetClickable(false)
end

function LineChart:ToggleSeries(name)
    if not name then
        return
    end
    self.hidden_series[name] = not self.hidden_series[name]
    self:Redraw()
end

function LineChart:SetData(series_list, duration)
    self._series_list = series_list or {}
    self._duration = duration or 0
    self:Redraw()
end

function LineChart:Redraw()
    self.canvas:KillAllChildren()

    local series_list = self._series_list
    if not series_list or #series_list == 0 then
        self.empty_text:Show()
        return
    end
    self.empty_text:Hide()

    local pad_left = 46
    local pad_right = 14
    local pad_top = 30
    local pad_bottom = 24

    local plot_w = self.width - pad_left - pad_right
    local plot_h = self.height - pad_top - pad_bottom
    local origin_x = -(self.width / 2) + pad_left
    local origin_y = -(self.height / 2) + pad_bottom

    -- Subtle plot area backdrop
    local plot_bg = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
    plot_bg:SetSize(plot_w, plot_h)
    plot_bg:SetPosition(origin_x + plot_w / 2, origin_y + plot_h / 2, 0)
    plot_bg:SetTint(0.04, 0.04, 0.05, 0.45)
    plot_bg:SetClickable(false)

    -- Downsample & find global max among VISIBLE series
    local sampled = {}
    local max_val = 0
    local max_len = 0
    for idx, s in ipairs(series_list) do
        local vals = downsample(s.values or {}, 48)
        local is_hidden = self.hidden_series[s.name] == true
        if #vals > max_len then max_len = #vals end
        if not is_hidden then
            for _, v in ipairs(vals) do
                if v > max_val then max_val = v end
            end
        end
        sampled[idx] = {
            name = s.name,
            values = vals,
            hidden = is_hidden,
            color = s.color or DEFAULT_PALETTE[((idx - 1) % #DEFAULT_PALETTE) + 1],
        }
    end
    if max_val <= 0 then max_val = 1 end
    if max_len < 2 then max_len = 2 end

    -- Axes
    local x_axis = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
    x_axis:SetSize(plot_w, 1.5)
    x_axis:SetPosition(origin_x + plot_w / 2, origin_y, 0)
    x_axis:SetTint(0.70, 0.64, 0.50, 0.75)
    x_axis:SetClickable(false)

    local y_axis = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
    y_axis:SetSize(1.5, plot_h)
    y_axis:SetPosition(origin_x, origin_y + plot_h / 2, 0)
    y_axis:SetTint(0.70, 0.64, 0.50, 0.75)
    y_axis:SetClickable(false)

    -- Horizontal gridlines (50% and 100%)
    for _, frac in ipairs({ 0.5, 1.0 }) do
        local gy = origin_y + plot_h * frac
        local grid = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
        grid:SetSize(plot_w, 1)
        grid:SetPosition(origin_x + plot_w / 2, gy, 0)
        grid:SetTint(0.55, 0.52, 0.46, 0.25)
        grid:SetClickable(false)

        local y_lbl = self.canvas:AddChild(Text(BODYTEXTFONT, 13, string.format("%.0f", max_val * frac)))
        y_lbl:SetHAlign(ANCHOR_RIGHT)
        y_lbl:SetRegionSize(pad_left - 6, 16)
        y_lbl:SetPosition(origin_x - pad_left / 2, gy, 0)
        y_lbl:SetColour(0.78, 0.76, 0.70, 0.9)
    end

    -- X-axis labels (0s, mid, end)
    local dur = math.floor(self._duration > 0 and self._duration or max_len)
    local t0 = self.canvas:AddChild(Text(BODYTEXTFONT, 13, "0s"))
    t0:SetPosition(origin_x + 10, origin_y - 13, 0)
    t0:SetColour(0.76, 0.74, 0.68, 0.9)

    if dur >= 4 then
        local tm = self.canvas:AddChild(Text(BODYTEXTFONT, 13, string.format("%ds", math.floor(dur / 2))))
        tm:SetPosition(origin_x + plot_w / 2, origin_y - 13, 0)
        tm:SetColour(0.76, 0.74, 0.68, 0.9)
    end

    local t1 = self.canvas:AddChild(Text(BODYTEXTFONT, 13, string.format("%ds", dur)))
    t1:SetPosition(origin_x + plot_w - 14, origin_y - 13, 0)
    t1:SetColour(0.76, 0.74, 0.68, 0.9)

    -- Plot visible lines & clickable legend chips
    local legend_x = origin_x + 42
    local legend_y = origin_y + plot_h + 15
    for _, s in ipairs(sampled) do
        if not s.hidden then
            local vals = s.values
            local count = #vals
            if count >= 2 then
                for i = 1, count - 1 do
                    local x1 = origin_x + ((i - 1) / (count - 1)) * plot_w
                    local y1 = origin_y + (vals[i] / max_val) * plot_h
                    local x2 = origin_x + (i / (count - 1)) * plot_w
                    local y2 = origin_y + (vals[i + 1] / max_val) * plot_h
                    self:DrawSegment(x1, y1, x2, y2, s.color, 2.4)
                end
            end
        end

        if legend_x <= origin_x + plot_w - 38 then
            local leg_btn = self.canvas:AddChild(ImageButton("images/global.xml", "square.tex"))
            leg_btn:ForceImageSize(86, 20)
            leg_btn:SetPosition(legend_x, legend_y, 0)
            leg_btn.scale_on_focus = false
            leg_btn.clickoffset = Vector3(0, 0, 0)
            if s.hidden then
                leg_btn:SetImageNormalColour(0.10, 0.10, 0.10, 0.35)
                leg_btn:SetImageFocusColour(0.20, 0.19, 0.16, 0.65)
                leg_btn:SetHoverText("点击显示 " .. tostring(s.name) .. " 曲线", { offset_y = 26 })
            else
                leg_btn:SetImageNormalColour(0.16, 0.14, 0.12, 0.65)
                leg_btn:SetImageFocusColour(0.28, 0.24, 0.18, 0.85)
                leg_btn:SetHoverText("点击隐藏 " .. tostring(s.name) .. " 曲线", { offset_y = 26 })
            end
            leg_btn:SetOnClick(function()
                self:ToggleSeries(s.name)
            end)

            local swatch = leg_btn:AddChild(Image("images/global.xml", "square.tex"))
            swatch:SetSize(9, 9)
            swatch:SetPosition(-34, 0, 0)
            if s.hidden then
                swatch:SetTint(0.45, 0.45, 0.45, 0.5)
            else
                swatch:SetTint(s.color[1], s.color[2], s.color[3], 1)
            end
            swatch:SetClickable(false)

            local ltxt = leg_btn:AddChild(Text(BODYTEXTFONT, 14, tostring(s.name)))
            ltxt:SetHAlign(ANCHOR_LEFT)
            ltxt:SetRegionSize(64, 18)
            ltxt:SetPosition(8, 0, 0)
            if s.hidden then
                ltxt:SetColour(0.52, 0.52, 0.52, 0.75)
            else
                ltxt:SetColour(0.94, 0.92, 0.88, 1)
            end

            legend_x = legend_x + 92
        end
    end
end

return LineChart
