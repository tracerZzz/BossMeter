-- modmain.lua
-- Entry point for the BossMeter DST mod.

local Collector = require("bossmeter/core/collector")
local MetricsInit = require("bossmeter/metrics/init")
local Sync = require("bossmeter/net/sync")
local ClientPrefs = require("bossmeter/core/client_prefs")
local I18n = require("bossmeter/core/i18n")

local config = {
    language = GetModConfigData("language") or "auto",
    hud_indicator = GetModConfigData("hud_indicator") ~= false,
    toggle_key = GetModConfigData("toggle_key") or "KEY_K",
    hud_position = GetModConfigData("hud_position") or "top_right",
    history_limit = GetModConfigData("history_limit") or 50,
    combat_timeout = GetModConfigData("combat_timeout") or 30,
    include_minibosses = GetModConfigData("include_minibosses") ~= false,
    chat_notices = GetModConfigData("chat_notices") ~= false,
}

I18n.SetLanguage(config.language)

-- Initialize core collector & built-in metrics
local collector = Collector.New()
MetricsInit.RegisterBuiltins(collector)

-- Expose public API for external mods
GLOBAL.BossMeter = {
    VERSION = "1.0.0",
    RegisterMetric = function(id, def)
        if type(def) == "table" and def.is_custom == nil then
            def.is_custom = true
        end
        return collector:RegisterMetric(id, def)
    end,
    Record = function(metric_id, boss_id, player_id, player_name, value, source_name, timestamp, player_prefab)
        return collector:Record(metric_id, boss_id, player_id, player_name, value, source_name, timestamp, player_prefab)
    end,
    StartBossSession = function(boss_id, boss_prefab, boss_name, start_time, boss_max_hp)
        return collector:StartBossSession(boss_id, boss_prefab, boss_name, start_time, boss_max_hp)
    end,
    EndBossSession = function(boss_id, end_time, outcome)
        return collector:EndBossSession(boss_id, end_time, outcome)
    end,
    GetActiveSessions = function()
        return collector:GetActiveSessions()
    end,
}

-- Initialize client store & ModRPC sync
local client_store = Sync.NewClientStore(config.history_limit)
Sync.Setup(env, collector, client_store, config)

GLOBAL.BossMeter.GetHistoryLimit = function()
    return client_store.limit
end

-- Local UI testing helper (lazy-loads mock_data only when explicitly invoked in Local console).
GLOBAL.BossMeter.SeedMockReports = function(count, player_count)
    local MockData = require("bossmeter/core/mock_data")
    local target_count = count or 4
    local reports = MockData.GenerateReports(target_count, player_count)
    for _, summary in ipairs(reports) do
        Sync.AddReport(client_store, summary, false)
    end
    return #client_store.reports
end

-- Attach server-side Boss & Player collectors
if GLOBAL.TheNet and GLOBAL.TheNet:GetIsServer() then
    MetricsInit.AttachServerHooks(env, collector, config)
    local SurvivalCollector = require("bossmeter/metrics/survival")
    local SupportCollector = require("bossmeter/metrics/support")
    local ResourceCollector = require("bossmeter/metrics/resource")
    GLOBAL.BossMeter._Debug = {
        AttachPlayer = function(player)
            if not player then return end
            SurvivalCollector.AttachPlayer(player, collector)
            SupportCollector.AttachPlayer(player, collector)
            ResourceCollector.AttachPlayer(player, collector)
        end,
        GetCollector = function()
            return collector
        end,
        GetServerReports = function()
            return (client_store._server_store and client_store._server_store.reports) or {}
        end,
    }
end

