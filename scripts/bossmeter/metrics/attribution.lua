-- scripts/bossmeter/metrics/attribution.lua
-- Shared helper to resolve entity ownership back to a DST player and format source names.

local Attribution = {}

--- Walk follower/owner/inventory/projectile chains to find the owning player entity.
function Attribution.ResolvePlayer(ent, max_depth)
    local curr = ent
    local depth = 0
    local limit = max_depth or 5
    while curr and depth < limit do
        if curr.HasTag and curr:HasTag("player") then
            return curr
        end
        local next_ent = nil
        if curr.components then
            if curr.components.follower and curr.components.follower.GetLeader then
                next_ent = curr.components.follower:GetLeader()
            elseif curr.components.inventoryitem and curr.components.inventoryitem.GetGrandOwner then
                next_ent = curr.components.inventoryitem:GetGrandOwner()
            elseif curr.components.projectile and curr.components.projectile.owner then
                next_ent = curr.components.projectile.owner
            elseif curr.components.complexprojectile and curr.components.complexprojectile.attacker then
                next_ent = curr.components.complexprojectile.attacker
            end
        end
        if not next_ent then
            next_ent = curr.owner or curr._owner
        end
        if next_ent == curr then
            break
        end
        curr = next_ent
        depth = depth + 1
    end
    return nil
end

--- Extract stable player_id, display_name, and prefab from a player entity.
function Attribution.GetPlayerInfo(player)
    if not player then
        return "unknown", "Unknown", ""
    end
    local pid = (player.userid and player.userid ~= "") and player.userid or tostring(player.GUID or "unknown")
    local name = (player.GetDisplayName and player:GetDisplayName()) or player.name or player.prefab or pid
    local prefab = player.prefab or ""
    return pid, name, prefab
end

local CAUSE_LABELS = {
    fire = "火焰",
    cold = "严寒",
    hot = "过热",
    hunger = "饥饿",
    DARKNESS = "黑暗",
    darkness = "黑暗",
    regen = "自然恢复",
}

local function lookup_localized_name(key)
    if type(key) ~= "string" or key == "" then
        return nil
    end
    if CAUSE_LABELS[key] then
        return CAUSE_LABELS[key]
    end
    local strings = rawget(_G, "STRINGS")
    if strings and strings.NAMES then
        local localized = strings.NAMES[string.upper(key)]
        if type(localized) == "string" and localized ~= "" then
            return localized
        end
    end
    return nil
end

--- Resolve a human-readable source name from an item/entity/prefab string.
function Attribution.GetSourceName(source_ent, fallback)
    if type(source_ent) == "string" and source_ent ~= "" then
        if source_ent == "NIL" then
            return fallback or "未知来源"
        end
        return lookup_localized_name(source_ent) or source_ent
    end
    if type(source_ent) == "table" then
        if source_ent.GetDisplayName then
            local ok, dname = pcall(source_ent.GetDisplayName, source_ent)
            if ok and dname and dname ~= "" then
                return dname
            end
        end
        if source_ent.prefab and source_ent.prefab ~= "" then
            return lookup_localized_name(source_ent.prefab) or source_ent.prefab
        end
    end
    return fallback or "未知来源"
end

--- Extract lightweight icon metadata from an entity so the client can render
-- both vanilla and legacy Mod item/creature logos without relying on reverse name lookup.
function Attribution.ExtractIconMeta(source_ent)
    if type(source_ent) ~= "table" then
        return nil
    end
    local meta = {}
    local has_field = false
    if type(source_ent.prefab) == "string" and source_ent.prefab ~= "" then
        meta.prefab = source_ent.prefab
        has_field = true
    end
    local inv = source_ent.components and source_ent.components.inventoryitem
    if inv then
        if type(inv.atlasname) == "string" and inv.atlasname ~= "" then
            meta.atlas = inv.atlasname
            has_field = true
        end
        if type(inv.imagename) == "string" and inv.imagename ~= "" then
            meta.image = inv.imagename
            has_field = true
        end
    end
    return has_field and meta or nil
