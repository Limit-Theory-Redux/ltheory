local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local SaveTypes = require("Core.Save.SaveTypes")
local Economy = require("Modules.Economy.Components")
local Recipes = require("Shared.Definitions.RecipeDefs")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")
local SaveContent = require("Core.Save.SaveContent")
local SaveMigrations = require("Core.Save.SaveMigrations")

-- What the Economy module saves: its components, and the economy's clock and books. Times in the
-- components are on the economy's clock (`MarketplaceSystem.time`), which is saved with them.
-- Rules: doc/script/savegame.md

SaveSchema.component(Economy.Item, {
    version = 1,
    fields = { id = "item" },
})

-- `lockedQuantity` is keyed by the locking owner's entity handle.
SaveSchema.component(Economy.Quantity, {
    version = 1,
    save = function(cmp, ctx)
        local locked = nil
        for owner, amount in pairs(cmp.lockedQuantity or {}) do
            local ref = ctx:refOf(owner.id)
            if ref ~= nil then
                locked = locked or {}
                locked[ref] = amount
            end
        end
        return { quantity = cmp.quantity, locked = locked }
    end,
    load = function(cmp, rec, ctx)
        cmp.quantity = rec.quantity or 0
        cmp.lockedQuantity = nil
        for ref, amount in pairs(rec.locked or {}) do
            local owner = ctx:entityOf(ref)
            if owner then cmp:setLockedQuantity(owner, amount) end
        end
    end,
})

SaveSchema.component(Economy.Price, { version = 1, fields = { price = "number" } })
SaveSchema.component(Economy.Expiry, { version = 1, fields = { expireAt = "number" } })
SaveSchema.component(Economy.OrderStatus, { version = 1, fields = { status = "number" } })
SaveSchema.component(Economy.Ownership, { version = 1, fields = { owner = "entityId" } })
SaveSchema.component(Economy.MiningLaser, { version = 1, fields = { model = { type = "string", default = "MkI" } } })
SaveSchema.component(Economy.PlayerList, { version = 1, fields = { players = "any" } })

SaveSchema.component(Economy.Fence, {
    version = 1,
    fields = {
        buyShare = "number", sellShare = "number", stockCap = "number", interval = "number", nextRepostAt = "number",
    },
})

SaveSchema.component(Economy.MarketMaker, {
    version = 1,
    fields = {
        stockCycles = "number", resupplyS = "number", interval = "number", nextRepostAt = "number",
        freightFees = { itemMap = "number" },
    },
})

