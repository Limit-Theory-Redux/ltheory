-- Sharing the HUD: what Settings > HUD's Export and Import do, without the
-- drawing. An export is text in hud.toml's format holding some of the
-- profile's modes, each with its elements (when each shows, where it sits
-- and how it's turned, its size, text size, opacity and options), and, if
-- asked, the switching: the rules for those modes, the conditions they
-- share, Otherwise and how the rules run. Exports are saved in the HUD
-- folder (`hud/` next to hud.toml), or copied as text.
--
-- An import is read the way hud.toml is (`HudProfile.validate`); what the
-- check leaves out is kept as notes to show. It then replaces the whole HUD,
-- or adds to it as the player picks: each of its modes replaces the mode of
-- yours with the same name (any case; the first of its modes with that name
-- does), is added (as "Combat 2" when its name is taken), or is skipped; its
-- switching replaces yours, is added after yours, or is skipped. Its
-- conditions keep their names, unless you have one of that name with another
-- rule: then theirs is renamed ("under_fire_2"), and so are its uses. An
-- import that would leave the HUD with more modes, rules or conditions than
-- it holds is refused (`problem`), so nothing is left out to make room. The
-- result is checked again and becomes the profile in use (`HudProfile.adopt`).

local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudRules = require("UI.HmGui.Components.Hud.HudRules")
local HudRuleRows = require("UI.HmGui.Components.Hud.HudRuleRows")

local HudShare = {}

HudShare.NAME_LENGTH = 60 -- an export's name, in bytes at most
HudShare.MAX_TEXT = 256 * 1024 -- the most text an import reads, in bytes

local function trim(text)
    return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

--- A copy of the profile in use, to change without touching it.
local function copyOfProfile()
    return HudProfile.decode(HudProfile.snapshot(), { quiet = true })
end

-- EXPORTING

--- The folder exports are saved in and imports are listed from, with its
--- trailing slash: `hud/` next to hud.toml.
---@return string
function HudShare.folder()
    return Config.paths.files .. "hud/"
end

--- `path` as the player's system writes it: with backslashes on Windows.
---@param path string
---@return string
function HudShare.shownPath(path)
    return jit.os == "Windows" and (path:gsub("/", "\\")) or path
end

--- The file an export called `name` is saved as: its letters, digits, spaces,
--- "-" and "_" (the rest as "_"), with ".toml".
---@param name string
---@return string
function HudShare.fileName(name)
    local base = trim(name):sub(1, HudShare.NAME_LENGTH):gsub("[^%w%-_ ]", "_")
    base = trim(base)
    return (base == "" and "HUD" or base) .. ".toml"
end

