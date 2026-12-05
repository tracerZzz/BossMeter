-- scripts/bossmeter/ui/charts/line_chart.lua
-- Interactive multi-series timeline LineChart Widget:
--   * In-game DST clock X-axis ("第X天 HH:MM", 1 game day = 480 real seconds)
--   * Clickable legend chips to toggle individual player curves
--   * Interactive mouse-hover vertical scrub slices showing crosshair, active points,
--     and a floating tooltip card with exact timestamp values & cumulative totals

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local ImageButton = require "widgets/imagebutton"
local Text = require "widgets/text"
local I18n = require("bossmeter/core/i18n")

local DEFAULT_PALETTE = {
    { 0.92, 0.40, 0.34, 1 },
    { 0.36, 0.70, 0.96, 1 },
    { 0.42, 0.84, 0.50, 1 },
    { 0.96, 0.74, 0.30, 1 },
    { 0.76, 0.52, 0.94, 1 },
    { 0.35, 0.86, 0.86, 1 },
    { 0.96, 0.56, 0.74, 1 },
    { 0.74, 0.88, 0.42, 1 },
}

local DST_DAY_SECONDS = 480 -- TUNING.TOTAL_DAY_TIME (16 segments * 30s)
local DEFAULT_BIN_SECONDS = 5
local MAX_BINS = 60

local function format_elapsed(sec)
    local s = math.max(0, math.floor(sec or 0))
    return string.format("%02d:%02d", math.floor(s / 60), s % 60)
end

local function format_num_short(val)
    if not val or val == 0 then
        return "0"
    end
    if val >= 10000 then
        return string.format("%.1fk", val / 1000)
    end
    return string.format("%.0f", val)
end

--- Format an offset in combat seconds as DST in-game time ("第12天 07:30") or elapsed fallback ("01:15").
local function format_game_time(offset_sec, time_meta, compact)
    local sec = math.max(0, offset_sec or 0)
    local start_day = time_meta and tonumber(time_meta.start_day)
    if start_day then
        local day_len = (time_meta and tonumber(time_meta.day_seconds)) or DST_DAY_SECONDS
        local start_frac = (time_meta and tonumber(time_meta.start_day_time)) or 0
        local total_days = (start_day - 1) + start_frac + (sec / day_len)
        local day_num = math.floor(total_days) + 1
        local frac = total_days - math.floor(total_days)
        local total_mins = math.floor(frac * 24 * 60 + 0.5)
        if total_mins >= 24 * 60 then
            total_mins = total_mins - 24 * 60
            day_num = day_num + 1
        end
        local hh = math.floor(total_mins / 60)
        local mm = total_mins % 60
        if compact then
            return string.format("D%d %02d:%02d", day_num, hh, mm)
        end
        return I18n.T("chart_time_day", day_num, hh, mm)
    end
    return format_elapsed(sec)
end

--- Compute a clean Y-axis ceiling with ~15% headroom so peak points never touch the top border,
-- returning (nice_max, y_tick_fractions) with crisp, non-duplicate integer tick values.
local function compute_nice_y_axis(raw_max)
    if not raw_max or raw_max <= 0 then
        return 4, { 0.25, 0.5, 0.75, 1.0 }
    end
    if raw_max <= 1 then
        return 2, { 0.5, 1.0 }
    elseif raw_max <= 2 then
        return 3, { 1 / 3, 2 / 3, 1.0 }
    elseif raw_max <= 3 then
        return 4, { 0.25, 0.5, 0.75, 1.0 }
    elseif raw_max <= 6 then
        return 8, { 0.25, 0.5, 0.75, 1.0 }
    elseif raw_max <= 10 then
        return 12, { 0.25, 0.5, 0.75, 1.0 }
    end
    local padded = raw_max * 1.15
    local exp = 10 ^ math.floor(math.log10(padded))
    local frac = padded / exp
    local nice_frac
    if frac <= 1.2 then
        nice_frac = 1.2
    elseif frac <= 1.6 then
        nice_frac = 1.6
    elseif frac <= 2.0 then
        nice_frac = 2.0
    elseif frac <= 2.4 then
        nice_frac = 2.4
    elseif frac <= 3.2 then
        nice_frac = 3.2
    elseif frac <= 4.0 then
        nice_frac = 4.0
    elseif frac <= 5.0 then
        nice_frac = 5.0
    elseif frac <= 6.0 then
        nice_frac = 6.0
    elseif frac <= 8.0 then
        nice_frac = 8.0
    else
        nice_frac = 10.0
    end
    return nice_frac * exp, { 0.25, 0.5, 0.75, 1.0 }
