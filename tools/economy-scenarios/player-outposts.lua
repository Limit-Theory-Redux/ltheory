--[[----------------------------------------------------------------------------
  player-outposts: Player outpost deployment & fee-free manufacturing loop.

  Uses live `Modules.Economy.Managers.PlayerStations` and `PlayerFactories` to
  deploy a Refinery Outpost, run its fee-free lines using inputs bought from
  local stations, sell outputs into the best bids, and track kit payback.
----------------------------------------------------------------------------]]

local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
local Logistics = require("Modules.Economy.Managers.Logistics")

local PlayerOutposts = {
    id = "player-outposts",
    flag = "--outpost",
    argField = "outpost",
    help = "deploy a player outpost (PlayerStations) and run fee-free production lines",
    multiSeedColumn = "outpost",
}

---@class (exact) PlayerOutpostsActor : EconomySimActor
---@field name string
---@field kind string
---@field record PlayerStation|nil
---@field entity HeadlessEntity
---@field key string
---@field kitCost number
---@field recipe ProductionDefinition|nil
---@field retryAt number
---@field elapsed number
---@field spent number
---@field earned number
---@field dockingBonus number
---@field upkeep number
---@field runs integer
---@field credits number
---@field startCredits number

---@param key string
---@param ctx EconomySimContext
---@return ProductionDefinition|nil
local function pickBestRecipe(key, ctx)
    local recipes = PlayerStations:recipes(key)
    ---@type ProductionDefinition|nil
    local best = nil
    ---@type number|nil
    local bestRate = nil
    ---@type ProductionDefinition|nil
    local fallback = nil
    ---@type number|nil
    local fallbackRate = nil
    local numSystems = ctx.systems and #ctx.systems or 1
    local canBroker = Logistics:at(key).inputBrokerage and Logistics.canUsePublicNetwork(key)
    for _, recipe in ipairs(recipes) do
        ---@type number
        local cost = 0
        ---@type number
        local worth = 0
        local ok = true
        local stocked = true
        for _, entry in ipairs(recipe.inputs) do
            local seller, ask = ctx.bestQuote(entry.item.id, "ask")
            local bq = canBroker and Logistics:brokerageQuote(key, entry.item.id, 1, numSystems) or nil
            local hasBrokerage = bq ~= nil and bq.maxUnits > 0
            local unitPrice = ask
            if seller and ask then
                if hasBrokerage and bq and bq.price < ask then
                    unitPrice = bq.price
                else
                    local q = ctx.MarketSystem:quote(seller, entry.item.id)
                    if (q and q.askUnits or 0) < entry.count then
                        stocked = false
                    end
                end
            elseif hasBrokerage and bq then
                unitPrice = bq.price
                stocked = false
            end
            if not unitPrice then ok = false break end
            cost = cost + unitPrice * entry.count
        end
        if ok then
            for _, entry in ipairs(recipe.outputs) do
                local _, bid = ctx.bestQuote(entry.item.id, "bid")
                local wq = ctx.MarketSystem:wholesaleQuote(key, entry.item.id, 1, bid, numSystems)
                worth = worth + math.max(bid or 0, wq and wq.price or 0) * entry.count
            end
            ---@type number
            local rate = (worth - cost) / math.max(1, recipe.duration)
            if stocked and (not bestRate or rate > bestRate) then
                best, bestRate = recipe, rate
            end
            if not fallbackRate or rate > fallbackRate then
                fallback, fallbackRate = recipe, rate
            end
        end
    end
    return best or fallback
end

