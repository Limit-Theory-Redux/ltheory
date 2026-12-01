---Tactical maneuvers a doctrine's tree can pick (doc/script/battle-ai.md): each is a few legs flown in
---turn by `CombatTacticsSystem` as a Seek order, at speed. A leg flies either to a point set where the
---ship is when the leg starts, `offset` in its own axes (right, up, forward; scaled to `distM`), or at
---the target (`toTarget`); it lasts `s` seconds, with the nose on the target when `faceTarget`. A
---maneuver runs to its end once started (only a retreat cuts in). `mirror` lets a maneuver go to
---either side: a break turn left or right, picked at random each time.

---@class ManeuverLeg
---@field offset number[]|nil {right, up, forward}, a direction in the ship's axes at the leg's start
---@field distM number|nil How far along `offset` the leg's point is
---@field toTarget boolean|nil The leg flies at the target instead
---@field s number How long the leg lasts
---@field faceTarget boolean|nil

---@class ManeuverDefinition
---@field legs ManeuverLeg[]
---@field mirror boolean|nil

---@type table<string, ManeuverDefinition>
local Maneuvers = {
    -- Defensive, an enemy on the tail: a hard turn across its line of fire, then round to face it.
    breakTurn = {
        mirror = true,
        legs = {
            { offset = { 1, 0, 0.35 }, distM = 1400, s = 1.6 },
            { offset = { 0.6, 0, -1 }, distM = 1600, s = 1.6, faceTarget = true },
        },
    },
    -- Defensive: half roll and pull through downward, out the way it came, below the enemy.
    splitS = {
        legs = {
            { offset = { 0, -1, 0.5 }, distM = 1100, s = 1.3 },
            { offset = { 0, -0.5, -1 }, distM = 1600, s = 1.6, faceTarget = true },
        },
    },
    -- A reversal after a head-on pass: half loop upward, back toward the enemy above its path.
    immelmann = {
        legs = {
            { offset = { 0, 1, 0.5 }, distM = 1100, s = 1.3 },
            { offset = { 0, 0.5, -1 }, distM = 1600, s = 1.4 },
            { toTarget = true, s = 1.2, faceTarget = true },
        },
    },
    -- Offensive, closing too fast on a target ahead: climb out of its plane to bleed the closure,
    -- then drop back in behind it.
    highYoYo = {
        legs = {
            { offset = { 0, 1, 0.8 }, distM = 1000, s = 1.1 },
            { toTarget = true, s = 1.4, faceTarget = true },
        },
    },
}

return Maneuvers
