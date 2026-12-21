-- The benchmark tour's way between places. A leg that starts somewhere else (one with an `entry`)
-- has the player's ship put at its start (`Trip.arrive`), or, in the showcase, a trip before it: the
-- autopilot flies the ship there, on the travel drive where there is room, through a point before
-- the leg's start, so that it arrives heading the leg's way (to a start that moves with a body, a
-- planet's, it flies straight there as it moves). A trip is a leg of its own in
-- the report: what a player feels on the travel drive (what streams in, ships waking, detail
-- changing) shows there. The autopilot's plans come from a worker thread, ready at a frame that
-- depends on the machine, so two runs can arrive a little apart.
local AutoPilotSystem = require("Modules.Constructs.Systems.AutoPilotSystem")
local Fly             = require("States.App.Tests.Perf.Tour.Fly")

local Trip = {}

-- The route's first point lies this far before the leg's start; this near the start counts as there.
local LEAD_M, ARRIVED_M = 5000, 3000

---Where a leg starts now: its `at`, or, for a start that moves with a body (`frame`, a planet along
---its orbit), its offset from that body as the trip there began.
---@param entry table
---@return Position
local function placeOf(entry)
    if not entry.offset then return entry.at end
    local f, o = Fly.posOf(entry.frame), entry.offset
    return Position(f.x + o.x, f.y + o.y, f.z + o.z)
end

---The trip to `leg`'s start: its `start` finds where that is (`leg.entry`) or why the leg can't run
---here (then neither runs), and the autopilot flies there.
---@param leg table A leg with `entry` and `place`
---@return table
function Trip.to(leg)
    return {
        name = "to-" .. leg.name, title = "To the " .. leg.place, limitS = 900, leadsTo = leg,
        start = function(game, s)
            local entry = leg.entry(game)
            if rawtype(entry) == "string" then return entry end
            game.tourEntry = entry
            local p = Fly.body(game.playerShip):getPos()
            s.report:note("%.0f km away", Fly.km(Fly.distance(p, entry.at)))
            if entry.frame then
                -- The autopilot flies to the start as it moves with its body.
                local f = Fly.posOf(entry.frame)
                entry.offset = { x = entry.at.x - f.x, y = entry.at.y - f.y, z = entry.at.z - f.z }
                AutoPilotSystem:engage(game.playerShip, entry.at, entry.frame)
                return
            end
            local lead = Fly.along(entry.at, entry.dir, -Fly.units(LEAD_M))
            AutoPilotSystem:engageRoute(game.playerShip, { lead, entry.at }, nil)
        end,
        frame = function(game, s)
            if AutoPilotSystem:isActive(game.playerShip) then return nil end
            local d = Fly.distance(Fly.body(game.playerShip):getPos(), placeOf(game.tourEntry))
            if d <= Fly.units(ARRIVED_M) then
                s.report:note("there after %.0f s", s.simS)
                return "done"
            end
            return "failed", string.format("the autopilot stopped %.1f km short", Fly.km(d))
        end,
        finish = function(game)
            if AutoPilotSystem:isActive(game.playerShip) then AutoPilotSystem:disengage(game.playerShip) end
        end,
    }
end

---Starts a leg at its start (`s.entry`): where its trip took the ship, or, when there was no trip
---or it didn't get there, the ship is put there (`Fly.place`). Either way the ship then points along
---the leg's heading, which its flight holds. Returns why the leg can't run here, or nil.
---@param game table
---@param s table The leg's state
---@param leg table
---@return string|nil
function Trip.arrive(game, s, leg)
    local tripped = game.tourEntry
    game.tourEntry = nil
    local entry = tripped or leg.entry(game)
    if rawtype(entry) == "string" then return entry end
    s.entry = entry
    local at = placeOf(entry)
    local d = Fly.distance(Fly.body(game.playerShip):getPos(), at)
    if d > Fly.units(ARRIVED_M) then
        Fly.place(game, at, entry.dir)
        if tripped then s.report:note("its trip ended %.0f km away: the ship was put at its start", Fly.km(d)) end
    else
        Fly.face(game, entry.dir)
    end
    if entry.note then s.report:note("%s", entry.note) end
end

return Trip
