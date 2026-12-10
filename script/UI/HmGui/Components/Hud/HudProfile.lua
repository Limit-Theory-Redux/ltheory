-- The HUD profile: which HUD elements show, when and where, kept in `hud.toml`
-- next to user.ini so it can be read, shared and (later) edited. It holds the
-- HUD's modes (Roaming, Travel, Combat...); each mode has a name, an icon (see
-- HudModeIcons), whether it's on the quick switcher, and its elements with
-- their places (see HudElement) and when each shows. `mode` is the mode in use,
-- kept in the file: `setMode` changes it and writes the file.
--
--   format = "ltr-hud-profile"
--   version = 1
--   name = "Limited"
--   preset = "limited"
--   changed = false
--   mode = "roaming"
--   order = ["roaming", "travel", ...]
--
--   [modes.roaming]
--   name = "Roaming"
--   icon = "roaming"
--   switcher = true
--   items = [
--     { element = "speed-tape", show = "popup", anchor = "ret", x = 960, y = 540, size = 1, text = 1, opacity = 1 },
--     ...
--   ]
--   ...
--
-- An item's place is an anchor and a point on the 1920 x 1080 reference, with a
-- size and a text size; an element that follows things in space has no place.
-- Its show is "always", "popup" (while it has news, and the popup time after)
-- or "hidden"; its opacity, how much it shows at most (from 0.1, so only its
-- show hides it).
--
-- The profile comes from a preset (HudPresets), the one Settings > HUD picks
-- (`GameState.ui.hudPreset`, kept in user.ini), changed or not (`changed`).
-- When the game reads hud.toml, the file wins: its preset becomes the pick, so
-- a lost or reset user.ini doesn't throw it away. Picking another preset later
-- starts the profile over from it. A missing hud.toml means the picked preset;
-- a broken one (not TOML, another format, no usable mode) is logged and
-- replaced by the picked preset, its text kept in hud_backup.toml. A file that
-- can't be read as text, or that a newer game made, is never replaced. Elements
-- the game doesn't know are left out with a warning; the elements a mode doesn't list
-- join it as its preset has them. The file's modes are kept as they are: a
-- mode can be added by writing it into the file. Nothing in the file stops the
-- game.

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudPresets = require("UI.HmGui.Components.Hud.HudPresets")

local HudProfile = {}

local FORMAT, VERSION = "ltr-hud-profile", 1
local FILE_NAME = "hud.toml"

-- How hud.toml is laid out: these keys first, in this order (the rest sorted
-- after them), and each mode's items one to a line.
local FILE_LAYOUT = {
    order = { "format", "version", "name", "preset", "changed", "mode", "order", "modes",
        "icon", "switcher", "element", "show", "anchor", "x", "y", "size", "text", "opacity", "items" },
    inline = { "items" },
}

local ELEMENTS = HudPresets.ELEMENTS
HudProfile.ELEMENTS = ELEMENTS
HudProfile.PRESET_IDS = HudPresets.IDS
HudProfile.DEFAULT_PRESET = HudPresets.DEFAULT

local SHOWS = {}
for _, show in ipairs(HudElement.SHOWS) do SHOWS[show] = true end

--- The name a preset shows in Settings.
---@param id string
function HudProfile.presetName(id) return HudPresets.name(id) end

--- A new profile from preset `id` (Limited if there is no such preset).
---@param id string
---@return table
function HudProfile.fromPreset(id)
    return HudPresets.profile(id, FORMAT, VERSION)
end

local function number(v, lo, hi, default)
    if type(v) ~= "number" or v ~= v then return default end
    return math.max(lo, math.min(hi, v))
end

