local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local Prospecting = require("Modules.Economy.Managers.Prospecting")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")
local ShipFit = require("Modules.Fitting.ShipFit")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

---The player's mining laser, fired by hand: the mine key turns it on and off
---(`MiningSystem:beginManual`). While it is on it fires along the ship's nose and takes ore from the
---mineable rock it meets within its reach, most where it hits a vein; the player flies the ship and
---aims it. Its capacitor empties as it fires and refills before it fires again. It turns off by
---itself when the hold is full. The HUD shows its charge round its weapon group (`PlayerWeaponGroups`),
---where it points on the reticle, and the rest on the action line (`MiningGuide`).
---@class PlayerMining
---@overload fun(self: PlayerMining): PlayerMining class internal
---@overload fun(): PlayerMining class external
local PlayerMining = Class("PlayerMining", function(self) end)

-- Within what angle of the nose a rock counts as ahead, for the prompt.
local CONE_COS = math.cos(math.rad(20))

---The ship's mining laser, giving one of the first model to a ship with no slot-fitted laser to mine with.
---@param ship Entity
---@return MiningLaserComponent|nil Nil when the lasers in its slots are all broken
local function laserOf(ship)
    local laser = ship:get(Economy.MiningLaser)
    if not laser and not ShipFit.hasLaserModule(ship) then laser = ship:add(Economy.MiningLaser()) end
    return laser
end

---@param itemId integer|nil
---@return string
local function oreName(itemId)
    return (itemId and itemId ~= 0 and Items:getDefinition(itemId)) and Items:displayName(itemId) or "ore"
end

---The rock with ore nearest the ship ahead of its nose, within its laser's reach of its surface; nil
---when there is none. Found once a frame (the action line and the marks both ask).
---@param ship Entity
---@return Entity|nil
function PlayerMining:rockAhead(ship)
    local now = Engine:getTime()
    if self.aheadAt ~= now or self.aheadShip ~= ship then
        self.aheadAt, self.aheadShip, self.ahead = now, ship, self:findRockAhead(ship)
    end
    return self.ahead
end

---@param ship Entity
---@return Entity|nil
function PlayerMining:findRockAhead(ship)
    local laser = laserOf(ship)
    return laser and Prospecting.rockAhead(ship, laser:getRange(), CONE_COS)
end

---What the player calls a rock: its ore as far as they know it, else that it isn't scanned.
---@param rock Entity
---@return string name
---@return RockRecord|nil known
function PlayerMining:nameOf(rock)
    local known = require("Modules.Player.Managers.PlayerProspecting"):known(rock)
    if not known then return "unscanned rock", nil end
    if known.level < RockKnowledge.Level.Scanned then return "likely " .. oreName(known.itemId), known end
    return oreName(known.itemId), known
end

---Turns the laser on or off: call when the mine key is pressed.
---@param ship Entity
function PlayerMining:toggle(ship)
    if ship:get(Economy.Mining) then return self:finish(ship) end
    if not ship:get(Economy.Inventory) then ship:add(Economy.Inventory()) end
    laserOf(ship)
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    if require("Modules.Economy.Systems.MiningSystem"):beginManual(ship, now) then
        require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "mine" })
    end
end

---Turns the laser off, and tells that the player mined when it took ore.
---@param ship Entity
function PlayerMining:finish(ship)
    if not ship:get(Economy.Mining) then return end
    if require("Modules.Economy.Systems.MiningSystem"):finish(ship) > 0 then
        require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "mined" })
    end
end

---The ship's mining laser (`laserOf`); nil when it has only broken ones.
---@param ship Entity
---@return MiningLaserComponent|nil
function PlayerMining:laserOf(ship)
    return laserOf(ship)
end

---Fits the ship with the mining laser `model` (`LaserDesigns`), in place of the ones in its slots, paying its price
---to the station the ship is docked at: true once fitted; else false and why not, as the player reads it. A laser
---the player found goes on one ship at a time, one that has a single laser.
---@param ship Entity
---@param model string
---@return boolean fitted
---@return string|nil why Not
function PlayerMining:fit(ship, model)
    local entry = Economy.MiningLaser.modelOf(model)
    if not entry or entry.state == "gone" then return false, "No such laser" end
    local laser = laserOf(ship)
    local count, fitted = ShipFit.lasersOf(ship)
    -- A new laser can take the place of a broken one of its model, but there is only one of a laser found.
    if fitted == model and (laser or entry.state) then return false, "Already fitted" end
    if entry.state == "fitted" then return false, "It is on another of your ships" end
    if entry.state and count > 1 then return false, "This ship needs several lasers of one kind" end
    if ship:get(Economy.Mining) then return false, "Turn the laser off first" end
    local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
    local station = PlayerDockingSystem:isDocked() and PlayerDockingSystem:station()
    if not station then return false, "Dock at a station to refit" end
    local AccountManager = require("Modules.Economy.Managers.AccountManager")
    local from, to = AccountManager:accountOf(PlayerManager:getPlayer()), AccountManager:accountOf(station)
    if not AccountManager:transfer(from, to, entry.price, "equipment") then return false, "Not enough credits" end
    ShipFit.swapLasers(ship, model)
    LaserDesigns.swapped(fitted, model)
    require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "fitLaser" })
    return true
end

---Turns off a laser that stopped by itself (the hold full); call each frame.
---@param ship Entity|nil
function PlayerMining:update(ship)
    local mining = ship and ship:get(Economy.Mining)
    if mining and mining.done then self:finish(ship) end
end

return PlayerMining()
