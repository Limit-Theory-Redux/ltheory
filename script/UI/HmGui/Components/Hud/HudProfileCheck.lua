-- Checks a decoded hud.toml as a HUD profile and tidies it (HudProfile
-- describes the file): what can't be used is left out with a warning, numbers
-- are kept in range, and what's missing is as the profile's preset has it.

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudMods = require("UI.HmGui.Components.Hud.HudMods")
local HudOptions = require("UI.HmGui.Components.Hud.HudOptions")
local HudPresets = require("UI.HmGui.Components.Hud.HudPresets")
local HudRules = require("UI.HmGui.Components.Hud.HudRules")

local HudProfileCheck = {}

local LIMITS = HudElement.LIMITS

local FORMAT, VERSION = "ltr-hud-profile", 3
HudProfileCheck.FORMAT, HudProfileCheck.VERSION = FORMAT, VERSION
HudProfileCheck.MAX_MODES = 16    -- the modes a profile holds at most
HudProfileCheck.MAX_SWITCHER = 8  -- the modes on the quick switcher at most: with Auto, number keys 1 to 9
HudProfileCheck.NAME_LENGTH = 40  -- a mode's name, in bytes at most
--- At most this many rules and conditions: what Settings' lists have room for.
HudProfileCheck.MAX_RULES, HudProfileCheck.MAX_CONDITIONS = 7, 8
--- A rule's text and a condition's label, in bytes at most (as HudRules has them).
HudProfileCheck.TEXT_LENGTH, HudProfileCheck.LABEL_LENGTH = HudRules.TEXT_LENGTH, HudRules.NAME_LENGTH
local TEXT_LENGTH, LABEL_LENGTH = HudProfileCheck.TEXT_LENGTH, HudProfileCheck.LABEL_LENGTH

-- Mode ids that mean something else: the quick switcher's Auto, and what
-- `HudProfile.addMode` starts a new mode from besides another mode
local RESERVED = { auto = "the quick switcher's Auto", hidden = "a new mode's start", always = "a new mode's start" }
HudProfileCheck.RESERVED = RESERVED

local ELEMENTS = HudPresets.ELEMENTS

-- The shows an item can have, as a set.
local SHOWS = {}
for _, show in ipairs(HudElement.SHOWS) do SHOWS[show] = true end
HudProfileCheck.SHOWS = SHOWS

--- `text` cut to at most `n` bytes, without splitting a character.
local function cut(text, n)
    if not text:sub(n + 1, n + 1):match("[\128-\191]") then return text:sub(1, n) end
    return (text:sub(1, n):gsub("[\192-\255][\128-\191]*$", ""))
end

-- How a profile is being checked: `from` names where it came from, in the
-- warnings; `notes`, when given, keeps them; `quiet` logs none.
local FILE_NAME = "hud.toml"
HudProfileCheck.FILE_NAME = FILE_NAME -- the profile's file, next to user.ini
local checking = { from = FILE_NAME }

