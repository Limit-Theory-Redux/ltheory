local Items = require("Shared.Registries.Items")
local Productions = require("Shared.Registries.Productions")
local OreData = require("Shared.Data.OreData")
local LunarOps = require("Modules.Economy.Managers.LunarOps")
local RemnantOps = require("Modules.Economy.Managers.RemnantOps")
local Gatefire = require("Modules.Navigation.Managers.Gatefire")
local Loaded = require("Shared.Helpers.Loaded")

---@alias GalaxyEconomySave { stations: table<string, GalaxyLedger>, systems: table<integer, GalaxySystemState> }

--- The economies of the systems the player is not in, kept going cheaply:
--- the same economy as the live system's, on plain data.
---
--- Only the system the player is in exists in full. Every other system keeps
--- a ledger for each of its stations here -- what it holds, what it makes,
--- what it likes to keep, its people and what it is building -- and a little
--- state of its own (its ores, when it next expands). Every
--- `Config.game.galaxyEconomy.interval` seconds each moves on by the time
--- gone by (at most `maxCatchUp` at a time):
---
---  * each station's lines run off its own stock, as a live station's do;
---  * its people use their basket, grow while supplied and leave when short,
---    and now and then the system expands its most crowded station, out of
---    the materials the station gets in (Config.game.demand, as Demand);
---  * the system's ships are flows, not ships (its hostility level's NPCs):
---    the miners bring in the ores a station still wants, as fast as they
---    could mine and fly them, and while no station wants ore their places
---    go to traders; the traders make the gate haulers' runs (Freight) --
---    imports of what the system cannot make, out of a neighbour's spare or
---    from beyond, exports of its surplus to a neighbour with room or to
---    the markets beyond, and runs between its own stations -- each
---    `haulerCycle` seconds; and every ship draws its upkeep;
---  * a station keeps `demand.stockHours` of what it uses on top of its
---    target, so prices answer to what is used.
---
--- Prices come from the same scarcity rule the live markets use
--- (StationTradeSystem:basePrice). The market notes (MarketIntel) are kept
--- current from them, so the station screen shows what the markets of nearby
--- systems are doing now, within the datalink's reach. And a station the
--- player comes back to opens with the ledger's shelves, people and
--- building work, not fresh ones.
---
--- Systems never visited have no stations yet (a system's stations are built
--- with its planets). They get provisional ones instead (`seedGalaxy`), made
--- from the system's seed by the same rules -- what each makes, what it keeps
--- on its shelves, some of the local ore -- and kept going the same way. On
--- the first visit the real stations take the provisional shelves over for
--- every good they deal in too, so the prices carry on.
---@class (exact) GalaxyEconomy
---@field stations table<string, GalaxyLedger>
---@field systems table<integer, GalaxySystemState>
---@field timer number
---@field epoch integer
---@field pass GalaxyPass|nil
---@field now number
---@field stats table<string, number>
---@field keepOf fun(ledger: GalaxyLedger, itemId: integer): number|nil
---@field ledgerPrice fun(ledger: GalaxyLedger, itemId: integer): number
local GalaxyEconomy = {
    ---@type table<string, GalaxyLedger> station key -> ledger
    stations = {},
    ---@type table<integer, GalaxySystemState> system id -> its state
    systems = {},
    timer = 0,
    --- Bumped whenever ledgers come or go, so a pass part-done is dropped
    epoch = 0,
    ---@type GalaxyPass|nil the pass being worked through, a little a frame
    pass = nil,
    --- The game clock this frame (a pass reads it as it goes)
    now = 0,
    ---@type table<string, number> credits' worth (base prices) moved, since the game began (`raked`, `gatefire`: units)
    stats = {},
}

---@class (exact) GalaxyLedgerRecipe
---@field id integer
---@field acc number
---@field flex? boolean

---@class (exact) GalaxyLedger
---@field systemId integer
---@field label string
---@field archetype string|nil
---@field hostility integer|nil
---@field isHideout boolean|nil
---@field provisional boolean|nil
---@field at number the game clock it was last moved on to
---@field stock table<integer, number> itemId -> units (fractions kept)
---@field target table<integer, number> itemId -> units it keeps, but for what it uses
---@field need table<integer, number>|nil itemId -> units it uses an hour
---@field recipes GalaxyLedgerRecipe[]
---@field people DemandPeople|nil
---@field project DemandLedgerProject|nil
---@field seed number its own number stream (a Lua number, not a game seed)

---@class (exact) GalaxyPass
---@field thread thread
---@field epoch integer
---@field currentSystemId integer

---@class (exact) GalaxySystemState
---@field at number|nil the game clock it was last moved on to
---@field oreIds integer[]|nil the ores of its belts
---@field moonIds integer[]|nil the minerals of its moons, once visited (LunarOps.record)
---@field nextProject number|nil seconds to its next expansion
---@field haulAcc number fraction of a hauler run owed
---@field gates table<integer, number>|nil gatefire in the tank of its gate to each neighbour (Gatefire)
---@field miningShare number share of the miners' places mining, last step

local function cfg()
    return Config.game.galaxyEconomy
end

local function demandCfg()
    return Config.game.demand
end

local function newStats()
    return { mined = 0, imported = 0, fromNeighbours = 0, exported = 0, toNeighbours = 0, moved = 0,
             people = 0, unmet = 0, upkeep = 0, built = 0, runs = 0, raked = 0, gatefire = 0, robbed = 0 }
end

--- A new game: nothing kept.
function GalaxyEconomy:reset()
    self.stations = {}
    self.systems = {}
    self.timer = 0
    self.epoch = self.epoch + 1
    self.pass = nil
    self.stats = newStats()
end
GalaxyEconomy:reset()

---@param id integer
---@return number
local function priceOf(id)
    local def = Items:getDefinition(id)
    return def and def.startEquilibriumPrice or Config.game.trade.defaultPrice
end

---@param name string
---@return integer|nil
local function idOf(name)
    local def = Items:getByName(name)
    return def and def.id or nil
end

--- The system's own state, made the first time it is asked for.
---@param systemId integer
---@param now number|nil
---@return GalaxySystemState
function GalaxyEconomy:system(systemId, now)
    local sys = self.systems[systemId]
    if not sys then
        sys = { at = now, haulAcc = 0, miningShare = 1 }
        self.systems[systemId] = sys
    end
    return sys
end

