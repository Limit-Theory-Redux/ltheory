local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local SaveTypes = require("Core.Save.SaveTypes")
local Economy = require("Modules.Economy.Components")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")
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
SaveSchema.component(Economy.MiningLaser, {
    version = 1,
    fields = { model = { type = "string", default = "MkI" }, count = { type = "number", default = 1 } },
    -- A ship saved without its modules is built with its loadout's laser: the model it had goes into its slot.
    afterLoad = function(cmp, entity, ctx)
        if require("Modules.Fitting.SavedFit").isRestored(entity, ctx) then return end
        require("Modules.Fitting.ShipFit").swapLasers(entity, cmp:getModel())
    end,
})

-- The old mining lasers the player found. Read before the ships that carry them.
SaveGame.section {
    id = "lasers",
    version = 1,
    order = -10,
    optional = true,
    save = function() return LaserDesigns.data() end,
    load = function(data, ctx) LaserDesigns.load(data, ctx) end,
}

-- An on-board refinery's batch keeps its end time on the economy's clock, so it resumes with the same time
-- left. Its feeding is the mining run's, started again by the agent.
SaveSchema.component(Economy.OnboardRefinery, {
    version = 1,
    save = function(cmp)
        local b = cmp.batch
        return { lines = cmp.lines, batch = b and { ore = SaveTypes.itemKey(b.ore), oreCount = b.oreCount,
            output = SaveTypes.itemKey(b.output), outCount = b.outCount, doneAt = b.doneAt } }
    end,
    load = function(cmp, rec, ctx)
        cmp.lines = rec.lines or cmp.lines
        local b = rec.batch
        local ore, output = b and SaveTypes.itemId(b.ore, ctx), b and SaveTypes.itemId(b.output, ctx)
        cmp.batch = ore and output and { ore = ore, oreCount = b.oreCount, output = output, outCount = b.outCount,
            doneAt = b.doneAt } or nil
        cmp.feeding, cmp.feedRoom = nil, 0
    end,
})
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

SaveSchema.component(Economy.Shortage, { version = 1, fields = { watch = { itemMap = "any" } } })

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
        return { capacity = cmp.capacity, accepts = cmp:getAccepts(), stacks = stacks }
    end,
    load = function(cmp, rec, ctx)
        cmp:init(rec.capacity)
        cmp:setAccepts(rec.accepts)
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
    version = 5,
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

-- v2 -> v3: the ship parts and hulls take the hub intermediates (circuitry, structural alloy), made at the
-- fabricators. A saved fabricator (it runs glassiron or transparent aluminum works) gains the modules that
-- make them, at the size of its largest fabricator module, so a saved system that builds ships still can.
local FABRICATOR_RECIPES = { GlassironWorks = true, TransparentAluminumWorks = true }
local HUB_MODULES = {
    { module = "ElectronicsWorks", recipe = "CircuitryWorks" }, { module = "Foundry", recipe = "AlloyFoundry" },
}
SaveMigrations.register(SaveSchema.of(Economy.Production).id, 2, function(rec)
    local size, has = 0, {}
    for _, l in ipairs(rec.lines or {}) do
        if FABRICATOR_RECIPES[l.recipe] then size = math.max(size, l.size or 1) end
        has[l.recipe or ""] = true
    end
    if size > 0 then
        rec.lines = rec.lines or {}
        for _, hub in ipairs(HUB_MODULES) do
            if not has[hub.recipe] then
                rec.lines[#rec.lines + 1] = { module = hub.module, size = size, recipe = hub.recipe, running = false,
                    progress = 0, cycles = 0, time = {} }
            end
        end
    end
    return rec
end)

-- Ships are built from a hull of their kind's class (`HullClasses`), each made by its own drydock. A saved shipyard
-- (it runs the solo hull drydock) gains the drydocks it has not got at its solo drydock's size, so a saved system can
-- build what a new one can. v3 -> v4: a frigate's, a big ship's and a capital ship's; v4 -> v5: a corvette's and a
-- cruiser's.
local CLASS_DRYDOCKS = {
    [3] = { "MediumHullDrydock", "LargeHullDrydock", "VeryLargeHullDrydock" },
    [4] = { "CompactHullDrydock", "HeavyHullDrydock" },
}
for version, drydocks in pairs(CLASS_DRYDOCKS) do
    SaveMigrations.register(SaveSchema.of(Economy.Production).id, version, function(rec)
        local size, has = 0, {}
        for _, l in ipairs(rec.lines or {}) do
            if l.recipe == "SoloHullDrydock" then size = math.max(size, l.size or 1) end
            has[l.recipe or ""] = true
        end
        if size > 0 then
            for _, recipe in ipairs(drydocks) do
                if not has[recipe] then
                    rec.lines[#rec.lines + 1] = { module = "Drydock", size = size, recipe = recipe, running = false,
                        progress = 0, cycles = 0, time = {} }
                end
            end
        end
        return rec
    end)
