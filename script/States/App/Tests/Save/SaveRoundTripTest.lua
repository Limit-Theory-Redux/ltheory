-- Saves a large synthetic world, loads it back into a fresh registry and checks the world is the
-- same: saving it again gives the same bytes in every section, entity references point at the
-- same entities, an archetype rebuilt its entities, the generated world was overlaid and lost what
-- the save had destroyed, and a saved random generator continues the same sequence. Then checks
-- damaged files: a flipped byte, a truncation and a file that is not a save. Logs the timings of
-- every step.
--
-- LTHEORY_SAVE_SHIPS sets the number of ships (2000 by default); each has a crew of three people
-- and a hold of a few item stacks, so the world has about ten entities per ship.
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Component = require("Core.ECS.Component")
local SaveFile = require("SaveFile")
local SaveGame = require("Core.Save.SaveGame")
local SaveSchema = require("Core.Save.SaveSchema")
local SaveArchetypes = require("Core.Save.SaveArchetypes")
local SaveKeys = require("Core.Save.SaveKeys")
local FittingData = require("Modules.Fitting.FittingData")
local ModuleDesigns = require("Modules.Fitting.ModuleDesigns")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")

---@class SaveRoundTripTest: Application
local SaveRoundTripTest = Subclass("SaveRoundTripTest", Application)

-- A ship's data: entity references in every shape a field can take.
local Crewed = Subclass("SaveTestCrewedComponent", Component, function(self)
    self:setComponentName("SaveTestCrewed")
    self.captain = nil
    self.crew = {}
    self.standing = {}
    self.cargo = {}
    self.home = nil
    self.friends = {}
end)

-- What an archetype builds and the save does not hold.
local Hull = Subclass("SaveTestHullComponent", Component, function(self, seed)
    self:setComponentName("SaveTestHull")
    self.builtFrom = seed
    self.finished = false
end)

SaveSchema.component(Crewed, {
    version = 1,
    fields = {
        captain = "entity",
        crew = { list = "entity" },
        standing = { idMap = "number" },
        cargo = "any",
        home = "entityId",
        friends = { list = "entityId" },
    },
})
SaveSchema.transient(Hull, { reason = "built by the test archetype" })

SaveArchetypes.define("saveTestShip", {
    version = 1,
    save = function(entity) return { seed = entity:get(CoreComponents.Seed):getSeed() } end,
    build = function(recipe)
        local e = Entity.Create("hull")
        e:add(Hull(recipe.seed))
        return e
    end,
    finish = function(entity) entity:get(Hull).finished = true end,
})

local function shipCount()
    return tonumber(os.getenv("LTHEORY_SAVE_SHIPS") or "") or 2000
end

local GENERATED = 300

-- The world a seed generates: what a load regenerates instead of reading.
local function generate()
    SaveGame.begin()
    for i = 1, GENERATED do
        local body = Entity.Create(format("Body %d", i))
        local t = PhysicsComponents.Transform()
        t:setPos(Position(i * 1000, 0, -i))
        body:add(t)
        body:add(CoreComponents.Health(500))
    end
    SaveGame.markGenerated()
end

local function generatedIds()
    local ids = {}
    for i = 1, GENERATED do ids[i] = SaveKeys.idOf("g" .. i) end
    return ids
end

function SaveRoundTripTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("SaveRoundTripTest: FAILED: " .. what, ...)
    end
end

---A module design the world has added, and one it has changed.
local function changeDesigns()
    local designs = FittingData.get().designs
    local added, changed = DeepClone(designs["cargo-sm"]), DeepClone(designs["cargo-m"])
    added.id, added.traits = "test-cargo", { "sealed" }
    changed.revision, changed.stats.capacity = 1.5, 1e6 / 3
    ModuleDesigns.put(added)
    ModuleDesigns.put(changed)
end

