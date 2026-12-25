local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

---The player's mining laser, fired by hand: the mine key turns it on and off
---(`MiningSystem:beginManual`). While it is on it fires along the ship's nose and takes ore from the
---mineable rock it meets within its reach, most where it hits a vein; the player flies the ship and
---aims it. Its capacitor empties as it fires and refills before it fires again. It turns off by
---itself when the hold is full. `status` is the HUD's line for it: the prompt when a rock with ore is
---ahead, else what the laser does.
---@class PlayerMining
---@overload fun(self: PlayerMining): PlayerMining class internal
---@overload fun(): PlayerMining class external
local PlayerMining = Class("PlayerMining", function(self) end)

-- Within what angle of the nose a rock counts as ahead, for the prompt.
local CONE_COS = math.cos(math.rad(20))

---Tells the player a line on the HUD.
local function tell(format, ...)
    require("UI.HmGui.Views.Gameplay.InGame"):noticef(format, ...)
end

---Tells the world the player took ore.
local function reportMined()
    require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "mined" })
end

---The ship's mining laser, fitting the first model if it has none.
---@param ship Entity
---@return MiningLaserComponent
local function laserOf(ship)
    local laser = ship:get(Economy.MiningLaser)
    if not laser then laser = ship:add(Economy.MiningLaser()) end
    return laser
end

---@param itemId integer|nil
---@return string
local function oreName(itemId)
    return (itemId and itemId ~= 0 and Items:getDefinition(itemId)) and Items:displayName(itemId) or "ore"
end

---The rock with ore nearest the ship ahead of its nose, within its laser's reach of its surface; nil
---when there is none. Found once a frame (the HUD's line and the mining panel both ask).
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
    local rb = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, fwd = rb:getPos(), rb:getRot():getForward()
    local reach = laserOf(ship):getRange()
    local best, bestD
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local quantity = rock:get(Economy.Quantity)
        local rockRb = quantity and quantity:getQuantity() > 0 and rock:get(Economy.Yield)
            and rock:get(PhysicsComponents.RigidBody)
        rockRb = rockRb and rockRb:getRigidBody()
        if rockRb then
            local c = rockRb:getPos()
            local dx, dy, dz = c.x - p.x, c.y - p.y, c.z - p.z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            local gap = d - rockRb:getBoundingRadius()
            if gap <= reach and d > 0 and (dx * fwd.x + dy * fwd.y + dz * fwd.z) / d >= CONE_COS
                and (not bestD or gap < bestD) then
                best, bestD = rock, gap
            end
        end
    end
    return best
end

---Turns the laser on or off: call when the mine key is pressed.
---@param ship Entity
function PlayerMining:toggle(ship)
    if ship:get(Economy.Mining) then return self:finish(ship) end
    if not ship:get(Economy.Inventory) then ship:add(Economy.Inventory()) end
    laserOf(ship)
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    require("Modules.Economy.Systems.MiningSystem"):beginManual(ship, now)
end

---Turns the laser off, and tells what it took.
---@param ship Entity
function PlayerMining:finish(ship)
    if not ship:get(Economy.Mining) then return end
    local taken = require("Modules.Economy.Systems.MiningSystem"):finish(ship)
    if taken > 0 then
        tell("Mining laser off: %d units of ore taken", taken)
        reportMined()
    end
end

---The ship's mining laser (the first model fitted if it has none).
---@param ship Entity
---@return MiningLaserComponent
function PlayerMining:laserOf(ship)
    return laserOf(ship)
end

---Fits the ship with the mining laser `model` (`Config.game.mining.lasers`), paying its price to the
---station the ship is docked at: true once fitted; else false and why not, as the player reads it.
---@param ship Entity
---@param model string
---@return boolean fitted
---@return string|nil why Not
function PlayerMining:fit(ship, model)
    local entry = Economy.MiningLaser.modelOf(model)
    if not entry then return false, "No such laser" end
    local laser = laserOf(ship)
    if laser:getModel() == model then return false, "Already fitted" end
    if ship:get(Economy.Mining) then return false, "Turn the laser off first" end
    local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
    local station = PlayerDockingSystem:isDocked() and PlayerDockingSystem:station()
    if not station then return false, "Dock at a station to refit" end
    local AccountManager = require("Modules.Economy.Managers.AccountManager")
    local from, to = AccountManager:accountOf(PlayerManager:getPlayer()), AccountManager:accountOf(station)
    if not AccountManager:transfer(from, to, entry.price, "equipment") then return false, "Not enough credits" end
    laser:setModel(model)
    return true
end

---Turns off a laser that stopped by itself (the hold full); call each frame.
---@param ship Entity|nil
function PlayerMining:update(ship)
    local mining = ship and ship:get(Economy.Mining)
    if mining and mining.done then
        local taken = require("Modules.Economy.Systems.MiningSystem"):finish(ship)
        tell("Hold full: mining laser off (%d units of ore taken)", taken)
        if taken > 0 then reportMined() end
    end
end

---The hold's fill, for the HUD's line.
---@return string
local function holdText()
    local _, used, capacity = PlayerManager:cargo()
    if not used or not capacity or capacity <= 0 then return "" end
    return string.format("  ·  hold %d%%", math.floor(100 * used / capacity + 0.5))
end

---What the HUD's line shows of mining: while the laser is on, what it does (the rock's ore and what
---is left of it, whether it is on a vein, its charge, the hold); else the prompt when a rock with ore
---is ahead within reach; "" for nothing.
---@param ship Entity|nil
---@param mineKey string
---@return string
function PlayerMining:status(ship, mineKey)
    if not ship or not ship:get(PhysicsComponents.RigidBody) then return "" end
    local mining = ship:get(Economy.Mining)
    if mining and mining.manual then
        local charge = string.format("laser %d%%", math.floor(100 * (mining.charge or 0) + 0.5))
        if mining.recharging then
            return string.format("Mining laser recharging  ·  %s%s  ·  %s to stop", charge, holdText(), mineKey)
        end
        if not mining.lasing then
            return string.format("Mining laser on: aim at a rock with ore  ·  %s%s  ·  %s to stop", charge, holdText(), mineKey)
        end
        local rock = require("Core.ECS.Entity")(mining.rock)
        local quantity = Registry:hasEntity(rock) and rock:get(Economy.Quantity)
        local vein = (mining.share or 0) >= 0.9 and "on a vein" or "off the veins"
        return string.format("Mining %s  ·  %d left  ·  %s  ·  %s%s  ·  %s to stop", oreName(mining.itemId),
            quantity and quantity:getQuantity() or 0, vein, charge, holdText(), mineKey)
    end
    if mining then return "" end
    local rock = self:rockAhead(ship)
    if not rock then return "" end
    return string.format("%s  Mine %s", mineKey, oreName(rock:get(Economy.Item):getItem()))
end

return PlayerMining()
