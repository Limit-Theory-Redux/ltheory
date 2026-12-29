-- The HUD profile: which HUD elements show, when and where, kept in `hud.toml`
-- next to user.ini so it can be read, edited and shared. It holds the
-- HUD's modes (Roaming, Travel, Combat...); each mode has a name, an icon (see
-- HudModeIcons), whether it's on the quick switcher, and its elements with
-- their places (see HudElement) and when each shows. `mode` is the mode the
-- game starts in: `setMode`, the player's pick, puts a mode in use and writes
-- it to the file. Its rules switch the mode in use only (see HudRules and
-- HudModeRules); the file never gets theirs.
--
--   format = "ltr-hud-profile"
--   version = 3
--   name = "Limited"
--   preset = "limited"
--   changed = false
--   mode = "roaming"
--   order = ["roaming", "travel", ...]
--   auto = true
--   pickHolds = "situation"
--   otherwise = "roaming"
--
--   [[conditions]]
--   name = "under_fire"
--   label = "under fire"
--   expr = "since(hit) < 8s"
--   ...
--
--   [[rules]]
--   when = "under_fire"
--   mode = "combat"
--   hold = 0
--   ...
--
--   [modes.roaming]
--   name = "Roaming"
--   icon = "roaming"
--   switcher = true
--   items = [
--     { element = "speed-tape", show = "popup", anchor = "ret", x = 960, y = 540, size = 1, text = 1, ... },
--     ...
--   ]
--   ...
--
-- An item's place is an anchor and a point on the 1920 x 1080 reference, with a
-- size, a text size and a turn in degrees (`rotate` clockwise, `tiltBack` and
-- `turnIn`, see HudTurn; each left out at 0); an element that follows things
-- in space has no place.
-- Its show is "always", "popup" (while it has news, and the popup time after)
-- or "hidden"; its opacity, how much it shows at most (from 0.1, so only its
-- show hides it). After those come the element's options, by key (HudOptions;
-- a colour as "#rrggbb"). Every mode lists the built-in elements; a mod's
-- element is listed in the modes it was added to (HudProfileItems), and kept,
-- not drawn, while it isn't on (HudMods).
--
-- The rules: `conditions` are named rules other rules can use, `rules` are
-- tried in order, the first that holds (or held less than `hold` seconds ago)
-- picking its mode, and `otherwise` when none does. `auto` turns them on and
-- off; `pickHolds` says how long a mode picked by hand holds while they're on:
-- "situation" (until the rules would pick another mode) or "auto" (until the
-- player picks Auto). A file without conditions or rules gets its preset's.
--
-- The profile comes from a preset (HudPresets), the one Settings > HUD picks
-- (`GameState.ui.hudPreset`, kept in user.ini), changed or not (`changed`).
-- When the game reads hud.toml, the file wins: its preset becomes the pick, so
-- a lost or reset user.ini doesn't throw it away. Picking another preset later
-- starts the profile over from it. A missing hud.toml means the picked preset;
-- a broken one (not TOML, another format, no usable mode) is logged and
-- replaced by the picked preset, its text kept in hud_backup.toml. A file that
-- can't be read as text, or that a newer game made, is never replaced. A file
-- of an older version takes a preset's changed default where it has the former one.
-- Elements the game doesn't know are left out with a warning; the elements a
-- mode doesn't list join it as its preset has them. The file's modes are kept
-- as they are, up to MAX_MODES of them, MAX_SWITCHER on the quick switcher.
-- Settings > HUD adds, renames and deletes modes (`addMode`, `editMode`,
-- `removeMode`); a mode can also be added by writing it into the file. A rule
-- for a mode the file doesn't have is left out with a warning; a rule that
-- doesn't read is kept, with a warning, and never holds until it's fixed.
-- Nothing in the file stops the game.

local ComponentState = require("UI.HmGui.UICore.ComponentState")
local ComponentTree = require("UI.HmGui.UICore.ComponentTree")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudMods = require("UI.HmGui.Components.Hud.HudMods")
local HudOptions = require("UI.HmGui.Components.Hud.HudOptions")
local HudPresets = require("UI.HmGui.Components.Hud.HudPresets")
local HudProfileCheck = require("UI.HmGui.Components.Hud.HudProfileCheck")