-- Attach client-side HUD indicator, local preferences, chat notices & post-combat review panel
if not (GLOBAL.TheNet and GLOBAL.TheNet:IsDedicated()) then
    local HudIndicator = require("bossmeter/ui/hud_indicator")
    local ReviewPanel = require("bossmeter/ui/review_panel")
    local NativeAssets = require("bossmeter/ui/native_assets")

    local client_prefs = ClientPrefs.New(config)
    I18n.SetLanguage(client_prefs:Get("language"))
    client_prefs:Load()

    local function format_duration(sec)
        local s = math.floor(sec or 0)
        return string.format("%02d:%02d", math.floor(s / 60), s % 60)
    end

    local function push_local_chat_notice(msg)
        if not client_prefs:Get("chat_notices") or type(msg) ~= "string" or msg == "" then
            return
        end
        local chat = GLOBAL.rawget(GLOBAL, "ChatHistory")
        if chat and chat.OnSystemMessage then
            chat:OnSystemMessage(msg)
        end
    end

    local HUD_PRESETS = {
        top_right    = { h = GLOBAL.ANCHOR_RIGHT,  v = GLOBAL.ANCHOR_TOP,    x = -210, y = -72 },
        top_left     = { h = GLOBAL.ANCHOR_LEFT,   v = GLOBAL.ANCHOR_TOP,    x = 76,   y = -72 },
        bottom_right = { h = GLOBAL.ANCHOR_RIGHT,  v = GLOBAL.ANCHOR_BOTTOM, x = -210, y = 110 },
        bottom_left  = { h = GLOBAL.ANCHOR_LEFT,   v = GLOBAL.ANCHOR_BOTTOM, x = 76,   y = 110 },
        top_center   = { h = GLOBAL.ANCHOR_MIDDLE, v = GLOBAL.ANCHOR_TOP,    x = 0,    y = -62 },
    }

    AddClassPostConstruct("widgets/controls", function(controls)
        if not controls then
            return
        end

        local preset = HUD_PRESETS[config.hud_position] or HUD_PRESETS.top_right
        local indicator = controls:AddChild(HudIndicator())
        indicator:SetScaleMode(GLOBAL.SCALEMODE_PROPORTIONAL)
        indicator:SetHAnchor(preset.h)
        indicator:SetVAnchor(preset.v)
        indicator:SetDefaultPosition(preset.x, preset.y)
        indicator:LoadSavedPosition()

        local pending_detail_reqs = {}
        client_store.request_detail = function(report_id)
            if not report_id then
                return
            end
            local now = (GLOBAL.GetTime and GLOBAL.GetTime()) or 0
            local last = pending_detail_reqs[report_id]
            if last and (now - last) < 5 then
                return
            end
            pending_detail_reqs[report_id] = now
            Sync.RequestReportDetail(env, report_id)
        end

        local review_panel = controls:AddChild(ReviewPanel(client_store, client_prefs))
        controls._bossmeter_review_panel = review_panel
        review_panel:SetScaleMode(GLOBAL.SCALEMODE_PROPORTIONAL)
        review_panel:SetHAnchor(GLOBAL.ANCHOR_MIDDLE)
        review_panel:SetVAnchor(GLOBAL.ANCHOR_MIDDLE)
        review_panel:SetPosition(0, 0, 0)

        local function refresh_hud_indicator()
            if client_prefs:Get("hud_indicator") and client_store.active_boss_name then
                indicator:SetRecording(client_store.active_boss_name, client_store.active_boss_prefab)
            else
                indicator:SetRecording(nil, nil)
            end
        end

        table.insert(client_store.on_state_callbacks, function(state, boss_name, store, meta)
            refresh_hud_indicator()
            if meta and meta.raw_state == "start" and meta.is_new then
                local bname = NativeAssets.ResolveBossDisplayName(meta.boss_prefab, meta.boss_name)
                push_local_chat_notice(I18n.T("chat_start", tostring(bname)))
            end
        end)

        table.insert(client_store.on_report_callbacks, function(summary, _, is_live)
            if is_live and type(summary) == "table" and not summary._is_summary_only then
                local bname = NativeAssets.ResolveBossDisplayName(summary.boss_prefab, summary.boss_name)
                local outcome_str = I18n.OutcomeLabel(summary.outcome)
                local total_dmg = (summary.metrics and summary.metrics["damage_total"] and summary.metrics["damage_total"].grand_total) or 0
                local key_label = ClientPrefs.FormatHotkeyLabel(client_prefs:Get("toggle_key"))
                push_local_chat_notice(I18n.T(
                    "chat_end",
                    tostring(bname),
                    outcome_str,
                    format_duration(summary.duration),
                    total_dmg,
                    key_label
                ))
            end
            if review_panel:IsVisible() then
                review_panel:Refresh()
            end
        end)

        table.insert(client_store.on_limit_callbacks, function()
            if review_panel:IsVisible() then
                review_panel:Refresh()
            end
        end)

        local toggle_key_handler = nil
        local function bind_toggle_hotkey()
            if toggle_key_handler then
                toggle_key_handler:Remove()
                toggle_key_handler = nil
            end
            local key_name = client_prefs:Get("toggle_key")
            local key_code = GLOBAL[key_name] or GLOBAL.KEY_K
            toggle_key_handler = GLOBAL.TheInput:AddKeyUpHandler(key_code, function()
                if review_panel.IsKeyCaptureBlocked and review_panel:IsKeyCaptureBlocked() then
                    return
                end
                if GLOBAL.TheFrontEnd and GLOBAL.TheFrontEnd.textProcessorWidget ~= nil then
                    return
                end
                local screen = GLOBAL.TheFrontEnd and GLOBAL.TheFrontEnd:GetActiveScreen()
                if not screen or screen.name ~= "HUD" then
                    return
                end
                review_panel:Toggle()
            end)
        end

        client_prefs:OnChange(function(changed_key)
            if changed_key == "language" or changed_key == "*" then
                I18n.SetLanguage(client_prefs:Get("language"))
                if review_panel:IsVisible() then
                    review_panel:Refresh()
                end
            end
            if changed_key == "toggle_key" or changed_key == "*" then
                bind_toggle_hotkey()
            end
            if changed_key == "hud_indicator" or changed_key == "*" then
                refresh_hud_indicator()
            end
        end)

        bind_toggle_hotkey()
        Sync.RequestHistorySync(env, client_store)

        -- Left/Right arrow keys switch primary tabs (and flip History pages); Up/Down switch metrics in Timeline view
        local function handle_panel_nav(method_name, dir)
            if GLOBAL.TheFrontEnd and GLOBAL.TheFrontEnd.textProcessorWidget ~= nil then
                return
            end
            local screen = GLOBAL.TheFrontEnd and GLOBAL.TheFrontEnd:GetActiveScreen()
            if not screen or screen.name ~= "HUD" then
                return
            end
            if review_panel:IsVisible() and review_panel.focus and review_panel[method_name] then
                review_panel[method_name](review_panel, dir)
            end
        end
        GLOBAL.TheInput:AddKeyUpHandler(GLOBAL.KEY_LEFT,  function() handle_panel_nav("OnNavigateHorizontal", -1) end)
        GLOBAL.TheInput:AddKeyUpHandler(GLOBAL.KEY_RIGHT, function() handle_panel_nav("OnNavigateHorizontal",  1) end)
        GLOBAL.TheInput:AddKeyUpHandler(GLOBAL.KEY_UP,    function() handle_panel_nav("OnNavigateVertical",   -1) end)
        GLOBAL.TheInput:AddKeyUpHandler(GLOBAL.KEY_DOWN,  function() handle_panel_nav("OnNavigateVertical",    1) end)
    end)

    AddClassPostConstruct("screens/playerhud", function(hud)
        if not hud then
            return
        end
        local orig_oncontrol = hud.OnControl
        hud.OnControl = function(self, control, down, ...)
            if control == GLOBAL.CONTROL_PAUSE and not down then
                local panel = self.controls and self.controls._bossmeter_review_panel
                if panel and panel:IsVisible() then
                    if panel.IsKeyCaptureBlocked and panel:IsKeyCaptureBlocked() then
                        return true
                    end
                    if panel.prefs_popup and panel.prefs_popup:IsVisible() then
                        panel:ClosePrefsPopup()
                        return true
                    end
                    panel:Hide()
                    return true
                end
            end
            if orig_oncontrol then
                return orig_oncontrol(self, control, down, ...)
            end
            return false
        end
    end)
end
