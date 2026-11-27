-- scripts/bossmeter/ui/native_assets.lua
-- Helpers to resolve official DST Scrapbook Boss icons, inventory item logos,
-- attribute icons, localized names, and native square frames.

local Widget = require "widgets/widget"
local Image = require "widgets/image"

local NativeAssets = {}

local scrapbook_data_loaded = false
local scrapbook_data = nil
local reverse_name_index = nil

-- Fallback alias map for common Chinese/English display names, environmental causes, and mock sources
local SOURCE_ALIASES = {
    -- Environmental causes -> Scrapbook attribute icons
    ["火焰"] = "icon_burnable.tex",
    ["严寒"] = "icon_cold.tex",
    ["过热"] = "icon_heat.tex",
    ["饥饿"] = "icon_hunger.tex",
    ["黑暗"] = "icon_sanity.tex",
    ["自然恢复"] = "icon_health.tex",
    -- Common weapons & skills
    ["火腿棒"] = "hambat",
    ["暗影剑"] = "nightsword",
    ["亮茄剑"] = "sword_lunarplant",
    ["奔雷矛"] = "spear_wathgrithr_lightning",
    ["战斗长矛"] = "spear_wathgrithr",
    ["长矛"] = "spear",
    ["触手尖刺"] = "tentaclespike",
    ["阿比盖尔"] = "abigail",
    ["警告表"] = "pocketwatch_weapon",
    ["暗影决斗者"] = "shadowduelist",
    ["触手书"] = "book_tentacles",
    ["火魔杖"] = "firestaff",
    ["冰魔杖"] = "icestaff",
    ["露西斧"] = "lucy",
    ["灵魂跳跃"] = "wortox_soul",
    ["灵魂治愈"] = "wortox_soul",
    ["鹿人变身"] = "wereitem_moose",
    -- Common armors
    ["橄榄球头盔"] = "footballhat",
    ["木甲"] = "armorwood",
    ["铥矿甲"] = "armorruins",
    ["铥矿皇冠"] = "ruinshat",
    ["大理石甲"] = "armormarble",
    ["骨头盔甲"] = "armorskeleton",
    ["暗影甲"] = "armor_sanity",
    ["鳞甲"] = "armordragonfly",
    ["绝望石盔甲"] = "armordreadstone",
    ["亮茄盔甲"] = "armor_lunarplant",
    ["虚空长袍"] = "armor_voidcloth",
    -- Common foods & healing items
    ["波兰水饺"] = "perogies",
    ["饺子"] = "perogies",
    ["肉丸"] = "meatballs",
    ["蜂蜜药膏"] = "bandage",
    ["治疗药膏"] = "healingsalve",
    ["熟鸟蛋"] = "bird_egg_cooked",
    ["太妃糖"] = "taffy",
    ["蓝蘑菇"] = "blue_cap",
    ["采摘的蓝蘑菇"] = "blue_cap",
    ["烤蓝蘑菇"] = "blue_cap_cooked",
    ["绿蘑菇"] = "green_cap",
    ["熟绿蘑菇"] = "green_cap_cooked",
    ["蝴蝶翅膀"] = "butterflywings",
    ["火龙果派"] = "dragonpie",
    -- Common Bosses & Minions
    ["独眼巨鹿"] = "deerclops",
    ["龙蝇"] = "dragonfly",
    ["岩浆虫"] = "lavae",
    ["蜂后"] = "beequeen",
    ["嗡嗡蜜蜂"] = "beeguard",
    ["熊獾"] = "bearger",
    ["蚁狮"] = "antlion",
    ["克劳斯"] = "klaus",
    ["麋鹿鹅"] = "moose",
    ["邪天翁"] = "malbatross",
    ["毒菌蟾蜍"] = "toadstool",
    ["远古织影者"] = "stalker_atrium",
    ["远古犀牛"] = "minotaur",
    ["天体英雄"] = "alterguardian_phase1",
}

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

--- Lazily build a reverse index from localized STRINGS.NAMES values -> lowercase prefab key.
local function get_reverse_name_index()
    if reverse_name_index ~= nil then
        return reverse_name_index
    end
    reverse_name_index = {}
    local strings = rawget(_G, "STRINGS")
    if strings and type(strings.NAMES) == "table" then
        for key, display in pairs(strings.NAMES) do
            if type(key) == "string" and type(display) == "string" and display ~= "" then
                local lower_key = string.lower(key)
                if not reverse_name_index[display] then
                    reverse_name_index[display] = lower_key
                end
            end
        end
    end
    return reverse_name_index
end

--- Allow unit tests to reset cached STRINGS reverse index.
function NativeAssets._ResetCaches()
    reverse_name_index = nil
end

