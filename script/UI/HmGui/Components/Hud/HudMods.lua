-- Mods' HUD elements: element types a mod adds, found in the mods folder next
-- to user.ini and turned on one by one by the player (Settings > HUD >
-- Elements). Each sits in a folder of its own:
--
--   mods/<mod>/mod.toml                          name, author, version (optional)
--   mods/<mod>/hud/elements/<element>/element.toml   its manifest: the declaration
--   mods/<mod>/hud/elements/<element>/element.lua    its code (HudModSandbox)
--
-- Its id is "<mod>.<element>", both folder names: lowercase letters, digits
-- and dashes. The manifest declares it as a built-in's declaration does
-- (HudElement), with its options (HudOptions):
--
--   name = "Bar speedometer"
--   kind = "speed"                      -- Edit HUD's Add and Replace group by it
--   about = "Your speed as a bar, left of the reticle."
--   feeds = 1                           -- the HUD feeds' version it's written for
--   reads = ["flight"]                  -- the feeds it gets (HudFeeds)
--   news = ["speed"]                    -- the events that pop it up
--   anchor = "mc"                       -- a screen anchor (HudElement.ANCHORS)
--   home = [700, 540]                   -- its default point on a 1920 x 1080 screen
--   box = [-60, -190, 60, 190]          -- where it draws round it at size 1
--   sizedBy = "size"                    -- or "text": a line of text
--   text = true                         -- it draws text of its own (describes it)
--   [[options]]
--   key = "color"
--   name = "Colour"
--   type = "color"
--   default = "#33d1ff"
--
-- Every element is listed, but only one the player turned on runs its code
-- and can be added to the HUD: mods are off by default, as a mod can break
-- the HUD or the game (`DISCLAIMER`). Which are on is kept in mods.toml, next
-- to user.ini. A mods.toml that can't be read turns every mod off and is left
-- as it is until a mod is switched; then it's kept as mods_backup.toml (one
-- that isn't text is never replaced). One that can't load (its manifest, a
-- Lua error in its code) is listed with why, file and line, and stays off; one
-- whose code fails while it runs is turned off the same way. A HUD profile keeps the items of an element
-- that isn't on, without drawing them (HudProfileCheck), so turning it on
-- again brings it back where it was.
--
-- The HUD feeds may change before 1.0: `FEEDS_VERSION` counts the changes a
-- mod would notice, and an element written for a newer one isn't loaded.
--
-- The mods folder gets a copy of the example mod (`EXAMPLE`) once, off like
-- any other, for players to learn from; mods.toml remembers it was copied,
-- so one deleted stays deleted.

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudModSandbox = require("UI.HmGui.Components.Hud.HudModSandbox")
local HudOptions = require("UI.HmGui.Components.Hud.HudOptions")

local HudMods = {}

HudMods.FEEDS_VERSION = 1
HudMods.EXAMPLE = "res/mods/example/" -- the example mod, copied to the mods folder once
HudMods.FEEDS = { "flight", "ship", "navigation", "view", "sensor" }
HudMods.EVENTS = { "hit", "speed", "drive", "zone", "camera", "contact", "tier", "target", "scan", "pulse", "mode" }
HudMods.DISCLAIMER = "A mod runs its own code in the game. It can break your HUD or the game; "
    .. "if one does, turn it off here. Mods are their makers' work, not the game's."
local NAME_LENGTH, KIND_LENGTH, ABOUT_LENGTH = 40, 24, 160
local SWITCHES_FORMAT, SWITCHES_VERSION = "ltr-mods", 1

local function setOf(list)
    local set = {}
    for _, value in ipairs(list) do set[value] = true end
    return set
end
local FEEDS, EVENTS = setOf(HudMods.FEEDS), setOf(HudMods.EVENTS)