end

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
        earnedBy = "any", payouts = "any", escortWardId = "entityId", projectId = "entityId",
        -- A save from before the payouts were kept: its next job's payout starts from what it has. The
        -- default reads `earned`, which is loaded first because fields load in sorted order (`SaveSchema`).
        earnedAtTrip = { type = "number", default = function(cmp) return cmp.earned end },
        -- A raider's way home, and its rest there. A raid is kept with its `CombatAgent`.
        homeward = "boolean", restUntil = "number",
        -- A direct order (`AgentCommands`) stands through a save: it flies again on load.
        command = "string", commandTargetId = "entityId", commandAt = "any", commandIssuedAt = "number",
        commandSystem = "number", commandHoldsFire = "boolean", commandWing = "number", moored = "boolean",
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

-- What the player and the factions know of the rocks with ore (`RockKnowledge`): the player's by star
-- system, the live system's factions' by faction; each rock by its key, its ore by the item's.
local function saveRocks(records)
    local out = {}
    for key, r in pairs(records) do
        out[key] = { level = r.level, item = SaveTypes.itemKey(r.itemId), bars = r.bars, radiusM = r.radiusM,
            units = r.units, veins = r.veins, at = r.at }
    end
    return out
end

local function loadRocks(saved, ctx)
    local records = {}
    for key, r in pairs(type(saved) == "table" and saved or {}) do
        local itemId = SaveTypes.itemId(r.item, ctx)
        if itemId and type(r.level) == "number" then
            records[key] = { level = r.level, itemId = itemId, bars = r.bars or 1, radiusM = r.radiusM or 0,
                units = r.units, veins = r.veins, at = r.at or 0 }
        end
    end
    return records
end

