--- AsteroidOre — where the ore is: which ore each rock of a belt carries (from the
--- belt's composition, in regions along it), how rich it is, and the deposit sites
--- on its surface (drawn by the procedural asteroid material, and the spots a
--- mining laser works). Everything follows from seeds, so a rock shows and yields
--- the same ore every time. The tables are Config.gen.asteroids.ore.
---@class AsteroidOre
local GroundNoise = require("Modules.CelestialObjects.GroundNoise")
local AsteroidOre = {}

local Items = require("Shared.Registries.Items")
local FrameScheduler = require("Shared.Tools.FrameScheduler")


local function cfg() return Config.gen.asteroids.ore end

--- The ore item ids a composition (CelestialComponents.Composition: a list of
--- { id, weight }) offers, with their weights; the config's default without one.
---@param composition table|nil
---@return table[] { { id, weight }, ... }
function AsteroidOre.weightsOf(composition)
    if rawtype(composition) == "table" and #composition > 0 and composition[1].id then
        return composition
    end
    local out = {}
    for _, e in ipairs(cfg().defaultMix) do
        local item = Items.RawMaterials[e[1]]
        if item then out[#out + 1] = { id = item.id, weight = e[2] } end
    end
    return out
end

--- The look of an ore (config `looks`, by item name without spaces).
---@param itemId integer
---@return table|nil look { index, color, metal, glow, crystal }
function AsteroidOre.lookOf(itemId)
    local def = itemId and Items:getDefinition(itemId)
    if not def then return nil end
    return cfg().looks[(def.name:gsub("%s+", ""))]
end

-- What shifts the sines of the ring noise of a seed round the circle.
local function ringPhases(seed)
    local rng = RNG.Create(seed)
    return { rng:getUniform() * 6.2832, rng:getUniform() * 6.2832, rng:getUniform() * 6.2832 }
end

-- A smooth 1-D noise over a circle: the sum of a few seeded sines
local function ringNoise(phases, angle, regions)
    local v, w = 0, 0
    for k = 1, 3 do
        local f = math.floor(regions * k)
        local amp = 1 / k
        v = v + amp * math.sin(angle * f + phases[k])
        w = w + amp
    end
    return 0.5 + 0.5 * v / w
end

--- Give every rock of a belt an ore and a richness: `ore` (item id) and
--- `richness` (0..1) on each entry of `asteroids` (AsteroidBeltRenderer data).
--- Each ore's share swells and fades in regions along the belt, so mining runs
--- find iron-rich stretches and silicate ones; richness follows its own regions.
---@param asteroids table[]
---@param composition table|nil the belt's CompositionComponent value
---@param seed integer
---@param params table|nil a field profile's `ore` (regions, regionFloor, richness, mix)
function AsteroidOre.assignBelt(asteroids, composition, seed, params)
    local base = cfg()
    local c = setmetatable({}, { __index = function(_, k)
        if params and params[k] ~= nil then return params[k] end
        return base[k]
    end })
    local weights = AsteroidOre.weightsOf(composition)
    if c.mix then
        weights = {}
        for _, e in ipairs(c.mix) do
            local item = Items.RawMaterials[e[1]]
            if item then weights[#weights + 1] = { id = item.id, weight = e[2] } end
        end
    end
    if #weights == 0 then return end
    -- One generator and one table for all of them: a belt has up to 100k rocks.
    local phases, richPhases = {}, ringPhases(seed + 104729)
    for k = 1, #weights do phases[k] = ringPhases(seed + k * 7907) end
    local rng, shares = RNG.Create(seed), {}
    for i, a in ipairs(asteroids) do
        local angle = math.atan2(a.pz, a.px)
        local total = 0
        for k, w in ipairs(weights) do
            local s = w.weight * (c.regionFloor + (1 - c.regionFloor) * ringNoise(phases[k], angle, c.regions) ^ 2)
            shares[k] = s
            total = total + s
        end
        rng:reseed(a.rotSeed + 17)
        local u = rng:getUniform() * total
        local pick = weights[#weights].id
        for k, w in ipairs(weights) do
            u = u - shares[k]
            if u <= 0 then pick = w.id; break end
        end
        a.ore = pick
        local rich = c.richness or { 0.4, 1.2 }
        a.richness = math.min(1, ringNoise(richPhases, angle, c.regions * 1.5) * (rich[1] + (rich[2] - rich[1]) * rng:getUniform()))
        -- A ring's 100k rocks: in a task (New Game, a load), spread over frames.
        if i % 1024 == 0 then FrameScheduler:checkpoint() end
    end
end

--- An ore for a rock without a belt: by its asteroid composition (C/S/M/D).
---@param seed integer
---@param composition string "C"|"S"|"M"|"D"
---@return integer itemId, number richness
function AsteroidOre.forComposition(seed, composition)
    local mix = cfg().byComposition[composition] or cfg().defaultMix
    local rng = RNG.Create(seed * 7 + 3)
    local total = 0
    for _, e in ipairs(mix) do total = total + e[2] end
    local u = rng:getUniform() * total
    local name = mix[#mix][1]
    for _, e in ipairs(mix) do
        u = u - e[2]
        if u <= 0 then name = e[1]; break end
    end
    return Items.RawMaterials[name].id, 0.3 + 0.7 * rng:getUniform()
end

--- The asteroid compositions an ore is found in (rocks that look the part).
---@param itemId integer
---@return table<string, boolean>|nil
function AsteroidOre.compositionsFor(itemId)
    local look = AsteroidOre.lookOf(itemId)
    if not look then return nil end
    local set = {}
    for _, comp in ipairs(look.in_) do set[comp] = true end
    return set
end

--- A rock's veins as everything else needs them, from its spec and its mesh's
--- placement in the vein volume (AsteroidProcMesh.generate's xform): the baked
--- volume, the transform the shaders read it through, and the roots (where the
--- veins break the surface) as mining spots.
---@param spec table
---@param xform table { cx, cy, cz, scale }
---@return table|nil { tex, xform, spots }
function AsteroidOre.veinsFor(spec, xform)
    if not (spec and spec.shape and xform) then return nil end
    local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
    local veins = AsteroidProcMesh.veins(spec)
    local fit = spec.shape.fit
    -- A root in mesh space: volume = rock * fit, mesh = (volume - centre) * scale
    local spots = {}
    for i, r in ipairs(veins.roots) do
        local x = (r[1] * fit - xform[1]) * xform[4]
        local y = (r[2] * fit - xform[2]) * xform[4]
        local z = (r[3] * fit - xform[3]) * xform[4]
        local l = math.sqrt(x * x + y * y + z * z)
        spots[i] = l > 1e-6 and Vec3f(x / l, y / l, z / l) or Vec3f(0, 1, 0)
    end
    return { tex = AsteroidProcMesh.bakeVeins(spec, veins), xform = xform, spots = spots }
end

local noVeinsTex
--- A volume with no veins in it, for an asteroid material without its own.
---@return Tex3D
function AsteroidOre.noVeins()
    if not noVeinsTex then
        local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
        noVeinsTex = AsteroidProcMesh.bakeVeins({ shape = { fit = 1 } }, { segs = {} }, 2)
    end
    return noVeinsTex
end

local function vec4(field, x, y, z, w)
    field.x, field.y, field.z, field.w = x or 0, y or 0, z or 0, w or 0
end

--- Write a rock's ore into an asteroid_proc material (`oreA..D`, `veinXform`,
--- `texVeins`): no ore or no veins leave it bare rock; and the ground's noise (`texNoise`). Commit it
--- afterwards.
---@param mat Material
---@param itemId integer|nil
---@param richness number|nil
---@param veins table|nil from veinsFor
function AsteroidOre.writeMaterial(mat, itemId, richness, veins)
    local p = mat:params()
    mat:setTexture("texNoise", GroundNoise.volume(), Samplers.LinearMipRepeat, false)
    local look = itemId and AsteroidOre.lookOf(itemId)
    if look and veins then
        local sp, st, g = look.speck, look.stain, look.gangue
        vec4(p.oreA, sp[1], sp[2], sp[3], richness or 0.5)
        -- z: the veins' debug view (LTHEORY_ASTEROID_VEINDEBUG=1)
        vec4(p.oreB, look.metal and 1 or 0, look.stainAmount or 0,
            os.getenv("LTHEORY_ASTEROID_VEINDEBUG") == "1" and 1 or 0, 0)
        vec4(p.oreC, st[1], st[2], st[3], 0)
        vec4(p.oreD, g[1], g[2], g[3], 0)
        vec4(p.veinXform, veins.xform[1], veins.xform[2], veins.xform[3], veins.xform[4])
        mat:setTexture("texVeins", veins.tex, Samplers.LinearClamp, false)
    else
        vec4(p.oreA, 0, 0, 0, 0)
        vec4(p.oreB, 0, 0, 0, 0)
        vec4(p.veinXform, 0, 0, 0, 0)
        mat:setTexture("texVeins", AsteroidOre.noVeins(), Samplers.LinearClamp, false)
    end
end

--- Every ore look (config `looks`) into `out`, three vec4 (12 floats) per look
--- index, as include/asteroid_instance's `oreLooks` reads them: the ore mineral's
--- colour and metal (1 or 0), the stain's colour and strength, the gangue.
---@param out ffi.cdata* float*, room for `maxLooks` looks
---@param maxLooks integer
function AsteroidOre.writeLooks(out, maxLooks)
    for name, look in pairs(cfg().looks) do
        local i = look.index
        assert(i < maxLooks, string.format("AsteroidOre: look %s index %d, the shader holds %d", name, i, maxLooks))
        local b, sp, st, g = i * 12, look.speck, look.stain, look.gangue
        out[b + 0], out[b + 1], out[b + 2], out[b + 3] = sp[1], sp[2], sp[3], look.metal and 1 or 0
        out[b + 4], out[b + 5], out[b + 6], out[b + 7] = st[1], st[2], st[3], look.stainAmount or 0
        out[b + 8], out[b + 9], out[b + 10], out[b + 11] = g[1], g[2], g[3], 0
    end
end

return AsteroidOre