function SaveRoundTripTest:buildWorld(rng)
    generate()
    changeDesigns()
    local bodies = generatedIds()
    -- Play changes part of the generated world: damage, and a few bodies destroyed.
    for i = 1, GENERATED, 7 do Entity(bodies[i]):get(CoreComponents.Health):setCurrentHealth(123) end
    for i = 5, GENERATED, 50 do Registry:destroyEntity(Entity(bodies[i])) end

    local factions = {}
    for f = 1, 8 do
        local faction = Entity.Create(format("Faction %d", f))
        faction:add(CoreComponents.Health(1))
        factions[f] = faction
    end
    local ships = {}
    for s = 1, shipCount() do
        local ship = Entity.Create(format("Ship %d", s))
        ship:add(CoreComponents.Seed(rng:get31()))
        SaveArchetypes.mark(ship, "saveTestShip")
        ship:add(Hull(-1))
        local t = PhysicsComponents.Transform()
        t:setPos(Position(rng:getUniformRange(-1e6, 1e6), rng:getUniformRange(-1e6, 1e6), rng:getUniformRange(-1e6, 1e6)))
        t:setRot(Quat.Create(0, 0.6, 0, 0.8))
        ship:add(t)
        ship:add(CoreComponents.Health(rng:getInt(50, 300)))
        ship:add(CoreComponents.Tag())
        local crewed = Crewed()
        for c = 1, 3 do
            local person = Entity.Create(format("Person %d-%d", s, c))
            person:add(CoreComponents.Health(100))
            Registry:attachEntity(ship, person)
            crewed.crew[c] = person
        end
        crewed.captain = crewed.crew[1]
        crewed.home = bodies[1 + s % GENERATED] -- some of these were destroyed: dangling
        -- The middle one was destroyed: dangling, and the list closes over it.
        crewed.friends = { bodies[2], bodies[5], bodies[3] }
        for f = 1, #factions, 3 do crewed.standing[factions[f].id] = rng:getUniformRange(-1, 1) end
        for k = 1, 4 do crewed.cargo[k] = { item = "ore" .. k, quantity = rng:getInt(1, 100), quality = rng:getUniform() } end
        ship:add(crewed)
        ships[s] = ship
    end
    return ships
end

local function encodeAll(sections)
    local out = {}
    for _, s in ipairs(sections) do out[s.id] = SaveFile.encode(s.data) end
    return out
end

local function counts()
    local n = 0
    for _ in pairs(Registry.entities) do n = n + 1 end
    return n
end

