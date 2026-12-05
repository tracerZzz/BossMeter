-- scripts/bossmeter/core/client_prefs.lua
-- Per-client local preference overrides (language, hotkey, REC badge, chat notices),
-- persisted locally via TheSim:SetPersistentString and falling back to server modinfo defaults.

local Serializer = require("bossmeter/core/serializer")

local ClientPrefs = {}
ClientPrefs.__index = ClientPrefs

ClientPrefs.STORAGE_KEY = "bossmeter_client_prefs"

ClientPrefs.LANGUAGE_OPTIONS = { "auto", "zh", "en" }
ClientPrefs.HOTKEY_OPTIONS = { "KEY_K", "KEY_F8", "KEY_F9", "KEY_F10", "KEY_B", "KEY_P" }

local VALID_LANGUAGES = { auto = true, zh = true, en = true }
local VALID_HOTKEYS = {
    KEY_K = true,
    KEY_F8 = true,
    KEY_F9 = true,
    KEY_F10 = true,
    KEY_B = true,
    KEY_P = true,
}

local function sanitize_value(key, val)
    if key == "language" then
        return VALID_LANGUAGES[val] and val or nil
    elseif key == "toggle_key" then
        return VALID_HOTKEYS[val] and val or nil
    elseif key == "hud_indicator" or key == "chat_notices" then
        if type(val) == "boolean" then
            return val
        end
        return nil
    end
    return nil
end

function ClientPrefs.FormatHotkeyLabel(toggle_key)
    if type(toggle_key) == "string" and toggle_key:sub(1, 4) == "KEY_" then
        return toggle_key:sub(5)
    end
    return "K"
end

function ClientPrefs.New(defaults)
    local d = type(defaults) == "table" and defaults or {}
    return setmetatable({
        defaults = {
            language = sanitize_value("language", d.language) or "auto",
            toggle_key = sanitize_value("toggle_key", d.toggle_key) or "KEY_K",
            hud_indicator = (d.hud_indicator ~= false),
            chat_notices = (d.chat_notices ~= false),
        },
        overrides = {},
        listeners = {},
    }, ClientPrefs)
end

function ClientPrefs:Get(key)
    if self.overrides[key] ~= nil then
        return self.overrides[key]
    end
    return self.defaults[key]
end

function ClientPrefs:HasOverrides()
    return next(self.overrides) ~= nil
end

function ClientPrefs:Notify(changed_key)
    for _, cb in ipairs(self.listeners) do
        cb(changed_key, self)
    end
end

function ClientPrefs:OnChange(cb)
    if type(cb) == "function" then
        table.insert(self.listeners, cb)
    end
end

function ClientPrefs:Set(key, value, persist)
    local clean = sanitize_value(key, value)
    if clean == nil then
        return false
    end
    local prev = self:Get(key)
    if clean == self.defaults[key] then
        self.overrides[key] = nil
    else
        self.overrides[key] = clean
    end
    if persist ~= false then
        self:Save()
    end
    if prev ~= clean then
        self:Notify(key)
    end
    return true
end

function ClientPrefs:Cycle(key, options, persist)
    local cur = self:Get(key)
    local idx = 1
    for i, opt in ipairs(options) do
        if opt == cur then
            idx = (i % #options) + 1
            break
        end
    end
    return self:Set(key, options[idx], persist)
end

function ClientPrefs:ResetAll(persist)
    local had = self:HasOverrides()
    self.overrides = {}
    if persist ~= false then
        self:Save()
    end
    if had then
        self:Notify("*")
    end
end

function ClientPrefs:Save()
    local sim = rawget(_G, "TheSim")
    if not (sim and sim.SetPersistentString) then
        return
    end
    local encoded = self:HasOverrides() and Serializer.Encode(self.overrides) or ""
    sim:SetPersistentString(ClientPrefs.STORAGE_KEY, encoded, false)
end

function ClientPrefs:Load()
    local sim = rawget(_G, "TheSim")
    if not (sim and sim.GetPersistentString) then
        return
    end
    sim:GetPersistentString(ClientPrefs.STORAGE_KEY, function(load_success, str)
        if not (load_success and type(str) == "string" and str ~= "") then
            return
        end
        local ok, tbl = Serializer.Decode(str)
        if not (ok and type(tbl) == "table") then
            return
        end
        local changed = false
        for _, key in ipairs({ "language", "toggle_key", "hud_indicator", "chat_notices" }) do
            local clean = sanitize_value(key, tbl[key])
            if clean ~= nil then
                local prev = self:Get(key)
                if clean == self.defaults[key] then
                    self.overrides[key] = nil
                else
                    self.overrides[key] = clean
                end
                if prev ~= clean then
                    changed = true
                end
            end
        end
        if changed then
            self:Notify("*")
        end
    end)
end

return ClientPrefs
