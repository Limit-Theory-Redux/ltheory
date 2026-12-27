local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local Construction = require("Modules.Construction.Components")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
local Contractors = require("Modules.Construction.Managers.Contractors")
local Depots = require("Modules.Construction.Managers.Depots")
local LateGoods = require("Modules.Construction.Managers.LateGoods")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketMakerSystem = require("Modules.Economy.Systems.MarketMakerSystem")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")

-- Design: doc/script/construction.md

---Runs what is being built, each site every `stepS` simulated seconds: its bids for the goods it misses are posted
---again at the price of the day, goods nobody in the system makes are bought from outside, and the drones aboard
---its owner's bays in reach, or of a construction ship it hired, build the goods on hand into it. A site with
---everything built in is finished; one whose project has ended is given up (`ConstructionSites`). It moves the hired
---ships on too (`Contractors`). Runs at PreSim; with no site and no hired ship it only looks for them a step.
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
    if #sites > 0 then
        table.sort(sites, function(a, b) return a.id < b.id end)
        local made = ConstructionSites.madeHere()
        for _, site in ipairs(sites) do self:stepSite(site, dt, made) end
    end
    -- The ships after the sites, so that one whose site ended now takes its depot along.
    Contractors.step()
    self:fetchDepots()
end

---Sends a ship for each depot that is no longer needed and that no ship at work there takes along. That is part of what
---bringing it cost.
function ConstructionSystem:fetchDepots()
    for _, depot in ipairs(Depots.leftOver()) do
        if not Contractors.isTaken(depot) then
            local hire = ProjectManager:create({ kind = "HireShip", ownerId = depot:get(Economy.Ownership):getOwner(),
                target = { station = depot.id, job = "fetch", pay = 0 } })
            -- With its owner gone it is nobody's.
            if not hire then require("Modules.Spawning.Systems.SpawnerSystem"):removeDepot(depot) end
        end
    end
end

---@param site Entity
---@param dt number
---@param made table<integer, boolean> The items the system makes
function ConstructionSystem:stepSite(site, dt, made)
    local data = site:get(Construction.ConstructionSite)
    if Depots.step(site) then
        data.progressAt = MarketplaceSystem:now()
        ConstructionSites.payForDepot(site)
    end
    local market = ConstructionSites.marketOf(site)
    local project = ProjectManager:dataOf(Registry:alive(data.projectId))
    -- Until its depot is open it has no market.
    local closed = not market and not data.extends
    if not project or not project:isOpen() or not (closed or market and market:get(Economy.Marketplace)) then
        return ConstructionSites.abandon(site)
    end
    -- Its project pays for its goods once it is planned.
    if not project.method then return end
    if market then self:order(site, data, market, made) else self:mindDepot(site, data) end
    local state = ConstructionSites.stateOf(site)
    local now = MarketplaceSystem:now()
    if state.delivered > (data.delivered or 0) then data.progressAt = now end
    data.delivered = state.delivered
    local drones, hired = self:dronesFor(site, data.extends and market or site)
    data.drones = drones + hired
    if ConstructionSites.build(site, drones, dt, hired, dt) then data.progressAt = now end
    Depots.fill(site, state.delivered - data.built, state.total)
    if #state.missing == 0 and data.built >= state.total then return ConstructionSites.finish(site) end
    self:mindShip(site, data, state, now)
end

---Hires a ship to bring a site the depot it waits for, when none is hired for that (its last one was destroyed), once
---its owner can pay it.
---@param site Entity
---@param data ConstructionSiteComponent
function ConstructionSystem:mindDepot(site, data)
    if not data.awaitsDepot or ConstructionSites.bringerOf(site) then return end
    local owner, credits = Registry:alive(site:get(Economy.Ownership):getOwner()), ConstructionConfig.depot.credits
    if not owner or AccountManager:balanceOf(owner) < credits then return end
    ProjectManager:fund(Registry:alive(data.projectId), credits)
    ConstructionSites.hireShip(site, 0)
end

---Hires a construction ship for a site whose goods nobody has built for a while: its owner's drones are gone.
---@param site Entity
---@param data ConstructionSiteComponent
---@param state table `ConstructionSites.stateOf`'s, before this step
---@param now number
function ConstructionSystem:mindShip(site, data, state, now)
    if ConstructionSites.hireOf(site) or data.drones > 0 or data.built >= state.delivered then
        data.idleSince = nil
        return
    end
    data.idleSince = data.idleSince or now
    if now - data.idleSince < ConstructionConfig.crew.afterS then return end
    data.idleSince = now
    local owner = Registry:alive(site:get(Economy.Ownership):getOwner())
    local pay = ConstructionSites.crewPayOf(data.goods)
    -- For what is left to build.
    local rest = math.ceil(pay * (1 - ConstructionSites.share(site)))
    if not owner or AccountManager:balanceOf(owner) < rest then return end
    ProjectManager:fund(Registry:alive(data.projectId), rest)
    ConstructionSites.hireShip(site, pay, rest)
end

---Orders the goods a site misses: a bid for each the system makes, the rest from outside at once. Prices that rose
---past its reserve are paid by its owner, as far as they can. What it bids more for late goods (`LateGoods`) comes
---only out of what the site has over all it still has to buy, never from its owner.
---@param site Entity
---@param data ConstructionSiteComponent
---@param market Entity
---@param made table<integer, boolean>
function ConstructionSystem:order(site, data, market, made)
    MarketplaceSystem:cancelOrdersOf(market, site)
    Depots.collect(site)
    local state = ConstructionSites.stateOf(site)
    local missing = state.missing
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
    self:raiseLate(data, state, made, AccountManager:balanceOf(site) - cost)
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

---Raises the prices of the goods that keep a site waiting (`LateGoods`), out of `spare`.
---@param data ConstructionSiteComponent
---@param state table `ConstructionSites.stateOf`'s, each missing good with its usual `price`
---@param made table<integer, boolean>
---@param spare number The credits left once all of them are paid at that price
function ConstructionSystem:raiseLate(data, state, made, spare)
    local now, left = MarketplaceSystem:now(), {}
    local nearEnd = state.delivered >= ConstructionConfig.late.endShare * state.total
    for _, g in ipairs(state.missing) do left[g.item] = g end
    for _, own in ipairs(data.goods) do
        local g = left[own.item]
        if g and made[own.item] then
            LateGoods.wait(own, g.count, nearEnd, now)
            local extra = LateGoods.extra(own, g.price, spare)
            g.price, spare = g.price + extra, spare - extra * g.count
        end
    end
end

---The drones that build at a site: those aboard its owner's bays in reach, and those of the ship it hired.
---@param site Entity
---@param at Entity Where it stands: itself, or the station it extends
---@return integer drones, integer hired
function ConstructionSystem:dronesFor(site, at)
    local drones = ConstructionSites.dronesNear(site:get(Economy.Ownership):getOwner(), EntityPosition.Get(at))
    return drones, ConstructionSites.hiredAt(site)
end

return ConstructionSystem()
