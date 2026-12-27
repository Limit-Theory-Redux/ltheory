local SaveFile = require("SaveFile")
local Registry = require("Core.ECS.Registry")
local SaveContext = require("Core.Save.SaveContext")
local SaveMigrations = require("Core.Save.SaveMigrations")
local EntitySerializer = require("Core.Save.EntitySerializer")
local SaveKeys = require("Core.Save.SaveKeys")
local SaveArchetypes = require("Core.Save.SaveArchetypes")
local SaveSchema = require("Core.Save.SaveSchema")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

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
---@field broken { id: string, error: string, required: boolean }[] Sections that could not be read (checksum,
---decode, a newer compression or encoding)
---@field readMs number
---@field decodeMs number

---@class SaveGame
local SaveGame = {
    ---@type table<string, SaveSection>
    sections = {},
    ---@type table<string, fun(): RNG|nil>
    rngs = {},
    ---@type table<string, fun()> What sets the state each owner keeps outside the world back, by owner
    resets = {},
    ---@type SaveJob|nil The save under way, for what shows it
    saving = nil,
    ---@type SaveJob|nil The load under way, for what shows it
    loading = nil,
    ---@type string|nil Why the last load failed, for what shows it
    loadError = nil,
}

SaveGame.EXTENSION = ".ltrsave"

---@type (fun())[] What `collect` calls before it captures the world (`SaveGame.before`)
local hooks = {}

