-- The HUD profile: which HUD elements show and where, kept in `hud.toml` next to
-- user.ini so it can be read, shared and (later) edited. It holds the HUD's
-- modes; each mode lists its elements with their places (see HudElement) and
-- when each shows. The mode shown is `mode`; switching between modes comes later.
--
--   format = "ltr-hud-profile"
--   version = 1
--   name = "Limited"
--   preset = "limited"
--   changed = false
--   mode = "roaming"
--   order = ["roaming"]
--
--   [modes.roaming]
--   name = "Roaming"
--   items = [
--     { element = "speed-tape", show = "popup", anchor = "ret", x = 960, y = 540, size = 1, text = 1, opacity = 1 },
--     ...
--   ]
--
-- An item's place is an anchor and a point on the 1920 x 1080 reference, with a
-- size and a text size; an element that follows things in space has no place.
-- Its show is "always", "popup" (while it has news, and the popup time after)
-- or "hidden"; its opacity, how much it shows at most (from 0.1, so only its
-- show hides it).
--
-- The profile comes from a preset (`PRESETS`), the one Settings > HUD picks
-- (`GameState.ui.hudPreset`, kept in user.ini), changed or not (`changed`).
-- When the game reads hud.toml, the file wins: its preset becomes the pick, so
-- a lost or reset user.ini doesn't throw it away. Picking another preset later
-- starts the profile over from it. A missing hud.toml means the picked preset;
-- a broken one (not TOML, another format, no usable mode) is logged and
-- replaced by the picked preset, its text kept in hud_backup.toml. A file that
-- can't be read as text, or that a newer game made, is never replaced. Elements the game
-- doesn't know are left out with a warning; the elements a mode doesn't list
-- join it as its preset has them. Nothing in the file stops the game.

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
require("UI.HmGui.Components.Hud.Elements.FlightElements") -- the presets' elements
require("UI.HmGui.Components.Hud.Elements.TextElements")
require("UI.HmGui.Components.Hud.Elements.SensorElements")

local HudProfile = {}

local FORMAT, VERSION = "ltr-hud-profile", 1
local FILE_NAME = "hud.toml"

-- How hud.toml is laid out: these keys first, in this order (the rest sorted
-- after them), and each mode's items one to a line.
local FILE_LAYOUT = {
    order = { "format", "version", "name", "preset", "changed", "mode", "order", "modes",
        "element", "show", "anchor", "x", "y", "size", "text", "opacity", "items" },
    inline = { "items" },
}

-- The HUD's elements, in the order Settings > HUD lists them: flying, then the sensor
local ELEMENTS = { "speed-tape", "ship-panel", "travel-info", "zone-line", "camera-label",
    "radar", "target-panel", "edge-glow", "contacts-in-view", "target-brackets", "edge-markers" }
HudProfile.ELEMENTS = ELEMENTS

local SHOWS = {}
for _, show in ipairs(HudElement.SHOWS) do SHOWS[show] = true end

local function every(show)
    local shows = {}
    for _, id in ipairs(ELEMENTS) do shows[id] = show end
    return shows
end

-- The built-in presets: each makes a whole profile, one mode with every
-- element at its default place, shown as `shows` says. Limited keeps the
-- screen clear while roaming: most elements pop up with their news; the
-- camera label, the edge glow and the target's brackets always show; the
-- edge markers are hidden.
local PRESETS = {
    off = { name = "Off", mode = "Off", shows = every("hidden") },
    limited = {
        name = "Limited", mode = "Roaming",
        shows = {
            ["speed-tape"] = "popup", ["ship-panel"] = "popup", ["travel-info"] = "popup", ["zone-line"] = "popup",
            ["camera-label"] = "always", radar = "popup", ["target-panel"] = "popup", ["edge-glow"] = "always",
            ["contacts-in-view"] = "popup", ["target-brackets"] = "always", ["edge-markers"] = "hidden",
        },
    },
    full = { name = "Full", mode = "Full", shows = every("always") },
}
HudProfile.PRESET_IDS = { "off", "limited", "full" }
HudProfile.DEFAULT_PRESET = "limited"

--- An item for element `id` at its default place, shown as `show`.
local function defaultItem(id, show)
    local def = HudElement.get(id)
    local place = def and HudElement.defaultPlace(def)
    if not place then return { element = id, show = show, opacity = 1 } end
    return { element = id, show = show, anchor = place.anchor, x = place.x, y = place.y, size = place.size,
        text = place.text, opacity = 1 }
end

