local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local SensorComponents    = require("Modules.Sensors.Components")
local SensorModel         = require("Modules.Sensors.SensorModel")
local SensorSignatures    = require("Modules.Sensors.SensorSignatures")
local NearbySignatures    = require("Modules.Sensors.NearbySignatures")
local SubscriberProfile   = require("Shared.Tools.SubscriberProfile")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

--- SensorSystem: runs every `Sensor` against every `SensorSignature`.
---
--- While a game runs (`enable`), it updates after every simulation step
--- (PostSim), once physics has moved everything. First the player's ship gets
--- a sensor if it has none (a new game, a load, a new ship: sensors aren't
--- saved), that sensor targets what the player targets (`PlayerAim`) unless
--- the scenario picks its targets (`Scenario.picksSensorTarget`), and
--- whatever the signature table lists gets its signature (SensorSignatures:
--- the game's table, or the scenario's). With the game's table, so do the
--- ships and stations near the player's ship (NearbySignatures).
---
--- Each update, for each sensor: places every signature relative to the
--- sensor's entity (in real metres) and keeps where its contacts were last
--- seen. Once per the sensor's interval, or at once for a requested pulse, it
--- works the model out: fires the pulse, evaluates the model and moves the
--- sensor's state on by the time since it last did (echoes fade, scans read,
--- heat). So the readings change at the sensor's pace while where its contacts
--- are follows every update. Ships' heat follows their activity at every
--- update, for all sensors alike.
---
--- A sensor sees each signature through a view of its own (its `pos` and the
--- signature's `entity`), kept for as long as the signature exists, so pulse
--- echoes, scan reads and the memory of it stay with it from one update to the
--- next. A signature that is gone is forgotten. A sensor's target is the view
--- of its target entity's signature, none while it has no view of it (no
--- contact); a target entity that is gone is let go.
---
--- A view also keeps where the object is in the world (`world`, game units),
--- where the sensor last had it as a contact (`seenAt`), and that place
--- relative to the sensor now (`lastPos`, metres): a contact it loses stays
--- where it was last seen.
---@class SensorSystem
local SensorSystem = {}

---@type table|nil the game whose sensors run
SensorSystem.game = nil
---@type SensorSignatureTable|nil
SensorSystem.signatures = nil
local subscribed = false

--- Runs the sensors of `game` after every simulation step from now on, with
--- its scenario's signature table (`Scenario.signatures`) or else the game's.
--- The handler is subscribed once and never unsubscribed, because an event the
--- bus has already queued for a removed subscription would call a handler that
--- is gone; `disable` stops it.
---@param game table the game state
function SensorSystem:enable(game)
    self.game = game
    self.signatures = game.scenario and game.scenario.signatures or SensorSignatures.game
    NearbySignatures:clear()
    if not subscribed then
        subscribed = true
        EventBus:subscribe(Event.PostSim, self, self.onPostSim)
    end
end

--- Stops running the sensors (the scene is going).
function SensorSystem:disable()
    self.game, self.signatures = nil, nil
end

--- The dials a ship's sensor gets: the frigate's preset, whatever the hull.
---@param ship Entity
---@return SensorDials
function SensorSystem:dialsFor(ship)
    return SensorModel.hulls.frigate
end

---@param e EventData
function SensorSystem:onPostSim(e)
    local game = self.game
    if not game then return end
    local t = Engine:getTime()
    local ship = game.playerShip
    if ship and ship:isValid() then
        local sensor = ship:get(SensorComponents.Sensor)
        if not sensor then
            sensor = SensorComponents.Sensor(self:dialsFor(ship))
            ship:add(sensor)
        end
        if not (game.scenario and game.scenario.picksSensorTarget) then
            sensor:setTargetEntity(require("Modules.Player.Managers.PlayerAim"):getPicked())
        end
    end
    SensorSignatures.sign(self.signatures, game)
    if self.signatures == SensorSignatures.game and ship and ship:isValid() then
        NearbySignatures:update(ship, e:deltaTime())
    end
    self:update(e:deltaTime())
    SubscriberProfile:mark("sensors", t)