end

-- Generic, Boss-agnostic StateGraph state semantic classifier (works for all vanilla & Mod Bosses).
-- Ordered from most specific skill categories to generic melee attacks so compound names like
-- "attack_slam_pre", "attack_combo1", or "running_butt_pre" classify accurately.
local GENERIC_SG_MOVE_RULES = {
    { label = "震地冲击", patterns = { "pound", "slam", "stomp", "smash", "quake" } },
    { label = "飞跃重压", patterns = { "leap", "jump", "butt", "pounce", "dive", "drop" } },
    { label = "连击",     patterns = { "combo", "double", "triple", "multi", "flurry" } },
    { label = "远程技能", patterns = { "laser", "beam", "breath", "flame", "spit", "spray", "shoot", "shot", "cannon", "lance", "throw", "toss", "lob", "projectile", "missile", "barrage", "torpedo" } },
    { label = "冲锋突袭", patterns = { "charge", "dash", "rush", "roll", "spin", "ram", "tackle", "swoop", "lunge", "running", "^run$" } },
    { label = "撕咬",     patterns = { "chomp", "bite" } },
    { label = "横扫重击", patterns = { "claw", "swipe", "slash", "chop", "sweep", "whip", "tail", "tentacle" } },
    { label = "范围技能", patterns = { "aoe", "nova", "burst", "explode", "eruption", "wave", "splash", "ring", "cast", "spell", "trap", "spike", "tantrum", "summon", "roar", "screech", "howl", "tornado", "storm", "meteor", "geyser" } },
}

local function classify_generic_sg_move(attacker)
    local raw_state = attacker.sg and attacker.sg.currentstate and attacker.sg.currentstate.name
    if type(raw_state) ~= "string" or raw_state == "" then
        return nil
    end
    local state = string.lower(raw_state)
    for _, rule in ipairs(GENERIC_SG_MOVE_RULES) do
        for _, pat in ipairs(rule.patterns) do
            if string.find(state, pat) then
                return rule.label
            end
        end
    end
    if string.find(state, "^attack") or string.find(state, "^atk")
        or string.find(state, "_attack$") or string.find(state, "_atk$") then
        return attacker.enraged and "暴怒普攻" or "普通攻击"
    end
    return nil
end

local function get_distinct_weapon_label(weapon, base_name)
    if type(weapon) ~= "table" then
        return nil
    end
    local wname = nil
    if weapon.GetDisplayName then
        local ok, dname = pcall(weapon.GetDisplayName, weapon)
        if ok and type(dname) == "string" and dname ~= "" and dname ~= "MISSING NAME" then
            wname = dname
        end
    end
    if not wname and type(weapon.prefab) == "string" and weapon.prefab ~= "" then
        wname = lookup_localized_name(weapon.prefab)
    end
    if wname and wname ~= "" and wname ~= base_name then
        return wname
    end
    return nil
end

