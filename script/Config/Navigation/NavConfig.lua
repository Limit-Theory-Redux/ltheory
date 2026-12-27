-- Values the navigation orders fly by. Authored in metres, converted to game units on use.
-- Design: doc/script/nav/navigation.md

local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---@class NavConfig
local NavConfig = {
    -- m: a ship has arrived at a point (a position target, a patrol point) within this distance of it.
    pointArrivalM = 100,
    -- deg: an order with a facing that ends at its goal ends once the nose is within this of the facing.
    -- Wider than `ArrivalFacing.ALIGN_DEG`, to which a stopped ship turns after its flight: this nose
    -- keeps to its facing during the flight, and trails a faced entity that moves.
    facingToleranceDeg = 5,
    -- In target radii, when neither the order nor the ship's profile says otherwise: the distance from
    -- a planet's, a moon's or an asteroid's centre at which a ship stops, and how far ahead of a
    -- station's nose its approach point is.
    approachRadii = { planet = 1.5, moon = 1.5, asteroid = 1.5, station = 1.5 },
    -- Where the autopilot stops at a star: `warnRadii` times the radius its heat warns within
    -- (`Config.game.starHeat`), and no nearer its centre than `radii` times its own.
    starStandOff = { warnRadii = 1.1, radii = 1.5 },
    -- Target radii from the centre: the circle of an orbit with no altitude about a target of none of
    -- those kinds.
    genericOrbitRadii = 1.5,
    -- m: the distance between the hulls at which a ship stops at a target of no kind (a ship), when
    -- nothing says otherwise.
    genericGapM = 1000,
    -- How much longer a planned path is than the straight line, for estimates, which plan nothing.
    -- Taken from the planned paths of sparse systems; a crowded system detours more.
    estimateDetourFactor = 1.02,
    -- m: a ship that has not come this much closer to its goal for `blockedWindowS` is stalled.
    blockedProgressM = 10,
    -- s
    blockedWindowS = 10,
    -- By rate class, in seconds: `avoidancePeriodS`, how often a ship's avoidance runs (0: at every
    -- step), and `replanPeriodS`, how often an order asks for a fresh plan while it flies one (an event
    -- may ask sooner). Each order's timer is offset by a share of its period, so the requests of many
    -- orders spread over frames.
    rateClasses = {
        [Enums.NavRateClass.High]   = { avoidancePeriodS = 0,    replanPeriodS = 0.5 },
        [Enums.NavRateClass.Normal] = { avoidancePeriodS = 0.02, replanPeriodS = 1 },
        [Enums.NavRateClass.Low]    = { avoidancePeriodS = 0.05, replanPeriodS = 2 },
    },
    -- s: how often a ship's rate class is judged again (a zone entry or exit judges it at once). Each
    -- ship's judging is offset by a share of it.
    rateJudgePeriodS = 1,
    -- m, and a count: a ship with at least `trafficShips` other ships within `trafficRadiusM` is in dense
    -- traffic, which gives it the High class.
    trafficRadiusM = 2000,
    trafficShips = 3,
    -- A goal that no plan rides on (a ship) has drifted when it has moved more than this share of the
    -- distance from the ship to it, from where the plan ends.
    goalDriftShare = 0.1,
    -- How the navigation world's ships avoid obstacles: `horizonS`, in seconds, ignores obstacles reached
    -- later than that; `clearanceRadii`, in ship radii, is the largest distance kept from an obstacle's
    -- surface; `aimFactor`, 1 or more, is the multiple of that clearance a new course passes at.
    avoidance = { horizonS = 10, clearanceRadii = 2, aimFactor = 1.05 },
    -- 0 to 1: a ship has arrived when it is within this share of the gap between the hulls at its
    -- stand-off distance from the stand-off point.
    arrivalShare = 0.5,
    -- The system's up, a unit vector in world axes: the normal of its reference plane. What is level is
    -- across it. It must not lie along x.
    systemUp = { x = 0, y = 1, z = 0 },
    -- Ship radii between the places of ships that fly to one entity (no less than the arrival radius): each
    -- stops at its own place beside the stand-off point (`ApproachPlaces`).
    approachSpread = 4,
    -- s: the travel drive is used only on a leg that a ship covers in at least this long at its top speed
    -- without the drive. It is also a follower's join range.
    driveMinLegTimeS = 60,
    -- More than 1: a tracking follower goes back to planning when its slot is farther than this many
    -- join ranges.
    followLeaveFactor = 2,
    -- s at the ship's top speed: `approachGateS`, the length of the straight leg on which a ship comes
    -- to a stop it must face a given way at, and `approachTurnS`, the largest radius of the corner onto
    -- that leg.
    approachGateS = 3.5,
    approachTurnS = 1,
    -- When a ship's flight limits aren't the ones its autopilot plans with any more (worn engines, a reactor that
    -- can't feed them, cargo), its flight starts over with the new ones: once they have stayed as they are for
    -- `settledS`, in seconds, or at once when one of them is higher by more than the share `gained`. Until then the
    -- ship flies on by the old ones. With less thrust than those it still stops in time, as braking is planned on a
    -- tenth of it; with much more it would fly slower than it can.
    changedLimits = { settledS = 5, gained = 0.25 },
    -- Share of the ship's top speed: the least speed of that corner. A leg that points straight back
    -- leaves no room for an arc, and a ship held to the zero speed of such a corner never arrives.
    approachMinSpeedShare = 0.25,
}

---How close to a point a ship counts as arrived.
---@return gameunit
function NavConfig.pointArrival()
    return ScaleConfig:toGameUnits(NavConfig.pointArrivalM, "starSystem")
end

---How much closer to its goal a ship must come to count as making progress.
---@return gameunit
function NavConfig.blockedProgress()
    return ScaleConfig:toGameUnits(NavConfig.blockedProgressM, "starSystem")
end

---How far from a ship the ships that make traffic dense are counted.
---@return gameunit
function NavConfig.trafficRadius()
    return ScaleConfig:toGameUnits(NavConfig.trafficRadiusM, "starSystem")
end

return NavConfig