end

--- Choose a clean bin width in seconds (default 5s; scales to clean multiples of 5s for very long fights).
local function choose_bin_seconds(total_seconds)
    local dur = math.max(1, math.ceil(total_seconds or 1))
    if dur < 6 then
        return 1
    end
    local candidates = { 5, 10, 15, 20, 30, 60, 120 }
    for _, step in ipairs(candidates) do
        if math.ceil(dur / step) <= MAX_BINS then
            return step
        end
    end
    return math.ceil(dur / MAX_BINS / 5) * 5
end

--- Choose a clean X-axis major label interval (multiples of bin_sec / 5s) so labels never overlap.
local function choose_label_step_seconds(span_sec, bin_sec)
    local base = math.max(bin_sec or DEFAULT_BIN_SECONDS, DEFAULT_BIN_SECONDS)
    if span_sec <= 0 then
        return base
    end
    local max_labels = 6
    local candidates = { 5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240, 300, 600 }
    for _, step in ipairs(candidates) do
        if step >= base and (step % base == 0) and (span_sec / step) <= max_labels then
            return step
        end
    end
    return math.ceil((span_sec / max_labels) / base) * base
end

--- Aggregate raw per-second bucket array by fixed `bin_sec` intervals (default 5s),
-- returning bin-sum values and cumulative running sums up to each bin.
local function bin_series_by_interval(raw_values, bin_sec, num_bins, src_bucket_sec)
    local n = #(raw_values or {})
    if n == 0 or num_bins <= 0 then
        return {}, {}
    end
    local step = math.max(1, math.floor((bin_sec / (src_bucket_sec or 1)) + 0.5))
    local vals = {}
    local cums = {}
    local running = 0
    for i = 1, num_bins do
        local s_idx = (i - 1) * step + 1
        local e_idx = math.min(n, i * step)
        local bsum = 0
        if s_idx <= n then
            for j = s_idx, e_idx do
                bsum = bsum + (raw_values[j] or 0)
            end
        end
        running = running + bsum
        vals[i] = bsum
        cums[i] = running
    end
    return vals, cums
end

local LineChart = Class(Widget, function(self, width, height)
    Widget._ctor(self, "BossMeterLineChart")
    self.width = width or 640
    self.height = height or 320
    self.hidden_series = {}
    self._series_list = {}
    self._duration = 0
    self._time_meta = nil
    self._unit = ""
    self._hover_owner = nil

    self.canvas = self:AddChild(Widget("Canvas"))
    self.hover_overlay = self:AddChild(Widget("HoverOverlay"))
    self.hover_overlay:SetClickable(false)

    self.empty_text = self:AddChild(Text(BODYTEXTFONT, 19, I18n.T("chart_empty")))
    self.empty_text:SetColour(0.74, 0.72, 0.68, 0.85)
    self.empty_text:SetClickable(false)
    self.empty_text:Hide()
end)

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

function LineChart:ClearHover(owner)
    if owner ~= nil and self._hover_owner ~= owner then
        return
    end
    self._hover_owner = nil
    if self.hover_overlay then
        self.hover_overlay:KillAllChildren()
    end
end

