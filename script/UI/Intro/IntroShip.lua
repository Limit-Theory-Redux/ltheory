local Registry = require("Core.ECS.Registry")
local Constructs = require("Modules.Constructs.Components")
local ConstructManager = require("Modules.Constructs.Managers.ConstructManager")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local HullStyleDefs = require("Shared.Definitions.HullStyleDefs")
local JumpEvents = require("Shared.Helpers.JumpEvents")
local ShipKindDefs = require("Shared.Definitions.ShipKindDefs")

-- How far behind the camera the ship waits for its moment, in its radii.
local WAITS = 60
-- How long before its moment it is settled which ship flies, seconds.
local SETTLED = 0.6
-- How near the planet the jump ends, in the planet's radii from its middle.
local ENDS = 1.15
-- The drive's multiplier while it jumps (what its effects see).
local MULT = 2000

---@class IntroShipDesign
---@field name string
---@field seed integer
---@field config table its hull's, for the generator
---@field hull any its finished hull; nil until it is made

---@param kindName string of `ShipKindDefs`
---@param style table of `HullStyleDefs.styles`
---@param seed integer
---@return IntroShipDesign
local function design(kindName, style, seed)
    local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
    local kind = ShipKindDefs[kindName]
    local config = SpawnerSystem.hullConfigOf(kind, {})
    config.generation = HullStyleDefs.generationOf(style, kind.style or kind.name)
    config.isKinematic = true
    config.scale = SpawnerSystem.scaleOf(config, seed)
    return { name = style.name .. " " .. kind.name, seed = seed, config = config }
end

---Makes a design's hull, over frames in a task.
---@param made IntroShipDesign
local function prepare(made)
    local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
    made.hull = ShipGenerator:prepare(made.seed, Enums.ShipType.Fighter, made.config)
end

