local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")

---The player's mining laser: the mine key starts a mining run (`MiningSystem`, the same run a miner
---flies) on the rock with ore nearest ahead of the ship's nose, within reach; the run flies the ship
---round the rock and lasers it until the hold is full or the rock is empty. The mine key again, or
---the flight keys, end it.
---@class PlayerMining
---@overload fun(self: PlayerMining): PlayerMining class internal
---@overload fun(): PlayerMining class external
local PlayerMining = Class("PlayerMining", function(self) end)

-- How far a rock may be (from the ship to its surface), and within what angle of the nose.
local REACH = ScaleConfig:toGameUnits(20e3, "starSystem")
local CONE_COS = math.cos(math.rad(35))
-- The longest a run goes on, in seconds.
local MAX_RUN_S = 900

---Tells the player a line on the HUD.
local function tell(format, ...)
    require("UI.HmGui.Views.Gameplay.InGame"):notice(string.format(format, ...))
end

---The rock with ore nearest the ship ahead of its nose, within reach; nil when there is none.
---@param ship Entity
---@return Entity|nil
function PlayerMining:rockAhead(ship)
    local rb = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, fwd = rb:getPos(), rb:getRot():getForward()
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
            if gap <= REACH and d > 0 and (dx * fwd.x + dy * fwd.y + dz * fwd.z) / d >= CONE_COS
                and (not bestD or gap < bestD) then
                best, bestD = rock, gap
            end
        end
    end
    return best
end

---Starts or ends the player's run: call when the mine key is pressed.
---@param ship Entity
function PlayerMining:toggle(ship)
    local MiningSystem = require("Modules.Economy.Systems.MiningSystem")
    if ship:get(Economy.Mining) then return self:finish(ship) end
    local rock = self:rockAhead(ship)
    if not rock then return tell("No rock with ore ahead within %s", ScaleConfig:formatDistance(REACH)) end
    if not ship:get(Economy.Inventory) then ship:add(Economy.Inventory()) end
    if not ship:get(Economy.MiningLaser) then ship:add(Economy.MiningLaser()) end
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    if MiningSystem:begin(ship, rock, math.huge, MAX_RUN_S, now) then
        tell("Mining: the laser works the rock until the hold is full (R or the flight keys stop it)")
    end
end

---Ends the player's run, and tells what it took.
---@param ship Entity
function PlayerMining:finish(ship)
    if not ship:get(Economy.Mining) then return end
    local taken = require("Modules.Economy.Systems.MiningSystem"):finish(ship)
    tell("Mining stopped: %d units of ore in the hold", taken)
end

---Ends a run that has stopped by itself (the hold full, the rock empty), or that the player's flight
---keys call off; call each frame after the player's controller.
---@param ship Entity|nil
---@param takesControls boolean Whether the player's flight keys take the controls this frame
function PlayerMining:update(ship, takesControls)
    local mining = ship and ship:get(Economy.Mining)
    if not mining then return end
    if mining.done or takesControls then self:finish(ship) end
end

return PlayerMining()
