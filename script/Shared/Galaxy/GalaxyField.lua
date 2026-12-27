-- A scalar field over the galaxy, built from terms: shape primitives that add up (a disc, a core, spiral
-- arms, a bar, a ring, a mixture of Gaussian clusters, a ramp along the radius, the galaxy's density
-- itself) and noise that adds or scales. The galaxy's density is one; resources, habitability and
-- danger are others. Positions are in galaxy units: the galaxy's radius is 1 (z is height, 0 in 2D).
--
-- A term is a table with a `kind` and its parameters; a parameter may be a rule (a table with a
-- numeric `type`, `Enums.Gen.Rule`), evaluated once when the field is built:
--
--   { kind = "Disc",     weight, scale (exponential scale length), height (3D half-thickness) }
--   { kind = "Core",     weight, radius (Gaussian sigma), height (its sigma in height; round if unset) }
--   { kind = "Arms",     weight, count, twist (radians over the radius), width (0..0.5 of the gap
--                        between arms), scale, height, offset (radians) }
--   { kind = "Bar",      weight, length, width, angle (radians), height }
--   { kind = "Ring",     weight, radius, width, height }
--   { kind = "Clusters", weight, count, sigma, spread (how far from the centre they sit) }
--   { kind = "Radial",   weight, inner (value at the centre), outer (value at the rim) }
--   { kind = "Density",  weight, power } -- the galaxy's density (0..1) at the point
--   { kind = "Noise",    weight, frequency, octaves, op = "add" | "mul" } -- "mul" scales the sum by
--                        (1 + weight * noise), "add" adds weight * noise
--   { kind = "Constant", weight }
--
-- Terms that are not noise and lie on the plane (Disc, Arms, Bar, Ring) fall off with height in 3D
-- (over `height`, by default a share of the galaxy's thickness); Core and Clusters are round, and
-- clusters sit up to `height` off the plane. The terms are evaluated by the engine (`DensityField`).

local sqrt, floor, cos, sin, pi = math.sqrt, math.floor, math.cos, math.sin, math.pi

---Evaluates a parameter: a rule (a table with a numeric `type`) through the rule evaluator, a plain
---value as it is.
---@param rng RNG
---@param value any
---@param context GenerationContext|nil
---@return any
local function resolve(rng, value, context)
    if type(value) == "table" and type(value.type) == "number" then
        local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
        return RuleEvaluator.evaluate(rng, value, context)
    end
    return value
end

---@class GalaxyFieldTerm
---@field kind string
---@field weight number

---@class GalaxyField
---@field terms GalaxyFieldTerm[] Its shape terms with their values as drawn: the arms' `offset`, the clusters'
--- `centres` ({ x, y, z, weight } each) among them
---@field noises table[] Its noise terms, each as `DensityField:addNoise` takes them
---@field dims integer
local GalaxyField = Class("GalaxyField", function(self, def, rng, options)
    options = options or {}
    self.dims = options.dims == 3 and 3 or 2
    -- Planar terms without a height of their own fall off over half the galaxy's thickness.
    local planeHeight = (options.thickness or 0.12) * 0.5
    self.terms, self.noises = {}, {}
    local native = DensityField.Create(self.dims)
    self.native = native
    for _, src in ipairs(def or {}) do
        -- Parameters in name order: rules among them draw from `rng`, and table order differs
        -- between runs.
        local keys = {}
        for k in pairs(src) do keys[#keys + 1] = k end
        table.sort(keys)
        local term = {}
        for _, k in ipairs(keys) do term[k] = resolve(rng, src[k], options.context) end
        local w = term.weight or 1
        term.weight = w
        local kind = term.kind
        if kind == "Noise" then
            -- Offset, so that fields built from one seed don't share their noise.
            local noise = { w, term.frequency or 3, term.octaves or 3, term.op ~= "add", rng:get31(),
                rng:getUniformRange(-100, 100), rng:getUniformRange(-100, 100), rng:getUniformRange(-100, 100) }
            native:addNoise(unpack(noise))
            self.noises[#self.noises + 1] = noise
        elseif kind == "Disc" then
            native:addTerm(DensityTermKind.Disc, w, term.scale or 0.45, term.height or planeHeight, 0, 0, 0, 0)
        elseif kind == "Core" then
            native:addTerm(DensityTermKind.Core, w, term.radius or 0.15, term.height or 0, 0, 0, 0, 0)
        elseif kind == "Arms" then
            term.offset = term.offset or rng:getUniform() * 2 * pi
            native:addTerm(DensityTermKind.Arms, w, floor(term.count or 2), term.twist or 5, term.width or 0.15,
                term.scale or 0.5, term.height or planeHeight, term.offset)
        elseif kind == "Bar" then
            native:addTerm(DensityTermKind.Bar, w, term.length or 0.35, term.width or 0.07, term.angle or 0,
                term.height or planeHeight, 0, 0)
        elseif kind == "Ring" then
            native:addTerm(DensityTermKind.Ring, w, term.radius or 0.6, term.width or 0.08, term.height or planeHeight,
                0, 0, 0)
        elseif kind == "Clusters" then
            native:addTerm(DensityTermKind.Clusters, w, term.sigma or 0.08, 0, 0, 0, 0, 0)
            local spread, height = term.spread or 0.8, term.height or (options.thickness or 0.15)
            term.centres = {}
            for _ = 1, floor(term.count or 6) do
                local a = rng:getUniform() * 2 * pi
                local r = sqrt(rng:getUniform()) * spread
                local z = self.dims == 3 and rng:getUniformRange(-1, 1) * height or 0
                local centre = { cos(a) * r, sin(a) * r, z, 0.5 + rng:getUniform() }
                native:addCentre(unpack(centre))
                term.centres[#term.centres + 1] = centre
            end
        elseif kind == "Radial" then
            native:addTerm(DensityTermKind.Radial, w, term.inner or 1, term.outer or 0, 0, 0, 0, 0)
        elseif kind == "Density" then
            native:addTerm(DensityTermKind.Density, w, term.power or 1, 0, 0, 0, 0, 0)
        elseif kind == "Constant" then
            native:addTerm(DensityTermKind.Constant, w, 0, 0, 0, 0, 0, 0)
        else
            Log.Warn("GalaxyField: unknown term kind '%s'", tostring(kind))
        end
        -- Shape terms in the native field's order, for `region`.
        if kind ~= "Noise" and DensityTermKind[kind] then self.terms[#self.terms + 1] = term end
    end
end)

---The field's value at a point, at least 0.
---@param x number
---@param y number
---@param z number|nil
---@param density number|nil The galaxy's density there (0..1), for Density terms
---@return number
function GalaxyField:sample(x, y, z, density)
    return self.native:sample(x, y, z or 0, density or 0)
end

---What the field's noise makes of its shape: 1 where it leaves it as it is, 0 where it takes all of it.
---@return DensityField Sampled as this one is
function GalaxyField:noiseField()
    local field = DensityField.Create(self.dims)
    field:addTerm(DensityTermKind.Constant, 1, 0, 0, 0, 0, 0, 0)
    for _, noise in ipairs(self.noises) do
        if noise[4] then field:addNoise(unpack(noise)) end
    end
    return field
end

---The shape term that adds most at the point (its `region` name, else its kind), for naming where a
---system lies; nil where none adds anything.
---@param x number
---@param y number
---@param z number|nil
---@return string|nil
function GalaxyField:region(x, y, z)
    local term = self.terms[self.native:region(x, y, z or 0) + 1]
    return term and (term.region or term.kind)
end


return GalaxyField
