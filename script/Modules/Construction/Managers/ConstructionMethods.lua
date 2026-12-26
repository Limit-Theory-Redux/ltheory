local Registry = require("Core.ECS.Registry")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local Items = require("Shared.Registries.Items")
local Construction = require("Modules.Construction.Components")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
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
        if child and child:isOpen() then open[child.target.item] = true end
    end
    return open
end

-- BuildStation, ExpandStation: the site's account gets what its goods cost and bids for them
-- (`ConstructionSystem`); each one it misses is a Supply sub-project, whose haul contract pays whoever brings it;
-- the drones of the owner's stations and ships nearby build, or a hired ship's. The project fails once nothing has
-- come or been built for `giveUpS`. Its working capital goes to the station when it opens.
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
        for _, g in ipairs(state.missing) do
            waiting = waiting or Items:getDefinition(g.item).name
            if made[g.item] and not open[g.item] then
                local fee = math.ceil(g.count * ProjectMethods.feeCap(g.item, data.target.station))
                local want = 0
                for _, all in ipairs(building.goods) do if all.item == g.item then want = all.count end end
                ProjectManager:create({ kind = "Supply", ownerId = data.ownerId, parentId = project.id, budget = fee,
                    target = { station = data.target.station, store = data.target.store, item = g.item,
                        quantity = want },
                    failIf = { "After", time = now + ConstructionConfig.supplyGiveUpS } })
            end
        end
        local ship = ConstructionSites.shipNote(site)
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