-- The stacks are item entities, saved with their own components; the inventory names them. Loaded
-- after the items (`order`), whose item ids it files them under.
SaveSchema.component(Economy.Inventory, {
    version = 1,
    required = true,
    order = 1,
    save = function(cmp, ctx)
        local stacks = {}
        for _, byId in pairs(cmp.items) do
            for id in pairs(byId) do
                local ref = ctx:refOf(id)
                if ref ~= nil then stacks[#stacks + 1] = ref end
            end
        end
        table.sort(stacks, function(a, b)
            if rawtype(a) ~= rawtype(b) then return rawtype(a) == "number" end
            return a < b
        end)
        return { capacity = cmp.capacity, stacks = stacks }
    end,
    load = function(cmp, rec, ctx)
        cmp:init(rec.capacity)
        for _, ref in ipairs(rec.stacks or {}) do
            local stack = ctx:entityOf(ref)
            if stack and stack:get(Economy.Item) then cmp:addItem(stack) end
        end
    end,
})

-- The balance and the earning rate; the transaction list is not kept.
SaveSchema.component(Economy.PlayerBankAccount, {
    version = 1,
    required = true,
    create = function() return Economy.PlayerBankAccount(0) end,
    save = function(cmp)
        local rate, at = cmp:getEarning()
        return { balance = cmp.account.balance, earningRate = rate ~= 0 and rate or nil, earningAt = at }
    end,
    load = function(cmp, rec)
        cmp.account.balance = rec.balance or 0
        if rec.earningRate then cmp:setEarning(rec.earningRate, rec.earningAt) end
    end,
})

SaveSchema.component(Economy.Marketplace, {
    version = 1,
    fields = {
        bids = { set = "id" }, asks = { set = "id" },
        marketPrices = { itemMap = "number" },
        history = { itemMap = "any" },
        shiftingEquilibrium = { itemMap = "number" },
        pullTimeouts = { itemMap = "any" },
        conditions = { itemMap = "any" },
        lastUpdated = "number", nextUpdate = "number", tax = "number",
        trader = "entity",
    },
})

-- A line (a production module) is saved by its type's key in `ProductionModuleDefs`, its size and its
-- recipe's key in `RecipeDefs`.
local recipeKeys, moduleKeys = {}, {}
for key, recipe in pairs(Recipes) do recipeKeys[recipe] = key end
for key, module in pairs(ProductionModules) do
    if rawtype(module) == "table" then moduleKeys[module] = key end
end

---The key of the module type that runs a saved recipe key, or nil.
---@param recipeKey string|nil
---@return string|nil
local function moduleKeyFor(recipeKey)
    local recipe = Recipes[SaveContent.resolve("recipe", recipeKey)]
    local module = recipe and ProductionModules.forRecipe(recipe)
    return module and moduleKeys[module]
end

SaveSchema.component(Economy.Production, {
    version = 2,
    save = function(cmp)
        local lines = {}
        for i, line in ipairs(cmp.lines) do
            lines[i] = { module = moduleKeys[line.module], size = line.size, recipe = recipeKeys[line.recipe],
                running = line.running, progress = line.progress, cycles = line.cycles, time = line.time }
        end
        return { stockCapCycles = cmp.stockCapCycles, lines = lines }
    end,
    load = function(cmp, rec, ctx)
        cmp.stockCapCycles = rec.stockCapCycles or cmp.stockCapCycles
        cmp.lines = {}
        for _, l in ipairs(rec.lines or {}) do
            local recipe = Recipes[SaveContent.resolve("recipe", l.recipe)]
            local module = ProductionModules[SaveContent.resolve("productionModule", l.module)]
            if module and recipe and not ProductionModules.runs(module, recipe) then
                -- Content moved the recipe to another type: the module becomes the type that runs it.
                module = ProductionModules.forRecipe(recipe)
            end
            if not recipe then
                ctx:missingContent("recipe", tostring(l.recipe))
            elseif not module then
                ctx:missingContent("productionModule", tostring(l.module))
            else
                local line = cmp:addModule(module, recipe, l.size)
                line.running, line.progress, line.cycles = l.running or false, l.progress or 0, l.cycles or 0
                for state, seconds in pairs(l.time or {}) do line.time[state] = seconds end
            end
        end
    end,
})

-- v1 -> v2: lines became production modules. Each saved line is a module of size 1, of the type that runs
-- its recipe, keeping its progress and times.
SaveMigrations.register(SaveSchema.of(Economy.Production).id, 1, function(rec)
    for _, l in ipairs(rec.lines or {}) do
        l.module, l.size = moduleKeyFor(l.recipe), 1
    end
    return rec
end)

SaveSchema.component(Economy.Yield, {
    version = 1,
    fields = { maxQuantity = "number", regrowPerSecond = "number", growth = "number", spots = { list = "vec3f" } },
    create = function() return Economy.Yield(0) end,
})

-- An agent's work in flight (its job, the navigation order it flies, its claims on markets and
-- rocks) is not kept: on load it looks for work again, from what it carries and where it is. What
-- it is and what it did are kept.
SaveSchema.component(Economy.EconomyAgent, {
    version = 1,
    fields = {
        kind = "string", orders = "string", trips = "number", joined = "number", earned = "number", spent = "number",
        earnedBy = "any", escortWardId = "entityId", projectId = "entityId",
        -- A direct order (`AgentCommands`) stands through a save: it flies again on load.
        command = "string", commandTargetId = "entityId", commandAt = "any", commandIssuedAt = "number",
    },
    afterLoad = function(cmp)
        cmp.state = Enums.EconomyAgentState.Idle
        cmp.activity = "idle"
        cmp.job, cmp.order, cmp.waitUntil, cmp.resume = nil, nil, nil, false
        cmp.commandApplied = false
    end,
})