--- Mode `id`'s items checked: unknown elements, repeats and malformed items
--- left out with a warning, numbers kept in range, and a missing show or
--- element as preset `preset` has it in that mode.
local function checkItems(preset, id, list)
    local items, listed = {}, {}
    for _, item in ipairs(list) do
        local def = type(item) == "table" and HudElement.get(item.element)
        if not def then
            local name = type(item) == "table" and item.element
            Log.Warn("hud.toml: mode %s: no HUD element %s; left out", id, tostring(name))
        elseif listed[item.element] then
            Log.Warn("hud.toml: mode %s: HUD element %s listed again; left out", id, item.element)
        else
            listed[item.element] = true
            local show = SHOWS[item.show] and item.show or HudPresets.show(preset, id, item.element)
            local clean = HudPresets.defaultItem(item.element, show)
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
        if not listed[element] then
            items[#items + 1] = HudPresets.defaultItem(element, HudPresets.show(preset, id, element))
        end
    end
    return items
end

--- `data` (a decoded hud.toml) checked and tidied as a profile, or nil and why.
--- Each mode keeps its items (see `checkItems`); a mode's missing name and
--- icon (or an icon the game doesn't have) are as its preset has them, else its
--- id and the default icon; a mode is on the quick switcher unless it says
--- `switcher = false`.
---@param data any
---@return table|nil profile
---@return string|nil problem
---@return boolean|nil newer true when a newer game made it: its file is kept
function HudProfile.validate(data)
    if type(data) ~= "table" or data.format ~= FORMAT then return nil, "not a HUD profile (format)" end
    if type(data.version) ~= "number" then return nil, "no version" end
    if data.version > VERSION then return nil, "made by a newer game (version " .. data.version .. ")", true end
    if type(data.modes) ~= "table" then return nil, "no modes" end
    local preset = HudPresets.has(data.preset) and data.preset or HudPresets.DEFAULT
    local profile = HudProfile.fromPreset(preset)
    profile.name = type(data.name) == "string" and data.name:sub(1, 60) or profile.name
    profile.changed = data.changed == true
    profile.modes, profile.order = {}, {}
    for id, mode in pairs(data.modes) do
        if type(id) == "string" and type(mode) == "table" and type(mode.items) == "table" then
            local base = HudPresets.mode(preset, id)
            profile.modes[id] = {
                name = type(mode.name) == "string" and mode.name:sub(1, 40) or base and base.name or id,
                icon = HudModeIcons.has(mode.icon) and mode.icon or base and base.icon or HudModeIcons.DEFAULT,
                switcher = mode.switcher ~= false,
                items = checkItems(preset, id, mode.items),
            }
        end
    end
    local listed = {} -- the modes `order` lists: in its order, once each; the rest after, by id
    for _, id in ipairs(type(data.order) == "table" and data.order or {}) do
        if profile.modes[id] and not listed[id] then
            listed[id] = true
            profile.order[#profile.order + 1] = id
        end
    end
    local rest = {}
    for id in pairs(profile.modes) do
        if not listed[id] then rest[#rest + 1] = id end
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
-- game made it), else nil; `previous`, the mode in use before the last switch
-- (for `back`).
local current, dirty, brokenText, kept, previous = nil, false, nil, nil, nil

--- The profile in use: hud.toml's, read once (its preset becomes the pick),
--- else the picked preset's; a later pick of another preset starts it over.
--- The file is written only when the profile changes, so a hand-edited one
--- keeps its comments and layout until then.
---@return table
function HudProfile.current()
    local picked = HudPresets.has(GameState.ui.hudPreset) and GameState.ui.hudPreset or HudProfile.DEFAULT_PRESET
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
        current, dirty, previous = HudProfile.fromPreset(picked), true, nil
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
    current, dirty, brokenText, kept, previous = nil, false, nil, nil, nil
end

--- Starts the profile in use over from the picked preset, dropping its changes.
function HudProfile.reset()
    HudProfile.current()
    current, dirty, previous = HudProfile.fromPreset(current.preset), true, nil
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

--- Puts the profile in use back as it was in `snapshot`; `back` then forgets
--- a previous mode that is the mode in use again.
---@param snapshot string from `HudProfile.snapshot`
function HudProfile.restore(snapshot)
    local profile = HudProfile.decode(snapshot)
    if not profile then return end
    current, dirty = profile, true
    if previous == profile.mode then previous = nil end
end

--- The modes' ids, in their order (read-only).
---@return string[]
function HudProfile.modeIds()
    return HudProfile.current().order
end

--- Mode `id` (default: the mode in use): its `name`, `icon`, `switcher` and
--- `items` (read-only), or nil when there is no such mode.
---@param id string|nil
---@return table|nil
function HudProfile.mode(id)
    local profile = HudProfile.current()
    return profile.modes[id or profile.mode]
end

--- The id of the mode in use.
---@return string
function HudProfile.modeInUse()
    return HudProfile.current().mode
end

--- Puts mode `id` in use and writes hud.toml, which keeps it. Returns whether
--- the mode in use changed (not for an unknown mode or the one in use).
---@param id string
---@return boolean
function HudProfile.setMode(id)
    local profile = HudProfile.current()
    if not profile.modes[id] or profile.mode == id then return false end
    previous, profile.mode, dirty = profile.mode, id, true
    HudProfile.save()
    return true
end

--- The mode in use before the last switch, or nil (none yet, or it's gone).
---@return string|nil
function HudProfile.previousMode()
    local profile = HudProfile.current()
    return previous and profile.modes[previous] and previous or nil
end

--- Goes back to the mode in use before the last switch. Returns whether it did.
---@return boolean
function HudProfile.back()
    local id = HudProfile.previousMode()
    return id ~= nil and HudProfile.setMode(id)
end

--- The ids of the modes on the quick switcher, in their order.
---@return string[]
function HudProfile.switcherModes()
    local profile, ids = HudProfile.current(), {}
    for _, id in ipairs(profile.order) do
        if profile.modes[id].switcher then ids[#ids + 1] = id end
    end
    return ids
end

--- Puts mode `id` on the quick switcher or takes it off: the profile is changed
--- from its preset, and hud.toml is written at the next save.
---@param id string
---@param on boolean
function HudProfile.setOnSwitcher(id, on)
    local mode = HudProfile.current().modes[id]
    if not mode or mode.switcher == (on == true) then return end
    mode.switcher = on == true
    current.changed, dirty = true, true
end

--- The item for element `id` in mode `modeId` (default: the mode in use), or
--- nil when it isn't in it.
---@param id string
---@param modeId string|nil
---@return table|nil
function HudProfile.item(id, modeId)
    local mode = HudProfile.mode(modeId)
    for _, item in ipairs(mode and mode.items or {}) do
        if item.element == id then return item end
    end
    return nil
end

--- When element `id` shows in mode `modeId` (default: the mode in use): one of
--- `HudElement.SHOWS` ("hidden" when the mode doesn't list it).
---@param id string
---@param modeId string|nil
---@return string
function HudProfile.show(id, modeId)
    local item = HudProfile.item(id, modeId)
    return item and item.show or "hidden"
end

--- How much element `id` shows at most in the mode in use, 0 to 1 (0 when the
--- mode doesn't list it).
---@param id string
---@return number
function HudProfile.opacity(id)
    local item = HudProfile.item(id)
    return item and item.opacity or 0
end

--- Sets when element `id` shows in mode `modeId` (default: the mode in use):
--- the profile is changed from its preset, and hud.toml is written at the next
--- save.
---@param id string
---@param show string one of `HudElement.SHOWS`
---@param modeId string|nil
function HudProfile.setShow(id, show, modeId)
    local item = HudProfile.item(id, modeId)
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
