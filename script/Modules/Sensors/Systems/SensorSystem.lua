local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local SensorComponents    = require("Modules.Sensors.Components")
local SensorModel         = require("Modules.Sensors.SensorModel")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

--- SensorSystem: runs every `Sensor` against every `SensorSignature`.
---
--- Each update, for each sensor: places every signature relative to the
--- sensor's entity (in real metres). A few times a second
--- (`Config.game.sensors.evaluateEvery`), and at once on a pulse, a new
--- target or a contact come or gone, it fires a requested pulse, evaluates
--- the sensor model and moves its state on by the time since (echoes fade,
--- scans read, heat). Ships' heat follows their activity every update, for
--- all sensors alike.
---
--- A sensor sees each signature through a view of its own (its `pos` and the
--- signature's `entity`), kept for as long as the signature exists, so pulse
--- echoes, scan reads and the memory of it stay with it from one update to the
--- next. A signature that is gone is forgotten.
---
--- A view also keeps where the object is in the world (`world`, game units),
--- where the sensor last had it as a contact (`seenAt`), and that place
--- relative to the sensor now (`lastPos`, metres): a contact it loses stays
--- where it was last seen.
---@class (exact) SensorSystem
local SensorSystem = {}

-- Module-level scratch list and entry pool for `SensorSystem:update`, reused tick to tick.
---@type { entity: Entity, signature: SensorSignatureComponent, pos: Position }[]
local signaturePool = {}
---@type { entity: Entity, signature: SensorSignatureComponent, pos: Position }[]
local signaturesScratch = {}

--- The position of an entity: its rigid body's, or its transform's.
---@param entity Entity
---@return Position|nil
function SensorSystem:positionOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then return rb:getPos() end
    local transform = entity:get(PhysicsComponents.Transform)
    return transform and transform:getPos() or nil
end

--- The radius of an entity in real metres: its rigid body's bounding radius
--- (with its parts), or its transform's scale.
---@param entity Entity
---@return number
function SensorSystem:radiusOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    local r = rb and rb:getBoundingRadiusCompound()
    if not (r and r > 0) then
        local transform = entity:get(PhysicsComponents.Transform)
        r = transform and transform:getScale() or 0
    end
    return r / UniverseScaleConfig.globalScale
end

---@param dt number seconds
function SensorSystem:update(dt)
    local count = 0
    for entity, signature in Registry:view(SensorComponents.SensorSignature) do
        ---@cast signature SensorSignatureComponent
        if signature:getRadius() == nil then
            signature:setRadius(self:radiusOf(entity))
        end
        SensorModel.stepObjectHeat(signature:getObject(), dt)
        local pos = self:positionOf(entity)
        if pos then
            count = count + 1
            local entry = signaturePool[count]
            if not entry then
                entry = { entity = entity, signature = signature, pos = pos }
                signaturePool[count] = entry
            else
                entry.entity = entity
                entry.signature = signature
                entry.pos = pos
            end
            signaturesScratch[count] = entry
        end
    end
    for i = #signaturesScratch, count + 1, -1 do
        signaturesScratch[i] = nil
    end

    for entity, sensor in Registry:view(SensorComponents.Sensor) do
        ---@cast sensor SensorComponent
        self:updateSensor(entity, sensor, signaturesScratch, dt)
    end

    -- Clear references so destroyed entities are not retained between ticks.
    for i = count, 1, -1 do
        local entry = signaturesScratch[i]
        if entry then
            rawset(entry, "entity", nil)
            rawset(entry, "signature", nil)
            rawset(entry, "pos", nil)
        end
        signaturesScratch[i] = nil
    end
end

--- How often a sensor evaluates what it hears (seconds); in between, only
--- where its contacts are moves on. A pulse, a target changed, or a contact
--- that comes or goes evaluates at once.
local function evaluateEvery()
    local cfg = Config.game.sensors
    return cfg and cfg.evaluateEvery or 0.25
end

---@param entity Entity the sensor's
---@param sensor SensorComponent
---@param signatures { entity: Entity, signature: SensorSignatureComponent, pos: Position }[]
---@param dt number
function SensorSystem:updateSensor(entity, sensor, signatures, dt)
    local origin = self:positionOf(entity)
    if not origin then return end
    local state = sensor:getState()
    local toMetres = 1 / UniverseScaleConfig.globalScale

    local objects = state.objects
    if not objects then
        objects = {}
        state.objects = objects
    end
    local seen = sensor._seen
    if not seen then
        seen = {}
        sensor._seen = seen
    else
        for k in pairs(seen) do
            seen[k] = nil
        end
    end

    local objectCount = 0
    local changed = false
    for _, s in ipairs(signatures) do
        if s.entity.id ~= entity.id then
            local view = sensor:getView(s.signature)
            if not view then
                view = SensorModel.viewOf(s.signature:getObject(), { x = 0, y = 0, z = 0 })
                view.entity = s.entity
                sensor:setView(s.signature, view)
                changed = true
            end
            view.pos.x = (s.pos.x - origin.x) * toMetres
            view.pos.y = (s.pos.y - origin.y) * toMetres
            view.pos.z = (s.pos.z - origin.z) * toMetres
            view.world = s.pos
            objectCount = objectCount + 1
            objects[objectCount] = view
            seen[view] = true
        end
    end
    for i = #objects, objectCount + 1, -1 do
        objects[i] = nil
    end
    for signature, view in pairs(sensor:getViews()) do
        if not seen[view] then
            SensorModel.forget(state, view)
            sensor:setView(signature, nil)
            changed = true
        end
    end
    for k in pairs(seen) do
        seen[k] = nil
    end
    state.objects = objects

    -- The model, a few times a second, with the time since it last ran
    sensor.pendingDt = (sensor.pendingDt or 0) + dt
    local pulse = sensor:isPulseRequested()
    local retarget = state.target ~= sensor.evaluatedTarget
    if pulse or changed or retarget or not sensor:getReadings() or sensor.pendingDt >= evaluateEvery() then
        if pulse then
            SensorModel.firePulse(state)
            sensor:clearPulseRequest()
        end
        local readings = SensorModel.evaluate(state)
        SensorModel.step(state, readings, sensor.pendingDt)
        sensor:setReadings(readings)
        sensor.pendingDt = 0
        sensor.evaluatedTarget = state.target
    end
    local readings = sensor:getReadings()

    for _, view in ipairs(objects) do
        local r = readings and readings[view]
        if r and r.tier >= 1 then
            view.seenAt = view.seenAt or {}
            view.seenAt.x, view.seenAt.y, view.seenAt.z = view.world.x, view.world.y, view.world.z
        end
        if view.seenAt then
            view.lastPos = view.lastPos or {}
            view.lastPos.x = (view.seenAt.x - origin.x) * toMetres
            view.lastPos.y = (view.seenAt.y - origin.y) * toMetres
            view.lastPos.z = (view.seenAt.z - origin.z) * toMetres
        end
    end
end

return SensorSystem
