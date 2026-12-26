local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Items = require("Shared.Registries.Items")
local Recipes = require("Shared.Definitions.RecipeDefs")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local Construction = require("Modules.Construction.Components")
local Economy = require("Modules.Economy.Components")
local Celestial = require("Modules.CelestialObjects.Components")
local Physics = require("Modules.Physics.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")

-- Design: doc/script/construction.md

---Founds what is built and ends it: a new station's site, or the extension of a station, each with the
---project that pays for it, and what each becomes when it is finished or given up. `ConstructionSystem`
---runs them in between.
---@class ConstructionSites
local ConstructionSites = {}

local function spawner()
    return require("Modules.Spawning.Systems.SpawnerSystem")
end

---@class ConstructionSpec
---@field kind string|nil A `StationEconomyDefs` kind: a new station
---@field size integer|nil How many times its template's size
---@field recipes table<string, string>|nil Its owner's alternate recipes
---@field module ProductionModuleDefinition|nil A module: an extension

-- What is built, and what it costs --------------------------------------------------------------------

---The goods a building takes, in item name order: each module's kit times its size, and, for a new station, the
---frame they are mounted in.
---@param spec ConstructionSpec
---@return ConstructionGoods[]
function ConstructionSites.billOf(spec)
    local counts = {}
    local function add(item, count) counts[item.id] = (counts[item.id] or 0) + count end
    local function addKit(module, size)
        for _, part in ipairs(module.kit) do add(part.item, part.count * size) end
    end
    if spec.kind then
        local definition = StationEconomies[spec.kind]
        local km = (definition.radiusM[1] + definition.radiusM[2]) / 2 / 1000
        for _, part in ipairs(ConstructionConfig.framePerKm) do
            add(Items[part[1]][part[2]], math.ceil(part[3] * km))
        end
        local modules = ProductionModules.withAlternates(definition.modules, spec.recipes)
        for _, m in ipairs(modules) do addKit(m.module, ProductionModules.sizeAt(m, spec.size)) end
    else
        addKit(spec.module, 1)
    end
    local goods = {}
    for item, count in pairs(counts) do goods[#goods + 1] = { item = item, count = count } end
    table.sort(goods, function(a, b) return Items:getDefinition(a.item).name < Items:getDefinition(b.item).name end)
    return goods
end

---The items the system's stations make, whose sites wait for haulers to bring them; the rest comes from outside.
---@return table<integer, boolean>
function ConstructionSites.madeHere()
    local made = {}
    for _, production in Registry:iterEntities(Economy.Production) do
        for _, line in ipairs(production:getLines()) do
            for _, output in ipairs(line.recipe.outputs) do made[output.item.id] = true end
        end
    end
    return made
end

---What a building's goods cost its owner: what it bids for those made here and what the rest costs from outside
---(`purchases`, with a reserve for rising prices), and the haulers' fees (`fees`).
---@param goods ConstructionGoods[]
---@param made table<integer, boolean>|nil `madeHere`'s
---@param station Entity|nil Where the goods are hauled to; nil for a place with no station yet
---@return number purchases, number fees
function ConstructionSites.costOf(goods, made, station)
    made = made or ConstructionSites.madeHere()
    local purchases, fees = 0, 0
    for _, g in ipairs(goods) do
        local price = MarketplaceSystem:getStartPrice(g.item)
        local factor = made[g.item] and ConstructionConfig.bidFactor or ConstructionConfig.importFactor
        purchases = purchases + g.count * price * factor
        if made[g.item] then fees = fees + g.count * ProjectMethods.feeCap(g.item, station) end
    end
    return math.ceil(purchases * (1 + ConstructionConfig.reserveShare)), math.ceil(fees)
end

---The credits a building takes: its goods, their haulage, and, for a new station, the working capital it opens with.
---@param spec ConstructionSpec
---@return number total, number purchases, number fees, number capital
function ConstructionSites.budgetOf(spec)
    local purchases, fees = ConstructionSites.costOf(ConstructionSites.billOf(spec), nil, spec.station)
    local capital = spec.kind and StationEconomies[spec.kind].credits * math.max(1, spec.size or 1) or 0
    return purchases + fees + capital, purchases, fees, capital
end

-- Where ----------------------------------------------------------------------------------------------

---Whether a body `radius` large at `at` keeps its distance to the stations, sites, planets and ore fields.
---@param at Position
---@param radius number Game units
---@return boolean
function ConstructionSites.isClear(at, radius)
    local gap = ScaleConfig:toGameUnits(ConstructionConfig.clearM, "starSystem")
    local function near(entity)
        local rigid = entity:get(Physics.RigidBody)
        local body = rigid and rigid:getRigidBody()
        if not body then return false end
        return body:getPos():distance(at) < body:getBoundingRadius() + radius + gap
    end
    for _, list in ipairs({ spawner():getStations(), spawner().sites }) do
        for _, entry in ipairs(list) do
            if Registry:hasEntity(entry.entity) and near(entry.entity) then return false end
        end
    end
    for planet in Registry:view(Celestial.Planet) do
        if near(planet) then return false end
    end
    for _, field in ipairs(spawner().fields) do
        local c, half = field.centre, field.halfExtent + radius
        if math.abs(at.x - c[1]) < half and math.abs(at.y - c[2]) < half and math.abs(at.z - c[3]) < half then
            return false
        end
    end
    return true
end

---A clear place for a station of a kind beside another entity: on rings round it, the nearest first, or nil.
---@param beside Entity
---@param kind string
---@return Position|nil
function ConstructionSites.placeBeside(beside, kind)
    local centre = EntityPosition.Get(beside)
    local radius = ScaleConfig:toGameUnits(StationEconomies[kind].radiusM[2], "starSystem")
    local turn = beside.id * 0.618034 * 2 * math.pi
    for ring = 1, ConstructionConfig.placeRings do
        local distance = ScaleConfig:toGameUnits(ConstructionConfig.placeM * ring, "starSystem")
        for i = 0, 7 do
            local a = turn + i * math.pi / 4
            local at = Position(centre.x + math.cos(a) * distance, centre.y, centre.z + math.sin(a) * distance)
            if ConstructionSites.isClear(at, radius) then return at end
        end
    end
    return nil
end

-- Founding -------------------------------------------------------------------------------------------

---The buildings an owner has under way in the system.
---@param owner Entity
---@return Entity[]
function ConstructionSites.openOf(owner)
    local list = {}
    for site in Registry:view(Construction.ConstructionSite) do
        local ownership = site:get(Economy.Ownership)
        if ownership and ownership:getOwner() == owner.id then list[#list + 1] = site end
    end
    return list
end

---What keeps an owner from starting a building now, or nil: it builds one thing at a time in a system, and has
---to have all it costs.
---@param owner Entity
---@param total number
---@return string|nil why
local function hindrance(owner, total)
    if #ConstructionSites.openOf(owner) > 0 then return "building already" end
    if AccountManager:balanceOf(owner) < total then return "funds" end
    return nil
end

---@param site Entity
---@param project Entity
local function link(site, project)
    local data = site:get(Construction.ConstructionSite)
    data.projectId, data.progressAt = project.id, MarketplaceSystem:now()
end

---Founds a new station: its site stands at `position`, and a `BuildStation` project of its owner's holds what it
---costs.
---@param spec table `kind`, `position`, `owner`, and optionally `size`, `recipes` (`ConstructionSpec`) and `seed`
---@return Entity|nil site, string|nil why Why there is none: "building already", "funds" or "no room"
function ConstructionSites.found(spec)
    local total, purchases, _, capital = ConstructionSites.budgetOf(spec)
    local why = hindrance(spec.owner, total)
    if why then return nil, why end
    local radius = ScaleConfig:toGameUnits(StationEconomies[spec.kind].radiusM[2], "starSystem")
    if not ConstructionSites.isClear(spec.position, radius) then return nil, "no room" end
    local site = spawner():spawnSite({ kind = spec.kind, position = spec.position, owner = spec.owner,
        seed = spec.seed, hullShare = ConstructionConfig.siteHullShare })
    site:add(Construction.ConstructionSite({ kind = spec.kind, size = spec.size, recipes = spec.recipes,
        goods = ConstructionSites.billOf(spec) }))
    link(site, ProjectManager:create({ kind = "BuildStation", ownerId = spec.owner.id, budget = total,
        target = { station = site.id, purchases = purchases, capital = capital } }))
    return site
end

---The module an extension with a recipe would build at a station: the line it grows by a size, or none for a new
---module; `why` it can't.
---@param station Entity
---@param recipe RecipeDefinition
---@return ProductionLine|nil line, string|nil why
function ConstructionSites.lineFor(station, recipe)
    local production = station:get(Economy.Production)
    if not production then return nil, "no production" end
    for _, line in ipairs(production:getLines()) do
        if line.recipe == recipe and line.size < line.module.maxSize then return line, nil end
    end
    if #production:getLines() >= ConstructionConfig.maxModules then return nil, "full" end
    return nil, nil
end

---A recipe's key in `RecipeDefs`, which sites and saves name it by.
---@param recipe RecipeDefinition
---@return string|nil
local function keyOf(recipe)
    for key, other in pairs(Recipes) do
        if other == recipe then return key end
    end
    return nil
end

---Extends a working station by one module size of a recipe: a module that runs it a size larger, or a new one. The
---goods are bid for on the station's own market, in the name of an entity of their own.
---@param spec { station: Entity, recipe: RecipeDefinition, owner: Entity }
---@return Entity|nil site, string|nil why
function ConstructionSites.expand(spec)
    local recipe, module = spec.recipe, ProductionModules.forRecipe(spec.recipe)
    if not module then return nil, "no module runs " .. recipe.name end
    if not spec.station:get(Economy.Marketplace) then return nil, "no market" end
    local _, full = ConstructionSites.lineFor(spec.station, recipe)
    if full then return nil, full end
    local total, purchases = ConstructionSites.budgetOf({ module = module, station = spec.station })
    local why = hindrance(spec.owner, total)
    if why then return nil, why end
    local name = spec.station:get(NameComponent)
    local site = Entity.Create("Extension",
        NameComponent(string.format("%s (%s under construction)", name and name:getName() or "Station", module.name)),
        Economy.Inventory(), Economy.PlayerBankAccount(0), Economy.Ownership(spec.owner.id),
        Construction.ConstructionSite({ extends = spec.station.id, recipe = keyOf(recipe),
            goods = ConstructionSites.billOf({ module = module }) }))
    link(site, ProjectManager:create({ kind = "ExpandStation", ownerId = spec.owner.id, budget = total,
        target = { station = spec.station.id, store = site.id, recipe = keyOf(recipe), purchases = purchases } }))
    return site
end

-- While it is built -----------------------------------------------------------------------------------

---The station whose market a site's goods are bid for on: itself, or the one it extends.
---@param site Entity
---@return Entity|nil
function ConstructionSites.marketOf(site)
    local data = site:get(Construction.ConstructionSite)
    if data.extends then return Registry:alive(data.extends) end
    return site
end

---@param itemId integer
---@return number
local function massOf(itemId)
    return Items:getDefinition(itemId).mass
end

---How far a site is: the mass of the goods it takes, of those it has and of those built in, and the goods it
---still misses.
---@param site Entity
---@return { total: number, delivered: number, built: number, missing: ConstructionGoods[] }
function ConstructionSites.stateOf(site)
    local data, inventory = site:get(Construction.ConstructionSite), site:get(Economy.Inventory)
    local total, delivered, missing = 0, 0, {}
    for _, g in ipairs(data.goods) do
        local have = math.min(g.count, InventoryManager:count(inventory, g.item))
        total, delivered = total + g.count * massOf(g.item), delivered + have * massOf(g.item)
        if have < g.count then missing[#missing + 1] = { item = g.item, count = g.count - have } end
    end
    return { total = total, delivered = delivered, built = data.built, missing = missing }
end

---The share of a site that is built, 0 to 1.
---@param site Entity
---@return number
function ConstructionSites.share(site)
    local state = ConstructionSites.stateOf(site)
    return state.total > 0 and math.min(1, state.built / state.total) or 1
end

-- Ends -----------------------------------------------------------------------------------------------

---@param site Entity
local function cancelBids(site)
    local market = ConstructionSites.marketOf(site)
    if market and market:get(Economy.Marketplace) then MarketplaceSystem:cancelOrdersOf(market, site) end
end

---Gives what a site's account holds back to its owner.
---@param site Entity
function ConstructionSites.refund(site)
    cancelBids(site)
    local ownership = site:get(Economy.Ownership)
    local owner = ownership and Registry:alive(ownership:getOwner())
    local left = AccountManager:balanceOf(site)
    if owner and left > 0 then
        AccountManager:transfer(AccountManager:accountOf(site), AccountManager:accountOf(owner), left, "projects")
    end
end

---A site with all its goods built in becomes what it was for: a working station, or a larger one.
---@param site Entity
function ConstructionSites.finish(site)
    local data, inventory = site:get(Construction.ConstructionSite), site:get(Economy.Inventory)
    cancelBids(site)
    for _, g in ipairs(data.goods) do InventoryManager:remove(inventory, g.item, g.count) end
    local project = Registry:alive(data.projectId)
    local station = site
    if data.extends then
        station = Registry:alive(data.extends)
        local recipe = Recipes[data.recipe]
        local line = ConstructionSites.lineFor(station, recipe)
        if line then line.size = line.size + 1 else station:get(Economy.Production):addRecipe(recipe, 1) end
        -- What was brought over the bill is the station's.
        for itemId in pairs(inventory:getInventory()) do
            InventoryManager:add(station:get(Economy.Inventory), itemId, InventoryManager:count(inventory, itemId))
        end
        ConstructionSites.refund(site)
        Registry:destroyEntity(site)
    else
        site:remove(Construction.ConstructionSite)
        spawner():commissionSite(site, data.size, data.recipes)
    end
    local projectData = ProjectManager:dataOf(project)
    if projectData then projectData.target.built = true end
    require("Shared.Helpers.WorldEvents"):report("StationBuilt", { station = station, extension = data.extends ~= nil })
end

---The scene ends, and what is being built in it: each site's credits go back to its owner, its project is
---cancelled, and the goods lost with it are named in the log. The extensions are destroyed here; a new station's
---hull is the spawner's to take down.
function ConstructionSites.clear()
    local sites = {}
    for site in Registry:view(Construction.ConstructionSite) do sites[#sites + 1] = site end
    table.sort(sites, function(a, b) return a.id < b.id end)
    for _, site in ipairs(sites) do
        local data, inventory = site:get(Construction.ConstructionSite), site:get(Economy.Inventory)
        local units = 0
        for itemId in pairs(inventory:getInventory()) do units = units + InventoryManager:count(inventory, itemId) end
        local project = Registry:alive(data.projectId)
        local projectData = ProjectManager:dataOf(project)
        local credits = AccountManager:balanceOf(site) + (projectData and projectData.escrow or 0)
        local name = site:get(NameComponent)
        Log.Info("[Construction] %s goes with its system, %.0f %% built: %d units lost, %d credits back to its owner",
            name and name:getName() or tostring(site), 100 * ConstructionSites.share(site), units, math.floor(credits))
        ConstructionSites.refund(site)
        if projectData and projectData:isOpen() then ProjectManager:finish(project, "cancelled") end
        if data.extends then Registry:destroyEntity(site) end
    end
end

---Gives a site up: its credits go back to its owner and its project ends; an extension's goods stay with its
---station, a new station's are left drifting where it stood.
---@param site Entity
function ConstructionSites.abandon(site)
    local data, inventory = site:get(Construction.ConstructionSite), site:get(Economy.Inventory)
    ConstructionSites.refund(site)
    local project = Registry:alive(data.projectId)
    local projectData = ProjectManager:dataOf(project)
    if projectData and projectData:isOpen() then ProjectManager:finish(project, "failed") end
    local cargo = {}
    for itemId in pairs(inventory:getInventory()) do
        local count = InventoryManager:count(inventory, itemId)
        if count > 0 then cargo[itemId] = count end
    end
    if data.extends then
        local station = Registry:alive(data.extends)
        local hold = station and station:get(Economy.Inventory)
        for itemId, count in pairs(hold and cargo or {}) do InventoryManager:add(hold, itemId, count) end
        Registry:destroyEntity(site)
        return
    end
    local at = EntityPosition.Get(site)
    spawner():removeSite(site)
    local CanisterSystem = require("Modules.Salvage.Systems.CanisterSystem")
    CanisterSystem:place({ position = at, cargo = cargo, name = "Building material" })
end

return ConstructionSites
