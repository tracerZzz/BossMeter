-- scripts/bossmeter/ui/hud_indicator.lua
-- Compact, draggable Boss icon + REC badge shown during active Boss fights, with persisted position.

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local Text = require "widgets/text"

local NativeAssets = require("bossmeter/ui/native_assets")
local I18n = require("bossmeter/core/i18n")

local POS_STORAGE_KEY = "bossmeter_hud_indicator_pos"

local HudIndicator = Class(Widget, function(self)
    Widget._ctor(self, "BossMeterHudIndicator")

    self.dragging = false
    self.drag_start_mouse = nil
    self.drag_start_pos = nil
    self.move_handler = nil
    self.default_pos = { x = -120, y = -90 }

    -- Compact official Scrapbook Boss icon with hand-drawn circular frame (48x48)
    self.boss_badge = self:AddChild(NativeAssets.CreateBossIconBadge(nil, 48))

    -- Small REC badge pinned to top-right corner of the Boss icon
    self.rec_bg = self:AddChild(Image("images/global.xml", "square.tex"))
    self.rec_bg:SetSize(34, 15)
    self.rec_bg:SetPosition(18, 20, 0)
    self.rec_bg:SetTint(0.12, 0.04, 0.04, 0.88)

    self.dot = self:AddChild(Image("images/global.xml", "square.tex"))
    self.dot:SetSize(6, 6)
    self.dot:SetPosition(6, 20, 0)
    self.dot:SetTint(0.96, 0.24, 0.20, 1)

    self.rec_txt = self:AddChild(Text(HEADERFONT, 11, "REC"))
    self.rec_txt:SetPosition(22, 20, 0)
    self.rec_txt:SetColour(1, 0.88, 0.84, 1)

    self:SetHoverText(I18n.T("hud_hover_default"), { offset_y = -42 })
    self:Hide()
end)

function HudIndicator:SetDefaultPosition(x, y)
    self.default_pos = { x = x or 0, y = y or 0 }
    self:SetPosition(self.default_pos.x, self.default_pos.y, 0)
end

function HudIndicator:ResetToDefaultPosition()
    self:SetPosition(self.default_pos.x, self.default_pos.y, 0)
    if TheSim and TheSim.SetPersistentString then
        TheSim:SetPersistentString(POS_STORAGE_KEY, "", false)
    end
end

function HudIndicator:LoadSavedPosition()
    if not (TheSim and TheSim.GetPersistentString) then
        return
    end
    TheSim:GetPersistentString(POS_STORAGE_KEY, function(load_success, str)
        if load_success and type(str) == "string" then
            local x, y = str:match("^([%-%.%d]+),([%-%.%d]+)$")
            x, y = tonumber(x), tonumber(y)
            if x and y then
                self:SetPosition(x, y, 0)
            end
        end
    end)
end

function HudIndicator:SaveCurrentPosition()
    if not (TheSim and TheSim.SetPersistentString) then
        return
    end
    local pos = self:GetPosition()
    if pos then
        TheSim:SetPersistentString(POS_STORAGE_KEY, string.format("%.1f,%.1f", pos.x, pos.y), false)
    end
end

function HudIndicator:StartDrag(mx, my)
    if self.dragging then
        return
    end
    self.dragging = true
    self.drag_start_mouse = { x = mx, y = my }
    local pos = self:GetPosition()
    self.drag_start_pos = { x = pos.x, y = pos.y }
    self.boss_badge:SetScale(1.08)

    if TheInput and TheInput.AddMoveHandler then
        self.move_handler = TheInput:AddMoveHandler(function(x, y)
            if not self.dragging then
                return
            end
            local sx, sy = 1, 1
            if TheSim and TheSim.GetScreenSize and RESOLUTION_X and RESOLUTION_Y then
                local sw, sh = TheSim:GetScreenSize()
                if sw and sh and sw > 0 and sh > 0 then
                    local scale = math.min(sw / RESOLUTION_X, sh / RESOLUTION_Y)
                    if scale > 0 then
                        sx, sy = scale, scale
                    end
                end
            end
            local dx = (x - self.drag_start_mouse.x) / sx
            local dy = (y - self.drag_start_mouse.y) / sy
            self:SetPosition(self.drag_start_pos.x + dx, self.drag_start_pos.y + dy, 0)
        end)
    end
end

function HudIndicator:StopDrag()
    if not self.dragging then
        return
    end
    self.dragging = false
    self.boss_badge:SetScale(1.0)
    if self.move_handler then
        self.move_handler:Remove()
        self.move_handler = nil
    end
    self:SaveCurrentPosition()
end

function HudIndicator:OnMouseButton(button, down, x, y)
    if button == MOUSEBUTTON_LEFT then
        if down then
            self:StartDrag(x, y)
            return true
        elseif self.dragging then
            self:StopDrag()
            return true
        end
    elseif button == MOUSEBUTTON_RIGHT and down then
        self:ResetToDefaultPosition()
        return true
    end
    return HudIndicator._base.OnMouseButton(self, button, down, x, y)
end

function HudIndicator:OnKill()
    self:StopDrag()
    HudIndicator._base.OnKill(self)
end

function HudIndicator:SetRecording(boss_name, boss_prefab)
    if boss_name and boss_name ~= "" then
        local display_name = NativeAssets.ResolveBossDisplayName(boss_prefab, boss_name)
        self.boss_badge:SetBoss(boss_prefab)
        self:SetHoverText(I18n.T("hud_hover_boss", tostring(display_name)), { offset_y = -42 })
        self:Show()
    else
        self:StopDrag()
        self:Hide()
    end
end

return HudIndicator
