--[[----------------------------------------------------------------------------
  station-equity: NPC station equity & dividend progression loop.

  Uses live `Modules.Economy.Managers.StationEquity` and `Modules.NPC.Polities`
  to purchase shares in NPC stations, collect periodic dividends, and report
  capital deployed, dividend yield, and cr/h.
----------------------------------------------------------------------------]]

local StationEquity = require("Modules.Economy.Managers.StationEquity")
local Polities = require("Modules.NPC.Polities")
local Factions = require("Modules.NPC.Factions")

local StationEquityScenario = {
    id = "station-equity",
    flag = "--equity",
    argField = "equity",
    help = "buy NPC station equity shares (StationEquity) and track dividend yields",
    multiSeedColumn = "equity",
}

---@class (exact) StationEquityDock
---@field key string
---@field label string
---@field entity HeadlessEntity
---@field faction string

---@class (exact) StationEquityActor : EconomySimActor
---@field name string
---@field game Meridian
---@field docks StationEquityDock[]
---@field createdPolity boolean
---@field targetKey string
---@field targetLabel string
---@field bought boolean
---@field shares number
---@field paid number
---@field dividends number
---@field credits number
---@field startCredits number

--- Build a headless game facade with numeric station keys ("1:1", "1:2", ...)
--- as required by `StationEquity:value` and `StationEquity:canBuy`.
---@param ctx EconomySimContext
---@return Meridian, StationEquityDock[]
local function buildEquityGame(ctx)
    ---@type StationEquityDock[]
    local docks = {}
    for idx, station in ipairs(ctx.homeStations) do
        docks[#docks + 1] = {
            key = string.format("1:%d", idx),
            label = station.name,
            entity = station,
            faction = "sim_polity",
        }
    end
    local rawGame = {
        currentSystemId = 1,
        npcs = { places = { docks = docks } },
    }
    return rawGame --[[@as Meridian]], docks
end

---@return boolean
local function ensureHeadlessPolity()
    if not Polities:ownerOf(1) then
        local rawPolity = {
            id = "sim_polity",
            name = "Sim Concord",
            short = "Sim",
            color = { 0.5, 0.5, 0.5 },
            kind = Factions.Security,
            capital = 999, -- non-capital so up to 100 shares can be tested
            isPlayer = false,
            systems = { [1] = true },
        }
        local polity = rawPolity --[[@as Polity]]
        Polities.list = Polities.list or {}
        Polities.list[#Polities.list + 1] = polity
        Polities.byId = Polities.byId or {}
        Polities.byId[polity.id] = polity
        Polities.hold = Polities.hold or {}
        Polities.hold[1] = { owner = polity.id, shares = { [polity.id] = 1.0 } }
        Polities.taken = Polities.taken or {}
        Polities.rounds = Polities.rounds or 0
        return true
    end
    return false
end

---@param ctx EconomySimContext
---@return StationEquityActor
function StationEquityScenario.create(ctx)
    StationEquity:reset()
    local createdPolity = ensureHeadlessPolity()
    local game, docks = buildEquityGame(ctx)

    local targetKey = docks[1] and docks[1].key or "1:1"
    local estCost = StationEquity:cost(game, targetKey, 25) or 0
    local startBudget = math.max(Config.game.economy.startingCredits, 500000, math.ceil(estCost * 1.25))
    ---@type StationEquityActor
    local actor = {
        name = "Station Equity",
        game = game,
        docks = docks,
        createdPolity = createdPolity,
        targetKey = targetKey,
        targetLabel = docks[1] and docks[1].label or "Station 1",
        bought = false,
        shares = 0,
        paid = 0,
        dividends = 0,
        credits = startBudget,
        startCredits = startBudget,
    }
    return actor
end

---@param actor StationEquityActor
---@param dt number
---@param ctx EconomySimContext
function StationEquityScenario.update(actor, dt, ctx)
    if not actor.bought and actor.docks[1] then
        local ok = StationEquity:buy(actor.game, actor.targetKey, actor.targetLabel, 25)
        if ok then
            actor.bought = true
            ---@type { shares: number, paid: number, earned: number }|nil
            local stake = StationEquity.stakes[actor.targetKey]
            actor.shares = stake and stake.shares or 0
            actor.paid = stake and stake.paid or 0
        end
    end

    local before = ctx.PlayerWallet:get()
    StationEquity:update(actor.game, dt)
    local delta = ctx.PlayerWallet:get() - before
    if delta > 0 then
        actor.dividends = actor.dividends + delta
    end
end

---@param actor StationEquityActor
---@param ctx EconomySimContext
---@param out fun(fmt: string, ...)
function StationEquityScenario.report(actor, ctx, out)
    ---@type { shares: number, paid: number, earned: number }|nil
    local stake = StationEquity.stakes[actor.targetKey]
    local shares = stake and stake.shares or actor.shares
    local paid = stake and stake.paid or actor.paid
    local earned = stake and stake.earned or actor.dividends
    local yieldPct = paid > 0 and (earned / paid * 100 / ctx.args.hours) or 0
    out("Station Equity (%s): %.0f shares, paid %d cr, dividends %d cr (%.0f credits/hour, %.2f%%/h ROI)",
        actor.targetLabel, shares, paid, earned, earned / ctx.args.hours, yieldPct)
end

---@param text string
---@return number
function StationEquityScenario.parseMultiSeed(text)
    return tonumber(text:match("Station Equity.-%((%-?%d+) credits/hour")) or 0
end

---@param ctx EconomySimContext
---@param check fun(cond: boolean, msg: string)
function StationEquityScenario.selftest(ctx, check)
    local actor = StationEquityScenario.create(ctx)
    ctx.withWallet(actor, function()
        StationEquityScenario.update(actor, Config.game.equity.dividendEvery + 1, ctx)
    end)
    local stake = StationEquity.stakes[actor.targetKey]
    check(stake ~= nil and stake.shares > 0 and stake.paid > 0,
        string.format("station-equity: bought %.0f shares for %d cr", stake and stake.shares or 0, stake and stake.paid or 0))
    check(actor.dividends > 0,
        string.format("station-equity: collected %d cr in dividends", actor.dividends))
    -- Glut invariance: dumping excess stock above target must not raise station worth or hourly dividends
    local dock = actor.docks[1]
    if dock then
        local Economy = require("Modules.Economy.Components")
        local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
        local stock = dock.entity:get(Economy.Stock) --[[@as StockComponent|nil]]
        local listing = StationTradeSystem:listing(dock.entity)
        local row = listing and listing[1]
        if stock and row then
            local target = StationTradeSystem:targetStock(dock.entity, row.item.id) or 10
            ---@type integer
            local have = stock:count(row.item.id)
            if have < target then
                stock:add(row.item.id, math.ceil(target - have))
            end
            local valBefore = StationEquity:value(actor.game, actor.targetKey) or 0
            local divBefore = StationEquity:hourlyDividend(actor.game, actor.targetKey)
            stock:add(row.item.id, math.max(1000, math.ceil(target * 20)))
            local valAfter = StationEquity:value(actor.game, actor.targetKey) or 0
            local divAfter = StationEquity:hourlyDividend(actor.game, actor.targetKey)
            check(valAfter <= valBefore,
                string.format("station-equity: glut does not raise valuation (%.0f <= %.0f)", valAfter, valBefore))
            check(divAfter <= divBefore,
                string.format("station-equity: glut does not raise hourly dividends (%.1f <= %.1f)", divAfter, divBefore))
        end
    end
    StationEquity:reset()
end

return StationEquityScenario
