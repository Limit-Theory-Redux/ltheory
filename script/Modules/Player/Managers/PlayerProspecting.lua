local Registry = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local Prospecting = require("Modules.Economy.Managers.Prospecting")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")

---The player's prospecting, by the rules every ship finds ore by (`Prospecting`). The prospect key sends
---a pulse out from the ship, which sweeps out to `rangeM` in `sweepS`
---(`Config.game.mining.prospect`). Once it has, the rocks with ore it passed are marked on the HUD (the
---nearest `most` of them) for `holdS`, each with what the player knows of it: its likely ore and how
---strong its signal is, or what a scan read. It pulses again after `cooldownS`. A rock the ship points at
---from near by is scanned by itself (`scan`). What is found is kept (`RockKnowledge`). With discovery
---off everything is known, so a pulse reads the rocks as a scan does. Runs on simulated time.
---@class PlayerProspecting
---@overload fun(self: PlayerProspecting): PlayerProspecting class internal
---@overload fun(): PlayerProspecting class external
local PlayerProspecting = Class("PlayerProspecting", function(self)
    self:clear()
end)

local Player = RockKnowledge.Player

---Forgets the pulse, its finds and the scan under way (the game ended). What is known of the rocks stays.
function PlayerProspecting:clear()
    self.sweepAt, self.sweepFrom, self.foundAt, self.readyAt = nil, nil, nil, 0
    ---@type ProspectFind[]
    self.found = {}
    self.closeScan = Prospecting.newScan()
    self.steppedAt = nil
end

local function now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

local function bodyOf(entity)
    local rbc = entity and entity:get(PhysicsComponents.RigidBody)
    return rbc and rbc:getRigidBody()
end

---Sends a pulse out from the ship: true when it went (not while one sweeps, nor within `cooldownS`
---of the last).
---@param ship Entity|nil
---@return boolean
function PlayerProspecting:pulse(ship)
    local rb = bodyOf(ship)
    if not rb or self.sweepAt or now() < self.readyAt then return false end
    self.sweepAt, self.sweepFrom = now(), rb:getPos()
    return true
end

---Ends a sweep that has gone out (its finds marked), drops the finds `holdS` after, and steps the close
---scan of the rock ahead. Call each frame.
---@param ship Entity|nil
function PlayerProspecting:update(ship)
    local cfg = Config.game.mining.prospect
    local t = now()
    local dt = t - (self.steppedAt or t)
    self.steppedAt = t
    if ship and dt > 0 and Knowledge:enabled() and Prospecting.scan(self.closeScan, ship, Player, dt) then
        require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "scanRock" })
    end
    if self.sweepAt and t - self.sweepAt >= cfg.sweepS then
        self:survey(self.sweepFrom)
        self.sweepAt, self.readyAt = nil, t + cfg.cooldownS
        -- Finds show as marks; without one there is nothing to see of the pulse, and it was of no use.
        if #self.found == 0 then
            require("UI.HmGui.Views.Gameplay.InGame"):notice("No ore within reach")
        else
            require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "prospect" })
        end
    end
    if self.foundAt and t - self.foundAt > cfg.holdS then
        self.found, self.foundAt = {}, nil
    end
end

---What the player knows of a rock: what a scan would read now with discovery off, else what they learned.
---@param rock Entity
---@param key string|nil Its key, if known already
---@return RockRecord|nil
function PlayerProspecting:known(rock, key)
    if not Knowledge:enabled() then return Prospecting.reading(rock) end
    return RockKnowledge:recordOf(Player, key or RockKnowledge.keyOf(rock))
end

---Marks the rocks with ore a pulse from `from` hears, the nearest first.
---@param from Position
function PlayerProspecting:survey(from)
    local found = {}
    -- Marks stand on what is in the scene.
    for _, find in ipairs(Prospecting.pulse(from, Player)) do
        if find.rock then found[#found + 1] = find end
    end
    for i = #found, Config.game.mining.prospect.most + 1, -1 do found[i] = nil end
    self.found, self.foundAt = found, now()
end

---How far the close scan of the rock ahead has come, 0..1, and the rock; nil when none is being scanned.
---@return number|nil progress, Entity|nil rock
function PlayerProspecting:scanning()
    local progress = Prospecting.scanProgress(self.closeScan)
    if not progress then return nil, nil end
    return progress, self.closeScan.rock
end

---How far the sweep has gone out, 0..1, and its centre; nil when none sweeps.
---@return number|nil front, Position|nil from
function PlayerProspecting:sweep()
    if not self.sweepAt then return nil, nil end
    return math.min(1, (now() - self.sweepAt) / Config.game.mining.prospect.sweepS), self.sweepFrom
end

---Seconds until it can pulse again: 0 when it can.
---@return number
function PlayerProspecting:cooldown()
    return math.max(0, self.readyAt - now())
end

---@class ProspectMark
---@field rock Entity
---@field key string
---@field known RockRecord What the player knows of it
---@field pos Position

---The finds still marked: rocks that are there and hold ore.
---@return ProspectMark[]
function PlayerProspecting:marks()
    local out = {}
    for _, find in ipairs(self.found) do
        local rock = find.rock
        local quantity = Registry:hasEntity(rock) and rock:get(Economy.Quantity)
        local rb = quantity and quantity:getQuantity() > 0 and bodyOf(rock)
        local known = rb and self:known(rock, find.key)
        if known then out[#out + 1] = { rock = rock, key = find.key, known = known, pos = rb:getPos() } end
    end
    return out
end

return PlayerProspecting()