--- A problem found while checking a profile: logged (unless quiet), and kept
--- in the notes when there are any.
local function warn(fmt, ...)
    local text = string.format(fmt, ...)
    if not checking.quiet then Log.Warn("%s: %s", checking.from, text) end
    if checking.notes then checking.notes[#checking.notes + 1] = text end
end

local function number(v, lo, hi, default)
    if type(v) ~= "number" or v ~= v then return default end
    return (math.max(lo, math.min(hi, v)))
end

--- Takes `src`'s place into `item` (an item with a place): its anchor, point,
--- size, text size and turn, each kept in range; what `src` lacks stays as it
--- was. A turn of 0 is left out, so hud.toml writes only the turned.
local function takePlace(item, src)
    item.anchor = HudElement.ANCHORS[src.anchor] and src.anchor or item.anchor
    item.x = number(src.x, LIMITS.x[1], LIMITS.x[2], item.x)
    item.y = number(src.y, LIMITS.y[1], LIMITS.y[2], item.y)
    item.size = number(src.size, LIMITS.size[1], LIMITS.size[2], item.size)
    item.text = number(src.text, LIMITS.text[1], LIMITS.text[2], item.text)
    for _, key in ipairs({ "rotate", "tiltBack", "turnIn" }) do
        local degrees = number(src[key], LIMITS[key][1], LIMITS[key][2], item[key] or 0)
        item[key] = degrees ~= 0 and degrees or nil
    end
end

--- An item of element type `def` in mode `id`, from `item` (a file's) shown
--- as `show`: its place and opacity kept in range, its options (HudOptions)
--- as they can be or else left out, at their defaults, with a warning.
local function cleanItem(def, item, show, id)
    local clean = HudPresets.defaultItem(def.id, show)
    if clean.anchor then takePlace(clean, item) end
    clean.opacity = number(item.opacity, LIMITS.opacity[1], LIMITS.opacity[2], 1)
    for _, field in ipairs(def.options) do
        if item[field.key] ~= nil then
            local value, problem = HudOptions.value(field, item[field.key])
            if value == nil then
                warn("mode %s: %s's %s is %s; left at its default", id, def.id, field.key, problem)
            else
                clean[field.key] = HudOptions.fileValue(value)
            end
        end
    end
    return clean
end

--- An item of a mod's element that isn't on: its plain values kept as they
--- are, so it comes back as it was when the element is on again.
local function keptItem(item)
    local kept = {}
    for key, value in pairs(item) do
        local kind = type(value)
        if type(key) == "string" and (kind == "string" or kind == "number" or kind == "boolean") then
            kept[key] = value
        end
    end
    kept.show = SHOWS[kept.show] and kept.show or "always"
    return kept
end

--- Mode `id`'s items checked: unknown elements, repeats and malformed items
--- left out with a warning, numbers kept in range, and a missing show or
--- element as preset `preset` has it in that mode; so is, in a file of an older
--- `version`, a show that is the preset's former default. A mod's element that
--- isn't on keeps its item, not drawn (`keptItem`).
local function checkItems(preset, id, list, version)
    local items, listed = {}, {}
    for _, item in ipairs(list) do
        local element = type(item) == "table" and item.element
        local def = HudElement.declaration(element)
        if listed[element] then
            warn("mode %s: HUD element %s listed again; left out", id, element)
        elseif def then
            listed[element] = true
            local show = SHOWS[item.show] and item.show
            if not show or HudPresets.formerShow(preset, id, element, show, version) then
                show = HudPresets.show(preset, id, element)
            end
            items[#items + 1] = cleanItem(def, item, show, id)
        elseif HudMods.isModId(element) then
            listed[element] = true
            items[#items + 1] = keptItem(item)
        else
            warn("mode %s: no HUD element %s; left out", id, tostring(element))
        end
    end
    for _, element in ipairs(ELEMENTS) do
        if not listed[element] then
            items[#items + 1] = HudPresets.defaultItem(element, HudPresets.show(preset, id, element))
        end
    end
    return items
end

--- Why condition `c` can't be kept, or nil: it has no name, a name rules
--- can't use (HudRules) or one `named` already, or no rule.
local function conditionProblem(c, named)
    local name = type(c) == "table" and c.name
    if type(name) ~= "string" then return "no name" end
    if #name > HudRules.NAME_LENGTH or not name:match(HudRules.NAME_PATTERN) then
        return "not a name rules can use"
    end
    local taken = HudRules.nameTaken(name)
    if taken then return taken end
    if named[name] then return "named twice" end
    if type(c.expr) ~= "string" then return "no rule" end
    return nil
end

--- The conditions in `list` checked: named as rules can use (HudRules), once
--- each, with a rule, up to `MAX_CONDITIONS`; the rest left out with a
--- warning. A rule that doesn't read is kept, with a warning.
local function checkConditions(list)
    local conditions, named = {}, {}
    for i, c in ipairs(list) do
        local name = type(c) == "table" and c.name
        local why = conditionProblem(c, named) or #conditions >= HudProfileCheck.MAX_CONDITIONS
            and "more than " .. HudProfileCheck.MAX_CONDITIONS .. " conditions"
        if why then
            warn("condition %s: %s; left out", type(name) == "string" and name or tostring(i), why)
        else
            named[name] = true
            local label = type(c.label) == "string" and cut(c.label, LABEL_LENGTH) or name
            conditions[#conditions + 1] = { name = name, label = label, expr = c.expr:sub(1, TEXT_LENGTH) }
        end
    end
    for _, c in ipairs(conditions) do
        local k = HudRules.compile(c.expr, conditions, c.name)
        if not k.ok then
            warn("condition %s: %s; it never holds until it's fixed", c.name, k.errors[1])
        end
    end
    return conditions
end

--- The rules in `list` checked against the profile's modes and conditions: a
--- rule without a rule, for a mode `modes` doesn't have, or past `MAX_RULES`
--- is left out with a warning; one that doesn't read is kept, with a warning.
local function checkRules(list, modes, conditions)
    local rules = {}
    for i, r in ipairs(list) do
        if type(r) ~= "table" or type(r.when) ~= "string" then
            warn("rule %d: no rule; left out", i)
        elseif not modes[r.mode] then
            warn("rule %d (%s): no mode %s; left out", i, r.when, tostring(r.mode))
        elseif #rules >= HudProfileCheck.MAX_RULES then
            warn("rule %d (%s): more than %d rules; left out", i, r.when, HudProfileCheck.MAX_RULES)
        else
            local rule = { when = r.when:sub(1, TEXT_LENGTH), mode = r.mode, hold = number(r.hold, 0, 60, 0) }
            local k = HudRules.compile(rule.when, conditions)
            if not k.ok then
                warn("rule %d (%s): %s; it never holds until it's fixed", i, rule.when, k.errors[1])
            end
            rules[#rules + 1] = rule
        end
    end
    return rules
end

--- Keeps `profile`'s modes within the limits, with warnings: the modes past
--- MAX_MODES (in their order) left out, and those past MAX_SWITCHER taken off
--- the quick switcher.
local function limitModes(profile)
    for i = #profile.order, HudProfileCheck.MAX_MODES + 1, -1 do
        local id = table.remove(profile.order, i)
        profile.modes[id] = nil
        warn("mode %s: more than %d modes; left out", id, HudProfileCheck.MAX_MODES)
    end
    local on = 0
    for _, id in ipairs(profile.order) do
        local mode = profile.modes[id]
        if mode.switcher then
            on = on + 1
            if on > HudProfileCheck.MAX_SWITCHER then
                mode.switcher = false
                warn("mode %s: more than %d modes on the quick switcher; taken off it", id,
                    HudProfileCheck.MAX_SWITCHER)
            end
        end
    end
end

--- Warns of each of `profile`'s modes with the name (in any case) of a mode
--- before it in its order. Both are kept.
local function warnSameNames(profile)
    local named = {}
    for _, id in ipairs(profile.order) do
        local name = profile.modes[id].name
        local first = named[name:lower()]
        if first then
            warn("mode %s: same name as mode %s (%s)", id, first, name)
        else
            named[name:lower()] = id
        end
    end
end

--- Why entry `id` of a file's modes can't be a mode, or nil: its id means
--- something else (`RESERVED`) or isn't a name, or it isn't a table or has no
--- list of items.
local function modeProblem(id, mode)
    if RESERVED[id] then return "that's " .. RESERVED[id] end
    if type(id) ~= "string" then return "not a mode's id" end
    if type(mode) ~= "table" then return "not a table" end
    if type(mode.items) ~= "table" then return "no list of items" end
    return nil
end

--- A file's mode `id` checked, what it leaves out as preset `preset` has it:
--- it keeps its items (see `checkItems`), and items that aren't a list count
--- as none, with a warning; its missing name and icon (or an icon the game
--- doesn't have) are as the preset has them, else its id and the default
--- icon; it's on the quick switcher unless it says `switcher = false`.
local function checkMode(preset, id, mode, version)
    if mode.items[1] == nil and next(mode.items) ~= nil then
        warn("mode %s: items isn't a list; its elements are as the preset has them", id)
    end
    local base = HudPresets.mode(preset, id)
    return {
        name = type(mode.name) == "string" and cut(mode.name, HudProfileCheck.NAME_LENGTH)
            or base and base.name or id,
        icon = HudModeIcons.has(mode.icon) and mode.icon or base and base.icon or HudModeIcons.DEFAULT,
        switcher = mode.switcher ~= false,
        items = checkItems(preset, id, mode.items, version),
    }
end

--- The profile in `data`, as `HudProfileCheck.validate` gives it.
local function validate(data)
    if type(data) ~= "table" or data.format ~= FORMAT then return nil, "not a HUD profile (format)" end
    if type(data.version) ~= "number" then return nil, "no version" end
    if data.version > VERSION then return nil, "made by a newer game (version " .. data.version .. ")", true end
    if type(data.modes) ~= "table" then return nil, "no modes" end
    local preset = HudPresets.has(data.preset) and data.preset or HudPresets.DEFAULT
    local profile = HudPresets.profile(preset, FORMAT, VERSION)
    profile.name = type(data.name) == "string" and cut(data.name, 60) or profile.name
    profile.changed = data.changed == true
    profile.modes, profile.order = {}, {}
    for id, mode in pairs(data.modes) do
        local why = modeProblem(id, mode)
        if why then
            warn("mode %s: %s; left out", tostring(id), why)
        else
            profile.modes[id] = checkMode(preset, id, mode, data.version)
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
    limitModes(profile)
    warnSameNames(profile)
    profile.mode = profile.modes[data.mode] and data.mode or profile.order[1]
    if type(data.conditions) == "table" then profile.conditions = checkConditions(data.conditions) end
    local rules = data.rules
    if type(rules) ~= "table" then -- the preset's, for the modes the file has
        rules = {}
        for _, rule in ipairs(profile.rules) do
            if profile.modes[rule.mode] then rules[#rules + 1] = rule end
        end
    end
    profile.rules = checkRules(rules, profile.modes, profile.conditions)
    profile.otherwise = profile.modes[data.otherwise] and data.otherwise
        or profile.modes[profile.otherwise] and profile.otherwise or profile.order[1]
    profile.auto = data.auto ~= false
    profile.pickHolds = data.pickHolds == "auto" and "auto" or "situation"
    return profile
end

---@class HudProfileCheckArgs
---@field from string|nil where the profile came from, as the warnings name it (default "hud.toml")
---@field notes string[]|nil gets the warnings
---@field quiet boolean|nil logs none

--- `data` (a decoded hud.toml) checked and tidied as a profile, or nil and why.
--- Each mode is as `checkMode` has it. An entry of `modes` that can't be a
--- mode (`modeProblem`) is left out with a warning; so is one whose id means
--- something else ("auto", "hidden" and "always", `RESERVED`). Two modes of
--- one name (any case) are both kept, with a warning. What's left out is
--- logged as `check` says.
---@param data any
---@param check HudProfileCheckArgs|nil
---@return table|nil profile
---@return string|nil problem
---@return boolean|nil newer true when a newer game made it: its file is kept
function HudProfileCheck.validate(data, check)
    local outer = checking
    check = check or {}
    checking = { from = check.from or FILE_NAME, notes = check.notes, quiet = check.quiet }
    local profile, problem, newer = validate(data)
    checking = outer
    return profile, problem, newer
end

--- `v` kept within `lo` and `hi`; `default` when it isn't a number.
HudProfileCheck.number = number
HudProfileCheck.cut = cut
HudProfileCheck.takePlace = takePlace

return HudProfileCheck
