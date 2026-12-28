-- Checks what a trade convoy (doc/script/convoys.md) trades and keeps while it is not in the scene, stepped
-- by hand in one frame: every good of the history's market stands for items; a trade with a system of the
-- history moves its stock, price and credits, and no more than it has of either; a cargo plan keeps to what
-- is offered, wanted, carried and paid for, and its shares give each ship one station; a convoy's record
-- flies out, sells, loads for the way home and ends there with the credits and goods it had, none made
-- and none lost, and its end is told; with its gate gone, the ships that crossed go on; the convoys are saved and loaded as they
-- were; a captain's escort job lasts as long as the contract a convoy posts; a faction's leader sends a convoy
-- where it pays, by their character and what their faction needs; and a marauder chief goes for one by its
-- cargo, the odds and theirs. Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/ConvoyTest
local Application = require("States.Application")
local Entity = require("Core.ECS.Entity")
local Registry = require("Core.ECS.Registry")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local Convoys = require("Modules.Convoys.Components")
local Economy = require("Modules.Economy.Components")
local ConvoyConfig = require("Config.Economy.ConvoyConfig")
local SaveGame = require("Core.Save.SaveGame")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local SaveTypes = require("Core.Save.SaveTypes")
local CivMarket = require("Shared.History.Civ.MarketProcess")
local TradeGoods = require("Shared.Definitions.TradeGoodDefs")
local Items = require("Shared.Registries.Items")
local JobPlanner = require("Shared.Economy.JobPlanner")
local EconomyAgentSystem = require("Modules.Economy.Systems.EconomyAgentSystem")
local LiveHistory = require("Modules.Strategy.Systems.LiveHistorySystem")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ConvoyMarkets = require("Modules.Convoys.Managers.ConvoyMarkets")
local ConvoyShips = require("Modules.Convoys.Managers.ConvoyShips")
local ConvoySystem = require("Modules.Convoys.Systems.ConvoySystem")
local ConvoyRaiders = require("Modules.Convoys.Managers.ConvoyRaiders")
local ConvoyChoice = require("Shared.Strategy.ConvoyChoice")
local StrategyConfig = require("Config.Economy.StrategyConfig")

---@class EconomyConvoyTest: Application
local ConvoyTest = Subclass("EconomyConvoyTest", Application)

local GOODS = #CivMarket.Goods
local ORE, GOODS_GOOD = 1, 5

function ConvoyTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("EconomyConvoyTest: FAILED: " .. what, ...)
    end
    return ok
end

---A history of two systems: the first has ore to spare and few goods, the second the other way round.
---@return table model As far as the convoys read a `CivModel`
local function twoSystems()
    local market = { systems = 2, stock = {}, used = {}, price = {} }
    for system = 1, 2 do
        for good = 1, GOODS do
            local i = (system - 1) * GOODS + good
            local plenty = (system == 1 and good == ORE) or (system == 2 and good == GOODS_GOOD)
            local short = (system == 2 and good == ORE) or (system == 1 and good == GOODS_GOOD)
            local even = CivMarket.stockAt(CivMarket.Goods[good].base, 400, CivMarket.Goods[good].base)
            market.used[i] = 400
            market.stock[i] = even * (plenty and 3 or short and 0.3 or 1)
            market.price[i] = CivMarket.priceAt(CivMarket.Goods[good].base, 400, market.stock[i])
        end
    end
    return { market = market, factions = { { alive = true } },
        systems = { { owner = 1, credits = 200000, stations = 4 }, { owner = 1, credits = 200000, stations = 2 } } }
end

---The stock of a good in both systems together.
local function stockOf(model, good)
    return model.market.stock[good] + model.market.stock[GOODS + good]
end

