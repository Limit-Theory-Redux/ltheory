local Registry = require("Core.ECS.Registry")
local QueryKinds = require("Shared.Query.QueryKinds")
local ZoneSphere = require("Shared.Helpers.ZoneSphere")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")

-- Design: doc/script/discovery.md

---The live system's knowable things, as the discovery system reads them: each body, station, ore
---field, zone and signal with where it is, how large and what it is; and the system's reach (how far
---its farthest body or belt lies from its star), which the discovery ranges are fractions of. The
---list is made again when asked to (`refresh`), not every tick: lasting things change seldom.
---@class DiscoveryThings
local DiscoveryThings = {}

---@class DiscoveryThing
---@field space KnowledgeSpace
---@field key integer
---@field what string "star", "planet", "moon", "station", "field", "zone", "signal" or "sight"
---@field entity Entity|nil
---@field index integer|nil A field's index
---@field radius number Its own size (game units)
---@field size number Its ranges' scale (1 for a typical one of its kind)
---@field strength number|nil A signal's
---@field nearOnly boolean|nil Surveyed only from as near as its own size asks (a false call: `LureSystem`)

local function M(path) return require(path) end

---An entity's own size: its body's radius, else its scale.
---@param entity Entity
---@return number game units
function DiscoveryThings.radiusOf(entity)
    local Physics = M("Modules.Physics.Components")
    local rbc = entity:get(Physics.RigidBody)
    local rb = rbc and rbc:getRigidBody()
    if rb then return rb:getBoundingRadius() end
    local transform = entity:get(Physics.Transform)
    return transform and transform:getScale() or 0
end

---Where a thing is now.
---@param thing DiscoveryThing
---@return Position|nil
function DiscoveryThings.positionOf(thing)
    if thing.what == "field" then
        local spec = (M("Modules.Spawning.Systems.SpawnerSystem").fields or {})[thing.index]
        local c = spec and spec.centre
        return c and Position(c[1], c[2], c[3]) or nil
    end
    local entity = thing.entity
    if not entity or not Registry:hasEntity(entity) then return nil end
    if thing.what == "zone" then return ZoneSphere.centre(entity) end
    if thing.what == "signal" then return entity:get(M("Modules.Discovery.Components").Signal):position() end
    return QueryKinds.positionOf(entity)
end

---What a body entity is: "star", "planet" or "moon", or nil.
---@param entity Entity
---@return string|nil
function DiscoveryThings.bodyKind(entity)
    local Celestial = M("Modules.CelestialObjects.Components")
    if entity:get(Celestial.Star) then return "star" end
    if entity:get(Celestial.Planet) then return "planet" end
    if entity:get(Celestial.Moon) then return "moon" end
    return nil
end

---What an entity is to discovery ("star", "planet", "moon", "station", "zone", "signal" or "sight"), or nil
---for one not discovered for good (a ship).
---@param entity Entity
---@return string|nil
function DiscoveryThings.whatOf(entity)
    local body = DiscoveryThings.bodyKind(entity)
    if body then return body end
    if entity:get(M("Modules.Constructs.Components").SpaceStation) then return "station" end
    if entity:get(M("Modules.Discovery.Components").Signal) then return "signal" end
    if entity:get(M("Modules.Spatial.Components").Zone) then return "zone" end
    if entity:get(M("Modules.Sights.Components").Sight) then return "sight" end
    return nil
end

-- What a located thing is called before it is surveyed, by what it is.
local KIND_NAMES = { star = "Star", planet = "Planet", moon = "Moon", station = "Station", zone = "Zone", field = "Ore field",
    comet = "Comet", sight = "Sight" }

---What a thing of `what` reads as once located but not yet surveyed.
---@param what string
---@param entity Entity|nil A signal's entity, whose kind names it
---@return string
function DiscoveryThings.kindName(what, entity)
    if what == "signal" and entity then
        local signal = entity:get(M("Modules.Discovery.Components").Signal)
        return M("Modules.Discovery.Systems.SignalSystem").kindName(signal and signal.kind)
    end
    if what == "zone" and entity and entity:get(M("Modules.Weather.Components").Storm) then return "Ion storm" end
    if what == "sight" and entity then
        local sight = entity:get(M("Modules.Sights.Components").Sight)
        return sight and KIND_NAMES[sight:getKind()] or KIND_NAMES.sight
    end
    return KIND_NAMES[what] or "Unknown"
