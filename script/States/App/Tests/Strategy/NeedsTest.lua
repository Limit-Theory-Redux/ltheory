-- The economy as a reason (no game): what factions run short of in the history's market, what they covet of each
-- other, how trade ties them, and how the live system's real stocks reach their leaders. Deterministic.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr.exe Strategy/NeedsTest
--
-- Design: doc/script/history.md ("What a faction needs"), doc/script/strategy.md ("Shortages and prices")

local Application = require("States.Application")
local History = require("Shared.History")
local Needs = require("Shared.History.Needs")
local Market = require("Shared.History.Civ.MarketProcess")
local LiveMarket = require("Shared.Strategy.LiveMarket")
local Mind = require("Shared.Strategy.Mind")
local Signals = require("Shared.Strategy.Signals")
local StrategyConfig = require("Config.Economy.StrategyConfig")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local Items = require("Shared.Registries.Items")

---@class NeedsTest: Application
local NeedsTest = Subclass("NeedsTest", Application)

local N = #Market.Goods
local FOOD = 4

---@param ok any
---@param what string
---@return boolean
function NeedsTest:check(ok, what)
    if ok then self.passed = self.passed + 1 else self.failed = self.failed + 1 end
    Log.Info("NeedsTest: %s - %s", ok and "ok" or "FAILED", what)
    return ok and true or false
end

---Two neighbours at peace, each owning its system: the first with stations next to the second's.
---@param model CivModel
---@return CivSystem|nil, CivSystem|nil
local function neighbours(model)
    for _, s in ipairs(model.systems) do
        local own = s.owner and model:holding(s, s.owner)
        for _, id in ipairs(own and own.stations >= 1 and s.links or {}) do
            local o = model.systems[id]
            if o.owner and o.owner ~= s.owner and not model:atWar(s.owner, o.owner) then return s, o end
        end
    end
    return nil, nil
end

function NeedsTest:needs()
    local model = History.runOnGalaxy(nil, 5, 200, { systems = 80, annals = false })
    local sound, some = true, 0
    for _, f in ipairs(model.factions) do
        if f.alive then
            for g = 1, N do
                local need = f.needs and f.needs[g]
                sound = sound and need ~= nil and need >= 0 and need <= 1
                some = some + ((need or 0) > 0.05 and 1 or 0)
            end
        end
    end
    self:check(sound and some > 0, string.format("every faction has its needs, 0 to 1 (%d felt)", some))

    local home, next_ = neighbours(model)
    if not self:check(home ~= nil, "two neighbours at peace") then return end
    local a, b = model.factions[home.owner], model.factions[next_.owner]
    -- Food is short with the first alone, and the second makes more than it eats.
    for g = 1, N do a.needs[g] = 0 end
    a.needs[FOOD] = 0.8
    for _, s in ipairs(model.systems) do
        local i = (s.id - 1) * N + FOOD
        model.market.made[i], model.market.used[i] = s.id == next_.id and 100 or 10, s.id == next_.id and 50 or 20
    end
    local want, good = Needs.covets(model, a, b)
    self:check(good == FOOD and math.abs(want - 0.4) < 1e-9, string.format("it covets the food next door (%.2f)", want))
    self:check(Needs.covets(model, b, a) < want, "more than the other covets anything of its")

    local strategy = model:process("strategy")
    -- At odds where the leader would just not go to war for nothing.
    local asked, first = 0, nil
    b.fleet = 200
    for fleet = 0, 400 do
        a.fleet = fleet
        if not first and strategy:willing(model, a, b, false, 1) then first = fleet end
        if strategy:willing(model, a, b, false, 0) then asked = fleet break end
    end
    self:check(first ~= nil and first < asked,
        string.format("a leader goes to war with less for what they need (%s ships, %d without)", tostring(first),
            asked))
end

---Trade ties two factions, and none passes between two at war.
function NeedsTest:ties()
    local model = History.runOnGalaxy(nil, 5, 200, { systems = 80, annals = false })
    local market = model:process("market")
    market:step(model, 1)
    local pair, most = nil, 0
    for key, value in pairs(market.between) do
        if value > most then pair, most = key, value end
    end
    if not self:check(pair ~= nil, "two factions trade") then return end
    local a, b = model.pairOf(pair)
    local tie = Needs.tie(model, a, b)
    self:check(tie > 0 and tie <= 1, string.format("it ties them (%.2f)", tie))
    model.activeWars[pair] = true
    market:step(model, 1)
    self:check(market.between[pair] == nil and Needs.tie(model, a, b) == 0, "war cuts it")
