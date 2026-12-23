-- Where the local dust clouds are (`NebulaCloudSystem`): starts a star system with several planets,
-- its orbits running, and checks every cloud:
-- - keeps clear of every planet and moon (none within `clearRadii` of its radius, counting the
--   cloud's bounding radius);
-- - sits on its planet's orbit where its kind belongs: at the L4 or L5 point, 60 degrees ahead of the
--   planet or behind it round the planet's parent, or as far behind it as the rules put a wake, at the
--   planet's distance from the parent (an asteroid collision's trail: inside its belt);
-- - is still there after the orbits have run a while.
-- Logs each cloud's planet, point, angle and room, and a summary.
--
--   LTHEORY_NEBULA_SCENARIO the scenario (default StandardSolarSystem; e.g. BinaryStarSystem)
--   LTHEORY_NEBULA_SEED   the scenario's seed (default 7)
--   LTHEORY_NEBULA_FRAMES frames the orbits run before the second check (default 600)
local Registry            = require('Core.ECS.Registry')
local PhysicsComponents   = require('Modules.Physics.Components')
local CoreComponents      = require('Modules.Core.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local NebulaCloudSystem   = require('Modules.CelestialObjects.Systems.NebulaCloudSystem')
local AsteroidFieldSystem = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local Scenarios           = require('Config.Scenarios')
local Game                = require('States.App.LTheoryRedux')

---@class NebulaPlacementTest: LimitTheoryRedux
local NebulaPlacementTest = Subclass("NebulaPlacementTest", Game)

local FRAMES = tonumber(os.getenv('LTHEORY_NEBULA_FRAMES')) or 600
-- How far a cloud may sit off its point: the angle round the parent (an eccentric orbit moves a
-- point off 60 degrees a little) and the distance from it, as a share of the planet's
local ANGLE_TOLERANCE = math.rad(8)
local DISTANCE_TOLERANCE = 0.1

local scenario = {}
for key, value in pairs(Scenarios.find(os.getenv('LTHEORY_NEBULA_SCENARIO') or "StandardSolarSystem")) do
    scenario[key] = value
end
scenario.name = "Nebula Placement Test"
scenario.orbits = true
NebulaPlacementTest.autostartScenario = scenario
NebulaPlacementTest.autostartSeed = tonumber(os.getenv('LTHEORY_NEBULA_SEED')) or 7

local function posOf(entity)
    return entity:get(PhysicsComponents.Transform):getPos()
end

local function parentOf(entity)
    local parentCmp = entity:get(CoreComponents.Parent)
    return parentCmp and parentCmp:getParent() or nil
end

---The angle between the planet and the cloud round the planet's parent, and the cloud's distance
---from the parent against the planet's (1: the same).
---@return number angle radians, number ratio
local function angleOf(planet, cloud)
    local parent = parentOf(planet)
    local c = parent and posOf(parent) or Position(0, 0, 0)
    local p, q = posOf(planet), posOf(cloud)
    local ax, ay, az = p.x - c.x, p.y - c.y, p.z - c.z
    local bx, by, bz = q.x - c.x, q.y - c.y, q.z - c.z
    local la = math.sqrt(ax * ax + ay * ay + az * az)
    local lb = math.sqrt(bx * bx + by * by + bz * bz)
    if la == 0 or lb == 0 then return 0, 0 end
    local cos = (ax * bx + ay * by + az * bz) / (la * lb)
    return math.acos(math.max(-1, math.min(1, cos))), lb / la
end

---Whether a collision's trail lies in a star's belt (no planet's ring): its middle within the belt's width of the belt's circle.
---@return boolean inside, boolean clear
function NebulaPlacementTest:inBelt(belt, cloud)
    local cmp = belt and belt:isValid() and belt:get(CelestialComponents.AsteroidBeltData)
    local parent = belt and parentOf(belt)
    if not cmp or (parent and parent:get(CelestialComponents.AsteroidRing)) then return false, false end
    local ox, oy, oz = AsteroidFieldSystem.originOf(belt)
    local p = posOf(cloud)
    local h, r = AsteroidFieldSystem.bandFrame(cmp, p.x - ox, p.y - oy, p.z - oz)
    return math.abs(h) < 0.05 * cmp:getWidth() and math.abs(r - cmp:getOrbitRadius()) < 0.5 * cmp:getWidth(), true
end

---Checks every cloud; `label` names the pass in the log. Returns the count of clouds and of faults.
function NebulaPlacementTest:check(label)
    local cfg = Config.gen.nebulaClouds
    local bodies = {}
    for _, kind in ipairs({ CelestialComponents.Planet, CelestialComponents.Moon }) do
        for body in Registry:view(kind) do bodies[#bodies + 1] = body end
    end
    local clouds, faults = 0, 0
    for _, record in pairs(NebulaCloudSystem.clouds) do
        local cloud = record.entity
        if cloud:isValid() then
            clouds = clouds + 1
            local planet = Registry:getEntityById(record.planetId)
            local reach = cloud:get(CelestialComponents.NebulaCloud):getBoundingRadius()
            local room = math.huge
            for _, body in ipairs(bodies) do
                local d = posOf(cloud):distance(posOf(body))
                room = math.min(room, (d - reach) / body:get(PhysicsComponents.Transform):getScale())
            end
            local angle, ratio = 0, 0
            if planet and planet:isValid() then angle, ratio = angleOf(planet, cloud) end
            local clear = room >= cfg.clearRadii * 0.9
            local atPoint
            if record.kind == "collision" then
                atPoint, clear = self:inBelt(planet, cloud)
            else
                atPoint = math.abs(angle - math.abs(record.angle)) < ANGLE_TOLERANCE
                    and math.abs(ratio - 1) < DISTANCE_TOLERANCE
            end
            if not (atPoint and clear) then faults = faults + 1 end
            Log.Info("NebulaPlacementTest: %s %s %d of %s: %.1f deg round its parent, distance x%.3f, "
                .. "room %.0f radii%s", label, record.kind, cloud.id, tostring(planet), math.deg(angle), ratio, room,
                (atPoint and clear) and "" or "  <-- FAULT")
        end
    end
    return clouds, faults
end

function NebulaPlacementTest:onPostSim(data)
    Game.onPostSim(self, data)
    if self.playerShip and not self.historyTimelapse then self.frames = (self.frames or 0) + 1 end
end

function NebulaPlacementTest:onInput(data)
    Game.onInput(self, data)
    if self.done or not self.frames then return end
    if self.frames >= 30 and not self.first then
        self.first = { self:check("start") }
    elseif self.frames >= 30 + FRAMES then
        self.done = true
        local clouds, faults = self:check("later")
        local ok = clouds > 0 and faults == 0 and self.first[2] == 0
        Log.Info("NebulaPlacementTest: %d clouds; %d faults at the start, %d later: %s", clouds, self.first[2],
            faults, ok and "passed" or "FAILED")
        self:quit(ok and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return NebulaPlacementTest
