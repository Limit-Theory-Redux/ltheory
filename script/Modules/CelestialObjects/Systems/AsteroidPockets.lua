local Registry            = require("Core.ECS.Registry")
local CoreComponents      = require("Modules.Core.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")

---Rubble pockets: a few places in each asteroid belt and ring, seeded from the
---field's seed, where small rocks and gravel are far denser than in the rest of
---the field, in a haze of their own dust (Config.render.asteroidDebris.pockets).
---The debris round the camera (AsteroidDebrisSystem) draws more of itself in
---them, the rubble (AsteroidRubbleSystem) puts rocks the player's ship can push
---and hit in them, and the space fog shows their dust from afar (`hazeBlobs`).
---
---A dense field's pockets are its knots (`DenseFieldLayout`); what it keeps free of rocks is free of rubble too.
---
---A pocket is a sphere relative to its field's origin (the origin moves with a
---ring's planet). How dense it is falls from all of it in its core to nothing at
---its rim (`densityAt`).
---@class AsteroidPockets
local AsteroidPockets = {}

---@class AsteroidPocket
---@field x number centre relative to the field's origin
---@field y number
---@field z number
---@field radius number
---@field seed integer
---@field spec DenseFieldSpec|nil the dense field it is a knot of

-- Per field (by entity id: a registry view hands out a new handle each time): its pockets, rolled once
local byField = {}

---The pockets of the belt or ring `beltEntity` (rolled from its seed on first use).
---@param beltEntity Entity
---@return AsteroidPocket[]
function AsteroidPockets.of(beltEntity)
    local list = byField[beltEntity.id]
    if list then return list end
    list = {}
    byField[beltEntity.id] = list
    local dense = beltEntity:get(CelestialComponents.DenseField)
    if dense then
        for i, k in ipairs(dense:getKnots()) do
            list[i] = { x = k.x, y = k.y, z = k.z, radius = k.radius, seed = k.seed, spec = dense:getSpec() }
        end
        return list
    end
    local cmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
    local cfg = Config.render.asteroidDebris.pockets
    if not cmp or cmp:getWidth() <= 0 or cfg.count[2] <= 0 then return list end
    local seedCmp = beltEntity:get(CoreComponents.Seed)
    local seed = (seedCmp and seedCmp:getSeed() or 0) + 7717
    local rng = RNG.Create(seed)
    local R, w = cmp:getOrbitRadius(), cmp:getWidth()
    local incl = cmp:getInclination()
    local ci, si = math.cos(incl), math.sin(incl)
    local n = rng:getInt(cfg.count[1], cfg.count[2])
    for i = 1, n do
        local angle = rng:getUniform() * 2 * math.pi
        local r = R + (rng:getUniform() * 2 - 1) * cfg.across * 0.5 * w
        local h = rng:getGaussian() * cmp:getSigma() * cfg.offPlane
        -- The field's plane is turned about +x by its inclination (as its rocks are)
        local flatZ = math.sin(angle) * r
        local radius = math.min(cfg.radius[1] + (cfg.radius[2] - cfg.radius[1]) * rng:getUniform(), cfg.maxShare * w)
        list[i] = {
            x = math.cos(angle) * r,
            y = h * ci - flatZ * si,
            z = h * si + flatZ * ci,
            radius = radius,
            seed = rng:get31(),
        }
    end
    return list
end

---How dense pocket `p` is at a point `d` from its centre: 1 in its core, falling to 0 at its rim.
---@param p AsteroidPocket
---@param d number
---@return number
function AsteroidPockets.densityAt(p, d)
    local t = d / p.radius
    if t >= 1 then return 0 end
    local core = Config.render.asteroidDebris.pockets.core
    if t <= core then return 1 end
    local s = (1 - t) / (1 - core)
    return s * s * (3 - 2 * s)
end

---@class AsteroidPocketNear
---@field field Entity
---@field pocket AsteroidPocket
---@field x number its centre relative to the point
---@field y number
---@field z number
---@field dist number from the point to its rim (negative inside)

---The pockets whose rim comes within `reach` of a point, nearest first, at most
---`max`, into `out` (reused); returns how many.
---@param x number @param y number @param z number the point (world)
---@param reach number
---@param max integer
---@param out AsteroidPocketNear[]
---@return integer
function AsteroidPockets.near(x, y, z, reach, max, out)
    local n = 0
    for beltEntity in Registry:view(CelestialComponents.AsteroidBeltData) do
        local list = AsteroidPockets.of(beltEntity)
        if #list > 0 then
            local ox, oy, oz = AsteroidFieldSystem.originOf(beltEntity)
            for _, p in ipairs(list) do
                local dx, dy, dz = ox + p.x - x, oy + p.y - y, oz + p.z - z
                local dist = math.sqrt(dx * dx + dy * dy + dz * dz) - p.radius
                if dist < reach then
                    n = n + 1
                    local o = out[n] or {}
                    out[n] = o
                    o.field, o.pocket, o.x, o.y, o.z, o.dist = beltEntity, p, dx, dy, dz, dist
                end
            end
        end
    end
    -- Nearest first (insertion: a handful at most)
    for i = 2, n do
        local o, j = out[i], i - 1
        while j >= 1 and out[j].dist > o.dist do
            out[j + 1] = out[j]
            j = j - 1
        end
        out[j + 1] = o
    end
    return (math.min(n, max))
end

local nearScratch = {}

---The pockets' dust as blobs of the space fog (NebulaRenderBlob): the nearest
---pockets within `maxDistance` of the eye, appended to `list` while it has
---fewer than `max` blobs, at most `cfg.hazeBlobs` of them.
---@param eye Position
---@param list NebulaRenderBlob[]
---@param max integer
---@param maxDistance number
function AsteroidPockets.hazeBlobs(eye, list, max, maxDistance)
    local cfg = Config.render.asteroidDebris.pockets
    if cfg.haze <= 0 then return end
    local n = AsteroidPockets.near(eye.x, eye.y, eye.z, maxDistance, cfg.hazeBlobs, nearScratch)
    for i = 1, n do
        if #list >= max then return end
        local o = nearScratch[i]
        local r = o.pocket.radius * cfg.hazeRadius
        list[#list + 1] = {
            x = o.x, y = o.y, z = o.z,
            radii = Vec3f(r, r, r),
            density = cfg.haze,
            color = Vec3f(cfg.hazeColor[1], cfg.hazeColor[2], cfg.hazeColor[3]),
            dust = true,
            dist = o.dist,
        }
    end
end

return AsteroidPockets
