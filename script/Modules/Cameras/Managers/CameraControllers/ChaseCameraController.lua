local CameraController = require("Modules.Cameras.Managers").CameraController
local PhysicsComponents = require("Modules.Physics.Components")
local FlightProfileComponent = require("Modules.Constructs.Components").FlightProfile
local Follow = require("Shared.Helpers.Follow")

--- Chase camera — follows behind the ship, smoothly interpolating its offset from the ship.
--- The offset stretches with the ship's speed, up to `1 + maxLag` times the rest distance.
--- Design: doc/script/cameras.md
---@class ChaseCameraController : CameraController
---@overload fun(entity: Entity, config?: table): ChaseCameraController
local ChaseCameraController = Subclass("ChaseCameraController", CameraController, function(self, entity, config)
    self:initController(entity)

    config = config or {}

    self.target    = nil
    -- Position behind the ship (local space; its height comes from `shipBelow`, not from y).
    self.posRel    = config.posRel or Vec3f(0, 0, -10)
    -- Where the ship sits on the screen: this share of half the screen's height below its middle,
    -- as a chase view frames it, so more of what lies ahead shows above it. The camera looks along
    -- the ship's heading and sits that much above it, so the heading is the screen's middle, where
    -- the steering's rest point and the reticle are.
    self.shipBelow = config.shipBelow or 0.2
    self.radius    = config.radius or 1.0                     -- Zoom multiplier
    self.radiusT   = self.radius
    self.minRadius = config.minRadius or 0.5
    self.maxRadius = config.maxRadius or 10.0
    self.zoomSpeed = config.zoomSpeed or 0.1
    -- Speed trail: the offset grows by up to `maxLag` times the rest distance, on a log curve of
    -- the speed between the reference and top speeds (both multiples of the profile's max speed).
    self.maxLag              = config.maxLag or 1.5
    self.trailReferenceRatio = config.trailReferenceRatio or 0.1
    self.trailTopSpeedRatio  = config.trailTopSpeedRatio
    assert(self.trailTopSpeedRatio and self.trailTopSpeedRatio > self.trailReferenceRatio,
        "ChaseCameraController: trailTopSpeedRatio must be above trailReferenceRatio")

    -- How fast the camera's offset and turn close on the ship's, a second (`Follow`): in a steady turn
    -- the view is 1 / rate seconds behind the ship. High enough that it turns with the ship, not after it.
    self.followRate = config.followRate or 40

    -- Where the smoothed offset from the ship and rotation are going, and what they are
    self.posT   = Position(0, 0, 0)
    self.offsetT = Vec3f(0, 0, 0)
    self.rotT   = Quat.Identity()
    self.offsetSmooth = Vec3f(0, 0, 0)
    self.rotSmooth = Quat.Identity()
    self.initialized = false
end)

local function finite(x)
    return x == x and x ~= math.huge and x ~= -math.huge
end

--- The trail's share of the rest distance at `speed`: 0 at rest, `maxLag` at `topSpeed` and above,
--- logarithmic in between so that speeds decades apart stay distinguishable.
---@param speed number Game units per second, >= 0
---@param referenceSpeed number > 0
---@param topSpeed number > referenceSpeed
---@param maxLag number
---@return number
local function trailShare(speed, referenceSpeed, topSpeed, maxLag)
    local share = math.log(1 + speed / referenceSpeed) / math.log(1 + topSpeed / referenceSpeed)
    return maxLag * math.min(share, 1)
end

-- Seconds the trail takes to go back to the speed's once it is let go (`holdTrail(nil)`).
local TRAIL_RELEASE_S = 1.2

---Holds the speed trail at `share` of the rest distance (as `trailShare` gives it), whatever the ship's
---speed, or lets it follow the speed again (nil), easing over to it from where it was held. The trail
---it last had is `trail`.
---@param share number|nil
function ChaseCameraController:holdTrail(share)
    if share == nil and self.trailHeld then
        self.trailFrom, self.trailEase = self.trailHeld, 0
    end
    self.trailHeld = share
end

---@param target Entity
function ChaseCameraController:setTarget(target)
    self.target = target
    self.initialized = false
end

function ChaseCameraController:modRadius(scrollDelta)
    -- Exponential zoom: each scroll tick multiplies radius by a fixed factor
    -- Feels proportional at all distances
    local factor = math.exp(-scrollDelta * self.zoomSpeed)
    self.radiusT = Math.Clamp(self.radiusT * factor, self.minRadius, self.maxRadius)
end

function ChaseCameraController:onInput(dt)
    if not self.enabled or not Window:isFocused() then return end

    -- Zoom with mouse wheel, unless something else has it (the travel drive's throttle, `wheelTaken`)
    if self.wheelTaken then return end
    local scroll = Input:mouse():value(MouseControl.ScrollY)
    if math.abs(scroll) > 0.001 then
        self:modRadius(scroll)
    end
end

function ChaseCameraController:onPreRender(dt)
    if not self.enabled or not self.target then return end

    -- Smooth radius
    local f = 1.0 - math.exp(-8.0 * dt)
    self.radius = self.radius + (self.radiusT - self.radius) * f

    -- Get ship rigid body
    local rbCmp = self.target:get(PhysicsComponents.RigidBody)
    if not rbCmp then return end
    local rb = rbCmp:getRigidBody()
    if not rb then return end

    local shipPos = rb:getPos()
    local shipRot = rb:getRot()
    local shipFwd = shipRot:getForward()
    local shipRt  = shipRot:getRight()
    local shipUp  = shipRot:getUp()
    -- Scale relative position by ship radius and zoom. The camera
    -- distance is proportional to the target's actual radius (same
    -- convention as the benchmark's body zoom: dist = radius * factor),
    -- so a 50m fighter and a 500m cruiser both sit at the same multiple
    -- of their own size. A floor of 1 GU would treat every small ship as
    -- a 1 GU object and push the camera hundreds of ship-lengths away.
    local shipRadius = math.max(rb:getBoundingRadius(), 1e-4)
    local maxSpeed = FlightProfileComponent.ProfileOf(self.target).maxSpeed
    local trail = self.trailHeld or trailShare(rb:getSpeed(), maxSpeed * self.trailReferenceRatio,
        maxSpeed * self.trailTopSpeedRatio, self.maxLag)
    if not self.trailHeld and self.trailFrom then
        self.trailEase = math.min(1, self.trailEase + dt / TRAIL_RELEASE_S)
        local e = self.trailEase * self.trailEase * (3 - 2 * self.trailEase)
        trail = self.trailFrom + (trail - self.trailFrom) * e
        if self.trailEase >= 1 then self.trailFrom = nil end
    end
    self.trail = trail
    local scale = 0.25 * self.radius * shipRadius * (1 + trail)
    local pr = self.posRel

    -- The camera looks along the ship's heading, from behind it and above it by as much as puts
    -- the ship `shipBelow` of half the screen's height below its middle, whatever the field of
    -- view. The Panini projection draws the middle of the view larger by its crop: the camera sits
    -- that much higher.
    local CameraManager = require("Modules.Cameras.Managers.CameraManager")
    local tanHalf = math.tan(math.rad(CameraManager:getFov()) * 0.5)
    local panini = CameraManager:getPanini()
    local back = math.max(-pr.z, 0)
    local up = back * self.shipBelow * tanHalf * (panini and panini.scale or 1)
    local offsetT = Vec3f(
        (shipRt.x * pr.x + shipUp.x * up + shipFwd.x * pr.z) * scale,
        (shipRt.y * pr.x + shipUp.y * up + shipFwd.y * pr.z) * scale,
        (shipRt.z * pr.x + shipUp.z * up + shipFwd.z * pr.z) * scale
    )
    -- A ship whose state isn't a number (NaN or infinite rotation, speed or size) would give a
    -- camera that isn't one either: the camera keeps its last view, and says once what wasn't.
    if not (finite(offsetT.x) and finite(offsetT.y) and finite(offsetT.z) and finite(shipFwd.x)
            and finite(shipFwd.y) and finite(shipFwd.z) and finite(shipUp.x) and finite(shipUp.y)
            and finite(shipUp.z)) then
        if not self.warnedNaN then
            self.warnedNaN = true
            Log.Warn("ChaseCameraController: %s's state isn't a number (forward %s, up %s, speed %s, radius %s, "
                .. "trail %s, zoom %s, fov %s); the camera keeps its last view", tostring(self.target),
                tostring(shipFwd), tostring(shipUp), tostring(rb:getSpeed()), tostring(shipRadius), tostring(trail),
                tostring(self.radius), tostring(CameraManager:getFov()))
        end
        return
    end
    self.posT = Position(shipPos.x + offsetT.x, shipPos.y + offsetT.y, shipPos.z + offsetT.z)
    local rotFrom, offsetFrom = self.rotT, self.offsetT
    self.rotT, self.offsetT = Quat.FromLook(shipFwd, shipUp), offsetT

    -- The offset from the ship is smoothed, not the world position: a smoothed world position trails a
    -- moving ship by speed / rate.
    if not self.initialized then
        self.offsetSmooth = offsetT
        self.rotSmooth = self.rotT
        self.initialized = true
    else
        local was, from, to = Follow.shares(self.followRate, dt)
        local o = self.offsetSmooth
        self.offsetSmooth = Vec3f(
            o.x * was + offsetFrom.x * from + offsetT.x * to,
            o.y * was + offsetFrom.y * from + offsetT.y * to,
            o.z * was + offsetFrom.z * from + offsetT.z * to
        )
        self.rotSmooth = Follow.rotation(self.rotSmooth, rotFrom, self.rotT, self.followRate, dt)
    end

    -- Set camera transform directly
    local o = self.offsetSmooth
    self.transform:setPos(Position(shipPos.x + o.x, shipPos.y + o.y, shipPos.z + o.z))
    self.transform:setRot(self.rotSmooth)
end

return ChaseCameraController