---@class HudModElement
---@field id string "<mod>.<element>"
---@field mod table its mod: `folder`, `name` (mod.toml's, else the folder's), `author`, `version`
---@field name string
---@field kind string lowercase; "other" when its manifest can't be read
---@field about string
---@field path string its folder, from the mods folder ("<mod>/hud/elements/<element>/")
---@field manifest table|nil its checked manifest (nil when it can't be read)
---@field on boolean it's on: its code runs and it's defined (HudElement)
---@field problem string|nil why it can't be on, with file and line when there are some

-- The mods folder and mods.toml as `load` took them, the elements found by
-- id and in order, which are on, and a count of changes (`generation`)
local where, found, order, switchedOn, changes = nil, {}, {}, {}, 0
-- A mods.toml that can't be read: `{ text = its text }`, nil when it isn't text
local broken = nil

--- Whether `id` is a mod's element's ("<mod>.<element>"), on or not.
---@param id any
---@return boolean
function HudMods.isModId(id)
    return type(id) == "string" and id:find(".", 1, true) ~= nil
end

local function isFolderName(name)
    return type(name) == "string" and #name <= NAME_LENGTH and name:match("^[a-z0-9][a-z0-9%-]*$") ~= nil
end

local function textOf(value, n) return type(value) == "string" and value:sub(1, n) or nil end

local function readToml(path)
    if not File.Exists(path) then return nil, "missing" end
    local text = File.Read(path)
    if not text then return nil, "can't be read as text" end
    local data, problem = Toml.Decode(text)
    if data == nil then return nil, "not TOML: " .. tostring(problem) end
    return data
end

--- Why `list` isn't a list of names in `known`, or nil: `key` is its key in
--- the manifest, `what` what each name names.
local function namesProblem(list, known, key, what)
    if type(list) ~= "table" then return key .. " is not a list" end
    for _, name in ipairs(list) do
        if not known[name] then return string.format("%s: no %s %s", key, what, tostring(name)) end
    end
    return nil
end

--- Whether `list` holds `n` numbers, the `i`th within `ranges[i]` ({ lo, hi }).
local function numbers(list, n, ranges)
    if type(list) ~= "table" or #list ~= n then return false end
    for i = 1, n do
        local v, range = list[i], ranges[i]
        if type(v) ~= "number" or v ~= v or v < range[1] or v > range[2] then return false end
    end
    return true
end

--- Why manifest `m` can't place an element, or nil: it needs a screen
--- anchor, a home and a box.
local function placeProblem(m)
    local limits = HudElement.LIMITS
    if m.anchor == "world" or not HudElement.ANCHORS[m.anchor] then return "no screen anchor" end
    if not numbers(m.home, 2, { limits.x, limits.y }) then return "no home [x, y]" end
    local reach = { -1920, 1920 }
    if not numbers(m.box, 4, { reach, reach, reach, reach }) or m.box[1] >= m.box[3] or m.box[2] >= m.box[4] then
        return "no box [left, top, right, bottom]"
    end
    if m.sizedBy ~= nil and m.sizedBy ~= "size" and m.sizedBy ~= "text" then return "sizedBy is size or text" end
    return nil
end

--- Why manifest `m` can't declare an element, or nil.
local function manifestProblem(m)
    if type(m.name) ~= "string" or m.name == "" then return "no name" end
    if type(m.kind) ~= "string" or not m.kind:match("^[%a][%w %-]*$") then return "no kind (a word)" end
    local feeds = m.feeds == nil and 1 or m.feeds
    if type(feeds) ~= "number" or feeds > HudMods.FEEDS_VERSION then
        return string.format("written for HUD feeds version %s; the game has %d", tostring(feeds),
            HudMods.FEEDS_VERSION)
    end
    return placeProblem(m) or namesProblem(m.reads or {}, FEEDS, "reads", "feed")
        or namesProblem(m.news or {}, EVENTS, "news", "event")
end

--- The element in folder `folder` of mod `mod`: listed, with its manifest
--- checked (or why it can't be read).
local function scan(root, mod, folder)
    local path = mod.folder .. "/hud/elements/" .. folder .. "/"
    local entry = { id = mod.folder .. "." .. folder, mod = mod, name = folder, kind = "other", about = "", path = path,
        on = false }
    if not (isFolderName(mod.folder) and isFolderName(folder)) then
        entry.problem = path .. ": folder names are lowercase letters, digits and dashes"
        return entry
    end
    local m, problem = readToml(root .. path .. "element.toml")
    local options
    if m then
        problem = manifestProblem(m)
        if not problem then options, problem = HudOptions.declare(m.options) end
    end
    if problem then
        entry.problem = path .. "element.toml: " .. problem
        if m then entry.name = textOf(m.name, NAME_LENGTH) or folder end
        return entry
    end
    entry.name, entry.kind = textOf(m.name, NAME_LENGTH), textOf(m.kind, KIND_LENGTH):lower()
    entry.about = textOf(m.about, ABOUT_LENGTH) or entry.name
    entry.manifest = m
    entry.options = options
    return entry
end

--- Runs entry's code and defines its element type. Returns whether it could;
--- why not is its `problem`.
local function define(entry)
    local m, name = entry.manifest, entry.path .. "element.lua"
    local text = File.Exists(where.root .. name) and File.Read(where.root .. name)
    if not text then
        entry.problem = name .. ": missing"
        return false
    end
    local code, problem = HudModSandbox.run(text, name, HudModSandbox.environment(entry.id))
    if code ~= nil and (type(code) ~= "table" or type(code.new) ~= "function") then
        code, problem = nil, name .. ": returns no table with a new function"
    end
    if code == nil then
        entry.problem = problem
        return false
    end
    local fields = {}
    for i, field in ipairs(entry.options) do fields[i] = field end
    local sizedBy = m.sizedBy or "size"
    local ok, why = pcall(HudElement.define, {
        id = entry.id, name = entry.name, kind = entry.kind, about = entry.about, mod = entry.mod,
        reads = m.reads or {}, news = m.news or {}, anchor = m.anchor, home = { m.home[1], m.home[2] },
        box = { m.box[1], m.box[2], m.box[3], m.box[4] }, sizedBy = sizedBy, text = m.text == true,
        fields = fields,
        new = HudModSandbox.constructor(code, m.reads or {}, m.news or {}, sizedBy,
            function(p) HudMods.fail(entry.id, p) end),
    })
    if not ok then
        entry.problem = tostring(why)
        return false
    end
    entry.on, entry.problem = true, nil
    return true
end

local function writeSwitches()
    if broken then
        if not broken.text then
            Log.Warn("mods.toml can't be read as text, so it isn't replaced: move it away to keep which mods are on")
            return
        end
        File.WriteCstr((where.switches:gsub("%.toml$", "_backup.toml")), broken.text)
        broken = nil
    end
    local on = {} -- those of mods not found now too, so a mod moved away comes back on
    for id in pairs(switchedOn) do on[#on + 1] = id end
    table.sort(on)
    -- the example is copied by the time anything is written (`load`)
    local data = { format = SWITCHES_FORMAT, version = SWITCHES_VERSION, exampleCopied = true, on = on }
    local keys = { "format", "version", "exampleCopied", "on" }
    if not File.WriteCstr(where.switches, Toml.Encode(data, { order = keys })) then
        Log.Warn("mods.toml can't be written")
    end
end

--- The ids mods.toml at `path` turns on, as a set, whether the example mod
--- was copied, and, for a file that can't be read, `broken`'s value (see the
--- top; the example counts as copied, as the file is left alone).
local function readSwitches(path)
    local data, problem = readToml(path)
    local on = {}
    if problem == "missing" then return on, false, nil end
    if not data then
        Log.Warn("mods.toml: %s; every mod is off, and the file is left as it is until one is switched", problem)
        return on, true, { text = File.Read(path) }
    end
    for _, id in ipairs(data.format == SWITCHES_FORMAT and type(data.on) == "table" and data.on or {}) do
        if type(id) == "string" then on[id] = true end
    end
    return on, data.exampleCopied == true
end

local function modOf(root, folder)
    local about = readToml(root .. folder .. "/mod.toml") or {}
    return { folder = folder, name = textOf(about.name, NAME_LENGTH) or folder, author = textOf(about.author, 40),
        version = about.version ~= nil and tostring(about.version):sub(1, 16) or nil }
end

--- Copies folder `from` to `to` (both ending in "/"), its subfolders too.
local function copyFolder(from, to)
    Directory.Create(to:sub(1, -2))
    local files, folders = io.listdirex(from)
    for _, name in ipairs(files) do
        local text = File.Read(from .. name)
        if text then File.WriteCstr(to .. name, text) end
    end
    for _, name in ipairs(folders) do copyFolder(from .. name .. "/", to .. name .. "/") end
end

local function forgetAll()
    for _, entry in ipairs(order) do
        if entry.on then HudElement.undefine(entry.id) end
    end
    found, order = {}, {}
end

---@class HudModsWhere
---@field root string|nil the mods folder, ending in "/" (default: mods/ next to user.ini)
---@field switches string|nil mods.toml (default: next to user.ini)

--- Finds the mods' elements in the mods folder and runs those turned on,
--- forgetting what an earlier load defined: at the start, and for Settings'
--- Reload, which picks up changed files. The mods folder is made if missing;
--- the first time, it gets a copy of the example mod.
---@param at HudModsWhere|nil
function HudMods.load(at)
    at = at or where or {}
    where = { root = at.root or Config.paths.files .. "mods/", switches = at.switches or
        Config.paths.files .. "mods.toml" }
    forgetAll()
    Directory.Create(where.root:sub(1, -2))
    local copied
    switchedOn, copied, broken = readSwitches(where.switches)
    if not copied then
        -- unless the folder has a mod of that name already
        if not io.isdir(where.root .. "example/") then copyFolder(HudMods.EXAMPLE, where.root .. "example/") end
        writeSwitches()
    end
    local _, mods = io.listdirex(where.root) -- sorted, links left out
    for _, folder in ipairs(mods) do
        local mod = modOf(where.root, folder)
        local _, elements = io.listdirex(where.root .. folder .. "/hud/elements/")
        for _, name in ipairs(elements) do
            local entry = scan(where.root, mod, name)
            if found[entry.id] then
                Log.Warn("mod element %s found again in %s; left out", entry.id, entry.path)
            else
                found[entry.id], order[#order + 1] = entry, entry
                if switchedOn[entry.id] and not entry.problem and not define(entry) then
                    Log.Warn("mod %s: %s; it stays off", entry.id, entry.problem)
                end
            end
        end
    end
    changes = changes + 1
end

--- Loads the mods' elements once (see `load`), if nothing has yet.
function HudMods.ensure()
    if not where then HudMods.load() end
end

--- Every mod's element found, by mod and then name.
---@return HudModElement[]
function HudMods.list()
    HudMods.ensure()
    local list = {}
    for i, entry in ipairs(order) do list[i] = entry end
    table.sort(list, function(a, b)
        if a.mod.name ~= b.mod.name then return a.mod.name:lower() < b.mod.name:lower() end
        return a.name:lower() < b.name:lower()
    end)
    return list
end

--- Mod element `id`'s entry, or nil.
---@param id string
---@return HudModElement|nil
function HudMods.entry(id)
    HudMods.ensure()
    return found[id]
end

--- Turns mod element `id` on (runs its code and defines it) or off, and keeps
--- that in mods.toml. Returns whether it is as asked, and why not.
---@param id string
---@param on boolean
---@return boolean ok
---@return string|nil problem
function HudMods.setOn(id, on)
    local entry = HudMods.entry(id)
    if not entry then return false, "no mod element " .. tostring(id) end
    if entry.on == on then return true end
    if on then
        if not entry.manifest then return false, entry.problem end
        if not define(entry) then return false, entry.problem end
    else
        HudElement.undefine(id)
        entry.on = false
    end
    switchedOn[id] = on or nil
    writeSwitches()
    changes = changes + 1
    return true
end

--- Element `id`'s code failed while it ran: it's turned off (kept in
--- mods.toml), and `problem` is why.
---@param id string
---@param problem string
function HudMods.fail(id, problem)
    local entry = found[id]
    Log.Warn("mod %s: %s; turned off", id, problem)
    if not entry then return end
    HudMods.setOn(id, false)
    entry.problem = problem
end

--- A count that moves each time the mods' elements change (loaded, turned
--- on or off): what has to follow them compares it.
---@return integer
function HudMods.generation()
    return changes
end

--- The mods folder, ending in "/".
---@return string
function HudMods.folder()
    HudMods.ensure()
    return where.root
end

return HudMods
