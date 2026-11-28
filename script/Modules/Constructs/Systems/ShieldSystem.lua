local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")

---Shields: a ship's shield (`DefenseComponent`) recharges at its rate once it has gone
---`RECHARGE_DELAY_S` without a hit, and a hit the shield takes lights a bubble stretched round the
---hull: a faint rim, a hot spot where it struck and a ring spreading from it, fading a moment after.
---The weapons report shield hits (`ShieldSystem:hit`); one render entity draws the bubbles.
---@class ShieldSystem
---@overload fun(self: ShieldSystem): ShieldSystem class internal
---@overload fun(): ShieldSystem class external
local ShieldSystem = Class("ShieldSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- Seconds without a hit before a shield recharges.
local RECHARGE_DELAY_S = 4
-- Seconds a hit shows on the bubble, and the hits it remembers.
local HIT_S, MAX_HITS = 1, 4
-- The bubble round the hull's box, in half extents (wider across than along, a hull being long).
local BUBBLE_ACROSS, BUBBLE_ALONG = 1.6, 1.2
local COLOR = { 0.35, 0.8, 1.6 }

local sphereMesh, shieldShader, DrawBlock
local system -- the instance, for the render callback

local function render(_, blendMode)
    if blendMode ~= BlendMode.Additive or not system then return end
    local now = Engine:getTime()
    local pass
    for id, hits in pairs(system.hits) do
        local ship = Registry:getEntityById(id)
        local rbc = ship and ship:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        local last = hits[#hits]
        if body and last and now - last.at < HIT_S then
            if not sphereMesh then
                sphereMesh = Primitive.IcoSphere(3, 1)
                shieldShader = Cache.Shader("wvp", "effect/shield_draw")
                DrawBlock = shieldShader:blockType("DrawBlock")
            end
            pass = pass or Renderer:currentPass()
            pass:setPipeline(Pipelines.get(shieldShader, Pipelines.Additive))
            local box = Box3f()
            body:getBoundingBoxLocal(box)
            local hx = (box.upperx - box.lowerx) / 2 * BUBBLE_ACROSS
            local hy = (box.uppery - box.lowery) / 2 * BUBBLE_ACROSS
            local hz = (box.upperz - box.lowerz) / 2 * BUBBLE_ALONG
            local local0 = Vec3f((box.lowerx + box.upperx) / 2, (box.lowery + box.uppery) / 2, (box.lowerz + box.upperz) / 2)
            local rot, pos = body:getRot(), body:getPos()
            local eye = require("Modules.Cameras.Managers.CameraManager"):getEye()
            local c = rot:mulV(local0)
            local cx, cy, cz = pos.x + c.x - eye.x, pos.y + c.y - eye.y, pos.z + c.z - eye.z
            local r, u, f = rot:getRight(), rot:getUp(), rot:getForward()
            -- The mesh's axes: right, up and back (+z is the tail), scaled to the bubble.
            local d = pass:alloc(DrawBlock)
            local m = d.mWorld
            m[0], m[1], m[2], m[3] = r.x * hx, r.y * hx, r.z * hx, 0
            m[4], m[5], m[6], m[7] = u.x * hy, u.y * hy, u.z * hy, 0
            m[8], m[9], m[10], m[11] = -f.x * hz, -f.y * hz, -f.z * hz, 0
            m[12], m[13], m[14], m[15] = cx, cy, cz, 1
            local user = d.drawUser
            user[0], user[1], user[2], user[3] = COLOR[1], COLOR[2], COLOR[3], 1 - (now - last.at) / HIT_S
            user[4], user[5], user[6], user[7] = cx, cy, cz, 0
            for k = 1, MAX_HITS do
                local hit = hits[#hits - k + 1]
                local base = 4 + k * 4
                if hit then
                    user[base], user[base + 1], user[base + 2], user[base + 3] = hit.dir.x, hit.dir.y, hit.dir.z, (now - hit.at) / HIT_S
                else
                    user[base], user[base + 1], user[base + 2], user[base + 3] = 0, 0, 1, 1
                end
            end
            pass:drawMesh(sphereMesh)
        end
    end
end

function ShieldSystem:registerVars()
    ---@type table<integer, table[]> Entity id -> its recent hits {dir (mesh axes), at}
    self.hits = {}
    ---@type table<integer, number> Entity id -> when its shield last took a hit
    self.lastHitAt = {}
    system = self
end

function ShieldSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---A shot struck a ship's shield at `position`: its recharge waits, and its bubble shows the hit.
---@param targetId integer|nil
---@param position Position|Vec3f|nil World
function ShieldSystem:hit(targetId, position)
    if not targetId then return end
    local now = Engine:getTime()
    self.lastHitAt[targetId] = now
    local ship = Registry:getEntityById(targetId)
    local rbc = ship and ship:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not body or not position then return end
    local p = body:getPos()
    local rot = body:getRot()
    -- The hit's direction from the hull's centre, in the hull's own axes (the mesh's: right, up, back).
    local dx, dy, dz = position.x - p.x, position.y - p.y, position.z - p.z
    local r, u, f = rot:getRight(), rot:getUp(), rot:getForward()
    local dir = Vec3f(dx * r.x + dy * r.y + dz * r.z, dx * u.x + dy * u.y + dz * u.z, -(dx * f.x + dy * f.y + dz * f.z))
    local hits = self.hits[targetId] or {}
    hits[#hits + 1] = { dir = dir, at = now }
    while #hits > MAX_HITS do table.remove(hits, 1) end
    self.hits[targetId] = hits
end

---Recharges the shields that have rested long enough, and forgets hits that have faded.
---@param data EventData
function ShieldSystem:onPreSim(data)
    local dt = data:deltaTime()
    if dt <= 0 then return end
    local now = Engine:getTime()
    for entity, defense in Registry:iterEntities(Constructs.Defense) do
        if defense:getMaxShield() > 0 and defense:getCurrentShield() < defense:getMaxShield()
            and now - (self.lastHitAt[entity.id] or -math.huge) >= RECHARGE_DELAY_S then
            defense:update(dt)
        end
    end
    for id, hits in pairs(self.hits) do
        if now - hits[#hits].at >= HIT_S then self.hits[id] = nil end
    end
end

---Keeps the render entity that draws the bubbles.
function ShieldSystem:onPreRender()
    if self.drawer and Registry:hasEntity(self.drawer) then return end
    self.drawer = Entity.Create("ShieldBubbles", Rendering.Render(render))
end

return ShieldSystem()
