local Rules = require("Config.Gen.Rulesets.Shared.Skies")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

--- Draws what a star system's sky looks like from its rules (Config/Gen/Rulesets/Shared/Skies): where its
--- banks of gas lie, which stars light them and in which colours. Plain numbers; what they mean is
--- include/sky_nebula's.
local SkyShape = {}

---@alias SkyVec number[] x, y, z

---@class SkyBank
---@field at SkyVec
---@field radius number
---@field flat SkyVec the way it is flattened along
---@field flatness number 0..1

---@class SkyStar
---@field at SkyVec
---@field hollow number radius of the hollow it has cleared
---@field light SkyVec linear
---@field ionizing number

---@class SkyShape
---@field kind string
---@field colours string
---@field palette table the colours themselves
---@field banks SkyBank[]
---@field stars SkyStar[]
---@field seed SkyVec where in the noise it lies
---@field contrast number
---@field threads number
---@field dust number
---@field glow number
---@field clear number 0..1
---@field axis SkyVec of the band of far stars
---@field far number how bright that band is
---@field wide number how wide it is, 1 as usual
---@field lanes number how much dust lies in it
---@field scatter number
---@field strength number how bright its kind is
---@field floor number the light over the whole sky, its darkest parts too (luminance)
---@field brightness number|nil what every light of the shape is times in the sky's map (linear), once that is made

-- As include/sky_nebula's SKY_BANKS and SKY_STARS.
local MOST_BANKS, MOST_STARS = 4, 4

---@return SkyVec
local function direction(rng)
    local z, a = rng:getUniformRange(-1, 1), rng:getUniformRange(0, 2 * math.pi)
    local r = math.sqrt(1 - z * z)
    return { r * math.cos(a), z, r * math.sin(a) }
end

local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end

local function unit(v)
    local l = math.sqrt(dot(v, v))
    if l < 1e-6 then return { 0, 1, 0 } end
    return { v[1] / l, v[2] / l, v[3] / l }
end

local function cross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end

---a + b * s
local function along(a, b, s) return { a[1] + b[1] * s, a[2] + b[2] * s, a[3] + b[3] * s } end

---@param rng RNG
---@param form table one of the rules' `kinds`
---@return SkyBank[]
---@return SkyVec axis of the band of far stars
local function drawBanks(rng, form)
    local function draw(name) return RuleEvaluator.evaluate(rng, form[name], nil, "sky " .. name) end
    local banks, first, size = {}, direction(rng), draw("size")
    -- A band runs round `axis`, through the first bank
    local axis = unit(cross(first, direction(rng)))
    local side = cross(axis, first)
    local band = draw("band")
    local turn = rng:getUniformRange(0.8, 1.15) * (rng:getUniform() < 0.5 and -1 or 1)
    for i = 1, math.min(draw("banks"), MOST_BANKS) do
        local way, flat = first, nil
        if band then
            local a = (i - 1) * turn
            way = unit(along(along(along({ 0, 0, 0 }, first, math.cos(a)), side, math.sin(a)), direction(rng), 0.12))
            flat = unit(along(axis, direction(rng), 0.25))
        else
            -- The second lies about opposite the first, so that no half of the sky is empty
            if i > 1 then way = unit(along(direction(rng), first, i == 2 and -0.7 or 0)) end
            flat = unit(cross(way, direction(rng)))
        end
        banks[i] = {
            at = along({ 0, 0, 0 }, way, draw("away")),
            radius = size * (i > 1 and draw("lesser") or 1),
            flat = flat,
            flatness = draw("flat"),
        }
    end
    return banks, unit(along(axis, direction(rng), 0.15))
end

---@param rng RNG
---@param form table
---@param banks SkyBank[]
---@param light SkyVec
---@return SkyStar[]
local function drawStars(rng, form, banks, light)
    local function draw(name) return RuleEvaluator.evaluate(rng, form[name], nil, "sky " .. name) end
    local stars = {}
    for i = 1, math.min(draw("stars"), MOST_STARS) do
        -- The first bank has two before any other has one: a brighter and a fainter one side by side
        local bank = banks[({ 1, 1, 2, 3 })[i]] or banks[1]
        local lesser = i > 1 and rng:getUniformRange(0.4, 0.8) or 1
        local toward = unit(bank.at)
        local across = cross(toward, bank.flat)
        local aside = i == 1 and rng:getUniformRange(-0.35, 0.1) or rng:getUniformRange(0.25, 0.7)
        if form.stars.max == 1 then aside = 0.3 * aside end
        local at = along(bank.at, toward, -bank.radius * draw("near"))
        local shine = draw("shine") * lesser
        stars[i] = {
            at = along(at, across, bank.radius * aside),
            hollow = bank.radius * draw("hollow") * (0.5 + 0.5 * lesser),
            light = { light[1] * shine, light[2] * shine, light[3] * shine },
            ionizing = draw("ionizing") * lesser,
        }
    end
    return stars
end

---@param rng RNG
---@param kind string|nil this kind, instead of the one the rules draw
---@param colours string|nil this palette, instead of the one the rules draw
---@return SkyShape
function SkyShape.Create(rng, kind, colours)
    local drawnKind = RuleEvaluator.evaluate(rng, Rules.kind, nil, "sky kind")
    kind = kind or drawnKind
    local form = assert(Rules.kinds[kind], "no such kind of sky")
    local function draw(name) return RuleEvaluator.evaluate(rng, form[name], nil, "sky " .. name) end
    local drawnColours = draw("colours")
    colours = colours or drawnColours
    local palette = assert(Rules.palettes[colours], "no such palette of a sky")

    local shape = {
        kind = kind,
        colours = colours,
        palette = palette,
        seed = { rng:getUniformRange(0, 8), rng:getUniformRange(0, 8), rng:getUniformRange(0, 8) },
        contrast = draw("contrast"),
        threads = draw("threads"),
        dust = draw("dust"),
        glow = draw("glow"),
        clear = draw("clear"),
        far = draw("far"),
        wide = draw("wide"),
        lanes = draw("lanes"),
        scatter = draw("scatter"),
        strength = draw("strength"),
    }
    shape.banks, shape.axis = drawBanks(rng, form)
    shape.stars = drawStars(rng, form, shape.banks, palette.star)
    shape.floor = draw("floor")
    return shape
end

return SkyShape
