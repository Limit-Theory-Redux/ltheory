local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Items = require("Shared.Registries.Items")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local NameComponent = require("Modules.Core.Components.NameComponent")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Salvage = require("Modules.Salvage.Components")
local WreckSystem = require("Modules.Salvage.Systems.WreckSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---Salvage for the player's ship. Every `scanS` it finds the wreck in reach: the nearest one in view
---(its hulk, or its debris field's largest piece) within `reachM` of the ship, past its hull. While
---the player holds the salvage key (`cut`) the ship's salvage laser cuts into it at `rate` units a
---second, the most valuable first that the hold has room for (the parts and cargo that came through,
---by their start price, then the hull's scrap); what it holds is then the player's to sell at
---a station's market. A salvaged-out wreck is gone (`WreckSystem`), and a debris field loses its
---pieces as it goes. `status` is what the HUD shows. Runs at PreSim.
---@class PlayerSalvageSystem
---@overload fun(self: PlayerSalvageSystem): PlayerSalvageSystem class internal
---@overload fun(): PlayerSalvageSystem class external
local PlayerSalvageSystem = Class("PlayerSalvageSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function PlayerSalvageSystem:registerVars()
    self.profiler = QuickProfiler("PlayerSalvageSystem", false, false)
    self.reachM = 600
    self.rate = 2.0
    self.scanS = 0.25
    self.untilScan = 0
    ---@type Entity|nil The wreck in reach
    self.inReach = nil
    -- Whether it holds a black box: asked on reaching it and after a cut.
    self.boxInReach = false
    -- Whether the laser cuts now, the units cut but not yet whole, and its entities (`salvageLaser`).
    self.cutting = false
    self.carry = 0
    self.laser = {}
    -- What it took last, and why it stopped, for the HUD.
    self.lastItem = nil
    self.problem = nil
end

function PlayerSalvageSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param entity Entity
---@return RigidBody|nil
local function bodyOf(entity)
    local rbc = entity and Registry:hasEntity(entity) and entity:get(PhysicsComponents.RigidBody)
    return rbc and rbc:getRigidBody() or nil
end

---The wreck in reach of the ship: the nearest whose hulk (or largest piece) is in view and within
---reach past both hulls.
---@param ship Entity
---@return Entity|nil
function PlayerSalvageSystem:scan(ship)
    local body = bodyOf(ship)
    if not body then return nil end
    local p, r = body:getPos(), body:getBoundingRadius()
    local reach = ScaleConfig:toGameUnits(self.reachM, "starSystem")
    local best, bestD = nil, math.huge
    for _, wreck in ipairs(WreckSystem:getWrecks()) do
        local handle = WreckSystem.hulks[wreck.id]
        local hulk = handle and bodyOf(handle.root)
        if hulk then
            local q = hulk:getPos()
            local dx, dy, dz = q.x - p.x, q.y - p.y, q.z - p.z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz) - r - hulk:getBoundingRadius()
            if d <= reach and d < bestD then best, bestD = wreck, d end
        end
    end
    return best
end

---What to cut next from a wreck: its most valuable item left that the hold has room for, the scrap
---last.
---@param data WreckComponent
---@param inventory InventoryComponent
---@return integer|nil itemId, boolean full Nil and true when something is left but none of it fits
local function nextItem(data, inventory)
    local best, bestPrice, left = nil, -1, false
    for itemId, quantity in pairs(data:getCargo()) do
        local item = quantity > 0 and Items:getDefinition(itemId)
        local price = item and item.startEquilibriumPrice or 0
        if item then
            left = true
            if price > bestPrice and InventoryManager:getRoomFor(inventory, itemId) > 0 then best, bestPrice = itemId, price end
        end
    end
    if best then return best, false end
    local scrapId = Items.Waste.Scrap.id
    if data:getScrap() >= 1 then
        if InventoryManager:getRoomFor(inventory, scrapId) > 0 then return scrapId, false end
        left = true
    end
    return nil, left
end

---@param e EventData
function PlayerSalvageSystem:onPreSim(e)
    local dt = e:deltaTime()
    local ship = PlayerManager:getShip()
    if not ship then
        self:stop()
        self.inReach = nil
        return
    end
    self.profiler:start()
    self.untilScan = self.untilScan - dt
    if self.untilScan <= 0 then
        self.untilScan = self.scanS
        local reached = self:scan(ship)
        if reached and reached ~= self.inReach then
            require("Shared.Helpers.WorldEvents"):report("Examined", { by = ship, entity = reached })
            self.boxInReach = require("Modules.Intel.Managers.IntelSources").holdsBox(reached)
        end
        self.inReach = reached
    end
    if self.cutting then self:cutStep(ship, dt) end
    self.profiler:stop()
end

---Holds the laser on (`down` true) or off, as the salvage key is.
---@param down boolean
function PlayerSalvageSystem:cut(down)
    if down and self.inReach then
        if not self.cutting then
            require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "cutWreck" })
        end
        self.cutting = true
    elseif self.cutting then
        self:stop()
    end
end

function PlayerSalvageSystem:stop()
    local ship = PlayerManager:getShip()
    if ship then WreckSystem:salvageLaser(ship, self.laser, nil, false) end
    self.cutting, self.carry, self.problem = false, 0, nil
end

---@param ship Entity
---@param dt number
function PlayerSalvageSystem:cutStep(ship, dt)
    local wreck = self.inReach
    local data = wreck and Registry:hasEntity(wreck) and wreck:get(Salvage.Wreck)
    local inventory = ship:get(Economy.Inventory)
    local itemId, full = nil, false
    if data and inventory then itemId, full = nextItem(data, inventory) end
    if not itemId then
        WreckSystem:salvageLaser(ship, self.laser, nil, false)
        self.problem = data and (full and "hold full" or "nothing left") or nil
        return
    end
    self.problem = nil
    WreckSystem:salvageLaser(ship, self.laser, wreck, true)
    self.carry = self.carry + self.rate * dt
    local whole = math.floor(self.carry)
    if whole > 0 then
        self.carry = self.carry - whole
        local take = data:take(itemId, math.min(whole, InventoryManager:getRoomFor(inventory, itemId)))
        if take > 0 then
            InventoryManager:add(inventory, itemId, take)
            self.lastItem = itemId
            require("Shared.Helpers.WorldEvents"):report("Salvaged", { by = ship, entity = wreck, item = itemId, units = take })
            require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "salvage" })
            self.boxInReach = self.boxInReach and require("Modules.Intel.Managers.IntelSources").holdsBox(wreck)
        end
    end
