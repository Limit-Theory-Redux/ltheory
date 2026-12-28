local Registry            = require("Core.ECS.Registry")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ContactIndex        = require("Modules.Constructs.Systems.ContactIndex")
local DockingSystem       = require("Modules.Docking.Systems.DockingSystem")
local CommsReach          = require("Modules.Fitting.CommsReach")
local PlayerFleet         = require("Modules.Player.Managers.PlayerFleet")
local NearbySignatures    = require("Modules.Sensors.NearbySignatures")
local SensorComponents    = require("Modules.Sensors.Components")
local SensorKinds         = require("Modules.Sensors.SensorKinds")
local SensorModel         = require("Modules.Sensors.SensorModel")
local SpawnerSystem       = require("Modules.Spawning.Systems.SpawnerSystem")

local function SensorSystem() return require("Modules.Sensors.Systems.SensorSystem") end

---What the player's own ships hear and tell the player of. Each of them in the system that is linked with the ship
---the player flies listens to what is round it with its own sensor, by its own modules. Two ships are linked while
---each reaches the other by radio (`CommsReach.between`); a docked ship doesn't listen, and one lent to the player
---(`PlayerFleet:isLent`) tells its realm. While any link holds, the relays at both its ends work at full power.
---
---What a ship hears is the fleet's knowledge, not the player's sensor's, which can't scan it (`SensorPicture`).
---A contact goes when no linked ship has heard it for `holdS` seconds, and at once when the last ship that hears
---it is out of reach.
---
---The ships listen in turn, each once every `listenS` seconds, to the nearest things round them only, so that a fleet
---costs about as much a second as a sensor or two. The links are looked at every `linkS` seconds.
---Design: doc/script/sensors.md
---@class FleetContacts
---@overload fun(self: FleetContacts): FleetContacts class internal
---@overload fun(): FleetContacts class external
local FleetContacts = Class("FleetContacts", function(self)
    self.linkS, self.listenS, self.holdS = 1, 2, 5
    self.maxShips, self.maxStations = 24, 8
    self:clear()
end)

---@class FleetHeard What one ship makes of a contact
---@field tier integer 1 heard, 2 classed, 3 identified
---@field at number When it was heard last, by the fleet's clock

---@class FleetContact
---@field entity Entity
---@field object SensorObject What it is, by its signature; placed when it is asked for (`FleetContacts:heardFrom`)
---@field by table<integer, FleetHeard> By the id of the ship that hears it

---@class FleetSighting A contact of the fleet's from where the player's ship is
---@field object SensorObject
---@field tier integer The most any linked ship makes of it

---A signature of the fleet's own, for a thing too far from the player's ship to have one.
---@class FleetSignature
---@field signature SensorSignatureComponent
---@field at number When it was brought up to date last

---Forgets everything (another world).
function FleetContacts:clear()
    self.clock, self.untilLink = 0, 0
    -- Where the turn of listening is, and how many ships are due to.
    self.turn, self.due = 0, 0
    ---@type Entity[] The linked ships, in the order they listen
    self.linked = {}
    ---@type Entity|nil The player's ship they are linked with
    self.hub = nil
    ---@type table<integer, FleetContact> By the entity's id
    self.contacts = {}
    ---@type table<integer, FleetSignature> By the entity's id
    self.signatures = {}
end

---The ships linked with the player's now.
---@return Entity[]
function FleetContacts:getLinked()
    return self.linked
end

---The most any linked ship makes of an entity.
---@param id integer The entity's
---@return integer tier 0 for one no ship hears
function FleetContacts:tierOf(id)
    local contact, tier = self.contacts[id], 0
    for _, heard in pairs(contact and contact.by or {}) do tier = math.max(tier, heard.tier) end
    return tier
end

