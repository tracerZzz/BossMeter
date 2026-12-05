-- tests/real/engine_shim.lua
-- Minimal offline DST engine shim for loading and executing real DST components
-- from ../dst_scripts/scripts/ inside pure LuaJIT unit tests.

local EngineShim = {}
EngineShim.__index = EngineShim

local DST_SCRIPTS_DIR = "../dst_scripts/scripts"

local function dir_exists(path)
    local f = io.open(path .. "/class.lua", "r")
    if f then
        f:close()
        return true
    end
    return false
end

function EngineShim.IsAvailable()
    return dir_exists(DST_SCRIPTS_DIR)
end

-- Auto-vivifying no-op proxy for inst.replica.<comp>:<Method>(...)
local function make_noop_proxy(ent_ref)
    local fn = function() return nil end
    local combat_replica = setmetatable({
        CanBeAttacked = function()
            return ent_ref.valid and not (ent_ref.ent.components.health and ent_ref.ent.components.health:IsDead())
        end,
        CanTarget = function(_, target)
            return target ~= nil and target:IsValid() and not (target.components.health and target.components.health:IsDead())
        end,
    }, {
        __index = function() return fn end,
    })
    local sub = setmetatable({}, {
        __index = function() return fn end,
    })
    return setmetatable({
        combat = combat_replica,
    }, {
        __index = function() return sub end,
    })
end

function EngineShim.New()
    local self = setmetatable({}, EngineShim)
    self.now = 100.0
    self.next_guid = 1000
    self.tasks = {}
    self.component_postinits = {}
    self.prefab_postinits = {}
    self.player_postinits = {}
    self.sim_postinits = {}
    self._saved_globals = {}
    self._saved_path = package.path
    self._loaded_dst_modules = {}

    self:_InstallGlobals()
    return self
end

function EngineShim:_SetGlobal(key, val)
    if self._saved_globals[key] == nil then
        local prev = rawget(_G, key)
        self._saved_globals[key] = (prev == nil) and "__NIL__" or prev
    end
    rawset(_G, key, val)
end

