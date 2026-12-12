local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local Salvage = require("Modules.Salvage.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")

---Engine plumes: every ship whose hull generator marked its nozzles' exhausts (in its generator
---record, `HullBuilder:exhaust`) shows a plume out of each, back along its tail, in its hull
---material's engine colour, as long and as bright as its forward thrust. The record's `plume` (its
---hull style's, `HullStyleDefs`) picks the drive's look (`Enums.PlumeType`) and stretches or narrows
---it; a hull without one burns chemical. Each plume is a glowing volume, ray-marched in a box round
---it (`effect/engine_plume_draw`) with as many steps as its size on screen asks. One render entity
---draws them all, additively, at the end of the alpha pass; plumes too small to see are skipped.
---Burnt hulks show none.
---@class EngineExhaustSystem
---@overload fun(self: EngineExhaustSystem): EngineExhaustSystem class internal
---@overload fun(): EngineExhaustSystem class external
local EngineExhaustSystem = Class("EngineExhaustSystem", function(self)
    -- The ship's plumes draw in a jump's lane too (`GameState.lane`).
    self.runsInLane = true
    self:registerEvents()
end)

-- A plume's length in nozzle radii, idle and at full thrust; its half width in nozzle radii.
local LENGTH_IDLE, LENGTH_FULL = 5, 36
local HALF_WIDTH = 2.0
-- Ray-march steps through a plume's volume: a far plume's fewest, a plume filling the view's most.
local MIN_STEPS, MAX_STEPS = 4, 16
-- Plumes whose nozzle covers less than this share of the distance to the eye are skipped.
local MIN_ANGULAR_SIZE = 0.0004
-- Colour for a hull without an engine colour (a legacy hull's material).
local DEFAULT_COLOR = { 0.45, 0.7, 1.0 }
-- The plume of a hull whose record names none.
local DEFAULT_PLUME = { type = Enums.PlumeType.Chemical }

local plumeMesh, plumeShader, DrawBlock

---The radius of a ship's largest nozzle (unscaled), kept in its generator record.
---@param meta table The generator record, with `exhausts`
---@return number
local function largestRadius(meta)
    local largest = meta.largestExhaust
    if not largest then
        largest = 0
        for _, e in ipairs(meta.exhausts) do largest = math.max(largest, e.radius) end
        meta.largestExhaust = largest
    end
    return largest
end

-- Drawn in the alpha pass, after its translucent meshes (`RenderCoreSystem`'s render fns come last
-- there), though additive: none of those meshes writes depth, so a ring or an atmosphere drawn after
-- a plume would paint over it even where the plume is in front.
local function render(_, blendMode)
    if blendMode ~= BlendMode.Alpha then return end
    if not plumeMesh then
        plumeMesh = Primitive.Cube()
        plumeShader = Cache.Shader("wvp", "effect/engine_plume_draw")
        DrawBlock = plumeShader:blockType("DrawBlock")
    end
    local eye = CameraManager:getEye()
    local now = Engine:getTime() % 1000
    local pass = nil
    -- A ship asleep (`DormantShipSystem`) has no flight controls and shows none; the view is a plain
    -- walk of the ships (no coroutine or table per ship).
    for ship, data in Registry:view(Constructs.ShipData) do
        local meta = ship:get(Constructs.ControlInput) and data:getGenerationMetadata()
        local exhausts = meta and meta.exhausts
        local rbc = exhausts and #exhausts > 0 and not ship:get(Salvage.Burnt) and ship:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        -- A ship whose largest nozzle is too small to see from here shows none: checked before anything else.
        local pos = body and body:getPos()
        local scale = body and body:getScale()
        local dx, dy, dz, distance
        if pos then
            dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
            distance = math.sqrt(dx * dx + dy * dy + dz * dz)
            if largestRadius(meta) * scale / math.max(distance, 1e-9) < MIN_ANGULAR_SIZE then body = nil end
        end
        if body then
            local input = ship:get(Constructs.ControlInput)
            local throttle = input and math.max(0, math.min(1, input:getThrustForward() or 0)) or 0
            local rot = body:getRot()
            local back = rot:mulV(Vec3f(0, 0, 1))
            local color = DEFAULT_COLOR
            local plume = meta.plume or DEFAULT_PLUME
            local lengthScale, widthScale = plume.length or 1, plume.width or 1
            local shipSeed = (tonumber(ship.id) or 0) * 0.618034 % 1 * 97
            local renderCmp = ship:get(Rendering.Render)
            local meshes = renderCmp and renderCmp:getMeshes()
            local material = meshes and meshes[1] and meshes[1].material
            if plume.color then
                color = plume.color
            elseif material and material.type and material.type.name == "ShipHull" then
                local e = material:params().engine
                color = { e.x, e.y, e.z }
            end
            for _, e in ipairs(exhausts) do
                local radius = e.radius * scale
                if radius / math.max(distance, 1e-9) >= MIN_ANGULAR_SIZE then
                    if not pass then
                        pass = Renderer:currentPass()
                        pass:setPipeline(Pipelines.get(plumeShader, Pipelines.Additive))
                    end
                    local length = radius * (LENGTH_IDLE + (LENGTH_FULL - LENGTH_IDLE) * throttle) * lengthScale
                    local o = rot:mulV(Vec3f(e.x * scale, e.y * scale, e.z * scale))
                    local half = length * 0.5
                    local width = radius * HALF_WIDTH * widthScale
                    local d = pass:alloc(DrawBlock)
                    local m = d.mWorld
                    -- The box round the plume (`Primitive.Cube`, -1..1): its z axis along the tail, its
                    -- centre half the plume out, its x and y across it, each scaled by its half size.
                    local ax, ay, az = 0, 1, 0
                    if math.abs(back.y) > 0.9 then ax, ay, az = 1, 0, 0 end
                    local rx, ry, rz = ay * back.z - az * back.y, az * back.x - ax * back.z, ax * back.y - ay * back.x
                    local rl = math.sqrt(rx * rx + ry * ry + rz * rz)
                    rx, ry, rz = rx / rl, ry / rl, rz / rl
                    local ux, uy, uz = back.y * rz - back.z * ry, back.z * rx - back.x * rz, back.x * ry - back.y * rx
                    m[0], m[1], m[2], m[3] = rx * width, ry * width, rz * width, 0
                    m[4], m[5], m[6], m[7] = ux * width, uy * width, uz * width, 0
                    m[8], m[9], m[10], m[11] = back.x * half, back.y * half, back.z * half, 0
                    m[12], m[13], m[14], m[15] = dx + o.x + back.x * half, dy + o.y + back.y * half, dz + o.z + back.z * half, 1
                    local user = d.drawUser
                    user[0], user[1], user[2], user[3] = color[1], color[2], color[3], throttle
                    user[4], user[5], user[6] = width, half, now
                    -- Ray-march steps by the plume's size on screen: a few for a far one.
                    local span = math.max(length, width * 2) / math.max(distance, 1e-9)
                    user[8], user[9], user[10] = plume.type, shipSeed, math.min(MAX_STEPS, math.ceil(MIN_STEPS + span * 30))
                    pass:drawMesh(plumeMesh)
                end
            end
        end
    end
end

function EngineExhaustSystem:registerEvents()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---Destroys the render entity that draws the plumes: the game ended (the next draw makes it again).
function EngineExhaustSystem:clear()
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
end

---Keeps the render entity that draws the plumes (a new scene's registry starts without it).
function EngineExhaustSystem:onPreRender()
    if self.drawer and Registry:hasEntity(self.drawer) then return end
    self.drawer = Entity.Create("EngineExhausts", Rendering.Render(render))
end

return EngineExhaustSystem()