local HudProfile = {}

local FILE_NAME = HudProfileCheck.FILE_NAME

-- How hud.toml is laid out: these keys first, in this order (the rest sorted
-- after them), and each mode's items one to a line.
local FILE_LAYOUT = {
    order = { "format", "version", "name", "label", "expr", "when", "preset", "changed", "mode",
        "hold", "order", "auto", "pickHolds", "otherwise", "conditions", "rules", "modes",
        "icon", "switcher", "element", "show", "anchor", "x", "y", "size", "text", "rotate", "tiltBack", "turnIn",
        "opacity", "items" },
    inline = { "items" },
}

local ELEMENTS = HudPresets.ELEMENTS
HudProfile.ELEMENTS = ELEMENTS
HudProfile.PRESET_IDS = HudPresets.IDS
HudProfile.DEFAULT_PRESET = HudPresets.DEFAULT
HudProfile.MAX_MODES = HudProfileCheck.MAX_MODES       -- the modes a profile holds at most
HudProfile.MAX_SWITCHER = HudProfileCheck.MAX_SWITCHER -- the modes on the quick switcher at most
HudProfile.NAME_LENGTH = HudProfileCheck.NAME_LENGTH   -- a mode's name, in bytes at most

HudProfile.MAX_RULES = HudProfileCheck.MAX_RULES           -- what Settings' list has room for
HudProfile.MAX_CONDITIONS = HudProfileCheck.MAX_CONDITIONS -- the same

local SHOWS, RESERVED = HudProfileCheck.SHOWS, HudProfileCheck.RESERVED
local number, cut, takePlace = HudProfileCheck.number, HudProfileCheck.cut, HudProfileCheck.takePlace
local TEXT_LENGTH, LABEL_LENGTH = HudProfileCheck.TEXT_LENGTH, HudProfileCheck.LABEL_LENGTH
local OPACITY = HudElement.LIMITS.opacity

--- The name a preset shows in Settings.
---@param id string
function HudProfile.presetName(id) return HudPresets.name(id) end

--- A new profile from preset `id` (Limited if there is no such preset).
---@param id string
---@return table
function HudProfile.fromPreset(id)
    return HudPresets.profile(id, HudProfileCheck.FORMAT, HudProfileCheck.VERSION)
end

--- `data` (a decoded hud.toml) checked and tidied as a profile, or nil and why
--- (see `HudProfileCheck.validate`).
---@param data any
---@param check HudProfileCheckArgs|nil
---@return table|nil profile
---@return string|nil problem
---@return boolean|nil newer true when a newer game made it: its file is kept
function HudProfile.validate(data, check)
    return HudProfileCheck.validate(data, check)
end

