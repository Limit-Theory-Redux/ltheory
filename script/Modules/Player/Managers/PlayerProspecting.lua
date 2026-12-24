local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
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
    ---@type { itemId: integer, share: number }[]
    self.makeup = {}
    -- How many rocks with ore the last sweep passed (all of them, not only the marked)
    self.rocks = 0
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
        local record = RockKnowledge:recordOf(Player, self.closeScan.key)
        require("UI.HmGui.Views.Gameplay.InGame"):noticef("Scanned: %s, %d units", Items:displayName(record.itemId),
            record.units)
    end
    if self.sweepAt and t - self.sweepAt >= cfg.sweepS then
        self:survey(self.sweepFrom)
        self.sweepAt, self.readyAt = nil, t + cfg.cooldownS
        require("UI.HmGui.Views.Gameplay.InGame"):notice(self:makeupText(
            string.format("Prospect: %d rocks with ore  ·  ", self.rocks), "Prospect: no ore within reach"))
    end
    if self.foundAt and t - self.foundAt > cfg.holdS then
        self.found, self.makeup, self.foundAt, self.rocks = {}, {}, nil, 0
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

---Marks the rocks with ore a pulse from `from` hears, the nearest first, and works out their make-up: how
---many of them are taken for each ore.
---@param from Position
function PlayerProspecting:survey(from)
    local found = Prospecting.pulse(from, Player)
    local rocks = #found
    local counts, makeup = {}, {}
    for _, find in ipairs(found) do
        local itemId = self:known(find.rock, find.key).itemId
        counts[itemId] = (counts[itemId] or 0) + 1
    end
    for itemId, n in pairs(counts) do makeup[#makeup + 1] = { itemId = itemId, share = n / rocks } end
    table.sort(makeup, function(a, b)
        if a.share ~= b.share then return a.share > b.share end
        return a.itemId < b.itemId
    end)
    for i = rocks, Config.game.mining.prospect.most + 1, -1 do found[i] = nil end
    self.found, self.makeup, self.foundAt, self.rocks = found, makeup, now(), rocks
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

---The finds' make-up as text, `prefix` and "Iron Ore 62% · Copper Ore 30%"; `none` without finds.
---@param prefix string
---@param none string
---@return string
function PlayerProspecting:makeupText(prefix, none)
    if #self.makeup == 0 then return none end
    local parts = {}
    for i, entry in ipairs(self.makeup) do
        if i > 4 then break end
        parts[i] = string.format("%s %d%%", Items:displayName(entry.itemId), math.floor(100 * entry.share + 0.5))
    end
    return prefix .. table.concat(parts, "  ·  ")
end

return PlayerProspecting()
