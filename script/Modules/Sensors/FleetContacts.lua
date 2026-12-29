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
local clearTable          = require("table.clear")

local function SensorSystem() return require("Modules.Sensors.Systems.SensorSystem") end

---What the player's own ships hear and tell the player of. Each of them in the system that is linked with the ship
---the player flies listens to what is round it with its own sensor, by its own modules. Two ships are linked while
---each reaches the other by radio (`CommsReach.between`); a docked ship doesn't listen, and one lent to the player
---(`PlayerFleet:isLent`) tells its realm. While any link holds, the relays at both its ends work at full power.
---
---What a ship hears is the fleet's knowledge, not the player's sensor's, which can't scan it (`SensorPicture`).
---A contact goes once the last ship that heard it listens again and doesn't, as when it cloaks or gets behind
---something, or once that ship is out of reach: where it flies then is nobody's to tell.
---
---The ships listen in turn, each once every `listenS` seconds, to the nearest things round them only: what this costs
---grows with the fleet, and little with how much is round it. The links are looked at every `linkS` seconds.
---Design: doc/script/sensors.md
---@class FleetContacts
---@overload fun(self: FleetContacts): FleetContacts class internal
---@overload fun(): FleetContacts class external
local FleetContacts = Class("FleetContacts", function(self)
    self.linkS, self.listenS, self.keepS = 1, 2, 5
    self.maxShips, self.maxStations = 24, 8
    self:clear()
end)

---@class FleetContact
---@field entity Entity
---@field object SensorObject What it is, by its signature; placed when it is asked for (`FleetContacts:heardFrom`)
---@field tier integer The most any linked ship makes of it: 1 heard, 2 classed, 3 identified
---@field by table<integer, integer> The tier each ship that hears it makes of it, by the ship's id

---A signature of the fleet's own, for a thing too far from the player's ship to have one; it goes when nobody has
---asked for it for `keepS` seconds.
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
    ---@type table<integer, boolean> Their ids
    self.isLinked = {}
    ---@type Entity|nil The player's ship they are linked with
    self.hub = nil
    ---@type table<integer, FleetContact> By the entity's id
    self.contacts = {}
    ---@type FleetContact[] What was asked for last (`heardFrom`)
    self.heard = {}
    ---@type table<integer, FleetSignature> By the entity's id
    self.signatures = {}
end

---The ships linked with the player's now.
---@return Entity[]
function FleetContacts:getLinked()
    return self.linked
end

---What the fleet hears, each where it is now from `origin`. The list is the fleet's own, and the next call fills it
---again.
---@param origin Position
---@return FleetContact[]
function FleetContacts:heardFrom(origin)
    local list, n, sensors, toMetres = self.heard, 0, SensorSystem(), 1 / UniverseScaleConfig.globalScale
    for _, contact in pairs(self.contacts) do
        local at = Registry:hasEntity(contact.entity) and sensors:positionOf(contact.entity)
        if at then
            local o = contact.object
            o.world = at
            o.pos.x, o.pos.y, o.pos.z = (at.x - origin.x) * toMetres, (at.y - origin.y) * toMetres,
                (at.z - origin.z) * toMetres
            n = n + 1
            list[n] = contact
        end
    end
    for i = #list, n + 1, -1 do list[i] = nil end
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

---Finds the linked ships again. What a ship heard that is no longer among them goes with the next `prune`.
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
    self.linked, self.isLinked = linked, now
    for _, ship in ipairs(before) do
        if not now[ship.id] and Registry:hasEntity(ship) then CommsReach.use(ship, "fleet", false) end
    end
    CommsReach.use(playerShip, "fleet", #linked > 0)
end

---The most any ship makes of a contact, from what each of them does.
---@param contact FleetContact
---@return integer
local function mostOf(contact)
    local most = 0
    for _, tier in pairs(contact.by) do most = math.max(most, tier) end
    return most
end

---Drops what was heard by a ship that isn't linked, the contacts that nothing is left of, and the signatures nobody
---has asked for lately.
function FleetContacts:prune()
    for id, contact in pairs(self.contacts) do
        for by in pairs(contact.by) do
            if not self.isLinked[by] then contact.by[by] = nil end
        end
        contact.tier = mostOf(contact)
        if contact.tier == 0 or not Registry:hasEntity(contact.entity) then self.contacts[id] = nil end
    end
    local since = self.clock - self.keepS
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
        own.signature:step(math.min(since, self.keepS), at)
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

-- What the ship that listens hears, by entity id, filled anew each time.
local hears = {}

---A ship's turn: it listens, and what it hears is the fleet's; what it heard before and doesn't now, it has lost.
---@param ship Entity
---@param playerShip Entity
function FleetContacts:listen(ship, playerShip)
    local from = Registry:hasEntity(ship) and SensorSystem():positionOf(ship)
    if not from then return end
    local state = SensorModel.newState(SensorSystem():dialsFor(ship))
    state.objects = self:objectsRound(ship, from, playerShip)
    clearTable(hears)
    for o, result in pairs(SensorModel.evaluate(state)) do
        if result.tier >= 1 and not SensorKinds[o.kind].natural then
            hears[o.entity.id] = true
            self:note(ship, o, result.tier)
        end
    end
    for id, contact in pairs(self.contacts) do
        if contact.by[ship.id] and not hears[id] then self:lose(ship, contact) end
    end
end

---A ship doesn't hear a contact any more. It goes when no other does.
---@param ship Entity
---@param contact FleetContact
function FleetContacts:lose(ship, contact)
    contact.by[ship.id] = nil
    contact.tier = mostOf(contact)
    if contact.tier == 0 then self.contacts[contact.entity.id] = nil end
end

---Keeps what a ship makes of an object.
---@param ship Entity
---@param o SensorObject
---@param tier integer 1 or more
function FleetContacts:note(ship, o, tier)
    local id = o.entity.id
    local contact = self.contacts[id]
    if not contact then
        contact = { entity = o.entity, tier = 0, by = {},
            object = { entity = o.entity, pos = { x = 0, y = 0, z = 0 } } }
        self.contacts[id] = contact
    end
    -- By the signature it has now: another once it comes near the player's ship, or leaves it.
    setmetatable(contact.object, getmetatable(o))
    local before = contact.by[ship.id]
    contact.by[ship.id] = tier
    if tier >= contact.tier then
        contact.tier = tier
    elseif before == contact.tier then
        -- It made the most of it, and makes less now.
        contact.tier = mostOf(contact)
    end
end

return FleetContacts()
