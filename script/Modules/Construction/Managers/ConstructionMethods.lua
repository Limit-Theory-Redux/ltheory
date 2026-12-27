local Registry = require("Core.ECS.Registry")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local Items = require("Shared.Registries.Items")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local Construction = require("Modules.Construction.Components")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
local Depots = require("Modules.Construction.Managers.Depots")
local Contractors = require("Modules.Construction.Managers.Contractors")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")

-- Design: doc/script/construction.md

---The site a building project is for: the new station itself, or the entity an extension's goods go to.
---@param data ProjectComponent
---@return Entity|nil site, ConstructionSiteComponent|nil
local function siteOf(data)
    local site = Registry:alive(data.target.store or data.target.station)
    local building = site and site:get(Construction.ConstructionSite)
    if not building then return nil, nil end
    return site, building
end

---The items the project's open Supply sub-projects are for.
---@param data ProjectComponent
---@return table<integer, boolean>
local function onOrder(data)
    local open = {}
    for _, childId in ipairs(data.children) do
        local child = ProjectManager:dataOf(Registry:alive(childId))
        if child and child.kind == "Supply" and child:isOpen() then open[child.target.item] = true end
    end
    return open
end

-- BuildStation, ExpandStation: the site's account gets what its goods cost and bids for them
-- (`ConstructionSystem`); each one it misses is a Supply sub-project, whose haul contract pays whoever brings it;
-- the drones of the owner's stations and ships nearby build, or a hired ship's (a HireShip sub-project). The project
-- fails once nothing has come or been built for `giveUpS`. Its working capital goes to the station when it opens.
ProjectMethods.register("BuildWithDrones", {
    usable = function(data) return siteOf(data) ~= nil end,
    start = function(project, data)
        local site = siteOf(data)
        ProjectManager:pay(project, site, data.target.purchases, "projects")
        data.note = "ordering its goods"
    end,
    step = function(project, data)
        local site, building = siteOf(data)
        if not site then return ProjectManager:finish(project, "failed") end
        local now = MarketplaceSystem:now()
        if now - (building.progressAt or now) > ConstructionConfig.giveUpS then
            Log.Debug("[Construction] %s is given up: nothing came for it", tostring(site))
            return ConstructionSites.abandon(site)
        end
        local state = ConstructionSites.stateOf(site)
        local made, open, waiting = ConstructionSites.madeHere(), onOrder(data), nil
        local market = ConstructionSites.marketOf(site)
        for _, g in ipairs(state.missing) do
            waiting = waiting or Items:getDefinition(g.item).name
            if market and made[g.item] and not open[g.item] then
                local fee = math.ceil(g.count * ProjectMethods.feeCap(g.item, market.id))
                local want = 0
                for _, all in ipairs(building.goods) do if all.item == g.item then want = all.count end end
                ProjectManager:create({ kind = "Supply", ownerId = data.ownerId, parentId = project.id, budget = fee,
                    target = { station = market.id, store = market ~= site and site.id or nil, item = g.item,
                        quantity = want },
                    failIf = { "After", time = now + ConstructionConfig.supplyGiveUpS } })
            end
        end
        local _, hire = ConstructionSites.hireOf(site)
        local ship = hire and building.drones == 0 and hire.note
        data.note = string.format("%d %% built, %d %% of its goods there, %d drones%s%s",
            math.floor(100 * state.built / math.max(1, state.total)),
            math.floor(100 * state.delivered / math.max(1, state.total)), building.drones,
            waiting and ", waiting for " .. waiting or "", ship and "; " .. ship or "")
    end,
    -- The new station opens with its working capital; what its goods left over counts toward it, or goes back.
    done = function(project, data)
        if not data.target.capital then return end
        local station = Registry:alive(data.target.station)
        if not station then return end
        local left = AccountManager:balanceOf(station) - data.target.capital
        if left < 0 then
            ProjectManager:pay(project, station, -left, "projects")
        elseif left > 0 then
            AccountManager:transfer(AccountManager:accountOf(station), AccountManager:accountOf(data.ownerId), left,
                "projects")
        end
    end,
    -- A good not supplied in time is ordered again.
    keepsOnFailedChild = true,
})

