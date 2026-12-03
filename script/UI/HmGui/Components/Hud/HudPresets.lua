-- The built-in HUD presets: Off, Limited and Full. Each makes a whole HUD
-- profile (see HudProfile): its modes, every element in each at its default
-- place, shown as the preset has it.
--
-- Limited has five modes: little on screen while roaming (most elements pop
-- up with their news), everything for a fight.
-- Off and Full have one mode each, every element hidden or always shown.

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
require("UI.HmGui.Components.Hud.Elements.FlightElements") -- the presets' elements
require("UI.HmGui.Components.Hud.Elements.TextElements")
require("UI.HmGui.Components.Hud.Elements.SensorElements")

local HudPresets = {}

--- The HUD's elements, in the order Settings > HUD lists them: flying, then the sensor.
HudPresets.ELEMENTS = { "speed-tape", "ship-panel", "travel-info", "zone-line", "camera-label",
    "radar", "target-panel", "edge-glow", "contacts-in-view", "target-brackets", "edge-markers" }
HudPresets.IDS = { "off", "limited", "full" }
HudPresets.DEFAULT = "limited"

local LETTERS = { a = "always", p = "popup", h = "hidden" }

--- The same letter for every element, one per mode.
local function every(letter, modes)
    local shows = {}
    for _, id in ipairs(HudPresets.ELEMENTS) do shows[id] = string.rep(letter, modes) end
    return shows
end

-- Each preset: its name, its modes (id, name, icon; see HudModeIcons) and,
-- per element, a letter per mode in that order: a always, p popup, h hidden.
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
            ["speed-tape"] = "papaa", ["ship-panel"] = "phhap", ["travel-info"] = "pahhh", ["zone-line"] = "pahhp",
            ["camera-label"] = "aaaaa", radar = "phaap", ["target-panel"] = "phaaa", ["edge-glow"] = "aaaaa",
            ["contacts-in-view"] = "phaah", ["target-brackets"] = "ahaaa", ["edge-markers"] = "hhaah",
        },
    },
    full = { name = "Full", modes = { { id = "full", name = "Full", icon = "full" } }, shows = every("a", 1) },
}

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
--- as its first, an element it doesn't list always.
---@param id string
---@param modeId string
---@param element string
---@return string
function HudPresets.show(id, modeId, element)
    local preset = PRESETS[id] or PRESETS[HudPresets.DEFAULT]
    local letters = preset.shows[element]
    if not letters then return "always" end
    local i = modeIndex(preset, modeId) or 1
    return LETTERS[letters:sub(i, i)] or "always"
end

--- An item for element `id` at its default place, shown as `show`.
---@param id string
---@param show string
function HudPresets.defaultItem(id, show)
    local def = HudElement.get(id)
    local place = def and HudElement.defaultPlace(def)
    if not place then return { element = id, show = show, opacity = 1 } end
    return { element = id, show = show, anchor = place.anchor, x = place.x, y = place.y, size = place.size,
        text = place.text, opacity = 1 }
end

--- A new profile from preset `id` (the default preset if there is no such one),
--- in the format `format` and version `version`; its first mode in use.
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
    return {
        format = format, version = version, name = preset.name, preset = id, changed = false,
        reference = { 1920, 1080 }, mode = order[1], order = order, modes = modes,
    }
end

return HudPresets
