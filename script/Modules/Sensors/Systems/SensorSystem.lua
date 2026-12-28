local Registry            = require("Core.ECS.Registry")
local NavComponents       = require("Modules.Navigation.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local BodySignatures      = require("Modules.Sensors.BodySignatures")
local FleetContacts       = require("Modules.Sensors.FleetContacts")
local HullGlow            = require("Modules.Sensors.HullGlow")
local HullSignatures      = require("Modules.Sensors.HullSignatures")
local SensorComponents    = require("Modules.Sensors.Components")
local SensorModel         = require("Modules.Sensors.SensorModel")
local SensorSignatures    = require("Modules.Sensors.SensorSignatures")
local ShipPower           = require("Modules.Fitting.ShipPower")
local NearbySignatures    = require("Modules.Sensors.NearbySignatures")
local SubscriberProfile   = require("Shared.Tools.SubscriberProfile")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local RaycastHelper       = require("Shared.Helpers.RaycastHelper")
local clearTable          = require("table.clear")

--- SensorSystem: runs every `Sensor` against every `SensorSignature`.
---
--- While a game runs (`enable`), it updates after every simulation step
--- (PostSim), once physics has moved everything. First the player's ship gets
--- a sensor if it has none (a new game, a load, a new ship: sensors aren't
--- saved), that sensor targets what the player targets (`PlayerScan:target`) unless
--- the scenario picks its targets (`Scenario.picksSensorTarget`), and
--- whatever the signature table lists gets its signature (SensorSignatures:
--- the game's table, or the scenario's). With the game's table, so do the
--- ships and stations near the player's ship (NearbySignatures), and the
--- player's fleet listens too (FleetContacts).
---
--- Each update, for each sensor: places every signature relative to the
--- sensor's entity (in real metres) and keeps where its contacts were last
--- seen. Once per the sensor's interval, or at once for a requested pulse, it
--- works the model out: fires the pulse, evaluates the model and moves the
--- sensor's state on by the time since it last did (echoes fade, scans read,
--- memories age). So the readings change at the sensor's pace while where its contacts
--- are and how far its scan has come follow every update. Signatures move on at
--- every update (a hull's spectrum follows what its modules do), for all
--- sensors alike.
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

-- What is this near a scan's target, in its radii, counts as part of it: a hull's parts, a wreck's pieces.
local CLEAR_RADII = 1.5
-- Seconds a pulse keeps the array at full work: longer than the time between two runs of the model.
local PULSE_S = 2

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
    FleetContacts:clear()
    if not subscribed then
        subscribed = true
        EventBus:subscribe(Event.PostSim, self, self.onPostSim)
    end
end

--- Stops running the sensors (the scene is going).
function SensorSystem:disable()
    self.game, self.signatures = nil, nil
end

--- The dials a ship's sensor gets: its fitted array's and computer's, or the frigate's preset for a ship
--- built without modules. The game's scan (`Config.game.sensors`) is every ship's, whatever it is fitted with.
---@param ship Entity
---@return SensorDials
function SensorSystem:dialsFor(ship)
    local dials = require("Modules.Fitting.ShipFit").sensorDials(ship)
        or SensorModel.copyDials(SensorModel.hulls.frigate)
    dials.scanGain, dials.scanConeDeg = Config.game.sensors.scanGain, Config.game.sensors.scanConeDeg
    return dials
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
            sensor:setTargetEntity(require("Modules.Player.Managers.PlayerScan"):target())
        end
    end
    SensorSignatures.sign(self.signatures, game)
    BodySignatures.update(e:deltaTime())
    if self.signatures == SensorSignatures.game and ship and ship:isValid() then
        NearbySignatures:update(ship, e:deltaTime())
    end
    self:update(e:deltaTime())
    SubscriberProfile:mark("sensors", t)
    if self.signatures == SensorSignatures.game and ship and ship:isValid() then
        t = Engine:getTime()
        FleetContacts:update(ship, e:deltaTime())
        SubscriberProfile:mark("fleet contacts", t)
    end
end

--- Every signature and where it is (game units), as of the last update: the
--- system's own list.
---@return { entity: Entity, signature: SensorSignatureComponent, pos: Position }[]
function SensorSystem:getPlaced()
    return self.placed or {}
end

--- The position of an entity: its rigid body's, its transform's, or a wreck's.
---@param entity Entity
---@return Position|nil
function SensorSystem:positionOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then return rb:getPos() end
    local transform = entity:get(PhysicsComponents.Transform)
    if transform then return transform:getPos() end
    local virtual = entity:get(require("Modules.Presence.Components").VirtualBody)
    return virtual and require("Shared.Query.QueryKinds").positionOf(entity) or nil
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
    -- The list is the system's own, filled anew each time.
    local signatures, n = self.placed or {}, 0
    self.placed = signatures
    for entity, signature in Registry:view(SensorComponents.SensorSignature) do
        if signature:getRadius() == nil then
            signature:setRadius(self:radiusOf(entity))
        end
        local pos = self:positionOf(entity)
        signature:step(dt, pos)
        if pos then
            n = n + 1
            local s = signatures[n]
            if not s then
                s = {}
                signatures[n] = s
            end
            s.entity, s.signature, s.pos = entity, signature, pos
        end
    end
    for i = #signatures, n + 1, -1 do signatures[i] = nil end

    for entity, sensor in Registry:view(SensorComponents.Sensor) do
        local origin = self:positionOf(entity)
        if origin then
            self:place(entity, sensor, signatures, origin)
            self:aim(sensor)
            local due, elapsed = sensor:tick(dt)
            if due then self:workOut(sensor, elapsed) end
            self:scan(entity, sensor, dt)
            self:hearOwn(entity, sensor:getState(), dt)
            self:follow(sensor, origin)
        end
    end
end

-- The views a sensor placed in its turn (`place`).
local seen = {}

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

    -- The sensor's list of objects, filled anew.
    local objects, count = state.objects, 0
    clearTable(seen)
    for _, s in ipairs(signatures) do
        if s.entity.id ~= entity.id then
            local view = sensor:getView(s.signature)
            if not view then
                view = setmetatable({ pos = { x = 0, y = 0, z = 0 }, entity = s.entity },
                    { __index = s.signature:getObject() })
                sensor:setView(s.signature, view)
                self:recall(entity, state, view)
            end
            view.pos.x = (s.pos.x - origin.x) * toMetres
            view.pos.y = (s.pos.y - origin.y) * toMetres
            view.pos.z = (s.pos.z - origin.z) * toMetres
            view.world = s.pos
            count = count + 1
            objects[count] = view
            seen[view] = true
        end
    end
    for signature, view in pairs(sensor:getViews()) do
        if not seen[view] then
            SensorModel.forget(state, view)
            sensor:setView(signature, nil)
        end
    end
    for i = #objects, count + 1, -1 do objects[i] = nil end
end

--- What the player has read of a thing with a scan, whichever ship and however
--- long ago (`ScanRecord`), the sensor of the ship they fly knows.
---@param entity Entity the sensor's
---@param state SensorState
---@param view SensorObject a new one
function SensorSystem:recall(entity, state, view)
    local ship = self.game and self.game.playerShip
    if not ship or ship.id ~= entity.id then return end
    local record = view.entity:get(SensorComponents.ScanRecord)
    if record then SensorModel.remember(state, view, record:getLevel()) end
end

--- Brings what others hear of a sensor's ship up to date: the power it draws and how hot it runs, as its
--- signature says, or else by its modules.
---@param entity Entity
---@param state SensorState
---@param dt number
function SensorSystem:hearOwn(entity, state, dt)
    local signature = entity:get(SensorComponents.SensorSignature)
    if signature then
        state.ownMw, state.heat = signature:getPowerDraw(), signature:getHeat()
        return
    end
    state.ownMw = HullSignatures.drawOf(entity)
    state.heat = HullGlow.follow(state.heat, HullSignatures.levelOf(entity, self:radiusOf(entity)), dt)
end

--- Moves the sensor's aimed scan on, and tells the ship's power how hard its sensor works: the array while
--- it scans or pulses, the computer while it reads a scan.
---@param entity Entity the sensor's
---@param sensor SensorComponent
---@param dt number
function SensorSystem:scan(entity, sensor, dt)
    local state = sensor:getState()
    local working = (state.scanning or state.pulseAge < PULSE_S) and 1 or 0
    ShipPower.report(entity, "sensor-array", working)
    ShipPower.report(entity, "computer", state.scanning and 1 or 0)
    if not state.scanning and next(state.progress) == nil then return end
    state.inView = not state.scanning or self:sees(entity, state)
    SensorModel.stepScan(state, sensor:getReadings(), dt)
end

--- The physics world the ships are in.
---@return Physics|nil
local function physicsWorld()
    for _, navWorld in Registry:view(NavComponents.NavWorld) do return navWorld:getPhysics() end
    return nil
end

--- Whether a body is a piece of a wreck that broke up: they drift apart, far
--- beyond the hull they were.
---@param wreck Entity|nil
---@param body RigidBody
---@return boolean
local function isPieceOf(wreck, body)
    local Salvage = require("Modules.Salvage.Components")
    local data = wreck and wreck:get(Salvage.Wreck)
    local field = data and Registry:alive(data:getField())
    local pieces = field and field:get(Salvage.DebrisField)
    for _, chunk in ipairs(pieces and pieces.chunks or {}) do
        local rbCmp = chunk:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() == body then return true end
    end
    return false
end

--- Whether the aimed scan can reach its target: within its cone round the
--- ship's nose, with nothing solid but its own pieces in between. A sensor without a cone reaches
--- all round.
---@param entity Entity the sensor's
---@param state SensorState
---@return boolean
function SensorSystem:sees(entity, state)
    local cone, o = state.dials.scanConeDeg, state.target
    if not cone or not o then return true end
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return false end
    local forward, d = rb:getRot():getForward(), math.max(1, SensorModel.distance(o))
    local x, y, z = o.pos.x / d, o.pos.y / d, o.pos.z / d
    if x * forward.x + y * forward.y + z * forward.z < math.cos(math.rad(cone)) then return false end
    -- Up to the target's own parts
    local gap = (d - CLEAR_RADII * o.radius) * UniverseScaleConfig.globalScale
    local world = gap > 0 and physicsWorld()
    if not world then return true end
    local from = rb:getPos()
    local to = Position(from.x + x * gap, from.y + y * gap, from.z + z * gap)
    local hit = RaycastHelper:castSegment(world, from, to, { ignoreBody = rb })
    return hit == nil or isPieceOf(o.entity, hit.body)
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