end

---@param wreck Entity|nil
---@return string
local function nameOf(wreck)
    local name = wreck and Registry:hasEntity(wreck) and wreck:get(NameComponent)
    return name and name:getName() or "wreck"
end

---What the action line shows of salvage (`PlayerActions`): the wreck in reach and how much is in it, or
---how much is left of it while the laser cuts, or why it doesn't.
---@param _ship Entity
---@return PlayerAction|nil
function PlayerSalvageSystem:action(_ship)
    local wreck = self.inReach
    local data = wreck and Registry:hasEntity(wreck) and wreck:get(Salvage.Wreck)
    if not data then return nil end
    if self.cutting then
        if self.problem then
            return { id = "cutWreck", text = "Can't salvage: " .. self.problem, warn = true, busy = true }
        end
        local left = data:getShareLeft()
        return { id = "cutWreck", text = nameOf(wreck), value = string.format("%d%% left", math.floor(left * 100 + 0.5)),
            progress = 1 - left, busy = true }
    end
    local units = math.floor(data:getScrap())
    for _, quantity in pairs(data:getCargo()) do units = units + quantity end
    local text = nameOf(wreck) .. (self.boxInReach and ", a black box" or "")
    return { id = "cutWreck", text = text, value = tostring(units),
        binding = require("Input.ActionBindings.ShipActions").Salvage, verb = "salvage", hold = true }
end

return PlayerSalvageSystem()