end

---An entity's own name, or nil while nothing has named it.
---@param entity Entity|nil
---@return string|nil
function DiscoveryThings.ownName(entity)
    local c = entity and entity:get(M("Modules.Core.Components.NameComponent"))
    return c and c:getOwnName()
end

---What a thing is called once surveyed: its own name, or its kind when it has none.
---@param what string
---@param entity Entity|nil
---@return string
function DiscoveryThings.fullName(what, entity)
    return DiscoveryThings.ownName(entity) or DiscoveryThings.kindName(what, entity)
end

---The name an entity shows under what the player knows: `name` once surveyed, its kind once
---located, nil while it is unknown or only detected. A thing discovery does not keep (a ship) and
---everything with discovery off shows `name`.
---@param entity Entity
---@param name string
---@return string|nil
function DiscoveryThings.shownName(entity, name)
    local Knowledge = M("Modules.Discovery.Managers.Knowledge")
    if not Knowledge:enabled() then return name end
    local what = DiscoveryThings.whatOf(entity)
    if not what then return name end
    local level = Knowledge:levelOf("entity", entity.id)
    if level >= DiscoveryDefs.Level.Surveyed then return name end
    if level >= DiscoveryDefs.Level.Located then return DiscoveryThings.kindName(what, entity) end
    return nil
end