---@param ctx EconomySimContext
---@return PlayerOutpostsActor
function PlayerOutposts.create(ctx)
    PlayerStations:reset()
    local kind = "refinery"
    local kit = PlayerStations.kitOf(kind)
    local kitCost = kit and (kit.startEquilibriumPrice or Config.game.trade.defaultPrice) or 100000
    local anchor = { id = "o:1:1", kind = "orbit", position = { x = 100, y = 0, z = 0 } }
    local record = PlayerStations:deploy(kind, 1, anchor, "S1")
    local key = record and PlayerStations.keyOf(record.id) or "p:1"
    Logistics:setInputBrokerage(key, true)

    -- Create a headless entity backing the outpost so PlayerFactories:update
    -- can read its workforce (outposts are self-crewed).
    local outpostEntity = ctx.makeEntity(record and record.name or "Player Outpost")
    outpostEntity:add(ctx.SeedStub(99991))
    outpostEntity:add(ctx.StockComponent())
    outpostEntity:add(ctx.WorkforceComponent(Config.game.production.workersPerLine * math.max(1, PlayerStations:lines(key))))
    outpostEntity:add(ctx.OrderBookComponent())
    outpostEntity.marketKey = key

    ---@type PlayerOutpostsActor
    local actor = {
        name = "Player Outpost",
        kind = kind,
        record = record,
        entity = outpostEntity,
        key = key,
        kitCost = kitCost,
        recipe = nil,
        retryAt = 0,
        elapsed = 0,
        spent = 0,
        earned = 0,
        dockingBonus = 0,
        upkeep = 0,
        runs = 0,
        credits = Config.game.economy.startingCredits + kitCost,
        startCredits = Config.game.economy.startingCredits + kitCost,
    }
    return actor
end

---@param actor PlayerOutpostsActor
---@param ctx EconomySimContext
local function startOutpostLine(actor, ctx)
    local best = pickBestRecipe(actor.key, ctx)
    if not best then return end
    if not PlayerBlueprints:owns(best.id) then
        PlayerBlueprints.owned[best.id] = { runs = 0 }
    end
    local ok = PlayerFactories:lease(actor.key, best.id)
    if ok then
        actor.recipe = best
    end
end

---@param actor PlayerOutpostsActor
---@param dt number
---@param ctx EconomySimContext
function PlayerOutposts.update(actor, dt, ctx)
    actor.elapsed = actor.elapsed + dt
    if not actor.recipe and actor.elapsed >= actor.retryAt then
        startOutpostLine(actor, ctx)
        actor.retryAt = actor.elapsed + 1800
    end
    if actor.recipe then
        local hangar = PlayerFactories:hangar(actor.key)
        ctx.useStore(hangar)
        local numSystems = ctx.systems and #ctx.systems or 1

        local beforeDeliver = ctx.PlayerWallet:get()
        ---@type { text: string, good?: boolean, alert?: string, kind?: string }[]
        local deliveryEvents = {}
        Logistics:deliver(actor.key, dt, deliveryEvents)
        local settled = ctx.PlayerWallet:get() - beforeDeliver
        if settled > 0 then
            actor.earned = actor.earned + settled
        end

        ---@type table<integer, integer>
        local inputReserve = {}
        for _, entry in ipairs(actor.recipe.inputs) do
            local reserve = entry.count * 2
            inputReserve[entry.item.id] = (inputReserve[entry.item.id] or 0) + reserve
        end
        local profitable = Logistics:evaluateRecipe(actor.key, actor.recipe, {
            systemId = 1,
            galaxySystems = numSystems,
            inputQuote = function(itemId)
                local _, ask = ctx.bestQuote(itemId, "ask")
                return ask
            end,
            outputBid = function(itemId)
                local _, bid = ctx.bestQuote(itemId, "bid")
                return bid
            end,
        })
        if profitable then
            local before = ctx.PlayerWallet:get()
            local canBroker = Logistics:at(actor.key).inputBrokerage and Logistics.canUsePublicNetwork(actor.key)
            for _, entry in ipairs(actor.recipe.inputs) do
                local reserve = entry.count * 2
                local have = hangar:count(entry.item.id) + Logistics:inboundUnits(actor.key, entry.item.id)
                local short = reserve - have
                if short > 0 then
                    local seller, localAsk = ctx.bestQuote(entry.item.id, "ask")
                    local bq = canBroker and Logistics:brokerageQuote(actor.key, entry.item.id, 1, numSystems) or nil
                    local useLocalFirst = seller ~= nil and localAsk ~= nil
                        and (not bq or bq.maxUnits <= 0 or localAsk <= bq.price)
                    if useLocalFirst and seller then
                        ctx.MarketSystem:buyAtMarket(seller, seller.marketKey, entry.item.id, short)
                    end
                    local rem = reserve - hangar:count(entry.item.id)
                        - Logistics:inboundUnits(actor.key, entry.item.id)
                    if rem > 0 and canBroker then
                        Logistics:orderBrokerageInput(actor.key, entry.item.id, rem, 1, numSystems, nil)
                    end
                    if not useLocalFirst and seller then
                        rem = reserve - hangar:count(entry.item.id)
                            - Logistics:inboundUnits(actor.key, entry.item.id)
                        if rem > 0 then
                            ctx.MarketSystem:buyAtMarket(seller, seller.marketKey, entry.item.id, rem)
                        end
                    end
                end
            end
            actor.spent = actor.spent + (before - ctx.PlayerWallet:get())
        end

        ---@type table<integer, integer>
        local madeBefore = {}
        for _, entry in ipairs(actor.recipe.outputs) do
            madeBefore[entry.item.id] = hangar:count(entry.item.id)
        end
        PlayerFactories:update(nil, actor.key, dt)
        for _, entry in ipairs(actor.recipe.outputs) do
            if hangar:count(entry.item.id) > (madeBefore[entry.item.id] or 0) then
                actor.runs = actor.runs + 1
                break
            end
        end

        local before = ctx.PlayerWallet:get()
        for _, entry in ipairs(actor.recipe.outputs) do
            local reserve = inputReserve[entry.item.id] or 0
            local sellable = hangar:count(entry.item.id) - reserve
            if sellable > 0 then
                local buyer, localBid = ctx.bestQuote(entry.item.id, "bid")
                local wq = ctx.MarketSystem:wholesaleQuote(actor.key, entry.item.id, 1, localBid, numSystems)
                if buyer and localBid and (not wq or localBid >= wq.price) then
                    ctx.MarketSystem:submit(buyer, buyer.marketKey, "sell", entry.item.id, sellable,
                        math.floor(localBid), "player", false)
                end
                local left = hangar:count(entry.item.id) - reserve
                if left > 0 and wq then
                    ctx.MarketSystem:wholesaleExport(actor.key, entry.item.id, left, 1,
                        { localBid = localBid, galaxySystems = numSystems })
                elseif left > 0 then
                    ctx.MarketSystem:sellAtMarket(buyer or ctx.homeStations[1],
                        (buyer or ctx.homeStations[1]).marketKey, entry.item.id, left)
                end
            end
        end
        local rev = ctx.PlayerWallet:get() - before
        actor.earned = actor.earned + rev
        PlayerStations:recordIncome(actor.key, "sales", rev)
        ctx.useStore(nil)
    end

    local bonus, upkeep = PlayerStations:updateEconomy(dt)
    actor.dockingBonus = actor.dockingBonus + bonus
    actor.upkeep = actor.upkeep + upkeep