---The ship in the intro: it flies past the camera towards the planet, its drive spools up and it jumps
---there. Its kind, its style, its hull and its way are the seed's. The hull is made over frames while the
---intro runs, after a small one that is soon done and flies instead should the large one take too long.
---Nothing else in the menu's scene moves ships, so it is put in its place every frame, its way given from
---the camera.
---@class IntroShip
---@overload fun(self: IntroShip, world: Physics, rng: RNG): IntroShip class internal
---@overload fun(world: Physics, rng: RNG): IntroShip class external
local IntroShip = Class("IntroShip", function(self, world, rng)
    self.constructs = ConstructManager(Registry, world)
    local cfg = Config.render.intro.ship
    local kind = cfg.kinds[rng:getInt(1, #cfg.kinds)]
    local style = HullStyleDefs.styles[cfg.styles[rng:getInt(1, #cfg.styles)]]
    self.pass = cfg.passes[rng:getInt(1, #cfg.passes)]
    self.design = design(kind, style, rng:get31())
    self.understudy = kind ~= cfg.understudy and design(cfg.understudy, style, self.design.seed) or nil
    self.stage = "making"
    local picked, small = self.design, self.understudy
    self.task = FrameScheduler:spawn("intro ship", function()
        if small then prepare(small) end
        prepare(picked)
    end)
end)

---Builds the ship of a design from its finished hull.
---@private
---@param camera IntroCamera
---@param made IntroShipDesign
function IntroShip:build(camera, made)
    self.flown = made -- (held: the design's hull lasts while something holds it)
    local e, f = camera.eye, camera.forward
    made.config.position = Position(e.x - f.x, e.y - f.y, e.z - f.z)
    local ok, handle = pcall(self.constructs.createShip, self.constructs,
        { seed = made.seed, shipType = Enums.ShipType.Fighter, config = made.config })
    if not ok then
        Log.Warn("Intro: no ship: %s", tostring(handle))
        self.stage = "gone"
        return
    end
    self.handle = handle
    -- What a spawned ship gets from its spawner: without them it has no engine flames and no drive.
    local root = handle.root
    if not root:get(Constructs.TravelDrive) then root:add(Constructs.TravelDrive()) end
    if not root:get(Constructs.ControlInput) then root:add(Constructs.ControlInput()) end
    self.radius = handle.rigidBody:getBoundingRadius()
    self.stage = "waiting"
end

---Puts the ship at (x, y, z) from the camera's eye, its nose along (fx, fy, fz) and leaning `lean` radians
---to the left.
---@private
function IntroShip:place(camera, x, y, z, fx, fy, fz, lean)
    local e, r, u = camera.eye, camera.right, camera.up
    local c, s = math.cos(lean), math.sin(lean)
    local body = self.handle.rigidBody
    body:setPos(Position(e.x + x, e.y + y, e.z + z))
    body:setRot(Quat.FromLookUp(Vec3f(fx, fy, fz),
        Vec3f(u.x * c - r.x * s, u.y * c - r.y * s, u.z * c - r.z * s)))
end

---@private
---@param kind JumpEventKind
function IntroShip:report(kind)
    local body = self.handle.rigidBody
    JumpEvents:report(kind, self.handle.root, body:getPos(), body:getRot():getForward())
end

---The ship `t` seconds into the intro.
---@param t number
---@param camera IntroCamera as it is now
function IntroShip:update(t, camera)
    local cfg = Config.render.intro
    local at, ship = cfg.at, cfg.ship
    if self.stage == "making" then
        local small = self.understudy
        if self.design.hull and t < at.ship then
            self:build(camera, self.design)
        elseif t >= at.ship - SETTLED or self.task:isDone() then
            Log.Info("Intro: the hull of the %s was not ready in time", self.design.name)
            if small and small.hull and t < at.ship then self:build(camera, small) else self.stage = "gone" end
        end
    end
    if not self.handle then return end

    local R, U, F, P = camera.right, camera.up, camera.forward, camera.toPlanet
    if t < at.ship then
        local b = -WAITS * self.radius
        self:place(camera, F.x * b, F.y * b, F.z * b, F.x, F.y, F.z, 0)
        return
    end

    local drive = self.handle.root:get(Constructs.TravelDrive)
    local control = self.handle.root:get(Constructs.ControlInput)
    -- Its way past the camera: a curve from its first place, straight ahead, to its last, at the planet.
    local u = math.min(1, (t - at.ship) / (at.jump - at.ship))
    local v = 1 - u
    local a, b = (1 + 2 * u) * v * v, (3 - 2 * u) * u * u
    local m, n = u * v * v * ship.speed[1], -u * u * v * ship.speed[2]
    local da, dm, dn = -6 * u * v, v * (1 - 3 * u) * ship.speed[1], u * (3 * u - 2) * ship.speed[2]
    local from, to, size = self.pass.from, self.pass.to, self.radius
    local x, y, z = a * from[1] + b * to[1], a * from[2] + b * to[2], a * from[3] + b * to[3] + m
    local dx, dy, dz = da * (from[1] - to[1]), da * (from[2] - to[2]), da * (from[3] - to[3]) + dm
    local wx, wy, wz = R.x * x + U.x * y + F.x * z + P.x * n, R.y * x + U.y * y + F.y * z + P.y * n,
        R.z * x + U.z * y + F.z * z + P.z * n
    local hx, hy, hz = R.x * dx + U.x * dy + F.x * dz + P.x * dn, R.y * dx + U.y * dy + F.y * dz + P.y * dn,
        R.z * dx + U.z * dy + F.z * dz + P.z * dn
    local l = 1 / math.sqrt(hx * hx + hy * hy + hz * hz)
    hx, hy, hz, wx, wy, wz = hx * l, hy * l, hz * l, wx * size, wy * size, wz * size
    if t >= at.jump then
        -- Straight to the planet, slow off the mark and then in a flash.
        hx, hy, hz = P.x, P.y, P.z
        local way = camera.distance - ENDS * camera.planet.radius
        local k = math.min(1, (t - at.jump) / (at.arrive - at.jump))
        local s = way * (math.exp(ship.snap * k) - 1) / (math.exp(ship.snap) - 1)
        wx, wy, wz = wx + hx * s, wy + hy * s, wz + hz * s
    end
    self:place(camera, wx, wy, wz, hx, hy, hz, math.rad(self.pass.bank) * math.sin(math.pi * u))

    control:setThrustForward(t < at.spool and 0.6 or 1)
    if self.stage == "waiting" and t >= at.spool then
        self.stage = "charging"
        drive:setState("charging")
        self:report(JumpEvents.Spool)
    end
    if self.stage == "charging" then
        local k = math.min(1, (t - at.spool) / (at.jump - at.spool))
        drive:setChargeTime(k * Config.game.travelDrive.chargeRequired)
        if t >= at.jump then
            self.stage = "jumping"
            drive:setState("active")
            drive:setCurrentMult(MULT)
            self:report(JumpEvents.Depart)
        end
    end
    if self.stage == "jumping" and t >= at.arrive then
        self.stage = "arrived"
        self:report(JumpEvents.Arrive)
        drive:setState("idle")
    end
end

---Takes the ship out of the scene. A hull still being made is made to its end, and let go.
function IntroShip:destroy()
    self.stage = "gone"
    if self.handle then self.constructs:destroy(self.handle) end
    self.handle, self.flown = nil, nil
end

return IntroShip