SaveGame.section {
    id = "economy.rocks",
    version = 1,
    optional = true,
    save = function(ctx)
        local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
        local player, factions = {}, {}
        for system, records in pairs(RockKnowledge.player) do
            if next(records) then player[#player + 1] = { system = system, rocks = saveRocks(records) } end
        end
        local independents = RockKnowledge.factions[RockKnowledge.Independents]
        for id, records in pairs(RockKnowledge.factions) do
            local ref = id ~= RockKnowledge.Independents and next(records) and ctx:refOf(id)
            if ref then factions[#factions + 1] = { ref = ref, rocks = saveRocks(records) } end
        end
        table.sort(player, function(a, b) return a.system < b.system end)
        table.sort(factions, function(a, b) return tostring(a.ref) < tostring(b.ref) end)
        return { player = player, factions = factions, independents = independents and saveRocks(independents) }
    end,
    load = function(data, ctx)
        local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
        RockKnowledge:clear()
        for _, entry in ipairs(data.player or {}) do
            RockKnowledge.player[entry.system] = loadRocks(entry.rocks, ctx)
        end
        for _, entry in ipairs(data.factions or {}) do
            local id = ctx:idOf(entry.ref)
            if id then RockKnowledge.factions[id] = loadRocks(entry.rocks, ctx) end
        end
        if data.independents then
            RockKnowledge.factions[RockKnowledge.Independents] = loadRocks(data.independents, ctx)
        end
    end,
}

-- Each market's prices over time (`PriceHistorySystem`), tier by tier: its schedule, the times of
-- the samples it keeps (the oldest first), and each market's items with the run of samples from the
-- first with a price to the last, from sample `from` on (1: the oldest kept). A price is saved in
-- half credits, a whole number: orders are priced in whole credits, so a mid price is a whole or a
-- half one. Markets that weren't saved are left out; so is an item the game no longer has on load.

---A tier's samples as saved: the numbers of the oldest and the newest it keeps.
---@param tier PriceHistoryTier
---@return integer first, integer last
local function keptSamples(tier)
    return math.max(1, tier.count - tier.keep + 1), tier.count
end

---@param tier PriceHistoryTier
---@param k integer a sample's number
---@return integer
local function slotOf(tier, k)
    return (k - 1) % tier.keep + 1
end

---An item's run of samples in a tier, or nil when it has no price in any it keeps.
---@param tier PriceHistoryTier
---@param values PriceHistorySeries
---@return { from: integer, prices: integer[] }|nil
local function saveRun(tier, values)
    local first, last = keptSamples(tier)
    local from, to = nil, nil
    for k = first, last do
        if (values[slotOf(tier, k)] or 0) > 0 then
            from = from or k
            to = k
        end
    end
    if not from then return nil end
    local prices = {}
    for k = from, to do prices[#prices + 1] = math.floor((values[slotOf(tier, k)] or 0) * 2 + 0.5) end
    return { from = from - first + 1, prices = prices }
end

---@param tier PriceHistoryTier
---@param ctx SaveContext
local function saveTier(tier, ctx)
    local first, last = keptSamples(tier)
    local times, markets = {}, {}
    for k = first, last do times[#times + 1] = tier.times[slotOf(tier, k)] end
    for marketId, items in pairs(tier.series) do
        local ref = ctx:refOf(marketId)
        if ref then
            local list = {}
            for itemId, values in pairs(items) do
                local run = saveRun(tier, values)
                local key = SaveTypes.itemKey(itemId)
                if run and key then list[#list + 1] = { item = key, from = run.from, prices = run.prices } end
            end
            table.sort(list, function(a, b) return a.item < b.item end)
            markets[#markets + 1] = { market = ref, items = list }
        end
        ctx:step(nil, nil)
    end
    table.sort(markets, function(a, b) return tostring(a.market) < tostring(b.market) end)
    return { step = tier.step, keep = tier.keep, count = tier.count, nextAt = tier.nextAt, times = times,
        markets = markets }
end

---Loads a saved tier into `tier`, which is empty; a part that isn't what a save writes is skipped.
---@param tier PriceHistoryTier
---@param saved table
---@param ctx SaveContext
local function loadTier(tier, saved, ctx)
    local count, times = saved.count, saved.times
    if type(count) ~= "number" or type(times) ~= "table" or #times ~= math.min(count, tier.keep) then return end
    tier.count, tier.nextAt = count, type(saved.nextAt) == "number" and saved.nextAt or 0
    local first = keptSamples(tier)
    for i, time in ipairs(times) do tier.times[slotOf(tier, first + i - 1)] = time end
    for _, market in ipairs(type(saved.markets) == "table" and saved.markets or {}) do
        local marketId = ctx:idOf(market.market)
        if marketId and type(market.items) == "table" then
            local items = {}
            for _, item in ipairs(market.items) do
                local itemId = SaveTypes.itemId(item.item, ctx)
                local from, prices = item.from, item.prices
                if itemId and type(from) == "number" and type(prices) == "table" and from >= 1
                    and from + #prices - 1 <= #times then
                    local values = {}
                    for j, price in ipairs(prices) do
                        values[slotOf(tier, first + from + j - 2)] = type(price) == "number" and price / 2 or 0
                    end
                    values.last = first + from + #prices - 2
                    items[itemId] = values
                end
            end
            tier.series[marketId] = items
        end
        ctx:step(nil, nil)
    end
end

SaveGame.section {
    id = "economy.priceHistory",
    version = 1,
    optional = true,
    save = function(ctx)
        local PriceHistory = require("Modules.Economy.Systems.PriceHistorySystem")
        local tiers = {}
        for _, tier in ipairs(PriceHistory.tiers) do tiers[#tiers + 1] = saveTier(tier, ctx) end
        return { tiers = tiers }
    end,
    load = function(data, ctx)
        local PriceHistory = require("Modules.Economy.Systems.PriceHistorySystem")
        local Marketplace = require("Modules.Economy.Systems.MarketplaceSystem")
        PriceHistory:clear()
        PriceHistory.lastNow = Marketplace:now()
        for i, saved in ipairs(type(data) == "table" and type(data.tiers) == "table" and data.tiers or {}) do
            local tier = PriceHistory.tiers[i]
            -- A tier whose shape changed since starts over.
            if tier and type(saved) == "table" and saved.step == tier.step and saved.keep == tier.keep then
                loadTier(tier, saved, ctx)
            end
        end
    end,
}

SaveGame.rng("economy.marketplace", function() return require("Modules.Economy.Systems.MarketplaceSystem").rng end)
SaveGame.rng("economy.agents", function() return require("Modules.Economy.Systems.EconomyAgentSystem").rng end)

return true
