local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local Construction = require("Modules.Construction.Components")
local Docking = require("Modules.Docking.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/construction.md, "The depot"

---The building depots beside the sites of new stations: where one stands, when it opens, and what its site does
---without it. While a site has one, the site's own docks are closed.
---@class Depots
local Depots = {}

local function spawner() return require("Modules.Spawning.Systems.SpawnerSystem") end

---The depot a site has, open or not.
---@param site Entity
---@return Entity|nil
function Depots.of(site)
    local id = site:get(Construction.ConstructionSite).depotId
    return id and Registry:alive(id) or nil
end

---@param depot Entity
---@return boolean
function Depots.isOpen(depot)
    return depot:get(Construction.Depot).open
end

---Where the depot of a site stands: in line with it, `gapM` off its hull or, by a large one, outside the space ships
---fly round it in (`clearRadii`). The large berths lie along the axis the two share, so a ship in one points past
---the site.
---@param hull RigidBody The site's
---@return Position
local function placeBy(hull)
    local config, at, side = ConstructionConfig.depot, hull:getPos(), hull:getRot():getRight()
    local site, own = hull:getBoundingRadius(), ScaleConfig:toGameUnits(config.radiusM, "starSystem")
    local out = math.max(site + own + ScaleConfig:toGameUnits(config.gapM, "starSystem"),
        config.clearRadii * site + 2 * own)
    return Position(at.x + side.x * out, at.y + side.y * out, at.z + side.z * out)
end

---Builds the hull of the depot of a site to be, over several frames in a task. `raise` puts it into use.
---@param siteHandle table The site's hull (`SpawnerSystem:buildSiteHull`)
---@param owner Entity
---@return table handle
function Depots.build(siteHandle, owner)
    local hull = siteHandle.rigidBody
    return spawner():buildDepotHull({ position = placeBy(hull), rotation = hull:getRot(), owner = owner },
        (siteHandle.seed + 7919) % 2147483647)
end

---Makes the docks of a depot and its site fit what the depot is doing, and puts it into the same space.
---@param depot Entity
function Depots.tie(depot)
    local data = depot:get(Construction.Depot)
    depot:get(Docking.DockingPorts):setOpen(data.open)
    local site = Registry:alive(data.siteId)
    if not site then return end
    site:get(Docking.DockingPorts):setOpen(false)
    local planet = TerritoryManager:planetOf(site)
    if planet then TerritoryManager:place(depot, planet) end
end

---Puts a depot beside a site: it unfolds, and opens `unfoldS` later (`step`).
---@param site Entity
---@param handle table `build`'s
---@return Entity depot
function Depots.raise(site, handle)
    local depot = spawner():spawnDepot(site, handle)
    depot:add(Construction.Depot({ siteId = site.id,
        openAt = MarketplaceSystem:now() + ConstructionConfig.depot.unfoldS }))
    site:get(Construction.ConstructionSite).depotId = depot.id
    Depots.tie(depot)
    return depot
end

---A site goes on without a depot: its own docks and market take its goods.
---@param site Entity
local function part(site)
    site:get(Construction.ConstructionSite).depotId = nil
    site:get(Docking.DockingPorts):setOpen(true)
end

---Opens a site's depot once it has unfolded.
---@param site Entity
function Depots.step(site)
    if not site:get(Construction.ConstructionSite).depotId then return end
    local depot = Depots.of(site)
    if not depot then return part(site) end
    local data = depot:get(Construction.Depot)
    if data.open or MarketplaceSystem:now() < data.openAt then return end
    data.open = true
    Depots.tie(depot)
end

---Gives a site what its depot took in: who sells there pays the market's tax to the depot.
---@param site Entity
function Depots.collect(site)
    local depot = Depots.of(site)
    local taken = depot and AccountManager:balanceOf(depot) or 0
    if taken > 0 then
        AccountManager:transfer(AccountManager:accountOf(depot), AccountManager:accountOf(site), taken, "projects")
    end
end

---Takes a site's depot out of the scene, if it has one: ships in its docks are let go, and what others store there
---goes to the site.
---@param site Entity
function Depots.takeDown(site)
    local depot = Depots.of(site)
    if not depot then return end
    Depots.collect(site)
    part(site)
    WorldEvents:report("SiteLost", { station = depot, to = site })
    spawner():removeDepot(depot)
end

---A depot was destroyed; its hulk stays (`SpawnerSystem:loseStation`).
---@param depot Entity
function Depots.lost(depot)
    local site = Registry:alive(depot:get(Construction.Depot).siteId)
    if site and site:get(Construction.ConstructionSite) then
        Depots.collect(site)
        part(site)
    else
        site = nil
    end
    WorldEvents:report("SiteLost", { station = depot, to = site })
    depot:remove(Construction.Depot)
end

return Depots
