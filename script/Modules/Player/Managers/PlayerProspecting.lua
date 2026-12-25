local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---The player's prospecting (`Config.game.mining.prospect`): the prospect key sends a pulse out from
---the ship, which sweeps out to `rangeM` in `sweepS`. Once it has, the rocks with ore it passed are
---marked on the HUD (each one's ore and what is left of it; the nearest `most` of them) for `holdS`,
---and what they hold together, each ore's share of their units, is the make-up the mining panel shows.
---It pulses again after `cooldownS`. Runs on simulated time.
---@class PlayerProspecting
---@overload fun(self: PlayerProspecting): PlayerProspecting class internal
---@overload fun(): PlayerProspecting class external
local PlayerProspecting = Class("PlayerProspecting", function(self)
    self:clear()
end)

---@class ProspectFind
---@field rock Entity
---@field itemId integer
---@field distance number Game units from where the pulse went out, at the time

---Forgets the pulse and its finds (the game ended).
function PlayerProspecting:clear()
    self.sweepAt, self.sweepFrom, self.foundAt, self.readyAt = nil, nil, nil, 0
    ---@type ProspectFind[]
    self.found = {}
    ---@type { itemId: integer, share: number }[]
    self.makeup = {}
    -- How many rocks with ore the last sweep passed (all of them, not only the marked)
    self.rocks = 0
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
    require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "prospect" })
    return true
end

---Ends a sweep that has gone out (its finds marked), and drops the finds `holdS` after. Call each
---frame.
function PlayerProspecting:update()
    local cfg = Config.game.mining.prospect
    local t = now()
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

---Marks the rocks with ore within `rangeM` of `from`, the nearest first, and works out their make-up.
---@param from Position
function PlayerProspecting:survey(from)
    local cfg = Config.game.mining.prospect
    local reach = ScaleConfig:toGameUnits(cfg.rangeM, "starSystem")
    local found, units = {}, {}
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local quantity = rock:get(Economy.Quantity)
        local left = quantity and quantity:getQuantity() or 0
        local rb = left > 0 and rock:get(Economy.Yield) and bodyOf(rock)
        if rb then
            local d = from:distance(rb:getPos()) - rb:getBoundingRadius()
            local itemId = rock:get(Economy.Item):getItem()
            if d <= reach and itemId and itemId ~= 0 then
                found[#found + 1] = { rock = rock, itemId = itemId, distance = math.max(0, d) }
                units[itemId] = (units[itemId] or 0) + left
            end
        end
    end
    table.sort(found, function(a, b) return a.distance < b.distance end)
    local rocks = #found
    for i = #found, cfg.most + 1, -1 do found[i] = nil end
    local total = 0
    for _, n in pairs(units) do total = total + n end
    local makeup = {}
    for itemId, n in pairs(units) do makeup[#makeup + 1] = { itemId = itemId, share = n / total } end
    table.sort(makeup, function(a, b) return a.share > b.share end)
    self.found, self.makeup, self.foundAt, self.rocks = found, makeup, now(), rocks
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

---The finds still marked: rocks that are there and hold ore. Each `{ rock, itemId, left, pos }`.
---@return { rock: Entity, itemId: integer, left: integer, pos: Position }[]
function PlayerProspecting:marks()
    local out = {}
    for _, find in ipairs(self.found) do
        local rock = find.rock
        local quantity = Registry:hasEntity(rock) and rock:get(Economy.Quantity)
        local left = quantity and quantity:getQuantity() or 0
        local rb = left > 0 and bodyOf(rock)
        if rb then out[#out + 1] = { rock = rock, itemId = find.itemId, left = left, pos = rb:getPos() } end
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