-- What the ships at a new station's site have in common: they bring its depot if it waits for one, and work from there.
local function spotAtDepot(work, ship)
    local data = work:get(Construction.ConstructionSite)
    if data and not data.awaitsDepot and not data.depotId then return nil end
    return Depots.spotFor(work, ship)
end

-- A ship hired to build a site: while the site stands. It works docked, at the site's depot or at a large berth of the
-- station it extends. One that was lost is replaced unless its hirer has drones of its own in reach by then.
Contractors.Jobs.build = {
    ship = ConstructionConfig.crew.ship,
    name = "Construction Ship",
    goesOn = function(work) return work:get(Construction.ConstructionSite) ~= nil end,
    spotFor = spotAtDepot,
    step = function(work) Depots.unfold(work) end,
    hostOf = function(work, beside)
        if work:get(Construction.ConstructionSite).extends then return beside end
        local depot = Depots.of(work)
        return depot and Depots.isOpen(depot) and depot or nil
    end,
    again = function(beside, ownerId)
        local data = beside:get(Construction.ConstructionSite)
        if data and Depots.isAwaited(beside) then return true end
        local _, bays = ConstructionSites.dronesNear(ownerId, EntityPosition.Get(beside))
        return bays == 0
    end,
}

-- A ship hired to bring a site its depot, which its owner's own drones work from: until that is open.
Contractors.Jobs.depot = {
    ship = ConstructionConfig.crew.ship,
    name = "Construction Ship",
    goesOn = function(work) return work:get(Construction.ConstructionSite) ~= nil and Depots.isAwaited(work) end,
    spotFor = spotAtDepot,
    step = function(work) Depots.unfold(work) end,
    again = function() return true end,
}

-- A ship that takes a folded depot away, where the one that brought it is gone: until the depot is.
Contractors.Jobs.fetch = {
    ship = ConstructionConfig.crew.ship,
    name = "Construction Ship",
    goesOn = function(work) return work:get(Construction.Depot) ~= nil end,
    spotFor = Depots.spotFor,
    step = function(work, _, contract) Contractors.take(contract, work) end,
    again = function() return true end,
}

-- HireShip: a ship from outside comes, works and leaves (`Contractors`), paid out of the escrow as it works. One lost
-- costs what it had done, and another is sent `againS` later.
ProjectMethods.register("SendShip", {
    usable = function(data)
        local work, beside = Contractors.workOf(data)
        return work ~= nil and beside ~= nil and Contractors.Jobs[data.target.job] ~= nil
    end,
    start = function(_, data) data.note = "waiting for a ship" end,
    step = function(project, data)
        local target, job, now = data.target, Contractors.Jobs[data.target.job], MarketplaceSystem:now()
        local work, beside = Contractors.workOf(data)
        if not work or not beside or not job.goesOn(work) then
            Contractors.pay(project, true)
            return ProjectManager:finish(project, "done")
        end
        local ship, contract = Contractors.of(project)
        if ship then
            Contractors.pay(project)
            data.note = contract.state == "coming" and "its ship is on its way" or "its ship is at work"
            return
        end
        if target.sent then
            Contractors.pay(project, true)
            target.sent, target.nextAt = nil, now + ConstructionConfig.hired.againS
            data.note = "its ship was lost, another is to come"
        end
        if target.nextAt and not job.again(beside, data.ownerId) then
            return ProjectManager:finish(project, "cancelled")
        end
        if now >= (target.nextAt or 0) and Contractors.hire(project) then
            target.sent, target.nextAt, data.note = true, nil, "its ship is on its way"
        end
    end,
})
