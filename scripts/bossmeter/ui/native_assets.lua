-- scripts/bossmeter/ui/native_assets.lua
-- Helpers to resolve official DST Scrapbook Boss icons, attribute icons, localized names, and native square frames.

local Widget = require "widgets/widget"
local Image = require "widgets/image"

local NativeAssets = {}

local scrapbook_data_loaded = false
local scrapbook_data = nil

local function get_scrapbook_data()
    if not scrapbook_data_loaded then
        scrapbook_data_loaded = true
        local ok, data = pcall(require, "screens/redux/scrapbookdata")
        if ok and type(data) == "table" then
            scrapbook_data = data
        end
    end
    return scrapbook_data
end

--- Resolve official DST Scrapbook atlas and texture for a Boss prefab.
-- @param boss_prefab string|nil
-- @return string|nil atlas, string|nil tex
function NativeAssets.ResolveBossIcon(boss_prefab)
    local get_atlas = rawget(_G, "GetScrapbookIconAtlas")
    if type(get_atlas) ~= "function" then
        return nil, nil
    end
    if type(boss_prefab) == "string" and boss_prefab ~= "" then
        local data = get_scrapbook_data()
        local entry = data and data[boss_prefab]
        local tex = (entry and entry.tex) or (boss_prefab .. ".tex")
        local ok, atlas = pcall(get_atlas, tex)
        if ok and atlas then
            return atlas, tex
        end
    end
    local ok, unknown_atlas = pcall(get_atlas, "unknown.tex")
    if ok and unknown_atlas then
        return unknown_atlas, "unknown.tex"
    end
    return nil, nil
end

--- Resolve official DST Scrapbook attribute icon (e.g. "icon_damage.tex", "icon_health.tex", "icon_armor.tex").
function NativeAssets.ResolveScrapbookIcon(tex_name)
    local get_atlas = rawget(_G, "GetScrapbookIconAtlas")
    if type(get_atlas) ~= "function" or type(tex_name) ~= "string" or tex_name == "" then
        return nil, nil
    end
    local ok, atlas = pcall(get_atlas, tex_name)
    if ok and atlas then
        return atlas, tex_name
    end
    return nil, nil
end

--- Resolve localized official Boss display name via STRINGS.NAMES when available.
function NativeAssets.ResolveBossDisplayName(boss_prefab, fallback_name)
    local strings = rawget(_G, "STRINGS")
    if strings and strings.NAMES and type(boss_prefab) == "string" and boss_prefab ~= "" then
        local localized = strings.NAMES[string.upper(boss_prefab)]
        if type(localized) == "string" and localized ~= "" then
            return localized
        end
    end
    return fallback_name or boss_prefab or "Boss"
end

--- Create a square framed Boss portrait badge matching DST's square Scrapbook Boss icons.
function NativeAssets.CreateBossIconBadge(boss_prefab, size)
    local badge_size = size or 56
    local root = Widget("BossIconBadge")

    -- Subtle gold square outer trim
    local border = root:AddChild(Image("images/global.xml", "square.tex"))
    border:SetSize(badge_size + 4, badge_size + 4)
    border:SetTint(0.80, 0.68, 0.40, 0.90)
    root.border = border

    -- Native DST square inventory slot frame (matches square Scrapbook art seamlessly)
    local slot_bg = root:AddChild(Image("images/hud.xml", "inv_slot.tex"))
    slot_bg:ScaleToSize(badge_size, badge_size)
    root.slot_bg = slot_bg

    local icon = root:AddChild(Image("images/global.xml", "square.tex"))
    icon:Hide()
    root.icon = icon

    function root:SetBoss(prefab)
        local atlas, tex = NativeAssets.ResolveBossIcon(prefab)
        if atlas and tex then
            self.icon:SetTexture(atlas, tex)
            self.icon:ScaleToSize(badge_size * 0.86, badge_size * 0.86)
            self.icon:Show()
        else
            self.icon:Hide()
        end
    end

    root:SetBoss(boss_prefab)
    return root
end

--- Create an official Scrapbook attribute icon Image widget with optional tint.
function NativeAssets.CreateStatIcon(tex_name, size, tint)
    local icon_size = size or 24
    local atlas, tex = NativeAssets.ResolveScrapbookIcon(tex_name)
    local img
    if atlas and tex then
        img = Image(atlas, tex)
    else
        img = Image("images/global.xml", "square.tex")
    end
    img:ScaleToSize(icon_size, icon_size)
    if tint then
        img:SetTint(tint[1], tint[2], tint[3], tint[4] or 1)
    end
    return img
end

--- Create a DST Tab-screen style hand-drawn horizontal divider line.
function NativeAssets.CreateDivider(width, tint)
    local line = Image("images/scoreboard.xml", "white_line.tex")
    line:ScaleToSize(width or 800, 3)
    if tint then
        line:SetTint(tint[1], tint[2], tint[3], tint[4] or 0.75)
    else
        line:SetTint(0.78, 0.67, 0.44, 0.65)
    end
    return line
end

return NativeAssets
