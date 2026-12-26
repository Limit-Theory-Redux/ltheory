local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local QueryKinds = require("Shared.Query.QueryKinds")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")
local LegendSignals = require("Modules.Discovery.Managers.LegendSignals")
local LegendTrail = require("Modules.Discovery.Managers.LegendTrail")
local LegendLore = require("Modules.Discovery.Managers.LegendLore")
local NamedPlaces = require("Modules.Discovery.Managers.NamedPlaces")
local Discovery = require("Modules.Discovery.Components")

local Level = DiscoveryDefs.Level

-- Design: doc/script/discovery.md

---Places the live system's signals and ends the transient ones:
--- - once per game, from the seed and the history: the system's remnants (ruins, wreckage,
---   battlefields, a remembered battle's by its name: `LegendSignals`), a hidden cache or two, a
---   beacon, a faction's founding site, and what a war left at the end of its trail;
--- - while the game runs, a distress call where a ship is lost, which ends after a while.
---When the player maps a signal (`Discovered` at mapped) it is examined: what it holds is given (its
---credits paid, a place it points at told) and `Examined` is reported. A lasting signal is placed
---again on every visit: its key (`SignalComponent.key`: its remnant, its legend, "cache:1", "beacon")
---names it in the atlas, which keeps whether it was examined, so it gives what it holds once, whatever
---the history has added since. A save keeps the signals.
---@class SignalSystem
local SignalSystem = Class("SignalSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- Seconds a distress call lasts, and how many may be at once.
local DISTRESS_S, MAX_DISTRESS = 600, 3

-- What a signal is called once surveyed, and once located, by kind.
local KIND_NAMES = {
    ruins = "Ruins", wreckage = "Wreck field", battlefield = "Battlefield", cache = "Hidden cache",
    beacon = "Beacon", cradle = "Founding site", distress = "Distress call", haven = "Pirate den",
    capital = "Old capital", fleet = "Lost fleet",
}

function SignalSystem:registerVars()
    self.untilCheck = 0
    self.unsubscribe = {}
    -- Whether the places a trail told of in the live system are still to be marked (`LegendTrail.arrive`).
    self.toldDue = false
end

function SignalSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---What a signal of `kind` reads as once located.
---@param kind string
---@return string
function SignalSystem.kindName(kind)
    return KIND_NAMES[kind] or "Signal"
end

---Places the signals of a game that started, unless its save placed them, and listens for the
---happenings that make transient ones (while discovery is on).
---@param game { seed: integer|nil, galaxySystem: integer|nil, scenario: table|nil }
---@param model CivModel|nil
function SignalSystem:start(game, model)
    self:stopListening()
    if not Knowledge:enabled() then return end
    if not Knowledge.signalsPlaced then
        self:place(game.seed or 1, game.galaxySystem, model)
        Knowledge.signalsPlaced = true
    end
    -- What a trail told of here is known once the game runs on.
    self.toldDue = true
    self.unsubscribe[#self.unsubscribe + 1] = WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
    self.unsubscribe[#self.unsubscribe + 1] = WorldEvents:subscribe("Discovered", function(e) self:onDiscovered(e) end)
    -- What is physically at the signals is made as the player comes near (`SiteSystem`).
    require("Modules.Sites.Systems.SiteSystem")
end

function SignalSystem:stopListening()
    for _, unsubscribe in ipairs(self.unsubscribe) do unsubscribe() end
    self.unsubscribe = {}
end

---Destroys every signal and stops listening (the game ended).
function SignalSystem:clear()
    self:stopListening()
    local sites = package.loaded["Modules.Sites.Systems.SiteSystem"]
    if sites then sites:clear() end
    local list = {}
    for entity in Registry:view(Discovery.Signal) do list[#list + 1] = entity end
    for _, entity in ipairs(list) do Registry:destroyEntity(entity) end
end

---Makes a signal entity.
---@param name string
---@param spec table A `SignalComponent` spec
---@return Entity
function SignalSystem:make(name, spec)
    local entity = Entity.Create(name, Discovery.Signal(spec))
    require("Modules.Discovery.Systems.DiscoverySystem"):refresh()
    return entity
end

-- Placing ---------------------------------------------------------------------------------------------

---A place in the open: at a fraction of the reach from the star, in its plane with a little height.
local function openPlace(rng, reach, origin, lo, hi)
    local a, d = rng:getUniformRange(0, 2 * math.pi), rng:getUniformRange(lo, hi) * reach
    return origin.x + math.cos(a) * d, origin.y + rng:getUniformRange(-0.03, 0.03) * reach, origin.z + math.sin(a) * d
end

---A place near a planet: a few tens of its radii out.
local function nearPlanet(rng, planets, reach, origin)
    if #planets == 0 then return openPlace(rng, reach, origin, 0.2, 0.7) end
    local planet = planets[rng:getInt(1, #planets)]
    local p, r = QueryKinds.positionOf(planet.entity), planet.radius
    local a, d = rng:getUniformRange(0, 2 * math.pi), r * rng:getUniformRange(10, 30)
    return p.x + math.cos(a) * d, p.y + rng:getUniformRange(-2, 2) * r, p.z + math.sin(a) * d
end

---The name of a history faction, without its article.
local function factionName(model, id)
    local f = id and model and model.factions[id]
    return f and (f.name:gsub("^the ", "")) or nil
end

local sideOf = LegendSignals.sideOf

---Places the live system's lasting signals: deterministic from the seed, the system and the history.
---@param seed integer
---@param here integer|nil
---@param model CivModel|nil
function SignalSystem:place(seed, here, model)
    local rng = RNG.Create(seed * 31 + 17 + (here or 0) * 7919)
    local reach, origin = DiscoveryThings.reach()
    local planets = {}
    for _, thing in ipairs(DiscoveryThings.list()) do
        if thing.what == "planet" then planets[#planets + 1] = thing end
    end
    local year = model and model.year or 0
    local placed = {}
    local function put(key, name, spec)
        spec.key, spec.place = key, #placed + 1
        spec.examined = Atlas:recall(here, key, spec.place)
        placed[#placed + 1] = self:make(name, spec)
        return placed[#placed]
    end
    for _, rem in ipairs(model and here and model.remnantsAt and model.remnantsAt[here] or {}) do
        if not rem.resettled then
            local who = factionName(model, rem.faction) or "a lost people"
            local age = math.max(0, year - (rem.year or year))
            local x, y, z
            if rem.kind == "ruins" then x, y, z = nearPlanet(rng, planets, reach, origin)
            else x, y, z = openPlace(rng, reach, origin, 0.15, 0.85) end
            local strength = math.min(1, 0.3 + 0.15 * math.sqrt(rem.amount or 1))
            local log
            if rem.kind == "ruins" then
                log = string.format("What is left of %s station%s, abandoned %d years ago.", who,
                    (rem.amount or 1) >= 1.5 and "s" or "", math.floor(age))
            elseif rem.kind == "haven" then
                log = string.format("A pirates' den, broken by %s %d years ago. Its holds were never all found.", who,
                    math.floor(age))
            elseif rem.kind == "battlefield" then
                log = string.format("%s ships fought %s here %d years ago.", who,
                    factionName(model, rem.other) or "an enemy", math.floor(age))
            else
                log = string.format("The hulls of %s ships, lost %d years ago.", who, math.floor(age))
            end
            -- The older, the more picked over.
            local credits = math.floor((rem.amount or 1) * 600 / (1 + age / 200))
            if rem.kind == "battlefield" then
                credits = math.min(credits, LegendSignals.battlefieldCredits())
            end
            local title = rem.kind == "haven" and KIND_NAMES.haven
                or string.format("%s of %s", KIND_NAMES[rem.kind] or "Remains", who)
            local spec = {
                kind = rem.kind, x = x, y = y, z = z, radius = reach * 0.002, strength = strength, year = rem.year,
                faction = who, holds = { credits = credits, log = log },
                site = { age = age, amount = rem.amount, sides = { sideOf(model, rem.faction), sideOf(model, rem.other) } },
            }
            local battle = LegendSignals.battleOf(model, rem)
            if battle then title = LegendSignals.tell(model, battle, spec) end
            put("remnant:" .. rem.id, title, spec)
        end
    end
    -- A faction that rose here left its mark.
    for _, f in ipairs(model and model.factions or {}) do
        if here and f.cradle == here then
            local x, y, z = nearPlanet(rng, planets, reach, origin)
            local who = (f.name:gsub("^the ", ""))
            put("cradle:" .. f.id, "Cradle of " .. who, {
                kind = "cradle", x = x, y = y, z = z, radius = reach * 0.002, strength = 0.8, faction = who,
                legend = LegendSignals.cradleOf(model, here, f.id),
                holds = { credits = 400, log = string.format("Where %s first rose.", who) },
                site = { age = math.max(0, year - (f.founded or year)), sides = { sideOf(model, f.id) } },
            })
        end
    end
    -- Caches and a beacon: a ruin's data may point at a cache, a beacon at whatever lies farthest.
    local caches = {}
    for i = 1, rng:getInt(2, 3) do
        local x, y, z = openPlace(rng, reach, origin, 0.3, 0.95)
        caches[i] = put("cache:" .. i, "Hidden cache", {
            kind = "cache", x = x, y = y, z = z, radius = reach * 0.001, strength = 0.25,
            holds = { credits = rng:getInt(800, 2400), log = "A sealed cache of survey data and credits." },
        })
    end
    for _, signal in ipairs(placed) do
        local s = signal:get(Discovery.Signal)
        if s.kind == "ruins" and #caches > 0 and rng:getUniform() < 0.6 then
            s.holds.pointsAt = caches[rng:getInt(1, #caches)].id
            s.holds.log = s.holds.log .. " Its records name where a cache was hidden."
        end
    end
    if rng:getUniform() < 0.8 then
        local x, y, z = openPlace(rng, reach, origin, 0.1, 0.4)
        put("beacon", "Navigation beacon", {
            kind = "beacon", x = x, y = y, z = z, radius = reach * 0.001, strength = 0.9,
            holds = { pointsAt = placed[rng:getInt(1, #placed)].id, log = "An old beacon, still calling a place out." },
        })
    end
    -- What the history's wars left at the end of their trails, and the running game's battles: after all
    -- others, each with its legend's own RNG, so nothing above changes with them.
    for _, legend in ipairs(model and here and LegendSignals.endsAt(model, here) or {}) do
        local own = LegendSignals.rngOf(model, legend)
        local title, spec = LegendSignals.endOf(model, legend, own)
        if spec.kind == "capital" then spec.x, spec.y, spec.z = nearPlanet(own, planets, reach, origin)
        elseif not spec.x then spec.x, spec.y, spec.z = openPlace(own, reach, origin, 0.2, 0.9) end
        spec.radius = reach * (spec.kind == "cache" and 0.001 or 0.002)
        put("legend:" .. legend.id, title, spec)
    end
    Atlas:forgetPlaces(here)
    LegendTrail.link(model, placed)
    if model and model.legends then NamedPlaces.nameFields(model, placed) end
    Log.Info("[Discovery] %d signals placed in the live system", #placed)
end

-- Transient signals -----------------------------------------------------------------------------------

---A ship lost calls for help: a distress signal where it was lost, for a while.
---@param e table
function SignalSystem:onShipLost(e)
    local record = e.record or {}
    local ship = e.ship
    if ship and PlayerManager:getShip() and ship.id == PlayerManager:getShip().id then return end
    local count = 0
    for _, signal in Registry:view(Discovery.Signal) do
        if signal.kind == "distress" then count = count + 1 end
    end
    if count >= MAX_DISTRESS then return end
    local pos = record.position or (ship and Registry:hasEntity(ship) and QueryKinds.positionOf(ship))
    if not pos then return end
    local reach = DiscoveryThings.reach()
    self:make("Distress call: " .. (record.name or "a ship"), {
        kind = "distress", x = pos.x, y = pos.y, z = pos.z, radius = reach * 0.001, strength = 1,
        endsAt = MarketplaceSystem:now() + DISTRESS_S,
        holds = { log = string.format("%s called for help before it was lost.", record.name or "A ship") },
    })
end

---@param e EventData
function SignalSystem:onPreSim(e)
    self.untilCheck = self.untilCheck - e:deltaTime()
    if self.untilCheck > 0 then return end
    self.untilCheck = 2
    if self.toldDue then
        self.toldDue = false
        LegendTrail.arrive()
    end
    local now, ended = MarketplaceSystem:now(), {}
    for entity, signal in Registry:view(Discovery.Signal) do
        if signal:ended(now) then ended[#ended + 1] = entity end
    end
    if #ended > 0 then self:remove(ended) end
end

---Ends signals: they are gone from the system and from what the player knows.
---@param signals Entity[]
function SignalSystem:remove(signals)
    for _, entity in ipairs(signals) do
        Knowledge:forget("entity", entity.id)
        Registry:destroyEntity(entity)
    end
    require("Modules.Discovery.Systems.DiscoverySystem"):refresh()
end

-- Examining -------------------------------------------------------------------------------------------

---A signal the player mapped is examined.
---@param e table
function SignalSystem:onDiscovered(e)
    LegendLore.onDiscovered(e)
    if e.what ~= "signal" or e.level < Level.Mapped or not e.entity then return end
    self:examine(e.entity)
end

---Gives what a signal holds: its credits to the player, the place it points at told (detected round
---it), where its legend's trail goes on noted (`LegendTrail`), and `Examined` reported for whoever follows
---it.
---@param entity Entity
function SignalSystem:examine(entity)
    local signal = Registry:hasEntity(entity) and entity:get(Discovery.Signal)
    if not signal or signal.examined then return end
    signal.examined = true
    Atlas:noteExamined(Atlas.here, signal.key or signal.place)
    local holds = signal.holds or {}
    if (holds.credits or 0) > 0 then
        local AccountManager = require("Modules.Economy.Managers.AccountManager")
        AccountManager:deposit(AccountManager:accountOf(PlayerManager:getPlayer()), holds.credits, "exploration")
    end
    local target = holds.pointsAt and Entity(holds.pointsAt)
    local pointed = target and Registry:hasEntity(target) and target:get(Discovery.Signal)
    if pointed then self:tell(target) end
    LegendTrail.examined(signal)
    LegendLore.learn(signal.legend, "examined")
    local ship = PlayerManager:getShip()
    if ship then WorldEvents:report("Examined", { by = ship, entity = entity }) end
end

---Tells the player where a signal is: detected, somewhere in an area round it.
---@param entity Entity
function SignalSystem:tell(entity)
    Knowledge:learn("entity", entity.id, Level.Detected, "told", "signal", {
        fuzz = require("Modules.Discovery.Systems.DiscoverySystem"):fuzzWithin(DiscoveryThings.reach() * 0.03),
        entity = entity,
    })
end

return SignalSystem()
