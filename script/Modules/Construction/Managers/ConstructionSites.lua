local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Items = require("Shared.Registries.Items")
local Recipes = require("Shared.Definitions.RecipeDefs")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local StandingDefs = require("Shared.Definitions.StandingDefs")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local SaveGame = require("Core.Save.SaveGame")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local Construction = require("Modules.Construction.Components")
local Contractors = require("Modules.Construction.Managers.Contractors")
local Depots = require("Modules.Construction.Managers.Depots")
local LateGoods = require("Modules.Construction.Managers.LateGoods")
local Economy = require("Modules.Economy.Components")
local Celestial = require("Modules.CelestialObjects.Components")
local StarHeat = require("Modules.CelestialObjects.StarHeat")
local Drones = require("Modules.Drones.Components")
local Physics = require("Modules.Physics.Components")
local Travel = require("Modules.Travel.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/construction.md

---Founds what is built and ends it: a new station's site, or the extension of a station, each with the
---project that pays for it, and what each becomes when it is finished or given up. `ConstructionSystem`
---runs them in between. Every owner, the player included, builds by these rules.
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

---The kinds of station an owner can found, in name order: not a marauders' den, nor a colony's port, which its world
---founds.
---@return string[]
function ConstructionSites.kinds()
    local port = require("Modules.Colonies.Systems.ColonyPortSystem").PORT_KIND
    local list = {}
    for kind, definition in pairs(StationEconomies) do
        if not definition.fence and kind ~= port then list[#list + 1] = kind end
    end
    table.sort(list, function(a, b) return StationEconomies[a].name < StationEconomies[b].name end)
    return list
end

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
---(`purchases`, with a reserve for rising prices and for what it may bid more for late goods), and the haulers' fees
---(`fees`).
---@param goods ConstructionGoods[]
---@param made table<integer, boolean>|nil `madeHere`'s
---@param station Entity|nil Where the goods are hauled to; nil for a place with no station yet
---@return number purchases, number fees
function ConstructionSites.costOf(goods, made, station)
    made = made or ConstructionSites.madeHere()
    local purchases, fees, late = 0, 0, 0
    for _, g in ipairs(goods) do
        local price = MarketplaceSystem:getStartPrice(g.item)
        local factor = made[g.item] and ConstructionConfig.bidFactor or ConstructionConfig.importFactor
        purchases = purchases + g.count * price * factor
        if made[g.item] then
            fees = fees + g.count * ProjectMethods.feeCap(g.item, station)
            late = late + LateGoods.most(price * factor, g.count)
        end
    end
    return math.ceil(purchases * (1 + ConstructionConfig.reserveShare) + late), math.ceil(fees)
end

---The credits a building takes: its goods, their haulage, and, for a new station, the working capital it opens with.
---@param spec ConstructionSpec
---@return number total, number purchases, number fees, number capital
function ConstructionSites.budgetOf(spec)
    local purchases, fees = ConstructionSites.costOf(ConstructionSites.billOf(spec), nil, spec.station)
    local capital = spec.kind and StationEconomies[spec.kind].credits * math.max(1, spec.size or 1) or 0
    return purchases + fees + capital, purchases, fees, capital
end

---What a hired construction ship is paid for building all of a building's goods in.
---@param goods ConstructionGoods[]
---@return number
function ConstructionSites.crewPayOf(goods)
    local value = 0
    for _, g in ipairs(goods) do value = value + g.count * MarketplaceSystem:getStartPrice(g.item) end
    return math.ceil(value * ConstructionConfig.crew.share)
end

-- Who builds -----------------------------------------------------------------------------------------

---The drones of an owner's bays that would build at a place now, and how many of its bays are in reach of it. A bay in
---a fight, or that is off, keeps its drones. Those of a hired ship build at what it is hired for (`hiredAt`).
---@param ownerId integer
---@param position Position
---@return integer drones, integer bays
function ConstructionSites.dronesNear(ownerId, position)
    local reach = ScaleConfig:toGameUnits(ConstructionConfig.drone.reachM, "starSystem")
    local drones, bays = 0, 0
    for carrier, bay in Registry:view(Drones.DroneBay) do
        if ProjectMethods.ownerIdOf(carrier) == ownerId and not carrier:get(Construction.Contractor)
            and EntityPosition.Get(carrier):distance(position) <= reach then
            bays = bays + 1
            if bay.on and #bay.targets == 0 and #bay.out == 0 then drones = drones + bay.aboard end
        end
    end
    return drones, bays
end

---The open `HireShip` projects a site's own project has: one for the ship that builds, and, where another brings a
---depot, one for that.
---@param site Entity
---@return Entity[]
function ConstructionSites.hiresOf(site)
    local building = ProjectManager:dataOf(Registry:alive(site:get(Construction.ConstructionSite).projectId))
    local list = {}
    for _, childId in ipairs(building and building.children or {}) do
        local child = Registry:alive(childId)
        local data = ProjectManager:dataOf(child)
        if data and data.kind == "HireShip" and data:isOpen() then list[#list + 1] = child end
    end
    return list
end

---The `HireShip` project whose ship builds at a site, else the one whose ship only brings its depot; or nil.
---@param site Entity
---@return Entity|nil project, ProjectComponent|nil
function ConstructionSites.hireOf(site)
    local hires = ConstructionSites.hiresOf(site)
    for _, hire in ipairs(hires) do
        local data = ProjectManager:dataOf(hire)
        if data.target.job == "build" then return hire, data end
    end
    return hires[1], ProjectManager:dataOf(hires[1])
end

---The `HireShip` project whose ship brings a site's depot, until that is open; or nil.
---@param site Entity
---@return Entity|nil project, ProjectComponent|nil
function ConstructionSites.bringerOf(site)
    for _, hire in ipairs(ConstructionSites.hiresOf(site)) do
        local data = ProjectManager:dataOf(hire)
        if data.target.brings then return hire, data end
    end
    return nil, nil
end

---The ship hired for a site, on its way or there.
---@param site Entity
---@return Entity|nil ship, ContractorComponent|nil
function ConstructionSites.shipOf(site)
    local hire = ConstructionSites.hireOf(site)
    if not hire then return nil, nil end
    return Contractors.of(hire)
end

---The drones of the ship hired to build a site, while it is at work there.
---@param site Entity
---@return integer
function ConstructionSites.hiredAt(site)
    local _, order = ConstructionSites.hireOf(site)
    local ship, contract = ConstructionSites.shipOf(site)
    return ship and order.target.job == "build" and contract.state == "working" and Contractors.dronesOf(ship) or 0
end

---Hires a construction ship for a site: a `HireShip` project under the site's own. It brings the depot the site waits
---for, if it does, and builds, if it is paid for that.
---@param site Entity
---@param pay number What such a ship gets for building the whole site; 0 when the owner's drones do
---@param budget number|nil What is set aside for that out of the site's project; `pay` by default
function ConstructionSites.hireShip(site, pay, budget)
    local data = site:get(Construction.ConstructionSite)
    ProjectManager:create({ kind = "HireShip", ownerId = site:get(Economy.Ownership):getOwner(),
        parentId = data.projectId,
        budget = (budget or pay) + (data.awaitsDepot and ConstructionConfig.depot.credits or 0),
        target = { station = data.extends or site.id, store = data.extends and site.id or nil,
            job = pay > 0 and "build" or "depot", pay = pay, brings = data.awaitsDepot } })
    data.idleSince = nil
end

---Pays the ship that brought a site's depot, now that it is open.
---@param site Entity
function ConstructionSites.payForDepot(site)
    local hire, order = ConstructionSites.bringerOf(site)
    if not hire then return end
    order.target.brings = nil
    Contractors.owe(hire, ConstructionConfig.depot.credits)
    Contractors.pay(hire, true)
end

---Has the depot of a site that ends fold up and leave with the ship at work there, or with one that comes for it
---(`ConstructionSystem`).
---@param site Entity
---@param stays boolean Whether the site is still there afterwards
local function foldDepot(site, stays)
    local contract, depot = Contractors.workerAt(site), Depots.fold(site, stays)
    if depot and contract then Contractors.take(contract, depot) end
end

---Ends the hires of a site's ships, with what they have done paid.
---@param site Entity
---@param status "done"|"cancelled"
local function endHire(site, status)
    for _, hire in ipairs(ConstructionSites.hiresOf(site)) do
        Contractors.pay(hire, true)
        ProjectManager:finish(hire, status)
    end
end

---Has drones build goods on hand into a site: its owner's own for `seconds`, and a hired ship's for `hiredS`, which
---earns its pay by what it builds.
---@param site Entity
---@param drones integer
---@param seconds number
---@param hired integer
---@param hiredS number
---@return boolean built Whether anything was
function ConstructionSites.build(site, drones, seconds, hired, hiredS)
    local data, state = site:get(Construction.ConstructionSite), ConstructionSites.stateOf(site)
    local rate = ConstructionConfig.drone.massPerS
    local own = math.min(state.delivered, data.built + drones * rate * seconds)
    local built = math.min(state.delivered, own + hired * rate * hiredS)
    if built <= data.built then return false end
    local hire = built > own and ConstructionSites.hireOf(site)
    if hire then Contractors.earn(hire, (built - math.max(own, data.built)) / state.total) end
    data.built = built
    return true
end

-- Where ----------------------------------------------------------------------------------------------

---Whether a body `radius` large at `at` keeps its distance to the stations, sites, planets, moons, gates and ore
---fields.
---@param at Position
---@param radius number Game units
---@param gapM number|nil That distance in metres, `clearM` by default
---@param beside Entity|nil One it may be nearer
---@return boolean
function ConstructionSites.isClear(at, radius, gapM, beside)
    local gap = ScaleConfig:toGameUnits(gapM or ConstructionConfig.clearM, "starSystem")
    local function near(entity)
        if beside and entity.id == beside.id then return false end
        local rigid = entity:get(Physics.RigidBody)
        local body = rigid and rigid:getRigidBody()
        if not body then return false end
        return body:getPos():distance(at) < body:getBoundingRadius() + radius + gap
    end
    for _, list in ipairs({ spawner():getStations(), spawner().sites, spawner().depots }) do
        for _, entry in ipairs(list) do
            if Registry:hasEntity(entry.entity) and near(entry.entity) then return false end
        end
    end
    for _, component in ipairs({ Celestial.Planet, Celestial.Moon, Travel.Gate }) do
        for entity in Registry:view(component) do
            if near(entity) then return false end
        end
    end
    for _, field in ipairs(spawner().fields) do
        local c, half = field.centre, field.halfExtent + radius
        if math.abs(at.x - c[1]) < half and math.abs(at.y - c[2]) < half and math.abs(at.z - c[3]) < half then
            return false
        end
    end
    return true
end

---Whether a station can stand at `at` for the star's heat and the way there: no ship is warned of the heat there
---(`StarHeat`), and it is not much farther out (`ConstructionConfig.edgeShare`) than the outermost planet, gate,
---station or ore field.
---@param at Position
---@return boolean
function ConstructionSites.isWithin(at)
    local warn, centre = Config.game.starHeat.warn, nil
    for star in Registry:view(Celestial.Star) do
        local position, luminosity = EntityPosition.Get(star), star:get(Celestial.Luminosity)
        if luminosity and position:distance(at) < StarHeat.radius(warn, luminosity:getLuminosity()) then
            return false
        end
        centre = centre or position
    end
    if not centre then return true end
    local most = at:distance(centre) / (1 + ConstructionConfig.edgeShare)
    for _, component in ipairs({ Celestial.Planet, Travel.Gate }) do
        for entity in Registry:view(component) do
            if EntityPosition.Get(entity):distance(centre) >= most then return true end
        end
    end
    for _, entry in ipairs(spawner():getStations()) do
        if Registry:hasEntity(entry.entity) and EntityPosition.Get(entry.entity):distance(centre) >= most then
            return true
        end
    end
    for _, field in ipairs(spawner().fields) do
        local c = field.centre
        if Position(c[1], c[2], c[3]):distance(centre) + field.halfExtent >= most then return true end
    end
    return false
end

---Whether a new station `radius` large can stand at `at`.
---@param at Position
---@param radius number Game units
---@return boolean
local function hasRoom(at, radius)
    return ConstructionSites.isClear(at, radius) and ConstructionSites.isWithin(at)
end

---What a station is placed by: a station or a planet, or an ore or gas field (one of `SpawnerSystem.fields`).
---@alias ConstructionPlace Entity|{ centre: number[], halfExtent: number }

---@param place ConstructionPlace
---@return boolean
local function isField(place)
    return rawget(place, "halfExtent") ~= nil
end

---Where the rings round a place are: its centre, how far out the first is, and the turn of its first spot.
---@param place ConstructionPlace
---@param radius number The new station's, game units
---@return Position centre, number first, number turn
local function ringsOf(place, radius)
    if isField(place) then
        local c = place.centre
        -- Outside the field's box at its corners too.
        return Position(c[1], c[2], c[3]), place.halfExtent * math.sqrt(2) + 2 * radius
            + ScaleConfig:toGameUnits(ConstructionConfig.clearM, "starSystem"), 0
    end
    local first = ScaleConfig:toGameUnits(ConstructionConfig.placeM, "starSystem")
    if place:get(Celestial.Planet) then
        local rigid = place:get(Physics.RigidBody)
        local body = rigid and rigid:getRigidBody()
        first = math.max(first, (body and body:getBoundingRadius() or 0) * ConstructionConfig.placeRadii)
    end
    return EntityPosition.Get(place), first, place.id * 0.618034 * 2 * math.pi
end

---A clear place for a station of a kind beside a station, a planet or a field: on rings round it, the nearest
---first, or nil.
---@param beside ConstructionPlace
---@param kind string
---@return Position|nil
function ConstructionSites.placeBeside(beside, kind)
    local radius = ScaleConfig:toGameUnits(StationEconomies[kind].radiusM[2], "starSystem")
    local centre, first, turn = ringsOf(beside, radius)
    local apart = ScaleConfig:toGameUnits(ConstructionConfig.placeM, "starSystem")
    for ring = 1, ConstructionConfig.placeRings do
        local distance = first + apart * (ring - 1)
        for i = 0, 7 do
            local a = turn + i * math.pi / 4
            local at = Position(centre.x + math.cos(a) * distance, centre.y, centre.z + math.sin(a) * distance)
            if hasRoom(at, radius) then return at end
        end
    end
    return nil
end

---The planet whose space a spot is in: the nearest one it is no farther from than the outermost ring stations are
---built on round it; nil for open space.
---@param at Position
---@return Entity|nil planet
function ConstructionSites.planetAt(at)
    local best, least = nil, math.huge
    local rings = ScaleConfig:toGameUnits(ConstructionConfig.placeM, "starSystem") * (ConstructionConfig.placeRings - 1)
    for planet in Registry:view(Celestial.Planet) do
        local centre, first = ringsOf(planet, 0)
        local distance = centre:distance(at)
        -- A little over, for a spot on the ring itself.
        if distance <= (first + rings) * 1.001 and distance < least then best, least = planet, distance end
    end
    return best
end

---The realm whose space a place is in: its planet's holder, or the system's; nil for unclaimed space.
---@param place ConstructionPlace|nil
---@return Entity|nil faction
function ConstructionSites.holderOf(place)
    if not place or isField(place) then return TerritoryManager:systemGovernor() end
    if place:get(Celestial.Planet) then return TerritoryManager:governorAt(place) end
    return TerritoryManager:governorOf(place)
end

---Whether an owner may build in a realm's space, and what the permit costs it: nothing in unclaimed space or its own
---realm's, nor for marauders, who ask nobody; any other has to stand well enough with the realm
---(`ConstructionConfig.permit`). A realm the history doesn't know asks the player for no standing.
---@param owner Entity
---@param holder Entity|nil
---@return boolean allowed, number fee
function ConstructionSites.permitOf(owner, holder)
    local faction = FactionManager:factionOf(owner)
    if not holder or FactionManager:sameRealm(faction, holder) or FactionManager:isMarauders(faction) then
        return true, 0
    end
    local permit, allowed = ConstructionConfig.permit, nil
    local Reputation = require("Modules.Factions.Managers.Reputation")
    if Reputation:isPlayers(owner) then
        local _, standing, history = Reputation:levelAt(holder)
        allowed = history == nil or StandingDefs.reaches(standing, permit.level)
    else
        allowed = faction ~= nil and StandingDefs.reaches(FactionManager:relation(holder, faction), permit.level)
    end
    return allowed, permit.fee
end

-- Founding -------------------------------------------------------------------------------------------

---@class FoundingJob A new station's hull being made over frames: nothing is paid yet
---@field owner integer
---@field task FrameTask
---@field done boolean
---@field site Entity|nil
---@field why string|nil

---@type FoundingJob[]
local foundings = {}

---Waits until no new station's or depot's hull is being made and whoever founds a station has it, over frames in a
---task; outside one the rest is made now. A jump and a save call it first, so neither meets half a station.
function ConstructionSites.settle()
    Depots.settle()
    while #foundings > 0 do
        if FrameScheduler:inTask() then
            FrameScheduler:nextFrame()
        else
            FrameScheduler:finish(table.remove(foundings, 1).task)
        end
    end
end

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

---Whether an owner has a building under way: it builds one thing at a time in a system.
---@param owner Entity
---@param job FoundingJob|nil Not this one
---@return boolean
local function isBuilding(owner, job)
    for _, other in ipairs(foundings) do
        if other ~= job and other.owner == owner.id then return true end
    end
    return #ConstructionSites.openOf(owner) > 0
end

---@class ConstructionQuote What a building costs an owner, and what keeps it from starting it now
---@field goods ConstructionGoods[]
---@field purchases number What its goods cost, with the reserve
---@field fees number Their haulage
---@field capital number What a new station opens with
---@field crew number A hired construction ship's pay, 0 with a drone bay of the owner's in reach
---@field ownDrones boolean Whether a drone bay of the owner's is in reach, which builds it
---@field depot number What a ship gets for bringing a new station's depot, and taking it away again
---@field permit number Paid to the realm whose space it is in
---@field holder Entity|nil That realm
---@field total number
---@field why string|nil "building already", "permission", "no room" or "funds"

---What a building would cost an owner now: a new station (`kind`, at `position` or a clear place beside `beside`; a
---`position` without one is in the space of the planet it is at, `planetAt`), or a station's extension (`module`,
---`station`).
---@param spec { owner: Entity, kind: string|nil, size: integer|nil, recipes: table|nil, beside: ConstructionPlace|nil, position: Position|nil, module: ProductionModuleDefinition|nil, station: Entity|nil }
---@param job FoundingJob|nil The founding it is asked for, which doesn't keep itself from starting
---@return ConstructionQuote
function ConstructionSites.quote(spec, job)
    local _, purchases, fees, capital = ConstructionSites.budgetOf(spec)
    local quote = { goods = ConstructionSites.billOf(spec), purchases = purchases, fees = fees, capital = capital,
        crew = 0, ownDrones = false, depot = spec.kind and ConstructionConfig.depot.credits or 0, permit = 0 }
    local position, clear, allowed = spec.position, true, true
    if spec.kind then
        local beside = spec.beside or (position and ConstructionSites.planetAt(position))
        position = position or (beside and ConstructionSites.placeBeside(beside, spec.kind))
        clear = position ~= nil and hasRoom(position,
            ScaleConfig:toGameUnits(StationEconomies[spec.kind].radiusM[2], "starSystem"))
        quote.holder = ConstructionSites.holderOf(beside)
        allowed, quote.permit = ConstructionSites.permitOf(spec.owner, quote.holder)
    else
        position = EntityPosition.Get(spec.station)
    end
    local _, bays = 0, 1
    if position then _, bays = ConstructionSites.dronesNear(spec.owner.id, position) end
    if bays == 0 then quote.crew = ConstructionSites.crewPayOf(quote.goods) end
    quote.ownDrones = position ~= nil and bays > 0
    quote.total = purchases + fees + capital + quote.crew + quote.depot + quote.permit
    if isBuilding(spec.owner, job) then
        quote.why = "building already"
    elseif not allowed then
        quote.why = "permission"
    elseif not clear then
        quote.why = "no room"
    elseif AccountManager:balanceOf(spec.owner) < quote.total then
        quote.why = "funds"
    end
    return quote
end

---@param site Entity
---@param project Entity
local function link(site, project)
    local data = site:get(Construction.ConstructionSite)
    data.projectId, data.progressAt = project.id, MarketplaceSystem:now()
end

---Makes a new station's hull, and once it stands, all within that frame, its site, the project that pays for it, and
---the hire of the ship that brings its depot.
---Nothing is paid, and nothing is there, until then.
---@param spec table `found`'s, with its `position`
---@param job FoundingJob|nil
---@return Entity|nil site, string|nil why
local function raise(spec, job)
    local handle = spawner():buildSiteHull(spec)
    -- The frames it took may have changed what its owner can do, or taken the owner or the place.
    local beside = spec.beside
    local there = Registry:hasEntity(spec.owner) and (not beside or isField(beside) or Registry:hasEntity(beside))
    local quote = there and ConstructionSites.quote(spec, job) or { why = "gone" }
    if quote.why then
        spawner():dropHull(handle)
        return nil, quote.why
    end
    local site = spawner():spawnSite({ kind = spec.kind, owner = spec.owner,
        hullShare = ConstructionConfig.siteHullShare }, handle)
    site:add(Construction.ConstructionSite({ kind = spec.kind, size = spec.size, recipes = spec.recipes,
        goods = quote.goods }))
    local place = spec.beside
    local planet = place and not isField(place)
        and (place:get(Celestial.Planet) and place or TerritoryManager:planetOf(place)) or nil
    if planet then TerritoryManager:place(site, planet) end
    Depots.await(site)
    local project = ProjectManager:create({ kind = "BuildStation", ownerId = spec.owner.id,
        budget = quote.total - quote.permit,
        target = { station = site.id, purchases = quote.purchases, capital = quote.capital } })
    link(site, project)
    ConstructionSites.hireShip(site, quote.crew)
    if quote.permit > 0 then
        AccountManager:payUpTo(spec.owner, quote.holder, quote.permit, "permits", { project = project.id })
    end
    if spec.founded then spec.founded(site, project) end
    return site
end

---@param job FoundingJob
---@param spec table
local function run(job, spec)
    local ok, site, why = xpcall(raise, debug.traceback, spec, job)
    job.done = true
    if ok then job.site, job.why = site, why else job.why = "failed" end
    if not ok then Log.Error("[Construction] a site could not be founded: %s", tostring(site)) end
end

---Founds a new station: its site stands at `position`, or at a clear place beside `beside`, and a `BuildStation`
---project of its owner's holds what it costs. In a task its hull is made over frames; the credits are taken, and
---the site is there, only once it stands (`settle`).
---With both, `beside` says whose space it is in; with only a `position` the planet it is at does (`planetAt`).
---@param spec table `kind`, `owner`, `position` or `beside` (`ConstructionPlace`), and optionally `size`,
---`recipes` (`ConstructionSpec`), `seed` and `founded(site, project)`, called as soon as it is there
---@return Entity|nil site, string|nil why Why there is none: a quote's `why`, or "gone" when the scene or the owner went meanwhile
function ConstructionSites.found(spec)
    -- A save meets either no station or a whole one.
    while FrameScheduler:inTask() and SaveGame.saving and SaveGame.saving.holding do FrameScheduler:nextFrame() end
    if not spawner():isAttached() or not Registry:hasEntity(spec.owner) then return nil, "gone" end
    local position = spec.position or ConstructionSites.placeBeside(spec.beside, spec.kind)
    if not position then return nil, "no room" end
    local whole = {}
    for key, value in pairs(spec) do whole[key] = value end
    whole.position, whole.beside = position, spec.beside or ConstructionSites.planetAt(position)
    local why = ConstructionSites.quote(whole).why
    if why then return nil, why end
    if not FrameScheduler:inTask() then return raise(whole) end
    local job = { owner = spec.owner.id, done = false }
    foundings[#foundings + 1] = job
    job.task = FrameScheduler:spawn("station site", run, job, whole)
    while not job.done do FrameScheduler:nextFrame() end
    for i, other in ipairs(foundings) do
        if other == job then table.remove(foundings, i) break end
    end
    if job.site and not Registry:hasEntity(job.site) then return nil, "gone" end
    return job.site, job.why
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

---What a station can be extended by: a module it has a size larger, while its type allows, and, while it has room for
---more, a new module of any recipe the kinds of `kinds` run. By recipe name.
---@param station Entity
---@return { recipe: string, name: string, size: integer }[] options The recipe's key, and the size the module would have
function ConstructionSites.extensions(station)
    local seen, list = {}, {}
    local function add(recipe)
        if seen[recipe] then return end
        seen[recipe] = true
        local line, why = ConstructionSites.lineFor(station, recipe)
        if not why then
            list[#list + 1] = { recipe = keyOf(recipe), name = recipe.name, size = line and line.size + 1 or 1 }
        end
    end
    local production = station:get(Economy.Production)
    for _, line in ipairs(production and production:getLines() or {}) do add(line.recipe) end
    for _, kind in ipairs(ConstructionSites.kinds()) do
        for _, m in ipairs(StationEconomies[kind].modules) do add(m.recipe) end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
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
    local quote = ConstructionSites.quote({ module = module, station = spec.station, owner = spec.owner })
    if quote.why then return nil, quote.why end
    local name = spec.station:get(NameComponent)
    local site = Entity.Create("Extension",
        NameComponent(string.format("%s (%s under construction)", name and name:getName() or "Station", module.name)),
        Economy.Inventory(), Economy.PlayerBankAccount(0), Economy.Ownership(spec.owner.id),
        Construction.ConstructionSite({ extends = spec.station.id, recipe = keyOf(recipe), goods = quote.goods }))
    local project = ProjectManager:create({ kind = "ExpandStation", ownerId = spec.owner.id, budget = quote.total,
        target = { station = spec.station.id, store = site.id, recipe = keyOf(recipe), purchases = quote.purchases } })
    link(site, project)
    if quote.crew > 0 then ConstructionSites.hireShip(site, quote.crew) end
    return site
end

-- While it is built -----------------------------------------------------------------------------------

---The station whose market a site's goods are bid for on: the one it extends, or a new station's depot, once that is
---open. A site that has none, and waits for none, is its own market.
---@param site Entity
---@return Entity|nil
function ConstructionSites.marketOf(site)
    local data = site:get(Construction.ConstructionSite)
    if data.extends then return Registry:alive(data.extends) end
    if Depots.isAwaited(site) then return nil end
    return Depots.of(site) or site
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

---The goods that lie at a site and aren't built in yet, item id to units. The drones build in every good alike, so each
---has the same share left, in whole units.
---@param site Entity
---@return table<integer, integer>
function ConstructionSites.looseOf(site)
    local state, inventory = ConstructionSites.stateOf(site), site:get(Economy.Inventory)
    local built, loose = state.delivered > 0 and state.built / state.delivered or 0, {}
    for _, g in ipairs(site:get(Construction.ConstructionSite).goods) do
        local have = InventoryManager:count(inventory, g.item)
        local left = have - math.ceil(math.min(have, g.count) * built - 1e-6)
        if left > 0 then loose[g.item] = left end
    end
    return loose
end

---The share of a site that is built, 0 to 1.
---@param site Entity
---@return number
function ConstructionSites.share(site)
    local state = ConstructionSites.stateOf(site)
    return state.total > 0 and math.min(1, state.built / state.total) or 1
end

---The share of a building project's site that is built, 0 to 1; nil without one.
---@param project ProjectComponent
---@return number|nil
function ConstructionSites.shareOf(project)
    local site = Registry:alive(project.target.store or project.target.station)
    return site and site:get(Construction.ConstructionSite) and ConstructionSites.share(site) or nil
end

-- Ends -----------------------------------------------------------------------------------------------

---@param site Entity
local function cancelBids(site)
    local market = ConstructionSites.marketOf(site)
    if market and market:get(Economy.Marketplace) then MarketplaceSystem:cancelOrdersOf(market, site) end
end

---Gives what a site's account holds, and its depot's, back to its owner.
---@param site Entity
function ConstructionSites.refund(site)
    cancelBids(site)
    Depots.collect(site)
    local ownership = site:get(Economy.Ownership)
    local owner = ownership and Registry:alive(ownership:getOwner())
    local left = AccountManager:balanceOf(site)
    if owner and left > 0 then
        AccountManager:transfer(AccountManager:accountOf(site), AccountManager:accountOf(owner), left, "projects")
    end
end

---Whether raiders may take goods from a depot: it is open, wasn't robbed lately, and `share` of some good that lies
---there is a unit at least.
---@param depot Entity
---@param share number
---@return boolean
function ConstructionSites.canRob(depot, share)
    local data, now = depot:get(Construction.Depot), MarketplaceSystem:now()
    local site = data.open and Depots.siteOf(depot)
    if not site or (data.robbedAt and now - data.robbedAt < ConstructionConfig.depot.robbedS) then return false end
    for _, units in pairs(ConstructionSites.looseOf(site)) do
        if units * share >= 1 then return true end
    end
    return false
end

---A raider takes `share` of each good that lies at a depot, as far as its hold has room. What is built in stays.
---@param depot Entity
---@param raider Entity
---@param share number
---@return integer taken, table<integer, integer> loot Item id to units
function ConstructionSites.rob(depot, raider, share)
    local taken, loot = 0, {}
    local site, data = Depots.siteOf(depot)
    local hold = raider:get(Economy.Inventory)
    if not site or not data or not hold then return taken, loot end
    local inventory, loose = site:get(Economy.Inventory), ConstructionSites.looseOf(site)
    for _, g in ipairs(data.goods) do
        local units = math.min(math.floor((loose[g.item] or 0) * share), InventoryManager:getRoomFor(hold, g.item))
        if units > 0 and InventoryManager:remove(inventory, g.item, units) then
            InventoryManager:add(hold, g.item, units)
            taken, loot[g.item] = taken + units, units
        end
    end
    depot:get(Construction.Depot).robbedAt = MarketplaceSystem:now()
    if taken > 0 then
        WorldEvents:report("DepotRobbed", { station = depot, site = site, by = raider, units = taken })
    end
    return taken, loot
end

---Leaves goods adrift off a depot that was destroyed, a canister for each kind, in a ring round its far side.
---@param depot Entity
---@param site Entity
---@param goods { item: integer, units: integer }[]
local function setAdrift(depot, site, goods)
    local CanisterSystem = require("Modules.Salvage.Systems.CanisterSystem")
    local at, from = EntityPosition.Get(depot), EntityPosition.Get(site)
    local body = depot:get(Physics.RigidBody):getRigidBody()
    local rot, out = body:getRot(), at:distance(from)
    local radius = body:getBoundingRadius()
    local up, right = rot:getUp(), rot:getRight()
    -- Past the depot, as seen from the site: no hulk is there.
    local k = 2 * radius / math.max(out, 1e-9)
    local x, y, z = at.x + (at.x - from.x) * k, at.y + (at.y - from.y) * k, at.z + (at.z - from.z) * k
    for i, g in ipairs(goods) do
        local a = 2 * math.pi * i / #goods
        local u, r = math.cos(a) * radius, math.sin(a) * radius
        CanisterSystem:place({ position = Position(x + up.x * u + right.x * r, y + up.y * u + right.y * r,
            z + up.z * u + right.z * r), cargo = { [g.item] = g.units }, name = "Building material" })
    end
end

---A depot was destroyed. Of the goods that lay there `driftShare` is left adrift, the rest burns; what is built into the
---site stays. The site waits for another depot, which its owner pays for (`ConstructionSystem`).
---@param depot Entity
function ConstructionSites.loseDepot(depot)
    local site, data = Depots.siteOf(depot)
    if site and data then
        local inventory, loose, adrift = site:get(Economy.Inventory), ConstructionSites.looseOf(site), {}
        for _, g in ipairs(data.goods) do
            local units = loose[g.item]
            if units and InventoryManager:remove(inventory, g.item, units) then
                local left = math.floor(units * ConstructionConfig.depot.driftShare + 0.5)
                if left > 0 then adrift[#adrift + 1] = { item = g.item, units = left } end
            end
        end
        setAdrift(depot, site, adrift)
        -- The ship that brought it has no other with it.
        local hire, order = ConstructionSites.bringerOf(site)
        if hire then
            order.target.brings = nil
            if order.target.job == "depot" then ProjectManager:finish(hire, "failed") end
        end
        data.progressAt, data.delivered = MarketplaceSystem:now(), ConstructionSites.stateOf(site).delivered
        WorldEvents:report("DepotLost", { station = depot, site = site })
    end
    Depots.lost(depot)
end

---A site was destroyed: its goods burn with it, its credits go back to its owner, and its depot leaves.
---@param site Entity
function ConstructionSites.lose(site)
    ConstructionSites.refund(site)
    foldDepot(site, false)
end

---A site with all its goods built in becomes what it was for: a working station, or a larger one.
---@param site Entity
function ConstructionSites.finish(site)
    local data, inventory = site:get(Construction.ConstructionSite), site:get(Economy.Inventory)
    cancelBids(site)
    if not data.extends then foldDepot(site, true) end
    endHire(site, "done")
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
    if projectData then
        projectData.target.built = true
        -- Its project ends with it, so a new station's working capital is there from the start.
        if projectData:isOpen() then
            require("Modules.Projects.Systems.ProjectSystem"):complete(project, projectData)
        end
    end
    WorldEvents:report("StationBuilt", { station = station, extension = data.extends ~= nil })
end

---Stops what is on its way to a site for now, as it is written down with a system its owner leaves: its bids and
---haul contracts end, their credits back in its account and its project's escrow. Both are ordered again once it
---is back (`ConstructionSystem`, `BuildWithDrones`). A hired ship stays hired.
---@param site Entity
---@return Entity|nil project The open one it is built for
function ConstructionSites.pause(site)
    cancelBids(site)
    local project = Registry:alive(site:get(Construction.ConstructionSite).projectId)
    local data = ProjectManager:dataOf(project)
    if not data or not data:isOpen() then return nil end
    local kept, hired = {}, {}
    for i, hire in ipairs(ConstructionSites.hiresOf(site)) do kept[i], hired[hire.id] = hire.id, true end
    for _, childId in ipairs(data.children) do
        local child = Registry:alive(childId)
        if child and not hired[childId] then ProjectManager:finish(child, "cancelled") end
    end
    data.children = kept
    return project
end

---Makes a station or a site ready to be written down with its system (`FarAssets`): what is on its way to it stops
---(`pause`), the station's own orders and projects end and their credits come back to it, and what is being built
---there is not given up when the scene ends (`clear`).
---@param station Entity
---@return Entity[] parts What goes with it: its depot, its extensions, their projects, and the ships hired for them
---with crews
function ConstructionSites.packUp(station)
    local parts, sites = {}, {}
    if station:get(Construction.ConstructionSite) then
        sites[1] = station
    else
        if station:get(Economy.Marketplace) then MarketplaceSystem:cancelOrdersOf(station, station) end
        for _, project in ipairs(ProjectManager:openOf(station.id)) do ProjectManager:finish(project, "cancelled") end
        for site, data in Registry:view(Construction.ConstructionSite) do
            if data.extends == station.id then sites[#sites + 1], parts[#parts + 1] = site, site end
        end
    end
    for _, site in ipairs(sites) do
        parts[#parts + 1] = ConstructionSites.pause(site)
        parts[#parts + 1] = Depots.of(site)
        for _, hire in ipairs(ConstructionSites.hiresOf(site)) do
            parts[#parts + 1] = hire
            for _, part in ipairs(Contractors.partsOf(hire)) do parts[#parts + 1] = part end
        end
        site:get(Construction.ConstructionSite).kept = true
    end
    return parts
end

---Where a faction's extension goes on once its system is made anew, and the faction's stations with it: at the one
---of its kind nearest to where the extended one stood, which has room for the module.
---@param owner Entity
---@param was { kind: string, recipe: string, x: number, y: number, z: number } The station it was built at, and what the module runs
---@return Entity|nil station, boolean moved Whether it stands elsewhere
function ConstructionSites.stationFor(owner, was)
    local at, best, nearest = Position(was.x, was.y, was.z), nil, math.huge
    for _, entry in ipairs(spawner():getStations()) do
        local station = entry.entity
        local ownership = entry.kind == was.kind and Registry:hasEntity(station) and station:get(Economy.Ownership)
        if ownership and ownership:getOwner() == owner.id then
            local _, full = ConstructionSites.lineFor(station, Recipes[was.recipe])
            local d = at:distance(EntityPosition.Get(station))
            if not full and d < nearest then best, nearest = station, d end
        end
    end
    return best, nearest > ScaleConfig:toGameUnits(ConstructionConfig.hired.gapM, "starSystem")
end

---Takes up what was being built at a station or site that is back (`packUp`), `seconds` after it was written down.
---@param station Entity
---@param seconds number
function ConstructionSites.unpack(station, seconds)
    local sites = {}
    for site, data in Registry:view(Construction.ConstructionSite) do
        if site == station or data.extends == station.id then sites[#sites + 1] = site end
    end
    for _, site in ipairs(sites) do ConstructionSites.advance(site, seconds) end
end

---Moves a site on by the time its owner was away from it, `seconds`: its drones, those that built at it when the
---owner left and those of a hired ship that had the time to get there, built in what lay there; the goods the
---system makes came, once its depot was there, at a steady rate that brings a whole site's in
---`ConstructionConfig.awaySupplyS`, at the price it bids, their haulers paid; the rest came from outside at once.
---`ConstructionSystem` finishes it at its next step when that was all.
---@param site Entity
---@param seconds number
function ConstructionSites.advance(site, seconds)
    local data, inventory = site:get(Construction.ConstructionSite), site:get(Economy.Inventory)
    local project = Registry:alive(data.projectId)
    local projectData = ProjectManager:dataOf(project)
    local account = AccountManager:accountOf(site)
    data.progressAt, data.idleSince = MarketplaceSystem:now(), nil
    if seconds <= 0 or not projectData or not projectData:isOpen() then return end
    -- Its project had not paid for its goods yet: it still does, and all waits for that.
    if not projectData.method then return end
    -- Nothing came before its depot was there and open.
    local wait = 0
    if data.awaitsDepot then
        if not ConstructionSites.bringerOf(site) then return end
        wait = ConstructionConfig.hired.flightS + ConstructionConfig.depot.unfoldS
        if seconds < wait then return end
        Depots.raise(site, true)
    end
    local made = ConstructionSites.madeHere()
    local share = math.min(1, (seconds - wait) / ConstructionConfig.awaySupplyS)
    for _, g in ipairs(ConstructionSites.stateOf(site).missing) do
        local whole = 0
        for _, all in ipairs(data.goods) do if all.item == g.item then whole = all.count end end
        local start = MarketplaceSystem:getStartPrice(g.item)
        local price = math.ceil(start * (made[g.item] and ConstructionConfig.bidFactor or ConstructionConfig.importFactor))
        local count = made[g.item] and math.min(g.count, math.floor(whole * share)) or g.count
        count = math.min(count, math.floor(AccountManager:balanceOf(site) / price))
        if count > 0 and AccountManager:withdraw(account, count * price, "purchases", { item = g.item, quantity = count }) then
            InventoryManager:add(inventory, g.item, count)
            if made[g.item] then
                -- Out of what its project has over the station's working capital.
                local over = math.max(0, projectData.escrow - (projectData.target.capital or 0))
                local fee = math.ceil(count * ProjectMethods.feeCap(g.item, ConstructionSites.marketOf(site)))
                ProjectManager:spend(project, math.min(fee, over), "contractors")
            end
        end
    end
    data.delivered = ConstructionSites.stateOf(site).delivered
    local ship, contract = ConstructionSites.shipOf(site)
    local _, order = ConstructionSites.hireOf(site)
    local builds = ship and order.target.job == "build"
    local drones, hired, hiredS = data.drones, builds and Contractors.dronesOf(ship) or 0, 0
    if ship and contract.state == "working" then
        drones, hiredS = math.max(0, drones - hired), seconds
    elseif ship then
        hiredS = math.max(0, seconds - math.max(wait, ConstructionConfig.hired.flightS))
        if hiredS > 0 then Contractors.park(ship, contract) end
    end
    ConstructionSites.build(site, drones, seconds, hired, hiredS)
end

---The scene ends, and what is being built in it but the sites written down with it (`kept`): each one's credits go
---back to its owner, its project is cancelled, and the goods lost with it are named in the log. The extensions are
---destroyed here; a new station's hull is the spawner's to take down.
function ConstructionSites.clear()
    -- One whose hull is being made stands first, so it is taken down like any other.
    FrameScheduler:atOnce(ConstructionSites.settle)
    local sites, kept = {}, {}
    for site, data in Registry:view(Construction.ConstructionSite) do
        if not data.kept then sites[#sites + 1] = site elseif data.extends then kept[#kept + 1] = site end
    end
    for _, site in ipairs(kept) do Registry:destroyEntity(site) end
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
    if not data.extends then foldDepot(site, false) end
    endHire(site, "cancelled")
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
