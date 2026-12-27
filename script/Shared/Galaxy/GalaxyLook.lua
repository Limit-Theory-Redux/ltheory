-- What a galaxy's picture from far outside is made from: the terms its systems are placed by
-- (`GalaxyGenerator.densityOf`), so that its arms, bar, ring and clusters lie where its systems do, and how
-- its shape looks (its ruleset's `looks`). Positions are in the galaxy's radii, z its height.

local GalaxyGenerator = require("Shared.Galaxy.GalaxyGenerator")

local TAU = 2 * math.pi
-- As many clusters as the picture's shader has room for.
local MOST_CENTRES = 16

-- A thin disc of gas and stars: how much gas, dust and young stars it has, how far a disc without arms is wound
-- (radians over the radius), its half heights (old stars, young stars, dust, and where it ends), the core's light
-- and how it falls off, and what is left of the field's disc. `core` stands in for the field's radius and height.
local USUAL = { gas = 1, dust = 1, young = 1, wound = 0, thick = { 0.027, 0.0065, 0.0115, 0.30 },
    bulge = { 26, 3.0, 0.75 }, disc = 1 }

---@class GalaxyLook
---@field gas number
---@field dust number
---@field young number
---@field wound number
---@field thick number[]
---@field bulge number[]
---@field discTerm { weight: number, scale: number }
---@field coreTerm { weight: number, radius: number, height: number }
---@field arms { weight: number, count: integer, twist: number, width: number, scale: number, offset: number,
--- join: number, joinOver: number }|nil `join`: how far (radians) the bar's ends turn the arms, and over what radius
---@field bar { weight: number, length: number, width: number, angle: number }|nil
---@field ring { weight: number, radius: number, width: number }|nil
---@field clusters { weight: number, sigma: number, centres: number[][] }|nil
---@field noise DensityField|nil What the noise makes of the shape (nil: nothing)
---@field seed integer
local GalaxyLook = {}

---The clusters of a galaxy as its picture's: the largest ones, each as bright as it has systems.
---@param graph GalaxyGraph
---@return number[][]
local function centresOf(graph)
    local clusters, centres = {}, {}
    for i, c in ipairs(graph.clusters) do clusters[i] = c end
    table.sort(clusters, function(a, b)
        if #a.systems ~= #b.systems then return #a.systems > #b.systems end
        return a.id < b.id
    end)
    local usual = #graph.systems / math.max(#clusters, 1)
    for i = 1, math.min(#clusters, MOST_CENTRES) do
        local c = clusters[i]
        centres[i] = { c.x / graph.radius, c.y / graph.radius, c.z / graph.radius, #c.systems / usual }
    end
    return centres
end

---@param graph GalaxyGraph
---@return GalaxyLook|nil Nil for a galaxy without an extent (a single system)
function GalaxyLook.of(graph)
    if #graph.systems < 2 or graph.radius <= 0 then return nil end
    local rulesets = require("Config.Gen.Rulesets").Galaxies
    local ruleset = rulesets[graph.ruleset]
    local looks = ruleset and ruleset.galaxy and ruleset.galaxy.looks or rulesets.StandardGalaxy.galaxy.looks
    local density = GalaxyGenerator.densityOf(graph)
    -- Its systems no longer lie by the ruleset's shapes: a loose galaxy round its own clusters.
    local own = looks[density and graph.shape or Enums.Gen.GalaxyShapes.Irregular] or {}
    local look = { discTerm = { weight = 0, scale = 0.5 }, coreTerm = { weight = 0, radius = 0.1, height = 0.05 } }
    for key, value in pairs(USUAL) do look[key] = own[key] or value end
    -- Small enough for a float to hold exactly.
    look.seed = graph.seed * 1000 % 2 ^ 24
    if not density then
        look.discTerm = { weight = 0.5, scale = 0.6 }
        look.clusters = { weight = 0.6, sigma = 0.2, centres = centresOf(graph) }
        return look
    end
    look.noise = density:noiseField()
    for _, t in ipairs(density.terms) do
        local w = t.weight
        if t.kind == "Disc" then
            look.discTerm = { weight = w * look.disc, scale = t.scale }
        elseif t.kind == "Core" then
            local core = own.core or { t.radius, t.height or t.radius }
            look.coreTerm = { weight = w, radius = core[1], height = core[2] }
        elseif t.kind == "Arms" then
            look.arms = { weight = w, count = math.floor(t.count), twist = t.twist, width = t.width, scale = t.scale,
                offset = t.offset, join = 0, joinOver = 0.1 }
        elseif t.kind == "Bar" then
            look.bar = { weight = w, length = t.length, width = t.width, angle = t.angle }
        elseif t.kind == "Ring" then
            look.ring = { weight = w, radius = t.radius, width = t.width }
        elseif t.kind == "Clusters" then
            look.clusters = { weight = w, sigma = t.sigma, centres = t.centres }
        end
    end
    local arms, bar = look.arms, look.bar
    if arms and bar then
        -- An arm starts at each of the bar's ends: the nearest arm is turned there, trailing.
        local apart = TAU / arms.count
        local d = bar.angle - (arms.offset + arms.twist * bar.length)
        d = d - apart * math.ceil(d / apart)
        arms.join, arms.joinOver = d, 0.10 + 0.075 * math.abs(d)
    end
    return look
end

return GalaxyLook
