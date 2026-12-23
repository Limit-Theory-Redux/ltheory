local TravelDriveSystem = require("Modules.Constructs.Systems.TravelDriveSystem")

--- NPC pathing round what is in the way: planets, moons, the star (the
--- travel drive's bodies) and stations. The same way round as the player's
--- autopilot (AutoPilotSystem:detour), worked out in the engine (NpcFlight,
--- which also moves the ships): when the straight line to the goal passes
--- within an obstacle's clearance, fly instead at a point beside the first
--- such obstacle, on the side the line already passes, far enough out that
--- the course there clears it.
---@class (exact) NpcAvoidance
---@field gather fun(flight: NpcFlight, docks: StationDock[]|nil)
local Avoidance = {}

---@return { bodyMargin: number, stationMargin: number, minClearance: number }
local function cfg() return Config.game.npc.avoidance end

--- List what the system's ships path round now in `flight` (NpcFlight):
--- the travel drive's bodies and the stations, each with its clearance
--- radius and its own. Once a step.
---@param flight NpcFlight
---@param docks StationDock[]|nil the stations' docks
function Avoidance.gather(flight, docks)
    local c = cfg()
    flight:clearObstacles()
    for _, b in ipairs(TravelDriveSystem.bodies or {}) do
        local pos, radius = TravelDriveSystem.bodyPlace(b.entity)
        if pos and radius > 0 then
            flight:addObstacle(b.entity.id, pos.x, pos.y, pos.z, radius * (1 + c.bodyMargin) + c.minClearance, radius)
        end
    end
    for _, d in ipairs(docks or {}) do
        if d.entity and d.entity:isValid() and d.position and (d.radius or 0) > 0 then
            flight:addObstacle(d.entity.id, d.position.x, d.position.y, d.position.z,
                d.radius * (1 + c.stationMargin) + c.minClearance, d.radius)
        end
    end
end

return Avoidance
