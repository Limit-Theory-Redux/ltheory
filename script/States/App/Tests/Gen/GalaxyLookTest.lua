-- Checks that a galaxy's picture from afar is made from the shape its systems lie by (`GalaxyLook`): for every
-- shape, flat and with height, `GalaxyGenerator.densityOf` finds the field again from a saved galaxy and the picture
-- has the shape's parts (arms, bar, ring, clusters), and a galaxy whose ruleset has changed since gets a picture
-- round its own clusters; and that the shaders get all of it. Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Gen/GalaxyLookTest
local Application = require("States.Application")
local Galaxy = require("Shared.Galaxy")
local GalaxyLook = require("Shared.Galaxy.GalaxyLook")
local GalaxyPicture = require("Modules.Map.Render.GalaxyPicture")
local MapCamera = require("Modules.Map.MapCamera")
local GalaxySettings = require("Config.Gen.Rulesets.Galaxy.GalaxySettings")
local Rulesets = require("Config.Gen.Rulesets")

---@class GenGalaxyLookTest: Application
local GalaxyLookTest = Subclass("GenGalaxyLookTest", Application)

local SEEDS = 3
-- What a picture of each shape has besides its disc and core.
local PARTS = { Spiral = { "arms" }, BarredSpiral = { "arms", "bar" }, Ring = { "ring" }, Clustered = { "clusters" },
    Irregular = { "clusters" }, Elliptical = {} }

function GalaxyLookTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("GenGalaxyLookTest: " .. what .. " FAILED", ...)
    end
end

---Whether a galaxy's picture is made and looked at, and its shaders get what it is made of, its clusters one by one.
local function handedOver(graph)
    local picture = GalaxyPicture(graph)
    for _ = 1, 90 do picture:advance(1 / 60) end
    local look, params = picture.look, picture.params
    if not look or not picture.made then return false end
    local camera = MapCamera()
    camera:set(0, 0, 0, graph.radius * 3)
    camera:update(1 / 60, 640, 360)
    picture:march(camera, 640, 360, 0, 1)
    local centres = look.clusters and look.clusters.centres or {}
    if params.gClusters.z ~= math.min(#centres, 16) then return false end
    for i = 1, params.gClusters.z do
        for k = 1, 4 do
            if math.abs(params.gCentre[(i - 1) * 4 + k - 1] - centres[i][k]) > 1e-5 then return false end
        end
    end
    return true
end

---A galaxy of a shape as a save gives it back.
local function saved(shape, dims, seed)
    local ruleset = GalaxySettings.apply(Rulesets.Galaxies.StandardGalaxy, { size = "Normal", dimensions = dims })
    ruleset.galaxy.shape = { type = Enums.Gen.Rule.Fixed, value = shape }
    return Galaxy.Graph.fromData(Galaxy.Generator.generate(ruleset, seed):toData())
end

function GalaxyLookTest:onInit()
    self.passed, self.failed = 0, 0
    for _, shape in pairs(Enums.Gen.GalaxyShapes) do
        for dims = 2, 3 do
            for seed = 1, SEEDS do
                local name = string.format("%s, %dD, seed %d", shape, dims, seed)
                local graph = saved(shape, dims, seed)
                self:check(Galaxy.Generator.densityOf(graph) ~= nil, "%s: its field found again", name)
                local look = GalaxyLook.of(graph)
                self:check(look ~= nil and look.noise ~= nil, "%s: its picture is made from it", name)
                for _, part in ipairs(PARTS[shape] or {}) do
                    self:check(look and look[part] ~= nil, "%s: with its %s", name, part)
                end
                if seed == 1 then self:check(handedOver(graph), "%s: its picture is made", name) end
            end
        end
    end
    -- As if the shapes' rules had changed since it was made.
    local graph = saved(Enums.Gen.GalaxyShapes.Spiral, 3, 1)
    graph.shape = Enums.Gen.GalaxyShapes.Ring
    self:check(Galaxy.Generator.densityOf(graph) == nil, "another shape is not taken for its field")
    local look = GalaxyLook.of(graph)
    self:check(look and look.clusters and #look.clusters.centres > 0 and not look.ring,
        "its picture is then round its own clusters")
    self:check(handedOver(graph), "and is made")
    Log.Info("GenGalaxyLookTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return GalaxyLookTest
