-- Checks that entity handles compare by the entity they refer to: two handles of one entity
-- are equal wherever they come from, and handles of different entities are not; and that a live
-- entity has one handle, which every lookup gives, until it is destroyed. Logs each failed check
-- and ends with a failure exit code.
local Application     = require("States.Application")
local Registry        = require("Core.ECS.Registry")
local Entity          = require("Core.ECS.Entity")
local Spatial         = require("Modules.Spatial.Components")
local SpatialEntities = require("Modules.Spatial.Entities")

---@class CoreEntityHandleTest: Application
local EntityHandleTest = Subclass("CoreEntityHandleTest", Application)

function EntityHandleTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("CoreEntityHandleTest: %s failed", what)
    end
end

function EntityHandleTest:onInit()
    self.passed, self.failed = 0, 0

    local zone = SpatialEntities.Zone()
    local other = SpatialEntities.Zone()

    self:check(Entity(zone.id) == zone, "a new handle of an entity equals the entity")
    self:check(Registry:getEntityById(zone.id) == zone, "a handle from getEntityById equals the entity")
    self:check(rawequal(Registry:getEntityById(zone.id), zone), "getEntityById gives the entity's one handle")
    local viewed, iterated
    for entity in Registry:view(Spatial.Zone) do
        if entity.id == zone.id then viewed = entity end
    end
    for entity in Registry:iterEntities(Spatial.Zone) do
        if entity.id == zone.id then iterated = entity end
    end
    self:check(viewed ~= nil and rawequal(viewed, zone), "a view gives the entity's one handle")
    self:check(iterated ~= nil and rawequal(iterated, zone), "iterEntities gives the entity's one handle")
    self:check(zone ~= other, "handles of different entities differ")
    self:check(zone ~= nil, "a handle differs from nil")
    self:check(zone ~= { id = zone.id }, "a handle differs from a table that is not a handle")

    -- A destroyed entity's handle is let go: no lookup finds it, and its id has no handle kept.
    local otherId = other.id
    Registry:destroyEntity(other)
    self:check(Registry:getEntityById(otherId) == nil, "a destroyed entity is not found")
    self:check(Registry.handles[otherId] == nil, "a destroyed entity's handle is not kept")
    local seen = false
    for entity in Registry:iterEntities(Spatial.Zone) do
        if entity.id == otherId then seen = true end
    end
    self:check(not seen, "iterEntities passes over a destroyed entity")

    Log.Info("CoreEntityHandleTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return EntityHandleTest
