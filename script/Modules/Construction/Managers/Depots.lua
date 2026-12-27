local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local Construction = require("Modules.Construction.Components")
local Docking = require("Modules.Docking.Components")
local Economy = require("Modules.Economy.Components")
local Physics = require("Modules.Physics.Components")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/construction.md, "The depot"

---The building depots beside the sites of new stations: where one stands, when it opens, and when it folds up again.
---A hired ship brings it and takes it away (`Contractors`). While a site has one, or waits for it, the site's own
---docks are closed.
---@class Depots
local Depots = {}

local function spawner() return require("Modules.Spawning.Systems.SpawnerSystem") end

---@param metres number
---@return number
local function units(metres)
    return ScaleConfig:toGameUnits(metres, "starSystem")
end

---@param entity Entity
---@return RigidBody
local function bodyOf(entity)
    return entity:get(Physics.RigidBody):getRigidBody()
end

---The depot a site has, open or not.
---@param site Entity
---@return Entity|nil
function Depots.of(site)
    local id = site:get(Construction.ConstructionSite).depotId
    return id and Registry:alive(id) or nil
end

---Whether ships can dock at a depot and sell there.
---@param depot Entity
---@return boolean
function Depots.isOpen(depot)
    return depot:get(Construction.Depot).open
end

---Whether a site takes nothing yet: its depot is still to come, or unfolds.
---@param site Entity
---@return boolean
function Depots.isAwaited(site)
    if site:get(Construction.ConstructionSite).awaitsDepot then return true end
    local depot = Depots.of(site)
    return depot ~= nil and not Depots.isOpen(depot)
end

-- Where ----------------------------------------------------------------------------------------------

---Where the depot of a site stands: in line with it, `gapM` off its hull or, by a large one, outside the space ships
---fly round it in (`clearRadii`). The large berths lie along the axis the two share, so a ship in one points past
---the site. Where one was destroyed its hulk stays, so the next stands on another of the four sides.
---@param site Entity
---@return Position
local function placeBy(site)
    local config, hull = ConstructionConfig.depot, bodyOf(site)
    local at, rot, lost = hull:getPos(), hull:getRot(), site:get(Construction.ConstructionSite).lostDepots or 0
    local side = lost % 2 == 0 and rot:getRight() or rot:getForward()
    local sign = lost % 4 < 2 and 1 or -1
    local radius, own = hull:getBoundingRadius(), units(config.radiusM)
    local out = sign * math.max(radius + own + units(config.gapM), config.clearRadii * radius + 2 * own)
    return Position(at.x + side.x * out, at.y + side.y * out, at.z + side.z * out)
end

---Where a hired ship stops at a depot, or at the place one is to stand: on the axis of its large berths, at the end
---nearer the ship, so far out that stopping `hired.arriveM` short of it leaves the depot room.
---@param work Entity The depot, or its site
---@param ship Entity
---@return Position
function Depots.spotFor(work, ship)
    local site = work:get(Construction.ConstructionSite)
    local depot = site and Depots.of(work) or not site and work or nil
    local hull = bodyOf(depot or work)
    local at, up = depot and hull:getPos() or placeBy(work), hull:getRot():getUp()
    local from = bodyOf(ship):getPos()
    local side = (from.x - at.x) * up.x + (from.y - at.y) * up.y + (from.z - at.z) * up.z >= 0 and 1 or -1
    local hired = ConstructionConfig.hired
    local out = side * (units(ConstructionConfig.depot.radiusM + hired.arriveM + hired.gapM)
        + bodyOf(ship):getBoundingRadius())
    return Position(at.x + up.x * out, at.y + up.y * out, at.z + up.z * out)
end

-- Coming ---------------------------------------------------------------------------------------------

---Opens or closes the docks of a site: they are for a site without a depot.
---@param site Entity
function Depots.setDocks(site)
    local data = site:get(Construction.ConstructionSite)
    site:get(Docking.DockingPorts):setOpen(not data or not (data.awaitsDepot or data.depotId))
end

---Has a site wait for a depot.
---@param site Entity
function Depots.await(site)
    site:get(Construction.ConstructionSite).awaitsDepot = true
    Depots.setDocks(site)
end

---Makes the docks of a depot fit what it is doing, and puts it into the same space as its site.
---@param depot Entity
function Depots.tie(depot)
    local data = depot:get(Construction.Depot)
    depot:get(Docking.DockingPorts):setOpen(data.open)
    local site = Registry:alive(data.siteId)
    local planet = site and TerritoryManager:planetOf(site)
    if planet then TerritoryManager:place(depot, planet) end
end

---Puts a site's depot there: it unfolds, and opens `unfoldS` later (`step`). In a task its hull is made over frames.
---@param site Entity
---@param unfolded boolean|nil It has had the time for that already
---@return Entity|nil depot Nil when the site went, or has one, by the time its hull was made
function Depots.raise(site, unfolded)
    if not Registry:hasEntity(site) then return nil end
    local ownership = site:get(Economy.Ownership)
    local handle = spawner():buildDepotHull({ position = placeBy(site), rotation = bodyOf(site):getRot(),
        owner = Registry:alive(ownership:getOwner()) }, site.id * 7919 % 2147483647)
    local data = Registry:hasEntity(site) and site:get(Construction.ConstructionSite)
    if not data or not data.awaitsDepot then
        spawner():dropHull(handle)
        return nil
    end
    local depot = spawner():spawnDepot(site, handle)
    depot:add(Construction.Depot({ siteId = site.id,
        openAt = MarketplaceSystem:now() + (unfolded and 0 or ConstructionConfig.depot.unfoldS) }))
    data.depotId, data.awaitsDepot = depot.id, nil
    Depots.setDocks(site)
    Depots.tie(depot)
    return depot
