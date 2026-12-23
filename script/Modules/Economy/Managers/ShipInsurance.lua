local Hulls = require("Shared.Registries.Hulls")
local Items = require("Shared.Registries.Items")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")

---@class (exact) ShipInsurancePolicy
---@field tier string
---@field hullId integer|nil
---@field cost number

---@class (exact) ShipInsuranceTier
---@field id string
---@field name string
---@field costRate number

---@alias ShipInsuranceSave table<string, ShipInsurancePolicy>

--- Hull cover for the player's fleet, bought at a station's Fitting tab
--- for the ship being flown. If an insured ship is destroyed, its hull is
--- replaced: a new one of the same kind waits at the station the pilot
--- comes back to (the cargo and the fittings still go to the wreck). The
--- cover is used up by the claim.
---@class (exact) ShipInsurance
---@field policies table<integer, ShipInsurancePolicy>
---@field TIERS table<string, ShipInsuranceTier>
---@field TIER_ORDER string[]
---@field hullValueOf fun(ship: PlayerShip|nil): number
local ShipInsurance = {
    ---@type table<integer, ShipInsurancePolicy>
    policies = {},
}

ShipInsurance.TIERS = {
    hull = { id = "hull", name = "Hull cover", costRate = 0.15 },
}

ShipInsurance.TIER_ORDER = { "hull" }

--- Reset all policies (new game).
function ShipInsurance:reset()
    self.policies = {}
end

--- Base market value of a ship's hull (credits).
---@param ship PlayerShip|nil
---@return number
function ShipInsurance.hullValueOf(ship)
    if not ship or not ship.hullId then return 8000 end
    local hull = Hulls:get(ship.hullId)
    local item = hull and hull.itemId and Items:getDefinition(hull.itemId)
    local price = item and item.startEquilibriumPrice
    return (price and price > 0) and price or 8000
end

--- Active policy on a ship id, or nil.
---@param shipId integer|nil
---@return ShipInsurancePolicy|nil
function ShipInsurance:policyFor(shipId)
    if not shipId then return nil end
    return self.policies[shipId] --[[@as ShipInsurancePolicy|nil]]
end

--- What cover costs for a ship.
---@param ship PlayerShip|nil
---@param tierId string
---@return number cost, ShipInsuranceTier|nil tier
function ShipInsurance:quote(ship, tierId)
    local tier = self.TIERS[tierId]
    if not ship or not tier then return 0, nil end
    return math.max(250, math.floor(self.hullValueOf(ship) * tier.costRate + 0.5)), tier
end

--- Buy cover for a ship.
---@param ship PlayerShip|nil
---@param tierId string
---@return boolean ok, string|nil reason
function ShipInsurance:buy(ship, tierId)
    if not ship then return false, "no ship" end
    local tier = self.TIERS[tierId]
    if not tier then return false, "unknown cover" end
    if self.policies[ship.id] then return false, "already covered" end
    local cost = self:quote(ship, tierId)
    if not PlayerWallet:remove(cost, "Ship insurance (" .. tier.name .. ")") then
        return false, "not enough credits"
    end
    self.policies[ship.id] = { tier = tierId, hullId = ship.hullId, cost = cost }
    return true, nil
end

--- A ship was destroyed: its cover is used up, and the hull to replace it
--- comes back (nil: it was not covered).
---@param ship PlayerShip|nil
---@return integer|nil hullId
function ShipInsurance:claim(ship)
    if not ship or not ship.id then return nil end
    local p = self.policies[ship.id]
    if not p then return nil end
    self.policies[ship.id] = nil
    return p.hullId or ship.hullId
end

--- Remove policy when a ship is scrapped or sold.
---@param shipId integer|nil
function ShipInsurance:clear(shipId)
    if shipId then self.policies[shipId] = nil end
end

---@return ShipInsuranceSave
function ShipInsurance:snapshot()
    ---@type ShipInsuranceSave
    local out = {}
    for shipId, p in pairs(self.policies) do
        out[tostring(shipId)] = { tier = p.tier, hullId = p.hullId, cost = p.cost }
    end
    return out
end

---@param data ShipInsuranceSave|nil
function ShipInsurance:restore(data)
    self:reset()
    if type(data) ~= "table" then return end
    for k, p in pairs(data) do
        local id = tonumber(k)
        if id and type(p) == "table" and self.TIERS[p.tier] then
            ---@type table<integer, ShipInsurancePolicy>
            local policies = self.policies
            local hullId = tonumber(p.hullId)
            policies[math.floor(id)] = { tier = p.tier, hullId = hullId and math.floor(hullId) or nil, cost = tonumber(p.cost) or 0 }
        end
    end
end

return ShipInsurance
