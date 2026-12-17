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
    fields = { buyShare = "number", sellShare = "number", stockCap = "number", interval = "number", nextRepostAt = "number" },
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
    version = 4,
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
local HUB_MODULES = { { module = "ElectronicsWorks", recipe = "CircuitryWorks" }, { module = "Foundry", recipe = "AlloyFoundry" } }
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

-- v3 -> v4: ships are built from a hull of their kind's class (`HullClasses`), each made by its own drydock.
-- A saved shipyard (it runs the solo hull drydock) gains the drydocks of the other classes at its solo
-- drydock's size, so a saved system can still build frigates, big ships and capital ships.
local CLASS_DRYDOCKS = { "MediumHullDrydock", "LargeHullDrydock", "VeryLargeHullDrydock" }
SaveMigrations.register(SaveSchema.of(Economy.Production).id, 3, function(rec)
    local size, has = 0, {}
    for _, l in ipairs(rec.lines or {}) do
        if l.recipe == "SoloHullDrydock" then size = math.max(size, l.size or 1) end
        has[l.recipe or ""] = true
    end
    if size > 0 then
        for _, recipe in ipairs(CLASS_DRYDOCKS) do
            if not has[recipe] then
                rec.lines[#rec.lines + 1] = { module = "Drydock", size = size, recipe = recipe, running = false,
                    progress = 0, cycles = 0, time = {} }
            end
        end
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

SaveGame.rng("economy.marketplace", function() return require("Modules.Economy.Systems.MarketplaceSystem").rng end)
SaveGame.rng("economy.agents", function() return require("Modules.Economy.Systems.EconomyAgentSystem").rng end)

return true
