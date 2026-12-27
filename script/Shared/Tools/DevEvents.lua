local Registry        = require("Core.ECS.Registry")
local Economy         = require("Modules.Economy.Components")
local FactionManager  = require("Modules.Factions.Managers.FactionManager")
local PeopleManager   = require("Modules.People.Managers.PeopleManager")
local AgentCommands   = require("Modules.Economy.Managers.AgentCommands")
local PlayerManager   = require("Modules.Player.Managers.PlayerManager")
local MissionManager  = require("Modules.Missions.Managers.MissionManager")
local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")
local LawLedger       = require("Shared.Law.LawLedger")
local ScaleConfig     = require("Config.Gen.UniverseScaleConfig")
local DevBuild        = require("Shared.Tools.DevBuild")
local DevCheats       = require("Shared.Tools.DevCheats")
local DevRealms       = require("Shared.Tools.DevRealms")
local DevSpawner      = require("Shared.Tools.DevSpawner")

---What the developer tools start by the player's ship: fights, hunts, signals, storms, and the mission's next step.
---Each goes on by the game's own rules once begun. What takes frames runs in `DevSpawner`, which says how it went.
---@class DevEvents
---@field made Entity[] The ships of the last fight
---@field signal Entity|nil The last signal made
local DevEvents = { made = {}, signal = nil }