--- The profile in `text` (hud.toml's), or nil and why.
---@param text string
---@param check HudProfileCheckArgs|nil
function HudProfile.decode(text, check)
    local data, problem = Toml.Decode(text)
    if data == nil then return nil, "not TOML: " .. tostring(problem) end
    return HudProfile.validate(data, check)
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
-- `leftAlone`, why hud.toml is left alone (it can't be read as text, or a newer
-- game made it), else nil; `previous`, the mode in use before the last switch
-- (for `back`); `savedMode`, the mode hud.toml keeps, which the profile's
-- `mode` (the mode in use) leaves while the rules switch.
local current, dirty, brokenText, leftAlone, previous, savedMode = nil, false, nil, nil, nil, nil
-- How many changes the profile in use has had (see `keep`), and the mods'
-- elements' generation it was checked with (HudMods)
local edits, modsChecked = 0, nil

--- Marks the profile in use as changed from its preset, to be written at the
--- next save. Every change to the profile in use calls it, or replaces the
--- profile: `keep` sets elements again only when the profile, the mode or this
--- count of changes moved.
local function changed()
    current.changed, dirty, edits = true, true, edits + 1
end

--- The profile in use as hud.toml keeps it: the saved mode in place of the mode in use.
local function persisted()
    local profile = {}
    for key, value in pairs(current) do profile[key] = value end
    profile.mode = savedMode
    return profile
end

--- Marks the profile in use as changed, for code that changes its items
--- itself (HudProfileItems).
function HudProfile.markChanged()
    changed()
end

--- Checks the profile in use again after mods' elements were turned on or
--- off: the items of those turned on are tidied as theirs (HudProfileCheck).
local function recheck()
    local profile, problem = HudProfile.validate(current, { quiet = true })
    if profile then
        current, edits = profile, edits + 1
    else
        Log.Warn("%s: can't be checked against the mods' elements (%s); kept as it was", FILE_NAME, problem)
    end
end

--- The profile in use: hud.toml's, read once (its preset becomes the pick),
--- else the picked preset's; a later pick of another preset starts it over.
--- The file is written only when the profile changes, so a hand-edited one
--- keeps its comments and layout until then. The mods' elements are loaded
--- before it's first read (HudMods).
---@return table
function HudProfile.current()
    HudMods.ensure()
    if current and modsChecked ~= HudMods.generation() then recheck() end
    modsChecked = HudMods.generation()
    local picked = HudPresets.has(GameState.ui.hudPreset) and GameState.ui.hudPreset or HudProfile.DEFAULT_PRESET
    if not current then
        local profile, problem, text, newer = HudProfile.read()
        if problem then
            Log.Warn("hud.toml: %s; using the %s preset", problem, HudProfile.presetName(picked))
            if text == nil then
                leftAlone = "can't be read as text"
            elseif newer then
                leftAlone = "was made by a newer game"
            else
                brokenText = text
            end
        end
        if profile then
            current, dirty = profile, false
        else
            current, dirty = HudProfile.fromPreset(picked), true
        end
        savedMode = current.mode
        GameState.ui.hudPreset = current.preset
    elseif current.preset ~= picked then
        current, dirty, previous = HudProfile.fromPreset(picked), true, nil
        savedMode = current.mode
    end
    return current
end

--- Writes the profile in use to hud.toml when the file doesn't hold it (none
--- yet, broken, or another preset picked since); never over a file that
--- can't be read as text or that a newer game made.
function HudProfile.save()
    HudProfile.current()
    if not dirty then return end
    if leftAlone then
        Log.Warn("hud.toml %s, so it isn't replaced: move it away to save the HUD", leftAlone)
        return
    end
    if brokenText then
        File.WriteCstr((HudProfile.path():gsub("%.toml$", "_backup.toml")), brokenText)
        brokenText = nil
    end
    if HudProfile.write(persisted()) then dirty = false end
end

--- Forgets the profile in use, so the next `current` reads hud.toml again.
function HudProfile.reload()
    current, dirty, brokenText, leftAlone, previous, savedMode = nil, false, nil, nil, nil, nil
end

--- Starts the profile in use over from the picked preset, dropping its changes.
function HudProfile.reset()
    HudProfile.current()
    current, dirty, previous = HudProfile.fromPreset(current.preset), true, nil
    savedMode = current.mode
end

--- The profile in use as text, as hud.toml would keep it (the saved mode, not
--- the mode in use), to compare with (`differsFrom`) or go back to (`restore`)
--- later.
---@return string
function HudProfile.snapshot()
    HudProfile.current()
    return HudProfile.encode(persisted())
end

--- Whether the profile in use differs from `snapshot`.
---@param snapshot string from `HudProfile.snapshot`
---@return boolean
function HudProfile.differsFrom(snapshot)
    return HudProfile.snapshot() ~= snapshot
end

--- Makes `profile` (checked, as `validate` gives it) the profile in use, as an
--- import does: it keeps the picked preset, is changed from it, and is written
--- to hud.toml at the next save. The saved mode stays when `profile` has it.
---@param profile table
function HudProfile.adopt(profile)
    HudProfile.current()
    profile.preset = current.preset
    if not profile.modes[savedMode] then savedMode = profile.mode end
    current = profile
    changed()
