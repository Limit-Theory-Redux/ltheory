local SaveFile = require("SaveFile")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local SaveContext = require("Core.Save.SaveContext")
local SaveMigrations = require("Core.Save.SaveMigrations")
local EntitySerializer = require("Core.Save.EntitySerializer")
local SaveKeys = require("Core.Save.SaveKeys")
local SaveOrphans = require("Core.Save.SaveOrphans")
local SaveSchema = require("Core.Save.SaveSchema")

-- Saving and loading a game: collects the sections of a save (the ECS's, `EntitySerializer`, and
-- each subsystem's own, `SaveGame.section`), writes them with the engine's `SaveFile` (binary
-- container, compression and checksums in Rust, off the main thread when asked), and on load
-- migrates each section to the running code's version and hands it back to its owner.
--
-- A load has two steps, because the generated world comes from the seed, not from the save:
--   1. `SaveGame.read(path)` reads and checks the file; the game begins (`begin`), regenerates the
--      world the save's "game" section describes (seed, scenario, settings) and keys it
--      (`markGenerated`);
--   2. `SaveGame.restore(save)` recreates the saved entities and loads every section.
--
-- Design: doc/script/savegame.md; format: doc/script/savegame.md#format

---@class SaveSection
---@field id string
---@field version integer
---@field order number Load order: below 0 before the entities, above 0 after them (default 1)
---@field optional boolean A game that can't read it loads the save without it (kept and written
---back); else such a game refuses the save
---@field save fun(ctx: SaveContext): any Plain data, or nil to leave the section out
---@field load fun(data: any, ctx: SaveContext)

---@class LoadedSave
---@field path string
---@field seed string The header's seed (decimal)
---@field created number Unix milliseconds
---@field info table
---@field sections table<string, { version: integer, data: any, required: boolean }>
---@field broken { id: string, error: string, required: boolean }[] Sections that could not be read (checksum, decode, a newer compression or encoding)
---@field readMs number
---@field decodeMs number

---@class SaveGame
local SaveGame = {
    ---@type table<string, SaveSection>
    sections = {},
    ---@type table<string, fun(): RNG|nil>
    rngs = {},
}

SaveGame.EXTENSION = ".ltrsave"
-- The section of reference remaps for kept sections (`SaveOrphans`).
local REMAP = "save.remap"