function EngineShim:_InstallGlobals()
    package.path = DST_SCRIPTS_DIR .. "/?.lua;" .. package.path

    -- Math / utility helpers expected by DST scripts
    if not math.clamp then
        math.clamp = function(num, min, max)
            return num <= min and min or (num >= max and max or num)
        end
    end
    if not table.reverse_inplace then
        table.reverse_inplace = function(t)
            local i, j = 1, #t
            while i < j do
                t[i], t[j] = t[j], t[i]
                i, j = i + 1, j - 1
            end
            return t
        end
    end
    if not table.invert then
        table.invert = function(t)
            local inv = {}
            for k, v in pairs(t) do inv[v] = k end
            return inv
        end
    end
    self:_SetGlobal("orderedPairs", function(t)
        local keys = {}
        for k in pairs(t) do table.insert(keys, k) end
        table.sort(keys)
        local i = 0
        return function()
            i = i + 1
            local k = keys[i]
            if k ~= nil then return k, t[k] end
        end
    end)

    self:_SetGlobal("FRAMES", 1 / 30)
    self:_SetGlobal("CHEATS_ENABLED", false)
    self:_SetGlobal("BRANCH", "release")
    self:_SetGlobal("PLATFORM", "OSX")
    self:_SetGlobal("IS_SERVER", true)
    self:_SetGlobal("GetTime", function() return self.now end)
    self:_SetGlobal("GetTick", function() return math.floor(self.now * 30) end)
    self:_SetGlobal("GetTickTime", function() return 1 / 30 end)
    self:_SetGlobal("IsTableEmpty", function(t) return t == nil or next(t) == nil end)
    self:_SetGlobal("checknumber", function(v) return type(v) == "number" end)
    self:_SetGlobal("checkstring", function(v) return type(v) == "string" end)
    self:_SetGlobal("FunctionOrValue", function(val, ...)
        if type(val) == "function" then
            return val(...)
        end
        return val
    end)
    self:_SetGlobal("TryLuckRoll", function() return false end)
    self:_SetGlobal("CommonHandlers", { ResetHitRecoveryDelay = function() end })
    self:_SetGlobal("ProfileStatsAdd", function() end)
    self:_SetGlobal("ProfileStatsSet", function() end)
    self:_SetGlobal("GetInventoryItemAtlas", function(img) return "images/inventoryimages.xml" end)
    self:_SetGlobal("GetMaxItemSlots", function() return 15 end)
    self:_SetGlobal("GetGameModeProperty", function() return nil end)
    self:_SetGlobal("GetGhostEnabled", function() return true end)
    self:_SetGlobal("CanApplyPlayerDamageMod", function(target) return target ~= nil and target:HasTag("player") end)
    self:_SetGlobal("CanEntityBecomeCorpse", function() return false end)
    self:_SetGlobal("NotifyPlayerProgress", function() end)
    self:_SetGlobal("IsRangedWeapon", function(weapon)
        return weapon ~= nil and weapon.components ~= nil and weapon.components.weapon ~= nil and weapon.components.weapon.projectile ~= nil
    end)
    self:_SetGlobal("STRINGS", {
        NAMES = {
            HAMBAT = "Ham Bat",
            DARKSWORD = "Dark Sword",
            FOOTBALLHAT = "Football Helmet",
            ARMORWOOD = "Log Suit",
            HEALINGSALVE = "Healing Salve",
            MEATBALLS = "Meatballs",
            DEERCLOPS = "Deerclops",
            BEEQUEEN = "Bee Queen",
        },
    })
    self:_SetGlobal("TUNING", {
        HEALTH_PENALTY_ENABLED = true,
        MAXIMUM_HEALTH_PENALTY = 0.75,
        MAX_FIRE_DAMAGE_PER_SECOND = 120,
        NONLETHAL_HUNGER = false,
        NONLETHAL_TEMPERATURE = false,
        NONLETHAL_PERCENT = 0,
        ELECTRIC_DAMAGE_MULT = 1.5,
        ELECTRIC_WET_DAMAGE_MULT = 1,
        SANITY_SMALL = 10,
        SPICE_MULTIPLIERS = {},
        SPOILED_FOOD_HEALTH = 0,
        SPOILED_FOOD_HUNGER = 0.5,
        STALE_FOOD_HEALTH = 1 / 3,
        STALE_FOOD_HUNGER = 2 / 3,
        HEALING_TINY = 1,
        HEALING_SMALL = 3,
        HEALING_MEDSMALL = 8,
        HEALING_MED = 20,
        HEALING_MEDLARGE = 30,
        HEALING_LARGE = 40,
        HEALING_HUGE = 60,
        HEALING_SUPERHUGE = 100,
        FIRE_DAMAGE_SCALE = 1,
        BASE_SURVIVOR_ATTACK_PERIOD = 0.4,
        WILSON_ATTACK_PERIOD = 0.4,
        SHADOWLEVEL_DAMAGE_MULT = 1,
        NO_BOSS_TIME = 0,
        MAX_WETNESS = 100,
        MAX_SERVER_SIZE = 64,
        FOOD_SPEED_AVERAGE = 1,
        FOOD_SPEED_BRIEF = 0,
        PERISH_ONE_DAY = 480,
        OLDAGE_HEALTH_SCALE = 1 / 2.5,
    })
    self:_SetGlobal("EQUIPSLOTS", {
        HANDS = "hands",
        HEAD = "head",
        BODY = "body",
        BEARD = "beard",
    })
    self:_SetGlobal("FOODTYPE", {
        GENERIC = "GENERIC",
        MEAT = "MEAT",
        VEGGIE = "VEGGIE",
        GOODIES = "GOODIES",
        ROUGHAGE = "ROUGHAGE",
    })
    self:_SetGlobal("FOODGROUP", {
        OMNI = { name = "OMNI", types = { "MEAT", "VEGGIE", "INSECT", "SEEDS", "GENERIC", "GOODIES" } },
    })
    self:_SetGlobal("MATERIALS", {})
    self:_SetGlobal("COLLISION", { CHARACTERS = 1 })
    self:_SetGlobal("TheNet", {
        GetIsServer = function() return true end,
        IsDedicated = function() return false end,
        GetPVPEnabled = function() return false end,
        GetServerGameMode = function() return "survival" end,
        SystemMessage = function() end,
    })
    self:_SetGlobal("TheSim", {
        FindEntities = function() return {} end,
        GetTick = function() return math.floor(self.now * 30) end,
    })

    -- Load real DST class.lua, vector3.lua, and initialize EquipSlot
    self:_RequireDST("class")
    self:_RequireDST("vector3")
    local EquipSlot = self:_RequireDST("equipslotutil")
    if EquipSlot and EquipSlot.Initialize and EquipSlot.Count() == nil then
        EquipSlot.Initialize()
    end

    -- Minimal TheWorld with event dispatch and task scheduling
    local world_listeners = {}
    local world = {
        ismastersim = true,
        state = { cycles = 15, time = 0.35, iswet = false },
        components = {},
        HasTag = function() return false end,
        ListenForEvent = function(_, ev, fn)
            world_listeners[ev] = world_listeners[ev] or {}
            table.insert(world_listeners[ev], fn)
        end,
        PushEvent = function(w, ev, data)
            for _, fn in ipairs(world_listeners[ev] or {}) do
                fn(w, data)
            end
        end,
        DoTaskInTime = function(w, delay, fn, ...)
            return self:ScheduleTask(delay, fn, w, ...)
        end,
        DoPeriodicTask = function()
            return { Cancel = function() end }
        end,
    }
    self.world = world
    self:_SetGlobal("TheWorld", world)
