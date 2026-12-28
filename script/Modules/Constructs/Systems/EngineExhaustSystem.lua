local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local Salvage = require("Modules.Salvage.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local BoostCharge = require("Modules.Constructs.Managers.BoostCharge")
local InstanceList = require("Render.InstanceList")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local HullCut = require("Shared.Rendering.HullCut")

---Engine plumes: every ship whose hull generator marked its nozzles' exhausts (in its generator
---record, `HullBuilder:exhaust`) shows a plume out of each, back along its tail, in its hull
---material's engine colour, as long and as bright as its forward thrust: next to nothing without any,
---and longer, brighter and hotter still with its boost. The record's `plume` (its
---hull style's, `HullStyleDefs`) picks the drive's look (`Enums.PlumeType`) and stretches or narrows
---it; a hull without one burns chemical. Each plume is a glowing volume, sampled along each pixel's ray
---(`effect/engine_plume_draw`) as often as its size on screen asks; a nozzle seen from behind shows a
---faint lens flare (`effect/engine_flare`), stronger with its throttle. One render entity draws all of
---them in two instanced draws, additively, at the end of the alpha pass; plumes too small to see are
---skipped. Burnt hulks show none, nor does a nozzle that went through an opening (`HullCut`); a plume ends at its
---plane.
---@class EngineExhaustSystem
---@overload fun(self: EngineExhaustSystem): EngineExhaustSystem class internal
---@overload fun(): EngineExhaustSystem class external
local EngineExhaustSystem = Class("EngineExhaustSystem", function(self)
    -- The ship's plumes draw in a jump's lane too (`GameState.lane`).
    self.runsInLane = true
    -- How hard each ship's engines burn as they are drawn (`burnOf`).
    ---@type table<ControlInputComponent, { power: number, boost: number, at: number }>
    self.burns = setmetatable({}, { __mode = "k" })
    -- Seconds drawn: still while the game is paused, on while a jump holds the simulation.
    self.time = 0
    self:registerEvents()
end)

