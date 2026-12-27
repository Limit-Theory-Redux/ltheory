local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local EstimateRequest = require("Shared.Helpers.EstimateRequest")
local OrderGoals = require("Shared.Helpers.OrderGoals")
local PlanFlight = require("Shared.Helpers.PlanFlight")
local NavConfig = require("Config.Navigation.NavConfig")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local RaiderConfig = require("Config.Economy.RaiderConfig")
local JobPlanner = require("Shared.Economy.JobPlanner")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local FlightProfile = require("Modules.Constructs.Components.FlightProfileComponent")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local FlightProfileHelper = require("Shared.Helpers.FlightProfileHelper")
local TravelDriveMath = require("Shared.Helpers.TravelDriveMath")
local NavEstimate = require("Shared.Helpers.NavEstimate")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MiningSystem = require("Modules.Economy.Systems.MiningSystem")
local Prospecting = require("Modules.Economy.Managers.Prospecting")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local People = require("Modules.People.Components")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local contractFaction

-- Design: doc/script/economy.md

---Builds what NPC captains think from (`JobPlanner`): the job board's offers, the stations and rocks
---they lead to, the claims of the agents, the factions' hostilities, the navigation scene, and each
---thinking captain's ship. Flat arrays of numbers (`JobPlanner.Layout`), so the snapshot crosses to a
---worker as a payload.
---@class JobSnapshot
local JobSnapshot = {}

local L, Flag = JobPlanner.Layout, JobPlanner.Flag

-- m: the step a ship's radius is rounded up to for where its drive stops near a station, so the ships of one
-- kind share their estimates.
local HULL_STEP_M = 50

---Appends a record's fields, in the layout's order, to `flat`.
---@param flat number[]
---@param layout table
---@param fields table<string, number>
local function push(flat, layout, fields)
    local base = #flat
    for name, offset in pairs(layout) do
        if name ~= "Stride" then flat[base + offset + 1] = fields[name] or 0 end
    end
end

---The faction id of a project owner (0: none).
---@param ownerId integer
---@return integer
contractFaction = function(ownerId)
    local owner = Registry:getEntityById(ownerId)
    local faction = owner and FactionManager:factionOf(owner)
    return faction and faction.id or 0
end

---Who may take a contract the job board listed (`ProjectDefs.Takers`): its own setting, or its
---project's. The project may have ended since the board was made, its contract gone with it.
---@param contract { data: ProjectComponent }
---@return string
local function takersOf(contract)
    local terms = contract.data.contract
    return (terms and terms.takers) or contract.data.takers
end

---A ship's captain's caution trait (0..1; 0.5 without one).
---@param ship Entity
---@return number
local function cautionOf(ship)
    local captain = PeopleManager:commanderOf(ship)
    local persona = captain and captain:get(People.Person)
    return persona and persona:getTrait("caution") or 0.5
end

---The open project the agent's owner assigned it to (`EconomyAgentComponent.projectId`); 0 for none,
---or once the project has ended.
---@param agent EconomyAgentComponent
---@return integer
local function assignedProject(agent)
    local project = agent.projectId and Registry:getEntityById(agent.projectId)
    local data = project and project:get(require("Modules.Projects.Components.ProjectComponent"))
    return data and data:isOpen() and project.id or 0
end

---@param entity Entity
---@return integer 0 for none
local function factionId(entity)
    local faction = FactionManager:factionOf(entity)
    return faction and faction.id or 0
end

---A knower as a number: a faction's id, 0 for the ships of no faction, -1 for the player.
---@param knower RockKnower
---@return integer
local function knowerCode(knower)
    return knower == RockKnowledge.Player and -1 or knower
end

