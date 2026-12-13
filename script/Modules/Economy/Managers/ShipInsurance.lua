local Hulls = require("Shared.Registries.Hulls")
local Items = require("Shared.Registries.Items")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")

--- Hull insurance policies for the player's fleet.
--- Buying Standard or Platinum cover at any station's Fitting tab insures the
--- active ship's hull value; if the ship is destroyed, the payout is credited
--- automatically to the player's wallet on death.
---@class ShipInsurance
local ShipInsurance = {
    ---@type table<integer, { tier: string, hullValue: number, payout: number, cost: number }>
    policies = {},
}

ShipInsurance.TIERS = {
    standard = { id = "standard", name = "Standard", costRate = 0.12, payoutRate = 0.65 },
    platinum = { id = "platinum", name = "Platinum", costRate = 0.22, payoutRate = 0.85 },
}

ShipInsurance.TIER_ORDER = { "standard", "platinum" }

--- Reset all policies (new game).
function ShipInsurance:reset()
    self.policies = {}
end

--- Base market value of a ship's hull (credits).
---@param ship table|nil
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
---@return table|nil
function ShipInsurance:policyFor(shipId)
    if not shipId then return nil end
    return self.policies[shipId]
end

--- Quote the premium (accounting for upgrade credit if already insured) and payout.
---@param ship table|nil
---@param tierId string
---@return number cost, number payout, table|nil tier
function ShipInsurance:quote(ship, tierId)
    local tier = self.TIERS[tierId]
    if not ship or not tier then return 0, 0, nil end
    local hv = self.hullValueOf(ship)
    local fullCost = math.max(250, math.floor(hv * tier.costRate + 0.5))
    local payout = math.floor(hv * tier.payoutRate + 0.5)
    local cur = self.policies[ship.id]
    local alreadyPaid = (cur and cur.cost) or 0
    local cost = math.max(0, fullCost - alreadyPaid)
    return cost, payout, tier
end

--- Purchase or upgrade insurance cover on a ship.
---@param ship table|nil
---@param tierId string
---@return boolean ok, string|nil reason, number payout
function ShipInsurance:buy(ship, tierId)
    if not ship then return false, "no ship", 0 end
    local tier = self.TIERS[tierId]
    if not tier then return false, "unknown tier", 0 end
    local cur = self.policies[ship.id]
    if cur and cur.tier == tierId then
        return false, "already insured at this tier", cur.payout or 0
    end
    if cur and cur.tier == "platinum" and tierId == "standard" then
        return false, "already have Platinum cover", cur.payout or 0
    end
    local cost, payout = self:quote(ship, tierId)
    if not PlayerWallet:remove(cost, "Ship insurance (" .. tier.name .. ")") then
        return false, "insufficient credits", 0
    end
    local hv = self.hullValueOf(ship)
    self.policies[ship.id] = {
        tier = tierId,
        hullValue = hv,
        payout = payout,
        cost = math.max(250, math.floor(hv * tier.costRate + 0.5)),
    }
    return true, nil, payout
end

--- Claim insurance when a ship is destroyed. Credits the wallet and clears the policy.
---@param ship table|nil
---@return number payout, string|nil tierName
function ShipInsurance:claim(ship)
    if not ship or not ship.id then return 0, nil end
    local p = self.policies[ship.id]
    if not p then return 0, nil end
    self.policies[ship.id] = nil
    local payout = p.payout or 0
    local tier = self.TIERS[p.tier]
    local tierName = tier and tier.name or p.tier
    if payout > 0 then
        PlayerWallet:add(payout, "Insurance payout (" .. tostring(tierName) .. ")")
    end
    return payout, tierName
end

--- Remove policy when a ship is scrapped or sold.
---@param shipId integer|nil
function ShipInsurance:clear(shipId)
    if shipId then self.policies[shipId] = nil end
end

---@return table
function ShipInsurance:snapshot()
    local out = {}
    for shipId, p in pairs(self.policies) do
        out[tostring(shipId)] = {
            tier = p.tier,
            hullValue = p.hullValue,
            payout = p.payout,
            cost = p.cost,
        }
    end
    return out
end

---@param data table|nil
function ShipInsurance:restore(data)
    self:reset()
    if type(data) ~= "table" then return end
    for k, p in pairs(data) do
        local id = tonumber(k)
        if id and type(p) == "table" and self.TIERS[p.tier] then
            self.policies[id] = {
                tier = p.tier,
                hullValue = tonumber(p.hullValue) or 8000,
                payout = tonumber(p.payout) or 0,
                cost = tonumber(p.cost) or 0,
            }
        end
    end
end

return ShipInsurance