end

---@type table<integer, FrameTask> The depots whose hull is being made, by site
local raising = {}

---Has the depot of a site that waits for one unfold, its hull made over frames: its ship is there.
---@param site Entity
function Depots.unfold(site)
    if not site:get(Construction.ConstructionSite).awaitsDepot or raising[site.id] then return end
    raising[site.id] = FrameScheduler:spawn("building depot", function() Depots.raise(site) end)
end

---Waits until no depot's hull is being made (`ConstructionSites.settle`).
function Depots.settle()
    -- Others may begin or end while frames pass, so the table is looked at anew after each.
    local id, task = next(raising)
    while id do
        while not task.done do
            if FrameScheduler:inTask() then FrameScheduler:nextFrame() else FrameScheduler:finish(task) end
        end
        if raising[id] == task then raising[id] = nil end
        id, task = next(raising)
    end
end

-- Going ----------------------------------------------------------------------------------------------

---Gives a site what its depot took in: who sells there pays the market's tax to the depot.
---@param site Entity
function Depots.collect(site)
    local depot = Depots.of(site)
    local taken = depot and AccountManager:balanceOf(depot) or 0
    if taken > 0 then
        AccountManager:transfer(AccountManager:accountOf(depot), AccountManager:accountOf(site), taken, "projects")
    end
end

---A site's depot is needed no more: it closes and folds up for a ship to take away. What the player stores there goes
---to the site, if that stays.
---@param site Entity
---@param stays boolean Whether the site is still there afterwards
---@return Entity|nil depot The depot, now nobody's site's
function Depots.fold(site, stays)
    Depots.collect(site)
    local data, depot = site:get(Construction.ConstructionSite), Depots.of(site)
    data.depotId, data.awaitsDepot = nil, nil
    Depots.setDocks(site)
    if not depot then return nil end
    local own = depot:get(Construction.Depot)
    own.open, own.filled, own.foldedAt = false, 0, MarketplaceSystem:now() + ConstructionConfig.depot.unfoldS
    WorldEvents:report("SiteLost", { station = depot, to = stays and site or nil })
    -- Its other guests leave while it folds; the ship that takes it stays in its berth.
    for _, guest in ipairs(DockingSystem:shipsAt(depot)) do
        if not guest.ship:get(Construction.Contractor) then DockingSystem:undock(guest.ship) end
    end
    Depots.tie(depot)
    return depot
end

---Whether a depot has folded up, so that its ship can go with it.
---@param depot Entity
---@return boolean
function Depots.isFolded(depot)
    local at = depot:get(Construction.Depot).foldedAt
    return at ~= nil and MarketplaceSystem:now() >= at
end

---The depots that fold up, or lie folded: a ship is to take each away.
---@return Entity[]
function Depots.leftOver()
    local list = {}
    for depot, data in Registry:view(Construction.Depot) do
        if data.foldedAt then list[#list + 1] = depot end
    end
    return list
end

---A site goes on without a depot: its own docks and market take its goods.
---@param site Entity
local function part(site)
    site:get(Construction.ConstructionSite).depotId = nil
    Depots.setDocks(site)
end

---Opens a site's depot once it has unfolded.
---@param site Entity
---@return boolean opened Whether it did now
function Depots.step(site)
    if raising[site.id] and raising[site.id].done then raising[site.id] = nil end
    if not site:get(Construction.ConstructionSite).depotId then return false end
    local depot = Depots.of(site)
    if not depot then
        part(site)
        return false
    end
    local data = depot:get(Construction.Depot)
    if data.open or MarketplaceSystem:now() < data.openAt then return false end
    data.open = true
    Depots.tie(depot)
    return true
end

---Shows in the racks of a site's depot how much lies there.
---@param site Entity
---@param unbuilt number The mass of the goods there that aren't built in yet
---@param total number The mass of all its goods
function Depots.fill(site, unbuilt, total)
    local depot = Depots.of(site)
    if not depot then return end
    local full = total * ConstructionConfig.depot.fullShare
    depot:get(Construction.Depot).filled = full > 0 and math.max(0, math.min(1, unbuilt / full)) or 0
end

---The site a depot serves, unless that has ended.
---@param depot Entity
---@return Entity|nil site, ConstructionSiteComponent|nil
function Depots.siteOf(depot)
    local site = Registry:alive(depot:get(Construction.Depot).siteId)
    local data = site and site:get(Construction.ConstructionSite)
    if data and data.depotId == depot.id then return site, data end
    return nil, nil
end

---A depot was destroyed; its hulk stays (`SpawnerSystem:loseStation`). Its site waits for another.
---@param depot Entity
function Depots.lost(depot)
    local site, data = Depots.siteOf(depot)
    if site and data then
        Depots.collect(site)
        data.depotId, data.lostDepots = nil, (data.lostDepots or 0) + 1
        Depots.await(site)
    end
    WorldEvents:report("SiteLost", { station = depot, to = site })
    depot:remove(Construction.Depot)
end

return Depots