---What the fleet hears, each where it is now from `origin`.
---@param origin Position
---@return FleetSighting[]
function FleetContacts:heardFrom(origin)
    local list, toMetres = {}, 1 / UniverseScaleConfig.globalScale
    for id, contact in pairs(self.contacts) do
        local tier = self:tierOf(id)
        local at = tier >= 1 and Registry:hasEntity(contact.entity) and SensorSystem():positionOf(contact.entity)
        if at then
            local o = contact.object
            o.world = at
            o.pos.x, o.pos.y, o.pos.z = (at.x - origin.x) * toMetres, (at.y - origin.y) * toMetres,
                (at.z - origin.z) * toMetres
            list[#list + 1] = { object = o, tier = tier }
        end
    end
    return list
end

---Moves on by `dt`.
---@param playerShip Entity
---@param dt number seconds
function FleetContacts:update(playerShip, dt)
    self.clock = self.clock + dt
    self.untilLink = self.untilLink - dt
    if self.untilLink <= 0 then
        self.untilLink = self.linkS
        self:link(playerShip)
        self:prune()
    end
    local count = #self.linked
    if count == 0 then return end
    self.due = math.min(count, self.due + dt * count / self.listenS)
    while self.due >= 1 do
        self.due = self.due - 1
        self.turn = self.turn % count + 1
        self:listen(self.linked[self.turn], playerShip)
    end
end

---Whether a ship of the fleet and the player's reach each other.
---@param ship Entity
---@param playerShip Entity
---@param from Position The player's ship's
---@return boolean
local function isLinked(ship, playerShip, from)
    local at = not DockingSystem:isDocked(ship) and SensorSystem():positionOf(ship)
    if not at then return false end
    return at:distance(from) <= UniverseScaleConfig:toGameUnits(CommsReach.between(ship, playerShip), "starSystem")
end

---Finds the linked ships again.
---@param playerShip Entity
function FleetContacts:link(playerShip)
    if self.hub and self.hub.id ~= playerShip.id and Registry:hasEntity(self.hub) then
        CommsReach.use(self.hub, "fleet", false)
    end
    self.hub = playerShip
    local from, linked, before = SensorSystem():positionOf(playerShip), {}, self.linked
    local now = {}
    for _, record in ipairs(from and SpawnerSystem:getAgents() or {}) do
        local ship = record.entity
        if PlayerFleet:owns(ship) and isLinked(ship, playerShip, from) then
            linked[#linked + 1], now[ship.id] = ship, true
            CommsReach.use(ship, "fleet", true)
        end
    end
    self.linked = linked
    for _, ship in ipairs(before) do
        if not now[ship.id] then
            if Registry:hasEntity(ship) then CommsReach.use(ship, "fleet", false) end
            self:forgetBy(ship.id)
        end
    end
    CommsReach.use(playerShip, "fleet", #linked > 0)
end

---Forgets what a ship heard.
---@param id integer Its entity's
function FleetContacts:forgetBy(id)
    for _, contact in pairs(self.contacts) do contact.by[id] = nil end
end

---Drops the contacts that no ship hears any more, and the signatures nobody has asked for lately.
function FleetContacts:prune()
    local since = self.clock - self.holdS
    for id, contact in pairs(self.contacts) do
        for by, heard in pairs(contact.by) do
            if heard.at < since then contact.by[by] = nil end
        end
        if next(contact.by) == nil or not Registry:hasEntity(contact.entity) then self.contacts[id] = nil end
    end
    for id, own in pairs(self.signatures) do
        if own.at < since then self.signatures[id] = nil end
    end
end

---The signature of a thing near a ship: the one it has, near the player's ship, or one the fleet keeps for it.
---@param record { entity: Entity, kind: string }
---@param isStation boolean
---@param at Position
---@param playerShip Entity
---@return SensorSignatureComponent
function FleetContacts:signatureOf(record, isStation, at, playerShip)
    local entity = record.entity
    local worn = entity:get(SensorComponents.SensorSignature)
    if worn then return worn end
    local own = self.signatures[entity.id]
    if not own then
        local signature = SensorComponents.SensorSignature(NearbySignatures.argsOf(record, isStation))
        own = { signature = signature, at = -math.huge }
        own.signature:setRadius(SensorSystem():radiusOf(entity))
        self.signatures[entity.id] = own
    end
    local since = self.clock - own.at
    if since >= NearbySignatures.interval then
        own.signature:step(math.min(since, self.holdS), at)
        NearbySignatures.refresh(own.signature, entity, playerShip)
        own.at = self.clock
    end
    return own.signature
end

---An object as a ship at `from` senses it.
---@param signature SensorSignatureComponent
---@param entity Entity
---@param at Position
---@param from Position
---@return SensorObject
local function viewOf(signature, entity, at, from)
    local toMetres = 1 / UniverseScaleConfig.globalScale
    return setmetatable({
        entity = entity,
        pos = { x = (at.x - from.x) * toMetres, y = (at.y - from.y) * toMetres, z = (at.z - from.z) * toMetres },
    }, { __index = signature:getObject() })
end

---What is round a ship for its sensor to hear: the nearest ships and stations but the player's own ship, and the
---natural bodies, which can be in the way.
---@param ship Entity
---@param from Position Where it is
---@param playerShip Entity
---@return SensorObject[]
function FleetContacts:objectsRound(ship, from, playerShip)
    local objects, row = {}, ContactIndex:get(ship.id)
    if not row then return objects end
    local function take(records, max, isStation)
        for _, record in ipairs(NearbySignatures:nearest(records, row, max)) do
            local entity = record.entity
            local at = entity.id ~= playerShip.id and SensorSystem():positionOf(entity)
            if at then
                objects[#objects + 1] = viewOf(self:signatureOf(record, isStation, at, playerShip), entity, at, from)
            end
        end
    end
    take(SpawnerSystem:getAgents(), self.maxShips, false)
    take(SpawnerSystem:getStations(), self.maxStations, true)
    for _, placed in ipairs(#objects > 0 and SensorSystem():getPlaced() or {}) do
        if SensorKinds[placed.signature:getObject().kind].natural then
            objects[#objects + 1] = viewOf(placed.signature, placed.entity, placed.pos, from)
        end
    end
    return objects
end

---A ship's turn: it listens, and what it hears is the fleet's.
---@param ship Entity
---@param playerShip Entity
function FleetContacts:listen(ship, playerShip)
    local from = Registry:hasEntity(ship) and SensorSystem():positionOf(ship)
    if not from then return end
    local state = SensorModel.newState(SensorSystem():dialsFor(ship))
    state.objects = self:objectsRound(ship, from, playerShip)
    for o, result in pairs(SensorModel.evaluate(state)) do
        if result.tier >= 1 and not SensorKinds[o.kind].natural then self:note(ship, o, result) end
    end
end

---Keeps what a ship makes of an object.
---@param ship Entity
---@param o SensorObject
---@param result SensorResult
function FleetContacts:note(ship, o, result)
    local id = o.entity.id
    local contact = self.contacts[id]
    if not contact then
        contact = { entity = o.entity, object = { entity = o.entity, pos = { x = 0, y = 0, z = 0 } }, by = {} }
        self.contacts[id] = contact
    end
    -- By the signature it has now: another once it comes near the player's ship, or leaves it.
    setmetatable(contact.object, getmetatable(o))
    contact.by[ship.id] = { tier = result.tier, at = self.clock }
end

return FleetContacts()