end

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

--- Updates every sensor against every signature.
---@param dt number seconds since the last update
function SensorSystem:update(dt)
    local signatures = {}
    for entity, signature in Registry:view(SensorComponents.SensorSignature) do
        if signature:getRadius() == nil then
            signature:setRadius(self:radiusOf(entity))
        end
        SensorModel.stepObjectHeat(signature:getObject(), dt)
        local pos = self:positionOf(entity)
        if pos then
            signatures[#signatures + 1] = { entity = entity, signature = signature, pos = pos }
        end
    end

    for entity, sensor in Registry:view(SensorComponents.Sensor) do
        local origin = self:positionOf(entity)
        if origin then
            self:place(entity, sensor, signatures, origin)
            self:aim(sensor)
            local due, elapsed = sensor:tick(dt)
            if due then self:workOut(sensor, elapsed) end
            self:follow(sensor, origin)
        end
    end
end

--- Places every signature but the sensor entity's own relative to the sensor
--- (`origin`, game units), in a view of the sensor's own; forgets the views of
--- signatures that are gone.
---@param entity Entity the sensor's
---@param sensor SensorComponent
---@param signatures { entity: Entity, signature: SensorSignatureComponent, pos: Position }[]
---@param origin Position
function SensorSystem:place(entity, sensor, signatures, origin)
    local state = sensor:getState()
    local toMetres = 1 / UniverseScaleConfig.globalScale

    local objects, seen = {}, {}
    for _, s in ipairs(signatures) do
        if s.entity.id ~= entity.id then
            local view = sensor:getView(s.signature)
            if not view then
                view = setmetatable({ pos = { x = 0, y = 0, z = 0 }, entity = s.entity },
                    { __index = s.signature:getObject() })
                sensor:setView(s.signature, view)
            end
            view.pos.x = (s.pos.x - origin.x) * toMetres
            view.pos.y = (s.pos.y - origin.y) * toMetres
            view.pos.z = (s.pos.z - origin.z) * toMetres
            view.world = s.pos
            objects[#objects + 1] = view
            seen[view] = true
        end
    end
    for signature, view in pairs(sensor:getViews()) do
        if not seen[view] then
            SensorModel.forget(state, view)
            sensor:setView(signature, nil)
        end
    end
    state.objects = objects
end

--- Points the sensor's target at its target entity's object: the view of
--- its signature, none while the sensor has no view of it. Lets go of an
--- entity that is gone.
---@param sensor SensorComponent
function SensorSystem:aim(sensor)
    local entity = sensor:getTargetEntity()
    if not entity then return end
    if not entity:isValid() then
        sensor:setTargetEntity(nil)
        return
    end
    local signature = entity:get(SensorComponents.SensorSignature)
    sensor:getState().target = signature and sensor:getView(signature) or nil
end

--- Works the sensor's model out: fires a requested pulse, evaluates every
--- object and moves the state on by `elapsed`.
---@param sensor SensorComponent
---@param elapsed number seconds since the model last ran
function SensorSystem:workOut(sensor, elapsed)
    local state = sensor:getState()
    if sensor:isPulseRequested() then
        SensorModel.firePulse(state)
        sensor:clearPulseRequest()
    end
    local readings = SensorModel.evaluate(state)
    SensorModel.step(state, readings, elapsed)
    sensor:setReadings(readings)
end

--- Keeps where each object was last a contact by the sensor's readings
--- (`seenAt`, game units) and that place relative to the sensor (`origin`) now
--- (`lastPos`, metres). An object without a reading yet (new since the model
--- last ran) is no contact.
---@param sensor SensorComponent
---@param origin Position
function SensorSystem:follow(sensor, origin)
    local readings = sensor:getReadings()
    local toMetres = 1 / UniverseScaleConfig.globalScale
    for _, view in ipairs(sensor:getObjects()) do
        local reading = readings[view]
        if reading and reading.tier >= 1 then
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
