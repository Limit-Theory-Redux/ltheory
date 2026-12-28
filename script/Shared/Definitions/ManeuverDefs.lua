---Tactical maneuvers a doctrine's tree can pick (doc/script/battle-ai.md): each is a few legs flown in
---turn by `CombatTacticsSystem` as a Seek order, at speed. A leg flies either to a point set where the
---ship is when the leg starts, `offset` in its own axes (right, up, forward; `DISTANCE_R` turning radii away),
---or at the target (`toTarget`), with the nose on the target when `faceTarget`. It lasts as many of the
---ship's half turns as `turns` says, so that a corvette comes as far round in it as a fighter does. A
---maneuver runs to its end once started (only a retreat cuts in). `mirror` lets a maneuver go to
---either side: a break turn left or right, picked at random each time.

---@class ManeuverLeg
---@field offset number[]|nil {right, up, forward}, a direction in the ship's axes at the leg's start
---@field toTarget boolean|nil The leg flies at the target instead
---@field turns number How long the leg lasts, in half turns (`FightFit.halfTurnS`)
---@field faceTarget boolean|nil

---@class ManeuverDefinition
---@field legs ManeuverLeg[]
---@field mirror boolean|nil

local Maneuvers = {}

---How far along its `offset` a leg's point is, in turning radii: past what any leg flies, so none ends at its point.
Maneuvers.DISTANCE_R = 7

---@type table<string, ManeuverDefinition>
Maneuvers.all = {
    -- Defensive, an enemy on the tail: a hard turn across its line of fire, then round to face it.
    breakTurn = {
        mirror = true,
        legs = {
            { offset = { 1, 0, 0.35 }, turns = 0.5 },
            { offset = { 0.6, 0, -1 }, turns = 0.75, faceTarget = true },
        },
    },
    -- Defensive: half roll and pull through downward, out the way it came, below the enemy.
    splitS = {
        legs = {
            { offset = { 0, -1, 0.5 }, turns = 0.45 },
            { offset = { 0, -0.5, -1 }, turns = 0.75, faceTarget = true },
        },
    },
    -- A reversal after a head-on pass: half loop upward, back toward the enemy above its path.
    immelmann = {
        legs = {
            { offset = { 0, 1, 0.5 }, turns = 0.45 },
            { offset = { 0, 0.5, -1 }, turns = 0.6 },
            { toTarget = true, turns = 0.4, faceTarget = true },
        },
    },
    -- Offensive, closing too fast on a target ahead: climb out of its plane to bleed the closure,
    -- then drop back in behind it.
    highYoYo = {
        legs = {
            { offset = { 0, 1, 0.8 }, turns = 0.3 },
            { toTarget = true, turns = 0.4, faceTarget = true },
        },
    },
}

return Maneuvers
