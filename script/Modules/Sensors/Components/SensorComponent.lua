local Component = require("Core.ECS.Component")
local SensorModel = require("Modules.Sensors.SensorModel")

-- Seconds between two work-outs of the model, for a new sensor
local INTERVAL = 1

--- A ship's sensor system: its dials and what it has made of its
--- surroundings. The state (`SensorState`) holds the dials, the objects as
--- this sensor sees them, pulse echoes, scan reads and its own heat; the
--- readings are the last update's `SensorModel.evaluate`.
---
--- The objects are views of the `SensorSignature`s around it: tables with this
--- sensor's own `pos` (metres from it) and `entity`, reading everything else
--- through from the signature.
---
--- Its target is an entity: the state's target is that entity's object while
--- the sensor has one (a view of its signature), and none while it hasn't, so
--- a target it hasn't heard stays its target and reads as no contact.
---
--- The sensor works the model out (the readings, the state moved on) once per
--- interval, and at once when a pulse waits; where its objects are follows
--- every update in between (see SensorSystem).
---@class SensorComponent: Component
---@overload fun(dials: SensorDials): SensorComponent
local SensorComponent = Subclass("SensorComponent", Component, function(self, dials)
    self:setComponentName("Sensor")
    self.state = SensorModel.newState(SensorModel.copyDials(dials))
    ---@type table<SensorSignatureComponent, SensorObject>
    self.views = {}
    ---@type Entity|nil
    self.targetEntity = nil
    ---@type table<SensorObject, SensorResult>
    self.readings = {}
    self.pulseRequested = false
    self.interval = INTERVAL
    -- Seconds until the model is due, and since it last ran: due at the first update
    self.untilRun, self.sinceRun = 0, 0
end)

---@return SensorState
function SensorComponent:getState()
    return self.state
end

---@return SensorDials
function SensorComponent:getDials()
    return self.state.dials
end

--- Replaces the dials (a copy of them).
---@param dials SensorDials
function SensorComponent:setDials(dials)
    self.state.dials = SensorModel.copyDials(dials)
end

---@return table<SensorObject, SensorResult>
function SensorComponent:getReadings()
    return self.readings
end

---@param readings table<SensorObject, SensorResult>
function SensorComponent:setReadings(readings)
    self.readings = readings
end

--- The objects this sensor sees, in a fixed order.
---@return SensorObject[]
function SensorComponent:getObjects()
    return self.state.objects
end

---@param signature SensorSignatureComponent
---@return SensorObject|nil
function SensorComponent:getView(signature)
    return self.views[signature]
end

---@param signature SensorSignatureComponent
---@param view SensorObject|nil
function SensorComponent:setView(signature, view)
    self.views[signature] = view
end

---@return table<SensorSignatureComponent, SensorObject>
function SensorComponent:getViews()
    return self.views
end

--- The target's object, while the sensor has one.
---@return SensorObject|nil
function SensorComponent:getTarget()
    return self.state.target
end

--- Targets one of the sensor's objects (and so its entity); nil lets go.
---@param target SensorObject|nil
function SensorComponent:setTarget(target)
    self.state.target = target
    self.targetEntity = target and target.entity or nil
end

--- The entity the sensor targets, heard or not.
---@return Entity|nil
function SensorComponent:getTargetEntity()
    return self.targetEntity
end

--- Targets `entity`, heard or not: its object is the target once the sensor
--- has one (SensorSystem). nil lets go.
---@param entity Entity|nil
function SensorComponent:setTargetEntity(entity)
    if entity == self.targetEntity then return end -- entities are equal by id
    self.targetEntity = entity
    self.state.target = nil
end

--- Whether the sensor has a target, heard or not.
---@return boolean
function SensorComponent:hasTarget()
    return self.targetEntity ~= nil or self.state.target ~= nil
end

---@return boolean
function SensorComponent:isScanning()
    return self.state.scanning
end

---@param scanning boolean
function SensorComponent:setScanning(scanning)
    self.state.scanning = scanning == true
end

--- Asks for a pulse on the next update.
function SensorComponent:requestPulse()
    self.pulseRequested = true
end

---@return boolean
function SensorComponent:isPulseRequested()
    return self.pulseRequested
end

function SensorComponent:clearPulseRequest()
    self.pulseRequested = false
end

--- Seconds between two work-outs of the model (0: at every update).
---@return number
function SensorComponent:getInterval()
    return self.interval
end

---@param seconds number 0 works the model out at every update
function SensorComponent:setInterval(seconds)
    self.interval = math.max(0, seconds)
    self.untilRun = math.min(self.untilRun, self.interval)
end

--- Moves the sensor's clock on by `dt`: whether the model is due now (its
--- interval is up, or a pulse waits) and, if it is, the seconds since it last
--- ran, which the clock starts counting again from.
---@param dt number seconds
---@return boolean due
---@return number elapsed seconds since the model last ran
function SensorComponent:tick(dt)
    self.sinceRun = self.sinceRun + dt
    self.untilRun = self.untilRun - dt
    local elapsed = self.sinceRun
    if self.untilRun > 0 and not self.pulseRequested then return false, elapsed end
    self.untilRun, self.sinceRun = self.interval, 0
    return true, elapsed
end

---@return string
function SensorComponent:getSurroundings()
    return self.state.surroundings
end

---@param surroundings string open, nebula, debris or radiation
function SensorComponent:setSurroundings(surroundings)
    self.state.surroundings = surroundings
end

---@return string
function SensorComponent:getResolutionRule()
    return self.state.resolutionRule
end

---@param rule string background or dim
function SensorComponent:setResolutionRule(rule)
    self.state.resolutionRule = rule
end

---@return boolean
function SensorComponent:isMerging()
    return self.state.merge
end

---@param merge boolean
function SensorComponent:setMerging(merge)
    self.state.merge = merge == true
end

--- Forgets everything this sensor learned: echoes, reads, scan progress, its
--- memory of contacts, its heat and its target. The model is due again at the
--- next update.
function SensorComponent:reset()
    local state = self.state
    state.echoes, state.reads, state.progress, state.memory = {}, {}, {}, {}
    state.target, state.scanning, state.heat = nil, false, 0
    state.pulseAge, state.pulseHeardBy = math.huge, 0
    self.targetEntity = nil
    self.pulseRequested = false
    self.untilRun, self.sinceRun = 0, 0
end

return SensorComponent
