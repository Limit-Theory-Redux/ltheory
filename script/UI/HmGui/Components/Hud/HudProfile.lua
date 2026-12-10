-- The HUD profile: which HUD elements show and where, kept in `hud.toml` next to
-- user.ini so it can be read, shared and (later) edited. It holds the HUD's
-- modes; each mode lists its elements with their places (see HudElement). The
-- mode shown is `mode`; switching between modes comes later.
--
--   format = "ltr-hud-profile"
--   version = 1
--   name = "Limited"
--   preset = "limited"
--   mode = "roaming"
--   order = ["roaming"]
--
--   [modes.roaming]
--   name = "Roaming"
--   items = [
--     { element = "speed-tape", anchor = "ret", x = 960, y = 540, size = 1, text = 1, opacity = 1 },
--     ...
--   ]
--
-- An item's place is an anchor and a point on the 1920 x 1080 reference, with a
-- size and a text size; an element that follows things in space has no place,
-- only its opacity. Opacity is kept but not drawn yet: HmGui can't fade a
-- whole element's layer.
--
-- The profile comes from a preset (`PRESETS`), the one Settings > HUD picks
-- (`GameState.ui.hudPreset`, kept in user.ini). When the game reads hud.toml,
-- the file wins: its preset becomes the pick, so a lost or reset user.ini
-- doesn't throw it away. Picking another preset later starts the profile over
-- from it. A missing hud.toml means the picked preset; a broken one (not TOML,
-- another format, a newer version, no usable mode) is logged and replaced by
-- the picked preset, its text kept in hud_backup.toml. A file that can't be
-- read as text is never replaced. Elements the game doesn't know are left out
-- with a warning. Nothing in the file stops the game.

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
require("UI.HmGui.Components.Hud.Elements.FlightElements") -- the presets' elements
require("UI.HmGui.Components.Hud.Elements.TextElements")

local HudProfile = {}

local FORMAT, VERSION = "ltr-hud-profile", 1
local FILE_NAME = "hud.toml"

-- How hud.toml is laid out: these keys first, in this order (the rest sorted
-- after them), and each mode's items one to a line.
local FILE_LAYOUT = {
    order = { "format", "version", "name", "preset", "mode", "order", "modes",
        "element", "anchor", "x", "y", "size", "text", "opacity", "items" },
    inline = { "items" },
}

-- The flight HUD's elements, in the order they draw
local FLIGHT_ELEMENTS = { "speed-tape", "ship-panel", "travel-info", "zone-line", "camera-label" }

--- An item for element `id` at its default place.
local function defaultItem(id)
    local def = HudElement.get(id)
    local place = def and HudElement.defaultPlace(def)
    if not place then return { element = id, opacity = 1 } end
    return { element = id, anchor = place.anchor, x = place.x, y = place.y, size = place.size, text = place.text,
        opacity = 1 }
end

local function oneMode(name, ids)
    local items = {}
    for i, id in ipairs(ids) do items[i] = defaultItem(id) end
    return { roaming = { name = name, items = items } }
end

-- The built-in presets: each makes a whole profile. Which elements pop up and
-- which always show, per mode, comes with per-element visibility; until then
-- Limited and Full hold the same elements.
local PRESETS = {
    off = { name = "Off", modes = function() return oneMode("Off", {}) end },
    limited = { name = "Limited", modes = function() return oneMode("Roaming", FLIGHT_ELEMENTS) end },
    full = { name = "Full", modes = function() return oneMode("Full", FLIGHT_ELEMENTS) end },
}
HudProfile.PRESET_IDS = { "off", "limited", "full" }
HudProfile.DEFAULT_PRESET = "limited"

--- The name a preset shows in Settings.
---@param id string
function HudProfile.presetName(id) return PRESETS[id] and PRESETS[id].name or id end

--- A new profile from preset `id` (Limited if there is no such preset).
---@param id string
---@return table
function HudProfile.fromPreset(id)
    if not PRESETS[id] then id = HudProfile.DEFAULT_PRESET end
    local preset = PRESETS[id]
    return {
        format = FORMAT, version = VERSION, name = preset.name, preset = id,
        mode = "roaming", order = { "roaming" }, modes = preset.modes(),
    }
end

local function number(v, lo, hi, default)
    if type(v) ~= "number" or v ~= v then return default end
    return math.max(lo, math.min(hi, v))
end

--- `data` (a decoded hud.toml) checked and tidied as a profile, or nil and why.
--- Unknown elements and malformed items are left out with a warning; numbers are
--- kept within their ranges.
---@param data any
---@return table|nil profile
---@return string|nil problem
---@return boolean|nil newer true when a newer game made it: its file is kept
function HudProfile.validate(data)
    if type(data) ~= "table" or data.format ~= FORMAT then return nil, "not a HUD profile (format)" end
    if type(data.version) ~= "number" then return nil, "no version" end
    if data.version > VERSION then return nil, "made by a newer game (version " .. data.version .. ")", true end
    if type(data.modes) ~= "table" then return nil, "no modes" end
    local profile = HudProfile.fromPreset(PRESETS[data.preset] and data.preset or HudProfile.DEFAULT_PRESET)
    profile.name = type(data.name) == "string" and data.name:sub(1, 60) or profile.name
    profile.modes, profile.order = {}, {}
    for id, mode in pairs(data.modes) do
        if type(id) == "string" and type(mode) == "table" and type(mode.items) == "table" then
            local items = {}
            for _, item in ipairs(mode.items) do
                local def = type(item) == "table" and HudElement.get(item.element)
                if not def then
                    Log.Warn("hud.toml: mode %s: no HUD element %s; left out", id,
                        tostring(type(item) == "table" and item.element))
                else
                    local clean = defaultItem(item.element)
                    if clean.anchor then
                        clean.anchor = HudElement.ANCHORS[item.anchor] and item.anchor or clean.anchor
                        clean.x = number(item.x, -1920, 3840, clean.x)
                        clean.y = number(item.y, -1080, 2160, clean.y)
                        clean.size = number(item.size, 0.25, 4, 1)
                        clean.text = number(item.text, 0.25, 4, 1)
                    end
                    clean.opacity = number(item.opacity, 0, 1, 1)
                    items[#items + 1] = clean
                end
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

--- An item's place, as HudElement takes it (nil for an element without one).
---@param item table
---@return HudPlace|nil
function HudProfile.placeOf(item)
    if not item.anchor then return nil end
    return { anchor = item.anchor, x = item.x, y = item.y, size = item.size, text = item.text }
end

return HudProfile
