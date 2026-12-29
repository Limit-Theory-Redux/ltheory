local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local Rules = require("Config.Gen.Rulesets.Shared.BigSights")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local NameCulture = require("Shared.History.NameCulture")

-- Design: doc/script/big-sights.md

---Which big sight a star system has, where it is and what it is like, from the system's seed and its planets' orbits:
---plain numbers, nothing is made here.
---@class SightPlan
local SightPlan = {}

---@class SightSpec
---@field kind string "comet"
---@field seed integer
---@field name string
---@field x number Where its middle is
---@field y number
---@field z number
---@field radius number Its solid middle's (game units)
---@field driveOff number How far from it travel drives don't run (game units)
---@field comet CometSpec|nil

---@class CometSpec
---@field away number[] The way its tails go: away from the star
---@field side number[] The way the dust curves to
---@field length number Of its tails (game units)
---@field shape string `AsteroidProcMesh.ARCHETYPES`
---@field surface table<string, number>
---@field quantity integer
---@field dust number
---@field ion number
---@field coma number
---@field jets number

-- A sight's draws never move the ones of anything else made from the system's seed.
local SALT, STEP = 0x51647, 7919

---@param seed integer
---@param n integer Which stream of the seed's
---@return RNG
local function stream(seed, n) return RNG.Create(seed * 31 + SALT + n * STEP) end

---Where between the planets' orbits there is the most room: the middle of the widest gap (by the ratio of its two
---orbits) no farther out than `farthest`, outside the only orbit of a system with one, or `lone` without any.
---@param orbits number[] The orbits' radii
---@param farthest number
---@param lone number
---@return number radius
function SightPlan.gapOf(orbits, farthest, lone)
    local sorted = {}
    for i, r in ipairs(orbits) do sorted[i] = r end
    table.sort(sorted)
    if #sorted == 0 then return lone end
    if #sorted == 1 then return sorted[1] * (sorted[1] < farthest and 1.6 or 0.6) end
    local best, widest
    for i = 1, #sorted - 1 do
        local middle, ratio = math.sqrt(sorted[i] * sorted[i + 1]), sorted[i + 1] / math.max(sorted[i], 1e-9)
        if (middle <= farthest or not best) and (not widest or ratio > widest) then best, widest = middle, ratio end
    end
    return best
end

---@param seed integer The star system's
---@param star Position
---@param orbits number[]
---@return SightSpec
local function planComet(seed, star, orbits)
    local rules = Rules.comet
    local rng = stream(seed, 1)
    local function draw(name) return RuleEvaluator.evaluate(rng, rules[name], nil, "sights.comet." .. name) end
    local AU = ScaleConfig:auToGameUnits(1)
    local out = SightPlan.gapOf(orbits, draw("farthestAU") * AU, AU)
    local tilt = math.rad(draw("tiltDeg")) * (rng:getUniform() < 0.5 and -1 or 1)
    local round = rng:getUniform() * 2 * math.pi
    local away = Vec3f(math.cos(tilt) * math.cos(round), math.sin(tilt), math.cos(tilt) * math.sin(round))
    -- Across the tails: along the orbits' plane, turned up or down by the lean, to one side or the other.
    local across, up = Vec3f(-math.sin(round), 0, math.cos(round)), nil
    up = away:cross(across):normalize()
    local lean, turn = math.rad(draw("leanDeg")), rng:getUniform() < 0.5 and -1 or 1
    local c, s = math.cos(lean) * turn, math.sin(lean) * (up.y * tilt > 0 and 1 or -1)
    local side = Vec3f(across.x * c + up.x * s, across.y * c + up.y * s, across.z * c + up.z * s):normalize()
    local least = draw("tailAU")
    local metre = ScaleConfig:toGameUnits(1, "starSystem")
    local _, finder = NameCulture(stream(seed, 2)):personName(stream(seed, 3))
    return {
        kind = "comet", seed = seed, name = "Comet " .. finder,
        x = star.x + away.x * out, y = star.y + away.y * out, z = star.z + away.z * out,
        radius = draw("coreM") * metre, driveOff = draw("driveOffKm") * 1000 * metre,
        comet = {
            away = { away.x, away.y, away.z }, side = { side.x, side.y, side.z },
            length = math.max(least[1] * AU, math.min(least[2] * AU, draw("tailShare") * out)),
            shape = draw("shape"),
            surface = RuleEvaluator.evaluateAll(stream(seed, 4), rules.surface, "sights.comet.surface"),
            quantity = draw("quantity"),
            dust = draw("dust"), ion = draw("ion"), coma = draw("coma"), jets = draw("jets"),
        },
    }
end

---@type table<string, fun(seed: integer, star: Position, orbits: number[]): SightSpec>
local PLANS = { comet = planComet }

---The big sight of a star system, or nil: most have none.
---@param seed integer The star system's
---@param star Position
---@param orbits number[] Its planets' orbits' radii (game units)
---@return SightSpec|nil
function SightPlan.of(seed, star, orbits)
    local kind = RuleEvaluator.evaluate(stream(seed, 0), Rules.kind, nil, "sights.kind")
    local plan = PLANS[kind]
    return plan and plan(seed, star, orbits) or nil
end

return SightPlan
