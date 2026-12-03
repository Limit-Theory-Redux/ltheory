-- Loads a save made by an older build (the fixture res/test/save/migration-v1.ltrsave) and checks
-- how its data meets today's schemas:
--   * a component two schema versions behind is migrated step by step (a renamed field, a
--     retyped field), a field added since takes its default, a field removed since is dropped
--     and reported;
--   * a section one version behind is migrated, reading another section on the way;
--   * a renamed component kind loads under its new name;
--   * a component kind and a section this build does not have are skipped and reported;
--   * a kind saved by a newer schema version, and one with a gap in its migrations, are skipped
--     and reported, and nothing crashes.
--
-- LTHEORY_SAVE_WRITE_FIXTURE=1 writes the fixture instead, with the old schemas (the fixture is
-- committed: write it again only when the old schemas below change).
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Component = require("Core.ECS.Component")
local SaveGame = require("Core.Save.SaveGame")
local SaveSchema = require("Core.Save.SaveSchema")
local SaveMigrations = require("Core.Save.SaveMigrations")

---@class SaveMigrationTest: Application
local SaveMigrationTest = Subclass("SaveMigrationTest", Application)

local FIXTURE = "./res/test/save/migration-v1" .. SaveGame.EXTENSION
local writing = os.getenv("LTHEORY_SAVE_WRITE_FIXTURE") == "1"

local ShipLog = Subclass("SaveTestShipLogComponent", Component, function(self)
    self:setComponentName("SaveTestShipLog")
    self.fuel = 100
end)
local Renamed = Subclass("SaveTestRenamedComponent", Component, function(self)
    self:setComponentName("SaveTestRenamed")
end)
local Future = Subclass("SaveTestFutureComponent", Component, function(self)
    self:setComponentName("SaveTestFuture")
end)
local Gap = Subclass("SaveTestGapComponent", Component, function(self)
    self:setComponentName("SaveTestGap")
end)
local Removed = Subclass("SaveTestRemovedComponent", Component, function(self)
    self:setComponentName("SaveTestRemoved")
end)

local settings = {}

if writing then
    -- The schemas as the older build had them.
    SaveSchema.component(ShipLog, { id = "SaveTestShipLog", version = 1,
        fields = { pilot = "string", distance = "string", notes = "any" } })
    SaveSchema.component(Renamed, { id = "SaveTestOldName", version = 1, fields = { value = "number" } })
    SaveSchema.component(Future, { id = "SaveTestFuture", version = 9, fields = { value = "number" } })
    SaveSchema.component(Gap, { id = "SaveTestGap", version = 1, fields = { value = "number" } })
    SaveSchema.component(Removed, { id = "SaveTestRemoved", version = 1, fields = { value = "number" } })
    SaveGame.section { id = "test.settings", version = 1, save = function() return settings end, load = function() end }
    SaveGame.section { id = "test.obsolete", version = 1, save = function() return { x = 1 } end, load = function() end }
    SaveGame.section { id = "test.units", version = 1, save = function() return { scale = 1000 } end, load = function() end }
else
    -- Today's schemas.
    -- v1 -> v2: `pilot` was renamed `captain`; `notes` was removed (no migration: it is dropped).
    -- v2 -> v3: `distance` was a string of kilometres, is a number of metres; `fuel` is new.
    SaveSchema.component(ShipLog, { id = "SaveTestShipLog", version = 3,
        fields = { captain = "string", distance = "number", fuel = { type = "number", default = 50 } } })
    SaveMigrations.register("SaveTestShipLog", 1, function(rec)
        rec.captain, rec.pilot = rec.pilot, nil
        return rec
    end)
    SaveMigrations.register("SaveTestShipLog", 2, function(rec)
        rec.distance = (tonumber(rec.distance) or 0) * 1000
        return rec
    end)
    SaveSchema.component(Renamed, { id = "SaveTestNewName", version = 1, fields = { value = "number" } })
    SaveMigrations.rename("SaveTestOldName", "SaveTestNewName")
    SaveSchema.component(Future, { id = "SaveTestFuture", version = 2, fields = { value = "number" } })
    SaveSchema.component(Gap, { id = "SaveTestGap", version = 3, fields = { value = "number" } })
    SaveMigrations.register("SaveTestGap", 2, function(rec) return rec end)
    -- v1 -> v2: `speed` became `speedMS`, in the units another section gives.
    SaveGame.section { id = "test.settings", version = 2, save = function() return settings end,
        load = function(data) settings = data end }
    SaveMigrations.register("test.settings", 1, function(data, ctx)
        local units = ctx:section("test.units") or { scale = 1 }
        data.speedMS, data.speed = data.speed * units.scale, nil
        return data
    end)
    SaveGame.section { id = "test.units", version = 1, save = function() return nil end, load = function() end }