--- Resolve official DST Scrapbook atlas and texture for a Boss prefab,
-- falling back to Minimap atlas (for legacy Mod Bosses) and finally unknown.tex.
-- @param boss_prefab string|nil
-- @return string|nil atlas, string|nil tex
function NativeAssets.ResolveBossIcon(boss_prefab)
    local get_atlas = rawget(_G, "GetScrapbookIconAtlas")
    if type(boss_prefab) == "string" and boss_prefab ~= "" then
        if type(get_atlas) == "function" then
            local data = get_scrapbook_data()
            local entry = data and data[boss_prefab]
            local tex = (entry and entry.tex) or (boss_prefab .. ".tex")
            local ok, atlas = pcall(get_atlas, tex)
            if ok and atlas then
                return atlas, tex
            end
        end
        -- Fallback for Mod Bosses that register a minimap icon instead of a Scrapbook icon
        local get_minimap = rawget(_G, "GetMinimapAtlas")
        if type(get_minimap) == "function" then
            local mm_tex = boss_prefab .. ".png"
            local ok, mm_atlas = pcall(get_minimap, mm_tex)
            if ok and mm_atlas then
                return mm_atlas, mm_tex
            end
        end
    end
    if type(get_atlas) == "function" then
        local ok, unknown_atlas = pcall(get_atlas, "unknown.tex")
        if ok and unknown_atlas then
            return unknown_atlas, "unknown.tex"
        end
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

--- Try resolving an inventory item or Scrapbook icon for a given prefab string.
local function resolve_icon_for_prefab(prefab)
    if type(prefab) ~= "string" or prefab == "" then
        return nil, nil
    end
    -- Direct .tex asset (e.g. "icon_burnable.tex")
    if prefab:sub(-4) == ".tex" then
        return NativeAssets.ResolveScrapbookIcon(prefab)
    end

    -- 1. Official DST Inventory Item Atlas (weapons, armors, foods, healing items, tools)
    local get_inv_atlas = rawget(_G, "GetInventoryItemAtlas")
    if type(get_inv_atlas) == "function" then
        local tex = prefab .. ".tex"
        local ok, inv_atlas = pcall(get_inv_atlas, tex, true)
        if ok and inv_atlas then
            return inv_atlas, tex
        end
    end

    -- 2. Official DST Scrapbook Icon Atlas (Bosses, followers like Abigail, creatures)
    local get_sb_atlas = rawget(_G, "GetScrapbookIconAtlas")
    if type(get_sb_atlas) == "function" then
        local data = get_scrapbook_data()
        local entry = data and data[prefab]
        local tex = (entry and entry.tex) or (prefab .. ".tex")
        local ok, sb_atlas = pcall(get_sb_atlas, tex)
        if ok and sb_atlas then
            return sb_atlas, tex
        end
    end

    -- 3. Minimap Icon Atlas (legacy Mod Bosses/structures with minimap icons)
    local get_minimap = rawget(_G, "GetMinimapAtlas")
    if type(get_minimap) == "function" then
        local mm_tex = prefab .. ".png"
        local ok, mm_atlas = pcall(get_minimap, mm_tex)
        if ok and mm_atlas then
            return mm_atlas, mm_tex
        end
    end

    return nil, nil
end

local function normalize_tex_name(img)
    if type(img) ~= "string" or img == "" then
        return nil
    end
    if img:sub(-4) == ".tex" or img:sub(-4) == ".png" then
        return img
    end
    return img .. ".tex"
end