end

--- Puts the profile in use back as it was in `snapshot`, its saved mode too.
--- The mode in use goes back with the saved mode, unless the rules put it in
--- use (it isn't the saved mode) and the snapshot has it: then it stays.
--- `back` then forgets a previous mode that is the mode in use again.
---@param snapshot string from `HudProfile.snapshot`
function HudProfile.restore(snapshot)
    local profile, problem = HudProfile.decode(snapshot)
    if not profile then
        Log.Warn("HUD profile: a snapshot can't be put back: %s", tostring(problem))
        return
    end
    local inUse = HudProfile.current().mode
    local keep = inUse ~= savedMode and profile.modes[inUse] ~= nil
    savedMode = profile.mode
    if keep then profile.mode = inUse end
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

--- Puts mode `id` in use for now, as the rules' switches do: hud.toml keeps
--- the mode it has, now and at later saves, and the rules pick again when the
--- game starts. Returns whether the mode in use changed (not for an unknown
--- mode or the one in use).
---@param id string
---@return boolean
function HudProfile.useMode(id)
    local profile = HudProfile.current()
    if not profile.modes[id] or profile.mode == id then return false end
    previous, profile.mode = profile.mode, id
    return true
end

--- Puts mode `id` in use and keeps it in hud.toml as the mode the game starts
--- in: written now, or with `unsaved` at the next save (Settings writes when
--- it closes). Returns whether the mode in use changed.
---@param id string
---@param unsaved boolean|nil
---@return boolean
function HudProfile.setMode(id, unsaved)
    if not HudProfile.current().modes[id] then return false end
    local switched = HudProfile.useMode(id)
    if savedMode ~= id then
        savedMode, dirty = id, true
        if not unsaved then HudProfile.save() end
    end
    return switched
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

--- Whether mode `id` can be on the quick switcher: it's on it, or fewer than
--- MAX_SWITCHER modes are.
---@param id string
---@return boolean
function HudProfile.canBeOnSwitcher(id)
    local mode = HudProfile.current().modes[id]
    return mode ~= nil and (mode.switcher or #HudProfile.switcherModes() < HudProfile.MAX_SWITCHER)
end

--- Puts mode `id` on the quick switcher (while `canBeOnSwitcher`) or takes it
--- off: the profile is changed from its preset, and hud.toml is written at the
--- next save.
---@param id string
---@param on boolean
function HudProfile.setOnSwitcher(id, on)
    local mode = HudProfile.current().modes[id]
    if not mode or mode.switcher == (on == true) or on and not HudProfile.canBeOnSwitcher(id) then return end
    mode.switcher = on == true
    changed()
end

local function trim(text)
    return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

--- What's wrong with `name` as the name of mode `id` (nil: a new mode), or nil
--- when nothing is: it isn't empty, has at most NAME_LENGTH bytes once
--- trimmed, and no other mode has it (whatever the case).
---@param name string
---@param id string|nil
---@return string|nil
function HudProfile.modeNameProblem(name, id)
    name = trim(name)
    if name == "" then return "Give the mode a name." end
    if #name > HudProfile.NAME_LENGTH then return "The name is too long." end
    for other, mode in pairs(HudProfile.current().modes) do
        if other ~= id and mode.name:lower() == name:lower() then
            return "Another mode is called " .. mode.name .. "."
        end
    end
    return nil
end

--- Whether another mode can be added: the profile has fewer than MAX_MODES.
---@return boolean
function HudProfile.canAddMode()
    return #HudProfile.current().order < HudProfile.MAX_MODES
end

--- A new mode's id in `profile`, made from its `name`: its ASCII letters and
--- digits in lowercase, the rest as "_", at most 24 bytes, with a number added
--- when another mode has it ("mining_2"). Never one of the `RESERVED` ids.
---@param profile table
---@param name string
---@return string
function HudProfile.newModeId(profile, name)
    local base = name:lower():gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", ""):sub(1, 24)
    if base == "" then base = "mode" end
    local id, n = base, 1
    while profile.modes[id] or RESERVED[id] do
        n = n + 1
        id = base .. "_" .. n
    end
    return id
end

--- Adds a mode called `name` (trimmed) with icon `icon`, after the others, on
--- the quick switcher when `switcher` (and it has room). Its elements show and
--- sit as in mode `from`; with `from` "hidden" or "always", each element shows
--- so, at its default place. Returns the new mode's id (made from its name, and
--- kept when it's renamed), or nil and why not: too many modes, or the name's
--- problem.
---@param name string
---@param icon string one of `HudModeIcons.NAMES` (else the default icon)
---@param from string a mode's id, "hidden" or "always"
---@param switcher boolean
---@return string|nil id
---@return string|nil problem
function HudProfile.addMode(name, icon, from, switcher)
    local profile = HudProfile.current()
    if not HudProfile.canAddMode() then return nil, "A HUD has at most " .. HudProfile.MAX_MODES .. " modes." end
    local problem = HudProfile.modeNameProblem(name)
    if problem then return nil, problem end
    local items, source = {}, profile.modes[from]
    if source then
        for i, item in ipairs(source.items) do
            local copy = {}
            for k, v in pairs(item) do copy[k] = v end
            items[i] = copy
        end
    else
        local show = from == "always" and "always" or "hidden"
        for i, element in ipairs(ELEMENTS) do items[i] = HudPresets.defaultItem(element, show) end
    end
    name = trim(name)
    local id = HudProfile.newModeId(profile, name)
    profile.modes[id] = {
        name = name,
        icon = HudModeIcons.has(icon) and icon or HudModeIcons.DEFAULT,
        switcher = switcher == true and #HudProfile.switcherModes() < HudProfile.MAX_SWITCHER,
        items = items,
    }
    profile.order[#profile.order + 1] = id
    changed()
    return id, nil
end

--- Renames mode `id` (trimmed) and gives it icon `icon` (an unknown icon keeps
--- its own). Its id stays, so the rules that show it keep working. Returns
--- whether it could: not for an unknown mode or a name with a problem.
---@param id string
---@param name string
---@param icon string
---@return boolean
function HudProfile.editMode(id, name, icon)
    local mode = HudProfile.current().modes[id]
    if not mode or HudProfile.modeNameProblem(name, id) then return false end
    name, icon = trim(name), HudModeIcons.has(icon) and icon or mode.icon
    if mode.name ~= name or mode.icon ~= icon then
        mode.name, mode.icon = name, icon
        changed()
    end
    return true
end

--- Why mode `id` can't be deleted, in words, or nil when it can: it's the only
--- mode, a rule shows it, or (while the rules are on) Otherwise does.
---@param id string
---@return string|nil
function HudProfile.whyKeepMode(id)
    local profile = HudProfile.current()
    if not profile.modes[id] then return "There is no such mode." end
    if #profile.order <= 1 then return "It's the only mode." end
    local rules = {}
    for i, r in ipairs(profile.rules) do
        if r.mode == id then rules[#rules + 1] = tostring(i) end
    end
    if #rules == 1 then return "Rule " .. rules[1] .. " shows it: change or remove that rule first." end
    if #rules > 1 then return "Rules " .. table.concat(rules, ", ") .. " show it: change or remove them first." end
    if profile.auto and profile.otherwise == id then return "Otherwise shows it: pick another mode there first." end
    return nil
end

--- Deletes mode `id`, unless `whyKeepMode` says why not. When it was the mode
--- for Otherwise (the rules off), that becomes the first mode; when it was in
--- use, Otherwise's mode is put in use. Returns whether it did.
---@param id string
---@return boolean
function HudProfile.removeMode(id)
    if HudProfile.whyKeepMode(id) then return false end
    local profile = HudProfile.current()
    profile.modes[id] = nil
    for i, other in ipairs(profile.order) do
        if other == id then
            table.remove(profile.order, i)
            break
        end
    end
    if profile.otherwise == id then profile.otherwise = profile.order[1] end
    if profile.mode == id then profile.mode = profile.otherwise end
    if previous == id then previous = nil end
    changed()
    return true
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

--- When element `id` shows now, as the game draws it: as the mode in use has it, but always while the cursor is
--- `free` for an element that marks what the cursor picks (its declaration's `marks`), unless the HUD is off.
---@param id string
---@param free boolean|nil
---@return string
function HudProfile.showing(id, free)
    local def = free and HudElement.declaration(id)
    if def and def.marks and HudProfile.current().preset ~= "off" then return "always" end
    return HudProfile.show(id)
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
    changed()
end

--- Sets where element `id` sits in mode `modeId` (default: the mode in use):
--- `place`'s anchor, point, size, text size and turn, kept in range as hud.toml's
--- are (what it lacks stays). An element without a place stays as it is.
---@param id string
---@param place table a `HudPlace`, or some of its fields
---@param modeId string|nil
function HudProfile.setPlace(id, place, modeId)
    local item = HudProfile.item(id, modeId)
    if not (item and item.anchor) then return end
    local before = HudProfile.placeOf(item)
    takePlace(item, place)
    local after = HudProfile.placeOf(item)
    for key, value in pairs(before) do
        if after[key] ~= value then
            changed()
            return
        end
    end
end

--- Sets how much element `id` shows at most in mode `modeId` (default: the
--- mode in use), kept within `HudElement.LIMITS.opacity` (0.1 to 1).
---@param id string
---@param opacity number
---@param modeId string|nil
function HudProfile.setOpacity(id, opacity, modeId)
    local item = HudProfile.item(id, modeId)
    local value = item and number(opacity, OPACITY[1], OPACITY[2], item.opacity)
    if not item or value == item.opacity then return end
    item.opacity = value
    changed()
end

--- Whether the rules switch the modes (Settings > HUD's switch).
---@return boolean
function HudProfile.auto()
    return HudProfile.current().auto
end

--- How long a mode picked by hand holds while the rules are on: "situation"
--- (until they would pick another mode) or "auto" (until Auto is picked).
---@return string
function HudProfile.pickHolds()
    return HudProfile.current().pickHolds
end

--- The rules ({ when, mode, hold }), in order (read-only; `setRules` replaces
--- them, so a new list means the rules changed).
---@return table[]
function HudProfile.rules()
    return HudProfile.current().rules
end

--- The conditions ({ name, label, expr }) the rules can use (read-only).
---@return table[]
function HudProfile.conditions()
    return HudProfile.current().conditions
end

--- The mode the rules pick when none of them holds.
---@return string
function HudProfile.otherwise()
    return HudProfile.current().otherwise
end

--- Turns the rules' switching on or off.
---@param on boolean
function HudProfile.setAuto(on)
    if HudProfile.current().auto == (on == true) then return end
    current.auto = on == true
    changed()
end

--- Sets how long a mode picked by hand holds: "situation" or "auto".
---@param holds string
function HudProfile.setPickHolds(holds)
    if holds ~= "situation" and holds ~= "auto" or HudProfile.current().pickHolds == holds then return end
    current.pickHolds = holds
    changed()
end

--- Sets the mode for when no rule holds (an unknown mode is ignored).
---@param id string
function HudProfile.setOtherwise(id)
    local profile = HudProfile.current()
    if not profile.modes[id] or profile.otherwise == id then return end
    profile.otherwise = id
    changed()
end

--- Replaces the rules with copies of `rules` ({ when, mode, hold }); rules for
--- modes the profile doesn't have are left out, and those past `MAX_RULES`.
---@param rules table[]
function HudProfile.setRules(rules)
    local profile, list = HudProfile.current(), {}
    for _, r in ipairs(rules) do
        if profile.modes[r.mode] and type(r.when) == "string" and #list < HudProfile.MAX_RULES then
            list[#list + 1] = { when = r.when:sub(1, TEXT_LENGTH), mode = r.mode, hold = number(r.hold, 0, 60, 0) }
        end
    end
    profile.rules = list
    changed()
end

--- Replaces the conditions with copies of `conditions` ({ name, label, expr }),
--- up to `MAX_CONDITIONS`.
---@param conditions table[]
function HudProfile.setConditions(conditions)
    local list = {}
    for i = 1, math.min(#conditions, HudProfile.MAX_CONDITIONS) do
        local c = conditions[i]
        local label = cut(c.label or c.name, LABEL_LENGTH)
        list[i] = { name = c.name, label = label, expr = (c.expr or ""):sub(1, TEXT_LENGTH) }
    end
    HudProfile.current().conditions = list
    changed()
end

-- The profile, mode and changes each list of elements was last kept on, by list.
local kept = setmetatable({}, { __mode = "k" })

--- The fields `element` takes from its item in mode `modeId`: the item's
--- own, its options as the element's state takes them (a colour as a Color;
--- one it can't take is left as it was, with a warning); hidden without an item.
local function fieldsOf(item, element, modeId)
    if not item then return { show = "hidden", opacity = OPACITY[1] } end
    local fields = {}
    for key, value in pairs(item) do
        if key ~= "element" then fields[key] = value end
    end
    for _, field in ipairs(HudElement.declarationOf(element).options) do
        if fields[field.key] ~= nil then
            local value, problem = HudOptions.value(field, fields[field.key])
            if value == nil then
                Log.Warn("%s: mode %s: %s's %s is %s; left as it was", FILE_NAME, modeId, item.element, field.key,
                    problem)
            end
            fields[field.key] = value
        end
    end
    return fields
end

--- Keeps `elements` (from `HudElement.create`) as mode `modeId` (default: the
--- mode in use) has them: sets each one's fields (when it shows, its place,
--- size, text size, turn, opacity and options) from its item, or hides one the
--- mode doesn't list. Call it every frame before they update: it sets them again only when
--- the profile, the mode or an item changed since the last call for that list.
--- Fields set another way in between (a view's `applyOverrides`, which resets
--- them all) stay as they are until then: don't override the fields of a list
--- it keeps.
---@param elements table[]
---@param modeId string|nil
function HudProfile.keep(elements, modeId)
    local profile = HudProfile.current()
    local id = modeId or profile.mode
    local last = kept[elements]
    if last and last.profile == profile and last.mode == id and last.edits == edits then return end
    kept[elements] = { profile = profile, mode = id, edits = edits }

    local items = {}
    for _, item in ipairs(profile.modes[id] and profile.modes[id].items or {}) do items[item.element] = item end
    local values = {}
    for _, element in ipairs(elements) do
        local elementId = ComponentState.id(element.state)
        values[elementId] = fieldsOf(items[elementId], element, id)
    end
    for _, problem in ipairs(ComponentTree.apply(elements, values)) do
        Log.Warn("%s: mode %s: %s", FILE_NAME, id, problem)
    end
end

--- Takes default places that changed while the game runs (Lua hot reloading): in every mode, an item that sits
--- at the old one moves to the new one. The elements get their fields again at the next `keep`.
---@param moved table<string, { from: HudPlace, to: HudPlace }> by element id
function HudProfile.defaultsMoved(moved)
    edits = edits + 1
    if not current then return end
    for _, mode in pairs(current.modes) do
        for _, item in ipairs(mode.items) do
            local move = moved[item.element]
            if move and item.anchor == move.from.anchor and item.x == move.from.x and item.y == move.from.y then
                item.anchor, item.x, item.y = move.to.anchor, move.to.x, move.to.y
                dirty = true
            end
        end
    end
end

--- An item's place, as HudElement takes it (nil for an element without one).
---@param item table
---@return HudPlace|nil
function HudProfile.placeOf(item)
    if not item.anchor then return nil end
    return { anchor = item.anchor, x = item.x, y = item.y, size = item.size, text = item.text,
        rotate = item.rotate or 0, tiltBack = item.tiltBack or 0, turnIn = item.turnIn or 0 }
end

return HudProfile
