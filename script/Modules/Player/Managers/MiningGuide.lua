local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local Prospecting = require("Modules.Economy.Managers.Prospecting")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerMining = require("Modules.Player.Managers.PlayerMining")
local PlayerProspecting = require("Modules.Player.Managers.PlayerProspecting")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- Design: doc/script/player.md (Mining)

---Where the player is in the mining loop, and the one thing to do next: what the mining panel's step row
---and line say. It tells only what the player knows: their finds, and the buyers at stations they know.
---@class MiningGuide
local MiningGuide = {}

---@alias MiningStep "FIND"|"CUT"|"SELL"

-- The loop's steps, in order.
---@type MiningStep[]
MiningGuide.Steps = { "FIND", "CUT", "SELL" }

-- The hold's fill from which the next thing to do is to sell, and from which it counts as full.
local SELL_FROM, FULL_FROM = 0.6, 0.97

---@class MiningAdvice
---@field step MiningStep
---@field text string
---@field good boolean|nil Something to act on now, rather than to wait for or look for

---@class MiningBuyer
---@field station Entity
---@field price number
---@field demand integer

---The buyer of an item that pays the most, of the stations the player knows; nil when none buys it.
---@param itemId integer
---@return MiningBuyer|nil
function MiningGuide.bestBuyer(itemId)
    local best
    for _, bid in ipairs(require("Modules.Economy.Systems.JobBoardSystem"):getBids(itemId)) do
        if not bid.feed and bid.demand > 0 and (not best or bid.price > best.price)
            and Knowledge:entityLevel(bid.station) >= DiscoveryDefs.Level.Surveyed then
            best = bid
        end
    end
    return best
end

---@param entity Entity
---@return string
local function nameOf(entity)
    local name = entity:get(require("Modules.Core.Components").Name)
    return name and name:getName() or "a station"
end

---The ore the ship holds the most of; nil when it holds none.
---@param ship Entity
---@return integer|nil itemId, integer units
local function heldOre(ship)
    local inventory = ship:get(Economy.Inventory)
    local best, most = nil, 0
    for _, id in ipairs(inventory and Prospecting.ores() or {}) do
        local n = InventoryManager:count(inventory, id)
        if n > most then best, most = id, n end
    end
    return best, most
end

---How much of a ship's hold a rock's ore fills, as the player reads it.
---@param ship Entity
---@param known RockRecord A scanned rock's
---@return string|nil Nil for a hold without a limit
function MiningGuide.fillText(ship, known)
    local inventory = ship:get(Economy.Inventory)
    local capacity = inventory and inventory:getCapacity()
    local def = Items:getDefinition(known.itemId)
    if not capacity or not def or def.mass <= 0 or not known.units then return nil end
    local holds = known.units / math.max(1, math.floor(capacity / def.mass))
    if holds >= 1.5 then return string.format("fills your hold %d times", math.floor(holds + 0.5)) end
    return string.format("fills %d%% of your hold", math.min(100, math.floor(100 * holds + 0.5)))
end

---The step and line of a hold with ore in it to sell.
---@param itemId integer
---@param fill number
---@return MiningAdvice
local function selling(itemId, fill)
    local ore = Items:displayName(itemId)
    local buyer = MiningGuide.bestBuyer(itemId)
    if not buyer then
        return { step = "SELL", text = string.format("Nobody you know buys %s now", ore) }
    end
    if fill >= FULL_FROM then
        return { step = "SELL", good = true, text = string.format("Fly to %s  ·  %d credits, wants %d",
            nameOf(buyer.station), buyer.price, buyer.demand) }
    end
    return { step = "SELL", good = true, text = string.format("Hold %d%%  ·  best buyer: %s, %d credits, wants %d",
        math.floor(100 * fill + 0.5), nameOf(buyer.station), buyer.price, buyer.demand) }
end

---The nearest ore field the player knows the place of; nil when they know none.
---@param from Position
---@return number|nil distance Game units to its edge
local function nearestField(from)
    local best
    for index, spec in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").fields or {}) do
        if Knowledge:levelOf("field", index) >= DiscoveryDefs.Level.Located then
            local c = spec.centre
            local d = from:distance(Position(c[1], c[2], c[3])) - spec.halfExtent
            if not best or d < best then best = d end
        end
    end
    return best and math.max(0, best) or nil
end

---Where the player is in the loop and what to do next.
---@param ship Entity
---@param keys { mine: string, pulse: string } The keys, as the player reads them
---@return MiningAdvice
function MiningGuide.advise(ship, keys)
    local mining = ship:get(Economy.Mining)
    local _, used, capacity = PlayerManager:cargo()
    local fill = used and capacity and capacity > 0 and used / capacity or 0
    local ore = heldOre(ship)
    if ore and fill >= FULL_FROM then return selling(ore, fill) end

    if mining and mining.manual then
        if mining.recharging then return { step = "CUT", text = "Laser recharging" } end
        if not mining.lasing then return { step = "CUT", text = "Aim the laser at a rock with ore" } end
        if (mining.share or 0) < 0.9 then return { step = "CUT", text = "Off the vein: aim at the ore" } end
        return { step = "CUT", good = true, text = "On the vein: hold it" }
    end

    local progress = PlayerProspecting:scanning()
    if progress then
        return { step = "FIND", good = true, text = string.format("Scanning  %d%%  ·  keep it ahead",
            math.floor(100 * progress)) }
    end
    local rock = PlayerMining:rockAhead(ship)
    if rock then
        local name, known = PlayerMining:nameOf(rock)
        if known and known.level >= RockKnowledge.Level.Scanned then
            return { step = "CUT", good = true, text = string.format("%s  Mine %s", keys.mine, name) }
        end
        return { step = "FIND", text = "Point at the rock ahead from close by to scan it" }
    end
    if ore and fill >= SELL_FROM then return selling(ore, fill) end

    if PlayerProspecting:sweep() then return { step = "FIND", text = "Listening for ore" } end
    local marks = PlayerProspecting:marks()
    for _, mark in ipairs(marks) do
        if mark.known.level < RockKnowledge.Level.Scanned then
            return { step = "FIND", good = true, text = "Fly close to a marked rock to scan it" }
        end
    end
    if #marks > 0 then return { step = "CUT", good = true, text = "Fly to a scanned rock and mine it" } end

    local body = ship:get(require("Modules.Physics.Components").RigidBody)
    body = body and body:getRigidBody()
    local d = body and nearestField(body:getPos())
    if d and d > ScaleConfig:toGameUnits(Config.game.mining.prospect.rangeM, "starSystem") then
        return { step = "FIND", text = string.format("Nearest known ore field: %s", ScaleConfig:formatDistance(d)) }
    end
    return { step = "FIND", good = true, text = string.format("%s  Pulse for rocks", keys.pulse) }
end

return MiningGuide