---Calls `fn` before each save captures the world: for work under way that a save can't keep half done. In the
---save's task it may wait for that work over frames (`FrameScheduler:nextFrame`); outside one it has to end it.
---@param fn fun()
function SaveGame.before(fn)
    hooks[#hooks + 1] = fn
end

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

---Registers what sets a subsystem's state back to what a new game starts with, run whenever a game begins
---(`begin`): for the state of a game that isn't in its world's entities, so that none of it reaches the next.
---@param id string Its section's id
---@param reset fun()
function SaveGame.onBegin(id, reset)
    SaveGame.resets[id] = reset
end

---Begins a world that a save may describe: a new game, or a load before it rebuilds the world.
---Forgets the keys of the last one (`SaveKeys.reset`) and the state its owners set back (`onBegin`).
function SaveGame.begin()
    SaveKeys.reset()
    for _, reset in pairs(SaveGame.resets) do reset() end
end

---Begins another star system's world in a running game (a jump): forgets the old system's keys,
---keeps what the game made before as the game's (`SaveKeys.beginSystem`).
function SaveGame.beginSystem()
    SaveKeys.beginSystem()
end

---Keys the world generated since `begin` or `beginSystem` (`SaveKeys.markGenerated`): call it right
---after the generation from the seed, when a game starts, when one is loaded and after a jump.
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

---Every section of a save of the world as it is now, without writing it. Run as a task
---(`FrameScheduler`), it spreads over frames; the world must hold still meanwhile (`startSave`).
---@param onProgress fun(fraction: number, label: string)|nil
---@return { id: string, version: integer, data: any }[] sections
---@return SaveContext ctx
function SaveGame.collect(onProgress)
    SaveGame.loadSchemas()
    for _, hook in ipairs(hooks) do hook() end
    local ctx = SaveContext("save")
    ctx.onProgress = onProgress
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
        ctx:step(0.85, "Saving the galaxy and its history")
        local data = s.save(ctx)
        if data ~= nil then
            sections[#sections + 1] = { id = s.id, version = s.version, data = data, required = not s.optional }
        end
    end
    return sections, ctx
end

---@class SaveOptions
---@field seed string|number|nil The game's seed, for the header (decimal string for a 64-bit one)
---@field info table|nil Plain data for the header's info block (name, scenario, ...): what a list of saves shows
---@field async boolean|nil Compress and write on a background thread; returns a job for `poll`
---@field level integer|nil Deflate level 0..9 (default 3)

local function infoOf(opts, sections)
    local info = {}
    for k, v in pairs(opts.info or {}) do info[k] = v end
    info.game = "Limit Theory Redux"
    info.version = Config.gameVersion
    info.build = Core.FFI.Engine.GetVersion()
    info.sections = #sections
    return info
end

---Saves the world to `path` at once, on this frame: the capture and the encoding on the main
---thread (with `async`, compressing and writing in the background). Returns the write's stats
---(fileBytes, rawBytes, encodeMs, compressMs, writeMs, collectMs, dangling), or with `async` a job
---id for `poll`. A running game saves with `startSave`, which does not stop it.
---@param path string
---@param opts SaveOptions|nil
---@return table|integer
function SaveGame.save(path, opts)
    opts = opts or {}
    local clock = TimeStamp.Now()
    -- Nothing holds the world still here: a pause would let it change between one kind of component and the next.
    local sections, ctx = FrameScheduler:atOnce(SaveGame.collect)
    local collectMs = clock:getElapsed() * 1000
    local info = infoOf(opts, sections)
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

-- Milliseconds of each frame a save or a load may take while it runs (the world holds still
-- meanwhile, so this is the frame's own time it takes, not the simulation's).
SaveGame.FRAME_BUDGET_MS = 12

---@class SaveJob A save or a load running over frames: what it does and how far it is.
---@field kind "save"|"load"
---@field name string
---@field label string What it does now
---@field fraction number 0..1
---@field holding boolean The world holds still for it (`GameState:HoldSim`)
---@field done boolean
---@field ok boolean|nil Once done
---@field error string|nil Once done, when it failed
---@field result table|nil Once done: a save's write stats

---Starts a save that does not stop the game: the world holds still while it is captured and
---encoded, a few milliseconds of each frame (`FRAME_BUDGET_MS`) with the screen still drawn, then
---runs on while a background thread compresses and writes the file. Returns the job, which the
---game shows and polls (`done`).
---@param path string
---@param opts SaveOptions|nil
---@return SaveJob
function SaveGame.startSave(path, opts)
    opts = opts or {}
    local job = { kind = "save", name = opts.info and opts.info.name or path, label = "Saving", fraction = 0,
        holding = true, done = false }
    GameState:HoldSim("save")
    local budget = FrameScheduler.budgetMs
    FrameScheduler.budgetMs = math.max(budget, SaveGame.FRAME_BUDGET_MS)
    local function release()
        if job.holding then
            job.holding = false
            GameState:ReleaseSim("save")
            FrameScheduler.budgetMs = budget
        end
    end
    FrameScheduler:spawn("save", function()
        local clock = TimeStamp.Now()
        local ok, err = xpcall(function()
            local sections, ctx = SaveGame.collect(function(fraction, label)
                job.fraction, job.label = fraction * 0.9, label
            end)
            -- Encoded now, while the world still holds still: what is written is this moment's.
            job.label = "Saving the world"
            for i, section in ipairs(sections) do
                section.bytes = SaveFile.encode(section.data)
                section.data = nil
                job.fraction = 0.9 + 0.1 * i / #sections
                FrameScheduler:checkpoint()
            end
            local captureMs = clock:getElapsed() * 1000
            release()
            job.label, job.fraction = "Writing the save", 1
            local write = SaveFile.write(path, { seed = opts.seed and tostring(opts.seed) or nil,
                info = infoOf(opts, sections), sections = sections, async = true, level = opts.level })
            local result
            repeat
                FrameScheduler:nextFrame()
                result = SaveFile.poll(write)
            until result
            if not result.ok then error(result.error, 0) end
            result.captureMs = captureMs
            result.dangling = ctx.report.dangling
            job.result = result
        end, debug.traceback)
        release()
        job.done, job.ok, job.error = true, ok, not ok and tostring(err) or nil
    end)
    return job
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
    return SaveGame.fromFile(path, file)
end

---Reads a save without stopping the game, as a task (`FrameScheduler`): the file is read, checked
---and inflated on a background thread, and its sections decoded one at a time, within the frame's
---budget. Outside a task it waits on the thread.
---@param path string
---@param onProgress fun(fraction: number)|nil
---@return LoadedSave|nil
---@return string|nil error
function SaveGame.readAsync(path, onProgress)
    local job = SaveFile.readAsync(path)
    local file
    repeat
        FrameScheduler:nextFrame()
        file = SaveFile.poll(job)
    until file
    if not file.ok then return nil, file.error end
    local clock = TimeStamp.Now()
    for i, s in ipairs(file.sections) do
        if not s.error then
            local ok, value = pcall(SaveFile.decode, s.data)
            if ok then s.data = value else s.data, s.error = nil, "undecodable: " .. tostring(value) end
        end
        if onProgress then onProgress(i / #file.sections) end
        FrameScheduler:checkpoint()
    end
    file.decodeMs = clock:getElapsed() * 1000
    return SaveGame.fromFile(path, file)
end

---A save from what `SaveFile` read.
---@param path string
---@param file table
---@return LoadedSave
function SaveGame.fromFile(path, file)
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
    -- The entities, and the archetypes that rebuild them: without one, every ship or station of it
    -- would be dropped.
    local head = save.sections[EntitySerializer.ENTITIES]
    if head and head.version ~= EntitySerializer.VERSION then
        problems[#problems + 1] = format("%s: version %d, this game has %d%s", EntitySerializer.ENTITIES,
            head.version, EntitySerializer.VERSION, newer())
    elseif head and rawtype(head.data) == "table" then
        for name, from in pairs(head.data.archetypeVersions or {}) do
            local archetype = SaveArchetypes.byName[name]
            local kind = SaveArchetypes.kind(name)
            if not archetype then
                problems[#problems + 1] = format("%s is not in this game%s", kind, newer())
            else
                local ok, why = SaveMigrations.canMigrate(kind, from, archetype.version)
                if not ok then problems[#problems + 1] = format("%s: %s%s", kind, why, newer()) end
            end
        end
    end
    for id, section in pairs(save.sections) do
        if section.required and id ~= EntitySerializer.ENTITIES then
            local kind, current
            if id:sub(1, #EntitySerializer.PREFIX) == EntitySerializer.PREFIX then
                kind = id:sub(#EntitySerializer.PREFIX + 1)
                local schema = SaveSchema.byId[kind]
                current = schema and schema.version
            else
                kind = id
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
---Run as a task (`FrameScheduler`), it spreads over frames; the world must hold still meanwhile.
---@param save LoadedSave
---@param onProgress fun(fraction: number, label: string)|nil
---@return SaveContext
function SaveGame.restore(save, onProgress)
    SaveGame.loadSchemas()
    local problems = SaveGame.check(save)
    if problems then
        error("Save: this game can't load " .. save.path .. ": " .. table.concat(problems, "; "), 0)
    end
    local ctx = SaveContext("load")
    ctx.onProgress = onProgress
    for _, b in ipairs(save.broken) do ctx:skip(b.id, b.error) end

    -- Every section's data, migrated, before anything loads.
    local ids = {}
    for id in pairs(save.sections) do
        if id ~= EntitySerializer.ENTITIES and id:sub(1, #EntitySerializer.PREFIX) ~= EntitySerializer.PREFIX then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)
    local pending = {}
    for _, id in ipairs(ids) do
        local data, why = SaveGame.sectionData(save, id, ctx)
        if why then
            ctx:skip(id, why)
        else
            -- (A migration that returned nil dropped it: nothing to load.)
            pending[id] = data
        end
    end

    local list = sortedSections()
    local function loadSections(before)
        for _, s in ipairs(list) do
            local data = pending[s.id]
            if data ~= nil and ((before and s.order < 0) or (not before and s.order >= 0)) then
                pending[s.id] = nil
                ctx:step(before and 0.03 or 0.97, before and "Loading the history and the economy" or "Loading the rest")
                local ok, err = pcall(s.load, data, ctx)
                if not ok then ctx:warn("section %s did not load: %s", s.id, tostring(err)) end
            end
        end
    end
    local clock = os.clock()
    loadSections(true)
    ctx.report.timings.sectionsBefore = os.clock() - clock
    EntitySerializer.load(ctx, Registry, save.sections)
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
