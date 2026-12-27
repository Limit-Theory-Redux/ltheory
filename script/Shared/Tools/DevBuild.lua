local Registry          = require("Core.ECS.Registry")
local Economy           = require("Modules.Economy.Components")
local Construction      = require("Modules.Construction.Components")
local AccountManager    = require("Modules.Economy.Managers.AccountManager")
local InventoryManager  = require("Modules.Economy.Managers.InventoryManager")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
local ProjectManager    = require("Modules.Projects.Managers.ProjectManager")
local HullClasses       = require("Shared.Economy.HullClasses")
local EntityPosition    = require("Shared.Helpers.EntityPosition")
local Items             = require("Shared.Registries.Items")
local DevCheats         = require("Shared.Tools.DevCheats")
local DevTools          = require("Shared.Tools.DevTools")

---What the developer tools do for building and trade: each call says what it did, for the Debug menu's lower edge.
---@class DevBuild
local DevBuild = {}

---Where a site is built: itself, or the station it extends.
---@param site Entity
---@return Entity|nil
local function placeOf(site)
    local extends = site:get(Construction.ConstructionSite).extends
    if extends then return Registry:alive(extends) end
    return site
end

---The building site nearest the player's ship: a new station's, or an extension's; and where it stands.
---@return Entity|nil site
---@return Entity|nil place
function DevBuild.nearestSite()
    local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    if not ship then return nil, nil end
    local here, best, at, bestD = EntityPosition.Get(ship), nil, nil, nil
    for site in Registry:view(Construction.ConstructionSite) do
        local place = placeOf(site)
        local d = place and here:distance(EntityPosition.Get(place))
        if d and (not bestD or d < bestD) then best, at, bestD = site, place, d end
    end
    return best, at
end

---Puts the goods the nearest site still misses into it.
---@return string
function DevBuild.deliver()
    local site, place = DevBuild.nearestSite()
    if not site or not place then return "Nothing is being built in this system" end
    local inventory, units = site:get(Economy.Inventory), 0
    for _, g in ipairs(ConstructionSites.stateOf(site).missing) do
        if InventoryManager:add(inventory, g.item, g.count) then units = units + g.count end
    end
    if units == 0 then return DevCheats.nameOf(place) .. " has all its goods" end
    return string.format("Delivered %d units to %s", units, DevCheats.nameOf(place))
end

---Finishes the nearest site, with all its goods.
---@return string
function DevBuild.finish()
    local site, place = DevBuild.nearestSite()
    if not site or not place then return "Nothing is being built in this system" end
    DevBuild.deliver()
    local data, state = site:get(Construction.ConstructionSite), ConstructionSites.stateOf(site)
    if #state.missing > 0 then return "The site doesn't take all its goods" end
    local name = DevCheats.nameOf(place)
    data.built = state.total
    ConstructionSites.finish(site)
    return "Finished " .. name
end

---The ships on order in the system, by role.
---@return string[] roles
local function orders()
    local roles = {}
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getFactions()) do
        for _, project in ipairs(ProjectManager:openOf(entry.leader.id, "BuildShip")) do
            roles[#roles + 1] = ProjectManager:dataOf(project).target.role
        end
    end
    local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
    for _, project in ipairs(player and ProjectManager:openOf(player.id, "BuildShip") or {}) do
        roles[#roles + 1] = ProjectManager:dataOf(project).target.role
    end
    return roles
end

---The first shipyard of the system.
---@return Entity|nil
local function shipyard()
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    for _, station in ipairs(spawner:getStations()) do
        if Registry:hasEntity(station.entity) and spawner:shipyardEntryOf(station.entity) then return station.entity end
    end
    return nil
end

---Gives the shipyard the hull of each ship on order: what an order waits for once it is paid.
---@return string
function DevBuild.stockHulls()
    local yard, roles = shipyard(), orders()
    if #roles == 0 then return "No ship is on order in this system" end
    if not yard then return "There is no shipyard in this system" end
    for _, role in ipairs(roles) do InventoryManager:add(yard:get(Economy.Inventory), HullClasses:itemOf(role), 1) end
    return string.format("%s has the hulls for the %d ships on order", DevCheats.nameOf(yard), #roles)
end

---The station that is the player's target, else the nearest.
---@return Entity|nil
function DevBuild.station()
    local picked = require("Modules.Player.Managers.PlayerAim"):getPicked()
    if picked and Registry:hasEntity(picked) and picked:get(Economy.Marketplace) then return picked end
    return DevTools:nearest(Economy.Marketplace)
end

---@param item ItemDefinition
---@param units integer|nil Nil: as many as fit
---@return string
function DevBuild.stock(item, units)
    local station = DevBuild.station()
    local hold = station and station:get(Economy.Inventory)
    if not station or not hold then return "There is no station with a stock here" end
    local added = math.min(units or 10000, InventoryManager:getRoomFor(hold, item.id))
    if added <= 0 or not InventoryManager:add(hold, item.id, added) then
        return Items:displayName(item.id) .. " doesn't fit there"
    end
    return string.format("%s has %d %s more", DevCheats.nameOf(station), added, Items:displayName(item.id))
end

---Takes everything out of a station's stock that no order has reserved.
---@return string
function DevBuild.empty()
    local station = DevBuild.station()
    local hold = station and station:get(Economy.Inventory)
    if not station or not hold then return "There is no station with a stock here" end
    local ids, units = {}, 0
    for id in pairs(hold:getInventory()) do ids[#ids + 1] = id end
    for _, id in ipairs(ids) do
        local count = InventoryManager:count(hold, id)
        if count > 0 and InventoryManager:remove(hold, id, count) then units = units + count end
    end
    return string.format("Took %d units out of %s", units, DevCheats.nameOf(station))
end

---@param amount integer
---@return string
function DevBuild.addMoney(amount)
    local station = DevBuild.station()
    local account = station and AccountManager:accountOf(station)
    if not station or not account then return "There is no station with an account here" end
    if not AccountManager:deposit(account, amount, "developer tools") then return "It has no account" end
    return string.format("%s has %d credits", DevCheats.nameOf(station), math.floor(AccountManager:balanceOf(station)))
end

return DevBuild
