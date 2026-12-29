local Registry = require("Core.ECS.Registry")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local QueryKinds = require("Shared.Query.QueryKinds")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")

local Level = DiscoveryDefs.Level

-- Design: doc/script/discovery.md (A system as last seen)

---What a star system looked like to the player when they left it: its bodies, stations, gates, ore
---fields, belts and lasting signals, as plain data, of what they had located (all of it with discovery
---off). Taken as they leave (`capture`) and kept in the system's atlas entry (`AtlasSystem.seen`), so it
---is saved with the atlas; the next visit takes it again. The map shows it (`MapRemembered`). Its wrecks
---are none of it: `LeftWrecks` keeps them.
---
---A body is where it was: a system the player is not in does not run, and is built again as it was.
---@class SystemMemory
local SystemMemory = {}

---@class SeenThing
---@field key string|nil Its key in the atlas (nil for a gate, and a station built since the player came)
---@field what string "star", "planet", "moon", "station", "gate", "field" or "signal"
---@field name string As the player knew it
---@field level integer What they knew of it (`DiscoveryDefs.Level`)
---@field x number Game units
---@field y number
---@field z number
---@field radius number
---@field type string|integer|nil A body's type
---@field kelvin number|nil A star's temperature
---@field faction string|nil A surveyed station's faction
---@field own boolean|nil It is the player's
---@field toward integer|nil The system a gate leads to
---@field state string|nil And its state (`GalaxyGates`)
---@field orbit SeenOrbit|nil

---@class SeenOrbit
---@field r number Semi-major axis
---@field tilt number Inclination, radians
---@field node number|nil
---@field periapsis number|nil
---@field eccentricity number|nil
---@field width number|nil A belt's or ring's
---@field x number The middle of what it goes round
---@field y number
---@field z number
---@field parent string|nil And its key

---@class SeenSystem
---@field at number The economy's time the player left
---@field x number Its star's place
---@field y number
---@field z number
---@field reach number How far the system reaches from there
---@field things SeenThing[]
---@field belts SeenOrbit[] Its belts and rings

---The orbit of `entity` of semi-major axis `r` round its parent, or nil without one.
---@param entity Entity
---@param r number|nil
---@param tilt number|nil
---@return SeenOrbit|nil
local function orbitRound(entity, r, tilt)
    local parent = entity:get(require("Modules.Core.Components").Parent)
    parent = parent and parent:getParent()
    if not parent or not r or r <= 0 then return nil end
    local p = QueryKinds.positionOf(parent)
    return p and { r = r, tilt = tilt or 0, x = p.x, y = p.y, z = p.z, parent = Atlas:keyOf("entity", parent.id) } or nil
end

---A body's orbit, or nil.
---@param entity Entity
---@return SeenOrbit|nil
local function orbitOf(entity)
    local orbit = entity:get(require("Modules.Spatial.Components").Orbit)
    local out = orbit and orbitRound(entity, orbit:getOrbitRadius(), orbit:getInclination())
    if out then
        out.node, out.periapsis, out.eccentricity = orbit:getNode(), orbit:getPeriapsis(), orbit:getEccentricity()
    end
    return out
end

---What was known of a thing of the live system at `level`, or nil without a place.
---@param thing DiscoveryThing
---@param level integer
---@param own boolean
---@return SeenThing|nil
local function seenThing(thing, level, own)
    local p = DiscoveryThings.positionOf(thing)
    if not p then return nil end
    local entity, surveyed = thing.entity, own or level >= Level.Surveyed
    local out = {
        key = Atlas:keyOf(thing.space, thing.key), what = thing.what, level = level, x = p.x, y = p.y, z = p.z,
        radius = thing.radius, own = own or nil,
        name = surveyed and DiscoveryThings.fullName(thing.what, entity) or DiscoveryThings.kindName(thing.what, entity),
    }
    if thing.what == "field" then
        local spec = require("Modules.Spawning.Systems.SpawnerSystem").fields[thing.index]
        local item = surveyed and require("Shared.Registries.Items"):getDefinition(spec.item)
        -- One named for a legend by that name; "IronOre" reads "Iron Ore".
        out.name = surveyed and spec.name or item and item.name:gsub("(%l)(%u)", "%1 %2") .. " field" or out.name
    elseif thing.what == "station" then
        local faction = surveyed and require("Modules.Factions.Managers.FactionManager"):factionOf(entity)
        local data = faction and faction:get(require("Modules.Factions.Components").Faction)
        out.faction = data and data:getName()
    elseif thing.what ~= "signal" and thing.what ~= "sight" then
        local type = entity:get(require("Modules.Core.Components").Type)
        out.type = type and type:getSubtype()
        local kelvin = entity:get(require("Modules.CelestialObjects.Components").Temperature)
        out.kelvin = thing.what == "star" and kelvin and kelvin:getTemperature() or nil
        out.orbit = orbitOf(entity)
    end
    return out
