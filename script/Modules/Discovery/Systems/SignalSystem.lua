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
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")
local Rulesets = require("Config.Gen.Rulesets")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local Discovery = require("Modules.Discovery.Components")

local Level = DiscoveryDefs.Level

-- Design: doc/script/discovery.md

---Places the live system's signals and ends the transient ones:
--- - once per game, from the seed and the history: the system's remnants (ruins, wreckage,
---   battlefields, a remembered battle's by its name: `LegendSignals`), a hidden cache or two, a
---   beacon, a faction's founding site, and what a war left at the end of its trail; in the system the
---   game began in, its first find (`DiscoveryDefs.FirstFind`), near an ore field;
--- - while the game runs, a distress call where a ship is lost, which ends after a while.
---When the player maps a signal (`Discovered` at mapped) it is examined: what it holds is given (its credits paid,
---its mining laser the player's (`LaserDesigns`), a place it points at told) and `Examined` is reported. A lasting
---signal is placed again on every visit: its key (`SignalComponent.key`: its remnant, its legend, "cache:1",
---"beacon") names it in the atlas, which keeps whether it was examined, so it gives what it holds once, whatever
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

-- What keeps the seeds of the finds' own generators apart from the placing's.
local FIRST_SEED, CACHE_SEED = 1521, 1600

---A generator of system `here`'s for one thing, so nothing else placed changes with it.
local function ownRng(seed, here, n) return RNG.Create(seed * 31 + n + (here or 0) * 7919) end

---@param rng RNG
---@param rule Rule
local function draw(rng, rule) return RuleEvaluator.evaluate(rng, rule, {}, "find") end

---How long ago something was left that is `age` years old by its rule, within what the history has seen, and
---the year it was made in then (nil without a history).
---@return integer age, integer|nil year
local function datesOf(rng, rule, model)
    local age, now = draw(rng, rule), model and model.year or 0
    if now <= 0 then return math.floor(age), nil end
    age = math.max(1, math.floor(math.min(age, now * 0.8)))
    return age, math.max(1, math.floor(now - age))
end

---Picks where the game's first find lies as the game begins: near the ore field nearest the player's ship,
---the one a new game's first flight goes to, wherever the ship starts. None in a system without ore fields.
---@param game { playerShip: Entity|nil, galaxySystem: integer|nil }
function SignalSystem:chooseFirstFind(game)
    if not Knowledge:enabled() or not game.playerShip then return end
    local at = QueryKinds.positionOf(game.playerShip)
    local field, nearest
    for index, spec in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").fields or {}) do
        local c = spec.centre
        local d = at:distance(Position(c[1], c[2], c[3]))
        if not nearest or d < nearest then field, nearest = index, d end
    end
    Knowledge.firstFind = field and { system = game.galaxySystem, field = field } or nil
end

---A place `distance` (a rule, of the reach) from a field's middle, clear of the system's bodies and stations:
---each try that isn't goes further out.
local function besideField(rng, field, distance, reach, things)
    local c, x, y, z = field.centre, nil, nil, nil
    for try = 0, 15 do
        local a, d = rng:getUniformRange(0, 2 * math.pi), draw(rng, distance) * reach * (1 + 0.15 * try)
        x, y, z = c[1] + math.cos(a) * d, c[2] + rng:getUniformRange(-0.1, 0.1) * d, c[3] + math.sin(a) * d
        local clear = true
        for _, thing in ipairs(things) do
            local at = thing.what ~= "field" and thing.what ~= "zone" and DiscoveryThings.positionOf(thing)
            if at and at:distance(Position(x, y, z)) < 4 * thing.radius then clear = false end
        end
        if clear then break end
    end
    return x, y, z
end

---What the first find is, drawn with `rng` for a place in the system: a gutted hauler with a mining laser.
---@param rng RNG
---@param model table|nil The history
---@param reach number The system's (`DiscoveryThings.reach`)
---@param x number
---@param y number
---@param z number
---@return string title, table spec
function SignalSystem.firstFindAt(rng, model, reach, x, y, z)
    local rules = Rulesets.Finds.Standard.first
    local age, year = datesOf(rng, rules.age, model)
    local laser = LaserDesigns.draw(rng, rules.laser, "found:" .. DiscoveryDefs.FirstFind, year)
    return "Gutted hauler", {
        kind = "cache", x = x, y = y, z = z, radius = reach * 0.001, strength = draw(rng, rules.strength),
        year = year,
        site = { age = age, sizeM = draw(rng, rules.sizeM), hull = RuleEvaluator.evaluateAll(rng, rules.hull) },
        holds = { laser = laser, log = string.format("A hauler, gutted some %d years ago. Its %s mining laser still "
            .. "works. Any station can fit it.", age, laser.name) },
    }
end

---The game's first find in system `here`: its title and its signal's spec, or nil when it lies elsewhere.
---@return string|nil title, table|nil spec
local function firstFindOf(seed, here, model, reach, things)
    local first = Knowledge.firstFind
    if not first or first.system ~= here then return nil end
    local field = (require("Modules.Spawning.Systems.SpawnerSystem").fields or {})[first.field]
    if not field then return nil end
    local rng = ownRng(seed, here, FIRST_SEED)
    local x, y, z = besideField(rng, field, Rulesets.Finds.Standard.first.distance, reach, things)
    return SignalSystem.firstFindAt(rng, model, reach, x, y, z)
end

---Puts an old laser into a cache's `holds`, when the cache has one.
local function fillCache(seed, here, i, model, holds)
    local rules, rng = Rulesets.Finds.Standard.cache, ownRng(seed, here, CACHE_SEED + i)
    if not draw(rng, rules.holdsLaser) then return end
    local _, year = datesOf(rng, rules.age, model)
    holds.laser = LaserDesigns.draw(rng, rules.laser, string.format("found:%d:%d", here or 0, i), year)
    holds.log = string.format("A sealed cache of survey data and credits, and an old %s mining laser that still works. "
        .. "Any station can fit it.", holds.laser.name)
end

---Places the live system's lasting signals: deterministic from the seed, the system and the history.
---@param seed integer
---@param here integer|nil
---@param model CivModel|nil
function SignalSystem:place(seed, here, model)
    local rng = RNG.Create(seed * 31 + 17 + (here or 0) * 7919)
    local reach, origin = DiscoveryThings.reach()
    local planets, things = {}, DiscoveryThings.list()
    for _, thing in ipairs(things) do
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
        local holds = { credits = rng:getInt(800, 2400), log = "A sealed cache of survey data and credits." }
        fillCache(seed, here, i, model, holds)
        caches[i] = put("cache:" .. i, "Hidden cache", {
            kind = "cache", x = x, y = y, z = z, radius = reach * 0.001, strength = 0.25, holds = holds,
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
    local title, spec = firstFindOf(seed, here, model, reach, things)
    if title then put(DiscoveryDefs.FirstFind, title, spec) end
    Atlas:forgetPlaces(here)
    LegendTrail.link(model, placed)
    if model and model.legends then NamedPlaces.nameFields(model, placed, here) end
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

---Gives what a signal holds: its credits and its mining laser to the player, the place it points at told
---(detected round it), where its legend's trail goes on noted (`LegendTrail`), and `Examined` reported for
---whoever follows it.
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
    if holds.laser then LaserDesigns.add(holds.laser) end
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