---The rocks each knower knows that an offer can be made for: ones still there.
---@param knowers table<integer, RockKnower> By code
---@return { knower: integer, site: RockSite, record: RockRecord }[]
local function knownRocks(knowers)
    local list, codes = {}, {}
    for code in pairs(knowers) do codes[#codes + 1] = code end
    table.sort(codes)
    for _, code in ipairs(codes) do
        local records, keys = Prospecting.knownTo(knowers[code]), {}
        for key in pairs(records) do keys[#keys + 1] = key end
        table.sort(keys)
        for _, key in ipairs(keys) do
            local site = Prospecting.siteOf(key)
            if site then list[#list + 1] = { knower = code, site = site, record = records[key] } end
        end
    end
    return list
end

---Where a ship stops at the entity and how big it is. The board is the same for every captain, so
---the stop is a freighter's (the economy's hauler) without a hull of its own.
---@param entity Entity
---@return table fields X, Y, Z, Safe, Arrival, Radius
local function placeOf(entity)
    local goal = OrderGoals.moveTo(entity, nil, 0, FlightProfileRegistry:get(Enums.FlightProfile.Freighter))
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    return {
        Id = entity.id, X = goal.targetPos.x, Y = goal.targetPos.y, Z = goal.targetPos.z,
        Safe = goal.safeRange or 0, Arrival = goal.arrivalRadius or 0, Radius = body and body:getBoundingRadius() or 0,
    }
end

---Where a ship stops at a rock to mine it and how big it is.
---@param site RockSite
---@param gapM number How far off its hull a miner stops at a belt's or ring's rock (metres)
---@return table fields X, Y, Z, Safe, Arrival, Radius
local function rockPlace(site, gapM)
    if site.rock then return placeOf(site.rock) end
    local at = AsteroidFieldSystem.rockPosition(site.field, site.index)
    local radius = AsteroidFieldSystem.rockOf(site.field, site.index).scale
    local profile, gap = FlightProfileRegistry:get(Enums.FlightProfile.Freighter), ScaleConfig:toGameUnits(gapM, "starSystem")
    return { Id = site.id, X = at.x, Y = at.y, Z = at.z, Safe = PlanFlight.standOff(radius, 0, profile, gap),
        Arrival = PlanFlight.arrivalRadius(radius, 0, profile, gap), Radius = radius }
end

---The snapshot for the captains of `ships`. Run as a `FrameScheduler` task it yields between its
---parts, so it may span frames: what is gone by the time it gets there is left out.
---@param ships { ship: Entity, agent: EconomyAgentComponent }[]
---@param board JobBoardSystem
---@param claims table<string, number> The agents' claims now
---@param params table The planner's numbers (`now`, `dockOverheadS`, `minProfit`, `miningRunS`...)
---@return table snapshot
function JobSnapshot.build(ships, board, claims, params)
    local s = EstimateRequest.scene(nil)
    s.params = params
    params.detourFactor = NavConfig.estimateDetourFactor
    -- A jump out of the drive (`NavEstimate`): every ship plans from a standing start.
    params.driveCharge = Config.game.travelDrive.chargeRequired
    s.claims = claims
    -- The player, and whether any thinking ship is theirs: only then are the stations that turn the
    -- player away looked up (`Reputation:refusal`, once a station a snapshot).
    local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
    local playerFleet = false
    if player then
        for _, entry in ipairs(ships) do
            if Registry:hasEntity(entry.ship) and ProjectMethods.ownerIdOf(entry.ship) == player.id then
                playerFleet = true
                break
            end
        end
    end
    params.bigShipM = require("Modules.Docking.Systems.DockingSystem").berthShipM

    -- The stations of the markets, and the rocks of the mining offers.
    local stations, seenStation = {}, {}
    local function addStation(entity)
        if seenStation[entity.id] or not Registry:hasEntity(entity) then return end
        seenStation[entity.id] = true
        local place = placeOf(entity)
        place.Faction = factionId(entity)
        local docking = require("Modules.Docking.Systems.DockingSystem")
        place.Ports = docking:countPorts(entity)
        place.Berths, place.FreeBerth = docking:bigReach(entity)
        place.Open = entity:get(Economy.Fence) and 1 or 0
        place.Refuses = playerFleet and require("Modules.Factions.Managers.Reputation"):refusal(entity) and 1 or 0
        push(stations, L.Station, place)
    end
    for entity in Registry:view(Economy.Marketplace) do
        local rbCmp = entity:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then addStation(entity) end
    end
    -- Industry ships that take ore from feeding miners (the job board lists them as its buyers): places
    -- like stations, with no port, where the ore is handed over in space.
    for _, list in pairs(board.bids or {}) do
        for _, bid in ipairs(list) do
            if bid.feed then addStation(bid.station) end
        end
    end
    s.stations = stations
    FrameScheduler:checkpoint()

    local items, masses = {}, {}
    local function addItem(itemId)
        if items[itemId] then return end
        items[itemId] = true
        local definition = Items:getDefinition(itemId)
        push(masses, L.ItemMass, { Item = itemId, Mass = definition and definition.mass or 1 })
    end

    local bids = {}
    for itemId, list in pairs(board.bids or {}) do
        addItem(itemId)
        for _, bid in ipairs(list) do
            if Registry:hasEntity(bid.station) then
                push(bids, L.Bid, { Station = bid.station.id, Item = itemId, Price = bid.price, Demand = bid.demand })
            end
        end
    end
    s.bids = bids

    -- What industry ships refine on board, by ore (`OnboardRecipes`), a unit of ore's seconds on one line.
    local refines = {}
    local recipes = require("Shared.Economy.OnboardRecipes").all()
    local ores = {}
    for ore in pairs(recipes) do ores[#ores + 1] = ore end
    table.sort(ores)
    for _, ore in ipairs(ores) do
        local recipe = recipes[ore]
        addItem(ore)
        addItem(recipe.output)
        push(refines, L.Refine, { Ore = ore, Output = recipe.output, Ratio = recipe.ratio, Seconds = recipe.seconds })
    end
    s.refines = refines
    FrameScheduler:checkpoint()

    -- A contract the player's ships may not take, short of the standing it calls for: marked only when
    -- a thinking ship is theirs.
    local Reputation = require("Modules.Factions.Managers.Reputation")
    local function barred(contract)
        return (playerFleet and contract and not Reputation:mayServe(contract.data)) and 1 or 0
    end

    local trades = {}
    for _, offer in ipairs(board:getTrades()) do
        if Registry:hasEntity(offer.source) and Registry:hasEntity(offer.destination) then
            addItem(offer.itemId)
            local contract = offer.contract
            local ownerFaction = contract and contractFaction(contract.data.ownerId) or 0
            push(trades, L.Trade, { Source = offer.source.id, Destination = offer.destination.id, Item = offer.itemId,
                Buy = offer.buyPrice, Sell = offer.sellPrice, Supply = offer.supply, Demand = offer.demand,
                ContractFee = contract and contract.fee or 0,
                Takers = contract and ProjectMethods.TakerCodes[takersOf(contract)] or 0,
                ContractOwner = contract and contract.data.ownerId or 0, ContractFaction = ownerFaction,
                Project = contract and contract.project.id or 0, Barred = barred(contract) })
        end
    end
    s.trades = trades
    FrameScheduler:checkpoint()

    -- Mining: what the thinking captains' sides know of the rocks, and each rock's ore, as known, to the
    -- stations the job board lists for that ore.
    local knowers = {}
    for _, entry in ipairs(ships) do
        if Registry:hasEntity(entry.ship) and entry.ship:get(Economy.MiningLaser) then
            local knower = Prospecting.knowerOf(entry.ship)
            knowers[knowerCode(knower)] = knower
        end
    end
    local buyers = {}
    for itemId, list in pairs(next(knowers) and board:getOreBuyers() or {}) do
        for _, buyer in ipairs(list) do
            if Registry:hasEntity(buyer.station) then
                buyers[itemId] = buyers[itemId] or {}
                table.insert(buyers[itemId], buyer)
            end
        end
    end
    local mining, rocks, known, search, seenRock, offered = {}, {}, {}, {}, {}, {}
    ---@param site RockSite
    local function addRock(site)
        if seenRock[site.id] then return end
        seenRock[site.id] = true
        push(rocks, L.Rock, rockPlace(site, params.mineGapM))
    end
    for _, find in ipairs(knownRocks(knowers)) do
        local site, itemId = find.site, find.record.itemId
        if buyers[itemId] then
            addItem(itemId)
            addRock(site)
            push(known, L.Known, { Knower = find.knower, Rock = site.id, Item = itemId,
                Left = Prospecting.expectedUnits(find.record, site),
                Scanned = find.record.level >= RockKnowledge.Level.Scanned and 1 or 0 })
            local key = site.id .. ":" .. itemId
            for _, offer in ipairs(offered[key] and {} or buyers[itemId]) do
                local contract = offer.contract
                push(mining, L.Mining, { Rock = site.id, Station = offer.station.id, Item = itemId,
                    Sell = offer.sellPrice, Demand = offer.demand, UseRate = offer.useRate or 0,
                    ContractFee = contract and contract.fee or 0,
                    Takers = contract and ProjectMethods.TakerCodes[takersOf(contract)] or 0,
                    ContractOwner = contract and contract.data.ownerId or 0,
                    ContractFaction = contract and contractFaction(contract.data.ownerId) or 0,
                    Project = contract and contract.project.id or 0 })
            end
            offered[key] = true
        end
    end
    -- Where they could look for more: over the ore fields, and at the belts' and rings' rocks; for any captain, and
    -- for those assigned to a project that wants the ore.
    local wantedBy = {}
    for itemId, offers in pairs(buyers) do
        local seen = { [0] = true }
        wantedBy[itemId] = { 0 }
        for _, offer in ipairs(offers) do
            local project = offer.contract and offer.contract.project.id or 0
            if not seen[project] then
                seen[project] = true
                table.insert(wantedBy[itemId], project)
            end
        end
    end
    for code, places in pairs(next(knowers) and Prospecting.searchPlaces(knowers) or {}) do
        for _, place in ipairs(places) do
            if buyers[place.itemId] then
                addItem(place.itemId)
                if place.site then
                    addRock(place.site)
                elseif not seenRock[place.id] then
                    seenRock[place.id] = true
                    push(rocks, L.Rock, { Id = place.id, X = place.pos.x, Y = place.pos.y, Z = place.pos.z, Safe = 0,
                        Arrival = NavConfig.pointArrival(), Radius = 0 })
                end
                for _, project in ipairs(wantedBy[place.itemId]) do
                    push(search, L.Search, { Knower = code, Place = place.id, Item = place.itemId, Project = project })
                end
            end
        end
    end
    s.known, s.search = known, search
    local prospect = Config.game.mining.prospect
    params.sureOre, params.searchShare, params.scanS = prospect.sureOre, prospect.searchShare, prospect.scan.holdS
    -- Wrecks with scrap: places among the rocks (where they drift now), and their salvage offers.
    local salvage = {}
    for _, offer in ipairs(board.getSalvage and board:getSalvage() or {}) do
        local virtual = Registry:hasEntity(offer.wreck) and offer.wreck:get(require("Modules.Presence").Components.VirtualBody)
        if virtual and Registry:hasEntity(offer.station) then
            addItem(offer.itemId)
            if not seenRock[offer.wreck.id] then
                seenRock[offer.wreck.id] = true
                local at = virtual:getPosition()
                push(rocks, L.Rock, { Id = offer.wreck.id, X = at.x, Y = at.y, Z = at.z, Safe = 0,
                    Arrival = NavConfig.pointArrival(), Radius = 0 })
            end
            push(salvage, L.Salvage, { Wreck = offer.wreck.id, Station = offer.station.id, Item = offer.itemId,
                Sell = offer.sellPrice, Left = offer.left, Demand = offer.demand })
        end
    end
    s.mining, s.rocks, s.salvage = mining, rocks, salvage
    FrameScheduler:checkpoint()

    local patrols = {}
    for _, offer in ipairs(board:getPatrols()) do
        if Registry:hasEntity(offer.station) then
            local data = offer.contract.data
            push(patrols, L.Patrol, { Station = offer.station.id, Payout = offer.payout, Duration = offer.duration,
                Slots = offer.slots, Takers = ProjectMethods.TakerCodes[takersOf(offer.contract)] or 0, Owner = data.ownerId,
                Faction = contractFaction(data.ownerId), Project = offer.contract.project.id,
                Barred = barred(offer.contract) })
        end
    end
    s.patrols = patrols
    FrameScheduler:checkpoint()

    -- Security beyond the stations: each hotspot a place among the rocks, at its centre.
    local sweeps = {}
    -- An escort: the ship to escort a place among the rocks, where it flies now (Defense 2; 3 for a ship
    -- under attack, to be rescued).
    for _, offer in ipairs(board.getSweeps and board:getSweeps() or {}) do
        local ward = offer.ward
        if ward and Registry:hasEntity(ward) and not seenRock[ward.id] then
            seenRock[ward.id] = true
            local at = EntityPosition.Get(ward)
            push(rocks, L.Rock, { Id = ward.id, X = at.x, Y = at.y, Z = at.z, Safe = 0,
                Arrival = NavConfig.pointArrival(), Radius = 0 })
            local data = offer.contract.data
            push(sweeps, L.Sweep, { Spot = ward.id, Faction = offer.faction and offer.faction.id or 0,
                Payout = offer.payout, Duration = offer.duration, Slots = offer.slots,
                Defense = offer.rescue and 3 or 2,
                Takers = ProjectMethods.TakerCodes[takersOf(offer.contract)] or 0, Owner = data.ownerId,
                Project = offer.contract.project.id, Barred = barred(offer.contract) })
        end
    end
    for _, offer in ipairs(board.getSweeps and board:getSweeps() or {}) do
        local spot = offer.spot
        if spot and Registry:hasEntity(offer.faction) and not seenRock[spot.id] then
            seenRock[spot.id] = true
            push(rocks, L.Rock, { Id = spot.id, X = spot.x, Y = spot.y, Z = spot.z, Safe = 0,
                Arrival = NavConfig.pointArrival(), Radius = 0 })
            local data = offer.contract.data
            push(sweeps, L.Sweep, { Spot = spot.id, Faction = offer.faction.id, Payout = offer.payout,
                Duration = offer.duration, Slots = offer.slots, Defense = offer.defense and 1 or 0,
                Takers = ProjectMethods.TakerCodes[takersOf(offer.contract)] or 0, Owner = data.ownerId,
                Project = offer.contract.project.id, Barred = barred(offer.contract) })
        end
    end
    s.sweeps = sweeps
    FrameScheduler:checkpoint()

    -- The danger hotspots, which captains weigh along their routes.
    local danger = {}
    local threats = require("Modules.Factions.Systems.ThreatSystem")
    for _, spot in ipairs(threats:getHotspots()) do
        push(danger, L.Danger, { X = spot.x, Y = spot.y, Z = spot.z, Danger = spot.danger })
    end
    s.danger, params.dangerRadius = danger, threats.hotspotRadius

    -- The ion storms, which captains weigh along their routes as they do danger.
    local storms = {}
    local weather = require("Modules.Weather.Systems.WeatherSystem")
    for _, storm in ipairs(weather:getStorms()) do
        local sev = storm.storm.strength * storm.storm.severity
        if sev > 0 then
            push(storms, L.Storm, { X = storm.x, Y = storm.y, Z = storm.z, Radius = storm.storm.radius, Severity = sev })
        end
    end
    s.storms, params.stormRisk = storms, Config.game.weather.risk

    -- The factions: hostile pairs, the marauders and their prey.
    local hostile, marauders, victims = {}, {}, {}
    local factions = FactionManager:all()
    for i, a in ipairs(factions) do
        for j = i + 1, #factions do
            if FactionManager:isHostile(a, factions[j]) then push(hostile, L.Hostile, { A = a.id, B = factions[j].id }) end
        end
        if FactionManager:isMarauders(a) then
            marauders[#marauders + 1] = a.id
            push(victims, L.Victims, { Faction = a.id, Count = board:countRaidTargets(a) })
        end
    end
    s.hostile, s.marauders, s.victims = hostile, marauders, victims
    FrameScheduler:checkpoint()

    -- Where raiders could lie in wait, when one of them thinks.
    local raiders = require("Modules.Factions.Systems.RaiderSystem")
    for _, entry in ipairs(ships) do
        if Registry:hasEntity(entry.ship) and raiders:isRaider(entry.ship) then
            s.raidPlaces = {}
            for _, place in ipairs(raiders:openPlaces()) do
                push(s.raidPlaces, L.RaidPlace, { Id = place.id, X = place.x, Y = place.y, Z = place.z, Safe = 0,
                    Arrival = NavConfig.pointArrival(), Radius = 0, Worth = place.worth })
            end
            params.raidersPerPlace = RaiderConfig.perPlace
            break
        end
    end
    FrameScheduler:checkpoint()

    -- The thinking captains' ships.
    local agents, cargo, badRocks = {}, {}, {}
    local driveOn = Config.game.autoPilot.enableTravelDrive ~= false
    local hullStep = ScaleConfig:toGameUnits(HULL_STEP_M, "starSystem")
    -- A ship gone (or without a hold) since the list was made, while the snapshot waited between
    -- frames, is left out; `index` counts the ships in it.
    local index = 0
    for _, entry in ipairs(ships) do
        FrameScheduler:checkpoint()
        local ship, agent = entry.ship, entry.agent
        if not (Registry:hasEntity(ship) and ship:get(Economy.Inventory)) then goto nextShip end
        index = index + 1
        -- A ship in a port plans from outside its station, where its flights start, and a virtual one inside a body
        -- on its way from over that body.
        local pos = require("Modules.Docking.Systems.DockingSystem"):startOf(ship) or EntityPosition.Get(ship)
        if require("Modules.Presence").DormantShips:isDormant(ship) then
            pos = Position(NavEstimate.outside(s, pos.x, pos.y, pos.z))
        end
        local profile = FlightProfile.ProfileOf(ship)
        local inventory = ship:get(Economy.Inventory)
        local free = InventoryManager:getFreeMass(inventory)
        local capacity = inventory:getCapacity()
        local own = FactionManager:factionOf(ship)
        local flags = 0
        local laser, refinery = ship:get(Economy.MiningLaser), ship:get(Economy.OnboardRefinery)
        if laser then flags = flags + Flag.Laser end
        if refinery then flags = flags + Flag.Refines end
        if ship:get(ConstructComponents.WeaponControl) then flags = flags + Flag.Armed end
        if FactionManager:isMarauders(own) then flags = flags + Flag.Marauder end
        if capacity == nil or capacity > 0 then flags = flags + Flag.Hold end
        if require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) == nil then flags = flags + Flag.InSpace end
        if player and ProjectMethods.ownerIdOf(ship) == player.id then flags = flags + Flag.Player end
        if agent.homeward then flags = flags + Flag.Homeward end
        local driven = driveOn and ship:get(ConstructComponents.TravelDrive) ~= nil
        push(agents, L.Agent, {
            Id = ship.id, X = pos.x, Y = pos.y, Z = pos.z, MaxSpeed = profile.maxSpeed,
            OpenCap = driven and FlightProfileHelper.driveOpenCap(profile) or 0,
            Drag = Config.game.travelDrive.drag, RampDown = Config.game.travelDrive.rampDownSpeed,
            DriveClimb = TravelDriveMath.climbRate(profile.driveDoubleS), DriveMin = PlanFlight.driveMinLength(profile),
            StationGap = FlightProfileHelper.stationGap(profile, hullStep * math.ceil(PlanFlight.radiusOf(ship) / hullStep)),
            FreeMass = free == math.huge and -1 or free,
            Balance = AccountManager:balanceOf(ship), Faction = own and own.id or 0, Flags = flags,
            Caution = cautionOf(ship), Owner = ProjectMethods.ownerIdOf(ship),
            Orders = Economy.EconomyAgent.Orders[agent.orders or "any"] or 0, Project = assignedProject(agent),
            Size = require("Modules.Docking.Systems.DockingSystem"):sizeOf(ship) or 0,
            Hold = capacity == nil and -1 or capacity, MineRate = laser and MiningSystem:expectedRate(laser) or 0,
            Lines = refinery and refinery:getLines() or 0,
            Knower = laser and knowerCode(Prospecting.knowerOf(ship)) or 0,
        })
        -- The ore of a batch under way is the material it becomes: the captain sells that.
        local batch = refinery and refinery:getBatch()
        if batch then
            addItem(batch.output)
            push(cargo, L.Cargo, { Agent = index, Item = batch.output, Count = batch.outCount })
        end
        for itemId in pairs(inventory:getInventory()) do
            local count = InventoryManager:count(inventory, itemId) - (batch and batch.ore == itemId and batch.oreCount or 0)
            if count > 0 then
                addItem(itemId)
                push(cargo, L.Cargo, { Agent = index, Item = itemId, Count = count })
            end
        end
        for rockId, untilTime in pairs(agent.badRocks or {}) do
            push(badRocks, L.BadRock, { Agent = index, Rock = rockId, Until = untilTime })
        end
        ::nextShip::
    end
    s.agents, s.cargo, s.badRocks, s.itemMasses = agents, cargo, badRocks, masses
    return s
end

return JobSnapshot
