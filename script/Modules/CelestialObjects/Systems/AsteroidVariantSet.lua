local Materials = require("Shared.Registries.Materials")
local AsteroidOre = require("Modules.CelestialObjects.Systems.AsteroidOre")

--- AsteroidVariantSet — the asteroid meshes one use draws from (a belt, a ring,
--- the rocks that become entities): variants, each a LodMesh with the material
--- that shades it, and the rule that picks a rock's variant from its seed and
--- scale. The belt's instanced draw and the entity a rock becomes near the
--- player pick through the same `pick`, so they show the same rock.
---
--- Procedural sets (AsteroidProcMesh) group their variants by size class and
--- pick within the class of the rock's scale; legacy sets pick by seed alone.
---@class AsteroidVariantSet
---@field style string "procedural"|"legacy"
---@field variants table[] { lodMesh, material, spec|nil, sizeClass|nil }
---@overload fun(style: string, variants: table[]): AsteroidVariantSet
local AsteroidVariantSet = Class("AsteroidVariantSet", function(self, style, variants)
    self.style = style
    self.variants = variants
    self.byClass = { small = {}, medium = {}, large = {} }
    for i, v in ipairs(variants) do
        v.index = i
        if v.sizeClass and self.byClass[v.sizeClass] then
            table.insert(self.byClass[v.sizeClass], v)
        end
    end
end)

--- The size class of a rock of `scale` (its radius in game units).
---@param scale number
---@return string
function AsteroidVariantSet.sizeClassOf(scale)
    local cuts = Config.gen.asteroids.sizeClass
    if scale < cuts.small then return "small" end
    if scale >= cuts.large then return "large" end
    return "medium"
end

--- The variant a rock shows: of its size class, and of a composition its ore is
--- found in (an iron rock looks metallic or stony), when the set has one.
---@param seed integer the rock's seed (`rotSeed` in belt data)
---@param scale number|nil its radius; nil picks among all variants
---@param ore integer|nil its ore's item id
---@return table variant
function AsteroidVariantSet:pick(seed, scale, ore)
    local list = self.variants
    if scale and self.style == "procedural" then
        local cls = self.byClass[AsteroidVariantSet.sizeClassOf(scale)]
        if cls and #cls > 0 then list = cls end
    end
    if ore and self.style == "procedural" then
        local comps = AsteroidOre.compositionsFor(ore)
        if comps then
            local fit = {}
            for _, v in ipairs(list) do
                if v.spec and comps[v.spec.composition] then fit[#fit + 1] = v end
            end
            if #fit > 0 then list = fit end
        end
    end
    -- Two Park-Miller steps (exact in doubles) spread neighbouring seeds over the list
    local h = math.abs(math.floor(tonumber(seed) or 0)) % 2147483647 + 1
    h = (h * 48271) % 2147483647
    h = (h * 48271) % 2147483647
    return list[(h % #list) + 1]
end

--- A fresh material for a rock drawn as its own mesh (entities hold their own),
--- its ore in the variant's veins when it has an ore.
---@param variant table
---@param ore integer|nil the ore's item id
---@param richness number|nil
---@return Material
function AsteroidVariantSet:material(variant, ore, richness)
    if not variant.spec then
        return Materials.Asteroid:instance()
    end
    local mat = Materials.AsteroidProc:instance()
    require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh").writeSurface(mat:params(), variant.spec)
    AsteroidOre.writeMaterial(mat, ore, richness, variant.veins)
    mat:commit()
    return mat
end

return AsteroidVariantSet
