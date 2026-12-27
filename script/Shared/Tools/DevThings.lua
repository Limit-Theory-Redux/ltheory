local Registry         = require("Core.ECS.Registry")
local ShipKinds        = require("Shared.Definitions.ShipKindDefs")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local Items            = require("Shared.Registries.Items")
local ScaleConfig      = require("Config.Gen.UniverseScaleConfig")
local FrameScheduler   = require("Shared.Tools.FrameScheduler")
local DevSpawner       = require("Shared.Tools.DevSpawner")
local DevRealms        = require("Shared.Tools.DevRealms")

---Makes things for testing by the player's ship, as the game makes its own: stations, ore fields, wrecks and lost
---cargo. `DevSpawner` places them clear of every body, one at a time, and says how it went.
---@class DevThings
---@field made Entity|nil The last station, wreck or canister, or a field's first rock
local DevThings = { made = nil }

-- An ore field as a system's layout has them (`SpawnerSystem:populate`), in game units.
local FIELD = { halfExtent = 1.0, count = 8, minRadius = 0.06, maxRadius = 0.1, gap = 0.25, quantity = 400,
    regrowPerSecond = 0.5 }
-- Room for a canister, metres.
local CANISTER_M = 20

local function spawner()
    return require("Modules.Spawning.Systems.SpawnerSystem")
end

---@param distanceM number
---@param radius number Game units
---@return Position|nil # None when there is no room: the player is told what is in the way
local function placeFor(distanceM, radius)
    local places, why = DevSpawner.placesBy({ radius }, ScaleConfig:toGameUnits(distanceM, "starSystem"))
    if not places[1] then DevSpawner:say("Nothing made. " .. (why or "No free space there")) end
    return places[1]
end

---The player knows what was just made: it shows on the map with its name.
---@param isIt fun(thing: DiscoveryThing): boolean
local function tell(isIt)
    local DiscoverySystem = require("Modules.Discovery.Systems.DiscoverySystem")
    DiscoverySystem:refresh()
    for _, thing in ipairs(DiscoverySystem.things) do
        if isIt(thing) then
            DiscoverySystem:learn(thing, require("Shared.Definitions.DiscoveryDefs").Level.Surveyed, "told")
        end
    end
end

---The station kinds, by name.
---@return string[] keys Of `StationEconomyDefs`
function DevThings.stationKinds()
    local kinds = {}
    for kind in pairs(StationEconomies) do kinds[#kinds + 1] = kind end
    table.sort(kinds, function(a, b) return StationEconomies[a].name < StationEconomies[b].name end)
    return kinds
end

---The ores the game's own fields hold.
---@return ItemDefinition[]
function DevThings.ores()
    return require("Modules.Spawning.Managers.EconomyPlanner").ORES
end


---A working station of a kind, the player's or a realm's (a den: the pirates').
---@param kind string
---@param mine boolean
---@param distanceM number
---@return boolean started
function DevThings:station(kind, mine, distanceM)
    return DevSpawner:run(function()
        local s, owner, whose = spawner(), require("Modules.Player.Managers.PlayerManager"):getPlayer(), "yours"
        if not mine then
            local entry = kind == "Den" and DevRealms.pirates() or DevRealms.friend()
            if not entry then return DevSpawner:say("Nothing made: no such realm is known here") end
            owner, whose = entry.leader, "of " .. DevRealms.nameOf(entry)
        end
        local seed = s.rng:get31()
        local place = placeFor(distanceM, ScaleConfig:toGameUnits(s:stationRadiusM(kind, seed), "starSystem"))
        if not place then return end
        DevSpawner.report = "Building a station: " .. StationEconomies[kind].name
        local station = s:spawnStation({ kind = kind, position = place, owner = owner, seed = seed })
        self.made = station
        tell(function(thing) return thing.entity == station end)
        DevSpawner:say(string.format("Made a station: %s, %s", StationEconomies[kind].name, whose))
    end)
end

---A field of rocks with an ore.
---@param ore ItemDefinition
---@param distanceM number
---@return boolean started
function DevThings:oreField(ore, distanceM)
    return DevSpawner:run(function()
        local place = placeFor(distanceM, FIELD.halfExtent * math.sqrt(3) + FIELD.maxRadius)
        if not place then return end
        local s, spec = spawner(), { centre = place, item = ore }
        for key, value in pairs(FIELD) do spec[key] = value end
        local rocks = s:spawnOreField(spec)
        self.made = rocks[1]
        local field = #s.fields
        tell(function(thing) return thing.what == "field" and thing.index == field end)
        DevSpawner:say(string.format("Made an ore field of %d rocks: %s", #rocks, Items:displayName(ore.id)))
    end)
end

---The wreck of a ship of a kind, whole, with its scrap and the parts that came through.
---@param kind string A key of `ShipKindDefs`
---@param distanceM number
---@return boolean started
function DevThings:wreck(kind, distanceM)
    return DevSpawner:run(function()
        local s, words = spawner(), DevSpawner.wordsFor(kind)
        local world, seed = s.world, s.rng:get31()
        DevSpawner.report = "Building the wreck: " .. words
        while not DevSpawner.isHullMade(nil, kind, seed) do FrameScheduler:nextFrame() end
        if s.world ~= world then return DevSpawner:say("Nothing made: you left before the wreck was ready") end
        local config = s.hullConfigOf(ShipKinds[kind], {})
        local place = placeFor(distanceM, s.scaleOf(config, seed))
        if not place then return end
        self.made = require("Modules.Salvage.Systems.WreckSystem"):wreck({ kind = kind, seed = seed,
            generation = config.generation, hull = config.hull, name = s:nextName(ShipKinds[kind].name),
            position = place, velocity = Vec3d(0, 0, 0) })
        DevSpawner:say("Made a wreck: " .. words)
    end)
end

---A canister of goods, adrift.
---@param item ItemDefinition
---@param units integer
---@param distanceM number
---@return boolean started
function DevThings:canister(item, units, distanceM)
    return DevSpawner:run(function()
        local place = placeFor(distanceM, ScaleConfig:toGameUnits(CANISTER_M, "starSystem"))
        if not place then return end
        local CanisterSystem = require("Modules.Salvage.Systems.CanisterSystem")
        self.made = CanisterSystem:place({ position = place, cargo = { [item.id] = units } })
        DevSpawner:say(string.format("Made a canister: %d %s", units, Items:displayName(item.id)))
    end)
end

---Whether what was made last is still there.
---@return boolean
function DevThings:isThere()
    return self.made ~= nil and Registry:hasEntity(self.made)
end

return DevThings