---Registers a section: a subsystem's state that is not in components.
---@param spec { id: string, version: integer, order: number|nil, optional: boolean|nil, save: function, load: function }
function SaveGame.section(spec)
    assert(spec.id and spec.version and spec.save and spec.load, "SaveGame.section: needs id, version, save and load")
    assert(spec.id ~= EntitySerializer.ENTITIES and spec.id:sub(1, #EntitySerializer.PREFIX) ~= EntitySerializer.PREFIX,
        "SaveGame.section: ids starting with 'ecs.' belong to the entities")
    SaveGame.sections[spec.id] = {
        id = spec.id, version = spec.version, order = spec.order or 1, save = spec.save, load = spec.load,
        optional = spec.optional == true,
    }
end

---Registers a random generator whose position is saved and restored ("rng" section), so a loaded
---game draws the same numbers the saved one would have. `get` returns the generator as it is
---when the save is made or loaded (nil when there is none then).
---@param name string
---@param get fun(): RNG|nil
function SaveGame.rng(name, get)
    SaveGame.rngs[name] = get
end

SaveGame.section {
    id = "rng",
    version = 1,
    order = 1000, -- last: after every load that may have made or drawn from a generator
    optional = true,
    save = function()
        local states = {}
        for name, get in pairs(SaveGame.rngs) do
            local rng = get()
            if rng then states[name] = ffi.string(rng:getState()) end
        end
        return states
    end,
    load = function(states, ctx)
        for name, state in pairs(states) do
            local get = SaveGame.rngs[name]
            local rng = get and get()
            if not rng then
                ctx:warn("rng: no generator '%s' in this game", name)
            elseif not rng:setState(state) then
                ctx:warn("rng: bad state for '%s'", name)
            end
        end
    end,
}

---Begins a world that a save may describe: a new game, or a load before it rebuilds the world.
---Forgets the keys of the last one (`SaveKeys.reset`).
function SaveGame.begin()
    SaveKeys.reset()
    SaveOrphans.clear()
end

---Keys the world generated since `begin` (`SaveKeys.markGenerated`): call it right after the
---generation from the seed, both when a game starts and when one is loaded.
function SaveGame.markGenerated()
    SaveKeys.markGenerated()
end

local schemasLoaded = false

---Requires every module's save declarations (`script/Modules/<Module>/Save.lua`), so a load knows
---every kind whatever the game happened to require before.
function SaveGame.loadSchemas()
    if schemasLoaded then return end
    schemasLoaded = true
    require("Core.Save.SaveContent")
    for name in lfs.dir("./script/Modules") do
        if name:sub(1, 1) ~= "." and lfs.attributes("./script/Modules/" .. name .. "/Save.lua", "mode") == "file" then
            require("Modules." .. name .. ".Save")
        end
    end
end

local function sortedSections()
    local list = {}
    for _, s in pairs(SaveGame.sections) do list[#list + 1] = s end
    table.sort(list, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.id < b.id
    end)
    return list
end

---Every section of a save of the world as it is now, without writing it.
---@return { id: string, version: integer, data: any }[] sections
---@return SaveContext ctx
function SaveGame.collect()
    SaveGame.loadSchemas()
    local ctx = SaveContext("save")
    local sections = EntitySerializer.save(ctx, Registry)
    for _, s in ipairs(sections) do
        if s.id == EntitySerializer.ENTITIES then
            s.required = true
        else
            local schema = SaveSchema.byId[s.id:sub(#EntitySerializer.PREFIX + 1)]
            s.required = schema ~= nil and schema.required or false
        end
    end
    for _, s in ipairs(sortedSections()) do
        local data = s.save(ctx)
        if data ~= nil then
            sections[#sections + 1] = { id = s.id, version = s.version, data = data, required = not s.optional }
        end
    end
    -- What a load kept without understanding it, written back with its references' remap.
    local written = {}
    for _, s in ipairs(sections) do written[s.id] = true end
    local kept, remap = SaveOrphans.collect(ctx, written)
    for _, s in ipairs(kept) do
        s.required = false
        sections[#sections + 1] = s
    end
    if remap then sections[#sections + 1] = { id = REMAP, version = 1, data = remap, required = false } end
    return sections, ctx
end

---@class SaveOptions
---@field seed string|number|nil The game's seed, for the header (decimal string for a 64-bit one)
---@field info table|nil Plain data for the header's info block (name, scenario, ...): what a list of saves shows
---@field async boolean|nil Compress and write on a background thread; returns a job for `poll`
---@field level integer|nil Deflate level 0..9 (default 3)

---Saves the world to `path`. Returns the write's stats (fileBytes, rawBytes, encodeMs, compressMs,
---writeMs, collectMs, dangling), or with `async` a job id for `poll`.
---@param path string
---@param opts SaveOptions|nil
---@return table|integer
function SaveGame.save(path, opts)
    opts = opts or {}
    local clock = TimeStamp.Now()
    local sections, ctx = SaveGame.collect()
    local collectMs = clock:getElapsed() * 1000
    local info = {}
    for k, v in pairs(opts.info or {}) do info[k] = v end
    info.game = "Limit Theory Redux"
    info.version = Config.gameVersion
    info.build = Core.FFI.Engine.GetVersion()
    info.sections = #sections
    local result = SaveFile.write(path, {
        seed = opts.seed and tostring(opts.seed) or nil,
        info = info,
        sections = sections,
        async = opts.async,
        level = opts.level,
    })
    if rawtype(result) == "table" then
        result.collectMs = collectMs
        result.dangling = ctx.report.dangling
    end
    return result
end

---An async save's result once it is written (nil while it runs).
---@param job integer
---@return table|nil
function SaveGame.poll(job)
    return SaveFile.poll(job)
end

---Reads and checks a save. Nil and the reason when the file is not a readable save (missing, not a
---save, a broken header or section table, made by a newer format). A section that is broken on
---its own is listed in `broken` and left out.
---@param path string
---@return LoadedSave|nil
---@return string|nil error
function SaveGame.read(path)
    local file, err = SaveFile.read(path)
    if not file then return nil, err end
    local save = {
        path = path, seed = file.seed, created = file.created, info = file.info or {}, sections = {}, broken = {},
        readMs = file.readMs, decodeMs = file.decodeMs,
    }
    for _, s in ipairs(file.sections) do
        if s.error then
            table.insert(save.broken, { id = s.id, error = s.error, required = s.required })
        else
            save.sections[s.id] = { version = s.version, data = s.data, required = s.required }
        end
    end
    return save
end

---Whether this game can load a save, before anything is torn down for it. Nil when it can; else
---the reasons, one line each: a section the save marks required that this game can't read (damaged,
---unknown, newer than this game, or with no migration path). Optional ones are skipped at load.
---@param save LoadedSave
---@return string[]|nil problems
function SaveGame.check(save)
    SaveGame.loadSchemas()
    local problems = {}
    local function newer()
        local made = save.info.version and (" (made by version " .. tostring(save.info.version) .. ")") or ""
        return made
    end
    for _, b in ipairs(save.broken) do
        if b.required then problems[#problems + 1] = format("%s can't be read: %s", b.id, b.error) end
    end
    for id, section in pairs(save.sections) do
        if section.required and id ~= EntitySerializer.ENTITIES then
            local kind, current
            if id:sub(1, #EntitySerializer.PREFIX) == EntitySerializer.PREFIX then
                kind = SaveMigrations.current(id:sub(#EntitySerializer.PREFIX + 1))
                local schema = SaveSchema.byId[kind]
                current = schema and schema.version
            elseif id ~= REMAP then
                kind = SaveMigrations.current(id)
                local owner = SaveGame.sections[kind]
                current = owner and owner.version
            end
            if kind and not current then
                problems[#problems + 1] = format("%s is not in this game%s", id, newer())
            elseif kind then
                local ok, why = SaveMigrations.canMigrate(kind, section.version, current)
                if not ok then problems[#problems + 1] = format("%s: %s%s", id, why, newer()) end
            end
        end
    end
    table.sort(problems)
    return #problems > 0 and problems or nil
end

---The data of one of a save's sections, migrated to the running code's version, or nil (and why).
---Used for what a load needs before `restore`, such as the "game" section that says what to
---regenerate.
---@param save LoadedSave
---@param id string
---@param ctx SaveContext|nil
---@return any data
---@return string|nil why
function SaveGame.sectionData(save, id, ctx)
    local section = save.sections[id]
    local owner = SaveGame.sections[id]
    if not section then return nil, "missing" end
    if not owner then return nil, "unknown section" end
    local ok, why = SaveMigrations.canMigrate(id, section.version, owner.version)
    if not ok then return nil, why end
    local data = section.data
    if section.version ~= owner.version then
        ctx = ctx or SaveContext("load")
        data = SaveMigrations.migrate(id, section.version, owner.version, data, ctx)
        ctx:migrated(id, section.version, owner.version)
    end
    return data
end

---Recreates the save's entities and loads its sections into the regenerated world. Returns the
---load's context, whose report says what was skipped, migrated or dropped.
---@param save LoadedSave
---@return SaveContext
function SaveGame.restore(save)
    SaveGame.loadSchemas()
    local problems = SaveGame.check(save)
    if problems then
        error("Save: this game can't load " .. save.path .. ": " .. table.concat(problems, "; "), 0)
    end
    local ctx = SaveContext("load")
    for _, b in ipairs(save.broken) do ctx:skip(b.id, b.error) end
    local remaps = save.sections[REMAP]
    ctx.remaps = remaps and rawtype(remaps.data) == "table" and remaps.data or {}
    local function keep(id, section)
        if not section.required then SaveOrphans.keep(id, section, ctx, ctx.remaps[id]) end
    end

    -- Every section's data, migrated, before anything loads. A migration may read another
    -- section (`ctx:section`), which is then migrated first.
    local failed = {}
    ctx.readSection = function(id)
        local data, why = SaveGame.sectionData(save, id, ctx)
        if why == "unknown section" then return save.sections[id].data end
        if why then failed[id] = why end
        return data
    end
    local ids = {}
    for id in pairs(save.sections) do
        if id ~= EntitySerializer.ENTITIES and id ~= REMAP and id:sub(1, #EntitySerializer.PREFIX) ~= EntitySerializer.PREFIX then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)
    local pending = {}
    for _, id in ipairs(ids) do
        ctx:section(id)
        if not SaveGame.sections[id] then
            ctx:skip(id, "unknown section")
            keep(id, save.sections[id])
        elseif failed[id] then
            ctx:skip(id, failed[id])
            keep(id, save.sections[id])
        else
            pending[id] = true
        end
    end

    local list = sortedSections()
    local function loadSections(before)
        for _, s in ipairs(list) do
            if pending[s.id] and ((before and s.order < 0) or (not before and s.order >= 0)) then
                pending[s.id] = nil
                ctx.remap = ctx.remaps[s.id]
                local ok, err = pcall(s.load, ctx.sections[s.id], ctx)
                ctx.remap = nil
                if not ok then ctx:warn("section %s did not load: %s", s.id, tostring(err)) end
            end
        end
    end
    local clock = os.clock()
    loadSections(true)
    ctx.report.timings.sectionsBefore = os.clock() - clock
    EntitySerializer.load(ctx, Registry, save.sections, keep)
    clock = os.clock()
    loadSections(false)
    ctx.report.timings.sectionsAfter = os.clock() - clock
    local slow = {}
    for step, seconds in pairs(ctx.report.timings) do
        if seconds >= 0.005 then slow[#slow + 1] = { step = step, ms = seconds * 1000 } end
    end
    table.sort(slow, function(a, b) return a.ms > b.ms end)
    local parts = {}
    for i = 1, math.min(#slow, 12) do parts[i] = format("%s %.0f", slow[i].step, slow[i].ms) end
    Log.Info("Save: restore steps (ms): %s", table.concat(parts, ", "))

    local lines = ctx:reportLines()
    if #lines > 0 then
        Log.Warn("Save: loaded %s with %d notes:", save.path, #lines)
        for _, line in ipairs(lines) do Log.Warn("Save:   %s", line) end
    else
        Log.Info("Save: loaded %s", save.path)
    end
    return ctx
end

return SaveGame