end

---The belts and rings of the bodies the player knows.
---@param known table<integer, boolean> Those bodies, by entity id
---@return SeenOrbit[]
local function seenBelts(known)
    local Celestial = require("Modules.CelestialObjects.Components")
    local Parent = require("Modules.Core.Components").Parent
    local belts = {}
    for _, marker in ipairs({ Celestial.AsteroidBelt, Celestial.AsteroidRing }) do
        for entity in Registry:view(marker) do
            local data, parent = entity:get(Celestial.AsteroidBeltData), entity:get(Parent)
            parent = parent and parent:getParent()
            local body = parent and DiscoveryThings.bodyKind(parent)
            if data and (not body or known[parent.id]) then
                local belt = orbitRound(entity, data:getOrbitRadius(), data:getInclination())
                if belt then
                    belt.width = data:getWidth() or 0
                    belts[#belts + 1] = belt
                end
            end
        end
    end
    return belts
end

---The gates: every traveller knows where they are.
---@param things SeenThing[] Added to
local function addGates(things)
    local Travel = require("Modules.Travel")
    for entity in Registry:view(Travel.Components.Gate) do
        local gate, p = entity:get(Travel.Components.Gate), QueryKinds.positionOf(entity)
        local record = Travel.GateManager.gates and Travel.GateManager.gates.list[gate.gateId]
        if p then
            things[#things + 1] = { what = "gate", name = "Gate", level = Level.Mapped, x = p.x, y = p.y, z = p.z,
                radius = 0, toward = gate.toward, state = record and record.state or "active" }
        end
    end
end

---Takes the live system as the player knows it into its atlas entry, before it is torn down.
---@param systemId integer|nil
---@return SeenSystem|nil
function SystemMemory:capture(systemId)
    local system = Atlas:systemOf(systemId, true)
    if not system then return nil end
    local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
    local reach, origin = DiscoveryThings.reach()
    local things, known = {}, {}
    for _, thing in ipairs(DiscoveryThings.list()) do
        local own = thing.what == "station" and PlayerAssets:owns(thing.entity) == true
        local level = Knowledge:levelOf(thing.space, thing.key)
        local lasting = thing.what ~= "zone" and (thing.what ~= "signal" or Atlas:keyOf(thing.space, thing.key) ~= nil)
        local seen = lasting and (own or level >= Level.Located) and seenThing(thing, level, own)
        if seen then
            things[#things + 1] = seen
            if thing.entity then known[thing.entity.id] = true end
            if seen.what ~= "signal" and seen.what ~= "sight" then
                local d = math.sqrt((seen.x - origin.x) ^ 2 + (seen.y - origin.y) ^ 2 + (seen.z - origin.z) ^ 2)
                reach = math.max(reach, d + seen.radius)
            end
        end
    end
    addGates(things)
    system.seen = {
        at = require("Modules.Economy.Systems.MarketplaceSystem"):now(), x = origin.x, y = origin.y, z = origin.z,
        reach = reach, things = things, belts = seenBelts(known),
    }
    Atlas:touch()
    Log.Info("SystemMemory: %d things of system %d remembered", #things, systemId)
    return system.seen
end

---A system as the player last saw it, or nil for one they never left (never came to, or are in: a visit
---leaves the last one's behind).
---@param systemId integer|nil
---@return SeenSystem|nil
function SystemMemory:of(systemId)
    if systemId == Atlas.here then return nil end
    local system = Atlas:systemOf(systemId)
    return system and system.seen
end

---The live entity of a thing remembered of the live system: by its atlas key, or without one a station by
---its name (one built since the player had last come had no key). Nil when it is gone, or was no entity.
---@param key string|nil
---@param what string
---@param name string
---@return Entity|nil
function SystemMemory:find(key, what, name)
    if key then
        for id, liveKey in pairs(Atlas.liveKeys) do
            if liveKey == key then return (Registry:alive(id)) end
        end
        return nil
    end
    if what ~= "station" then return nil end
    local byName
    for station in Registry:view(require("Modules.Constructs.Components").SpaceStation) do
        if DiscoveryThings.ownName(station) == name and (not byName or station.id < byName.id) then byName = station end
    end
    return byName
end

return SystemMemory