end

---The wars that are fought over something say so.
function NeedsTest:reasons()
    local model = History.runOnGalaxy(nil, 5, 400, { systems = 80, annals = false })
    local names, wars, over, told = {}, 0, 0, true
    for _, good in ipairs(Market.Goods) do names[good.name] = true end
    local Narrator = require("Shared.History.Narrator")
    for _, e in ipairs(model.events) do
        if e.kind == model.Kind.WarDeclared then
            wars = wars + 1
            if e.outcome then
                over = over + 1
                told = told and names[e.outcome] and Narrator.line(model, e):find(" over " .. e.outcome, 1, true) ~= nil
            end
        end
    end
    self:check(over > 0 and over < wars and told,
        string.format("%d of %d wars are over a good, and told so", over, wars))
end

---A star system's stations, by kind, each holding `share` of what it would like to.
---@param share number
---@return table[]
local function stations(share)
    local list = {}
    for _, kind in ipairs({ "PowerPlant", "Refinery", "Foundry", "Colony" }) do
        list[#list + 1] = { lines = StationEconomies[kind].modules, stock = function() return 100 * share end }
    end
    return list
end

function NeedsTest:live()
    self:check(LiveMarket.goodOf(Items.RawMaterials.IronOre.id) == 1
        and LiveMarket.goodOf(Items.Consumables.Rations.id) == FOOD
        and LiveMarket.goodOf(Items.Miscellaneous.EnergyCell.id) == 3, "items count as the history's goods")
    local full, empty = LiveMarket.fills(stations(1), 8, 240), LiveMarket.fills(stations(0.1), 8, 240)
    self:check(full[FOOD] and empty[FOOD] and full[FOOD] > empty[FOOD],
        string.format("fuller stations measure fuller (food %.2f, %.2f)", full[FOOD] or -1, empty[FOOD] or -1))

    local model = History.runOnGalaxy(nil, 5, 200, { systems = 80, annals = false })
    local home, next_ = neighbours(model)
    if not self:check(home ~= nil, "two neighbours at peace") then return end
    local h = model:holding(home, home.owner)
    local i = (home.id - 1) * N + FOOD
    model.market.made[(next_.id - 1) * N + FOOD], model.market.used[(next_.id - 1) * N + FOOD] = 100, 20
    local state = {}
    local function tick(fill)
        Mind.tick(model, state, { system = home.id, market = fill, signals = Signals():fold(), years = 0, live = { {
            faction = home.owner, stations = h.stations, ships = h.fleet,
            heldStations = h.stations, heldFleet = h.fleet,
            seededStations = h.stations, seededShips = h.fleet } } }, StrategyConfig)
    end
    -- From its usual price, which leaves room both ways.
    model:process("market"):setPrice(model, home.id, FOOD, Market.Goods[FOOD].base)
    local before = model.market.price[i]
    tick({ [FOOD] = 0.5 })
    self:check(math.abs(model.market.price[i] - before) < 1e-6, "the first measure leaves the history's price as it is")
    local rel = model:relation(home.owner, next_.owner)
    rel.tension = 0.1
    tick({ [FOOD] = 0.1 })
    local dear, strained = model.market.price[i], rel.tension
    self:check(dear > before, string.format("food running out makes it dear (%.0f, %.0f before)", dear, before))
    self:check(strained > 0.1, string.format("and strains relations with who has it to spare (%.3f)", strained))
    tick({ [FOOD] = 0.1 })
    self:check(rel.tension == strained, "once, not at every look")
    tick({ [FOOD] = 1 })
    self:check(model.market.price[i] < before, "plenty makes it cheap")

    local signals = Signals()
    signals:emit("economy.between", home.owner, next_.owner, nil, 50000)
    signals:emit("economy.raided", home.id, nil, nil, 1000)
    local piracy = home.piracy or 0
    Mind.tick(model, state, { system = home.id, signals = signals:fold(), years = 0, live = {} }, StrategyConfig)
    self:check(rel.tension < strained, "trade between them eases it")
    self:check(home.piracy > piracy, "a ship lost to pirates makes the system more lawless")
end

function NeedsTest:onInit()
    Application.onInit(self)
    self.passed, self.failed = 0, 0
    self:needs()
    self:ties()
    self:reasons()
    self:live()
    Log.Info("NeedsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return NeedsTest