--- The text of an export called `name`: modes `ids`, in the profile's order,
--- and with `switching` the rules for those modes, the conditions, Otherwise
--- (when it's one of them) and how the rules run.
---@param name string
---@param ids string[]
---@param switching boolean
---@return string
function HudShare.exportText(name, ids, switching)
    local data, keep = copyOfProfile(), {}
    for _, id in ipairs(ids) do keep[id] = true end
    data.name = trim(name):sub(1, HudShare.NAME_LENGTH)
    data.mode, data.changed = nil, nil
    local order = {}
    for _, id in ipairs(data.order) do
        if keep[id] then order[#order + 1] = id else data.modes[id] = nil end
    end
    data.order = order
    if switching then
        local rules = {}
        for _, rule in ipairs(data.rules) do
            if keep[rule.mode] then rules[#rules + 1] = rule end
        end
        data.rules = rules
        if not keep[data.otherwise] then data.otherwise = nil end
    else
        data.rules, data.conditions, data.otherwise, data.auto, data.pickHolds = nil, nil, nil, nil, nil
    end
    return HudProfile.encode(data)
end

--- Saves an export (see `exportText`) in the HUD folder as `fileName(name)`,
--- replacing a file of that name. Returns its path, or nil when it couldn't
--- be written (why is logged).
---@param name string
---@param ids string[]
---@param switching boolean
---@return string|nil
function HudShare.save(name, ids, switching)
    local folder = HudShare.folder()
    if not Directory.Create(folder:sub(1, -2)) then return nil end
    local path = folder .. HudShare.fileName(name)
    if not File.WriteCstr(path, HudShare.exportText(name, ids, switching)) then return nil end
    return path
end

-- READING

---@class HudShareImport
---@field name string the HUD's name, as the file gives it
---@field profile table the file's HUD, checked as hud.toml is
---@field switching boolean whether it holds rules or conditions
---@field notes string[] what the check left out, and why

--- The HUD in `text` (an export, or any hud.toml), checked as hud.toml is.
--- `from` names it in the log's warnings; `quiet` logs none. Returns nil and
--- why, in words, when it can't be used.
---@param text string
---@param from string|nil
---@param quiet boolean|nil
---@return HudShareImport|nil
---@return string|nil problem
function HudShare.read(text, from, quiet)
    if type(text) ~= "string" or not text:find("%S") then return nil, "There's no text to read." end
    if #text > HudShare.MAX_TEXT then return nil, "It's too long to be a HUD (over 256 KB)." end
    text = text:gsub("\r\n", "\n")
    local data, problem = Toml.Decode(text)
    if data == nil then return nil, "It isn't TOML: " .. tostring(problem) end
    local notes = {}
    local profile, why = HudProfile.validate(data, { from = from or "import", notes = notes, quiet = quiet })
    if not profile then return nil, "It isn't a HUD this game can read: " .. why end
    return {
        name = profile.name,
        profile = profile,
        switching = type(data.rules) == "table" or type(data.conditions) == "table",
        notes = notes,
    }
end

--- Reads the file at `path` as `read` does.
---@param path string
---@param quiet boolean|nil
---@return HudShareImport|nil
---@return string|nil problem
function HudShare.readFile(path, quiet)
    local text = File.Exists(path) and File.Read(path)
    if not text then return nil, "The file can't be read." end
    return HudShare.read(text, path:match("[^/\\]+$"), quiet)
end

---@class HudShareFile
---@field name string the file's name without ".toml"
---@field path string
---@field import HudShareImport|nil what it holds; nil when it isn't a HUD the game can read

--- The .toml files in the HUD folder, by name, each read (without logging).
--- The folder is made when there is none, so the player can find it.
---@return HudShareFile[]
function HudShare.files()
    local folder, list = HudShare.folder(), {}
    local path = folder:sub(1, -2)
    local dir = Directory.Create(path) and Directory.Open(path)
    local entry = dir and dir:getNext()
    while entry ~= nil do -- a C string; NULL after the last
        local file = ffi.string(entry)
        local name = file:match("^(.+)%.[Tt][Oo][Mm][Ll]$")
        if name then
            local import, problem = HudShare.readFile(folder .. file, true)
            list[#list + 1] = { name = name, path = folder .. file, import = import, problem = problem }
        end
        entry = dir:getNext()
    end
    table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
    return list
end

-- IMPORTING

---@class HudShareChoices
---@field whole boolean replace the whole HUD (the rest is then not used)
---@field modes table<string, string> for each of the import's modes: "replace", "add" or "skip"
---@field switching string "replace", "add" or "skip"

--- The import's modes that have a mode of yours to replace: its mode ids
--- mapped to your mode with the same name (any case). Each of your modes is
--- claimed once, by the first of the import's modes with its name (in the
--- import's order); a later one with that name has none, so it's added.
local function claims(import)
    local own, map, claimed = {}, {}, {}
    for _, id in ipairs(HudProfile.modeIds()) do
        local name = HudProfile.mode(id).name:lower()
        own[name] = own[name] or id
    end
    for _, id in ipairs(import.profile.order) do
        local mine = own[import.profile.modes[id].name:lower()]
        if mine and not claimed[mine] then map[id], claimed[mine] = mine, true end
    end
    return map
end

--- Your mode with the same name as the import's mode `id` (any case), or nil;
--- nil too when an earlier mode of the import has that name (see `claims`).
---@param import HudShareImport
---@param id string
---@return string|nil
function HudShare.yours(import, id)
    return claims(import)[id]
end

--- What importing does at first: each mode replaces yours of the same name,
--- or is added; the switching is added to yours.
---@param import HudShareImport
---@return HudShareChoices
function HudShare.choices(import)
    local choices = { whole = false, modes = {}, switching = import.switching and "add" or "skip" }
    local mine = claims(import)
    for _, id in ipairs(import.profile.order) do
        choices.modes[id] = mine[id] and "replace" or "add"
    end
    return choices
end

--- Whether `choice` for a mode adds it: "add", or "replace" with no mode of
--- yours (`own`) to replace.
local function adds(choice, own)
    return choice == "add" or choice == "replace" and not own
end

--- How many modes the HUD has after importing as `choices` say.
---@param import HudShareImport
---@param choices HudShareChoices
---@return integer
function HudShare.modesAfter(import, choices)
    if choices.whole then return #import.profile.order end
    local count, mine = #HudProfile.modeIds(), claims(import)
    for _, id in ipairs(import.profile.order) do
        if adds(choices.modes[id], mine[id]) then count = count + 1 end
    end
    return count
end

--- How many of the modes importing as `choices` say adds want the quick
--- switcher but won't be on it, as it's full (`HudProfile.MAX_SWITCHER`).
---@param import HudShareImport
---@param choices HudShareChoices
---@return integer
function HudShare.offSwitcher(import, choices)
    if choices.whole then return 0 end
    local on, off, mine = #HudProfile.switcherModes(), 0, claims(import)
    for _, id in ipairs(import.profile.order) do
        if adds(choices.modes[id], mine[id]) and import.profile.modes[id].switcher then
            if on < HudProfile.MAX_SWITCHER then on = on + 1 else off = off + 1 end
        end
    end
    return off
end

--- A name no mode in `profile` has (any case): `name`, else "name 2", "name 3"...
local function freeName(profile, name)
    local function taken(candidate)
        for _, mode in pairs(profile.modes) do
            if mode.name:lower() == candidate:lower() then return true end
        end
        return false
    end
    local base, n, candidate = name:sub(1, HudProfile.NAME_LENGTH - 3), 1, name
    while taken(candidate) do
        n = n + 1
        candidate = base .. " " .. n
    end
    return candidate
end

--- Your conditions with `theirs` added: one you have (same name, same rule)
--- is left out; one whose name you have with another rule is renamed. Returns
--- the conditions, and a function that renames them in a rule.
local function addConditions(own, theirs)
    local mine, used, renames = {}, {}, {}
    for _, c in ipairs(own) do mine[c.name], used[c.name] = c.expr, true end
    for _, c in ipairs(theirs) do used[c.name] = true end
    for _, c in ipairs(theirs) do
        if mine[c.name] and mine[c.name] ~= c.expr then
            local n, name = 1, c.name
            while used[name] or HudRules.nameTaken(name) do
                n = n + 1
                name = c.name:sub(1, HudRules.NAME_LENGTH - 1 - #tostring(n)) .. "_" .. n
            end
            used[name], renames[c.name] = true, name
        end
    end
    -- A new name is no condition's, yours or theirs, so the renames can go in
    -- any order: none renames what another put in.
    local function renamed(text)
        for old, new in pairs(renames) do text = HudRuleRows.rename(text, old, new) end
        return text
    end
    local list = copy(own)
    for _, c in ipairs(theirs) do
        if mine[c.name] ~= c.expr then
            list[#list + 1] = { name = renames[c.name] or c.name, label = c.label, expr = renamed(c.expr) }
        end
    end
    return list, renamed
end

--- How many rules and conditions the HUD has after adding `import`'s
--- switching to yours as `choices` say: your rules, then its rules for the
--- modes that go (a skipped mode's only when you have one of its name), and
--- the conditions as `addConditions` joins them.
local function switchingAdded(import, choices)
    local mine, rules = claims(import), #HudProfile.rules()
    for _, rule in ipairs(import.profile.rules) do
        local choice = choices.modes[rule.mode]
        if choice == "add" or choice == "replace" or mine[rule.mode] then rules = rules + 1 end
    end
    return rules, #addConditions(HudProfile.conditions(), import.profile.conditions)
end

--- Why adding the switching can't be done, in words, when it makes `count`
--- of `what` and a HUD has at most `most`.
local function tooMany(count, most, what)
    return "A HUD has at most " .. most .. " " .. what .. ": adding its switching makes " .. count
        .. ". Replace yours or skip it."
end

--- Why importing as `choices` say can't be done, in words, or nil: the HUD
--- would have more modes than it can hold, or, with the switching added to
--- yours, more rules or conditions. Nothing is left out to make room: the
--- import is refused until the choices fit.
---@param import HudShareImport
---@param choices HudShareChoices
---@return string|nil
function HudShare.problem(import, choices)
    local over = HudShare.modesAfter(import, choices) - HudProfile.MAX_MODES
    if over > 0 then return "A HUD has at most " .. HudProfile.MAX_MODES .. " modes: skip " .. over .. " more." end
    if choices.whole or not import.switching or choices.switching ~= "add" then return nil end
    local rules, conditions = switchingAdded(import, choices)
    if rules > HudProfile.MAX_RULES then return tooMany(rules, HudProfile.MAX_RULES, "rules") end
    if conditions <= HudProfile.MAX_CONDITIONS then return nil end
    return tooMany(conditions, HudProfile.MAX_CONDITIONS, "conditions")
end

--- Adds their mode `mode` to `profile` under a free name, on the quick
--- switcher while it has room (`on`: the modes on it), as `offSwitcher`
--- counts. Returns the new mode's id and how many modes are on it now.
local function addMode(profile, mode, on)
    local name = freeName(profile, mode.name)
    local new = HudProfile.newModeId(profile, name)
    local switcher = mode.switcher and on < HudProfile.MAX_SWITCHER
    profile.modes[new] = { name = name, icon = mode.icon, switcher = switcher, items = copy(mode.items) }
    profile.order[#profile.order + 1] = new
    return new, switcher and on + 1 or on
end

--- `import`'s modes into `profile` as `choices` say. Returns their mode ids
--- mapped to yours (a skipped mode maps to yours of that name, if any). Each
--- of your modes is replaced once at most: another of the import's modes
--- with its name is added (see `claims`).
local function mergeModes(profile, import, choices)
    local theirs, mine, map, on = import.profile, claims(import), {}, 0
    for _, id in ipairs(profile.order) do
        if profile.modes[id].switcher then on = on + 1 end
    end
    for _, id in ipairs(theirs.order) do
        local mode, choice, own = theirs.modes[id], choices.modes[id], mine[id]
        if choice == "replace" and own then
            profile.modes[own].items, profile.modes[own].icon = copy(mode.items), mode.icon
            map[id] = own
        elseif choice == "add" or choice == "replace" then
            map[id], on = addMode(profile, mode, on)
        else
            map[id] = own -- its rules show your mode of that name
        end
    end
    return map
end

--- `import`'s switching into `profile` as `choices` say, its rules showing
--- the modes `map` gives.
local function mergeSwitching(profile, import, choices, map)
    local theirs, adding = import.profile, choices.switching == "add"
    local conditions, renamed = copy(theirs.conditions), function(text) return text end
    if adding then conditions, renamed = addConditions(profile.conditions, theirs.conditions) end
    local rules = adding and profile.rules or {}
    for _, rule in ipairs(theirs.rules) do
        if map[rule.mode] then
            rules[#rules + 1] = { when = renamed(rule.when), mode = map[rule.mode], hold = rule.hold }
        end
    end
    profile.rules, profile.conditions = rules, conditions
    if not adding then
        profile.otherwise = map[theirs.otherwise] or profile.otherwise
        profile.auto, profile.pickHolds = theirs.auto, theirs.pickHolds
    end
end

--- Your profile with `import` added as `choices` say (not `whole`).
local function merged(import, choices)
    local profile = copyOfProfile()
    local map = mergeModes(profile, import, choices)
    if import.switching and choices.switching ~= "skip" then mergeSwitching(profile, import, choices, map) end
    return profile
end

--- The import as your whole HUD, with its name. A file without switching
--- keeps yours (rules for modes it doesn't have are left out). The mode in
--- use stays when the import has it.
local function whole(import)
    local profile, own = copy(import.profile), copyOfProfile()
    if not import.switching then
        profile.rules, profile.conditions = own.rules, own.conditions
        profile.otherwise, profile.auto, profile.pickHolds = own.otherwise, own.auto, own.pickHolds
    end
    if profile.modes[own.mode] then profile.mode = own.mode end
    return profile
end

--- Imports `import` as `choices` say (see the top of this file). Returns
--- whether it did: not while `problem` says why not, nor when the result
--- can't be used; either is logged.
---@param import HudShareImport
---@param choices HudShareChoices
---@return boolean
function HudShare.import(import, choices)
    local problem = HudShare.problem(import, choices)
    if problem then
        Log.Warn("HUD import: %s", problem)
        return false
    end
    local profile = choices.whole and whole(import) or merged(import, choices)
    profile.changed = true
    local checked, why = HudProfile.decode(HudProfile.encode(profile), { from = "import", quiet = true })
    if not checked then
        Log.Warn("HUD import: the result isn't a HUD the game can use (%s); nothing changed", tostring(why))
        return false
    end
    HudProfile.adopt(checked)
    return true
end

return HudShare