end

function EngineShim:_RequireDST(mod_name)
    if package.loaded[mod_name] == nil then
        self._loaded_dst_modules[mod_name] = true
    end
    return require(mod_name)
end

function EngineShim:Teardown()
    package.path = self._saved_path
    for mod_name, _ in pairs(self._loaded_dst_modules) do
        package.loaded[mod_name] = nil
    end
    for key, val in pairs(self._saved_globals) do
        if val == "__NIL__" then
            rawset(_G, key, nil)
        else
            rawset(_G, key, val)
        end
    end
end

function EngineShim:ScheduleTask(delay, fn, ...)
    local args = { ... }
    local task = {
        run_at = self.now + (delay or 0),
        fn = fn,
        args = args,
        cancelled = false,
    }
    function task:Cancel()
        self.cancelled = true
    end
    table.insert(self.tasks, task)
    return task
end

function EngineShim:RunDueTasks()
    local ran = true
    while ran do
        ran = false
        local i = 1
        while i <= #self.tasks do
            local task = self.tasks[i]
            if task.cancelled then
                table.remove(self.tasks, i)
            elseif task.run_at <= self.now + 1e-9 then
                table.remove(self.tasks, i)
                if type(task.fn) == "function" then
                    task.fn(unpack(task.args))
                end
                ran = true
            else
                i = i + 1
            end
        end
    end
end

function EngineShim:AdvanceTime(dt)
    self.now = self.now + (dt or 0)
    self:RunDueTasks()
end

function EngineShim:SetTime(t)
    self.now = t
    self:RunDueTasks()
end

--- Create a mod env object compatible with MetricsInit.AttachServerHooks(env, collector, config).
function EngineShim:CreateModEnv()
    local shim = self
    return {
        AddComponentPostInit = function(name, fn)
            shim.component_postinits[name] = shim.component_postinits[name] or {}
            table.insert(shim.component_postinits[name], fn)
        end,
        AddPrefabPostInitAny = function(fn)
            table.insert(shim.prefab_postinits, fn)
        end,
        AddPlayerPostInit = function(fn)
            table.insert(shim.player_postinits, fn)
        end,
        AddSimPostInit = function(fn)
            table.insert(shim.sim_postinits, fn)
        end,
    }
end

