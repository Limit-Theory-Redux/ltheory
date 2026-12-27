-- Holds ships over the drawn ground of terrain planets and moons. A terrain body's sphere is in a collision
-- group of its own that ships here don't collide with; after each physics step, a ship near one is kept over
-- the ground under it and slides along it, without damage. While the ground under a ship is not yet read, it
-- comes no lower. Only ships near such a body are looked at; a body with none is asked again a few times a
-- second, and a body that is gone gives up its ground. Rays see the spheres through `GroundSpheres`.
local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Docking             = require("Modules.Docking.Components")
local PlanetTerrain       = require("Modules.CelestialObjects.PlanetTerrain")
local PlanetGround        = require("Modules.CelestialObjects.PlanetGround")
local PlanetLook          = require("Modules.CelestialObjects.PlanetLook")
local NearbyBodies        = require("Shared.Helpers.NearbyBodies")
local GroundSpheres       = require("Shared.Helpers.GroundSpheres")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")

local METRE               = ScaleConfig:toGameUnits(1, "starSystem")
-- Ships this far over a body's highest ground are looked at, so its tiles are there before they are.
local MARGIN              = 5000 * METRE
-- How far ahead along its flight a ship's ground is asked for (seconds).
local AHEAD               = { 0, 0.5, 1, 2 }
-- A tile is about as wide as a ship flies in this many seconds.
local TILE_SECONDS        = 2
-- Tiles drawn a step, at most, over all bodies.
local BUDGET              = 4
-- A body with no ship near is looked at again after this many steps (their turns spread over them): far fewer
-- than a ship needs to cross the margin.
local IDLE_STEPS          = 16
-- Ground a ship is under by more than it moved (it came before its height did, or it was placed there) lifts
-- it: by its depth a second, within these speeds, taken up at this rate.
local LIFT_MIN, LIFT_MAX  = 20 * METRE, 500 * METRE
local LIFT_ACCELERATION   = 500 * METRE

---@class GroundContactSystem
local GroundContactSystem = {
    -- By body: its ground (false without terrain), the step it is next looked at, and its first wait.
    ---@type table<EntityId, { rb: RigidBody, ground: PlanetGround|false, sphere: GroundSphere|nil,
    ---  due: integer, seen: integer }>
    bodies = {},
    -- Reads still under way for ground that was given up.
    orphans = {},
    step = 0,
    found = 0, -- bodies taken in so far, which spreads their turns
    -- Ships that no longer collide with terrain bodies' spheres, and the speeds of the ones being lifted.
    masked = setmetatable({}, { __mode = "k" }),
    lifting = setmetatable({}, { __mode = "k" }),
}

---The rotation `q` (x, y, z, w) applied to `x`, `y`, `z`, or its inverse, in doubles.
local function rotate(q, x, y, z, inverse)
    local s = inverse and -1 or 1
    local qx, qy, qz, qw = q.x * s, q.y * s, q.z * s, q.w
    local tx, ty, tz = 2 * (qy * z - qz * y), 2 * (qz * x - qx * z), 2 * (qx * y - qy * x)
    return x + qw * tx + qy * tz - qz * ty, y + qw * ty + qz * tx - qx * tz, z + qw * tz + qx * ty - qy * tx
end

---The ground of a planet or moon entity, or false for one without terrain (a gas giant, a lumpy body).
local function groundOf(entity, rb)
    local gen = entity:get(CelestialComponents.Gen.Planet) or entity:get(CelestialComponents.Gen.Moon)
    local look = gen and gen:getLook()
    if not look or look.style ~= PlanetLook.Styles.Terrain or (look.lumpy or 0) > 0 then return false end
    return PlanetGround(look, rb:getBoundingRadius())
end

---The flown ship of a body's id, if it has one that physics moves.
local function shipOf(id)
    local entity = id ~= 0 and Registry:getEntityById(id)
    if not entity or not entity:get(ConstructComponents.ControlInput) then return nil end
    -- A ship held by its port glides where the port has it.
    local docking = entity:get(Docking.Docking)
    local phase = docking and docking:getPhase()
    if phase and phase ~= Enums.DockingPhase.Approaching then return nil end
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    return rbCmp and rbCmp:getRigidBody()
end

