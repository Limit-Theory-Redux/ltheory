local Registry = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local PlayerShipSwap = require("Modules.Player.Managers.PlayerShipSwap")

-- Design: doc/script/player.md ("Flying another of your ships")

-- What a menu says of a ship the player can't go over to now, by `PlayerShipSwap:spaceBlocker`'s answer.
local WHY = {
    undocked = "You are docked", docked = "It is docked", travel = "Your drive is on", jump = "A jump is on",
    wreck = "Destroyed",
}

---The player goes over to another of their ships, near or far, without a station: the row "Fly this ship" in the
---map's menus and the free cursor's (`row`), and in flight the key the action line names while the picked target is
---such a ship (`action`, `update`). The swap itself is `PlayerShipSwap`'s.
---@class ShipSwitch: PlayerActionSource
---@overload fun(self: ShipSwitch): ShipSwitch class internal
---@overload fun(): ShipSwitch class external
local ShipSwitch = Class("ShipSwitch", function(self)
    self:letGo()
end)

---Forgets a key that is down: holding it on does nothing.
function ShipSwitch:letGo()
    ---@type Entity|nil The ship the key went down on
    self.downOn = nil
end

---@param ship Entity|nil
---@return boolean
local function isOwn(ship)
    return ship ~= nil and require("Modules.Player.Managers.PlayerFleet"):owns(ship)
end

---Why the player can't go over to one of their ships now, in a few words; nil when they can.
---@param ship Entity
---@return string|nil
function ShipSwitch:why(ship)
    if not PlayerShipSwap:blocker(ship) then return nil end
    local why = PlayerShipSwap:spaceBlocker(ship)
    if why ~= "docked" then return why and (WHY[why] or "Not now") or nil end
    local flown = require("Modules.Player.Managers.PlayerManager"):getShip()
    return require("Modules.Docking.Systems.DockingSystem"):phaseOf(flown) and WHY.undocked or WHY.docked
end

---The menu row for a ship: nil for one that isn't the player's to fly.
---@param ship Entity|nil
---@return table|nil row { label, fn, off = why it can't be chosen now, or nil }
function ShipSwitch:row(ship)
    if not isOwn(ship) then return nil end
    ---@cast ship Entity
    return { "Fly this ship", function() self:fly(ship) end, off = self:why(ship) }
end

---The player flies `ship` from now on, and hears so.
---@param ship Entity
---@return boolean done
function ShipSwitch:fly(ship)
    if not isOwn(ship) then return false end
    local done, gaveUp
    if not PlayerShipSwap:blocker(ship) then
        done, gaveUp = PlayerShipSwap:fly(ship)
    else
        done, gaveUp = PlayerShipSwap:flyInSpace(ship)
    end
    if not done then return false end
    local name = ship:get(NameComponent)
    local text = string.format("You fly %s now.", name and name:getTrueName() or "another ship")
    if gaveUp then text = text .. string.format(" It gave up its %s.", gaveUp) end
    require("UI.HmGui.Views.Gameplay.InGame"):noticef("%s", text)
    WorldEvents:report("PlayerUsed", { action = "flyShip" })
    return true
end

---The ship the key is for: the picked target, when it is the player's. None while they dock or are docked: the dock
---key is the port's then.
---@return Entity|nil
function ShipSwitch:target()
    if require("Modules.Player.Systems.PlayerDockingSystem"):isInPort() then return nil end
    local picked = require("Modules.Player.Managers.PlayerAim"):getPicked()
    return picked and Registry:hasEntity(picked) and picked:get(ConstructComponents.ShipData) and isOwn(picked)
        and picked or nil
end

---Follows the key, once a frame: held on a picked ship of the player's, they go over to it. A key that went down
---before, or for a station in reach (the dock key is the same one), does nothing.
---@param key ActionBinding
---@return boolean taken The key was for a ship
function ShipSwitch:update(key)
    if key:isPressed() then
        local docks = require("Modules.Player.Systems.PlayerDockingSystem").inReach ~= nil
        self.downOn = not docks and self:target() or nil
        return self.downOn ~= nil
    end
    if not key:isDown() or self.downOn ~= self:target() then self:letGo() end
    local ship = self.downOn
    if not ship or not key:isHeld() or self:why(ship) then return false end
    self:letGo()
    return self:fly(ship)
end

---What the action line shows: the key for the picked ship, or, while it is down, why it does nothing.
---@param _ship Entity
---@return PlayerAction|nil
function ShipSwitch:action(_ship)
    local ship = self:target()
    if not ship then return nil end
    local why = self:why(ship)
    if why then return self.downOn == ship and { id = "flyShip", text = why, warn = true } or nil end
    return { id = "flyShip", binding = require("Input.ActionBindings.ShipActions").FlyShip, verb = "switch to this ship",
        hold = true }
end

return ShipSwitch()