--- Create an EntityScript-like object backed by real DST components.
function EngineShim:SpawnEntity(opts)
    opts = opts or {}
    local shim = self
    local guid = opts.GUID or self.next_guid
    self.next_guid = math.max(self.next_guid + 1, guid + 1)

    local tags = {}
    for _, tag in ipairs(opts.tags or {}) do
        tags[tag] = true
    end
    if opts.is_player then
        tags["player"] = true
    end
    if opts.is_boss then
        tags["epic"] = true
    end

    local listeners = {}
    local px, py, pz = opts.x or 0, opts.y or 0, opts.z or 0
    local valid = true
    local ent_ref = { valid = true, ent = nil }

    local ent = {
        GUID = guid,
        prefab = opts.prefab or "entity",
        name = opts.name,
        userid = opts.userid,
        components = {},
        replica = make_noop_proxy(ent_ref),
        event_listeners = listeners,
    }
    ent_ref.ent = ent

    ent.Transform = {
        GetWorldPosition = function() return px, py, pz end,
        SetPosition = function(_, x, y, z) px, py, pz = x or 0, y or 0, z or 0 end,
        GetRotation = function() return 0 end,
    }
    ent.entity = {
        IsValid = function() return valid end,
        IsVisible = function() return valid end,
        IsAwake = function() return valid end,
        HasTag = function(_, t) return tags[t] == true end,
        AddTag = function(_, t) tags[t] = true end,
        RemoveTag = function(_, t) tags[t] = nil end,
        SetParent = function() end,
        Hide = function() end,
        Show = function() end,
        FlattenMovementSpeed = function() end,
        CallPrefabConstructionComplete = function() end,
    }

    function ent:IsValid() return valid end
    function ent:IsAsleep() return false end
    function ent:IsInLimbo() return false end
    function ent:StartUpdatingComponent() end
    function ent:StopUpdatingComponent() end
    function ent:RemoveFromScene() end
    function ent:ReturnToScene() end
    function ent:AddChild(child) return child end
    function ent:RemoveChild() end
    function ent:GetCurrentPlatform() return nil end
    function ent:WatchWorldState() end
    function ent:StopWatchingWorldState() end
    function ent:HasTag(t) return tags[t] == true end
    function ent:HasOneOfTags(list, ...)
        if type(list) == "table" then
            for _, t in ipairs(list) do
                if tags[t] then return true end
            end
            return false
        end
        if tags[list] then return true end
        for i = 1, select("#", ...) do
            if tags[select(i, ...)] then return true end
        end
        return false
    end
    function ent:HasTags(list, ...)
        if type(list) == "table" then
            for _, t in ipairs(list) do
                if not tags[t] then return false end
            end
            return true
        end
        if not tags[list] then return false end
        for i = 1, select("#", ...) do
            if not tags[select(i, ...)] then return false end
        end
        return true
    end
    ent.HasAnyTag = ent.HasOneOfTags
    ent.HasAllTags = ent.HasTags
    function ent:AddTag(t) tags[t] = true end
    function ent:RemoveTag(t) tags[t] = nil end
    function ent:GetDisplayName()
        if self.name then return self.name end
        local key = self.prefab and string.upper(self.prefab)
        return (STRINGS and STRINGS.NAMES and key and STRINGS.NAMES[key]) or self.prefab
    end
    function ent:GetPosition() return Vector3(px, py, pz) end
    function ent:GetDistanceSqToInst(other)
        if not (other and other.Transform) then return 0 end
        local ox, oy, oz = other.Transform:GetWorldPosition()
        local dx, dy, dz = px - ox, py - oy, pz - oz
        return dx * dx + dy * dy + dz * dz
    end
    function ent:IsNear(other, dist)
        return self:GetDistanceSqToInst(other) < (dist * dist)
    end
    function ent:GetPhysicsRadius(default) return default or 0.5 end
    function ent:ForceFacePoint() end
    function ent:FacePoint() end

    function ent:ListenForEvent(event, fn, source)
        local target = source or self
        target.event_listeners[event] = target.event_listeners[event] or {}
        table.insert(target.event_listeners[event], { fn = fn, listener = self })
    end

    function ent:RemoveEventCallback(event, fn, source)
        local target = source or self
        local list = target.event_listeners[event]
        if not list then return end
        for i = #list, 1, -1 do
            if list[i].fn == fn and list[i].listener == self then
                table.remove(list, i)
            end
        end
    end

    function ent:PushEvent(event, data)
        local list = listeners[event]
        if not list then return end
        -- Copy to tolerate mutations during dispatch
        local copy = {}
        for i, item in ipairs(list) do copy[i] = item end
        for _, item in ipairs(copy) do
            item.fn(self, data)
        end
    end
    ent.PushEventImmediate = ent.PushEvent

    function ent:DoTaskInTime(delay, fn, ...)
        return shim:ScheduleTask(delay, fn, self, ...)
    end

    function ent:DoPeriodicTask()
        return { Cancel = function() end }
    end

    function ent:AddComponent(name)
        if self.components[name] then
            return self.components[name]
        end
        local CompClass = shim:_RequireDST("components/" .. name)
        local cmp = CompClass(self)
        self.components[name] = cmp
        for _, postinit in ipairs(shim.component_postinits[name] or {}) do
            postinit(cmp)
        end
        return cmp
    end

    function ent:Remove()
        if not valid then return end
        self:PushEvent("onremove")
        valid = false
        ent_ref.valid = false
    end

    return ent
end

--- Run registered prefab / player post-inits on an entity after its components are attached.
function EngineShim:FinalizeEntity(ent)
    for _, fn in ipairs(self.prefab_postinits) do
        fn(ent)
    end
    if ent:HasTag("player") then
        for _, fn in ipairs(self.player_postinits) do
            fn(ent)
        end
    end
    return ent
end

return EngineShim