--- Write a station down as it leaves the scene (a jump): its shelves, its
--- lines, its people and what it is building (Demand:handOver).
---@param key string
---@param systemId integer
---@param label string
---@param station StationEntity
---@param now number the game clock
function GalaxyEconomy:record(key, systemId, label, station, now)
    self.epoch = self.epoch + 1
    local Economy = require("Modules.Economy.Components")
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local Demand = Loaded.get("Modules.Economy.Managers.Demand")
    local stockCmp = station:get(Economy.Stock)
    if not key or not stockCmp then return end
    ---@type GalaxyLedger
    local ledger = {
        systemId = systemId,
        label = label,
        archetype = station.stationArchetype,
        hostility = station.systemHostility,
        isHideout = station.isHideout or nil,
        at = now,
        stock = {},
        target = {},
        recipes = {},
        seed = (self.stations[key] and self.stations[key].seed) or (#key * 7919 + systemId * 104729),
    }
    for _, row in ipairs(StationTradeSystem:listing(station)) do
        local id = row.item.id
        -- (what it keeps for its use is worked out again as it goes)
        local extra = Demand and Demand:targetExtra(station, id) or 0
        ledger.target[id] = math.max(1, StationTradeSystem:targetStock(station, id) - extra)
    end
    for itemId, units in pairs(stockCmp.units or {}) do
        if units and units > 0 then ledger.stock[itemId] = units end
    end
    local productionCmp = station:get(Economy.Production)
    for _, line in ipairs(productionCmp and productionCmp:getLines() or {}) do
        if Productions:getDefinition(line.id) then
            ledger.recipes[#ledger.recipes + 1] = {
                id = line.id,
                acc = 0,
                flex = line.flex or nil,
            }
        end
    end
    if Demand then ledger.people, ledger.project = Demand:handOver(station) end
    self.stations[key] = ledger
    local sys = self:system(systemId, now)
    sys.at = sys.at or now
end

--- The ores of a system's belts, for its miners (the live system's, as it
--- is left: NpcSystem's mining fields).
---@param systemId integer
---@param oreIds integer[]
---@param nextProject number|nil seconds to its next expansion (Demand)
function GalaxyEconomy:recordSystem(systemId, oreIds, nextProject)
    local sys = self:system(systemId)
    sys.oreIds = oreIds
    sys.nextProject = nextProject or sys.nextProject
end

--- A stand-in for a station entity of a system never visited: only its
--- components and the economy's fields, for the economy's systems to stock
--- and run. It is in no registry, so it has no id.
---@class (exact) VirtualStation
---@field comps table<ComponentType, Component> component type -> component
---@field stationArchetype string|nil
---@field isTradeHub boolean|nil
---@field lunarMineral integer|nil the moon mineral a lunar operation supplies it with (a capital's trade hub: LunarOps)
---@field remnantSupply integer|nil Raw Remnant, at a trade hub its system's rifts keep supplied (RemnantOps)
---@field isHideout boolean|nil
---@field systemHostility integer|nil
---@field systemRuleset string|nil
---@field marketRefreshedAt number|nil
---@field __index VirtualStation
local VirtualStation = {}
VirtualStation.__index = VirtualStation

---@generic T
---@param component T
---@return T
function VirtualStation:add(component)
    self.comps[getmetatable(component)] = component
    return component
end

---@generic T
---@param componentType T
---@return T|nil
function VirtualStation:get(componentType)
    return self.comps[componentType]
end

---@return boolean
function VirtualStation:isValid() return true end

---@alias StationEntity Entity|VirtualStation

---@return VirtualStation
local function virtualStation()
    return setmetatable({ comps = {} }, VirtualStation)
end

--- Provisional stations for every system that has none kept (never
--- visited), but the one the player is in.
---@param galaxy Galaxy|nil
---@param currentSystemId integer
---@param now number
function GalaxyEconomy:seedGalaxy(galaxy, currentSystemId, now)
    self.epoch = self.epoch + 1
    if not galaxy or not galaxy.systems then return end
    ---@type table<integer, boolean>
    local kept = {}
    for _, ledger in pairs(self.stations) do kept[ledger.systemId] = true end
    local Economy = require("Modules.Economy.Components")
    local ProductionSystem = require("Modules.Economy.Systems.ProductionSystem")
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local StationNames = require("Shared.Generation.StationNames")
    local ores = OreData.fallback()
    for _, system in ipairs(galaxy.systems) do
        if system.id ~= currentSystemId and not kept[system.id] then
            local rng = RNG.Create(math.floor((tonumber(system.seed) or system.id) + 7177))
            -- The local ore: a few of the known ores, by their weights
            ---@type integer[]
            local oreIds = {}
            ---@type table<integer, boolean>
            local picked = {}
            ---@type number
            local total = 0
            for _, ore in ipairs(ores) do total = total + (ore.weight or 0) end
            for _ = 1, rng:getInt(2, 4) do
                ---@type number
                local rollVal = rng:getUniform() * total
                ---@type number
                local acc = 0
                for _, ore in ipairs(ores) do
                    acc = acc + (ore.weight or 0)
                    if rollVal <= acc then
                        if not picked[ore.id] then picked[ore.id] = true; oreIds[#oreIds + 1] = ore.id end
                        break
                    end
                end
            end
            local usedNames = {}
            local archPool = { "tradeHub", "refinery", "shipyard" }
            for i = 1, rng:getInt(1, cfg().provisionalStations or 3) do
                local station = virtualStation()
                station:add(Economy.Stock())
                station.isTradeHub = (i == 1)
                station.stationArchetype = archPool[i] or "outpost"
                station.systemHostility = system.hostility
                station.systemRuleset = system.ruleset and system.ruleset.name or nil
                local op = i == 1 and require("Modules.Economy.Managers.LunarOps").at(system.id)
                station.lunarMineral = op and op.itemId or nil
                station.remnantSupply = i == 1 and RemnantOps.supplies(galaxy, system.id, system.hostility) or nil
                ProductionSystem:assign(station, rng, i == 1 or station.stationArchetype == "shipyard", oreIds, station.stationArchetype)
                StationTradeSystem:stock(station, rng, oreIds)
                local key = string.format("%d:%d", system.id, i)
                local label = StationNames.forStation(system, i, {
                    station = station,
                    used = usedNames,
                })
                self:record(key, system.id, label, station, now)
                self.stations[key].provisional = true
            end
            self:recordSystem(system.id, oreIds)
        end
    end
end

--- The player is in a system: its live stations have taken their ledgers
--- (`restore`); provisional ones with no real station to match are dropped,
--- and so are their market notes. The live system's own state is Demand's
--- and NpcSystem's while the player is there.
---@param systemId integer
function GalaxyEconomy:dropSystem(systemId)
    self.epoch = self.epoch + 1
    local MarketIntel = require("Modules.Economy.Managers.MarketIntel")
    local intelChanged = false
    for key, ledger in pairs(self.stations) do
        if ledger.systemId == systemId then
            self.stations[key] = nil
            if ledger.provisional then
                MarketIntel.stations[key] = nil
                intelChanged = true
            end
        end
    end
    if intelChanged then MarketIntel:markDirty() end
    local sys = self.systems[systemId]
    if sys then
        sys.at = nil
        -- Its next expansion is the live system's to start now (Demand)
        local Demand = Loaded.get("Modules.Economy.Managers.Demand")
        if Demand and sys.nextProject then Demand.nextProject = sys.nextProject end
    end
end

--- A station built again (the player is back): it takes the ledger's
--- shelves, people and building work, moved on to now. Returns whether
--- there was a ledger.
---@param key string
---@param station Entity
---@param now number
---@return boolean
function GalaxyEconomy:restore(key, station, now)
    self.epoch = self.epoch + 1
    local ledger = key and self.stations[key]
    if not ledger then return false end
    local Economy = require("Modules.Economy.Components")
    local stockCmp = station:get(Economy.Stock)
    if not stockCmp then return false end
    self:advance(ledger, now)
    if ledger.provisional then
        -- The real station deals in its own goods: it takes the provisional
        -- shelves of those it shares, and keeps its own of the rest
        local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
        for itemId, units in pairs(ledger.stock) do
            if StationTradeSystem:trades(station, itemId) then
                stockCmp.units[itemId] = math.floor(units)
            end
        end
    else
        stockCmp.units = {}
        for itemId, units in pairs(ledger.stock) do
            local whole = math.floor(units)
            if whole > 0 then stockCmp.units[itemId] = whole end
        end
    end
    local Demand = Loaded.get("Modules.Economy.Managers.Demand")
    if Demand then Demand:takeOver(station, ledger.people, ledger.project) end
    require("Modules.Economy.Systems.StationTradeSystem"):invalidate(station)
    -- The station is live again: the ledger goes until it leaves
    self.stations[key] = nil
    return true
end

--- A small, repeatable noise for a ledger: 0..1.
---@param ledger GalaxyLedger
---@return number
local function roll(ledger)
    -- MINSTD: exact in doubles
    ledger.seed = (math.max(1, math.floor(ledger.seed)) * 48271) % 2147483647
    return ledger.seed / 2147483647
end

--- What a ledger keeps of an item: its target, the hours of its use it
--- keeps on top (demand.stockHours) and what its expansion still needs.
---@param ledger GalaxyLedger
---@param itemId integer
---@return number|nil
local function targetOf(ledger, itemId)
    local base = ledger.target[itemId]
    if not base then return nil end
    local extra = (ledger.need and ledger.need[itemId] or 0) * demandCfg().stockHours
    if ledger.project then extra = extra + (ledger.project.needs[itemId] or 0) end
    return base + extra
end
GalaxyEconomy.keepOf = targetOf

--- Live scarcity + frontier risk + MarketEvents valuation of an item on a ledger.
---@param ledger GalaxyLedger
---@param itemId integer
---@return number
local function ledgerPrice(ledger, itemId)
    local trade = Config.game.trade
    local def = Items:getDefinition(itemId)
    local base = def and def.startEquilibriumPrice or trade.defaultPrice
    local StationTradeSystem = package.loaded["Modules.Economy.Systems.StationTradeSystem"]
        or require("Modules.Economy.Systems.StationTradeSystem")
    base = base * StationTradeSystem.frontierPriceFactor(ledger.hostility, ledger.isHideout, def)
    local MarketEvents = Loaded.get("Modules.Economy.Managers.MarketEvents")
    local factor = (MarketEvents and MarketEvents.factor)
        and MarketEvents:factor(ledger.systemId, itemId) or 1
    local target = targetOf(ledger, itemId)
    if not target or target <= 0 then return base * factor end
    local units = ledger.stock[itemId] or 0
    local scarcity = (target + trade.priceSoftness) / (units + trade.priceSoftness)
    scarcity = math.max(trade.minScarcity, math.min(trade.maxScarcity, scarcity))
    return base * scarcity * factor
end
GalaxyEconomy.ledgerPrice = ledgerPrice

--- Score and gate a ledger recipe by live profit margin and output shortage.
---@param ledger GalaxyLedger
---@param recipe ProductionDefinition
---@return boolean shouldRun, number score
local function evaluateLedgerRecipe(ledger, recipe)
    local production = Config.game.production
    local stock = ledger.stock
    local inCost = 0
    for _, entry in ipairs(recipe.inputs) do
        inCost = inCost + ledgerPrice(ledger, entry.item.id) * entry.count
    end
    local outVal = 0
    local minFill = 1.5
    local nonWaste = 0
    for _, entry in ipairs(recipe.outputs) do
        if entry.item.group ~= "Waste" then
            nonWaste = nonWaste + 1
            local id = entry.item.id
            outVal = outVal + ledgerPrice(ledger, id) * entry.count
            local target = targetOf(ledger, id)
            if target and target > 0 then
                local fill = (stock[id] or 0) / target
                if fill < minFill then minFill = fill end
            end
        end
    end
    if nonWaste == 0 then minFill = 1.0 end
    local minRatio = production.minProfitRatio or 0.95
    local urgentRatio = production.urgentStockRatio or 0.70
    local profitable = (inCost <= 0) or ((outVal / inCost) >= minRatio)
    local shouldRun = profitable or (minFill < urgentRatio)
    local dur = math.max(10, recipe.duration or 10)
    local score = math.max(-50, (outVal - inCost) / dur) + (1.5 - math.min(1.5, minFill)) * 25
    return shouldRun, score
end

--- Take up to `units` of an item off a ledger's shelves; what was taken.
---@param ledger GalaxyLedger
---@param id integer
---@param units number
---@return number
local function take(ledger, id, units)
    local held = ledger.stock[id] or 0
    local taken = math.max(0, math.min(held, units))
    ledger.stock[id] = held - taken
    return taken
end

---@param ledger GalaxyLedger
---@param id integer
---@param units number
local function put(ledger, id, units)
    if units > 0 then ledger.stock[id] = (ledger.stock[id] or 0) + units end
end

--- The ledger's people, made from its kind the first time.
---@param ledger GalaxyLedger
---@return DemandPeople
local function peopleOf(ledger)
    if not ledger.people then
        local pop = demandCfg().population
        local base = pop.byArchetype[ledger.archetype or "outpost"] or pop.byArchetype.outpost or 0
        ledger.people = { base = base, population = base, room = base * pop.room }
    end
    return ledger.people
end

---@class (exact) ScoredLedgerLine
---@field line GalaxyLedgerRecipe
---@field recipe ProductionDefinition
---@field score number

--- A line scored for lineOrder (nil for one that makes nothing).
---@param ledger GalaxyLedger
---@param line GalaxyLedgerRecipe
---@return ScoredLedgerLine|nil
local function scoreLine(ledger, line)
    local recipe = Productions:getDefinition(line.id)
    if not recipe or recipe.duration <= 0 then return nil end
    local _, score = evaluateLedgerRecipe(ledger, recipe)
    return { line = line, recipe = recipe, score = score }
end

--- Scored lines, most worth running first.
---@param order ScoredLedgerLine[]
---@return ScoredLedgerLine[]
local function sortLines(order)
    if #order > 1 then
        table.sort(order, function(a, b)
            if a.score ~= b.score then return a.score > b.score end
            return a.recipe.id < b.recipe.id
        end)
    end
    return order
end

--- A ledger's lines, most worth running first (live profit and scarcity),
--- before they claim shared inputs.
---@param ledger GalaxyLedger
---@return ScoredLedgerLine[]
local function lineOrder(ledger)
    ---@type ScoredLedgerLine[]
    local order = {}
    for _, line in ipairs(ledger.recipes) do order[#order + 1] = scoreLine(ledger, line) end
    return sortLines(order)
end

--- One line of a ledger's runs for `dt`, as far as its inputs and room go.
---@param ledger GalaxyLedger
---@param item ScoredLedgerLine one of lineOrder's
---@param dt number
local function runLine(ledger, item, dt)
    local production = Config.game.production
    local stock = ledger.stock
    local line, recipe = item.line, item.recipe
    line.acc = (line.acc or 0) + dt * production.timeScale / recipe.duration
    local runs = math.floor(line.acc)
    line.acc = line.acc - runs
    for _ = 1, math.min(runs, cfg().maxRunsPerStep) do
        local shouldRun = evaluateLedgerRecipe(ledger, recipe)
        if not shouldRun then break end
        local ok = true
        for _, entry in ipairs(recipe.inputs) do
            if (stock[entry.item.id] or 0) < entry.count then ok = false break end
        end
        for _, entry in ipairs(recipe.outputs) do
            if entry.item.group ~= "Waste" then
                local target = targetOf(ledger, entry.item.id)
                if target and (stock[entry.item.id] or 0) >= target * production.stockCeiling then
                    ok = false
                end
            end
        end
        if not ok then break end
        for _, entry in ipairs(recipe.inputs) do
            stock[entry.item.id] = stock[entry.item.id] - entry.count
        end
        for _, entry in ipairs(recipe.outputs) do
            if ledger.target[entry.item.id] then
                stock[entry.item.id] = (stock[entry.item.id] or 0) + entry.count
            end
        end
    end
end

--- A ledger's people for `dt`: their basket, then they come or go (Demand).
---@param ledger GalaxyLedger
---@param dt number
local function runPeople(ledger, dt)
    local pop = demandCfg().population
    local people = peopleOf(ledger)
    local hours = dt / 3600
    ledger.need = {}
    local asked, had = 0, 0
    for _, entry in ipairs(pop.basket) do
        local id = idOf(entry[1])
        if id then
            local rate = entry[2] * people.population / 1000
            ledger.need[id] = rate
            local want = rate * hours
            local got = take(ledger, id, want)
            asked, had = asked + want * priceOf(id), had + got * priceOf(id)
        end
    end
    GalaxyEconomy.stats.people = GalaxyEconomy.stats.people + had
    GalaxyEconomy.stats.unmet = GalaxyEconomy.stats.unmet + (asked - had)
    local unmet = asked > 0 and 1 - had / asked or 0
    local change = unmet < 0.05 and pop.grow * hours or -pop.shrink * unmet * hours
    people.population = math.max(people.base * pop.min, math.min(people.room, people.population * (1 + change)))
end

--- A station's lines run, its people eat, for `dt` seconds.
---@param ledger GalaxyLedger
---@param dt number
local function runStation(ledger, dt)
    for _, item in ipairs(lineOrder(ledger)) do runLine(ledger, item, dt) end
    runPeople(ledger, dt)
end

--- The time a ledger moves on by to reach `now` (at most `maxCatchUp`);
--- it is at `now` after.
---@param ledger GalaxyLedger
---@param now number
---@return number
local function catchUp(ledger, now)
    local dt = math.min(now - (ledger.at or now), cfg().maxCatchUp)
    ledger.at = now
    return dt
end

--- Move a ledger's own station on from its time to `now` (its lines and
--- its people; the system's ships move with the system, `update`).
---@param ledger GalaxyLedger
---@param now number
function GalaxyEconomy:advance(ledger, now)
    local dt = catchUp(ledger, now)
    if dt > 0 then runStation(ledger, dt) end
end

---@param ledger GalaxyLedger
---@return boolean
local function lawful(ledger)
    return not ledger.isHideout
end

--- The goods the system's lines make.
---@param ledgers GalaxyLedger[]
---@return table<integer, boolean>
local function madeIn(ledgers)
    ---@type table<integer, boolean>
    local made = {}
    for _, ledger in ipairs(ledgers) do
        for _, line in ipairs(ledger.recipes) do
            local recipe = Productions:getDefinition(line.id)
            for _, entry in ipairs(recipe and recipe.outputs or {}) do made[entry.item.id] = true end
        end
    end
    return made
end

--- Whether a ledger's lines use an item.
---@param ledger GalaxyLedger
---@param id integer
---@return boolean
local function uses(ledger, id)
    for _, line in ipairs(ledger.recipes) do
        local recipe = Productions:getDefinition(line.id)
        for _, entry in ipairs(recipe and recipe.inputs or {}) do
            if entry.item.id == id then return true end
        end
    end
    return false
end

--- A system's ores, if none were written down: the belt ores its stations hold.
---@param sys GalaxySystemState
---@param ledgers GalaxyLedger[]
---@return integer[]
local function oresOf(sys, ledgers)
    if sys.oreIds then return sys.oreIds end
    ---@type integer[]
    local ids = {}
    ---@type table<integer, boolean>
    local seen = {}
    for _, ore in ipairs(OreData.fallback()) do
        for _, ledger in ipairs(ledgers) do
            if not seen[ore.id] and (ledger.stock[ore.id] or 0) > 0 then
                seen[ore.id] = true
                ids[#ids + 1] = ore.id
            end
        end
    end
    sys.oreIds = ids
    return ids
end

--- The miners, for `dt`: each ore a station uses and holds less than
--- `mining.surplusAt` targets of gets an even share of the miners' time,
--- delivered to the station shortest of it. Returns the share of their
--- time spent mining (the rest go hauling).
---@param sys GalaxySystemState
---@param ledgers GalaxyLedger[] the lawful ones
---@param miners number
---@param dt number
---@return number
local function mine(sys, ledgers, miners, dt)
    if miners <= 0 then return 0 end
    local mining = Config.game.mining
    local cargo = Config.game.npc.roles.miner and Config.game.npc.roles.miner.cargo or 12
    ---@type { id: integer, ledger: GalaxyLedger }[]
    local wanted = {}
    for _, id in ipairs(oresOf(sys, ledgers)) do
        ---@type GalaxyLedger|nil
        local best
        ---@type number|nil
        local bestFill
        for _, ledger in ipairs(ledgers) do
            local target = targetOf(ledger, id)
            if target and uses(ledger, id) then
                local fill = (ledger.stock[id] or 0) / math.max(1, target)
                if fill < mining.surplusAt and (not bestFill or fill < bestFill) then best, bestFill = ledger, fill end
            end
        end
        if best then wanted[#wanted + 1] = { id = id, ledger = best } end
    end
    if #wanted == 0 then return 0 end
    local used = 0
    local share = miners * dt / #wanted
    for _, w in ipairs(wanted) do
        local run = cargo * mining.timePerUnit * OreData.cutTime(w.id) + cfg().legSeconds * 2 + mining.sellTime
        local room = math.max(0, (targetOf(w.ledger, w.id) or 0) * mining.surplusAt - (w.ledger.stock[w.id] or 0))
        local units = math.min(room, share / run * cargo)
        put(w.ledger, w.id, units)
        used = used + units / cargo * run
        GalaxyEconomy.stats.mined = GalaxyEconomy.stats.mined + units * priceOf(w.id)
    end
    return math.min(1, used / (miners * dt))
end

--- Fill a run from candidate lines `{ id, units, worth }`, the biggest worth
--- first, up to the budget and `freight.maxLines` goods.
---@param lines { id: integer, units: integer, worth: number, need?: number }[]
---@param budget number
---@return CargoOrder[]
local function fill(lines, budget)
    table.sort(lines, function(a, b)
        -- Imports: the emptiest shelf first, whatever its goods cost
        if a.need and b.need and a.need ~= b.need then return a.need > b.need end
        if a.worth ~= b.worth then return a.worth > b.worth end
        return a.id < b.id
    end)
    ---@type CargoOrder[]
    local orders = {}
    for _, line in ipairs(lines) do
        if budget <= 0 or #orders >= Config.game.freight.maxLines then break end
        local price = priceOf(line.id)
        local units = math.min(line.units, math.floor(budget / math.max(1, price)))
        if units >= 1 then
            orders[#orders + 1] = { id = line.id, units = units }
            budget = budget - units * price
        end
    end
    return orders
end

---@param ledger GalaxyLedger
---@return number
local function budget(ledger)
    local b = Config.game.freight.budget
    return b[1] + (b[2] - b[1]) * roll(ledger)
end

--- What a ledger holds of an item over what it exports down to.
---@param ledger GalaxyLedger
---@param id integer
---@return number
local function spareOf(ledger, id)
    return (ledger.stock[id] or 0) - (targetOf(ledger, id) or math.huge) * Config.game.freight.exportAbove
end

--- What a ledger still has room for of an item before it would export it.
---@param ledger GalaxyLedger
---@param id integer
---@return number
local function roomFor(ledger, id)
    local target = targetOf(ledger, id)
    if not target or ledger.isHideout then return 0 end
    return target * Config.game.freight.exportAbove - (ledger.stock[id] or 0)
end

--- Whether raiders got a load of remnant or gatefire on its way to a
--- station: the only freight worth it to them everywhere.
---@param ledger GalaxyLedger the station it was for
---@param id integer
---@param units number
---@return boolean
local function robbed(ledger, id, units)
    if not require("Modules.Economy.Managers.Freight").neighboursOnly(id) then return false end
    local chance = Config.game.gatefire.convoyLoss[ledger.hostility or 1] or 0
    if chance <= 0 or roll(ledger) >= chance then return false end
    GalaxyEconomy.stats.robbed = GalaxyEconomy.stats.robbed + units * priceOf(id)
    return true
end

--- An import run (Freight.importRun, on ledgers): what the system does not
--- make, for the station shortest of it, out of the neighbours' spare
--- first, then from beyond.
---@param ledgers GalaxyLedger[]
---@param neighbours GalaxyLedger[]
---@param made table<integer, boolean>
local function importRun(ledgers, neighbours, made)
    local Freight = require("Modules.Economy.Managers.Freight")
    local f = Config.game.freight
    local best, bestLines, bestEmpty = nil, nil, 0
    for _, ledger in ipairs(ledgers) do
        ---@type { id: integer, units: integer, worth: number, need?: number }[]
        local lines = {}
        local empty = 0
        for id in pairs(ledger.target) do
            if not made[id] and Freight.travels(id) then
                local target = targetOf(ledger, id) or 0
                local held = ledger.stock[id] or 0
                if held < target * f.importBelow then
                    local units = math.floor(target * f.importTo - held)
                    if Freight.neighboursOnly(id) then
                        local spare = 0
                        for _, there in ipairs(neighbours) do spare = spare + math.max(0, spareOf(there, id)) end
                        units = math.min(units, math.floor(spare))
                    end
                    local short = units / (target * f.importTo)
                    lines[#lines + 1] = { id = id, units = units, worth = units * priceOf(id), need = short }
                    empty = empty + short
                end
            end
        end
        if empty > bestEmpty then best, bestLines, bestEmpty = ledger, lines, empty end
    end
    if not best or not bestLines then return end
    for _, order in ipairs(fill(bestLines, budget(best))) do
        ---@type number
        local need = order.units
        for _, there in ipairs(neighbours) do
            if need <= 0 then break end
            local spare = spareOf(there, order.id)
            if spare >= 1 then
                local got = take(there, order.id, math.min(spare, need))
                need = need - got
                GalaxyEconomy.stats.fromNeighbours = GalaxyEconomy.stats.fromNeighbours + got * priceOf(order.id)
            end
        end
        GalaxyEconomy.stats.imported = GalaxyEconomy.stats.imported + order.units * priceOf(order.id)
        if not robbed(best, order.id, order.units) then put(best, order.id, order.units) end
    end
end

--- An export run (Freight.exportRun, on ledgers): the station with the most
--- worth over its targets that the markets beyond still take, out to a
--- neighbour that has room for it, else beyond.
---@param ledgers GalaxyLedger[]
---@param neighbours GalaxyLedger[]
---@return boolean
local function exportRun(ledgers, neighbours)
    local Freight = require("Modules.Economy.Managers.Freight")
    local f = Config.game.freight
    local best, bestLines, bestWorth = nil, nil, 0
    for _, ledger in ipairs(ledgers) do
        ---@type { id: integer, units: integer, worth: number, need?: number }[]
        local lines = {}
        local worth = 0
        for id in pairs(ledger.target) do
            local def = Items:getDefinition(id)
            if def and def.group ~= "Waste" and Freight.travels(id) then
                ---@type number
                local takes = Freight.galaxyTakes(id)
                if Freight.neighboursOnly(id) then
                    takes = 0
                    for _, there in ipairs(neighbours) do takes = takes + math.max(0, math.floor(roomFor(there, id))) end
                end
                local spare = math.floor(math.min(takes,
                    (ledger.stock[id] or 0) - (targetOf(ledger, id) or 0) * f.exportAbove))
                if spare >= 1 then
                    local w = spare * priceOf(id)
                    lines[#lines + 1] = { id = id, units = spare, worth = w }
                    worth = worth + w
                end
            end
        end
        if worth > bestWorth then best, bestLines, bestWorth = ledger, lines, worth end
    end
    if not best or not bestLines or bestWorth < f.minExportWorth then return false end
    for _, order in ipairs(fill(bestLines, budget(best))) do
        ---@type number
        local left = take(best, order.id, order.units)
        for _, there in ipairs(neighbours) do
            if left <= 0 then break end
            local room = roomFor(there, order.id)
            if room >= 1 then
                ---@type number
                local units = room < left and room or left
                if not robbed(there, order.id, units) then put(there, order.id, units) end
                left = left - units
                GalaxyEconomy.stats.toNeighbours = GalaxyEconomy.stats.toNeighbours + units * priceOf(order.id)
            end
        end
        if left > 0 then Freight.shipBeyond(order.id, left) end
        GalaxyEconomy.stats.exported = GalaxyEconomy.stats.exported + order.units * priceOf(order.id)
    end
    return true
end

--- A run between the system's stations (Think's pickTradeRoute): the good
--- one holds plenty of that another, short of it, values a tenth higher.
---@param ledgers GalaxyLedger[]
---@return boolean
local function inSystemRun(ledgers)
    if #ledgers < 2 then return false end
    ---@type { src: GalaxyLedger, dst: GalaxyLedger, id: integer, margin: number, value: number, units: number }|nil
    local best
    for _, src in ipairs(ledgers) do
        for id, held in pairs(src.stock) do
            local target = targetOf(src, id)
            if target and held >= 2 and held >= target * 0.30 then
                local value = ledgerPrice(src, id)
                for _, dst in ipairs(ledgers) do
                    local dstTarget = dst ~= src and targetOf(dst, id)
                    if dstTarget then
                        local dstHeld = dst.stock[id] or 0
                        local margin = (ledgerPrice(dst, id) - value) / math.max(1, value)
                        if dstHeld < dstTarget * 0.65 and margin >= 0.10 and (not best or margin > best.margin) then
                            best = { src = src, dst = dst, id = id, margin = margin, value = value,
                                     units = math.min(held * 0.35, dstTarget - dstHeld) }
                        end
                    end
                end
            end
        end
    end
    if not best then return false end
    local units = math.floor(math.min(best.units, budget(best.src) / math.max(1, best.value)))
    if units < 1 then return false end
    put(best.dst, best.id, take(best.src, best.id, units))
    GalaxyEconomy.stats.moved = GalaxyEconomy.stats.moved + units * priceOf(best.id)
    return true
end

--- The system's ships' upkeep for `hours` (Demand:resupply, spread over its
--- stations), and the fittings they wear out.
---@param ledgers GalaxyLedger[]
---@param ships number
---@param hours number
local function upkeep(ledgers, ships, hours)
    if ships <= 0 or #ledgers == 0 then return end
    local up = demandCfg().upkeep
    local each = ships / #ledgers
    for _, ledger in ipairs(ledgers) do
        ledger.need = ledger.need or {}
        for _, entry in ipairs(up.basket) do
            local id = idOf(entry[1])
            if id then
                ledger.need[id] = (ledger.need[id] or 0) + entry[2] * each
                local got = take(ledger, id, entry[2] * each * hours)
                GalaxyEconomy.stats.upkeep = GalaxyEconomy.stats.upkeep + got * priceOf(id)
            end
        end
        -- Worn fittings: off the fullest shelf of them
        local worn = up.wear * each * hours
        local pick, most = nil, 0
        for id, held in pairs(ledger.stock) do
            local def = held > most and Items:getDefinition(id)
            if def and (def.group == "Module" or def.group == "Weapon") and priceOf(id) <= up.wearMaxPrice then pick, most = id, held end
        end
        if pick then
            local got = take(ledger, pick, worn)
            GalaxyEconomy.stats.upkeep = GalaxyEconomy.stats.upkeep + got * priceOf(pick)
        end
    end
end

--- The system's building work for `dt`: what has come in of the bill goes
--- in (but for `keep` of what the station keeps for its lines); built, the
--- station has room for more people; and in time it starts the next.
---@param sys GalaxySystemState
---@param ledgers GalaxyLedger[]
---@param dt number
local function build(sys, ledgers, dt)
    local con = demandCfg().construction
    for _, ledger in ipairs(ledgers) do
        local project = ledger.project
        if project then
            local left = 0
            for id, units in pairs(project.needs) do
                local own = (targetOf(ledger, id) or 0) - units
                local spare = (ledger.stock[id] or 0) - own * con.keep
                if spare > 0 then
                    local got = take(ledger, id, math.min(units, spare))
                    project.needs[id] = units - got
                end
                left = left + math.max(0, project.needs[id])
            end
            -- What nobody brings in `maxWait` hours is shipped in from outside
            project.age = (project.age or 0) + dt / 3600
            if left < 1 or project.age >= con.maxWait then
                local people = peopleOf(ledger)
                people.room = people.room + project.room
                ledger.project = nil
                GalaxyEconomy.stats.built = GalaxyEconomy.stats.built + 1
            end
        end
    end
    sys.nextProject = (sys.nextProject or con.every[1] * 3600) - dt
    if sys.nextProject > 0 then return end
    ---@type GalaxyLedger|nil
    local best
    ---@type number|nil
    local bestFill
    for _, ledger in ipairs(ledgers) do
        local people = peopleOf(ledger)
        local fillRate = people.room > 0 and people.population / people.room or 1
        if not ledger.project and people.room < people.base * con.maxRoom and (not bestFill or fillRate > bestFill) then
            best, bestFill = ledger, fillRate
        end
    end
    local r = best and roll(best) or 0.5
    sys.nextProject = (con.every[1] + (con.every[2] - con.every[1]) * r) * 3600
    if not best then return end
    local plan = con.projects[math.min(#con.projects, 1 + math.floor(r * #con.projects))]
    ---@type table<integer, number>
    local needs = {}
    for _, entry in ipairs(plan.bill) do
        local id = idOf(entry[1])
        if id then needs[id] = (needs[id] or 0) + entry[2] end
    end
    best.project = { name = plan.name, needs = needs, room = peopleOf(best).base * plan.room }
end

--- An expansion the player paid for (StationEquity:invest) at a station
--- off-screen.
---@param ledger GalaxyLedger
---@param name string
---@param needs table<integer, number>
---@param room number of the station's base people
function GalaxyEconomy:fund(ledger, name, needs, room)
    ledger.project = { name = name, needs = needs, room = peopleOf(ledger).base * room }
end

---@class (exact) GalaxyHaulPlan
---@field own GalaxyLedger[] its lawful stations
---@field npcs table<string, integer> its level's ships by role
---@field runs integer hauler runs due
---@field made table<integer, boolean> the goods its lines make, and its belt ores

--- A system's miners for `dt`, and the hauler runs that leaves due; nil
--- for a system with no lawful station.
---@param sys GalaxySystemState
---@param ledgers GalaxyLedger[]
---@param dt number
---@param traffic number the share of the usual runs its gates let through (Gatefire)
---@return GalaxyHaulPlan|nil
local function haulPlan(sys, ledgers, dt, traffic)
    local levels = Config.game.hostility.levels
    local home = Config.game.hostility.homeLevel or 1
    local level = levels[ledgers[1] and ledgers[1].hostility or home] or levels[home]
    local npcs = level and level.npcs or {}
    ---@type GalaxyLedger[]
    local own = {}
    for _, ledger in ipairs(ledgers) do
        if lawful(ledger) then own[#own + 1] = ledger end
    end
    if #own == 0 then return nil end
    local miners = npcs.miner or 0
    sys.miningShare = mine(sys, own, miners, dt)
    -- Miners with no ore wanted give their places to traders
    local haulers = (npcs.trader or 0) + miners * (1 - sys.miningShare)
    sys.haulAcc = (sys.haulAcc or 0) + haulers * traffic * dt / cfg().haulerCycle
    local runs = math.min(math.floor(sys.haulAcc), cfg().maxRunsPerSystem)
    sys.haulAcc = math.min(sys.haulAcc - runs, cfg().maxRunsPerSystem)
    -- What its lines make, and the ores of its belts (the miners'), are
    -- never imported
    local made = madeIn(own)
    for _, id in ipairs(oresOf(sys, own)) do made[id] = true end
    return { own = own, npcs = npcs, runs = runs, made = made }
end

--- One gate hauler's run: an import, then an export or a run between the
--- system's own stations.
---@param self GalaxyEconomy
---@param plan GalaxyHaulPlan
---@param neighbours GalaxyLedger[]
local function haulRun(self, plan, neighbours)
    local own = plan.own
    importRun(own, neighbours, plan.made)
    if roll(own[1]) < Config.game.freight.exportChance or not inSystemRun(own) then
        exportRun(own, neighbours)
    end
    self.stats.runs = self.stats.runs + 1
end

--- After the runs: every ship's upkeep, and the system's building.
---@param sys GalaxySystemState
---@param plan GalaxyHaulPlan
---@param dt number
local function shipsAfter(sys, plan, dt)
    local ships = 0
    for role, n in pairs(plan.npcs) do
        if not role:find("^pirate") then ships = ships + n end
    end
    upkeep(plan.own, ships, dt / 3600)
    build(sys, plan.own, dt)
end

--- A system's ships for `dt`: miners, haulers, upkeep and building.
---@param sys GalaxySystemState
---@param ledgers GalaxyLedger[]
---@param neighbours GalaxyLedger[] the stations of the systems one jump away
---@param dt number
function GalaxyEconomy:runSystem(sys, ledgers, neighbours, dt)
    local plan = haulPlan(sys, ledgers, dt, 1)
    if not plan then return end
    for _ = 1, plan.runs do haulRun(self, plan, neighbours) end
    shipsAfter(sys, plan, dt)
end

--- The stations of each system but the live one, in key order (so a run
--- is repeatable).
---@param currentSystemId integer
---@return table<integer, GalaxyLedger[]>
function GalaxyEconomy:bySystem(currentSystemId)
    ---@type string[]
    local keys = {}
    for key, ledger in pairs(self.stations) do
        if ledger.systemId ~= currentSystemId then keys[#keys + 1] = key end
    end
    table.sort(keys)
    ---@type table<integer, GalaxyLedger[]>
    local out = {}
    for _, key in ipairs(keys) do
        local ledger = self.stations[key]
        local list = out[ledger.systemId]
        if not list then
            list = {}
            out[ledger.systemId] = list
        end
        list[#list + 1] = ledger
    end
    return out
end

--- What a ledger's station would ask and bid for an item now (the live
--- markets' scarcity rule, the station's spread either side).
---@param ledger GalaxyLedger
---@param itemId integer
---@return number|nil bid, number|nil ask
function GalaxyEconomy:quote(ledger, itemId)
    local trade = Config.game.trade
    local target = ledger.target[itemId]
    if not target then return nil, nil end
    local units = ledger.stock[itemId] or 0
    local price = ledgerPrice(ledger, itemId)
    local half = trade.spread * 0.5
    local bid = math.max(1, math.floor(price * (1 - half)))
    ---@type number|nil
    local ask = math.max(bid + 1, math.ceil(price * (1 + half)))
    -- Nothing on the shelves: nothing to sell
    if units < 1 then ask = nil end
    return bid, ask
end

--- The systems one jump from each system.
---@param galaxy Galaxy|nil
---@return table<integer, integer[]>
local function neighboursOf(galaxy)
    ---@type table<integer, integer[]>
    local out = {}
    for _, link in pairs(galaxy and galaxy.links or {}) do
        out[link.a] = out[link.a] or {}
        out[link.b] = out[link.b] or {}
        -- (nothing goes through a gate that is out)
        if Gatefire.linkState(link) ~= "dark" then
            table.insert(out[link.a], link.b)
            table.insert(out[link.b], link.a)
        end
    end
    return out
end

-- When this frame's share of a pass (GalaxyEconomy:update) began, and how
-- long that share is
local slice = { started = nil, frameMs = nil }

--- A point a pass stops at till the next frame, when this frame's share
--- of time is spent (none in the sim: it runs a pass at once).
---@async
local function pause()
    if not slice.started then return end
    if slice.started:getElapsed() * 1000 >= slice.frameMs then coroutine.yield() end
end

--- A system's gates burn for `dt` and are fed from its lawful stations'
--- shelves (Gatefire); the first of them keeps what they need.
---@param self GalaxyEconomy
---@param id integer
---@param plan GalaxyHaulPlan
---@param dt number
---@param galaxy Galaxy|nil
local function feedGates(self, id, plan, dt, galaxy)
    local fuel = Gatefire.itemId()
    local hub = plan.own[1]
    if hub.target[fuel] then
        hub.need = hub.need or {}
        hub.need[fuel] = (hub.need[fuel] or 0) + Gatefire.burnRate(galaxy, id, plan.runs * 3600 / dt)
    end
    local bought = Gatefire.step(galaxy, id, dt / 3600, plan.runs, function(units)
        ---@type number
        local got = 0
        for _, ledger in ipairs(plan.own) do got = got + take(ledger, fuel, units - got) end
        return got
    end)
    self.stats.gatefire = self.stats.gatefire + bought
end

--- One system's step: each station moves on, then the system's ships run,
--- then its market notes are refreshed.
---@param self GalaxyEconomy
---@param id integer
---@param systems table<integer, GalaxyLedger[]>
---@param links table<integer, integer[]>
---@param keys table<GalaxyLedger, string>
---@param galaxy Galaxy|nil
---@async
local function stepSystem(self, id, systems, links, keys, galaxy)
    local own = systems[id]
    -- A capital's moon mining operation stocks its trade hub
    local lunar = LunarOps.at(id)
    local hubKey = string.format("%d:1", id)
    for _, ledger in ipairs(own) do
        local dt = catchUp(ledger, self.now)
        if dt > 0 then
            ---@type ScoredLedgerLine[]
            local order = {}
            for _, line in ipairs(ledger.recipes) do
                pause()
                order[#order + 1] = scoreLine(ledger, line)
            end
            for _, item in ipairs(sortLines(order)) do
                pause()
                runLine(ledger, item, dt)
            end
            runPeople(ledger, dt)
            if lunar and keys[ledger] == hubKey then
                put(ledger, lunar.itemId,
                    LunarOps.supply(ledger.stock[lunar.itemId] or 0, targetOf(ledger, lunar.itemId), dt))
            end
            -- ...and its miners rake its rifts, for the hub that refines it
            if keys[ledger] == hubKey and lawful(ledger) and uses(ledger, RemnantOps.rawId()) then
                local raw = RemnantOps.rawId()
                local units = RemnantOps.supply(RemnantOps.held(galaxy, id, ledger.hostility),
                    ledger.stock[raw] or 0, targetOf(ledger, raw), dt)
                put(ledger, raw, units)
                self.stats.raked = self.stats.raked + units
            end
        end
    end
    pause()
    local now = self.now
    local sys = self:system(id, now)
    local span = math.min(now - (sys.at or now), cfg().maxCatchUp)
    sys.at = now
    if span > 0 then
        ---@type GalaxyLedger[]
        local neighbours = {}
        for _, other in ipairs(links[id] or {}) do
            for _, ledger in ipairs(systems[other] or {}) do
                if lawful(ledger) then neighbours[#neighbours + 1] = ledger end
            end
        end
        local plan = haulPlan(sys, own, span, Gatefire.traffic(galaxy, id))
        if plan then
            for _ = 1, plan.runs do
                pause()
                haulRun(self, plan, neighbours)
            end
            pause()
            feedGates(self, id, plan, span, galaxy)
            shipsAfter(sys, plan, span)
        end
    end
    local MarketIntel = require("Modules.Economy.Managers.MarketIntel")
    for _, ledger in ipairs(own) do
        ---@type table<integer, MarketIntelQuote>
        local quotes = {}
        local n = 0
        for itemId in pairs(ledger.target) do
            n = n + 1
            if n % 16 == 1 then pause() end
            local bid, ask = self:quote(ledger, itemId)
            if bid or ask then quotes[itemId] = { bid = bid, ask = ask } end
        end
        MarketIntel.stations[keys[ledger]] = {
            systemId = ledger.systemId,
            label = ledger.label,
            at = self.now,
            quotes = quotes,
        }
    end
    if #own > 0 then MarketIntel:markDirty() end
end

--- Each frame: every `interval` seconds a pass starts that moves every
--- system on and refreshes what the market notes say of it. The pass runs
--- as a coroutine that stops (`pause`) between production lines
--- and hauler runs once the frame has spent `frameMs` milliseconds on it,
--- and carries on next frame, so it never costs a frame much. Without
--- `frameMs` (the economy sim) a pass is done at once. A pass is dropped
--- when the ledgers change under it (a jump, a load); the next starts at
--- once, and the systems it had done have nothing to catch up.
---@param dt number
---@param now number the game clock
---@param currentSystemId integer the system that is live (its stations have no ledger)
---@param galaxy Galaxy|nil the galaxy, for the gates between systems
---@param frameMs number|nil milliseconds a frame may spend
function GalaxyEconomy:update(dt, now, currentSystemId, galaxy, frameMs)
    self.timer = self.timer - dt
    self.now = now
    local pass = self.pass
    if pass and (pass.epoch ~= self.epoch or pass.currentSystemId ~= currentSystemId) then
        pass = nil
        self.timer = 0
    end
    if not pass then
        if self.timer > 0 then return end
        self.timer = cfg().interval
        local systems = self:bySystem(currentSystemId)
        local links = neighboursOf(galaxy)
        ---@type table<GalaxyLedger, string>
        local keys = {}
        for key, ledger in pairs(self.stations) do keys[ledger] = key end
        ---@type integer[]
        local ids = {}
        for id in pairs(systems) do ids[#ids + 1] = id end
        table.sort(ids)
        if #ids == 0 then return end
        pass = {
            ---@async
            thread = coroutine.create(function()
                for _, id in ipairs(ids) do stepSystem(self, id, systems, links, keys, galaxy) end
            end),
            epoch = self.epoch,
            currentSystemId = currentSystemId,
        }
    end
    local clock = frameMs and rawget(_G, "TimeStamp")
    slice.started, slice.frameMs = clock and clock.Now() or nil, frameMs
    local ok, err = coroutine.resume(pass.thread)
    slice.started = nil
    if not ok then
        self.pass = nil
        error(debug.traceback(pass.thread, tostring(err)), 0)
    end
    self.pass = coroutine.status(pass.thread) ~= "dead" and pass or nil
end

--- For a save.
---@return GalaxyEconomySave
function GalaxyEconomy:snapshot()
    return { stations = self.stations, systems = self.systems }
end

--- From a save.
---@param state GalaxyEconomySave
function GalaxyEconomy:restoreState(state)
    self.stations = state.stations or {}
    self.systems = state.systems or {}
    self.timer = 0
    self.epoch = self.epoch + 1
    self.pass = nil
end

return GalaxyEconomy