function ConvoyTest:onInit()
    self.passed, self.failed = 0, 0
    self:checkGoods()
    self:checkTrade()
    self:checkPlan()
    self:checkRecord()
    self:checkCrossing()
    self:checkCount()
    self:checkSave()
    self:checkEscortJob()
    self:checkLeaders()
    self:checkChiefs()
    Log.Info("EconomyConvoyTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function ConvoyTest:checkGoods()
    local seen = {}
    for _, good in ipairs(CivMarket.Goods) do
        local items = TradeGoods[good.name]
        self:check(items ~= nil and #items > 0, "items for the history's %s", good.name)
        for i, item in ipairs(items or {}) do
            local priced = item.id and MarketplaceSystem:getStartPrice(item.id) or 0
            self:check(priced > 0 and (item.mass or 0) > 0, "item %d of %s has a price and a mass", i, good.name)
            self:check(not seen[item.id], "item %d of %s belongs to one good", i, good.name)
            seen[item.id] = true
        end
    end
end

function ConvoyTest:checkTrade()
    local base, used = 60, 400
    for _, share in ipairs({ 0.8, 1, 1.25 }) do
        local stock = CivMarket.stockAt(base, used, base * share)
        self:check(math.abs(CivMarket.priceAt(base, used, stock) - base * share) < 1e-6,
            "the stock at a price has that price (%.2f)", share)
    end

    local model = twoSystems()
    local ore = TradeGoods.ore[1].id
    local stock, price, credits = model.market.stock[ORE], model.market.price[ORE], model.systems[1].credits
    local moved, paid = ConvoyMarkets.trade(model, 1, ore, -50)
    self:check(moved == -50 and paid > 0, "units are bought from a system (%d for %d)", moved, paid)
    self:check(model.market.stock[ORE] < stock and model.market.price[ORE] > price, "its stock falls, its price rises")
    self:check(model.systems[1].credits == credits + paid, "it has what was paid")
    moved = ConvoyMarkets.trade(model, 1, ore, 50)
    self:check(moved == 50 and math.abs(model.market.stock[ORE] - stock) < 1e-6, "sold again, its stock is as before")
    self:check(math.abs(model.systems[1].credits - credits) <= 1, "and so are its credits")

    moved = ConvoyMarkets.trade(model, 1, ore, -1e9)
    self:check(moved < 0 and model.market.stock[ORE] >= -1e-6, "no more is bought than it has (%d)", moved)
    model.systems[2].credits = 100
    moved, paid = ConvoyMarkets.trade(model, 2, ore, 1000000)
    self:check(moved < 1000000 and paid <= 100 and model.systems[2].credits >= 0,
        "it pays no more than it has (%d)", paid)
end

function ConvoyTest:checkPlan()
    local model = twoSystems()
    local offers, wants = ConvoyMarkets.offersOf(model, 1), ConvoyMarkets.wantsOf(model, 2)
    local mass, credits = 1500, 20000
    local lines, value = ConvoyMarkets.plan(offers, wants, mass, credits)
    if not self:check(#lines > 0 and value > 0, "ore is worth carrying from where it is plenty") then return end
    local cost, counted = 0, {}
    for _, line in ipairs(lines) do
        cost = cost + line.count * line.price
        counted[line.item] = (counted[line.item] or 0) + line.count
        self:check(line.worth >= line.price * (1 + ConvoyConfig.minMargin), "a line earns its margin")
    end
    self:check(cost <= credits + 1e-6, "the plan keeps to its credits (%d)", math.floor(cost))
    local weighs = ConvoyMarkets.massOf(lines)
    self:check(weighs <= mass + 1e-6, "and to the hold (%d)", math.floor(weighs))
    self:check(#ConvoyMarkets.plan(offers, ConvoyMarkets.wantsOf(model, 1), mass, credits) == 0,
        "nothing is worth carrying back to where it came from")

    local holds = { 800, 600, 400 }
    -- Two stations' worth of lines: no ship is sent to both.
    for i, line in ipairs(lines) do line.station = i % 2 + 1 end
    local shares = ConvoyMarkets.share(lines, holds)
    for s, share in ipairs(shares) do
        self:check(ConvoyMarkets.massOf(share) <= holds[s] + 1e-6, "ship %d's share fits its hold", s)
        for _, line in ipairs(share) do
            self:check(line.station == share[1].station, "ship %d calls at one station", s)
            counted[line.item] = counted[line.item] - line.count
        end
    end
    for _, line in ipairs(lines) do counted[line.item] = counted[line.item] - line.count end
    for item, left in pairs(counted) do self:check(left == 0, "every unit of item %d is shared or left", item) end
end

---A convoy that sets off from system 1 with ore out of its stock, as a record all the way: the player is in
---neither system.
function ConvoyTest:checkRecord()
    local model = twoSystems()
    local ofHistory = LiveHistory.model
    LiveHistory.model = function() return model end
    ConvoySystem:clear()
    local credits = model.systems[1].credits + model.systems[2].credits
    local ore, goods = stockOf(model, ORE), stockOf(model, GOODS_GOOD)

    local purse = 40000
    model.systems[1].credits = model.systems[1].credits - purse
    local convoy = ConvoySystem:add({ faction = 1, home = 1, away = 2, system = 1, to = 2, purse = purse, danger = 0,
        ships = { { kind = "Hauler", role = "cargo", cargo = {} }, { kind = "Hauler", role = "cargo", cargo = {} },
            { kind = "Fighter", role = "guard", cargo = {} } } })
    ConvoySystem:buyFar(convoy, (ConvoyMarkets.plan(ConvoyMarkets.offersOf(model, 1), ConvoyMarkets.wantsOf(model, 2),
        ConvoySystem:roomOf(convoy), convoy.purse)))
    local aboard = 0
    for _, ship in ipairs(convoy.ships) do
        aboard = aboard + #ship.cargo
        self:check(ConvoyShips.roomOf(ship) >= 0, "a ship carries no more than its hold takes")
    end
    self:check(aboard > 0 and convoy.purse < purse and convoy.value > 0, "it loads ore for its credits (worth %d)",
        math.floor(convoy.value))
    self:check(stockOf(model, ORE) < ore, "out of the system's stock")

    ConvoySystem:depart(convoy, 100, 0)
    ConvoySystem:step(convoy, 99)
    self:check(convoy.stage == "transit", "it is on its way until its time")
    ConvoySystem:step(convoy, 100)
    self:check(convoy.stage == "trading" and convoy.system == 2, "then trades in the other system")
    local before = convoy.purse
    ConvoySystem:step(convoy, 100 + ConvoyConfig.tradeS)
    self:check(convoy.back and convoy.stage == "transit" and convoy.to == 1, "and turns home")
    local carries = 0
    for _, ship in ipairs(convoy.ships) do
        for _, c in ipairs(ship.cargo) do
            carries = carries + 1
            local item = SaveTypes.itemId(c.item)
            self:check(item ~= nil and Items:getDefinition(item) ~= nil and c.count > 0, "its cargo is real goods")
        end
    end
    self:check(carries > 0, "with a cargo for home")
    self:check(convoy.purse ~= before, "paid for")
    local ended
    local unsubscribe = WorldEvents:subscribe("ConvoyEnded", function(e) ended = e end)
    WorldEvents.checking = true
    ConvoySystem:step(convoy, convoy.at)
    ConvoySystem:step(convoy, convoy.at)
    WorldEvents.checking = false
    unsubscribe()
    self:check(ConvoySystem:count() == 0, "at home it ends")
    self:check(ended and ended.outcome == "home" and ended.traded and ended.home == 1 and ended.away == 2
        and ended.lost == 0 and #ended.cargo > 0 and Items:getDefinition(ended.cargo[1].item) ~= nil,
        "which it tells, with what it brought")

    local after = model.systems[1].credits + model.systems[2].credits
    self:check(math.abs(after - credits) < 1e-3, "no credits are made or lost (%d of %d)", math.floor(after), credits)
    self:check(math.abs(stockOf(model, ORE) - ore) < 1e-3, "nor ore (%.3f of %.3f)", stockOf(model, ORE), ore)
    self:check(math.abs(stockOf(model, GOODS_GOOD) - goods) < 1e-3, "nor goods (%.3f of %.3f)",
        stockOf(model, GOODS_GOOD), goods)
    LiveHistory.model = ofHistory
end

---Only the convoys of the system the player is in count towards the most under way there.
function ConvoyTest:checkCount()
    local game = ConvoySystem.game
    ConvoySystem.game = { galaxySystem = 3 }
    ConvoySystem:clear()
    for _, ends in ipairs({ { 1, 2 }, { 2, 1 }, { 3, 1 }, { 2, 3 } }) do
        ConvoySystem:add({ faction = 1, home = ends[1], away = ends[2], system = ends[1], purse = 0, danger = 0,
            stage = "transit", since = 0, at = 100, ships = {} })
    end
    self:check(ConvoySystem:count() == 4 and ConvoySystem:countHere() == 2,
        "two of four convoys are this system's (%d)", ConvoySystem:countHere())
    ConvoySystem.game = game
    ConvoySystem:clear()
end

---A convoy whose gate goes while its ships cross: those through go on with their cargo and its purse, the
---last is let go; with none through, it ends.
function ConvoyTest:checkCrossing()
    local ofFaction, game = ConvoySystem.entryOf, ConvoySystem.game
    local leader = Entity.Create("Leader", Economy.PlayerBankAccount(5000))
    ConvoySystem.entryOf, ConvoySystem.game = function() return { leader = leader } end, {}
    for _, crossed in ipairs({ true, false }) do
        ConvoySystem:clear()
        local convoy = ConvoySystem:add({ faction = 1, home = 1, away = 2, system = 1, to = 2, purse = 3000, danger = 0,
            stage = "crossing", since = 0,
            ships = crossed and { { kind = "Hauler", role = "cargo", cargo = { { item = "x", count = 2 } } } } or {} })
        local last = Entity.Create("Hauler", Convoys.Member(convoy.key, "cargo", 1))
        ConvoySystem:step(convoy, 10)
        self:check(not last:get(Convoys.Member), "the ship before the lost gate is let go")
        if crossed then
            self:check(ConvoySystem:count() == 1 and convoy.stage == "transit" and #convoy.ships == 1
                and convoy.ships[1].cargo[1].count == 2, "the ship that crossed goes on with its cargo")
            self:check(convoy.purse == 3000 and AccountManager:balanceOf(leader) == 2000,
                "and with the purse (%d, %d left)", convoy.purse, AccountManager:balanceOf(leader))
        else
            self:check(ConvoySystem:count() == 0 and AccountManager:balanceOf(leader) == 2000,
                "with no ship through, the convoy ends and its credits stay")
        end
        Registry:destroyEntity(last)
    end
    Registry:destroyEntity(leader)
    ConvoySystem.entryOf, ConvoySystem.game = ofFaction, game
    ConvoySystem:clear()
end

function ConvoyTest:checkSave()
    SaveGame.loadSchemas()
    local section = SaveGame.sections["convoys"]
    if not self:check(section ~= nil, "the convoys are a section of a save") then return end
    ConvoySystem:clear()
    ConvoySystem:add({ faction = 3, home = 5, away = 6, system = 5, to = 6, purse = 1234, danger = 0.5,
        stage = "transit", since = 10, at = 190,
        ships = { { kind = "Hauler", role = "cargo", cargo = { { item = "x", count = 2 } } } } })
    ConvoySystem.nextAt = 500
    local data = section.save()
    ConvoySystem:clear()
    self:check(ConvoySystem:count() == 0, "a cleared system has none")
    section.load(data)
    local convoy = ConvoySystem:all()[1]
    self:check(convoy ~= nil and convoy.purse == 1234 and convoy.at == 190 and #convoy.ships == 1
        and convoy.ships[1].cargo[1].count == 2, "a loaded one is as it was saved")
    self:check(ConvoySystem.nextAt == 500 and ConvoySystem.made == 1, "and the next sets off when it would have")
    ConvoySystem:clear()
end

---Two systems of a faction each, with a leader of these traits in the first, where ore is cheap.
---@param order number How orderly both are
---@param traits string[]
local function twoLeaders(order, traits)
    local model = twoSystems()
    model.factions = { { id = 1, alive = true, ruler = 1 }, { id = 2, alive = true } }
    model.figures, model.cache = { { traits = traits } }, {}
    model.war = false
    function model:atWar() return self.war end
    for i, system in ipairs(model.systems) do
        system.owner, system.name, system.order, system.piracy = i, "System " .. i, order, 1 - order
    end
    return model
end

function ConvoyTest:checkLeaders()
    local cfg = StrategyConfig.convoys
    local model = twoLeaders(1, {})
    local wishes = ConvoyChoice.wishes(model, 1, { 2 }, { 1 }, cfg)
    self:check(#wishes == 2, "both leaders want a convoy between their systems (%d)", #wishes)
    local wish = ConvoyChoice.weigh(model, model.factions[1], 1, 2, cfg)
    self:check(wish ~= nil and wish.good == ORE and not wish.home, "for the ore that is dear there")
    if not wish then return end
    self:check(#ConvoyChoice.reason(model, wish) > 0, "and say why (%s)", ConvoyChoice.reason(model, wish))

    model.factions[1].needs = { 0, 0, 0, 0, 1, 0 }
    local needy = ConvoyChoice.weigh(model, model.factions[1], 1, 2, cfg)
    self:check(needy ~= nil and needy.urge > wish.urge, "more so when short of what the other has")
    model.war = true
    self:check(ConvoyChoice.weigh(model, model.factions[1], 1, 2, cfg) == nil, "none to an enemy")

    -- The same prices at both ends.
    local even = twoLeaders(1, {})
    for i = 1, 2 * GOODS do even.market.price[i] = CivMarket.Goods[(i - 1) % GOODS + 1].base end
    self:check(#ConvoyChoice.wishes(even, 1, { 2 }, { 1 }, cfg) == 0, "none where there is nothing to earn")

    -- A small gain on a lawless way: worth it to a bold leader, not to a careful one.
    local function sends(traits, order)
        local small = twoLeaders(order, traits)
        for i = 1, 2 * GOODS do small.market.price[i] = CivMarket.Goods[(i - 1) % GOODS + 1].base end
        small.market.price[GOODS + ORE] = CivMarket.Goods[ORE].base * 5 ^ (cfg.least * 1.05)
        return ConvoyChoice.weigh(small, small.factions[1], 1, 2, cfg) ~= nil
    end
    self:check(sends({ "aggressive" }, 0) and not sends({ "cautious" }, 0), "danger is for the bold")
    self:check(sends({ "aggressive" }, 1) and sends({ "cautious" }, 1), "on a safe way both send one")
end

function ConvoyTest:checkChiefs()
    local choose, value = ConvoyRaiders.choose, ConvoyConfig.raidValue
    self:check(choose(0, 3, 1, value) == 3, "a band goes for a convoy with few guards")
    self:check(choose(0, 1, 0, value * 10) == 0, "not alone")
    self:check(choose(0, 3, 6, value * 100) == 0, "not against too many, whatever it carries")
    self:check(choose(0, 3, 1, value / 4) == 0, "not for a poor one")
    self:check(choose(0.6, 3, 1, value / 2.2) > 0 and choose(-0.6, 3, 1, value / 2.2) == 0,
        "a bold chief makes do with less than a careful one")
    self:check(choose(0, 50, 1, value * 10) <= ConvoyConfig.raidersMost, "no more than it takes")
end

---The job a captain makes of a planned escort whose contract runs for `duration`.
local function escortJob(duration)
    local R, values = JobPlanner.Layout.Result, {}
    for _, at in pairs(R) do values[at + 1] = 0 end
    values[R.Kind + 1], values[R.Item + 1], values[R.Source + 1] = JobPlanner.Kind.Sweep, 2, 1
    values[R.Duration + 1] = duration
    return EconomyAgentSystem:jobOf(values, 1)
end

function ConvoyTest:checkEscortJob()
    local job = escortJob(ConvoyConfig.hireS)
    self:check(job.kind == "escort" and job.duration == ConvoyConfig.hireS,
        "an escort of a convoy lasts its contract (%s)", tostring(job.duration))
    self:check(escortJob(120).duration == EconomyAgentSystem.escortMaxS, "and any other as long as it did")
end

return ConvoyTest
