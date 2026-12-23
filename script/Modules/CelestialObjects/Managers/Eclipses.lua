local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Moons = require("Modules.CelestialObjects.Managers.Moons")

--- Eclipses: the shadows planets and moons cast on each other. A planet's
--- draw gets its moons that stand between it and the star, a moon's its
--- planet and its sibling moons, as spheres in the draw block
--- (`Eclipses.fill`); the planet and moon shaders darken what lies in their
--- shadow (`eclipse()` in res/shader/include/eclipse.glsl). Ships cast none:
--- they are far too small to see from a planet's distance, and a shadow
--- map for them would cost every frame.
---@type table<Entity, { ring: Entity, inner: number, outer: number, strength: number }>
local rings = setmetatable({}, { __mode = "k" })

local Eclipses = {
    rings = rings,
}

--- The most shadow casters one body's draw takes (drawUser slots)
Eclipses.MAX = 3

---@param entity Entity
---@return Position|nil pos, number radius
local function sphereOf(entity)
    if not entity or not entity:isValid() then return nil, 0 end
    local rb = entity:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if body then return body:getPos(), body:getBoundingRadius() end
    return nil, 0
end

---@class (exact) EclipseCandidate
---@field entity Entity
---@field d number
---@field x number
---@field y number
---@field z number
---@field r number

-- Reused candidate lists (perDraw runs for every drawn body every frame)
---@type EclipseCandidate[]
local candidates = {}

---@class (exact) EclipseMoonList
---@field count integer how many children the planet had when listed
---@field moons Entity[]

-- Each planet's moons, listed from its children once (and again when its
-- children come or go), not walked for every draw
---@type table<Entity, EclipseMoonList>
local moonLists = setmetatable({}, { __mode = "k" })

--- A planet's moons.
---@param planet Entity
---@return Entity[]
local function moonsOf(planet)
    local kids = planet:get(CoreComponents.Children)
    local count = kids and #kids.children or 0
    local list = moonLists[planet]
    if list and list.count == count then return list.moons end
    ---@type Entity[]
    local moons = {}
    if kids then
        for _, child in ipairs(kids.children) do
            if Moons.isMoon(child) then moons[#moons + 1] = child end
        end
    end
    moonLists[planet] = { count = count, moons = moons }
    return moons
end

---@param a { d: number }
---@param b { d: number }
---@return boolean
local function nearerFirst(a, b) return a.d < b.d end

-- The body being drawn, for `consider`
---@type Entity|nil
local drawnEntity
---@type number
local drawnX = 0
---@type number
local drawnY = 0
---@type number
local drawnZ = 0
---@type number
local drawnRadius = 0
---@type Vec3f|nil
local starDir
local found = 0

--- Note `other` as a caster when it stands between the drawn body and the
--- star and its shadow can reach it.
---@param other Entity
local function consider(other)
    if other == drawnEntity then return end
    local at, r = sphereOf(other)
    if not at or r <= 0 then return end
    local star = starDir
    if not star then return end
    local dx, dy, dz = at.x - drawnX, at.y - drawnY, at.z - drawnZ
    local along = dx * star.x + dy * star.y + dz * star.z
    if along <= 0 then return end
    -- Off the line to the star by more than both radii: no shadow
    local ox, oy, oz = dx - star.x * along, dy - star.y * along, dz - star.z * along
    if ox * ox + oy * oy + oz * oz > (r + drawnRadius) ^ 2 * 1.2 then return end
    found = found + 1
    local c = candidates[found]
    if not c then
        c = { entity = other, d = along, x = at.x, y = at.y, z = at.z, r = r }
        candidates[found] = c
    else
        c.entity, c.d, c.x, c.y, c.z, c.r = other, along, at.x, at.y, at.z, r
    end
end

--- Note a planet's ring, whose shadow falls across the planet (the ring's
--- band, `inner` to `outer` from the planet's centre, in the ring
--- entity's xz plane).
---@param planet Entity
---@param ring Entity
---@param inner number
---@param outer number
---@param strength number how dark its shadow is (1: a full disc's)
function Eclipses.setRing(planet, ring, inner, outer, strength)
    Eclipses.rings[planet] = { ring = ring, inner = inner, outer = outer, strength = strength }
end

--- Fill `user[slot]` with a planet's ring for its shadow: xyz the ring
--- plane's normal, w its inner radius, and `user[slot + 1]` x its outer
--- radius, y how dark its shadow is (w = 0: no ring).
---@param planet Entity
---@param user table<integer, Vec4f> drawUser (Vec4f[7])
---@param slot integer
function Eclipses.fillRing(planet, user, slot)
    user[slot].w = 0
    local entry = Eclipses.rings[planet]
    if not entry or not entry.ring:isValid() then return end
    local rb = entry.ring:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if not body then return end
    local up = body:getRot():getUp()
    user[slot].x, user[slot].y, user[slot].z, user[slot].w = up.x, up.y, up.z, entry.inner
    user[slot + 1].x, user[slot + 1].y = entry.outer, entry.strength
end

--- Fill `user[first .. first + MAX - 1]` with the spheres that can shadow
--- `entity` (xyz camera-relative centre, w radius; w = 0 for an empty slot),
--- the nearest first. A caster counts when it is on the star's side of the
--- body and its shadow can reach it.
---@param entity Entity the planet or moon being drawn
---@param user table<integer, Vec4f> drawUser (Vec4f[7])
---@param first integer the first slot
function Eclipses.fill(entity, user, first)
    for i = first, first + Eclipses.MAX - 1 do user[i].w = 0 end
    local here, radius = sphereOf(entity)
    if not here then return end
    local star = CameraManager:getStarDir()
    if not star then return end

    drawnEntity, drawnX, drawnY, drawnZ, drawnRadius, starDir = entity, here.x, here.y, here.z, radius, star
    found = 0
    ---@type Entity|nil
    local planet = entity
    if Moons.isMoon(entity) then
        planet = Moons.parentOf(entity)
        if planet then consider(planet) end
    end
    if planet then
        for _, moon in ipairs(moonsOf(planet)) do consider(moon) end
    end
    drawnEntity, starDir = nil, nil
    local n = found
    if n == 0 then return end
    for i = #candidates, n + 1, -1 do candidates[i] = nil end
    if n > 1 then table.sort(candidates, nearerFirst) end

    local eye = CameraManager:getEye()
    if not eye then return end
    for i = 1, math.min(n, Eclipses.MAX) do
        local c = candidates[i]
        local slot = user[first + i - 1]
        slot.x, slot.y, slot.z, slot.w = c.x - eye.x, c.y - eye.y, c.z - eye.z, c.r
    end
end

return Eclipses
