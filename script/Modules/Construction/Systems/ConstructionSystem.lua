local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local Construction = require("Modules.Construction.Components")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
local Drones = require("Modules.Drones.Components")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketMakerSystem = require("Modules.Economy.Systems.MarketMakerSystem")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")

-- Design: doc/script/construction.md

---Runs what is being built, each site every `stepS` simulated seconds: its bids for the goods it misses are posted
---again at the price of the day, goods nobody in the system makes are bought from outside, and the drones aboard
---its owner's bays in reach build the goods on hand into it. A site with everything built in is finished; one whose
---project has ended is given up (`ConstructionSites`). Runs at PreSim; with no site it only looks for one a step.
---@class ConstructionSystem
---@overload fun(self: ConstructionSystem): ConstructionSystem class internal
---@overload fun(): ConstructionSystem class external
local ConstructionSystem = Class("ConstructionSystem", function(self)
    self.profiler = QuickProfiler("ConstructionSystem", false, false)
    self.untilStep = 0
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

---@param e EventData
function ConstructionSystem:onPreSim(e)
    self.untilStep = self.untilStep - e:deltaTime()
    if self.untilStep > 0 then return end
    -- The time that has passed, whatever a long frame or a fast clock made of it.
    local dt = ConstructionConfig.stepS - self.untilStep
    self.untilStep = ConstructionConfig.stepS
    self.profiler:start()
    self:step(dt)
    self.profiler:stop()
end

---Moves every site on by `dt` simulated seconds.
---@param dt number
function ConstructionSystem:step(dt)
    local sites = {}
    for site in Registry:view(Construction.ConstructionSite) do sites[#sites + 1] = site end
    if #sites == 0 then return end
    table.sort(sites, function(a, b) return a.id < b.id end)
    local made = ConstructionSites.madeHere()
    for _, site in ipairs(sites) do self:stepSite(site, dt, made) end
end

---@param site Entity
---@param dt number
---@param made table<integer, boolean> The items the system makes
function ConstructionSystem:stepSite(site, dt, made)
    local data = site:get(Construction.ConstructionSite)
    local market = ConstructionSites.marketOf(site)
    local project = ProjectManager:dataOf(Registry:alive(data.projectId))
    if not project or not project:isOpen() or not market or not market:get(Economy.Marketplace) then
        return ConstructionSites.abandon(site)
    end
    -- Its project pays for its goods once it is planned.
    if not project.method then return end
    self:order(site, data, market, made)
    local state = ConstructionSites.stateOf(site)
    local now = MarketplaceSystem:now()
    if state.delivered > (data.delivered or 0) then data.progressAt = now end
    data.delivered = state.delivered
    data.drones = self:dronesFor(site, market)
    local built = math.min(state.delivered, data.built + data.drones * ConstructionConfig.drone.massPerS * dt)
    if built > data.built then data.built, data.progressAt = built, now end
    if #state.missing == 0 and data.built >= state.total then ConstructionSites.finish(site) end
end

---Orders the goods a site misses: a bid for each the system makes, the rest from outside at once. Prices that rose
---past its reserve are paid by its owner, as far as they can.
---@param site Entity
---@param data ConstructionSiteComponent
---@param market Entity
---@param made table<integer, boolean>
function ConstructionSystem:order(site, data, market, made)
    MarketplaceSystem:cancelOrdersOf(market, site)
    local missing = ConstructionSites.stateOf(site).missing
    if #missing == 0 then return end
    local marketplace = market:get(Economy.Marketplace)
    local cost = 0
    for _, g in ipairs(missing) do
        if made[g.item] then
            g.price = math.ceil(MarketMakerSystem:referencePrice(marketplace, g.item) * ConstructionConfig.bidFactor)
        else
            g.price = math.ceil(MarketplaceSystem:getStartPrice(g.item) * ConstructionConfig.importFactor)
        end
        cost = cost + g.count * g.price
    end
    local short = cost - AccountManager:balanceOf(site)
    if short > 0 then
        local project = Registry:alive(data.projectId)
        ProjectManager:pay(project, site, ProjectManager:fund(project, short), "projects")
    end
    local inventory, account = site:get(Economy.Inventory), AccountManager:accountOf(site)
    for _, g in ipairs(missing) do
        local count = math.min(g.count, math.floor(AccountManager:balanceOf(site) / g.price))
        if count > 0 and made[g.item] then
            MarketplaceSystem:postBid(market, site, g.item, count, g.price, ConstructionConfig.stepS * 3)
        elseif count > 0 then
            local note = { item = g.item, quantity = count }
            if AccountManager:withdraw(account, count * g.price, "purchases", note) then
                InventoryManager:add(inventory, g.item, count)
            end
        end
    end
end

---The drones that build at a site: those aboard its owner's bays in reach. A bay in a fight keeps its drones.
---@param site Entity
---@param at Entity Where it stands: itself, or the station it extends
---@return integer
function ConstructionSystem:dronesFor(site, at)
    local owner = site:get(Economy.Ownership):getOwner()
    local reach = ScaleConfig:toGameUnits(ConstructionConfig.drone.reachM, "starSystem")
    local position, count = EntityPosition.Get(at), 0
    for carrier, bay in Registry:view(Drones.DroneBay) do
        if #bay.targets == 0 and #bay.out == 0 and ProjectMethods.ownerIdOf(carrier) == owner
            and EntityPosition.Get(carrier):distance(position) <= reach then
            count = count + bay.aboard
        end
    end
    return count
end

return ConstructionSystem()