-- A mining run's state, its laser effects and spot: the agent mines again once it looks for work.
SaveSchema.transient(Economy.Mining, { reason = "a run in progress, started again by the agent" })

-- The economy's clock: every time in its components is on it.
SaveGame.section {
    id = "economy.clock",
    version = 1,
    order = -100,
    save = function()
        local Marketplace = require("Modules.Economy.Systems.MarketplaceSystem")
        return { time = Marketplace.time }
    end,
    load = function(data)
        local Marketplace = require("Modules.Economy.Systems.MarketplaceSystem")
        Marketplace.time = data.time or Marketplace.time
    end,
}

-- Credits taken and spent by category, since the books were last read.
SaveGame.section {
    id = "economy.accounts",
    version = 1,
    optional = true,
    save = function(ctx)
        local Accounts = require("Modules.Economy.Managers.AccountManager")
        local idMap = SaveTypes.resolve({ idMap = "any" })
        return { ledger = idMap.save(Accounts.ledger, ctx), books = idMap.save(Accounts.books, ctx) }
    end,
    load = function(data, ctx)
        local Accounts = require("Modules.Economy.Managers.AccountManager")
        local idMap = SaveTypes.resolve({ idMap = "any" })
        -- No ledger saved: nothing took it, so it stays unkept.
        Accounts.ledger = data.ledger and (idMap.load(data.ledger, ctx, Accounts.ledger) or {}) or nil
        Accounts.books = idMap.load(data.books or {}, ctx, Accounts.books) or {}
    end,
}

-- Each market's prices over time (`PriceHistorySystem`): each tier's sample times and schedule, and
-- each market's prices by item, slot for slot. Markets that weren't saved are left out.
SaveGame.section {
    id = "economy.priceHistory",
    version = 1,
    optional = true,
    save = function(ctx)
        local PriceHistory = require("Modules.Economy.Systems.PriceHistorySystem")
        local tiers = {}
        for _, tier in ipairs(PriceHistory.tiers) do
            local markets = {}
            for marketId, items in pairs(tier.series) do
                local ref = ctx:refOf(marketId)
                if ref then
                    local list = {}
                    for itemId, values in pairs(items) do
                        local slots = {}
                        for slot = 1, math.min(tier.count, tier.keep) do slots[slot] = values[slot] or 0 end
                        list[#list + 1] = { item = itemId, values = slots }
                    end
                    table.sort(list, function(a, b) return a.item < b.item end)
                    markets[#markets + 1] = { market = ref, items = list }
                end
            end
            table.sort(markets, function(a, b) return tostring(a.market) < tostring(b.market) end)
            tiers[#tiers + 1] = { step = tier.step, keep = tier.keep, count = tier.count, nextAt = tier.nextAt,
                times = tier.times, markets = markets }
        end
        return { tiers = tiers }
    end,
    load = function(data, ctx)
        local PriceHistory = require("Modules.Economy.Systems.PriceHistorySystem")
        local Marketplace = require("Modules.Economy.Systems.MarketplaceSystem")
        PriceHistory:clear()
        PriceHistory.lastNow = Marketplace:now()
        for i, saved in ipairs(data.tiers or {}) do
            local tier = PriceHistory.tiers[i]
            -- A tier whose shape changed since starts over.
            if tier and saved.step == tier.step and saved.keep == tier.keep then
                tier.count, tier.nextAt, tier.times = saved.count, saved.nextAt, saved.times
                for _, market in ipairs(saved.markets) do
                    local marketId = ctx:idOf(market.market)
                    if marketId then
                        local items = {}
                        for _, item in ipairs(market.items) do items[item.item] = item.values end
                        tier.series[marketId] = items
                    end
                end
            end
        end
    end,
}

SaveGame.rng("economy.marketplace", function() return require("Modules.Economy.Systems.MarketplaceSystem").rng end)
SaveGame.rng("economy.agents", function() return require("Modules.Economy.Systems.EconomyAgentSystem").rng end)

return true
