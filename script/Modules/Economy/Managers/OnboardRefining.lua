local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local OnboardRecipes = require("Shared.Economy.OnboardRecipes")

-- Design: doc/script/economy.md (Industry ships)

---Runs a ship's on-board refinery (`OnboardRefineryComponent`) without a frame's work: a batch is a
---start time and an end time, and its ore becomes the material in one step the first time anyone
---looks after the end (`collect`). Also takes ore from feeding miners (`handOver`).
---@class OnboardRefining
local OnboardRefining = {}

-- Totals since the game started, for reports (`EconomySim`): batches started and units of material they
-- made, hand-overs from feeders, the ore those brought and what it was paid.
OnboardRefining.totals = { batches = 0, made = 0, handOvers = 0, fedOre = 0, fedPaid = 0 }

---Seconds a batch of `oreCount` units of the ore takes on `lines` lines.
---@param recipe OnboardRecipe
---@param oreCount integer
---@param lines integer
---@return number
function OnboardRefining.batchS(recipe, oreCount, lines)
    return oreCount * recipe.seconds / math.max(1, lines)
end

---Starts a batch of all of the ore the ship holds, and stops taking ore from feeders. Nil when it has
---no refinery, a batch is under way, it holds none, or the ore is one it doesn't refine.
---@param ship Entity
---@param oreId integer
---@param now number On the economy's clock
---@return OnboardBatch|nil
function OnboardRefining.start(ship, oreId, now)
    local refinery = ship:get(Economy.OnboardRefinery)
    local inventory = ship:get(Economy.Inventory)
    local recipe = OnboardRecipes.forOre(oreId)
    if not (refinery and inventory and recipe) or refinery.batch then return nil end
    refinery.feeding, refinery.feedRoom = nil, 0
    local count = InventoryManager:count(inventory, oreId)
    if count <= 0 then return nil end
    refinery.batch = { ore = oreId, oreCount = count, output = recipe.output, outCount = math.floor(count * recipe.ratio),
        doneAt = now + OnboardRefining.batchS(recipe, count, refinery.lines) }
    OnboardRefining.totals.batches = OnboardRefining.totals.batches + 1
    return refinery.batch
end

---Turns a batch that is done into its material: the ore it took leaves the hold and the material comes
---in, as much as fits. Returns the units made (0 while it runs or with no batch).
---@param ship Entity
---@param now number On the economy's clock
---@return integer made
function OnboardRefining.collect(ship, now)
    local refinery = ship:get(Economy.OnboardRefinery)
    local batch = refinery and refinery.batch
    if not batch or now < batch.doneAt then return 0 end
    refinery.batch = nil
    local inventory = ship:get(Economy.Inventory)
    if not inventory then return 0 end
    -- What was lost of the ore meanwhile (none, as a rule) is lost of the material too.
    local ore = math.min(batch.oreCount, InventoryManager:count(inventory, batch.ore))
    InventoryManager:remove(inventory, batch.ore, ore)
    local made = math.min(math.floor(batch.outCount * ore / math.max(1, batch.oreCount)),
        InventoryManager:getRoomFor(inventory, batch.output))
    InventoryManager:add(inventory, batch.output, made)
    OnboardRefining.totals.made = OnboardRefining.totals.made + made
    return made
end

---When the batch is done; nil without one.
---@param ship Entity
---@return number|nil
function OnboardRefining.doneAt(ship)
    local refinery = ship:get(Economy.OnboardRefinery)
    return refinery and refinery.batch and refinery.batch.doneAt
end

---Opens the refinery to feeding miners for an ore, at a price a unit, while its ship mines it.
---@param ship Entity
---@param oreId integer
---@param price number
function OnboardRefining.openFeed(ship, oreId, price)
    local refinery = ship:get(Economy.OnboardRefinery)
    local inventory = ship:get(Economy.Inventory)
    if not (refinery and inventory) or refinery.batch or not OnboardRecipes.forOre(oreId) then return end
    refinery.feeding, refinery.feedPrice = oreId, price
    refinery.feedRoom = InventoryManager:getRoomFor(inventory, oreId)
end

---Stops taking ore from feeders.
---@param ship Entity
function OnboardRefining.closeFeed(ship)
    local refinery = ship:get(Economy.OnboardRefinery)
    if refinery then refinery.feeding, refinery.feedRoom = nil, 0 end
end

---A feeding miner hands its ore over in space: as much as the refinery takes of what it holds,
---paid at the feed price by the refinery's owner (nothing moves between one account and itself).
---Returns the units handed over and what was paid; 0, 0 when the refinery takes none of that ore now.
---@param miner Entity
---@param ship Entity The refinery's ship
---@param oreId integer
---@return integer units, number paid
function OnboardRefining.handOver(miner, ship, oreId)
    local refinery = ship:get(Economy.OnboardRefinery)
    local from, to = miner:get(Economy.Inventory), ship:get(Economy.Inventory)
    if not (refinery and from and to) or refinery.feeding ~= oreId then return 0, 0 end
    local units = math.min(InventoryManager:count(from, oreId), InventoryManager:getRoomFor(to, oreId))
    if units <= 0 then return 0, 0 end
    local price = math.floor(refinery.feedPrice * units)
    local payer, payee = AccountManager:accountOf(ship), AccountManager:accountOf(miner)
    local paid = 0
    if payer ~= payee then
        if not AccountManager:transfer(payer, payee, price, "ore") then return 0, 0 end
        paid = price
    end
    InventoryManager:remove(from, oreId, units)
    InventoryManager:add(to, oreId, units)
    refinery.feedRoom = InventoryManager:getRoomFor(to, oreId)
    local totals = OnboardRefining.totals
    totals.handOvers, totals.fedOre, totals.fedPaid = totals.handOvers + 1, totals.fedOre + units, totals.fedPaid + paid
    return units, paid
end

return OnboardRefining
