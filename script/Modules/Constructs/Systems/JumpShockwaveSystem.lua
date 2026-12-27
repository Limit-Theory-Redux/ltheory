local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Constructs = require("Modules.Constructs.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local JumpEvents = require("Shared.Helpers.JumpEvents")

---The arrival's shockwave (Config.render.travelFx.shockwave): a flown ship dropping out of its drive
---pushes the ships near it away, harder the nearer they are, and their flight answers the shove as
---it would any (the shock rocks them; their pilots steer back). The player's camera jolts if the
---player is near. Only arrivals are looked at, one neighbour query each, so its cost is per jump,
---never per ship; a virtual ship's arrival happens far from anyone and pushes nothing.
---@class JumpShockwaveSystem
---@overload fun(self: JumpShockwaveSystem): JumpShockwaveSystem class internal
---@overload fun(): JumpShockwaveSystem class external
local JumpShockwaveSystem = Class("JumpShockwaveSystem", function(self)
    ---@type { body: RigidBody, entity: Entity, fx: number, fy: number, fz: number, left: number }[]
    self.pushes = {}
    self:registerEvents()
end)

function JumpShockwaveSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    JumpEvents:subscribe(function(kind, ship, pos, _, virtual)
        if kind == JumpEvents.Arrive and not virtual then self:onArrive(ship, pos) end
    end)
end

---Pushes the ships round an arrival away from it, and jolts the player's camera.
---@param ship Entity The arriving ship
---@param pos Position Where it dropped out
function JumpShockwaveSystem:onArrive(ship, pos)
    local cfg = Config.render.travelFx.shockwave
    local rbc = Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
    if not rbc then return end
    local radius = cfg.radius * rbc:getRadius()

    local Nav, WingDrive = require("Modules.Navigation"), require("Modules.Navigation.Systems.WingDrive")
    local ok, neighbours = pcall(Nav.neighbours, ship, radius, function(entity)
        -- A wing drops out as one: its ships don't push each other off their slots.
        return entity:get(Constructs.ControlInput) ~= nil and not WingDrive.together(ship, entity)
    end)
    if ok then
        for _, n in ipairs(neighbours) do
            local body = n.entity:get(Physics.RigidBody):getRigidBody()
            local p = body:getPos()
            local dx, dy, dz = p.x - pos.x, p.y - pos.y, p.z - pos.z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if d > 1e-6 then
                -- The speed it is given, spread over `time` as a force. A ship heavier than the one that arrives gets
                -- as much less of it.
                local dv = cfg.speed * rbc:getRadius() * math.max(0, 1 - d / radius)
                local f = math.min(body:getMass(), rbc:getRigidBody():getMass()) * dv / cfg.time / d
                self.pushes[#self.pushes + 1] = { body = body, entity = n.entity, fx = dx * f, fy = dy * f, fz = dz * f, left = cfg.time }
            end
        end
    end

    -- The player feels it: a jolt by how near the eye is (none while there is no eye yet: a new game
    -- still being built behind the loading screen).
    if not CameraManager:getActiveCameraEntity() then return end
    local eye = CameraManager:getEye()
    local ex, ey, ez = eye.x - pos.x, eye.y - pos.y, eye.z - pos.z
    local reach = 3 * radius
    local felt = 1 - math.sqrt(ex * ex + ey * ey + ez * ez) / reach
    if felt > 0 then CameraManager:getShake():addTrauma(cfg.shake * felt * felt) end
end

---Applies the pushes still running; the physics step after this one moves the ships by them.
---@param e EventData
function JumpShockwaveSystem:onPreSim(e)
    local dt = e:deltaTime()
    local pushes = self.pushes
    if #pushes == 0 or dt <= 0 then return end
    for i = #pushes, 1, -1 do
        local push = pushes[i]
        if not Registry:hasEntity(push.entity) or push.left <= 0 then
            table.remove(pushes, i)
        else
            -- The last step of a push gives only what is left of it.
            local share = math.min(dt, push.left) / dt
            push.body:applyForce(Vec3f(push.fx * share, push.fy * share, push.fz * share))
            push.left = push.left - dt
        end
    end
end

return JumpShockwaveSystem()
