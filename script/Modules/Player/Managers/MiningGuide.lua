local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local Prospecting = require("Modules.Economy.Managers.Prospecting")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerMining = require("Modules.Player.Managers.PlayerMining")
local PlayerProspecting = require("Modules.Player.Managers.PlayerProspecting")
local PlayerActions = require("Modules.Player.Managers.PlayerActions")
local PlayerScanView = require("Modules.Player.Managers.PlayerScanView")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ShipActions = require("Input.ActionBindings.ShipActions")

-- Design: doc/script/player.md (Mining)

---The one thing of mining the player should know or do now, for the action line (`PlayerActions`): send a
---pulse in an ore field, scan the rock they look at, mine it, watch the hold fill, sell the ore. It tells
---only what the player knows: their finds, and the buyers at stations they know.
---@class MiningGuide: PlayerActionSource
local MiningGuide = {}

-- The hold's fill from which it counts as full, and how long the line then says so (seconds): the buyer's
-- mark stays until the ore is sold.
local FULL_FROM, FULL_SAID_S = 0.97, 8
-- A marked rock beyond the laser's reach is looked at within this angle of the nose.
local LOOK_COS = math.cos(math.rad(3))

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

---What a buyer pays, as the player reads it.
---@param buyer MiningBuyer
---@return string
function MiningGuide.buyerText(buyer)
    return string.format("%s buys at %d", nameOf(buyer.station), buyer.price)
end

---The hold's fill, 0..1.
---@return number
local function holdFill()
    local _, used, capacity = PlayerManager:cargo()
    return used and capacity and capacity > 0 and used / capacity or 0
end

---The ore a full hold holds the most of, which is to be sold; nil while the hold isn't full or holds none.
---@param ship Entity
---@return integer|nil itemId
function MiningGuide.oreToSell(ship)
    if holdFill() < FULL_FROM then return nil end
    local inventory = ship:get(Economy.Inventory)
    local best, most = nil, 0
    for _, id in ipairs(inventory and Prospecting.ores() or {}) do
        local n = InventoryManager:count(inventory, id)
        if n > most then best, most = id, n end
    end
    return best
end

---The marked rock the ship's nose points at.
---@param ship Entity
---@return ProspectMark|nil mark, number|nil distance Game units
local function markLookedAt(ship)
    local rb = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local from, nose = rb:getPos(), rb:getRot():getForward()
    local best, bestCos, bestD = nil, LOOK_COS, nil
    for _, mark in ipairs(PlayerProspecting:marks()) do
        local dx, dy, dz = mark.pos.x - from.x, mark.pos.y - from.y, mark.pos.z - from.z
        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
        local cos = d > 0 and (dx * nose.x + dy * nose.y + dz * nose.z) / d or -1
        if cos > bestCos then best, bestCos, bestD = mark, cos, d end
    end
    return best, bestD
end

---Whether the ship is within a pulse's reach of an ore field the player knows the place of.
---@param from Position
---@return boolean
local function byField(from)
    local reach = ScaleConfig:toGameUnits(Config.game.mining.prospect.rangeM, "starSystem")
    for index, spec in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").fields or {}) do
        local c = spec.centre
        if from:distance(Position(c[1], c[2], c[3])) - spec.halfExtent <= reach
            and Knowledge:levelOf("field", index) >= DiscoveryDefs.Level.Located then
            return true
        end
    end
    return false
end

---Whether to name the scan view's key: once the player knows the laser's (one key at a time), until they know
---this one, while the view is off, and not to one who flies with a gamepad, which has no button for it.
---@return boolean
local function namesScanView()
    return PlayerActions:knows("mine") and not PlayerActions:knows("scanView") and not PlayerScanView.on
        and Input:activeDeviceType() ~= InputDeviceType.Gamepad
end

---A rock the player looks at: what they know of it, and the key to mine it once it is scanned and in reach.
---@param name string
---@param known RockRecord|nil
---@param distance number|nil Game units, for one beyond the laser's reach
---@param near boolean|nil It is within the close scan's reach
---@return PlayerAction
local function rockAction(name, known, distance, near)
    local scanned = known and known.level >= RockKnowledge.Level.Scanned
    local far = distance and ScaleConfig:formatDistance(distance)
    if not scanned then
        return { id = "scanRock", text = name:sub(1, 1):upper() .. name:sub(2), value = far,
            verb = near and "point at it to scan" or "fly closer to scan" }
    end
    ---@cast known RockRecord
    if far then return { id = "mine", text = name, value = string.format("%d, %s", known.units or 0, far) } end
    local units = known.units and tostring(known.units)
    if namesScanView() then
        return { id = "scanView", text = name, value = units, binding = ShipActions.ScanView, verb = "see its ore" }
    end
    return { id = "mine", text = name, value = units, binding = ShipActions.Mine, verb = "mine" }
end

---The one thing of mining to know or do now; nil for nothing.
---@param ship Entity
---@return PlayerAction|nil
function MiningGuide:action(ship)
    local body = ship:get(PhysicsComponents.RigidBody)
    if not body or not body:getRigidBody() then return nil end
    local mining = ship:get(Economy.Mining)
    if mining and mining.manual then
        local fill = holdFill()
        return { id = "mine", text = "Hold", value = string.format("%d%%", math.floor(100 * fill + 0.5)), progress = fill,
            binding = ShipActions.Mine, verb = "stop", busy = true }
    end
    if mining then return nil end

    local rock = PlayerMining:rockAhead(ship)
    local ore = MiningGuide.oreToSell(ship)
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    self.fullAt = ore and (self.fullAt or now) or nil
    if ore and (rock or now - self.fullAt < FULL_SAID_S) then
        local buyer = MiningGuide.bestBuyer(ore)
        return { id = "sell", text = "Hold full", warn = true, value = buyer and MiningGuide.buyerText(buyer)
            or string.format("nobody you know buys %s", Items:displayName(ore)) }
    end

    local progress = PlayerProspecting:scanning()
    if progress then
        return { id = "scanRock", text = "Scanning", progress = progress }
    end
    if rock then
        local name, known = PlayerMining:nameOf(rock)
        local rockBody = rock:get(PhysicsComponents.RigidBody):getRigidBody()
        local shipBody = body:getRigidBody()
        local gap = shipBody:getPos():distance(rockBody:getPos()) - rockBody:getBoundingRadius()
            - shipBody:getBoundingRadius()
        local reach = ScaleConfig:toGameUnits(Config.game.mining.prospect.scan.rangeM, "starSystem")
        return rockAction(name, known, nil, gap <= reach)
    end
    local mark, distance = markLookedAt(ship)
    if mark then
        local name, known = PlayerMining:nameOf(mark.rock)
        return rockAction(name, known, distance)
    end
    if #PlayerProspecting.found == 0 and not PlayerProspecting:sweep() and PlayerProspecting:cooldown() == 0
        and byField(body:getRigidBody():getPos()) then
        return { id = "prospect", binding = ShipActions.Prospect, verb = "prospect for ore" }
    end
    return nil
end

return MiningGuide