function LineChart:SetData(series_list, duration, time_meta, unit, pause_gaps, bucket_seconds)
    self._series_list = series_list or {}
    self._duration = duration or 0
    self._time_meta = time_meta
    self._unit = unit or ""
    self._pause_gaps = pause_gaps
    self._bucket_seconds = bucket_seconds or 1
    self:ClearHover()
    self:Redraw()
end

function LineChart:ShowHoverAt(owner, bin_idx, num_bins, bin_sec, sampled, max_val, origin_x, origin_y, plot_w, plot_h, dur)
    self._hover_owner = owner
    self.hover_overlay:KillAllChildren()

    local frac = (num_bins > 1) and ((bin_idx - 1) / (num_bins - 1)) or 0
    local cx = origin_x + frac * plot_w
    local start_sec = (bin_idx - 1) * bin_sec
    local end_sec = math.min(math.max(dur, start_sec + bin_sec), bin_idx * bin_sec)

    -- Vertical crosshair line
    local vline = self.hover_overlay:AddChild(Image("images/global.xml", "square.tex"))
    vline:SetSize(1.5, plot_h)
    vline:SetPosition(cx, origin_y + plot_h / 2, 0)
    vline:SetTint(0.98, 0.86, 0.42, 0.85)
    vline:SetClickable(false)

    -- Active curve dots & collect rows for floating card
    local rows = {}
    for _, s in ipairs(sampled) do
        if not s.hidden then
            local v = s.values[bin_idx] or 0
            local cum = s.cums[bin_idx] or 0
            local py = origin_y + (v / max_val) * plot_h

            local halo = self.hover_overlay:AddChild(Image("images/global.xml", "square.tex"))
            halo:SetSize(8, 8)
            halo:SetPosition(cx, py, 0)
            halo:SetTint(1, 1, 1, 0.90)
            halo:SetClickable(false)

            local dot = self.hover_overlay:AddChild(Image("images/global.xml", "square.tex"))
            dot:SetSize(6, 6)
            dot:SetPosition(cx, py, 0)
            dot:SetTint(s.color[1], s.color[2], s.color[3], 1)
            dot:SetClickable(false)

            table.insert(rows, {
                name = s.name,
                val = v,
                cum = cum,
                color = s.color,
            })
        end
    end

    if #rows == 0 then
        return
    end

    table.sort(rows, function(a, b)
        if a.val ~= b.val then return a.val > b.val end
        if a.cum ~= b.cum then return a.cum > b.cum end
        return a.name < b.name
    end)

    local max_rows = math.min(#rows, 8)
    local card_w = 248
    local header_h = 26
    local row_h = 20
    local card_h = header_h + max_rows * row_h + 10

    -- Position card cleanly to right or left of crosshair without clipping outside chart
    local card_x = cx + card_w / 2 + 12
    if card_x + card_w / 2 > origin_x + plot_w then
        card_x = cx - card_w / 2 - 12
    end
    card_x = math.max(origin_x + card_w / 2 + 2, math.min(origin_x + plot_w - card_w / 2 - 2, card_x))
    local card_y = origin_y + plot_h - card_h / 2 - 6
    card_y = math.max(origin_y + card_h / 2 + 4, card_y)

    local card = self.hover_overlay:AddChild(Widget("HoverCard"))
    card:SetPosition(card_x, card_y, 0)

    local rim = card:AddChild(Image("images/global.xml", "square.tex"))
    rim:SetSize(card_w + 3, card_h + 3)
    rim:SetTint(0.84, 0.70, 0.38, 0.92)
    rim:SetClickable(false)

    local bg = card:AddChild(Image("images/global.xml", "square.tex"))
    bg:SetSize(card_w, card_h)
    bg:SetTint(0.07, 0.06, 0.05, 0.94)
    bg:SetClickable(false)

    local top_y = card_h / 2
    local gtime = format_game_time(start_sec, self._time_meta, false)
    local header_str = (self._time_meta and self._time_meta.start_day)
        and string.format("%s (+%s~%s)", gtime, format_elapsed(start_sec), format_elapsed(end_sec))
        or I18n.T("chart_time_elapsed", format_elapsed(start_sec), format_elapsed(end_sec))
    local hdr = card:AddChild(Text(HEADERFONT, 14, header_str))
    hdr:SetHAlign(ANCHOR_LEFT)
    hdr:SetRegionSize(card_w - 16, 18)
    hdr:SetPosition(0, top_y - 13, 0)
    hdr:SetColour(0.98, 0.86, 0.44, 1)
    hdr:SetClickable(false)

    local sep = card:AddChild(Image("images/global.xml", "square.tex"))
    sep:SetSize(card_w - 14, 1)
    sep:SetPosition(0, top_y - header_h + 1, 0)
    sep:SetTint(0.76, 0.66, 0.42, 0.45)
    sep:SetClickable(false)

    local unit_suffix = (self._unit and self._unit ~= "") and (" " .. self._unit) or ""
    for i = 1, max_rows do
        local item = rows[i]
        local ry = top_y - header_h - 4 - (i - 0.5) * row_h

        local sw = card:AddChild(Image("images/global.xml", "square.tex"))
        sw:SetSize(7, 7)
        sw:SetPosition(-card_w / 2 + 12, ry, 0)
        sw:SetTint(item.color[1], item.color[2], item.color[3], 1)
        sw:SetClickable(false)

        local nt = card:AddChild(Text(BODYTEXTFONT, 13, tostring(item.name)))
        nt:SetHAlign(ANCHOR_LEFT)
        nt:SetRegionSize(86, 18)
        nt:SetPosition(-card_w / 2 + 64, ry, 0)
        nt:SetColour(0.95, 0.93, 0.88, 1)
        nt:SetClickable(false)

        local val_str = I18n.T("chart_cum_fmt", format_num_short(item.val), unit_suffix,
            format_num_short(item.cum))
        local vt = card:AddChild(Text(BODYTEXTFONT, 13, val_str))
        vt:SetHAlign(ANCHOR_RIGHT)
        vt:SetRegionSize(118, 18)
        vt:SetPosition(card_w / 2 - 67, ry, 0)
        vt:SetColour(item.color[1], item.color[2], item.color[3], 1)
        vt:SetClickable(false)
    end

    card:SetClickable(false)
    self.hover_overlay:SetClickable(false)
    self.hover_overlay:MoveToFront()
end

function LineChart:Redraw()
    self.canvas:KillAllChildren()
    self:ClearHover()

    local series_list = self._series_list
    if not series_list or #series_list == 0 then
        self.empty_text:Show()
        return
    end
    self.empty_text:Hide()

    local col_w = 96
    local pad_left = 48
    local pad_right = 18
    local plot_w = self.width - pad_left - pad_right
    local per_row = math.max(1, math.floor(plot_w / col_w))
    local legend_rows = (#series_list > per_row) and 2 or 1
    local pad_top = (legend_rows == 2) and 54 or 32
    local pad_bottom = 28

    local plot_h = self.height - pad_top - pad_bottom
    local origin_x = -(self.width / 2) + pad_left
    local origin_y = -(self.height / 2) + pad_bottom

    -- Subtle plot area backdrop
    local plot_bg = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
    plot_bg:SetSize(plot_w, plot_h)
    plot_bg:SetPosition(origin_x + plot_w / 2, origin_y + plot_h / 2, 0)
    plot_bg:SetTint(0.04, 0.04, 0.05, 0.48)
    plot_bg:SetClickable(false)

    -- Determine default 5-second X-axis interval & bin all series consistently
    local src_bucket_sec = math.max(1, self._bucket_seconds or 1)
    local raw_len = 0
    for _, s in ipairs(series_list) do
        local n = #(s.values or {})
        if n > raw_len then raw_len = n end
    end
    local raw_sec = raw_len * src_bucket_sec
    local dur = math.max(1, self._duration > 0 and self._duration or raw_sec)
    local total_sec = math.max(raw_sec, math.ceil(dur))
    local bin_sec = math.max(src_bucket_sec, choose_bin_seconds(total_sec))
    local num_bins = math.max(1, math.ceil(total_sec / bin_sec))

    local sampled = {}
    local raw_max_val = 0
    for idx, s in ipairs(series_list) do
        local vals, cums = bin_series_by_interval(s.values or {}, bin_sec, num_bins, src_bucket_sec)
        local is_hidden = self.hidden_series[s.name] == true
        if not is_hidden then
            for _, v in ipairs(vals) do
                if v > raw_max_val then raw_max_val = v end
            end
        end
        sampled[idx] = {
            name = s.name,
            values = vals,
            cums = cums,
            hidden = is_hidden,
            color = s.color or DEFAULT_PALETTE[((idx - 1) % #DEFAULT_PALETTE) + 1],
        }
    end
    local max_val, y_ticks = compute_nice_y_axis(raw_max_val)

    -- Axes
    local x_axis = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
    x_axis:SetSize(plot_w, 1.5)
    x_axis:SetPosition(origin_x + plot_w / 2, origin_y, 0)
    x_axis:SetTint(0.76, 0.68, 0.50, 0.80)
    x_axis:SetClickable(false)

    local y_axis = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
    y_axis:SetSize(1.5, plot_h)
    y_axis:SetPosition(origin_x, origin_y + plot_h / 2, 0)
    y_axis:SetTint(0.76, 0.68, 0.50, 0.80)
    y_axis:SetClickable(false)

    -- Horizontal gridlines
    for _, frac in ipairs(y_ticks) do
        local gy = origin_y + plot_h * frac
        local grid = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
        grid:SetSize(plot_w, 1)
        grid:SetPosition(origin_x + plot_w / 2, gy, 0)
        grid:SetTint(0.55, 0.52, 0.46, (math.abs(frac - 0.5) < 0.05) and 0.30 or 0.18)
        grid:SetClickable(false)

        local y_lbl = self.canvas:AddChild(Text(BODYTEXTFONT, 13, format_num_short(max_val * frac)))
        y_lbl:SetHAlign(ANCHOR_RIGHT)
        y_lbl:SetRegionSize(pad_left - 8, 16)
        y_lbl:SetPosition(origin_x - pad_left / 2, gy, 0)
        y_lbl:SetColour(0.78, 0.76, 0.70, 0.9)
        y_lbl:SetClickable(false)
    end

    -- X-axis ticks aligned to clean 5-second multiples (default 5s sampling interval)
    local span_sec = (num_bins > 1) and ((num_bins - 1) * bin_sec) or bin_sec
    local label_step = choose_label_step_seconds(span_sec, bin_sec)

    -- Subtle minor tick marks along X-axis at every bin_sec (default 5s)
    if num_bins > 1 then
        for b = 1, num_bins do
            local tx = origin_x + ((b - 1) / (num_bins - 1)) * plot_w
            local tick_mark = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
            tick_mark:SetSize(1, 4)
            tick_mark:SetPosition(tx, origin_y - 2, 0)
            tick_mark:SetTint(0.76, 0.68, 0.50, 0.48)
            tick_mark:SetClickable(false)
        end
    end

    -- Major vertical gridlines & time labels at exact 5s multiples
    local tick_secs = { 0 }
    if num_bins > 1 then
        local t = label_step
        while t < span_sec do
            table.insert(tick_secs, t)
            t = t + label_step
        end
        -- Add final endpoint label only if far enough from the last major tick (prevents overlap)
        local last_t = tick_secs[#tick_secs]
        if (span_sec - last_t) >= label_step * 0.65 then
            table.insert(tick_secs, span_sec)
        end
    end

    for _, t_sec in ipairs(tick_secs) do
        local frac = (span_sec > 0) and (t_sec / span_sec) or 0
        local tx = origin_x + plot_w * frac
        if frac > 0 and frac < 1 then
            local vgrid = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
            vgrid:SetSize(1, plot_h)
            vgrid:SetPosition(tx, origin_y + plot_h / 2, 0)
            vgrid:SetTint(0.55, 0.52, 0.46, 0.14)
            vgrid:SetClickable(false)
        end
        local lbl_str = format_game_time(t_sec, self._time_meta, true)
        local t_lbl = self.canvas:AddChild(Text(BODYTEXTFONT, 13, lbl_str))
        if frac <= 0.001 then
            t_lbl:SetHAlign(ANCHOR_LEFT)
            t_lbl:SetRegionSize(90, 16)
            t_lbl:SetPosition(origin_x + 45, origin_y - 14, 0)
        elseif frac >= 0.999 then
            t_lbl:SetHAlign(ANCHOR_RIGHT)
            t_lbl:SetRegionSize(90, 16)
            t_lbl:SetPosition(origin_x + plot_w - 45, origin_y - 14, 0)
        else
            t_lbl:SetHAlign(ANCHOR_MIDDLE)
            t_lbl:SetRegionSize(90, 16)
            t_lbl:SetPosition(tx, origin_y - 14, 0)
        end
        t_lbl:SetColour(0.80, 0.76, 0.66, 0.92)
        t_lbl:SetClickable(false)
    end

    -- Shaded out-of-combat ("脱战") gap bands for resumed timeout sessions
    if self._pause_gaps and span_sec > 0 then
        for _, gap in ipairs(self._pause_gaps) do
            local f1 = math.max(0, math.min(1, (gap.start_offset or 0) / span_sec))
            local f2 = math.max(0, math.min(1, (gap.end_offset or 0) / span_sec))
            if f2 > f1 then
                local gw = math.max(4, (f2 - f1) * plot_w)
                local gx = origin_x + ((f1 + f2) / 2) * plot_w
                local band = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
                band:SetSize(gw, plot_h)
                band:SetPosition(gx, origin_y + plot_h / 2, 0)
                band:SetTint(0.24, 0.28, 0.38, 0.28)
                band:SetClickable(false)
                if gw >= 26 then
                    local glbl = self.canvas:AddChild(Text(BODYTEXTFONT, 11, I18n.T("chart_gap_label")))
                    glbl:SetPosition(gx, origin_y + plot_h - 10, 0)
                    glbl:SetColour(0.72, 0.80, 0.92, 0.88)
                    glbl:SetClickable(false)
                end
            end
        end
    end

    -- Plot visible straight polylines & clickable player legend chips
    for idx, s in ipairs(sampled) do
        if not s.hidden then
            local vals = s.values
            local count = #vals
            if count >= 2 then
                for i = 1, count - 1 do
                    local x1 = origin_x + ((i - 1) / (num_bins - 1)) * plot_w
                    local y1 = origin_y + ((vals[i] or 0) / max_val) * plot_h
                    local x2 = origin_x + (i / (num_bins - 1)) * plot_w
                    local y2 = origin_y + ((vals[i + 1] or 0) / max_val) * plot_h
                    self:DrawSegment(x1, y1, x2, y2, s.color, 2.6)
                end
            elseif count == 1 then
                local dot = self.canvas:AddChild(Image("images/global.xml", "square.tex"))
                dot:SetSize(6, 6)
                dot:SetPosition(origin_x, origin_y + ((vals[1] or 0) / max_val) * plot_h, 0)
                dot:SetTint(s.color[1], s.color[2], s.color[3], 1)
                dot:SetClickable(false)
            end
        end

        local row_idx = math.floor((idx - 1) / per_row)
        if row_idx < 2 then
            local col_idx = (idx - 1) % per_row
            local lx = origin_x + col_w / 2 - 2 + col_idx * col_w
            local ly = origin_y + plot_h + (legend_rows == 2 and (36 - row_idx * 22) or 15)

            local leg_btn = self.canvas:AddChild(ImageButton("images/global.xml", "square.tex"))
            leg_btn.ignore_standard_scaling = true
            leg_btn.scale_on_focus = false
            leg_btn.normal_scale = { 1, 1, 1 }
            leg_btn.focus_scale = { 1, 1, 1 }
            leg_btn:ForceImageSize(col_w - 6, 20)
            leg_btn:SetPosition(lx, ly, 0)
            leg_btn.clickoffset = Vector3(0, -1, 0)
            if s.hidden then
                leg_btn:SetImageNormalColour(0.10, 0.10, 0.10, 0.35)
                leg_btn:SetImageFocusColour(0.22, 0.20, 0.16, 0.72)
                leg_btn:SetHoverText(I18n.T("chart_legend_show", tostring(s.name)), { offset_y = 24 })
            else
                leg_btn:SetImageNormalColour(0.16, 0.14, 0.11, 0.72)
                leg_btn:SetImageFocusColour(0.30, 0.25, 0.16, 0.90)
                leg_btn:SetHoverText(I18n.T("chart_legend_hide", tostring(s.name)), { offset_y = 24 })
            end
            leg_btn:SetOnClick(function()
                self:ToggleSeries(s.name)
            end)

            local swatch = leg_btn:AddChild(Image("images/global.xml", "square.tex"))
            swatch:SetSize(8, 8)
            swatch:SetPosition(-(col_w - 6) / 2 + 9, 0, 0)
            if s.hidden then
                swatch:SetTint(0.45, 0.45, 0.45, 0.5)
            else
                swatch:SetTint(s.color[1], s.color[2], s.color[3], 1)
            end
            swatch:SetClickable(false)

            local ltxt = leg_btn:AddChild(Text(BODYTEXTFONT, 13, tostring(s.name)))
            ltxt:SetHAlign(ANCHOR_LEFT)
            ltxt:SetRegionSize(col_w - 26, 17)
            ltxt:SetPosition(7, 0, 0)
            ltxt:SetClickable(false)
            if s.hidden then
                ltxt:SetColour(0.52, 0.52, 0.52, 0.75)
            else
                ltxt:SetColour(0.94, 0.92, 0.88, 1)
            end
        end
    end

    -- Interactive invisible vertical hover slices aligned directly onto each bin point
    for b = 1, num_bins do
        local px = (num_bins > 1) and (origin_x + ((b - 1) / (num_bins - 1)) * plot_w) or (origin_x + plot_w / 2)
        local step_w = (num_bins > 1) and (plot_w / (num_bins - 1)) or plot_w
        local left_x = math.max(origin_x, px - step_w / 2)
        local right_x = math.min(origin_x + plot_w, px + step_w / 2)
        local sw = math.max(4, right_x - left_x + 0.5)
        local sx = (left_x + right_x) / 2

        local slice = self.canvas:AddChild(ImageButton("images/global.xml", "square.tex"))
        slice.ignore_standard_scaling = true
        slice.scale_on_focus = false
        slice.normal_scale = { 1, 1, 1 }
        slice.focus_scale = { 1, 1, 1 }
        slice:ForceImageSize(sw, plot_h)
        slice:SetPosition(sx, origin_y + plot_h / 2, 0)
        slice.clickoffset = Vector3(0, 0, 0)
        slice:SetImageNormalColour(0, 0, 0, 0)
        slice:SetImageFocusColour(0, 0, 0, 0)
        slice:SetOnGainFocus(function()
            self:ShowHoverAt(slice, b, num_bins, bin_sec, sampled, max_val, origin_x, origin_y, plot_w, plot_h, dur)
        end)
        slice:SetOnLoseFocus(function()
            self:ClearHover(slice)
        end)
    end
end

return LineChart
