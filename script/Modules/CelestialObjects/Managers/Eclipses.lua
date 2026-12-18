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
local Eclipses = {
    ---@type table<Entity, { ring: Entity, inner: number, outer: number }> each ringed planet's ring
    rings = setmetatable({}, { __mode = "k" }),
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

-- Reused candidate lists (perDraw runs for every drawn body every frame)
local candidates = {}

--- Note a planet's ring, whose shadow falls across the planet (the ring's
--- band, `inner` to `outer` from the planet's centre, in the ring
--- entity's xz plane).
---@param planet Entity
---@param ring Entity
---@param inner number
---@param outer number
function Eclipses.setRing(planet, ring, inner, outer)
    Eclipses.rings[planet] = { ring = ring, inner = inner, outer = outer }
end

--- Fill `user[slot]` with a planet's ring for its shadow: xyz the ring
--- plane's normal, w its inner radius, and `user[slot + 1].x` its outer
--- radius (w = 0: no ring).
---@param planet Entity
---@param user ffi.cdata* drawUser (Vec4f[7])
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
    user[slot + 1].x = entry.outer
end

--- Fill `user[first .. first + MAX - 1]` with the spheres that can shadow
--- `entity` (xyz camera-relative centre, w radius; w = 0 for an empty slot),
--- the nearest first. A caster counts when it is on the star's side of the
--- body and its shadow can reach it.
---@param entity Entity the planet or moon being drawn
---@param user ffi.cdata* drawUser (Vec4f[7])
---@param first integer the first slot
function Eclipses.fill(entity, user, first)
    for i = first, first + Eclipses.MAX - 1 do user[i].w = 0 end
    local here, radius = sphereOf(entity)
    if not here then return end
    local star = CameraManager:getStarDir()
    if not star then return end

    local n = 0
    local function consider(other)
        if other == entity then return end
        local at, r = sphereOf(other)
        if not at or r <= 0 then return end
        local dx, dy, dz = at.x - here.x, at.y - here.y, at.z - here.z
        local along = dx * star.x + dy * star.y + dz * star.z
        if along <= 0 then return end
        -- Off the line to the star by more than both radii: no shadow
        local ox, oy, oz = dx - star.x * along, dy - star.y * along, dz - star.z * along
        if ox * ox + oy * oy + oz * oz > (r + radius) ^ 2 * 1.2 then return end
        n = n + 1
        local c = candidates[n] or {}
        candidates[n] = c
        c.entity, c.d = other, along
    end

    if Moons.isMoon(entity) then
        local planet = Moons.parentOf(entity)
        if planet then
            consider(planet)
            local kids = planet:get(CoreComponents.Children)
            if kids then for child in kids:iterChildren() do if Moons.isMoon(child) then consider(child) end end end
        end
    else
        local kids = entity:get(CoreComponents.Children)
        if kids then for child in kids:iterChildren() do if Moons.isMoon(child) then consider(child) end end end
    end
    if n == 0 then return end
    for i = #candidates, n + 1, -1 do candidates[i] = nil end
    table.sort(candidates, function(a, b) return a.d < b.d end)

    local eye = CameraManager:getEye()
    for i = 1, math.min(n, Eclipses.MAX) do
        local at, r = sphereOf(candidates[i].entity)
        if at then
            local rel = at:relativeTo(eye)
            local slot = user[first + i - 1]
            slot.x, slot.y, slot.z, slot.w = rel.x, rel.y, rel.z, r
        end
    end
end

return Eclipses
