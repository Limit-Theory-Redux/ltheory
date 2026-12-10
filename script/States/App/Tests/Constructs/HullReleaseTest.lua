-- Checks that a generated hull mesh is shared while something of its design lives, and freed
-- once nothing does. Logs each failed check and ends with a failure exit code.

local Application      = require("States.Application")
local Registry         = require("Core.ECS.Registry")
local Rendering        = require("Modules.Rendering.Components")
local ShipGenerator    = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local StationGenerator = require("Modules.Constructs.Managers.Generators.StationGenerator")

---@class ConstructsHullReleaseTest: Application
local HullReleaseTest = Subclass("ConstructsHullReleaseTest", Application)

local SEED = 12345
-- Full collections: a finalizer of one pass can release what the next one collects.
local COLLECT_PASSES = 3

function HullReleaseTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("ConstructsHullReleaseTest: %s failed", what)
    end
end

local function collect()
    for _ = 1, COLLECT_PASSES do collectgarbage("collect") end
end

local function destroy(entity)
    Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

function HullReleaseTest:checkRelease(name, make)
    -- Holds the mesh only while something else does.
    local watch = setmetatable({}, { __mode = "v" })
    -- The entities stay in this function's table, so that no local keeps one alive.
    local entities = { make(), make() }
    watch.mesh = entities[1]:get(Rendering.Render):getMeshes()[1].mesh
    self:check(rawequal(entities[2]:get(Rendering.Render):getMeshes()[1].mesh, watch.mesh),
        name .. " of one design share a hull mesh")

    destroy(table.remove(entities))
    collect()
    self:check(watch.mesh ~= nil, name .. " keep their hull mesh while one of them lives")

    destroy(table.remove(entities))
    collect()
    self:check(watch.mesh == nil, name .. " free their hull mesh with the last of them")
end

function HullReleaseTest:onInit()
    self.passed, self.failed = 0, 0

    -- A position gives each a rigid body, which refers to the mesh too.
    self:checkRelease("ships", function()
        return ShipGenerator:createFighter(SEED, { position = Position(0, 0, 0) })
    end)
    self:checkRelease("stations", function()
        return StationGenerator:createStation(SEED, { position = Position(0, 0, 0) })
    end)

    Log.Info("ConstructsHullReleaseTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return HullReleaseTest