-- How far off a fight's ships appear, metres.
local NEAR_M = 4000
-- What a fight's sides are worth, in solo hulls (a war fleet's) or fighters (a patrol's), and how many pirates come.
local BATTLE_WORTH, STRIKE_WORTH, PATROL_WORTH, PIRATES = 12, 6, 4, 4
-- How much there is at a signal's place.
local SITE_AMOUNT = 4
-- How far off a signal is, metres, and how many offences make a realm hunt at the most.
local SIGNAL_M, OFFENCES = 20000, 40
-- Economy seconds hunters get to appear before it is given up.
local HUNT_S = 60
local OLD_YEARS = 80

local function spawner() return require("Modules.Spawning.Systems.SpawnerSystem") end
local function weather() return require("Modules.Weather.Systems.WeatherSystem") end
local function missions() return require("Modules.Missions.Systems.MissionSystem") end
local function guide() return require("Modules.Missions.Sources.GuideMissions") end
local function historyModel()
    local last = require("Modules.History").Genesis.last
    return last and last.model
end

------------------------------------------------------------------------------
-- Fights

---Gives ships an order, those that can take it.
---@param ships Entity[]
---@param kind string A key of `AgentCommands.Kinds`
---@param targetOf fun(index: integer): Entity|nil
---@return integer ordered
local function command(ships, kind, targetOf)
    local ordered = 0
    for i, ship in ipairs(ships) do
        local agent, target = PeopleManager:commandOf(ship, Economy.EconomyAgent), targetOf(i)
        if agent and target and not AgentCommands:canTake(ship, kind, target) then
            AgentCommands:issue(ship, agent, kind, target)
            ordered = ordered + 1
        end
    end
    return ordered
end

---The ships a realm sends to war: made up as the game's own war fleets are.
---@param worth number In solo hulls
---@return { kind: string, count: integer }[]
local function warWing(worth) return require("Shared.Definitions.WarFleetDefs").compose(worth) end

---The ships of one side of a fight, once the game has run on and they have their captains.
---@param entry SpawnedFaction
---@param near Entity
---@param wing { kind: string, count: integer }[]
---@return Entity[] # None when they couldn't be made or got no captains: `DevSpawner` has said why
local function sideOf(entry, near, wing)
    local ships = {}
    for _, part in ipairs(wing) do
        for _, ship in ipairs(DevSpawner:makeShips({ kind = part.kind, count = part.count, distanceM = NEAR_M,
            entry = entry, near = near, side = DevSpawner.Side.Friendly, quiet = true })) do
            ships[#ships + 1] = ship
        end
        if not Registry:hasEntity(near) then break end
    end
    for _, ship in ipairs(ships) do DevEvents.made[#DevEvents.made + 1] = ship end
    local late = DevSpawner.awaitCaptains(ships)
    if not late then return ships end
    DevSpawner:say(late == "left" and "Nothing happens: you left before the ships were ready"
        or "The ships are here, but they got no captains to give orders to")
    return {}
end

---@param work fun()
---@return boolean started
local function fight(work)
    return DevSpawner:run(function()
        DevSpawner.made, DevEvents.made = {}, {}
        work()
    end)
end

---Makes two factions enemies, until their relation drifts back; nothing for two that are.
---@param a Entity
---@param b Entity
local function makeFoes(a, b)
    if not FactionManager:isHostile(a, b) then FactionManager:setRelation(a, b, -1) end
end

---A realm here to fight a faction: one that is its enemy, else the first other one; nil without another.
---@param faction Entity
---@return SpawnedFaction|nil
local function foeOf(faction)
    local first
    for _, entry in ipairs(DevRealms.here()) do
        if FactionManager:isHostile(entry.entity, faction) then return entry end
        if not first and not FactionManager:sameRealm(entry.entity, faction) then first = entry end
    end
    return first
end

---A realm's war wing strikes the station that is the player's target, else the nearest, as an enemy's does in a
---war. (Pirates only raid ships.)
---@return boolean started
function DevEvents.raidStation()
    return fight(function()
        local station = DevBuild.station()
        local faction = station and FactionManager:factionOf(station)
        if not station or not faction then return DevSpawner:say("There is no realm's station here to raid") end
        local foe = foeOf(faction)
        if not foe then return DevSpawner:say("It takes another realm in this system") end
        local ships = sideOf(foe, station, warWing(STRIKE_WORTH))
        if #ships == 0 then return end
        if not Registry:hasEntity(station) then return DevSpawner:say("The station is gone") end
        makeFoes(foe.entity, faction)
        local n = command(ships, "assault", function() return station end)
        DevSpawner:say(n > 0 and string.format("%d ships of %s attack %s", n, DevRealms.nameOf(foe),
            DevCheats.nameOf(station)) or "Their ships are here, but won't attack: a truce holds")
    end)
end

---The cargo ship of a convoy nearest the player.
---@return Entity|nil
local function convoyShip()
    local EntityPosition = require("Shared.Helpers.EntityPosition")
    local ship = PlayerManager:getShip()
    local here, best, bestD = ship and EntityPosition.Get(ship), nil, nil
    for entity, member in Registry:view(require("Modules.Convoys.Components").Member) do
        local d = here and member.role == "cargo" and here:distance(EntityPosition.Get(entity))
        if d and (not bestD or d < bestD) then best, bestD = entity, d end
    end
    return best
end

---Pirates attack the nearest convoy's cargo ship.
---@return boolean started
function DevEvents.raidConvoy()
    return fight(function()
        local cargo = convoyShip()
        if not cargo then return DevSpawner:say("No convoy flies through this system now") end
        local ships = sideOf(DevRealms.pirates(), cargo, { { kind = "Fighter", count = PIRATES } })
        if #ships == 0 then return end
        if not Registry:hasEntity(cargo) then return DevSpawner:say("The convoy has left") end
        local n = command(ships, "attack", function() return cargo end)
        DevSpawner:say(n > 0 and string.format("%d pirates attack the convoy's %s", n, DevCheats.nameOf(cargo))
            or "The pirates here have no quarrel with that convoy")
    end)
end

---Two realms here for a battle: two that are enemies, else the first two; nil without two.
---@return SpawnedFaction|nil a
---@return SpawnedFaction|nil b
local function foes()
    local here = DevRealms.here()
    for i = 1, #here do
        for j = i + 1, #here do
            if FactionManager:isHostile(here[i].entity, here[j].entity) then return here[i], here[j] end
        end
    end
    return here[1], here[2]
end

---Two realms' ships fight by the player's ship. Realms at peace become enemies for it, until their relation drifts
---back.
---@return boolean started
function DevEvents.battle()
    return fight(function()
        local a, b = foes()
        if not a or not b then return DevSpawner:say("It takes two realms in this system") end
        local mine = PlayerManager:getShip()
        local first = sideOf(a, mine, warWing(BATTLE_WORTH))
        local second = first[1] and sideOf(b, first[1], warWing(BATTLE_WORTH)) or {}
        if #second == 0 then return end
        makeFoes(a.entity, b.entity)
        local n = command(first, "attack", function(i) return Registry:alive(second[(i - 1) % #second + 1].id) end)
            + command(second, "attack", function(i) return Registry:alive(first[(i - 1) % #first + 1].id) end)
        if n == 0 then return DevSpawner:say("Their ships are here, but won't fight: a truce holds") end
        DevSpawner:say(string.format("%s and %s fight near you", DevRealms.nameOf(a), DevRealms.nameOf(b)))
    end)
end

---A friendly realm's ships fly a patrol round the station that is the player's target, else the nearest: the ships
---its patrols are made of (`SpawnerSystem:patrolOf`).
---@return boolean started
function DevEvents.patrol()
    return fight(function()
        local station, entry = DevBuild.station(), DevRealms.friend()
        if not station or not entry then return DevSpawner:say("It takes a station and a realm in this system") end
        local corvettes, fighters = spawner():patrolOf(PATROL_WORTH)
        local ships = sideOf(entry, station, { { kind = "Corvette", count = corvettes },
            { kind = "Fighter", count = fighters } })
        if #ships == 0 then return end
        if not Registry:hasEntity(station) then return DevSpawner:say("The station is gone") end
        local n = command(ships, "guard", function() return station end)
        DevSpawner:say(string.format("%d ships of %s patrol round %s", n, DevRealms.nameOf(entry),
            DevCheats.nameOf(station)))
    end)
end

---A realm's bounty hunters come for the player at once: its books get offences until it hunts, and the hunt's waits
---are cut short.
---@return boolean started
function DevEvents.hunters()
    return DevSpawner:run(function()
        local law = require("Modules.Factions.Systems.LawSystem")
        local hunters = require("Modules.Factions.Systems.HunterSystem")
        local entry, ship = DevRealms.enemy(), PlayerManager:getShip()
        local realm, _, key = nil, nil, nil
        if entry then realm, _, key = law:realmOf(entry.leader) end
        if not entry or not realm or not key then return DevSpawner:say("No realm here sends bounty hunters") end
        local function isHunted()
            for _, row in ipairs(law:rowsOf("player")) do
                if row.realm == key then return LawLedger.status(row, law:lawOfRealm(key)) == "hunted" end
            end
            return false
        end
        for _ = 1, OFFENCES do
            if isHunted() then break end
            law:commit({ owner = "player", lasting = type(key) == "number", realm = key, realmId = realm.id,
                crime = "murder", at = law:now(), ship = ship and ship.id or nil,
                system = require("Modules.Strategy.Systems.LiveHistorySystem").system or 0 })
        end
        local name = DevRealms.nameOf(entry)
        if not isHunted() then return DevSpawner:say(name .. " sends no bounty hunters") end
        DevSpawner.report = name .. "'s bounty hunters are on their way"
        local isHere = false
        local late = DevSpawner.waitFor(function()
            for _, item in ipairs(hunters:all()) do
                local hunt = item.hunt
                if hunt.realm == key and hunt.owner == "player" then
                    if hunt.state == "here" then
                        isHere = true
                        return true
                    end
                    hunt.nextAt = law:now()
                    if hunt.arriveAt then hunt.arriveAt = law:now() end
                end
            end
            return not isHunted()
        end, HUNT_S)
        if isHere then return DevSpawner:say(name .. "'s bounty hunters are after you") end
        DevSpawner:say(name .. (late == "left" and "'s bounty hunters hadn't come when you left"
            or "'s bounty hunters found no way here"))
    end)
end

------------------------------------------------------------------------------
-- Signals

---The kinds of signal, and what each is called here. "first": the find a new game begins with.
DevEvents.Signals = {
    { kind = "distress", name = "Distress call" },
    { kind = "ruins", name = "Ruins" },
    { kind = "wreckage", name = "Wreck field" },
    { kind = "battlefield", name = "Battlefield" },
    { kind = "haven", name = "Pirate den, broken" },
    { kind = "cache", name = "Hidden cache" },
    { kind = "first", name = "First find: gutted hauler" },
    { kind = "beacon", name = "Beacon" },
    { kind = "cradle", name = "Founding site" },
    { kind = "capital", name = "Old capital" },
    { kind = "fleet", name = "Lost fleet" },
}

---What a signal of a kind is made from, at a place.
---@param signals SignalSystem
---@param kind string
---@param at Position
---@return string title
---@return table spec
local function signalSpec(signals, kind, at)
    local reach, model = DiscoveryThings.reach(), historyModel()
    if kind == "first" then return signals.firstFindAt(spawner().rng, model, reach, at.x, at.y, at.z) end
    local spec = { kind = kind, x = at.x, y = at.y, z = at.z, radius = reach * 0.001, strength = 1, holds = {} }
    if kind == "distress" then
        spec.endsAt = require("Modules.Economy.Systems.MarketplaceSystem"):now() + 600
        spec.holds.log = "A ship called for help here."
    elseif kind ~= "beacon" then
        local sides, sideFor = {}, require("Modules.Discovery.Managers.LegendSignals").sideOf
        for _, entry in ipairs(DevRealms.here()) do
            local side = #sides < 2 and entry.history and sideFor(model, entry.history, SITE_AMOUNT)
            if side then sides[#sides + 1] = side end
        end
        spec.faction = sides[1] and sides[1].name
        spec.site = { age = OLD_YEARS, amount = SITE_AMOUNT, sides = kind ~= "cache" and sides or nil }
        spec.holds.credits = 1000
        spec.holds.log = "Made with the developer tools."
    end
    return signals.kindName(kind), spec
end

---The places of the signals there are, to keep new ones apart from them.
---@param radius number How far each spreads
---@return DevObstacle[]
local function signalPlaces(radius)
    local list = {}
    for _, signal in Registry:view(require("Modules.Discovery.Components").Signal) do
        list[#list + 1] = { x = signal.x, y = signal.y, z = signal.z, r = radius }
    end
    return list
end

---A signal ahead of the player's ship, with what there is to see at its place; the player knows where it is.
---@param index integer In `Signals`
---@return boolean started
function DevEvents.makeSignal(index)
    return DevSpawner:run(function()
        local wanted, signals = DevEvents.Signals[index], require("Modules.Discovery.Systems.SignalSystem")
        local radius = ScaleConfig:toGameUnits(2000, "starSystem")
        local places, why = DevSpawner.placesBy({ radius }, ScaleConfig:toGameUnits(SIGNAL_M, "starSystem"), nil,
            signalPlaces(radius))
        local place = places[1]
        if not place then return DevSpawner:say("Nothing made. " .. (why or "No free space there")) end
        local signal = signals:make(signalSpec(signals, wanted.kind, place))
        DevEvents.signal = signal
        local DiscoverySystem = require("Modules.Discovery.Systems.DiscoverySystem")
        for _, thing in ipairs(DiscoverySystem.things) do
            if thing.entity == signal then
                DiscoverySystem:learn(thing, require("Shared.Definitions.DiscoveryDefs").Level.Located, "told")
            end
        end
        local ship = PlayerManager:getShip()
        local at = ship and require("Shared.Helpers.EntityPosition").Get(ship)
        local km = at and ScaleConfig:toRealMeters(at:distance(place), "starSystem") / 1000 or SIGNAL_M / 1000
        DevSpawner:say(string.format("Made %.0f km from you: %s", km, wanted.name))
    end)
end

------------------------------------------------------------------------------
-- Weather and missions

---An ion storm round the player's ship, at its full strength.
---@return string
function DevEvents.startStorm()
    local ship, system = PlayerManager:getShip(), weather()
    if not ship then return "You fly no ship" end
    if not system.enabled then return "The weather is off: switch it on under Display" end
    local cfg, at = Config.game.weather, require("Shared.Helpers.EntityPosition").Get(ship)
    local storm = system:formStorm(at.x, at.y, at.z, DiscoveryThings.reach() * cfg.radiusShare[1], cfg.severity[2])
    storm:get(require("Modules.Weather.Components").Storm).age = cfg.rampS
    return "You are in an ion storm"
end

---Ends every ion storm of the system. The weather brings new ones in its own time.
---@return string
function DevEvents.endStorms()
    local system = weather()
    local count = #system.storms
    for i = count, 1, -1 do system:endStorm(i) end
    return count > 0 and string.format("Ended %d storms", count) or "There is no storm here"
end

---The mission the player follows.
---@return MissionView|nil
function DevEvents.mission()
    local mission = missions():tracked()
    return mission and MissionManager:viewOf(mission) or nil
end

---The tracked mission's step counts as done: the next one begins, or the mission is complete.
---@return string
function DevEvents.finishStep()
    local view = DevEvents.mission()
    local step = view and view.data:currentStep()
    if not view or not step then return "You follow no mission" end
    local title, text = MissionManager:title(view), MissionManager:stepText(view, step)
    missions():result(view, "done")
    return string.format("%s, done: %s", title, text)
end

---Whether the guided start is still on.
---@return boolean
function DevEvents.isGuided() return guide().isRunning() end

---Ends the guided start for this game.
---@return string
function DevEvents.skipGuide()
    if not guide().isRunning() then return "The guided start is over" end
    guide().stop()
    return "Skipped the guided start"
end

return DevEvents
