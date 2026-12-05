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
    lightning = "闪电",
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

--- Resolve incoming attack source name and icon metadata using official entity/weapon names only.
-- Does not fabricate Boss skill names from StateGraph states, stimuli, or component hooks.
function Attribution.ResolveAttackSource(attacker, fallback, attack_data, _is_boss)
    local base_name = Attribution.GetSourceName(attacker, fallback or "Boss攻击")
    local icon_meta = Attribution.ExtractIconMeta(attacker)

    if type(attacker) ~= "table" then
        return base_name, icon_meta
    end

    -- Distinct named weapon/projectile entity carried in attacked payload (official entity name)
    local weapon = attack_data and attack_data.weapon
    if weapon and weapon ~= attacker then
        local wname = get_distinct_weapon_label(weapon, base_name)
        if wname then
            local w_icon = Attribution.ExtractIconMeta(weapon)
            return base_name .. "·" .. wname, w_icon or icon_meta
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

local TRACKED_COMBAT_BUFFS = {
    "buff_attack",           -- Warly Chili Flakes (+20% attack)
    "buff_playerabsorption", -- Warly Garlic Powder (-33% damage taken)
    "buff_electricattack",   -- Warly Volt Goat Chaud-Froid (electric attacks)
}

--- Detect and record active Warly combat food buffs on a player during a Boss fight.
function Attribution.RecordActiveCombatBuffs(player, boss_id, collector)
    if not (player and boss_id and collector and collector.RecordPlayerBuff) then
        return
    end
    local debuffable = player.components and player.components.debuffable
    if not (debuffable and debuffable.HasDebuff) then
        return
    end
    local pid = select(1, Attribution.GetPlayerInfo(player))
    for _, buff_id in ipairs(TRACKED_COMBAT_BUFFS) do
        if debuffable:HasDebuff(buff_id) then
            collector:RecordPlayerBuff(boss_id, pid, buff_id)
        end
    end
end

return Attribution
