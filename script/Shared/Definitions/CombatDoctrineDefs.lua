---How kinds of ship fight (doc/script/battle-ai.md): a behaviour tree over the maneuvers
---`CombatTacticsSystem` flies, and the measures of those maneuvers. The tree is read top to bottom: the
---first branch whose conditions hold picks the maneuver.
---
---The measures are in what a ship can do, so that one doctrine suits a fighter and a corvette (`FightFit` turns them
---into metres and seconds):
---- **speeds** as shares of the ship's own top speed;
---- **distances** in turning radii: that of its tightest turn at its doctrine's `speedShare`. All of them are from
---  hull to hull, so a run ends as far from a cruiser's side as from a fighter's;
---- **times** in half turns: the seconds it takes to come about.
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
---@field speedShare number How fast it fights: below its top speed it turns tighter, and has some left to catch up with
---@field passSpeedShare number|nil The fastest it flies through a maneuver's point (no limit when nil: fighters never
---brake for a point)
---@field runR number|nil How far out a run starts: extend until this far, attack from within it
---@field breakR number|nil Closer than this, the run is over: extend
---@field passR number|nil How far past the target an attack run aims
---@field lineUpCos number|nil The cosine of the largest angle off the nose an attack run starts at
---@field extendR number|nil How far ahead an extension flies
---@field tailR number|nil An enemy behind with its nose on the ship is on its tail within this
---@field farR number|nil Farther than this from its target it flies at its top speed
---@field boostR number|nil And farther than this from where it is going it boosts
---@field evadeR number|nil How far off the path a jink aims
---@field evadeT number|nil How long a jink lasts
---@field evadeCooldownT number|nil The least time between two jinks
---@field retreatHull number The share of its hull and armor together a ship breaks off at
---@field minManeuverT number How long a maneuver is kept at least, unless an evasion or a retreat comes
---@field releaseR number|nil How close a bomber runs in before it turns away (its weapons fire on the way)
---@field standoffR number|nil How far out a bomber egresses before its next run
---@field prefers table<string, boolean>|nil The size classes it picks targets among first
---@field bracketR number|nil How far to the side of its lead's line a wingman's bracketing run goes
---@field slotR number|nil How far beside and behind its lead a wingman holds
---@field holdReach number|nil The range a gunship keeps from its target, as a share of its guns' reach
---@field holdMin number|nil Closer than this share of that range, it backs off
---@field holdMax number|nil Farther than this many times that range, it closes

---@type table<string, CombatDoctrine>
local CombatDoctrines = {
    Dogfighter = {
        name = "Dogfighter",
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
        speedShare = 0.85,
        runR = 4,
        breakR = 0.7,
        passR = 2,
        lineUpCos = 0.8,
        extendR = 8,
        tailR = 6,
        farR = 6,
        boostR = 8,
        evadeR = 3.5,
        evadeT = 0.6,
        evadeCooldownT = 2,
        retreatHull = 0.35,
        minManeuverT = 0.6,
    },
    -- A dogfighter flying as a lead's wingman: it covers its lead (goes for an enemy on the lead's
    -- tail), brackets the lead's target from the other side while the lead makes its run (a pincer),
    -- and else holds a slot beside and behind its lead.
    Wingman = {
        name = "Wingman",
        tree = { "selector",
            { "sequence", { "when", "hullLow" }, { "do", "retreat" } },
            { "sequence", { "when", "leadThreatened" }, { "do", "attack" } },
            { "sequence", { "when", "leadAttacking" }, { "do", "bracket" } },
            { "do", "formUp" },
        },
        -- Faster than its lead, so that it gets back to its slot.
        speedShare = 0.95,
        runR = 4,
        breakR = 0.7,
        passR = 2,
        lineUpCos = 0.8,
        extendR = 8,
        tailR = 6,
        farR = 6,
        boostR = 8,
        evadeR = 3.5,
        evadeT = 0.6,
        evadeCooldownT = 2,
        retreatHull = 0.35,
        minManeuverT = 0.6,
        bracketR = 2,
        slotR = 1,
    },
    -- Bombers: runs on large targets. Straight in with the nose on the target, turn away inside release
    -- range, egress straight out to stand-off, come round for the next run; break away from a fighter on
    -- the tail, break off when the hull is low.
    Bomber = {
        name = "Bomber",
        tree = { "selector",
            { "sequence", { "when", "hullLow" }, { "do", "retreat" } },
            { "sequence", { "when", "onTail" }, { "do", "defend" } },
            { "sequence", { "when", "egressing" }, { "do", "egress" } },
            { "sequence", { "when", "inRelease" }, { "do", "egress" } },
            { "do", "bombRun" },
        },
        speedShare = 0.9,
        releaseR = 13,
        standoffR = 25,
        tailR = 6,
        farR = 32,
        boostR = 32,
        retreatHull = 0.38,
        minManeuverT = 0.5,
        prefers = { medium = true, large = true, capital = true },
    },
    -- Larger warships: never close like a fighter; keep their guns' range, circling so they stay a
    -- moving target, and back off when something gets in close.
    Gunship = {
        name = "Gunship",
        tree = { "selector",
            { "sequence", { "when", "hullLow" }, { "do", "retreat" } },
            { "sequence", { "when", "tooFar" }, { "do", "turnIn" } },
            { "sequence", { "when", "tooNear" }, { "do", "backOff" } },
            { "do", "holdRange" },
        },
        speedShare = 0.85,
        passSpeedShare = 0.6,
        holdReach = 0.3,
        holdMin = 0.55,
        holdMax = 1.75,
        retreatHull = 0.15,
        minManeuverT = 0.3,
    },
}

return CombatDoctrines
