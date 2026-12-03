-- How saves cross game versions, both ways:
--   * a save that needs what this game doesn't have (a required section it doesn't know, a
--     required component kind saved by a newer schema) is refused by `SaveGame.check` before
--     anything changes, with the reasons; `restore` refuses it too;
--   * a newer game's optional data (a section and a component kind this game doesn't know) is
--     skipped, kept, and written back by this game's next save, with its entity references moved to
--     the entities' new numbers, so the newer game finds it as it was, pointing at the same
--     entities;
--   * content renamed since a save loads through its alias, and content gone is reported.
-- "A newer game" here is this test declaring kinds, saving, and forgetting them again.
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Component = require("Core.ECS.Component")
local SaveGame = require("Core.Save.SaveGame")
local SaveSchema = require("Core.Save.SaveSchema")
local SaveTypes = require("Core.Save.SaveTypes")
local SaveContent = require("Core.Save.SaveContent")
local SaveContext = require("Core.Save.SaveContext")
local CoreComponents = require("Modules.Core.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Items = require("Shared.Registries.Items")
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
end

function SaveCompatibilityTest:keepsWhatItDoesntKnow(dir)
    -- The newer game: C, A, B in this order (indices 1, 2, 3); A's future component names B, and
    -- so does the future section.
    fresh()
    declareFuture()
    local c = Entity.Create("C")
    c:add(CoreComponents.Health(1))
    local a = Entity.Create("A")
    a:add(CoreComponents.Health(1))
    local b = Entity.Create("B")
    b:add(CoreComponents.Health(1))
    local f = Future()
    f.friend, f.note = b, "kept"
    a:add(f)
    future.friend = b
    SaveGame.save(dir .. "newer" .. SaveGame.EXTENSION, {})

    -- This game, which has neither: it loads the save, loses C, and saves (A and B are now 1 and 2).
    forget(Future, "SaveTestFutureKind", "test.future")
    future = {}
    fresh()
    local save = assert(SaveGame.read(dir .. "newer" .. SaveGame.EXTENSION))
    self:check(SaveGame.check(save) == nil, "optional data this game doesn't know doesn't refuse the save")
    local ctx = SaveGame.restore(save)
    local skipped = {}
    for _, s in ipairs(ctx.report.skipped) do skipped[s.kind] = true end
    self:check(skipped["test.future"] and skipped["ecs.c.SaveTestFutureKind"], "it is skipped and reported")
    Registry:destroyEntity(named("C"))
    SaveGame.save(dir .. "older" .. SaveGame.EXTENSION, {})
    local resaved = assert(SaveGame.read(dir .. "older" .. SaveGame.EXTENSION))
    self:check(resaved.sections["test.future"] ~= nil and resaved.sections["ecs.c.SaveTestFutureKind"] ~= nil
        and resaved.sections["save.remap"] ~= nil, "this game's save writes it back, with a remap")

    -- The newer game again, on the older game's save: its data points at the same entities.
    declareFuture()
    fresh()
    ctx = SaveGame.restore(assert(SaveGame.read(dir .. "older" .. SaveGame.EXTENSION)))
    local a2, b2 = named("A"), named("B")
    local f2 = a2 and a2:get(Future)
    self:check(f2 ~= nil and f2.note == "kept" and f2.friend ~= nil and b2 ~= nil and f2.friend == b2,
        "the kept component is back on A, still naming B")
    self:check(future.loadedFriend ~= nil and b2 ~= nil and future.loadedFriend == b2, "the kept section still names B")
    forget(Future, "SaveTestFutureKind", "test.future")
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
    self:keepsWhatItDoesntKnow(dir)
    self:followsContentNames()
    Log.Info("SaveCompatibilityTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return SaveCompatibilityTest
