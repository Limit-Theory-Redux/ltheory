local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---What the player does with the goods in their ship's hold besides trading them: drop them, into a
---canister that drifts clear of the ship and that the ship takes back when it flies near
---(`CanisterSystem`), or vent them, gone for good. Docked, nothing leaves the hold this way.
---@class PlayerCargo
local PlayerCargo = Class("PlayerCargo", function(self) end)

---The hold and the ship, when the player flies one and is not docked.
---@return InventoryComponent|nil, Entity|nil
local function hold()
    local ship = PlayerManager:getShip()
    local inventory = ship and ship:get(Economy.Inventory)
    if not inventory then return nil end
    if require("Modules.Player.Systems.PlayerDockingSystem"):isDocked() then return nil end
    return inventory, ship
end

---@param format string
local function notice(format, ...)
    require("UI.HmGui.Views.Gameplay.InGame"):noticef(format, ...)
end

---Drops `units` of an item from the hold into a canister beside the ship. Returns whether it did.
---@param itemId integer
---@param units integer
---@return boolean
function PlayerCargo:drop(itemId, units)
    local inventory, ship = hold()
    if not inventory or units <= 0 then return false end
    units = math.min(units, InventoryManager:count(inventory, itemId))
    if units <= 0 or not InventoryManager:remove(inventory, itemId, units) then return false end
    local canister = require("Modules.Salvage.Systems.CanisterSystem"):drop(ship, { [itemId] = units })
    if not canister then
        -- No body to drop it from: it stays in the hold.
        InventoryManager:add(inventory, itemId, units)
        return false
    end
    notice("Dropped %d %s", units, require("Modules.Player.Managers.PlayerTrade"):itemName(itemId))
    return true
end

---Vents `units` of an item from the hold into space, gone for good. Returns whether it did.
---@param itemId integer
---@param units integer
---@return boolean
function PlayerCargo:vent(itemId, units)
    local inventory = hold()
    if not inventory or units <= 0 then return false end
    units = math.min(units, InventoryManager:count(inventory, itemId))
    if units <= 0 or not InventoryManager:remove(inventory, itemId, units) then return false end
    notice("Vented %d %s", units, require("Modules.Player.Managers.PlayerTrade"):itemName(itemId))
    return true
end

return PlayerCargo()