end

function SaveMigrationTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("SaveMigrationTest: FAILED: " .. what, ...)
    end
end

function SaveMigrationTest:writeFixture()
    local ship = Entity.Create("Logged ship")
    local log = ShipLog()
    log.pilot, log.distance, log.notes = "Ada Vance", "12.5", { "left port", "met pirates" }
    ship:add(log)
    local r = Renamed()
    r.value = 7
    ship:add(r)
    local f = Future()
    f.value = 1
    ship:add(f)
    local g = Gap()
    g.value = 2
    ship:add(g)
    local x = Removed()
    x.value = 3
    ship:add(x)
    settings = { speed = 0.25, label = "fast" }
    local stats = SaveGame.save(FIXTURE, { seed = 42, info = { name = "migration fixture (schema v1)" } })
    Log.Info("SaveMigrationTest: wrote %s (%d bytes)", FIXTURE, stats.fileBytes)
end

function SaveMigrationTest:onInit()
    self.passed, self.failed = 0, 0
    if writing then
        self:writeFixture()
        return self:quit(Core.ExitCode.Success)
    end

    local save, err = SaveGame.read(FIXTURE)
    self:check(save ~= nil, "the fixture reads: %s", tostring(err))
    if not save then return self:finish() end
    local ctx = SaveGame.restore(save)

    local ship
    for entity in Registry:view(ShipLog) do ship = entity end
    local log = ship and ship:get(ShipLog)
    self:check(log ~= nil, "the migrated component is loaded")
    if log then
        self:check(log.captain == "Ada Vance" and log.pilot == nil, "v1 -> v2 renamed pilot to captain")
        self:check(log.distance == 12500, "v2 -> v3 retyped distance (%s)", tostring(log.distance))
        self:check(log.fuel == 50, "a field added since takes its default (%s)", tostring(log.fuel))
        self:check(log.notes == nil, "a field removed since is not set")
    end
    local dropped = ctx.report.droppedFields.SaveTestShipLog
    self:check(dropped ~= nil and dropped.notes == 1, "the removed field is reported as dropped")
    local migrated = ctx.report.migrated.SaveTestShipLog
    self:check(migrated ~= nil and migrated.from == 1 and migrated.to == 3, "the component migration is reported")

    self:check(ship and ship:get(Renamed) ~= nil and ship:get(Renamed).value == 7, "a renamed kind loads under its new name")
    self:check(settings.speedMS == 250 and settings.speed == nil and settings.label == "fast",
        "the section is migrated with another section's data")

    local skipped = {}
    for _, s in ipairs(ctx.report.skipped) do skipped[s.kind] = s.why end
    self:check(skipped["ecs.c.SaveTestRemoved"] ~= nil, "a component kind this build lacks is skipped and reported")
    self:check(skipped["test.obsolete"] ~= nil, "a section this build lacks is skipped and reported")
    self:check(skipped["ecs.c.SaveTestFuture"] ~= nil and skipped["ecs.c.SaveTestFuture"]:find("newer") ~= nil,
        "a kind from a newer schema version is skipped and reported")
    self:check(ship and ship:get(Future) == nil, "nothing of the newer kind is loaded")
    self:check(skipped["ecs.c.SaveTestGap"] ~= nil and skipped["ecs.c.SaveTestGap"]:find("no migration from version 1") ~= nil,
        "a kind with a gap in its migrations is skipped and reported")
    for _, line in ipairs(ctx:reportLines()) do Log.Info("SaveMigrationTest: report: %s", line) end
    self:finish()
end

function SaveMigrationTest:finish()
    Log.Info("SaveMigrationTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return SaveMigrationTest