function SaveRoundTripTest:onInit()
    self.passed, self.failed = 0, 0
    SaveGame.loadSchemas()
    local dir = Config.paths.files .. "saves/test/"
    local path = dir .. "roundtrip" .. SaveGame.EXTENSION

    local rng = RNG.Create(777)
    SaveGame.rng("saveTest", function() return rng end)
    local clock = TimeStamp.Now()
    self:buildWorld(rng)
    local entityCount = counts()
    Log.Info("SaveRoundTripTest: built %d entities (%d ships) in %.0f ms", entityCount, shipCount(),
        clock:getElapsed() * 1000)

    -- Save.
    local before = encodeAll(SaveGame.collect())
    local stats = SaveGame.save(path, { seed = "18446744073709551557", info = { name = "round trip" } })
    Log.Info("SaveRoundTripTest: saved %.2f MB (%.2f MB raw): collect %.0f ms, encode %.0f ms, compress %.0f ms, write %.0f ms; %d dangling references",
        stats.fileBytes / 1e6, stats.rawBytes / 1e6, stats.collectMs, stats.encodeMs, stats.compressMs, stats.writeMs,
        stats.dangling)
    -- A coroutine of the caller's own (a test's script) is no save spread over frames: the world is not held.
    local script = coroutine.create(function() SaveGame.save(path, { seed = "18446744073709551557", info = { name = "round trip" } }) end)
    local resumed, saveError = coroutine.resume(script)
    self:check(resumed and coroutine.status(script) == "dead", "a save at once does not pause in a coroutine (%s)", tostring(saveError))
    self:check(stats.dangling > 0, "references to destroyed generated bodies are counted as dangling")
    local expected = {}
    for i = 1, 5 do expected[i] = tostring(rng:get64()) end

    -- A fresh world: the generated part regenerated, the rest loaded.
    Registry:clear()
    rng = RNG.Create(1)
    clock = TimeStamp.Now()
    generate()
    local save, err = SaveGame.read(path)
    self:check(save ~= nil, "the save reads: %s", tostring(err))
    if not save then return self:finish() end
    local readMs = clock:getElapsed() * 1000
    local ctx = SaveGame.restore(save)
    Log.Info("SaveRoundTripTest: loaded in %.0f ms (read %.0f ms of which file %.0f ms and decode %.0f ms, restore %.0f ms)",
        clock:getElapsed() * 1000, readMs, save.readMs, save.decodeMs, clock:getElapsed() * 1000 - readMs)
    self:check(#ctx:reportLines() == 0, "a same-version load has nothing to report (%s)", table.concat(ctx:reportLines(), "; "))
    self:check(save.info.name == "round trip" and save.seed == "18446744073709551557", "header and info round trip")

    -- The same world.
    self:check(counts() == entityCount, "entity count %d after load, %d before", counts(), entityCount)
    local after = encodeAll(SaveGame.collect())
    local same, sections = true, 0
    for id, bytes in pairs(before) do
        sections = sections + 1
        if after[id] ~= bytes then
            same = false
            Log.Warn("SaveRoundTripTest: section %s differs after the round trip (%d vs %d bytes)", id, #bytes, #(after[id] or ""))
        end
    end
    for id in pairs(after) do
        if not before[id] then same = false Log.Warn("SaveRoundTripTest: new section %s after load", id) end
    end
    self:check(same, "every one of the %d sections saves to the same bytes after the round trip", sections)

    local hulls, finished, references, listsClosed = 0, 0, true, true
    for entity, hull in Registry:view(Hull) do
        hulls = hulls + 1
        if hull.finished and hull.builtFrom == entity:get(CoreComponents.Seed):getSeed() then finished = finished + 1 end
        local crewed = entity:get(Crewed)
        local parentOk = crewed and crewed.captain and crewed.captain:get(CoreComponents.Parent):getParent() == entity
        if not (parentOk and #crewed.crew == 3 and crewed.crew[1] == crewed.captain) then references = false end
        if crewed then
            local friends = crewed.friends
            if not (#friends == 2 and friends[1] == SaveKeys.idOf("g2") and friends[2] == SaveKeys.idOf("g3")) then
                listsClosed = false
            end
        end
    end
    self:check(hulls == shipCount() and finished == hulls, "the archetype rebuilt and finished every ship (%d of %d)", finished, shipCount())
    self:check(references, "captains, crews and parents point at the loaded entities")
    self:check(listsClosed, "a list of references loses only the one that dangled, not what follows it")
    local bodies = generatedIds()
    self:check(not Registry:hasEntity(Entity(bodies[5])) and Registry:hasEntity(Entity(bodies[6])),
        "generated bodies the save had destroyed are destroyed again")
    self:check(Entity(bodies[8]):get(CoreComponents.Health):getCurrentHealth() == 123,
        "the generated world is overlaid with its saved components")

    local designs = FittingData.get().designs
    self:check(designs["test-cargo"] ~= nil and designs["test-cargo"].traits[1] == "sealed"
        and designs["cargo-m"].stats.capacity == 1e6 / 3, "the world's own module designs are back")

    local continued = true
    for i = 1, 5 do continued = continued and tostring(rng:get64()) == expected[i] end
    self:check(continued, "the saved generator continues the same sequence")

    self:checkDamage(path, dir)
    self:finish()
end

---Damaged copies of the save: a flipped byte breaks one section, which is reported and skipped;
---a truncated file or one that is not a save does not load, and says why.
function SaveRoundTripTest:checkDamage(path, dir)
    local f = io.open(path, "rb")
    local bytes = f:read("*a")
    f:close()
    local function write(name, data)
        local p = dir .. name
        local out = io.open(p, "wb")
        out:write(data)
        out:close()
        return p
    end

    -- The last section is the generators': flip a byte inside it.
    local at = #bytes - 3
    local flipped = bytes:sub(1, at - 1) .. string.char((bytes:byte(at) + 1) % 256) .. bytes:sub(at + 1)
    local save, err = SaveGame.read(write("flipped" .. SaveGame.EXTENSION, flipped))
    self:check(save ~= nil and #save.broken == 1 and save.broken[1].id == "rng", "a flipped byte breaks only its section (%s)",
        save and #save.broken or tostring(err))
    if save then
        Registry:clear()
        generate()
        local ctx = SaveGame.restore(save)
        self:check(#ctx.report.skipped == 1 and ctx.report.skipped[1].kind == "rng", "the broken section is reported as skipped")
    end

    local truncated, terr = SaveGame.read(write("truncated" .. SaveGame.EXTENSION, bytes:sub(1, math.floor(#bytes / 2))))
    self:check(truncated == nil or #truncated.broken > 0, "a truncated save is refused or reports its cut sections (%s)", tostring(terr))
    local short, serr = SaveGame.read(write("short" .. SaveGame.EXTENSION, bytes:sub(1, 40)))
    self:check(short == nil and serr ~= nil, "a save cut inside its header is refused (%s)", tostring(serr))
    local garbage, gerr = SaveGame.read(write("garbage" .. SaveGame.EXTENSION, string.rep("x", 4096)))
    self:check(garbage == nil and gerr ~= nil, "a file that is not a save is refused (%s)", tostring(gerr))
    local missing, merr = SaveGame.read(dir .. "missing" .. SaveGame.EXTENSION)
    self:check(missing == nil and merr ~= nil, "a missing save is refused (%s)", tostring(merr))
end

function SaveRoundTripTest:finish()
    Log.Info("SaveRoundTripTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return SaveRoundTripTest