--- Resolve detailed incoming attack source name and icon metadata using Boss-agnostic signals:
--   1. GroundPounder component hook (`attacker._bossmeter_groundpound`) -> `<name>·震地冲击`
--   2. Distinct named weapon/projectile in `attack_data.weapon` -> `<name>·<weapon>`
--   3. Elemental combat stimuli (`attack_data.stimuli`: electric / fire)
--   4. Generic StateGraph semantic pattern matching (for epic/Boss attackers only; minions stay clean)
function Attribution.ResolveAttackSource(attacker, fallback, attack_data, is_boss)
    local base_name = Attribution.GetSourceName(attacker, fallback or "Boss攻击")
    local icon_meta = Attribution.ExtractIconMeta(attacker)

    if type(attacker) ~= "table" then
        return base_name, icon_meta
    end

    -- Layer 1: Engine component hook (GroundPounder) works on any vanilla/Mod Boss even on delayed outer rings
    if attacker._bossmeter_groundpound then
        return base_name .. "·震地冲击", icon_meta
    end

    -- Layer 2: Distinct named weapon/projectile entity carried in attacked payload
    local weapon = attack_data and attack_data.weapon
    if weapon and weapon ~= attacker then
        local wname = get_distinct_weapon_label(weapon, base_name)
        if wname then
            local w_icon = Attribution.ExtractIconMeta(weapon)
            return base_name .. "·" .. wname, w_icon or icon_meta
        end
    end

    -- Layer 3: Combat stimuli (electric / fire)
    local stimuli = attack_data and attack_data.stimuli
    if stimuli == "electric" then
        return base_name .. "·电击", icon_meta
    elseif stimuli == "fire" then
        return base_name .. "·火焰攻击", { tex = "icon_burnable.tex" }
    end

    -- Layer 4: Generic StateGraph semantic classification for Bosses (minions/hazards keep their own clean name)
    local is_epic = is_boss or (attacker.HasTag and attacker:HasTag("epic"))
    if is_epic then
        local move_label = classify_generic_sg_move(attacker)
        if move_label then
            return base_name .. "·" .. move_label, icon_meta
        end
    end

    return base_name, icon_meta
end

--- Compute actual health delta from a DST healthdelta event, clamping overkill/overheal.
-- Uses (newpercent - oldpercent) * maxhealth when available; falls back to data.amount.
function Attribution.CalcActualHealthDelta(inst, data)
    if not data then
        return 0
    end
    local health = inst and inst.components and inst.components.health
    local max_hp = health and health.maxhealth
    if type(data.oldpercent) == "number" and type(data.newpercent) == "number"
        and type(max_hp) == "number" and max_hp > 0 then
        return (data.newpercent - data.oldpercent) * max_hp
    end
    return (type(data.amount) == "number") and data.amount or 0
end

local DEFAULT_ENGAGE_DISTANCE = 40

--- Resolve the most relevant active Boss session for a player event.
-- A player is considered participating in a Boss fight if:
--   1. preferred_boss_id directly matches an active session (e.g. Boss attacked the player), OR
--   2. the player is within max_dist (default 40 units) of the Boss entity, OR
--   3. the player has recorded direct combat interaction with the Boss in this session.
-- @param player table Player entity
-- @param collector table Collector instance
-- @param preferred_boss_id string|number|nil Optional explicit boss_id (e.g. attacker.GUID)
-- @param max_dist number|nil Engagement radius in world units (default 40)
-- @return string|number|nil boss_id
function Attribution.ResolveRelevantBoss(player, collector, preferred_boss_id, max_dist)
    if not collector then
        return nil
    end
    local active = collector:GetActiveSessions()
    if preferred_boss_id ~= nil and active[preferred_boss_id] then
        return preferred_boss_id
    end
    if not player then
        return nil
    end

    local radius = max_dist or DEFAULT_ENGAGE_DISTANCE
    local max_dist_sq = radius * radius
    local pid = select(1, Attribution.GetPlayerInfo(player))
    local player_valid = (not player.IsValid) or player:IsValid()

    local best_id = nil
    local best_combat_time = -1
    local best_dist_sq = math.huge

    for boss_id, session in pairs(active) do
        local combat_time = session.combat_players and session.combat_players[pid]
        local in_range = false
        local dist_sq = math.huge

        local ent = session.entity
        if player_valid and ent and ((not ent.IsValid) or ent:IsValid()) and player.GetDistanceSqToInst then
            dist_sq = player:GetDistanceSqToInst(ent)
            if dist_sq <= max_dist_sq then
                in_range = true
            end
        end

        if combat_time or in_range then
            local ct = combat_time or -1
            if ct > best_combat_time or (ct == best_combat_time and dist_sq < best_dist_sq) then
                best_id = boss_id
                best_combat_time = ct
                best_dist_sq = dist_sq
            end
        end
    end

    return best_id
end

return Attribution