local function median(list)
    if #list == 0 then return nil end
    table.sort(list)
    return list[math.floor((#list + 1) / 2)]
end

---Whether `a` and `b` are the same thing (its key in its key space).
---@param a DiscoveryThing
---@param b DiscoveryThing
---@return boolean
function DiscoveryThings.same(a, b)
    return a.space == b.space and a.key == b.key
end

---Every knowable thing of the live system.
---@return DiscoveryThing[]
function DiscoveryThings.list()
    local Celestial = M("Modules.CelestialObjects.Components")
    local out = {}
    local radii = { planet = {}, moon = {} }
    for _, marker in ipairs({ { Celestial.Star, "star" }, { Celestial.Planet, "planet" }, { Celestial.Moon, "moon" } }) do
        for entity in Registry:view(marker[1]) do
            local r = DiscoveryThings.radiusOf(entity)
            out[#out + 1] = { space = "entity", key = entity.id, what = marker[2], entity = entity, radius = r, size = 1 }
            if radii[marker[2]] then table.insert(radii[marker[2]], r) end
        end
    end
    -- A body's ranges grow with the root of its size over its kind's median, between half and twice.
    local typical = { planet = median(radii.planet), moon = median(radii.moon) }
    for _, thing in ipairs(out) do
        local t = typical[thing.what]
        if t and t > 0 and DiscoveryDefs.Things[thing.what].size then
            thing.size = math.max(0.5, math.min(2, math.sqrt(thing.radius / t)))
        end
    end
    -- A station's ranges are a body's of size 1; an asteroid base's signal is as faint as its `stealth`.
    local AsteroidBase = M("Modules.Constructs.Components").AsteroidBase
    for entity in Registry:view(M("Modules.Constructs.Components").SpaceStation) do
        local base = entity:get(AsteroidBase)
        out[#out + 1] = { space = "entity", key = entity.id, what = "station", entity = entity,
            radius = DiscoveryThings.radiusOf(entity), size = base and base:getStealth() or 1 }
    end
    for index, spec in ipairs(M("Modules.Spawning.Systems.SpawnerSystem").fields or {}) do
        out[#out + 1] = { space = "field", key = index, what = "field", index = index, radius = spec.halfExtent or 1, size = 1 }
    end
    for zone in Registry:view(M("Modules.Spatial.Components").Zone) do
        local r = ZoneSphere.radius(zone)
        -- A zone that rides a body (a station's no-fly sphere) is known with its body.
        if r and not ZoneSphere.carrier(zone) then
            out[#out + 1] = { space = "entity", key = zone.id, what = "zone", entity = zone, radius = r, size = 1 }
        end
    end
    for entity, signal in Registry:view(M("Modules.Discovery.Components").Signal) do
        out[#out + 1] = {
            space = "entity", key = entity.id, what = "signal", entity = entity, radius = math.max(signal.radius, 1e-3),
            size = 0.6 + 0.8 * signal.strength, strength = signal.strength, nearOnly = signal.lure,
        }
    end
    for entity in Registry:view(M("Modules.Sights.Components").Sight) do
        out[#out + 1] = { space = "entity", key = entity.id, what = "sight", entity = entity,
            radius = DiscoveryThings.radiusOf(entity), size = 1 }
    end
    return out
end

---How far the system reaches from its star: its farthest body or belt (at least 1).
---@return number reach, Position origin
function DiscoveryThings.reach()
    local Celestial = M("Modules.CelestialObjects.Components")
    local origin
    for star in Registry:view(Celestial.Star) do
        origin = QueryKinds.positionOf(star)
        break
    end
    origin = origin or Position(0, 0, 0)
    local reach = 1
    for _, marker in ipairs({ Celestial.Planet, Celestial.Moon }) do
        for entity in Registry:view(marker) do
            reach = math.max(reach, QueryKinds.positionOf(entity):distance(origin) + DiscoveryThings.radiusOf(entity))
        end
    end
    for _, marker in ipairs({ Celestial.AsteroidBelt, Celestial.AsteroidRing }) do
        for entity in Registry:view(marker) do
            local belt = entity:get(Celestial.AsteroidBeltData)
            local r = belt and belt:getOrbitRadius()
            if r then reach = math.max(reach, r + (belt:getWidth() or 0) * 0.5) end
        end
    end
    return reach, origin
end

---What the player knows at the start of a game, for `Knowledge:begin`: the star, the planet nearest
---the player's ship (home), its stations (those nearer it than any other planet), every body and
---station, and (from the history) the systems the start system's holder holds.
---@param ship Entity|nil
---@param here integer|nil The live system's galaxy id
---@param model CivModel|nil
---@return table
function DiscoveryThings.home(ship, here, model)
    local Celestial = M("Modules.CelestialObjects.Components")
    local home = { stations = {}, bodies = {}, allStations = {}, system = here, charted = {} }
    local shipPos = ship and Registry:hasEntity(ship) and QueryKinds.positionOf(ship) or nil
    for star in Registry:view(Celestial.Star) do
        home.star = home.star or star
    end
    local planets = {}
    for planet in Registry:view(Celestial.Planet) do planets[#planets + 1] = planet end
    local best
    for _, planet in ipairs(planets) do
        local d = shipPos and QueryKinds.positionOf(planet):distance(shipPos) or 0
        if not best or d < best then home.planet, best = planet, d end
    end
    for _, thing in ipairs(DiscoveryThings.list()) do
        if thing.what == "star" or thing.what == "planet" or thing.what == "moon" then
            home.bodies[#home.bodies + 1] = thing
        end
    end
    for station in Registry:view(M("Modules.Constructs.Components").SpaceStation) do
        home.allStations[#home.allStations + 1] = station
        local p = QueryKinds.positionOf(station)
        local nearest, nd
        for _, planet in ipairs(planets) do
            local d = QueryKinds.positionOf(planet):distance(p)
            if not nd or d < nd then nearest, nd = planet, d end
        end
        if home.planet and nearest and nearest.id == home.planet.id then home.stations[#home.stations + 1] = station end
    end
    local civ = model and here and model.systems[here]
    if civ and civ.owner then
        for id, s in pairs(model.systems) do
            if s.owner == civ.owner and id ~= here then home.charted[#home.charted + 1] = id end
        end
        table.sort(home.charted)
    end
    return home
end

return DiscoveryThings
