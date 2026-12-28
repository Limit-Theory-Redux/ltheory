---How kinds of ship fight (doc/script/battle-ai.md): a behaviour tree over the maneuvers
---`CombatTacticsSystem` flies, and the parameters of those maneuvers, in metres and seconds. The
---tree is read top to bottom: the first branch whose conditions hold picks the maneuver.
---
---Tactical maneuvers (`ManeuverDefs`: break turn and Split-S as `defend`, Immelmann, high yo-yo) are
---flown leg by leg to their end. Maneuvers: `attack` flies through a point past the target with the nose on it; `extend` flies out
---ahead, away from the target, to come back for another run; `turnIn` comes round toward the target;
---`evade` jinks off the current path for a moment; `retreat` flies away from the fight; `holdRange`
---circles the target at the doctrine's range, nose or side to it, whichever has more guns on it;
---`backOff` opens to that range, guns on it;
---`bombRun` flies straight at the target, nose on it; `egress` flies straight out away from it;
---`bracket` runs at the lead's target from the side opposite the lead; `formUp` holds a wingman's slot.

---@class CombatDoctrine
---@field name string
---@field tree table A `BehaviourTree` definition
---@field runDistanceM number How far out a run starts: extend until this far, attack from within it
---@field breakDistanceM number Closer than this, the run is over: extend
---@field passM number How far past the target an attack run aims
---@field lineUpCos number The cosine of the largest angle off the nose an attack run starts at
---@field extendM number How far ahead an extension flies
---@field evadeM number How far off the path a jink goes
---@field evadeS number How long a jink lasts
---@field evadeCooldownS number The least time between two jinks
---@field retreatHull number The share of its hull and armor together a ship breaks off at
---@field minManeuverS number How long a maneuver is kept at least, unless an evasion or a retreat comes
---@field combatSpeedMS number|nil The fastest it flies while it fights, in metres a second (its flight
---profile's top speed is for travel; a hundred-metre fighter crossing thirty hull lengths a second
---reads as a streak, not a dogfight). Bigger ships fight slower.
---@field passSpeedMS number|nil The fastest it flies through a maneuver's point, in metres a second
---(no limit when nil: fighters never brake for a point)
---@field releaseM number|nil How close a bomber runs in before it turns away (its weapons fire on the way)
---@field standoffM number|nil How far out a bomber egresses before its next run
---@field prefers table<string, boolean>|nil The size classes it picks targets among first
---@field bracketM number|nil How far to the side of its lead's line a wingman's bracketing run goes
---@field slotM number|nil How far beside and behind its lead a wingman holds
---@field holdM number|nil The range a gunship keeps from its target
---@field holdMinM number|nil Closer than this, it backs off
---@field holdMaxM number|nil Farther than this, it closes

---@type table<string, CombatDoctrine>
local CombatDoctrines = {
    Dogfighter = {
        name = "Dogfighter",
        combatSpeedMS = 1100,
        tree = { "selector",
            { "sequence", { "when", "hullLow" }, { "do", "retreat" } },
            { "sequence", { "when", "onTail" }, { "do", "defend" } },
            { "sequence", { "when", "hitLately" }, { "do", "evade" } },
            { "sequence", { "when", "overshot" }, { "when", "headOn" }, { "do", "immelmann" } },
            { "sequence", { "when", "overshot" }, { "do", "extend" } },
            { "sequence", { "when", "linedUp" }, { "when", "closingFast" }, { "do", "highYoYo" } },
            { "sequence", { "when", "linedUp" }, { "do", "attack" } },
            { "do", "turnIn" },
        },
        runDistanceM = 2500,
        breakDistanceM = 350,
        passM = 800,
        lineUpCos = 0.8,
        extendM = 3000,
        evadeM = 1400,
        evadeS = 2,
        evadeCooldownS = 9,
        retreatHull = 0.35,
        minManeuverS = 3.5,
    },
    -- A dogfighter flying as a lead's wingman: it covers its lead (goes for an enemy on the lead's
    -- tail), brackets the lead's target from the other side while the lead makes its run (a pincer),
    -- and else holds a slot beside and behind its lead.
    Wingman = {
        name = "Wingman",
        combatSpeedMS = 1150,
        tree = { "selector",
            { "sequence", { "when", "hullLow" }, { "do", "retreat" } },
            { "sequence", { "when", "leadThreatened" }, { "do", "attack" } },
            { "sequence", { "when", "leadAttacking" }, { "do", "bracket" } },
            { "do", "formUp" },
        },
        runDistanceM = 2500,
        breakDistanceM = 350,
        passM = 800,
        lineUpCos = 0.8,
        extendM = 3000,
        evadeM = 1400,
        evadeS = 2,
        evadeCooldownS = 9,
        retreatHull = 0.35,
        minManeuverS = 3.5,
        bracketM = 1200,
        slotM = 600,
    },
    -- Bombers: runs on large targets from outside their guns' reach. Straight in with the nose on
    -- the target, turn away inside release range, egress straight out to stand-off, come round for
    -- the next run; jink off a fighter on the tail, break off when the hull is low.
    Bomber = {
        name = "Bomber",
        combatSpeedMS = 800,
        tree = { "selector",
            { "sequence", { "when", "hullLow" }, { "do", "retreat" } },
            { "sequence", { "when", "onTail" }, { "do", "defend" } },
            { "sequence", { "when", "egressing" }, { "do", "egress" } },
            { "sequence", { "when", "inRelease" }, { "do", "egress" } },
            { "do", "bombRun" },
        },
        releaseM = 7000,
        standoffM = 16000,
        runDistanceM = 3000,
        extendM = 6000,
        evadeM = 800,
        evadeS = 1.5,
        evadeCooldownS = 6,
        retreatHull = 0.38,
        minManeuverS = 2,
        prefers = { medium = true, large = true, capital = true },
    },
    -- Larger warships: never close like a fighter; keep their guns' range, circling so they stay a
    -- moving target, and back off when something gets in close.
    Gunship = {
        name = "Gunship",
        combatSpeedMS = 380,
        tree = { "selector",
            { "sequence", { "when", "hullLow" }, { "do", "retreat" } },
            { "sequence", { "when", "tooFar" }, { "do", "turnIn" } },
            { "sequence", { "when", "tooNear" }, { "do", "backOff" } },
            { "do", "holdRange" },
        },
        passSpeedMS = 120,
        holdM = 9000,
        holdMinM = 5000,
        holdMaxM = 16000,
        extendM = 4000,
        evadeCooldownS = math.huge,
        retreatHull = 0.15,
        minManeuverS = 4,
    },
}

return CombatDoctrines