--- How preset `id` shows element `element` ("hidden" for one it doesn't list).
local function presetShow(id, element)
    return PRESETS[id].shows[element] or "hidden"
end

--- The name a preset shows in Settings.
---@param id string
function HudProfile.presetName(id) return PRESETS[id] and PRESETS[id].name or id end

--- A new profile from preset `id` (Limited if there is no such preset).
---@param id string
---@return table
function HudProfile.fromPreset(id)
    if not PRESETS[id] then id = HudProfile.DEFAULT_PRESET end
    local preset = PRESETS[id]
    local items = {}
    for i, element in ipairs(ELEMENTS) do items[i] = defaultItem(element, presetShow(id, element)) end
    return {
        format = FORMAT, version = VERSION, name = preset.name, preset = id, changed = false,
        mode = "roaming", order = { "roaming" }, modes = { roaming = { name = preset.mode, items = items } },
    }
end

local function number(v, lo, hi, default)
    if type(v) ~= "number" or v ~= v then return default end
    return math.max(lo, math.min(hi, v))
end

--- `data` (a decoded hud.toml) checked and tidied as a profile, or nil and why.
--- Unknown elements, repeats and malformed items are left out with a warning;
--- numbers are kept within their ranges; an item without a show, and an
--- element a mode doesn't list, are as the profile's preset has them.
---@param data any
---@return table|nil profile
---@return string|nil problem
---@return boolean|nil newer true when a newer game made it: its file is kept
function HudProfile.validate(data)
    if type(data) ~= "table" or data.format ~= FORMAT then return nil, "not a HUD profile (format)" end
    if type(data.version) ~= "number" then return nil, "no version" end
    if data.version > VERSION then return nil, "made by a newer game (version " .. data.version .. ")", true end
    if type(data.modes) ~= "table" then return nil, "no modes" end
    local preset = PRESETS[data.preset] and data.preset or HudProfile.DEFAULT_PRESET
    local profile = HudProfile.fromPreset(preset)
    profile.name = type(data.name) == "string" and data.name:sub(1, 60) or profile.name
    profile.changed = data.changed == true
    profile.modes, profile.order = {}, {}
    for id, mode in pairs(data.modes) do
        if type(id) == "string" and type(mode) == "table" and type(mode.items) == "table" then
            local items, listed = {}, {}
            for _, item in ipairs(mode.items) do
                local def = type(item) == "table" and HudElement.get(item.element)
                if not def then
                    Log.Warn("hud.toml: mode %s: no HUD element %s; left out", id,
                        tostring(type(item) == "table" and item.element))
                elseif listed[item.element] then
                    Log.Warn("hud.toml: mode %s: HUD element %s listed again; left out", id, item.element)
                else
                    listed[item.element] = true
                    local show = SHOWS[item.show] and item.show or presetShow(preset, item.element)
                    local clean = defaultItem(item.element, show)
                    if clean.anchor then
                        clean.anchor = HudElement.ANCHORS[item.anchor] and item.anchor or clean.anchor
                        clean.x = number(item.x, -1920, 3840, clean.x)
                        clean.y = number(item.y, -1080, 2160, clean.y)
                        clean.size = number(item.size, 0.25, 4, 1)
                        clean.text = number(item.text, 0.25, 4, 1)
                    end
                    clean.opacity = number(item.opacity, 0.1, 1, 1)
                    items[#items + 1] = clean
                end
            end
            for _, element in ipairs(ELEMENTS) do
                if not listed[element] then items[#items + 1] = defaultItem(element, presetShow(preset, element)) end
            end
            profile.modes[id] = { name = type(mode.name) == "string" and mode.name:sub(1, 40) or id, items = items }
        end
    end
    for _, id in ipairs(type(data.order) == "table" and data.order or {}) do
        if profile.modes[id] then profile.order[#profile.order + 1] = id end
    end
    local rest = {}
    for id in pairs(profile.modes) do
        local listed = false
        for _, o in ipairs(profile.order) do listed = listed or o == id end
        if not listed then rest[#rest + 1] = id end
    end
    table.sort(rest)
    for _, id in ipairs(rest) do profile.order[#profile.order + 1] = id end
    if #profile.order == 0 then return nil, "no usable mode" end
    profile.mode = profile.modes[data.mode] and data.mode or profile.order[1]
    return profile
end

--- The profile in `text` (hud.toml's), or nil and why.
---@param text string
function HudProfile.decode(text)
    local data, problem = Toml.Decode(text)
    if data == nil then return nil, "not TOML: " .. tostring(problem) end
    return HudProfile.validate(data)
end

--- The profile as hud.toml's text, its modes in their order.
---@param profile table
---@return string
function HudProfile.encode(profile)
    local order, listed = {}, {}
    for i, key in ipairs(FILE_LAYOUT.order) do order[i], listed[key] = key, true end
    for _, id in ipairs(type(profile.order) == "table" and profile.order or {}) do
        if not listed[id] then order[#order + 1], listed[id] = id, true end
    end
    return Toml.Encode(profile, { order = order, inline = FILE_LAYOUT.inline })
end

--- Where hud.toml lives: next to user.ini.
function HudProfile.path()
    return Config.paths.files .. FILE_NAME
end

--- Reads the profile at `path` (default hud.toml): the profile, or nil, why,
--- the file's text and whether a newer game made it (nil, nil when there is
--- no file).
---@param path string|nil
---@return table|nil profile
---@return string|nil problem
---@return string|nil text
---@return boolean|nil newer
function HudProfile.read(path)
    path = path or HudProfile.path()
    if not File.Exists(path) then return nil, nil end
    local text = File.Read(path)
    if not text then return nil, "can't be read as text" end
    -- Line ends read as they're written (\n), so a file saved with Windows
    -- line ends isn't taken for a changed one.
    text = text:gsub("\r\n", "\n")
    local profile, problem, newer = HudProfile.decode(text)
    return profile, problem, text, newer
end

--- Writes `profile` to `path` (default hud.toml). Returns whether it could
--- (why not is logged).
---@param profile table
---@param path string|nil
---@return boolean
function HudProfile.write(profile, path)
    return File.WriteCstr(path or HudProfile.path(), HudProfile.encode(profile))
end

-- The profile in use; `dirty` while hud.toml doesn't hold it; `brokenText`, a
-- broken hud.toml's text, kept in hud_backup.toml before it's replaced;
-- `kept`, why hud.toml is left alone (it can't be read as text, or a newer
-- game made it), else nil.
local current, dirty, brokenText, kept = nil, false, nil, nil

--- The profile in use: hud.toml's, read once (its preset becomes the pick),
--- else the picked preset's; a later pick of another preset starts it over.
--- The file is written only when the profile changes, so a hand-edited one
--- keeps its comments and layout until then.
---@return table
function HudProfile.current()
    local picked = PRESETS[GameState.ui.hudPreset] and GameState.ui.hudPreset or HudProfile.DEFAULT_PRESET
    if not current then
        local profile, problem, text, newer = HudProfile.read()
        if problem then
            Log.Warn("hud.toml: %s; using the %s preset", problem, HudProfile.presetName(picked))
            if text == nil then
                kept = "can't be read as text"
            elseif newer then
                kept = "was made by a newer game"
            else
                brokenText = text
            end
        end
        if profile then
            current, dirty = profile, false
        else
            current, dirty = HudProfile.fromPreset(picked), true
        end
        GameState.ui.hudPreset = current.preset
    elseif current.preset ~= picked then
        current, dirty = HudProfile.fromPreset(picked), true
    end
    return current
end

--- Writes the profile in use to hud.toml when the file doesn't hold it (none
--- yet, broken, or another preset picked since); never over a file that
--- can't be read as text or that a newer game made.
function HudProfile.save()
    HudProfile.current()
    if not dirty then return end
    if kept then
        Log.Warn("hud.toml %s, so it isn't replaced: move it away to save the HUD", kept)
        return
    end
    if brokenText then
        File.WriteCstr((HudProfile.path():gsub("%.toml$", "_backup.toml")), brokenText)
        brokenText = nil
    end
    if HudProfile.write(current) then dirty = false end
end

--- Forgets the profile in use, so the next `current` reads hud.toml again.
function HudProfile.reload()
    current, dirty, brokenText, kept = nil, false, nil, nil
end

--- Starts the profile in use over from the picked preset, dropping its changes.
function HudProfile.reset()
    HudProfile.current()
    current, dirty = HudProfile.fromPreset(current.preset), true
end

--- The profile in use as text, to compare with (`differsFrom`) or go back to
--- (`restore`) later.
---@return string
function HudProfile.snapshot()
    return HudProfile.encode(HudProfile.current())
end

--- Whether the profile in use differs from `snapshot`.
---@param snapshot string from `HudProfile.snapshot`
---@return boolean
function HudProfile.differsFrom(snapshot)
    return HudProfile.snapshot() ~= snapshot
end

--- Puts the profile in use back as it was in `snapshot`.
---@param snapshot string from `HudProfile.snapshot`
function HudProfile.restore(snapshot)
    local profile = HudProfile.decode(snapshot)
    if profile then current, dirty = profile, true end
end

--- The item for element `id` in the mode shown, or nil when it isn't in it.
---@param id string
---@return table|nil
function HudProfile.item(id)
    local profile = HudProfile.current()
    local mode = profile.modes[profile.mode]
    for _, item in ipairs(mode and mode.items or {}) do
        if item.element == id then return item end
    end
    return nil
end

--- When element `id` shows in the mode shown: one of `HudElement.SHOWS`
--- ("hidden" when the mode doesn't list it).
---@param id string
---@return string
function HudProfile.show(id)
    local item = HudProfile.item(id)
    return item and item.show or "hidden"
end

--- How much element `id` shows at most in the mode shown, 0 to 1 (0 when the
--- mode doesn't list it).
---@param id string
---@return number
function HudProfile.opacity(id)
    local item = HudProfile.item(id)
    return item and item.opacity or 0
end

--- Sets when element `id` shows in the mode shown: the profile is changed from
--- its preset, and hud.toml is written at the next save.
---@param id string
---@param show string one of `HudElement.SHOWS`
function HudProfile.setShow(id, show)
    local item = HudProfile.item(id)
    if not (item and SHOWS[show]) or item.show == show then return end
    item.show = show
    current.changed, dirty = true, true
end

--- An item's place, as HudElement takes it (nil for an element without one).
---@param item table
---@return HudPlace|nil
function HudProfile.placeOf(item)
    if not item.anchor then return nil end
    return { anchor = item.anchor, x = item.x, y = item.y, size = item.size, text = item.text }
end

return HudProfile
