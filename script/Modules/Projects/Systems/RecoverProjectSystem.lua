local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local StartPrices = require("Shared.Economy.StartPrices")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")

-- Design: doc/script/projects.md, doc/script/missions.md

---Recovery of lost cargo: when a ship's wreck is made with cargo worth at least `minValue` on board,
---the ship's owner opens a Recover project for its most valuable item, to be sold at the station the
---ship was taking it to. The wreck lies somewhere in a region round where the ship died (`areaM`
---across, centred off the wreck), which the contract names; the budget is `share` of the cargo's
---worth (at most `maxBudget` and `budgetShare` of the owner's money), paid a unit as it is sold
---there. It is given up after `giveUpS`.
---@class RecoverProjectSystem
local RecoverProjectSystem = Class("RecoverProjectSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function RecoverProjectSystem:registerVars()
    self.minValue = 400
    self.share = 0.3
    self.maxBudget = 5000
    self.budgetShare = 0.2
    self.areaM = 20e3
    self.giveUpS = 3600
end

function RecoverProjectSystem:registerEvents()
    WorldEvents:subscribe("WreckMade", function(e) self:onWreck(e.wreck, e.record) end)
end

---The most valuable item of a cargo, its units and the cargo's worth.
---@param cargo table<integer, integer>
---@return integer|nil item, integer units, number worth
local function topOf(cargo)
    local best, bestValue, units, worth = nil, -1, 0, 0
    local ids = {}
    for itemId in pairs(cargo) do ids[#ids + 1] = itemId end
    table.sort(ids)
    for _, itemId in ipairs(ids) do
        local value = (StartPrices:of(itemId) or 0) * cargo[itemId]
        worth = worth + value
        if value > bestValue then best, bestValue, units = itemId, value, cargo[itemId] end
    end
    return best, units, worth
end

---@param wreck Entity
---@param record LossRecord
function RecoverProjectSystem:onWreck(wreck, record)
    local owner, station = record.owner, record.jobTo
    if not owner or not station or not Registry:hasEntity(owner) or not Registry:hasEntity(station)
        or not station:get(Economy.Marketplace) then
        return
    end
    local item, units, worth = topOf(record.cargo or {})
    if not item or units <= 0 or worth < self.minValue then return end
    local budget = math.floor(math.min(self.maxBudget, worth * self.share, AccountManager:balanceOf(owner) * self.budgetShare))
    if budget < units then return end
    local at = require("Shared.Query.QueryKinds").positionOf(wreck)
    if not at then return end
    -- The region names where it is only roughly: its centre is off the wreck, up to half its radius.
    local radius = ScaleConfig:toGameUnits(self.areaM / 2, "starSystem")
    local rng = RNG.Create(wreck.id * 7919 + 17)
    local r, theta = radius * 0.5 * rng:getUniformRange(0, 1), rng:getUniformRange(0, 2 * math.pi)
    local now = MarketplaceSystem:now()
    ProjectManager:create({
        kind = "Recover", ownerId = owner.id, budget = budget, takers = ProjectDefs.Takers.Anyone,
        target = { wreck = wreck.id, item = item, quantity = units, station = station.id, recovered = 0,
            x = at.x + r * math.cos(theta), y = at.y, z = at.z + r * math.sin(theta), radius = radius },
        failIf = { "After", time = now + self.giveUpS },
    })
end

return RecoverProjectSystem()