--- Resolve an official/Mod game icon (weapon/armor/food/creature) from a display source name,
-- optional server-provided icon_meta { atlas, image, prefab, tex }, or fallback_spec.
-- Returns (atlas, tex, is_native_fullcolor).
function NativeAssets.ResolveSourceIcon(source_name, fallback_spec, icon_meta)
    -- 0. Server-recorded icon metadata (100% compatible with legacy Mod atlasname/imagename & renamed items)
    if type(icon_meta) == "table" then
        if type(icon_meta.atlas) == "string" and icon_meta.atlas ~= "" then
            local tex = normalize_tex_name(icon_meta.image or icon_meta.prefab)
            if tex then
                local sim = rawget(_G, "TheSim")
                if not sim or not sim.AtlasContains or sim:AtlasContains(icon_meta.atlas, tex) then
                    return icon_meta.atlas, tex, true
                end
            end
        end
        if type(icon_meta.tex) == "string" and icon_meta.tex ~= "" then
            local atlas, tex = NativeAssets.ResolveScrapbookIcon(icon_meta.tex)
            if atlas and tex then
                return atlas, tex, (tex:sub(1, 5) ~= "icon_")
            end
        end
        if type(icon_meta.image) == "string" and icon_meta.image ~= "" then
            local tex = normalize_tex_name(icon_meta.image)
            local get_inv = rawget(_G, "GetInventoryItemAtlas")
            if tex and type(get_inv) == "function" then
                local ok, inv_atlas = pcall(get_inv, tex, true)
                if ok and inv_atlas then
                    return inv_atlas, tex, true
                end
            end
        end
        if type(icon_meta.prefab) == "string" and icon_meta.prefab ~= "" then
            local atlas, tex = resolve_icon_for_prefab(icon_meta.prefab)
            if atlas and tex then
                return atlas, tex, (tex:sub(1, 5) ~= "icon_")
            end
        end
    end

    if type(source_name) == "string" and source_name ~= "" then
        -- Handle compound attack move labels like "龙蝇·火焰灼烧" or "龙蝇·三连拍"
        if source_name:find("火焰灼烧", 1, true) then
            local atlas, tex = NativeAssets.ResolveScrapbookIcon("icon_burnable.tex")
            if atlas and tex then
                return atlas, tex, false
            end
        end
        local base_name = source_name:match("^(.-)·") or source_name

        local candidates = {}
        local rev = get_reverse_name_index()
        if rev[source_name] then
            table.insert(candidates, rev[source_name])
        end
        if base_name ~= source_name and rev[base_name] then
            table.insert(candidates, rev[base_name])
        end
        if SOURCE_ALIASES[source_name] then
            table.insert(candidates, SOURCE_ALIASES[source_name])
        end
        if base_name ~= source_name and SOURCE_ALIASES[base_name] then
            table.insert(candidates, SOURCE_ALIASES[base_name])
        end
        table.insert(candidates, string.lower(base_name))

        for _, cand in ipairs(candidates) do
            local atlas, tex = resolve_icon_for_prefab(cand)
            if atlas and tex then
                local is_stat_icon = (tex:sub(1, 5) == "icon_")
                return atlas, tex, not is_stat_icon
            end
        end
    end

    if type(fallback_spec) == "table" then
        if fallback_spec.atlas and fallback_spec.tex then
            return fallback_spec.atlas, fallback_spec.tex, false
        elseif fallback_spec.tex then
            local atlas, tex = NativeAssets.ResolveScrapbookIcon(fallback_spec.tex)
            if atlas and tex then
                return atlas, tex, false
            end
        end
    end
    return nil, nil, false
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

--- Create a clean Boss portrait badge matching DST's Scrapbook Boss icons.
-- Avoids multi-layer nested frames (inv_slot + outer border + art frame):
--   * opts.framed == false -> borderless icon directly on row (cleanest for dense lists)
--   * default (framed ~= false) -> single subtle 1px gold hairline + dark translucent backing
function NativeAssets.CreateBossIconBadge(boss_prefab, size, opts)
    local badge_size = size or 52
    local framed = not (type(opts) == "table" and opts.framed == false)
    local root = Widget("BossIconBadge")

    if framed then
        local border = root:AddChild(Image("images/global.xml", "square.tex"))
        border:SetSize(badge_size + 2, badge_size + 2)
        border:SetTint(0.76, 0.64, 0.38, 0.72)
        border:SetClickable(false)
        root.border = border

        local bg = root:AddChild(Image("images/global.xml", "square.tex"))
        bg:SetSize(badge_size, badge_size)
        bg:SetTint(0.08, 0.07, 0.05, 0.62)
        bg:SetClickable(false)
        root.bg = bg
    end

    local icon = root:AddChild(Image("images/global.xml", "square.tex"))
    icon:SetClickable(false)
    icon:Hide()
    root.icon = icon

    local icon_scale = framed and 0.94 or 1.0

    function root:SetBoss(prefab)
        local atlas, tex = NativeAssets.ResolveBossIcon(prefab)
        if atlas and tex then
            self.icon:SetTexture(atlas, tex)
            self.icon:ScaleToSize(badge_size * icon_scale, badge_size * icon_scale)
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

--- Create an icon widget for a source breakdown entry (weapon / armor / food / boss / cause).
function NativeAssets.CreateSourceIcon(source_name, size, fallback_spec, icon_meta)
    local icon_size = size or 22
    local atlas, tex, is_fullcolor = NativeAssets.ResolveSourceIcon(source_name, fallback_spec, icon_meta)
    local img
    if atlas and tex then
        img = Image(atlas, tex)
    else
        img = Image("images/global.xml", "square.tex")
    end
    img:ScaleToSize(icon_size, icon_size)
    if not is_fullcolor and fallback_spec and fallback_spec.tint then
        local t = fallback_spec.tint
        img:SetTint(t[1], t[2], t[3], t[4] or 1)
    end
    img:SetClickable(false)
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