-- A plume's length in nozzle radii without thrust, at full thrust and at full boost; its half width at the
-- nozzle in nozzle radii.
local LENGTH_IDLE, LENGTH_FULL, LENGTH_BOOST = 1.5, 26, 48
-- Its brightness likewise (shares of the brightest).
local BRIGHT_IDLE, BRIGHT_FULL, BRIGHT_BOOST = 0.03, 0.7, 1
-- The least the engines burn while the travel drive carries the ship, which takes no thrust.
local DRIVE_POWER = 0.14
-- Seconds the flame takes to follow the controls: it catches faster than it dies down.
local CATCH_S, DIE_S = 0.1, 0.3
local NOZZLE_WIDTH = 0.95
-- How fast it opens, by the drive's type: its half width's growth over its length. Gas leaving a nozzle
-- into empty space spreads wide, burnt fuel the most; ions leave nearly parallel.
local OPENING = {
    [Enums.PlumeType.Chemical] = 0.20,
    [Enums.PlumeType.Ion] = 0.055,
    [Enums.PlumeType.Fusion] = 0.12,
    [Enums.PlumeType.Bio] = 0.17,
    [Enums.PlumeType.Afterburner] = 0.26,
    [Enums.PlumeType.Pulse] = 0.18,
}
-- Samples along a pixel's ray through a plume: a far plume's fewest, a plume filling the view's most.
local MIN_SAMPLES, MAX_SAMPLES = 4, 9
-- A lens flare's glow radius and its streak's half length, in nozzle radii, and its brightness at full
-- thrust with the nozzle seen from straight behind.
local FLARE_RADIUS, FLARE_STREAK, FLARE_BRIGHT = 4, 16, 0.3
-- Nozzles smaller than this share of the distance to the eye show no flare, and those above twice it
-- all of it.
local FLARE_ANGULAR_SIZE = 0.0015
-- Plumes whose nozzle covers less than this share of the distance to the eye are skipped.
local MIN_ANGULAR_SIZE = 0.0004
-- Colour for a hull without an engine colour (a legacy hull's material).
local DEFAULT_COLOR = { 0.45, 0.7, 1.0 }
-- The plume of a hull whose record names none.
local DEFAULT_PLUME = { type = Enums.PlumeType.Chemical }

local system -- the instance, for the render callback
local quadMesh, plumeShader, flareShader
local plumeList, flareList = InstanceList(), InstanceList()

-- A ship's place, its turn, the way out of its nozzles, and a nozzle's place on the hull and from the ship's middle
-- in the world, for one ship at a time.
local shipPos, shipRot, back, onHull, offset = Position(), Quat(), Vec3f(), Vec3f(), Vec3f()
local AFT = Vec3f(0, 0, 1)

---How hard a ship's engines burn now: its forward thrust and the boost it gets on it (`ShipFlightSystem`), followed
---within moments, so a plume grows and dies down rather than jumps.
---@param ship Entity
---@param input ControlInputComponent
---@param now number Seconds
---@return number power 0..1
---@return number boost 0..1
function EngineExhaustSystem:burnOf(ship, input, now)
    local thrust = Math.Clamp01(input:getThrustForward() or 0)
    local boost = thrust * Math.Clamp01(input:getBoost() or 0)
    if boost > 0 then boost = boost * BoostCharge.shareOf(ship) end
    local drive = ship:get(Constructs.TravelDrive)
    if drive and drive:isActive() then thrust, boost = math.max(thrust, DRIVE_POWER), 0 end
    local burn = self.burns[input]
    if not burn then
        burn = { power = thrust, boost = boost, at = now }
        self.burns[input] = burn
        return thrust, boost
    end
    local dt = math.max(0, now - burn.at)
    burn.at = now
    burn.power = burn.power + (thrust - burn.power) * (1 - math.exp(-dt / (thrust > burn.power and CATCH_S or DIE_S)))
    burn.boost = burn.boost + (boost - burn.boost) * (1 - math.exp(-dt / (boost > burn.boost and CATCH_S or DIE_S)))
    return burn.power, burn.boost
end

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
    if not quadMesh then
        quadMesh = Primitive.Billboard(-1, -1, 1, 1)
        plumeShader = Cache.Shader("billboard/plume", "effect/engine_plume_draw")
        flareShader = Cache.Shader("billboard/engine_flare", "effect/engine_flare")
    end
    local eye = CameraManager:getEye()
    local now = system.time
    plumeList:reset()
    flareList:reset()
    -- A ship asleep (`DormantShipSystem`) has no flight controls and shows none; the view is a plain
    -- walk of the ships (no coroutine or table per ship).
    for ship, data in Registry:view(Constructs.ShipData) do
        local meta = ship:get(Constructs.ControlInput) and data:getGenerationMetadata()
        local exhausts = meta and meta.exhausts
        local rbc = exhausts and #exhausts > 0 and not ship:get(Salvage.Burnt) and ship:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        -- A ship whose largest nozzle is too small to see from here shows none: checked before anything else.
        local pos = body and body:getPos(shipPos)
        local scale = body and body:getScale()
        local dx, dy, dz, distance
        if pos then
            dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
            distance = math.sqrt(dx * dx + dy * dy + dz * dz)
            if largestRadius(meta) * scale / math.max(distance, 1e-9) < MIN_ANGULAR_SIZE then body = nil end
        end
        if body then
            local input = ship:get(Constructs.ControlInput)
            local power, boost = system:burnOf(ship, input, now)
            local lengthNow = LENGTH_IDLE + (LENGTH_FULL - LENGTH_IDLE) * power + (LENGTH_BOOST - LENGTH_FULL) * boost
            local bright = BRIGHT_IDLE + (BRIGHT_FULL - BRIGHT_IDLE) * power + (BRIGHT_BOOST - BRIGHT_FULL) * boost
            local plume = meta.plume or DEFAULT_PLUME
            local lengthScale, widthScale = plume.length or 1, plume.width or 1
            -- Behind the eye, with its longest plume and its flares.
            local reach = largestRadius(meta) * scale
                * (lengthNow * lengthScale * (1 + (OPENING[plume.type] or 0.2) * widthScale) + 2 * FLARE_STREAK)
            if CameraManager:isBehind(dx, dy, dz, 1.5 * body:getBoundingRadius() + reach) then goto continue end
            local rot = body:getRot(shipRot)
            rot:mulV(AFT, back)
            local red, green, blue = DEFAULT_COLOR[1], DEFAULT_COLOR[2], DEFAULT_COLOR[3]
            local shipSeed = (tonumber(ship.id) or 0) * 0.618034 % 1 * 97
            local renderCmp = ship:get(Rendering.Render)
            local meshes = renderCmp and renderCmp:getMeshes()
            local material = meshes and meshes[1] and meshes[1].material
            if plume.color then
                red, green, blue = plume.color[1], plume.color[2], plume.color[3]
            elseif material and material.type and material.type.name == "ShipHull" then
                local e = material:params().engine
                red, green, blue = e.x, e.y, e.z
            end
            -- How far the eye stands behind the ship: a nozzle's glow is seen from there.
            local behind = -(dx * back.x + dy * back.y + dz * back.z) / math.max(distance, 1e-9)
            local flare = math.max(0, math.min(1, (behind + 0.2) / 1.2)) * power * bright
            local cut = HullCut.of(ship.id)
            local plane = cut and HullCut.distance(cut, eye) or 0
            -- How fast a plume nears the plane that cuts the ship.
            local nears = cut and -(back.x * cut.normal.x + back.y * cut.normal.y + back.z * cut.normal.z) or 0
            for _, e in ipairs(exhausts) do
                local radius = e.radius * scale
                local angular = radius / math.max(distance, 1e-9)
                local o = nil
                if angular >= MIN_ANGULAR_SIZE then
                    onHull.x, onHull.y, onHull.z = e.x * scale, e.y * scale, e.z * scale
                    o = rot:mulV(onHull, offset)
                end
                -- How far in front of the plane the nozzle is.
                local before = o and cut and (dx + o.x) * cut.normal.x + (dy + o.y) * cut.normal.y
                    + (dz + o.z) * cut.normal.z - plane or math.huge
                if o and before > 0 then
                    local length = radius * lengthNow * lengthScale
                    if nears > 0 then length = math.min(length, before / nears) end
                    local nozzle = radius * NOZZLE_WIDTH
                    local width = nozzle + length * (OPENING[plume.type] or 0.2) * widthScale
                    local x, y, z = dx + o.x, dy + o.y, dz + o.z
                    -- vertex/billboard/plume: the nozzle and type, the way out and length, the look.
                    local m, tint = plumeList:add()
                    m[0], m[1], m[2], m[3] = x, y, z, plume.type
                    m[4], m[5], m[6], m[7] = back.x, back.y, back.z, length
                    local span = math.max(length, width * 2) / math.max(distance, 1e-9)
                    m[8], m[9], m[10] = width, shipSeed, bright
                    m[11] = math.min(MAX_SAMPLES, math.ceil(MIN_SAMPLES + span * 12))
                    m[12], m[13] = nozzle / width, boost
                    tint[0], tint[1], tint[2] = red, green, blue
                    local shown = flare * math.min(1, angular / FLARE_ANGULAR_SIZE - 1)
                    if shown > 0.02 then
                        -- vertex/billboard/engine_flare: the nozzle and glow, the streak and brightness.
                        local f, fTint = flareList:add()
                        f[0], f[1], f[2], f[3] = x, y, z, radius * FLARE_RADIUS
                        f[4], f[5] = radius * FLARE_STREAK, shown * FLARE_BRIGHT
                        fTint[0], fTint[1], fTint[2] = red, green, blue
                    end
                end
            end
        end
        ::continue::
    end
    if plumeList.count == 0 then return end
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(plumeShader, Pipelines.Additive))
    plumeList:draw(pass, quadMesh)
    if flareList.count > 0 then
        pass:setPipeline(Pipelines.get(flareShader, Pipelines.Additive))
        flareList:draw(pass, quadMesh)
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

---Keeps the render entity that draws the plumes (a new scene's registry starts without it), and their time.
---@param e EventData
function EngineExhaustSystem:onPreRender(e)
    if not GameState.paused then self.time = self.time + e:deltaTime() end
    if self.drawer and Registry:hasEntity(self.drawer) then return end
    system = self
    self.drawer = Entity.Create("EngineExhausts", Rendering.Render(render, { BlendMode.Alpha }))
end

return EngineExhaustSystem()
