local Registry            = require("Core.ECS.Registry")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local NameComponent       = require("Modules.Core.Components.NameComponent")
local ConstructComponents = require("Modules.Constructs.Components")
local ContactIndex        = require("Modules.Constructs.Systems.ContactIndex")
local DockingSystem       = require("Modules.Docking.Systems.DockingSystem")
local PlayerStance        = require("Modules.Player.Managers.PlayerStance")
local SensorComponents    = require("Modules.Sensors.Components")
local SpawnerSystem       = require("Modules.Spawning.Systems.SpawnerSystem")
local HullClasses         = require("Shared.Economy.HullClasses")
local ShipKindDefs        = require("Shared.Definitions.ShipKindDefs")

---The signatures of the ships and stations near the player's ship, in a normal game: the nearest
---`maxShips` ships and `maxStations` stations within `range` have one, and it goes when they leave.
---A sensor compares every signature with every other, so a system's thousand ships never have one at
---once. Once every `interval` seconds the nearest are found again and what their signatures say (stance,
---shields, whether they thrust) is brought up to date.
---
---A ship's power draw goes by its hull size, a station's is one figure for all.
---@class NearbySignatures
---@overload fun(self: NearbySignatures): NearbySignatures class internal
---@overload fun(): NearbySignatures class external
local NearbySignatures = Class("NearbySignatures", function(self)
    self.range = UniverseScaleConfig:toGameUnits(100e3, "starSystem") -- the radar's rim
    self.maxShips, self.maxStations = 64, 16
    self.interval = 1
    self:clear()
end)

-- A thing with a signature counts as this much nearer than it is, so two at the edge don't swap places
-- every time.
local KEEP = 0.85

local Hulls = Enums.ShipHulls
-- Power draw by hull size, MW.
local SHIP_MW = {
    [Hulls.Solo] = 30, [Hulls.Small] = 50, [Hulls.Compact] = 100, [Hulls.Medium] = 200, [Hulls.Large] = 400,
    [Hulls.VeryLarge] = 500,
}
local STATION_MW = 500
-- How a stance reads as a signature's standing.
local STANDING = { own = "owned", friendly = "friendly", neutral = "neutral", hostile = "hostile" }

---Forgets the signed things (another scene); their signatures went with it.
function NearbySignatures:clear()
    -- Half an interval off the sensors' own (`SensorComponent`), so the two don't fall on one frame.
    self.untilRun = self.interval / 2
    ---@type table<integer, Entity> The things it gave a signature, by id
    self.signed = {}
end

---The nearest `max` of a spawner's records' entities to `from`: contacts that aren't docked or destroyed.
---@param records { entity: Entity, kind: string }[]
---@param from ContactRow
---@param max integer
---@return { entity: Entity, kind: string }[]
function NearbySignatures:nearest(records, from, max)
    local found, d2s, r2 = {}, {}, self.range * self.range
    for _, record in ipairs(records) do
        local id = record.entity.id
        local row = id ~= from.id and ContactIndex:get(id)
        if row and not row.destroyed then
            local dx, dy, dz = row.x - from.x, row.y - from.y, row.z - from.z
            local d2 = dx * dx + dy * dy + dz * dz
            if self.signed[id] then d2 = d2 * KEEP * KEEP end
            if d2 < r2 and not DockingSystem:isDocked(record.entity) then
                found[#found + 1] = record
                d2s[record] = d2
            end
        end
    end
    table.sort(found, function(a, b)
        if d2s[a] ~= d2s[b] then return d2s[a] < d2s[b] end
        return a.entity.id < b.entity.id
    end)
    for i = #found, max + 1, -1 do found[i] = nil end
    return found
end

---What a sensor can pick up of a ship or a station.
---@param record { entity: Entity, kind: string }
---@param isStation boolean
---@return SensorSignatureArgs
local function argsOf(record, isStation)
    local name = record.entity:get(NameComponent)
    if isStation then
        return { kind = "station", label = "Station", name = name and name:getName(), mw = STATION_MW }
    end
    local def, hull = ShipKindDefs[record.kind], HullClasses:sizeOf(record.kind)
    return { kind = "ship", label = def and def.name or "Ship", name = name and name:getName(), hull = hull,
        mw = SHIP_MW[hull] }
end

---Brings what a signature says of its entity up to date.
---@param entity Entity
---@param playerShip Entity
local function refresh(entity, playerShip)
    local object = entity:get(SensorComponents.SensorSignature):getObject()
    object.standing = STANDING[PlayerStance.of(entity, playerShip)]
    local defense = entity:get(ConstructComponents.Defense)
    local maxShield = defense and defense:getMaxShield() or 0
    object.shield = maxShield > 0 and defense:getCurrentShield() / maxShield or nil
    local controls = entity:get(ConstructComponents.ControlInput)
    object.activity = controls and controls:getThrustForward() > 0.1 and "thrust" or "idle"
end

---Finds the nearest things again, once its interval is up.
---@param playerShip Entity
---@param dt number seconds since the last call
function NearbySignatures:update(playerShip, dt)
    self.untilRun = self.untilRun - dt
    if self.untilRun > 0 then return end
    self.untilRun = self.interval
    local from = ContactIndex:get(playerShip.id)
    if not from then return end

    local signed = {}
    local function sign(records, max, isStation)
        for _, record in ipairs(self:nearest(records, from, max)) do
            local entity = record.entity
            if not entity:get(SensorComponents.SensorSignature) then
                entity:add(SensorComponents.SensorSignature(argsOf(record, isStation)))
            end
            refresh(entity, playerShip)
            signed[entity.id] = entity
        end
    end
    sign(SpawnerSystem:getAgents(), self.maxShips, false)
    sign(SpawnerSystem:getStations(), self.maxStations, true)
    for id, entity in pairs(self.signed) do
        if not signed[id] and Registry:hasEntity(entity) and entity:get(SensorComponents.SensorSignature) then
            entity:remove(SensorComponents.SensorSignature)
        end
    end
    self.signed = signed
end

return NearbySignatures()
