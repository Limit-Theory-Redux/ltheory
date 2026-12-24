local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local RuleEvaluator     = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local Rules             = require("Config.Gen.Rulesets.Shared.IonStorms")

---An ion storm's shape and colours, drawn from its seed by `Config/Gen/Rulesets/Shared/IonStorms`:
---what its gas is baked from (gen/storm, by `StormVolumes`) and what its lightning follows. Lengths are
---in the storm's unit, UNIT of its radius; the storm's axis is its z.
---@class StormShape
---@field form string "arms" | "rope" | "eye"
---@field seed Vec3f where in the noise it lies
---@field radius number its body across its axis ...
---@field height number ... and along it
---@field wind number radians its arms trail per e-fold of distance from the axis (its sign: which way round)
---@field twist number radians it turns along the axis, per unit
---@field arms integer
---@field contrast number
---@field hollow number
---@field lean number
---@field lumps number
---@field fronts number
---@field haze number
---@field cords number
---@field edge number
---@field depth number extinction per unit of density and length
---@field turn number radians per second it turns round its axis
---@field palette table the ruleset's
---@field x Vec3f its axes in the world, before it has turned
---@field y Vec3f
---@field z Vec3f
---@field half Vec3f half the box that holds it
local StormShape = {}
StormShape.__index = StormShape

-- The storm's unit, as a share of its radius: its gas thins out past its zone's edge.
StormShape.UNIT = 0.85
-- Half the largest box: as far out as a storm has any gas.
local REACH = 1.35
-- Keeps the arms from winding up without end at the axis (gen/storm's and include/storm's STORM_CORE).
local CORE = 0.14

---@param seed integer
---@return StormShape
function StormShape.roll(seed)
    local rng, context = RNG.Create(seed + 0x53544F), GenerationContext()
    local function draw(rule, name, default)
        return RuleEvaluator.evaluateOr(rng, rule, context, "ionStorms." .. name, default)
    end
    local shape = setmetatable({}, StormShape)
    shape.form = draw(Rules.form, "form", "arms")
    local form = Rules.forms[shape.form]
    -- In a fixed order: each draw moves the generator on
    for _, name in ipairs({ "radius", "height", "wind", "twist", "arms", "contrast", "hollow", "lean" }) do
        shape[name] = draw(form[name], shape.form .. "." .. name, 0)
    end
    for _, name in ipairs({ "fronts", "haze", "cords", "edge", "depth", "turn" }) do
        shape[name] = draw(Rules[name], name, 0)
    end
    shape.palette = Rules.palettes[draw(Rules.colours, "colours", "charged")]
    if rng:getUniform() < 0.5 then shape.wind, shape.twist = -shape.wind, -shape.twist end
    -- It turns the way its arms trail
    shape.turn = math.rad(shape.turn) * (shape.wind > 0 and 1 or -1)
    shape.seed = Vec3f(rng:getUniform() * 40, rng:getUniform() * 40, rng:getUniform() * 40)
    -- Its axis any way
    local c, a = rng:getUniformRange(-1, 1), rng:getUniform() * 2 * math.pi
    local s = math.sqrt(1 - c * c)
    local z = Vec3f(s * math.cos(a), c, s * math.sin(a))
    local x = z:cross(math.abs(z.y) < 0.9 and Vec3f(0, 1, 0) or Vec3f(1, 0, 0)):normalize()
    shape.x, shape.y, shape.z = x, z:cross(x), z
    shape.lumps = draw(Rules.lumps, "lumps", 0)
    -- A disc is thickest at its axis (`thickness` in gen/storm); a rope is as thick all along
    if shape.form == "rope" then
        shape.half = Vec3f(0.95, 0.95, REACH)
    else
        shape.half = Vec3f(REACH, REACH, math.min(REACH, 2.2 * shape.height + 0.2))
    end
    return shape
end

---The storm's axes in the world once it has turned for `age` seconds.
---@param age number
---@return Vec3f x, Vec3f y, Vec3f z
function StormShape:axes(age)
    local a = self.turn * age % (2 * math.pi)
    local c, s = math.cos(a), math.sin(a)
    local x, y = self.x, self.y
    return Vec3f(x.x * c + y.x * s, x.y * c + y.y * s, x.z * c + y.z * s),
        Vec3f(y.x * c - x.x * s, y.y * c - x.y * s, y.z * c - x.z * s), self.z
end

---The way the gas is drawn out at (x, y, z) in the storm's unit, outward (unit length): along its arms,
---or along a rope's columns. Its currents and its lightning run that way.
---@param x number
---@param y number
---@param z number
---@return number x, number y, number z
function StormShape:along(x, y, z)
    local r = math.sqrt(x * x + y * y) + 1e-6
    local out, round = (r + CORE) / r, -self.wind
    local dx, dy = x * out - y * round, y * out + x * round
    local dz = self.form == "rope" and 0.9 or (z > 0 and 0.15 or -0.15)
    if self.form == "rope" then
        -- Up a column, which winds as the rope twists
        dx, dy = 0.3 * dx + self.twist * y, 0.3 * dy - self.twist * x
    end
    local l = math.sqrt(dx * dx + dy * dy + dz * dz)
    return dx / l, dy / l, dz / l
end

return StormShape