---Keeps one ship over `ground`, whose body is at `center`, turned by `rot` and moving at `carried`.
function GroundContactSystem:hold(ground, rb, center, rot, carried, dt, budget)
    if not self.masked[rb] then
        rb:setCollisionMask(NearbyBodies.ALL_BUT_GROUND)
        self.masked[rb] = true
    end

    local p, v = rb:getPos(), rb:getVelocity()
    local x, y, z = p.x - center.x, p.y - center.y, p.z - center.z
    local d = math.sqrt(x * x + y * y + z * z)
    if d <= 0 then return end
    local ux, uy, uz = x / d, y / d, z / d
    local vx, vy, vz = v.x - carried.x, v.y - carried.y, v.z - carried.z
    local speed = math.sqrt(vx * vx + vy * vy + vz * vz)

    local level = ground:levelFor(speed * TILE_SECONDS / 64)
    local lx, ly, lz = rotate(rot, ux, uy, uz, true)
    for _, t in ipairs(AHEAD) do
        local ax, ay, az = x + vx * t, y + vy * t, z + vz * t
        local al = math.sqrt(ax * ax + ay * ay + az * az)
        if al > 0 then
            local wx, wy, wz = rotate(rot, ax / al, ay / al, az / al, true)
            ground:want(wx, wy, wz, level, budget)
        end
    end

    local down = vx * ux + vy * uy + vz * uz
    local alt, nx, ny, nz = ground:sample(lx, ly, lz, level)
    if not alt then
        -- Not read yet: it comes no lower.
        if d < ground:ceiling() and down < 0 then
            rb:setVelocity(Vec3f(v.x - down * ux, v.y - down * uy, v.z - down * uz), rb:getVelocityA())
        end
        return
    end

    local depth = ground.radius * (1 + alt) + rb:getBoundingRadius() - d
    if depth <= 0 then
        self.lifting[rb] = nil
        return
    end

    -- A ship that flew into the ground this step is put back on it; one found deeper rises to it, all the way.
    local lift = depth
    if self.lifting[rb] or depth > 2 * (speed * dt + rb:getBoundingRadius()) then
        local rate = math.min(math.max(depth, LIFT_MIN), LIFT_MAX)
        rate = math.min(rate, (self.lifting[rb] or 0) + LIFT_ACCELERATION * dt)
        self.lifting[rb] = rate
        lift = math.min(depth, rate * dt)
    end
    rb:setPos(Position(p.x + ux * lift, p.y + uy * lift, p.z + uz * lift))

    -- It keeps what runs along the ground, and loses what runs into it.
    nx, ny, nz = rotate(rot, nx, ny, nz)
    local into = vx * nx + vy * ny + vz * nz
    if into < 0 then vx, vy, vz = vx - into * nx, vy - into * ny, vz - into * nz end
    down = vx * ux + vy * uy + vz * uz
    if down < 0 then vx, vy, vz = vx - down * ux, vy - down * uy, vz - down * uz end
    rb:setVelocity(Vec3f(vx + carried.x, vy + carried.y, vz + carried.z), rb:getVelocityA())
end

---Gives up a body's ground, its reads under way kept until they arrive.
function GroundContactSystem:drop(held)
    if not held.ground then return end
    for _, request in ipairs(held.ground:drop()) do self.orphans[#self.orphans + 1] = request end
end

---Looks for ships near one body and holds them over its ground.
function GroundContactSystem:watch(held, physics, dt, budget)
    local body, ground = held.rb, held.ground
    local center = body:getPos()
    local found = physics:queryRadius(center, ground:ceiling() + MARGIN, body, NearbyBodies.ALL_GROUPS)
    local ids = {}
    for i = 0, found.len - 1 do ids[#ids + 1] = tonumber(found.ids[i]) end
    local seen, near = {}, false
    local rot, carried = body:getRot(), body:getVelocity()
    for _, id in ipairs(ids) do
        local rb = not seen[id] and shipOf(id)
        seen[id] = true
        if rb then
            near = true
            self:hold(ground, rb, center, rot, carried, dt, budget)
        end
    end
    -- The first wait is its own turn, so bodies taken in together don't all ask on one step.
    held.due = self.step + (near and 1 or held.turn or IDLE_STEPS)
    held.turn = nil
end

---Once a step, after the physics step.
---@param physics Physics
---@param dt number seconds
function GroundContactSystem:update(physics, dt)
    self.step = self.step + 1
    local step, budget = self.step, { BUDGET }
    local spheres = GroundSpheres.list
    for i = #spheres, 1, -1 do spheres[i] = nil end
    GroundSpheres.world = physics
    for i = #self.orphans, 1, -1 do
        if PlanetTerrain.pollGround(self.orphans[i]) ~= nil then table.remove(self.orphans, i) end
    end
    for _, kind in ipairs({ CelestialComponents.Planet, CelestialComponents.Moon }) do
        for entity in Registry:view(kind) do
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            local body = rbCmp and rbCmp:getRigidBody()
            if body then
                local held = self.bodies[entity.id]
                if not held or held.rb ~= body then
                    if held then self:drop(held) end
                    self.found = self.found + 1
                    held = { rb = body, ground = groundOf(entity, body), due = step,
                        turn = 1 + self.found % IDLE_STEPS }
                    local ground = held.ground
                    if ground then
                        -- Ground over a sea or lava level never lies below the sphere.
                        local dip = ground.floor < 0 and ground.relief or 0
                        held.sphere = { rb = body, x = 0, y = 0, z = 0, radius = ground.radius,
                            low = ground.radius * (1 - dip) }
                    end
                    self.bodies[entity.id] = held
                end
                held.seen = step
                local ground = held.ground
                if ground then
                    local center = body:getPos()
                    local sphere = held.sphere
                    sphere.x, sphere.y, sphere.z = center.x, center.y, center.z
                    spheres[#spheres + 1] = sphere
                    if #ground.pending > 0 then ground:update() end
                    if step >= held.due then
                        ground.frame = step
                        self:watch(held, physics, dt, budget)
                    end
                end
            end
        end
    end
    for id, held in pairs(self.bodies) do
        if held.seen ~= step then
            self:drop(held)
            self.bodies[id] = nil
        end
    end
end

return GroundContactSystem
