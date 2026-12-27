-- How saves cross game versions, both ways:
--   * a save that needs what this game doesn't have (a required section it doesn't know, a
--     required component kind saved by a newer schema) is refused by `SaveGame.check` before
--     anything changes, with the reasons; `restore` refuses it too;
--   * a newer game's optional data (a section and a component kind this game doesn't know) is
--     skipped and reported, the rest loads, and this game's next save leaves it out;
--   * content renamed since a save loads through its alias, and content gone is reported;
--   * module designs a game added or changed come back with its save and reach no other game; the others are
--     those of the build that loads it, also in a save from before designs were saved, and one that doesn't
--     check here is replaced.
-- "A newer game" here is this test declaring kinds, saving, and forgetting them again.
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Component = require("Core.ECS.Component")
local SaveGame = require("Core.Save.SaveGame")
local SaveSchema = require("Core.Save.SaveSchema")
local SaveTypes = require("Core.Save.SaveTypes")
local SaveContent = require("Core.Save.SaveContent")
local SaveArchetypes = require("Core.Save.SaveArchetypes")
local SaveContext = require("Core.Save.SaveContext")
local CoreComponents = require("Modules.Core.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Items = require("Shared.Registries.Items")
local GameSave = require("States.GameSave")
local FittingData = require("Modules.Fitting.FittingData")
local ModuleDesigns = require("Modules.Fitting.ModuleDesigns")
require("Shared.Definitions.ItemDefs")

---@class SaveCompatibilityTest: Application
local SaveCompatibilityTest = Subclass("SaveCompatibilityTest", Application)

local Future = Subclass("SaveTestFutureComponent", Component, function(self)
    self:setComponentName("SaveTestFuture")
end)
local Needed = Subclass("SaveTestNeededComponent", Component, function(self)
    self:setComponentName("SaveTestNeeded")
end)

local future = {}

local function declareFuture()
    SaveSchema.component(Future, { id = "SaveTestFutureKind", version = 1, fields = { friend = "entity", note = "string" } })
    SaveGame.section {
        id = "test.future", version = 1, optional = true,
        save = function(ctx) return future.friend and { friend = ctx:refOf(future.friend.id) } or nil end,
        load = function(data, ctx) future.loadedFriend = ctx:entityOf(data.friend) end,
    }
end

local function forget(cls, kindId, sectionId)
    if cls then
        SaveSchema.byClass[cls] = nil
        SaveSchema.byId[kindId] = nil
    end
    if sectionId then SaveGame.sections[sectionId] = nil end
end

local function named(name)
    for entity, cmp in Registry:view(NameComponent) do
        if cmp:getName() == name then return entity end
    end
    return nil
end

function SaveCompatibilityTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("SaveCompatibilityTest: FAILED: " .. what, ...)
    end
end

local function fresh()
    Registry:clear()
    SaveGame.begin()
end

function SaveCompatibilityTest:refusesWhatItCantLoad(dir)
    -- A required section this game doesn't know.
    fresh()
    Entity.Create("Somebody"):add(CoreComponents.Health(10))
    SaveGame.section { id = "test.required", version = 1, save = function() return { x = 1 } end, load = function() end }
    SaveGame.save(dir .. "required-section" .. SaveGame.EXTENSION, {})
    forget(nil, nil, "test.required")
    local save = assert(SaveGame.read(dir .. "required-section" .. SaveGame.EXTENSION))
    local problems = SaveGame.check(save)
    self:check(problems ~= nil and problems[1]:find("test.required", 1, true) ~= nil,
        "a required section this game doesn't know refuses the save (%s)", tostring(problems and problems[1]))
    fresh()
    local before = 0
    for _ in pairs(Registry.entities) do before = before + 1 end
    local ok, err = pcall(SaveGame.restore, save)
    local after = 0
    for _ in pairs(Registry.entities) do after = after + 1 end
    self:check(not ok and tostring(err):find("can't load", 1, true) ~= nil and after == before,
        "restore refuses it too, and changes nothing (%s)", tostring(err))

    -- A required component kind saved by a newer schema.
    fresh()
    SaveSchema.component(Needed, { id = "SaveTestNeeded", version = 5, required = true, fields = { x = "number" } })
    local e = Entity.Create("Needer")
    local n = Needed()
    n.x = 3
    e:add(n)
    SaveGame.save(dir .. "required-kind" .. SaveGame.EXTENSION, {})
    forget(Needed, "SaveTestNeeded")
    SaveSchema.component(Needed, { id = "SaveTestNeeded", version = 2, required = true, fields = { x = "number" } })
    save = assert(SaveGame.read(dir .. "required-kind" .. SaveGame.EXTENSION))
    problems = SaveGame.check(save)
    self:check(problems ~= nil and problems[1]:find("newer", 1, true) ~= nil,
        "a required component kind from a newer schema refuses the save (%s)", tostring(problems and problems[1]))
    forget(Needed, "SaveTestNeeded")

    -- An entity whose archetype is newer than this game's, or not in it.
    fresh()
    local function archetype(version)
        SaveArchetypes.define("saveTestBuilt", {
            version = version,
            save = function() return {} end,
            build = function() return Entity.Create("built") end,
        })
    end
    archetype(5)
    local built = Entity.Create("Built")
    built:add(CoreComponents.Health(1))
    SaveArchetypes.mark(built, "saveTestBuilt")
    SaveGame.save(dir .. "archetype" .. SaveGame.EXTENSION, {})
    for _, version in ipairs({ 2, false }) do
        if version then archetype(version) else SaveArchetypes.byName.saveTestBuilt = nil end
        problems = SaveGame.check(assert(SaveGame.read(dir .. "archetype" .. SaveGame.EXTENSION)))
        self:check(problems ~= nil and problems[1]:find("archetype.saveTestBuilt", 1, true) ~= nil,
            "an archetype %s refuses the save (%s)", version and "from a newer game" or "this game lacks",
            tostring(problems and problems[1]))
    end
end

function SaveCompatibilityTest:skipsWhatItDoesntKnow(dir)
    -- The newer game: an entity with a future component, and a future section.
    fresh()
    declareFuture()
    local a = Entity.Create("A")
    a:add(CoreComponents.Health(1))
    local b = Entity.Create("B")
    b:add(CoreComponents.Health(1))
    local f = Future()
    f.friend, f.note = b, "skipped"
    a:add(f)
    future.friend = b
    SaveGame.save(dir .. "newer" .. SaveGame.EXTENSION, {})

    -- This game, which has neither: it loads the rest, and its own save leaves them out.
    forget(Future, "SaveTestFutureKind", "test.future")
    future = {}
    fresh()
    local save = assert(SaveGame.read(dir .. "newer" .. SaveGame.EXTENSION))
    self:check(SaveGame.check(save) == nil, "optional data this game doesn't know doesn't refuse the save")
    local ctx = SaveGame.restore(save)
    local skipped = {}
    for _, s in ipairs(ctx.report.skipped) do skipped[s.kind] = true end
    self:check(skipped["test.future"] and skipped["ecs.c.SaveTestFutureKind"], "it is skipped and reported")
    self:check(named("A") ~= nil and named("B") ~= nil, "the rest loads")
    SaveGame.save(dir .. "older" .. SaveGame.EXTENSION, {})
    local resaved = assert(SaveGame.read(dir .. "older" .. SaveGame.EXTENSION))
    self:check(resaved.sections["test.future"] == nil and resaved.sections["ecs.c.SaveTestFutureKind"] == nil,
        "this game's next save doesn't write it back")
end

---Saves the running game to `name`; `without` leaves that section out, as a game that has no such section does.
local function saveAs(dir, name, without)
    local section = without and SaveGame.sections[without]
    if section then SaveGame.sections[without] = nil end
    SaveGame.save(dir .. name .. SaveGame.EXTENSION, {})
    if section then SaveGame.sections[without] = section end
end

local function loadAs(dir, name)
    fresh()
    return SaveGame.restore(assert(SaveGame.read(dir .. name .. SaveGame.EXTENSION)))
end

---Whether the running game's designs are the ones a game starts with, in their order.
local function hasStartingDesigns()
    return DeepEquals(FittingData.get().designs, FittingData.starting().designs)
        and DeepEquals(FittingData.get().designOrder, FittingData.starting().designOrder)
end

---Runs `play` with other stats in the designs every game starts with, by id, as a later build may have them.
local function withStartingStats(changes, play)
    local designs, before = FittingData.starting().designs, {}
    for id, stats in pairs(changes) do
        before[id], designs[id].stats = designs[id].stats, DeepClone(designs[id].stats)
        for stat, value in pairs(stats) do designs[id].stats[stat] = value end
    end
    play()
    for id, stats in pairs(before) do designs[id].stats = stats end
end

function SaveCompatibilityTest:keepsDesignsToTheirGame(dir)
    local function designs() return FittingData.get().designs end
    -- A game that adds a design and changes one.
    fresh()
    self:check(hasStartingDesigns(), "a new game has the starting designs")
    local added, changed = DeepClone(designs()["shield-sm"]), DeepClone(designs()["reactor-sm"])
    added.id, added.maker, added.stats.maxShield = "test-shield", "Another Yard", 1234
    changed.revision, changed.stats.output = 2, 99
    self:check(ModuleDesigns.put(added) == nil and ModuleDesigns.put(changed) == nil, "a game's designs change")
    saveAs(dir, "designs")
    saveAs(dir, "no-designs", ModuleDesigns.SECTION)

    -- A new game after it, and saves loaded one after the other.
    fresh()
    self:check(hasStartingDesigns(), "a new game after it has the starting designs")
    local ctx = loadAs(dir, "designs")
    self:check(#ctx:reportLines() == 0 and designs()["test-shield"] ~= nil
        and designs()["test-shield"].stats.maxShield == 1234 and designs()["test-shield"].maker == "Another Yard"
        and designs()["reactor-sm"].stats.output == 99, "the game's own are back with its save")
    local order = FittingData.get().designOrder
    self:check(order[1] == FittingData.starting().designOrder[1] and order[#order] == "test-shield",
        "in the order they had")
    ctx = loadAs(dir, "no-designs")
    self:check(#ctx:reportLines() == 0 and hasStartingDesigns(), "a save without designs has the starting ones")

    -- The next build has other numbers in a design the game left alone, and in the one it changed.
    withStartingStats({ ["engine-sm"] = { thrust = 4321 }, ["reactor-sm"] = { output = 55 } }, function()
        ctx = loadAs(dir, "designs")
        self:check(#ctx:reportLines() == 0 and designs()["engine-sm"].stats.thrust == 4321,
            "a design the game left alone has the numbers of the build that loads it (%g)",
            designs()["engine-sm"].stats.thrust)
        self:check(designs()["reactor-sm"].stats.output == 99 and designs()["test-shield"] ~= nil,
            "those it changed or added keep their own")
    end)
    fresh()
    self:check(hasStartingDesigns(), "and nothing of that is left after it")
end

function SaveCompatibilityTest:replacesDesignsThatDontCheck(dir)
    fresh()
    local data = FittingData.get()
    -- As an older game's, whose reactors had no output, which lacked a design, and one no game starts with.
    data.designs["reactor-sm"].stats.output = nil
    data.designs["computer-sm"] = nil
    for i, id in ipairs(data.designOrder) do
        if id == "computer-sm" then table.remove(data.designOrder, i) break end
    end
    local gone = DeepClone(data.designs["shield-sm"])
    gone.id = "test-gone"
    ModuleDesigns.put(gone)
    data.designs["test-gone"].type = "warp-core"
    saveAs(dir, "odd-designs")
    local ctx = loadAs(dir, "odd-designs")
    local lines, starting = ctx:reportLines(), FittingData.starting()
    self:check(#lines == 1 and lines[1]:find("design reactor-sm: stats.output: missing", 1, true) ~= nil
        and lines[1]:find("design test-gone: type", 1, true) ~= nil, "designs that don't check are reported (%s)",
        table.concat(lines, "; "))
    self:check(data.designs["reactor-sm"].stats.output == starting.designs["reactor-sm"].stats.output
        and data.designOrder[1] == starting.designOrder[1], "the starting one of its id takes its place")
    self:check(data.designs["test-gone"] == nil, "one no game starts with is gone")
    self:check(hasStartingDesigns(), "a starting design the save's game lacked is in its place")
    fresh()
end

function SaveCompatibilityTest:claimsContractsAgain(dir)
    local EconomyAgents = require("Modules.Economy.Systems.EconomyAgentSystem")
    local Contract = require("Modules.Player.Components").Contract
    fresh()
    local ship = Entity.Create("Contractor")
    local station = Entity.Create("Patrolled")
    station:add(CoreComponents.Health(1))
    ship:add(Contract({ kind = "patrol", stationId = station.id, key = "patrol:" .. station.id }))
    SaveGame.save(dir .. "contract" .. SaveGame.EXTENSION, {})
    EconomyAgents:setExternalClaim("player", nil)
    fresh()
    SaveGame.restore(assert(SaveGame.read(dir .. "contract" .. SaveGame.EXTENSION)))
    local loaded = named("Patrolled")
    local claim = EconomyAgents.externalClaims and EconomyAgents.externalClaims.player
    self:check(loaded ~= nil and claim ~= nil and claim.key == "patrol:" .. loaded.id,
        "a loaded contract claims its slot again, by the station's new id (%s)", tostring(claim and claim.key))
    EconomyAgents:setExternalClaim("player", nil)
end

function SaveCompatibilityTest:keepsSeedsExact()
    for _, seed in ipairs({ 7, 100000000000000, 1234567890123456, 2 ^ 53 - 1 }) do
        local text = GameSave.seedText(seed)
        self:check(text:match("^%d+$") ~= nil and GameSave.parseSeed(text) == seed,
            "a number seed is written whole (%s)", text)
    end
    local big = GameSave.parseSeed("18446744073709551557")
    self:check(GameSave.seedText(big) == "18446744073709551557", "a 64-bit seed is written whole")
end

function SaveCompatibilityTest:followsContentNames()
    local ctx = SaveContext("load")
    SaveContent.alias("item", "Ores.OldIronOre", "RawMaterials.IronOre")
    local item = SaveTypes.resolve("item")
    self:check(item.load("Ores.OldIronOre", ctx) == Items.RawMaterials.IronOre.id, "a renamed item loads through its alias")
    self:check(item.load("Gone.Unobtainium", ctx) == nil and ctx.report.missingContent.item["Gone.Unobtainium"] == 1,
        "an item the game no longer has loads as nothing, reported")
    local map = SaveTypes.resolve({ itemMap = "number" }).load({ ["Ores.OldIronOre"] = 5, ["Gone.Unobtainium"] = 2 }, ctx)
    self:check(map[Items.RawMaterials.IronOre.id] == 5 and ctx.report.missingContent.item["Gone.Unobtainium"] == 2,
        "item-keyed tables follow aliases and drop what is gone")
end

function SaveCompatibilityTest:onInit()
    self.passed, self.failed = 0, 0
    SaveGame.loadSchemas()
    local dir = Config.paths.files .. "saves/test/compat/"
    self:refusesWhatItCantLoad(dir)
    self:skipsWhatItDoesntKnow(dir)
    self:followsContentNames()
    self:keepsSeedsExact()
    self:claimsContractsAgain(dir)
    self:keepsDesignsToTheirGame(dir)
    self:replacesDesignsThatDontCheck(dir)
    Log.Info("SaveCompatibilityTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return SaveCompatibilityTest