end

---@param actor PlayerOutpostsActor
---@param ctx EconomySimContext
---@param out fun(fmt: string, ...)
function PlayerOutposts.report(actor, ctx, out)
    local profit = actor.credits - actor.startCredits
    local crPerHour = profit / ctx.args.hours
    local payback = crPerHour > 0 and string.format("%.1fh", actor.kitCost / crPerHour) or "never"
    out("Player Outpost (%s): %s, %d runs, kit %d cr, spent %d, sold %d, docking +%d, upkeep -%d, profit %d (%.0f credits/hour, payback %s)",
        actor.record and actor.record.name or actor.kind,
        actor.recipe and actor.recipe.displayName or "none",
        actor.runs, actor.kitCost, actor.spent, actor.earned,
        actor.dockingBonus, actor.upkeep, profit, crPerHour, payback)
end

---@param text string
---@return number
function PlayerOutposts.parseMultiSeed(text)
    return tonumber(text:match("Player Outpost.-%((%-?%d+) credits/hour")) or 0
end

---@param ctx EconomySimContext
---@param check fun(cond: boolean, msg: string)
function PlayerOutposts.selftest(ctx, check)
    PlayerFactories:reset()
    PlayerBlueprints:reset()
    local actor = PlayerOutposts.create(ctx)
    check(actor.record ~= nil and PlayerStations.isOwnedKey(actor.key),
        "player-outposts: deployed outpost " .. tostring(actor.key))
    check(PlayerStations:lines(actor.key) > 0,
        string.format("player-outposts: %d production lines available", PlayerStations:lines(actor.key)))
    ctx.withWallet(actor, function()
        PlayerOutposts.update(actor, 60, ctx)
    end)
    check(actor.recipe ~= nil, "player-outposts: leased fee-free recipe " .. tostring(actor.recipe and actor.recipe.displayName))
    PlayerStations:reset()
    PlayerFactories:reset()
end

return PlayerOutposts
