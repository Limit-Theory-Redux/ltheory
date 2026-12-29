-- The built-in HUD presets: Off, Limited and Full. Each makes a whole HUD
-- profile (see HudProfile): its modes, every element in each at its default
-- place, shown as the preset has it.
--
-- Limited has five modes: little on screen while roaming (most elements pop
-- up with their news), everything for a fight. Its rules switch them (see
-- HudModeRules): Docking while the docking flies the ship, else Combat under
-- fire, Travel while the travel drive works, otherwise Roaming; Scanning only
-- by hand.
-- Off and Full have one mode each, every element hidden or always shown, and
-- no rules.

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
require("UI.HmGui.Components.Hud.Elements.FlightElements") -- the presets' elements
require("UI.HmGui.Components.Hud.Elements.TextElements")
require("UI.HmGui.Components.Hud.Elements.SensorElements")
require("UI.HmGui.Components.Hud.Elements.AimElements")

local HudPresets = {}

--- The HUD's elements, in the order Settings > HUD lists them: flying and aiming, then the sensor.
HudPresets.ELEMENTS = { "speed-tape", "ship-panel", "travel-drive", "travel-info", "zone-line", "camera-label",
    "aim-reticle", "action-line", "capacitor", "weapon-groups", "heat-warning", "missile-warning", "fleet-strip",
    "comms-log", "radar", "target-panel", "edge-glow", "places-in-view", "contacts-in-view",
    "target-brackets", "edge-markers" }
HudPresets.IDS = { "off", "limited", "full" }
HudPresets.DEFAULT = "limited"

local LETTERS = { a = "always", p = "popup", h = "hidden" }

-- The conditions every preset starts with (see HudRules): the situations
-- Limited's rules switch for.
local CONDITIONS = {
    { name = "under_fire", label = "under fire", expr = "since(hit) < 8s or locked_on or since(fire) < 8s" },
    { name = "travelling", label = "travelling", expr = "drive.state in [charging, active, decelerating]" },
    { name = "docking", label = "docking", expr = "dock.state != none" },
}

--- The same letter for every element, one per mode.
local function every(letter, modes)
    local shows = {}
    for _, id in ipairs(HudPresets.ELEMENTS) do shows[id] = string.rep(letter, modes) end
    return shows
end

-- Each preset: its name, its modes (id, name, icon; see HudModeIcons), per
-- element a letter per mode in that order (a always, p popup, h hidden), and
-- its rules (when, mode) with the mode for when none holds (`otherwise`, else
-- its first mode).
local PRESETS = {
    off = { name = "Off", modes = { { id = "off", name = "Off", icon = "off" } }, shows = every("h", 1) },
    limited = {
        name = "Limited",
        modes = {
            { id = "roaming", name = "Roaming", icon = "roaming" },
            { id = "travel", name = "Travel", icon = "travel" },
            { id = "scanning", name = "Scanning", icon = "scanning" },
            { id = "combat", name = "Combat", icon = "combat" },
            { id = "docking", name = "Docking", icon = "docking" },
        },
        shows = {
            ["speed-tape"] = "papah", ["ship-panel"] = "phhap", ["travel-drive"] = "pahhh", ["travel-info"] = "pahhh",
            ["zone-line"] = "pahhp",
            ["camera-label"] = "aaaaa", ["aim-reticle"] = "aaaaa", capacitor = "ppaah", ["weapon-groups"] = "phaah",
            ["action-line"] = "aaaaa", ["heat-warning"] = "ppppp", ["missile-warning"] = "aaaaa",
            ["fleet-strip"] = "pppap",
            ["comms-log"] = "aaaaa",
            radar = "ppaap", ["target-panel"] = "phaaa", ["edge-glow"] = "aaaaa", ["places-in-view"] = "aaahh",
            ["contacts-in-view"] = "ahaah", ["target-brackets"] = "ahaaa", ["edge-markers"] = "hhaah",
        },
        rules = {
            { when = "docking", mode = "docking" },
            { when = "under_fire", mode = "combat" },
            { when = "travelling", mode = "travel" },
        },
        otherwise = "roaming",
    },
    full = { name = "Full", modes = { { id = "full", name = "Full", icon = "full" } }, shows = every("a", 1) },
}

