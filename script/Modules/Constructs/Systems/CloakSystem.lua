---The cloaks that are switched on. A ship's cloaks work together, each hiding the part of its spectrum it is made
---for (`CloakMask`), and all of them on the charge its weapons fire from and its boost feeds on
---(`WeaponCapacitorComponent`): each takes a share of the full pool a second (its design's `lasts`), and the pool
---doesn't recharge meanwhile. They stop when it is empty, when the ship fires, and when the last of them breaks or
---loses its power; nothing starts them again but the pilot, and not before a pause (`CloakDefs.pauseS`), which
---follows a stop by the pilot's own hand too: that would be a way round it. From the reactor they draw the same
---whether they run or not, so what a ship gives off never grows because it cloaks.
---
---It also keeps how far off a cloaked ship can still be found, by what it goes on giving off. Who asks goes
---through `CloakedTargets`.
---Design: doc/script/fitting.md

local Registry = require("Core.ECS.Registry")
local SaveGame = require("Core.Save.SaveGame")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Constructs = require("Modules.Constructs.Components")
local Fitting = require("Modules.Fitting.Components")
local ShipModule = require("Modules.Fitting.ShipModule")
local ShipPower = require("Modules.Fitting.ShipPower")
local PhysicsComponents = require("Modules.Physics.Components")
local HullSignatures = require("Modules.Sensors.HullSignatures")
local SensorModel = require("Modules.Sensors.SensorModel")
local StarLight = require("Modules.Sensors.StarLight")
local Defs = require("Shared.Definitions.CloakDefs")
local CombatEvents = require("Shared.Helpers.CombatEvents")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")

---@alias CloakRefusal
---| "none" It has no cloak
---| "down" Its cloak is broken, switched off or without power
---| "capacitor" It has no capacitor that works
---| "resting" Its cloak stopped a moment ago (`pauseLeft`)
---| "empty" Its capacitor is

---@class RunningCloak
---@field ship Entity
---@field since number When it was switched on, by the system's clock
---@field foundWithin number How close a hunter has to come to find the ship, game units
---@field foundBy table<integer, number> Hunter's entity id -> when it could last find the ship
---@field signature FittedSignature|nil What the ship goes on giving off
---@field slots SlotsComponent|nil The slots that is of
---@field object SensorObject
---@field lookIn number Seconds until the next look at that
---@field looked number|nil Seconds since the last one; nil before the first

---@class CloakSystem
---@overload fun(self: CloakSystem): CloakSystem class internal
---@overload fun(): CloakSystem class external
local CloakSystem = Class("CloakSystem", function(self)
    ---@type table<integer, RunningCloak> By ship id
    self.running = {}
    ---@type table<integer, number> Ship id -> when it can cloak again, by the system's clock
    self.readyAt = {}
    self.clock = 0
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    CombatEvents:subscribe(self)
    -- Ships of another game may get the same ids.
    SaveGame.onBegin("cloaks", function() self.running, self.readyAt = {}, {} end)
end)

---@param e EventData
function CloakSystem:onPreSim(e)
    local t = Engine:getTime()
    self:update(e:deltaTime())
    SubscriberProfile:mark("cloaks", t)
end

---The share of a full capacitor that a ship's cloaks take a second.
---@param ship Entity
---@return number|nil drain Nil when none of them works
---@return boolean fitted Whether it has one at all
local function drainOf(ship)
    local slots = ship:get(Fitting.Slots)
    local power = slots and slots:getPower()
    if not power then return nil, false end
    local drain, fitted, supplied = 0, false, power:supplyOf("cloak") > 0
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == "cloak" then
            fitted = true
            if supplied and power:runs(slot.id) and ShipModule.condition(module) > 0 then
                drain = drain + 1 / module.stats.lasts
            end
        end
    end
    return drain > 0 and drain or nil, fitted
end

---@param ship Entity
---@return WeaponCapacitorComponent|nil capacitor Nil without one that holds a charge
---@return number charge
---@return number most
local function poolOf(ship)
    local capacitor = ship:get(Constructs.WeaponCapacitor)
    local charge, most = 0, 0
    if capacitor then charge, most = capacitor:getPool() end
    return most > 0 and capacitor or nil, charge, most
end

---How long a ship still has to wait after its cloaks stopped before it can cloak again.
---@param ship Entity
---@return number seconds 0 when it needn't
function CloakSystem:pauseLeft(ship)
    return math.max(0, (self.readyAt[ship.id] or 0) - self.clock)
end

---Why a ship can't cloak now; nil when it can.
---@param ship Entity
---@return CloakRefusal|nil
function CloakSystem:refusalOf(ship)
    local drain, fitted = drainOf(ship)
    if not fitted then return "none" end
    if not drain then return "down" end
    local capacitor, charge = poolOf(ship)
    if not capacitor then return "capacitor" end
    if self:pauseLeft(ship) > 0 then return "resting" end
    return charge <= 0 and "empty" or nil
end

---Switches a ship's cloaks on.
---@param ship Entity
---@return CloakRefusal|nil why Why it can't; nil when they run
function CloakSystem:start(ship)
    if self.running[ship.id] then return nil end
    local why = self:refusalOf(ship)
    if why then return why end
    ShipPower.report(ship, "cloak", 1)
    local cloak = { ship = ship, since = self.clock, foundWithin = 0, foundBy = {}, object = { kind = "ship" },
        lookIn = 0 }
    self.running[ship.id] = cloak
    self:look(cloak, 0)
    return nil
end

---Switches a ship's cloaks off, and starts the pause before they can run again.
---@param ship Entity
function CloakSystem:stop(ship)
    if not self.running[ship.id] then return end
    self.running[ship.id], self.readyAt[ship.id] = nil, nil
    if not Registry:hasEntity(ship) then return end
    self.readyAt[ship.id] = self.clock + Defs.pauseS
    ShipPower.report(ship, "cloak", 0)
end

---Switches a ship's cloaks on, or off when they run.
---@param ship Entity
---@return CloakRefusal|nil why Why it can't switch them on
function CloakSystem:toggle(ship)
    if not self.running[ship.id] then return self:start(ship) end
    self:stop(ship)
    return nil
end

---The cloak that runs on a ship; nil while it has none on.
---@param id integer The ship's entity id
---@return RunningCloak|nil
function CloakSystem:of(id) return self.running[id] end

---@return number Seconds of simulation, which `RunningCloak`'s times are in
function CloakSystem:now() return self.clock end

---How long a ship's cloaks run on what its capacitor holds, if nothing else draws on that.
---@param ship Entity
---@return number seconds 0 when they can't
function CloakSystem:secondsLeft(ship)
    local drain = drainOf(ship)
    local capacitor, charge, most = poolOf(ship)
    return drain and capacitor and charge / (most * drain) or 0
end

---A ship that fires gives itself away.
---@param ship Entity|nil
function CloakSystem:onShot(ship)
    if ship and self.running[ship.id] then self:stop(ship) end
end

---@param dt number
function CloakSystem:update(dt)
    if dt <= 0 then return end
    self.clock = self.clock + dt
    for _, cloak in pairs(self.running) do
        if not Registry:hasEntity(cloak.ship) or not self:feed(cloak.ship, dt) then
            self:stop(cloak.ship)
        else
            self:look(cloak, dt)
        end
    end
end

---Takes what a ship's cloaks cost in a step out of its capacitor, and keeps that from recharging.
---@param ship Entity
---@param dt number
---@return boolean runs Whether they work, and it held that much
function CloakSystem:feed(ship, dt)
    local drain = drainOf(ship)
    local capacitor, _, most = poolOf(ship)
    if not drain or not capacitor then return false end
    capacitor:hold(dt)
    return capacitor:take(drain * most * dt)
end

---Brings how far off a cloaked ship can be found up to what it gives off now, every so often.
---@param cloak RunningCloak
---@param dt number
function CloakSystem:look(cloak, dt)
    cloak.looked = cloak.looked and cloak.looked + dt
    cloak.lookIn = cloak.lookIn - dt
    if cloak.lookIn > 0 then return end
    local ship, object = cloak.ship, cloak.object
    local slots, body = ship:get(Fitting.Slots), ship:get(PhysicsComponents.RigidBody)
    local radius = body and body:getRigidBody():getBoundingRadiusCompound() or 0
    if cloak.slots ~= slots then cloak.signature, cloak.slots = HullSignatures.of(ship), slots end
    object.radius = ScaleConfig:toRealMeters(radius, "starSystem")
    cloak.signature:update(object, StarLight.at(EntityPosition.Get(ship)), cloak.looked)
    local heardM = SensorModel.spectrumHeardWithin(object.spectrum)
    cloak.foundWithin = ScaleConfig:toGameUnits(math.max(Defs.leastM, heardM * Defs.findShare), "starSystem")
    cloak.lookIn, cloak.looked = Defs.lookS, 0
end

return CloakSystem()