-- What a preset had in a mode before its default changed, by the version of hud.toml that brought the change, then
-- by preset, mode and element: an older hud.toml that still has it takes the preset's own instead (`formerShow`).
local FORMER = {
    [2] = { limited = { roaming = { ["contacts-in-view"] = "popup" }, docking = { ["speed-tape"] = "always" } } },
    [3] = { limited = { travel = { capacitor = "hidden", radar = "hidden" } } },
}

--- Whether `show` is what preset `id` had for `element` in mode `modeId` until its default changed after
--- `version` of hud.toml.
---@param id string
---@param modeId string
---@param element string
---@param show any
---@param version number
---@return boolean
function HudPresets.formerShow(id, modeId, element, show, version)
    if show == nil then return false end
    for since, presets in pairs(FORMER) do
        local mode = version < since and presets[id] and presets[id][modeId]
        if mode and mode[element] == show then return true end
    end
    return false
end

--- Whether `id` is a preset.
---@param id any
function HudPresets.has(id) return PRESETS[id] ~= nil end

--- The name a preset shows in Settings.
---@param id string
function HudPresets.name(id) return PRESETS[id] and PRESETS[id].name or id end

--- The index of mode `modeId` in preset `id`'s modes, or nil.
local function modeIndex(preset, modeId)
    for i, mode in ipairs(preset.modes) do
        if mode.id == modeId then return i end
    end
    return nil
end

--- Preset `id`'s mode `modeId` ({ id, name, icon }), or nil when it has none.
---@param id string
---@param modeId string
function HudPresets.mode(id, modeId)
    local preset = PRESETS[id]
    local i = preset and modeIndex(preset, modeId)
    return i and preset.modes[i] or nil
end

--- How preset `id` shows `element` in mode `modeId`: a mode it doesn't have
--- as its first, an element it doesn't list hidden.
---@param id string
---@param modeId string
---@param element string
---@return string
function HudPresets.show(id, modeId, element)
    local preset = PRESETS[id] or PRESETS[HudPresets.DEFAULT]
    local letters = preset.shows[element]
    if not letters then return "hidden" end
    local i = modeIndex(preset, modeId) or 1
    return LETTERS[letters:sub(i, i)] or "hidden"
end

--- An item for element `id` at its default place, shown as `show`: upright,
--- so with no turn (HudProfileCheck leaves out a turn of 0).
---@param id string
---@param show string
function HudPresets.defaultItem(id, show)
    local def = HudElement.declaration(id)
    local place = def and HudElement.defaultPlace(def)
    if not place then return { element = id, show = show, opacity = 1 } end
    return { element = id, show = show, anchor = place.anchor, x = place.x, y = place.y, size = place.size,
        text = place.text, opacity = 1 }
end

--- A new profile from preset `id` (the default preset if there is no such one),
--- in the format `format` and version `version`; its first mode in use, its
--- rules switching modes (`auto`), and a mode picked by hand holding until the
--- situation changes (`pickHolds`).
---@param id string
---@param format string
---@param version integer
---@return table
function HudPresets.profile(id, format, version)
    if not PRESETS[id] then id = HudPresets.DEFAULT end
    local preset = PRESETS[id]
    local modes, order = {}, {}
    for m, mode in ipairs(preset.modes) do
        local items = {}
        for i, element in ipairs(HudPresets.ELEMENTS) do
            items[i] = HudPresets.defaultItem(element, HudPresets.show(id, mode.id, element))
        end
        modes[mode.id] = { name = mode.name, icon = mode.icon, switcher = true, items = items }
        order[m] = mode.id
    end
    local conditions, rules = {}, {}
    for i, c in ipairs(CONDITIONS) do conditions[i] = { name = c.name, label = c.label, expr = c.expr } end
    for i, r in ipairs(preset.rules or {}) do rules[i] = { when = r.when, mode = r.mode, hold = 0 } end
    return {
        format = format, version = version, name = preset.name, preset = id, changed = false,
        mode = order[1], order = order, modes = modes,
        conditions = conditions, rules = rules, otherwise = preset.otherwise or order[1], auto = true,
        pickHolds = "situation",
    }
end

return HudPresets
