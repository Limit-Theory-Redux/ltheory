-- Meridian domain controller: WorldAndScene
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@class (exact) WorldAndSceneMockDeps
---@field Registry Registry
---@field CoreComponents table<string, Component>
---@field PhysicsComponents table<string, Component>
---@field ConstructComponents table<string, Component>
---@field EconomyComponents table<string, Component>
---@field Polities Polities
---@field Factions Factions
---@field WeaponBattery WeaponBattery|fun(armed: ArmedShipConstruction, opts?: WeaponBatteryOptions): WeaponBattery
---@field StationGenerator { createStation: fun(self: table<string, fun(...)>, seed: integer, cfg: { archetype?: string, position?: Position, scale?: number }): Entity }
---@field StationNames { forStation: fun(self: table<string, fun(...)>, idx: integer): string }
---@field LunarOps { at: fun(): LunarOp|nil }
---@field ProductionSystem { standingCrew: fun(): integer, assign: fun() }
---@field StationTradeSystem { stock: fun() }
---@field PlayerStations { inSystem: fun(): PlayerStation[] }

---@overload fun(MeridianClass: Meridian, D: WorldAndSceneMockDeps)
---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class (exact) Meridian
    local Meridian = MeridianClass
    local UIViewInGame = D.UIViewInGame
    local Registry = D.Registry
    local CoreComponents = D.CoreComponents
    local PhysicsComponents = D.PhysicsComponents
    local ConstructComponents = D.ConstructComponents
    local CelestialComponents = D.CelestialComponents
    local EconomyComponents = D.EconomyComponents
    local CameraManager = D.CameraManager
    local GravityWellSystem = D.GravityWellSystem
    local AsteroidFieldSystem = D.AsteroidFieldSystem
    local SystemOverview = D.SystemOverview
    local UniverseManager = D.UniverseManager
    local SolarSystemVisualizer = D.SolarSystemVisualizer
    local CoordinateRebaser = D.CoordinateRebaser
    local OrbitalSystem = D.OrbitalSystem
    local SystemMap = D.SystemMap
    local StationGenerator = D.StationGenerator
    local StationNames = D.StationNames
    local PlayerStations = D.PlayerStations
    local BountyBoard = D.BountyBoard
    local ContractBoard = D.ContractBoard
    local SalvageSites = D.SalvageSites
    local ResourceZones = D.ResourceZones
    local MarketEvents = D.MarketEvents
    local Attrition = D.Attrition
    local Copy = require("Shared.Copy")
    local Demand = D.Demand
    local Freight = D.Freight
    local PriceHistory = D.PriceHistory
    local Wanted = D.Wanted
    local PlayerForces = D.PlayerForces
    local LootSystem = D.LootSystem
    local GalaxyMap = D.GalaxyMap
    local Reputation = D.Reputation
    local Polities = D.Polities
    local EnginePlumeSystem = D.EnginePlumeSystem
    local PlayerWallet = D.PlayerWallet
    local PlayerCargo = D.PlayerCargo
    local PlayerFactories = D.PlayerFactories
    local MarketSystem = D.MarketSystem
    local GalaxyEconomy = D.GalaxyEconomy
    local MarketIntel = D.MarketIntel
    local StationTradeSystem = D.StationTradeSystem
    local ProductionSystem = D.ProductionSystem
    local LunarOps = D.LunarOps
    local Factions = D.Factions
    local GunshipRecipe = D.GunshipRecipe
    local PlayerFleet = D.PlayerFleet
    local AbilitySystem = D.AbilitySystem
    local Fittings = D.Fittings
    local ArmedShipBuilder = D.ArmedShipBuilder
    local HullSizeClass = require("Shared.Helpers.HullSizeClass")
    local WeaponBattery = D.WeaponBattery
    local releaseGpuMemory = D.releaseGpuMemory

---@return string
---@param index integer the station's place in its system
---@param systemId integer|nil default the current system
function Meridian:stationKey(index, systemId)
    return string.format("%d:%d", systemId or self.currentSystemId or 1, index)
end

--- The NPC ships the current system's hostility calls for.
function Meridian:populateSystem()
    require("Modules.Constructs.Managers.CarrierBays").reset()
    self.npcs:clear()
    if not self:isTravelGame() then return end
    local places = { stations = {}, gates = self.jumpGates or {}, pointsOfInterest = {} }
    for _, station in ipairs(self.stations or {}) do
        local rbCmp = station:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then
            table.insert(places.stations, rbCmp:getRigidBody():getPos())
        end
    end
    for _, planet in ipairs(self.planets or {}) do
        local transform = planet:get(PhysicsComponents.Transform)
        if transform then
            local p = transform:getPos()
            local r = math.max(transform:getScale() or 0, 1.0)
            local safe = r * 2.2 + 3.0
            table.insert(places.pointsOfInterest, Position(p.x + safe, p.y, p.z))
        end
    end
    -- (No belt here: a belt rings the star, so its centre is the star's.
    -- Pirates lie in wait among a belt's rocks instead: Think.lurkSpot.)
    -- Nothing in the star's radiation (StarHazard.keepOut)
    local StarHazard = require("Modules.Exploration.Managers.StarHazard")
    ---@type Position[]
    local pois = places.pointsOfInterest
    for i, p in ipairs(pois) do
        local safe = StarHazard.keepOut(self, p)
        pois[i] = Position(safe.x, safe.y, safe.z)
    end
    -- Stations are docks (Legacy Dockable), owned by Config.game.docking.owner
    local system = self.galaxy and self.galaxy.systems[self.currentSystemId]
    local usedStationNames = {}
    places.docks = {}
    for index, station in ipairs(self.stations or {}) do
        local rbCmp = station:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if body then
            -- The key the player's hangar and leases are filed under: the
            -- system and the station's place in it, which is stable because
            -- a system's stations are built from the system's own seed
            local key = self:stationKey(index)
            local label = StationNames.forStation(system, index, {
                station = station,
                fallbackSeed = self.seed,
                used = usedStationNames,
            })
            for _, entry in ipairs(self.labeledEntities or {}) do
                if entry.entity == station then
                    entry.label = label
                    break
                end
            end
            table.insert(places.docks, {
                entity = station,
                label = label,
                key = key,
                position = body:getPos(),
                radius = body:getBoundingRadius(),
                faction = Factions.here(Config.game.docking.owner),
            })
            -- The orders the player left here, back in the book, and (loading)
            -- the stock the save had
            MarketSystem:unpark(station, key)
            -- Back in a system: the shelves as the background economy left
            -- them (a save's, for the system it was saved in, win)
            GalaxyEconomy:restore(key, station, self.simTime or 0)
            self:applySavedStationStock(station, key)
            -- What the player's lines made here while they were away
            for _, event in ipairs(PlayerFactories:catchUp(station, key, self.simTime or 0)) do
                self:logMessage(event.text, { 0.6, 0.9, 1.0 })
            end
        end
    end
    -- A dangerous system may hide a pirate hideout among its stations
    self:markHideout(places.docks)
    -- The player's outposts are docks too, filed under their own keys
    for _, entry in ipairs(self.playerStationEntities or {}) do
        local dock = self:openPlayerStation(entry, places.docks)
        if dock then table.insert(places.stations, dock.position) end
    end
    places.belts = self.beltEntities or {}
    -- The background economy: this system's live now (its stations took
    -- their ledgers above), every other system has stations to keep going,
    -- visited or not
    GalaxyEconomy:dropSystem(self.currentSystemId or 1)
    GalaxyEconomy:seedGalaxy(self.galaxy, self.currentSystemId or 1, self.simTime or 0)
    self.npcs:setPlaces(places)
    self.npcs:setPlayer(self.playerShip)
    self:updatePlayerVisibility()

    system = self.galaxy and self.galaxy.systems[self.currentSystemId]
    local level, hostilityIdx = self:currentHostility()
    require("Shared.Helpers.AsteroidOre").setHostility(hostilityIdx)
    if level then
        self.npcs:populate(level, system and system.seed or assert(self.seed, "a system is populated after the game's seed is set"),
            self.currentSystemId or 1, self.simTime or 0)
    end
    -- The player's own ships in this system, back at their posts
    self:spawnPlayerForces()
    -- A capital's moon mining operation, anchored off its moon
    self:spawnLunarOperation()
    -- Salvage sites, resource zones & unstable anomalies in this system
    SalvageSites:enterSystem(self)
    ResourceZones:enterSystem(self)
    require("Modules.Exploration.Managers.CapitalBerths"):enterSystem(self)
    require("Modules.Exploration.Managers.UnstableAnomalies"):enterSystem(self)
    -- The belts' dense asteroid fields, as places to fly to
    require("Modules.Exploration.Managers.AsteroidFields"):enterSystem(self)
    -- Bounty targets in this system: built where they were
    BountyBoard:enterSystem(self)
    ContractBoard:enterSystem(self)
end

--- A new game starts in a new galaxy, in its first
--- system, with no course.
function Meridian:resetGalaxy()
    self.galaxy = nil
    require("Modules.NPC.Polities"):reset()
    self.currentSystemId = 1
    self.course = nil
    self.jump = nil
    Reputation:reset()
    require("UI.HmGui.Views.Gameplay.AckAlertsPanel").clear()
    BountyBoard:reset()
    ContractBoard:reset()
    require("Modules.NPC.FactionRanks"):reset()
    SalvageSites:reset()
    ResourceZones:reset()
    require("Modules.Exploration.Managers.Rifts").reset()
    require("Modules.NPC.Managers.MiningField").reset()
    require("Modules.Exploration.Managers.UnstableAnomalies"):reset()
    require("Modules.Sensors.SignalTracker"):reset()
    self._cachedMapNpcs = nil
    require("Modules.Sensors.PirateIntel"):reset()
    require("Modules.Exploration.Managers.AsteroidFields"):clear()
    require("Modules.Progression.ProfessionTracks"):reset()
    Wanted:reset()
    self.revengeTimer = nil
    MarketSystem:resetParked()
    -- Which factions the player chose to turn against: asked afresh each game
    self.hostilityAccepted = {}
    self.revealedHideouts = {}
    PlayerWallet:reset()
    -- What the start gives (Config/Scenarios: `start`), else GameConfig's
    local start = self.scenario and self.scenario.start or {}
    if start.credits then PlayerWallet.balance = start.credits end
    PlayerCargo:reset()
    PlayerFactories:reset()
    PlayerStations:reset()
    PlayerForces:reset()
    MarketIntel:reset()
    require("Modules.Exploration.Managers.SystemSurveyLog"):reset()
    require("Modules.Economy.Managers.ShipInsurance"):reset()
    require("Modules.NPC.PlayerFaction"):reset()
    require("Modules.NPC.PlayerArmy"):reset()
    require("Modules.NPC.SovereignCampaign"):reset()
    require("Modules.Economy.Managers.Relief"):reset()
    require("Modules.Economy.Managers.StationEquity"):reset()
    require("Modules.NPC.Infamy"):reset()
    require("Modules.NPC.Renown"):reset()
    require("Modules.NPC.PirateLord"):reset()
    require("Modules.NPC.SovereignResearch"):reset()
    require("Modules.Economy.Managers.Logistics"):reset()
    require("Modules.Economy.Managers.MarketNews"):reset()
    require("Modules.Progression.Academy"):reset()
    GalaxyEconomy:reset()
    MarketEvents:reset()
    require("Modules.Navigation.Managers.GateRaids").reset()
    require("Modules.Navigation.Managers.Navigators").reset()
    require("Modules.NPC.Proctors").reset()
    require("Modules.NPC.StrayRaids").reset()
    Attrition:reset()
    Demand:reset()
    Freight.reset()
    PriceHistory:reset()
    self:connectMarket()
    -- A new galaxy's rocks are all unread
    self.surveyedRocks = {}
    -- The ship a new game starts in: empty slots but for what it comes with
    AbilitySystem:reset()
    require("Modules.Constructs.Systems.Deception").reset()
    PlayerFleet:reset(start.hull or Config.game.fitting.startingHull)
    for _, name in ipairs(start.modules or Config.game.fitting.startingModules) do
        local def = Fittings:getByName(name)
        if def then
            PlayerFleet:grantModule(def)
        else
            Log.Warn("The starting modules name no fitting: %s", tostring(name))
        end
    end
    -- Guns go in mounts, which only exist once the ship is built: they are
    -- put in the first that takes them then (PlayerFleet:restore)
    for _, name in ipairs(start.weapons or Config.game.fitting.startingWeapons or {}) do
        local def = Fittings:getByName(name)
        if not (def and PlayerFleet:grantWeapon(def)) then
            Log.Warn("The starting weapons name no weapon: %s", tostring(name))
        end
    end
    self.simTime = 0
    self.messageLog = {}
    self.messageLogVersion = 0
    self.docked = nil
    self.cloak = { charge = Config.game.cloak.maxCharge, active = false }
    if self.galaxyMapState then GalaxyMap:reset(self.galaxyMapState) end
end

--- Run the scenario's setup (after the scene and the player controller exist).
function Meridian:setupScenario()
    local scenarioData = {}
    ---@cast scenarioData MeridianScenarioData
    self.scenarioData = scenarioData
    -- The speed effects, as Settings has them (a scenario may try others)
    require('Modules.Rendering.Systems.SpeedFeelSystem'):enable(self)
    if self.scenario.setup then
        self.scenario.setup(self)
    end
    -- The scenario's text, which the HUD shows under its zone line
    local overlayLines = self.scenario.overlayLines
    UIViewInGame:setOverlayLines(overlayLines and function() return overlayLines(self) end or nil)
    -- Scenario HUD components (e.g. SensorTestbed), or Meridian's live tactical sensor HUD
    local MeridianSensors = require("Modules.Sensors.MeridianSensors")
    UIViewInGame:setScenarioHud(MeridianSensors:setup(self))
end

--- Orbits, gravity wells and the maps' entity lists, after the scene changed.
function Meridian:collectSceneSystems()
    self.orbiters, self.followers = OrbitalSystem:collectOrbiters(self.universe)
    GravityWellSystem:collectZones(self.universe)
    self.mapState._entityListBuilt = false
    SystemMap:collectEntities(self.mapState, self.universe, self.playerShip, self:refreshMapNpcs())
end

--- Generate the universe through UniverseManager + SolarSystemVisualizer.
---@param ruleset Ruleset
---@param seed GameSeed the star system's seed
function Meridian:generateUniverse(ruleset, seed)
    self.universe = UniverseManager:createUniverse(ruleset, seed)

    if not self.universe then
        Log.Error("Failed to generate universe!")
        return
    end

    -- Rebase all entities to star-system-local coordinates (near origin)
    self.systemOrigin = CoordinateRebaser:rebaseStarSystem(self.universe)
    self.starSystem = nil
    local universeChildren = self.universe:get(CoreComponents.Children)
    if universeChildren then
        for child in universeChildren:iterChildren() do
            if tostring(child):find("StarSystemEntity") then
                self.starSystem = child
                break
            end
        end
    end

    SolarSystemVisualizer:materialize(self.universe, self.world)

    self.planets = {}
    self.labeledEntities = {}
    self.beltEntities = {}
    self.starEntity = nil
    self.travelBodies = {}
    self:nameCelestials()
    self:collectEntities(self.universe)
    -- The planets, moons and star the travel drive drops out short of
    require("Modules.Constructs.Systems.TravelDriveSystem"):setBodies(self.travelBodies)
end

--- Something a scenario added to the scene: it is removed with the scene
--- (Back to Main Menu, a jump), and labelled if it has a label.
---@param entity Entity
---@param options { label: string|nil, addBody: boolean|nil, bodyAdded: boolean|nil }|nil addBody: put its rigid body into the physics world (and take it out again on removal); bodyAdded: it is in the world already (take it out on removal)
function Meridian:addSceneEntity(entity, options)
    options = options or {}
    local ownsBody = options.bodyAdded == true
    if options.addBody then
        local rbCmp = entity:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then
            self.world:addRigidBody(rbCmp:getRigidBody())
            ownsBody = true
        end
    end
    table.insert(self.sceneEntities, { entity = entity, ownsBody = ownsBody })
    if options.label then
        table.insert(self.labeledEntities, { entity = entity, label = options.label })
    end
end

--- A construct (ConstructManager handle) a scenario added: destroyed with the
--- scene, and labelled if it has a label.
---@param handle ConstructHandle
---@param label string|nil
function Meridian:addSceneConstruct(handle, label)
    table.insert(self.sceneConstructs, handle)
    if label then
        table.insert(self.labeledEntities, { entity = handle.root, label = label })
    end
end

---@param labels { entity: Entity, label: string }[]|nil
---@param entity Entity
local function forgetLabel(labels, entity)
    if not labels then return end
    for i = #labels, 1, -1 do
        if labels[i].entity == entity then
            table.remove(labels, i)
        end
    end
end

--- Remove something `addSceneEntity` added, now.
---@param entity Entity
function Meridian:removeSceneEntity(entity)
    for i, item in ipairs(self.sceneEntities) do
        if item.entity == entity then
            if item.ownsBody then
                local rbCmp = entity:get(PhysicsComponents.RigidBody)
                if rbCmp and rbCmp:getRigidBody() then
                    self.world:removeRigidBody(rbCmp:getRigidBody())
                end
            end
            table.remove(self.sceneEntities, i)
            break
        end
    end
    forgetLabel(self.labeledEntities, entity)
    if self.player and self.player:getOrbitTarget() == entity then
        self.player:setOrbitTarget(nil)
    end
    Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

--- Destroy a construct `addSceneConstruct` added, now.
---@param handle ConstructHandle
function Meridian:removeSceneConstruct(handle)
    for i, h in ipairs(self.sceneConstructs) do
        if h == handle then
            table.remove(self.sceneConstructs, i)
            break
        end
    end
    forgetLabel(self.labeledEntities, handle.root)
    if self.player and self.player:getOrbitTarget() == handle.root then
        self.player:setOrbitTarget(nil)
    end
    self.constructManager:destroy(handle)
end

--- Start the orbit camera around an entity (a scenario's planet, station...).
---@param entity Entity
---@param distances OrbitDistances|nil zoom range, see `orbitDistances`
function Meridian:setOrbitFocus(entity, distances)
    self.player:setOrbitTarget(entity, distances)
    -- From the lit side: a little off the sun's direction, from slightly above
    local sun = CameraManager:getStarDir()
    self.player:setOrbitAngles(math.atan2(sun.x, sun.z) + 0.5, 0.25)
    self.player:setMode(Enums.CameraMode.Orbit)
end

--- A zoom range for orbiting something of this radius.
---@param radius number
---@return OrbitDistances
function Meridian:orbitDistances(radius)
    return {
        distance    = radius * 3.0,
        minDistance = radius * 1.2,
        maxDistance = radius * 40.0,
        zoomRatio   = 0.15,
    }
end

--- Remove what a game built: the scenario's things, the stations, the star
--- system and (unless kept) the player's ship.
---@param keepShip boolean|nil
function Meridian:destroyScene(keepShip)
    require('Modules.Rendering.Systems.SpeedFeelSystem'):disable()
    require('Modules.Cameras.Managers.CameraImpulse').reset(true)
    -- The overview's list and anything it set going belong to this system
    SystemOverview:invalidate()
    -- What the ship was doing goes with the scene: the laser's rock and its
    -- beam, a jump drive's charge
    self:stopAllHarvesting({ force = true })
    self:stopLunarBeams()
    self:cancelDockFade()
    if not self.jump then
        self:resetJumpState()
    else
        self.driveJump = nil
        self.gateSpool = nil
    end
    self.lookingAt = nil
    self:clearArrivalAction()
    self:clearAllTargets()
    self.confirmation = nil
    if self.scenario and self.scenario.teardown then
        self.scenario.teardown(self)
    end
    -- Beams, projectiles and effect lights, before the ships they came from
    if self.weaponCombat then
        self.weaponCombat:clear()
    end
    EnginePlumeSystem:clear()
    -- Bounty targets remembered (where, how hurt) before their ships go
    BountyBoard:leaveSystem(self)
    -- An escort under way here ends with the system
    for _, m in ipairs(ContractBoard:leaveSystem(self)) do self:notify(m.text, m.color) end
    if self.npcs then
        self.npcs:clear()
    end
    self._cachedMapNpcs = nil
    self.forceRecords = {}
    -- The board's offers are the system's; the contracts go on (their
    -- targets remembered above)
    BountyBoard:resetSystem()
    for _, n in pairs(BountyBoard.nemeses) do n.posted = nil end
    -- Canisters float in this system's space, and go with it
    LootSystem:clear()
    SalvageSites:clear()
    ResourceZones:clear()
    require("Modules.Exploration.Managers.CapitalBerths"):clear()
    require("Modules.Exploration.Managers.UnstableAnomalies"):clear()
    -- What the sensors made of this system's signals goes with it
    require("Modules.Sensors.SignalTracker"):reset()
    require("Modules.Sensors.PirateIntel"):reset()
    require("Modules.Exploration.Managers.AsteroidFields"):clear()
    -- Before the things it may follow go
    if self.player then
        self.player:setOrbitTarget(nil)
    end

    for i = #(self.sceneEntities or {}), 1, -1 do
        self:removeSceneEntity(self.sceneEntities[i].entity)
    end
    for i = #(self.sceneConstructs or {}), 1, -1 do
        self:removeSceneConstruct(self.sceneConstructs[i])
    end

    for index, station in ipairs(self.stations or {}) do
        -- The player's orders here wait for the station to come back (their
        -- escrow with them), rather than going with its book
        MarketSystem:park(station, self:stationKey(index))
        local rbCmp = station:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then
            self.world:removeRigidBody(rbCmp:getRigidBody())
        end
        Registry:destroyEntity(station, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    self.stations = {}
    -- The rebuild orders were these stations'; what they still wanted is
    -- shipped in off screen; their people and builders stay with them
    Attrition:reset()
    Demand:reset()
    for _, entry in ipairs(self.playerStationEntities or {}) do
        self:removeOutpostDefense(entry)
        MarketSystem:park(entry.entity, PlayerStations.keyOf(entry.record.id))
        local rbCmp = entry.entity:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then
            self.world:removeRigidBody(rbCmp:getRigidBody())
        end
        Registry:destroyEntity(entry.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    self.playerStationEntities = {}

    -- The gates are children of the star system: the universe takes their
    -- entities with it below, but their bodies have to leave the world first.
    for _, gate in ipairs(self.jumpGates or {}) do
        local rbCmp = gate.entity:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then
            self.world:removeRigidBody(rbCmp:getRigidBody())
        end
    end
    self.jumpGates = {}
    self.gateWatch = nil
    self.starSystem = nil

    AsteroidFieldSystem:cleanup(self.world)

    if self.universe then
        Registry:destroyEntity(self.universe, Enums.Registry.EntityDestroyMode.DestroyChildren)
        self.universe = nil
    end

    if not keepShip then
        if self.playerShipHandle then
            self.constructManager:destroy(self.playerShipHandle)
        elseif self.playerShip then
            Registry:destroyEntity(self.playerShip, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
        self.playerShipHandle = nil
        self.playerShip = nil
    end

    self.planets = {}
    self.labeledEntities = {}
    self.starEntity = nil
    self.beltEntities = {}
    self.surveyedRocks = {}

    releaseGpuMemory()
end

--- Name the system's celestials (Vega, Vega II, Vega II a) after its star
--- system; everything that shows one asks CelestialNames. Run when the
--- system is built, and again once a new game's galaxy exists (it is made
--- after the first system, and gives the system its name): the labels in
--- space and the overview take the names then.
function Meridian:nameCelestials()
    if not self.universe then return end
    local CelestialNames = require("Modules.CelestialObjects.Managers.CelestialNames")
    local system = self.galaxy and self.galaxy.systems and self.galaxy.systems[self.currentSystemId]
    CelestialNames:name(self.universe, system and system.name or nil)
    for _, entry in ipairs(self.labeledEntities or {}) do
        entry.label = CelestialNames:of(entry.entity, entry.label) or entry.label
    end
    SystemOverview:invalidate()
end

--- Walk the generated universe and collect planets/labels/star/belts.
---@param entity Entity
function Meridian:collectEntities(entity)
    local name = tostring(entity)
    -- The label in space: the celestial's chart name, or what kind it is
    -- until it has one (never `name`, the entity's type and id, which is
    -- for code: "PlanetEntity(57)")
    local CelestialNames = require("Modules.CelestialObjects.Managers.CelestialNames")
    local label = CelestialNames:of(entity, CelestialNames.kindOf(entity) or "Unknown")

    local bodies = self.travelBodies or {}
    self.travelBodies = bodies
    if name:find("PlanetEntity") then
        table.insert(self.planets, entity)
        table.insert(self.labeledEntities, { entity = entity, label = label })
        table.insert(bodies, { entity = entity, kind = "planet" })
    elseif name:find("MoonEntity") then
        -- (labelled only near its planet: Moons.shown)
        table.insert(self.labeledEntities, { entity = entity, label = label, isMoon = true })
        table.insert(bodies, { entity = entity, kind = "moon" })
    elseif name:find("StarEntity") then
        self.starEntity = entity
        table.insert(bodies, { entity = entity, kind = "star" })
    elseif name:find("AsteroidBeltEntity") then
        table.insert(self.beltEntities, entity)
    end

    local childrenCmp = entity:get(CoreComponents.Children)
    if childrenCmp then
        for child in childrenCmp:iterChildren() do
            self:collectEntities(child)
        end
    end
end

--- Where the player's ship starts when the scenario doesn't say: next to the
--- belt rock nearest the first planet (so the first thing the player sees is
--- a rock up close, with the ring/planet nearby); without rocks, just outside
--- the first planet; without planets, well clear of the star.
---@return Position
function Meridian:defaultShipSpawn()
    local cfg = self.cfg
    local planet = self.planets and self.planets[1]

    if planet then
        local planetPos = planet:get(PhysicsComponents.Transform):getPos()

        -- Nearest belt asteroid to the planet: belt data is baked
        -- relative to the belt's render origin (the parent body when one
        -- exists, else the belt's own transform).
        local beltEntity = self.beltEntities and self.beltEntities[1]
        local beltCmp = beltEntity and beltEntity:get(CelestialComponents.AsteroidBelt)
        local asteroids = beltCmp and beltCmp:getAsteroidData() or {}

        local ox, oy, oz = 0, 0, 0
        if beltEntity then
            local originEntity = beltEntity
            local parentCmp = beltEntity:get(CoreComponents.Parent)
            if parentCmp then
                local p = parentCmp:getParent()
                if p and p:get(PhysicsComponents.Transform) then originEntity = p end
            end
            local t = originEntity:get(PhysicsComponents.Transform)
            if t then local p = t:getPos() ox, oy, oz = p.x, p.y, p.z end
        end

        local bestIdx, bestDistSq = 1, math.huge
        for i = 1, #asteroids do
            ---@type { px: number, py: number, pz: number, scale: number }
            local a = asteroids[i]
            local dx = (ox + a.px) - planetPos.x
            local dy = (oy + a.py) - planetPos.y
            local dz = (oz + a.pz) - planetPos.z
            local d = dx * dx + dy * dy + dz * dz
            if d < bestDistSq then bestDistSq = d; bestIdx = i end
        end

        ---@type { px: number, py: number, pz: number, scale: number }|nil
        local a = asteroids[bestIdx]
        if a then
            -- Just off the rock's surface, on the side away from the planet
            local ax, ay, az = ox + a.px, oy + a.py, oz + a.pz
            local clearDist = a.scale * 2.0
            local px, py, pz = planetPos.x, planetPos.y, planetPos.z
            ---@type number
            local nx = ax - px
            ---@type number
            local ny = ay - py
            ---@type number
            local nz = az - pz
            local len = math.sqrt(nx * nx + ny * ny + nz * nz)
            if len > 1e-9 then nx, ny, nz = nx / len, ny / len, nz / len end
            return Position(ax + nx * clearDist, ay + ny * clearDist, az + nz * clearDist)
        end

        -- No rocks: just outside the planet, on its side away from the star
        local radius = planet:get(PhysicsComponents.Transform):getScale()
        local sx, sy, sz = 0, 0, 0
        if self.starEntity then
            local t = self.starEntity:get(PhysicsComponents.Transform)
            if t then
                local p = t:getPos()
                sx, sy, sz = p.x, p.y, p.z
            end
        end
        ---@type number
        local nx = planetPos.x - sx
        ---@type number
        local ny = planetPos.y - sy
        ---@type number
        local nz = planetPos.z - sz
        local len = math.sqrt(nx * nx + ny * ny + nz * nz)
        if len > 1e-9 then nx, ny, nz = nx / len, ny / len, nz / len else nx, ny, nz = 1, 0, 0 end
        local d = radius * cfg.shipSpawnOffset
        return Position(planetPos.x + nx * d, planetPos.y + ny * d, planetPos.z + nz * d)
    end

    -- No planets: well clear of the star (it sits at the origin otherwise)
    if self.starEntity then
        local t = self.starEntity:get(PhysicsComponents.Transform)
        if t then
            local p = t:getPos()
            return Position(p.x + t:getScale() * cfg.starSpawnOffset, p.y, p.z)
        end
    end
    return Position(0, 0, 0)
end

--- Spawn the player's ship where the scenario says, or at the default spot.
function Meridian:spawnPlayerShip()
    local spawnPos = self.scenario.spawnShip and self.scenario.spawnShip(self) or self:defaultShipSpawn()
    self:createPlayerShip(spawnPos, Enums.ShipType.Fighter, 1, self.rng:get31())
end

--- Build a flyable ship for the player.
---@param position Position
---@param shipType integer Enums.ShipType
---@param hullIdx integer index into Config.game.shipHulls (size and mass)
---@param seed GameSeed
---@param archetype string|nil a model archetype
function Meridian:createPlayerShip(position, shipType, hullIdx, seed, archetype)
    local flightCfg = Config.game.shipFlight
    local hullCfg = Config.game.shipHulls

    -- The travel game: an armed gunship (its turrets engage hostile ships by
    -- themselves). Anything else, or a gunship that fails to build: the
    -- plain ship asked for.
    self.playerBattery = nil
    local gunship = self:isTravelGame() and Config.game.playerGunship.enabled
        and self:buildPlayerGunship(position, seed)
    if gunship then
        self.playerShipHandle = gunship.shipHandle
    else
        self.playerShipHandle = self.constructManager:createShip({
            seed = seed,
            shipType = shipType,
            config = {
                position = position,
                scale = hullCfg.scale[hullIdx],
                isKinematic = false,
                archetype = archetype,
                -- The Legacy basic and capital generators size the hull by its
                -- index; the fighter's has its own size
                hull = shipType ~= Enums.ShipType.Fighter and hullIdx or nil,
            },
        })
    end
    self.playerShip = self.playerShipHandle.root
    -- What placeShipAtArrival rebuilds after a jump
    self.playerShipSpec = { shipType = shipType, hullIdx = hullIdx, seed = seed }

    self.playerShip:add(ConstructComponents.TravelDrive())
    self.playerShip:add(ConstructComponents.AutoPilot())
    local flightCtrl = ConstructComponents.ShipFlightControl()
    self.playerShip:add(flightCtrl)

    local rbCmp = assert(self.playerShip:get(PhysicsComponents.RigidBody), "a ship has a rigid body")
    local rb = rbCmp:getRigidBody()
    rb:setMass(hullCfg.mass[hullIdx])
    rb:setDrag(flightCfg.linearDrag, flightCfg.angularDrag)
    rb:setFriction(0)
    rb:setRestitution(flightCfg.restitution or 0.15)
    rb:setSleepThreshold(0, 0)

    if self:isTravelGame() then
        -- NPCs see it, pirates shoot at it, and its death ends the game
        local activeHull = PlayerFleet.hullOf(PlayerFleet:active())
        self.playerShip:add(ConstructComponents.Targetable(
            Factions.Player,
            HullSizeClass.forHull(activeHull)))
        if self.npcs then self.npcs:setPlayer(self.playerShip) end
    end
    if gunship then
        -- Turn like the fighter: torque scaled by the size difference
        local turnScaleCfg = Config.game.playerGunship.turnScale
        ---@type number
        local turnScale
        if turnScaleCfg == "auto" then
            local ratio = rb:getBoundingRadius() / hullCfg.radius[hullIdx]
            turnScale = math.max(1, math.min(400, ratio * ratio))
        else
            turnScale = assert(tonumber(turnScaleCfg), 'playerGunship.turnScale is a number or "auto"')
        end
        flightCtrl.torqueScale = turnScale
        -- This ship's own fit goes back on: its guns, its modules and the
        -- stats they come to (PlayerFleet outlives the entity). Anything the
        -- hull has no room for goes into the station's hangar when there is
        -- one, and into the hold otherwise.
        local spare = self.docked and self.docked.key and PlayerFactories:hangar(self.docked.key)
            or PlayerCargo:get()
        local returned, lost = PlayerFleet:restore(self.playerShip, gunship.turrets, spare)
        if returned > lost then
            local kept = returned - lost
            self:notify(string.format("%s would not fit this hull; %s in %s.",
                Copy.plural(kept, "fitting"), kept == 1 and "it is" or "they are",
                spare == PlayerCargo:get() and "the hold" or "storage"),
                { 1.0, 0.7, 0.3 })
        end
        if lost > 0 then
            self:notify(string.format("No room for %s; %s gone.",
                Copy.plural(lost, "unfitted part"), lost == 1 and "it is" or "they are"),
                { 1.0, 0.4, 0.3 })
        end
        self:applyFitToShip()
        -- Only the mounts with a gun in them shoot: an empty mount has no
        -- weapon to resolve, so the battery is built from the armed ones. A
        -- ship with nothing fitted flies unarmed.
        -- Every mount, tools included (the battery has only the guns): the
        -- mining beam starts from its laser's
        self.playerMounts = gunship and gunship.turretsById or nil
        local armed = self:armedConstruction(gunship)
        if armed then
            self.playerBattery = self.weaponCombat:addBattery(WeaponBattery(armed, {
                name = "Your ship",
                aiActive = true,
                team = Factions.Player,
                hostileTeams = Factions.hostileTeams(Factions.Player),
            }))
        end
        -- The mounts the battery doesn't move (the mining laser's, empty
        -- ones, or all of them when unarmed) still have to ride the ship,
        -- or they hang where it spawned
        if self.playerTurretRiders then self.weaponCombat:removeRiders(self.playerTurretRiders) end
        ---@type table<string, boolean>
        local batteryMounts = {}
        for _, mountId in ipairs(armed and armed.mountIds or {}) do batteryMounts[mountId] = true end
        self.playerTurretRiders = self.weaponCombat:addRiders(gunship, batteryMounts)
    end

    Log.Info("Player ship spawned at (%.1f, %.1f, %.1f)", position.x, position.y, position.z)
end

--- The construction a weapon battery should be built from: the same ship,
--- with only the mounts that have a gun in them.
---
--- A turret has to name a weapon it can resolve, so an empty mount cannot
--- simply be left blank -- it is left out of the battery instead, and its
--- turret neither tracks nor fires. Nothing fitted at all means no battery:
--- the ship is unarmed until something goes in a mount.
---@param construction ArmedShipConstruction|nil
---@return ArmedShipConstruction|nil
function Meridian:armedConstruction(construction)
    if not construction then return nil end
    local loadout = self.playerShip and self.playerShip:get(ConstructComponents.Loadout)
    if not loadout then return construction end
    ---@type WeaponMount[]
    local turrets = {}
    ---@type table<string, WeaponMount>
    local turretsById = {}
    ---@type string[]
    local mountIds = {}
    for _, turret in ipairs(construction.turrets or {}) do
        local mountId = turret.component and turret.component:getMountId() or turret.mountId
        -- A gun, not a tool: the mining laser's mount is not in the battery
        local def = mountId and loadout:getWeapon(mountId)
        if def and def.weaponId then
            turrets[#turrets + 1] = turret
            turretsById[mountId] = turret
            mountIds[#mountIds + 1] = mountId
        end
    end
    if #turrets == 0 then
        Log.Info("The player's ship has nothing in its mounts: flying unarmed")
        return nil
    end
    if #turrets == #(construction.turrets or {}) then return construction end
    local armed = {}
    for key, value in pairs(construction) do rawset(armed, key, value) end
    armed.turrets = turrets
    armed.turretsById = turretsById
    armed.mountIds = mountIds
    return armed --[[@as ArmedShipConstruction]] -- a copy of one
end

--- The player's gunship (an ArmedShipBuilder construction), or nil if it
--- could not be built (logged; the caller builds the plain ship instead).
---@param position Position
---@param seed GameSeed
---@return ArmedShipConstruction|nil construction
function Meridian:buildPlayerGunship(position, seed)
    local cfg = Config.game.playerGunship
    -- The hull being flown decides the mounts, the capacitor, the stats and
    -- the size; the fit decides everything else (PlayerFleet, HullDefs)
    local hull = PlayerFleet.hullOf(PlayerFleet:active())
    local stats = hull and PlayerFleet:stats()
        or { maxHealth = cfg.maxHealth, maxShield = cfg.maxShield, shieldRegen = cfg.shieldRegen }
    local ok, result = pcall(function()
        return ArmedShipBuilder:build(GunshipRecipe.build(seed, Factions.Player, stats, hull), {
            constructManager = self.constructManager,
            shipConfig = {
                position = position,
                scale = PlayerFleet:scale(cfg.scale),
                isKinematic = false,
            },
        })
    end)
    if not ok then
        Log.Warn("Player gunship could not be built, flying the plain ship: %s", tostring(result))
        return nil
    end
    result.shipBody:setCollidable(true)
    return result
end

--- Swap the player's ship for a new one in the same place (a scenario's
--- showcase of hulls, say).
---@param shipType integer Enums.ShipType
---@param hullIdx integer index into Config.game.shipHulls
---@param seed GameSeed
---@param archetype string|nil a model archetype
function Meridian:replacePlayerShip(shipType, hullIdx, seed, archetype)
    local oldBody = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local position = oldBody:getPos()
    -- The orbit camera goes back to following the ship (the new one)
    if self.player:getOrbitTarget() == self.playerShip then
        self.player:setOrbitTarget(nil)
    end
    self.constructManager:destroy(self.playerShipHandle)
    self:createPlayerShip(Position(position.x, position.y, position.z), shipType, hullIdx, seed, archetype)
    self.player:setShip(self.playerShip)
end

local STATION_BASE_TURRETS = {
    tradeHub = 4,
    shipyard = 4,
    refinery = 3,
    hideout = 3,
    miningOutpost = 2,
    outpost = 2,
}

--- Resolve a spawned station's combat team from hideout seizure state,
--- current system polity ownership, or the default security fallback.
---@param station Entity
---@param stationIndex integer|nil
---@return string
function Meridian:resolveStationTeam(station, stationIndex)
    if station.stationArchetype == "hideout" or station.isHideout == true then
        local index = stationIndex
        if not index then
            for i, candidate in ipairs(self.stations or {}) do
                if candidate == station then
                    index = i
                    break
                end
            end
        end
        local key = index and self:stationKey(index) or nil
        if key and require("Modules.NPC.PirateLord").seized[key] then
            return Factions.Player
        end
        return Factions.here(Factions.Pirate, self.currentSystemId)
    end
    local owner = self.currentSystemId and Polities:ownerOf(self.currentSystemId) or nil
    if owner and owner.isPlayer then
        return Factions.Player
    elseif owner and owner.id then
        return owner.id
    end
    return Factions.Security
end

--- Attach a lightweight kinematic WeaponBattery to a spawned station.
--- Scales turret count by stationArchetype and systemHostility, and resolves
--- team/hostileTeams through Meridian:resolveStationTeam.
---@param station Entity
---@param stationLabel string
---@param hostilityIdx integer|nil
---@param stationIndex integer|nil
---@return WeaponBattery|nil
function Meridian:attachStationWeaponBattery(station, stationLabel, hostilityIdx, stationIndex)
    if not self.weaponCombat then return nil end
    local rbCmp = station:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    local hardpoints = station.turretHardpoints
    if not rbCmp or not body or not hardpoints or #hardpoints == 0 then return nil end

    local team = self:resolveStationTeam(station, stationIndex)

    local targetable = station:get(ConstructComponents.Targetable)
    if targetable then
        targetable:setTeam(team)
    end
    local hostileTeams = Factions.hostileTeams(team)

    local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
    ---@type integer
    local weaponId
    if team == Factions.Player then
        weaponId = Enums.Weapon.Type.LaserGreen
    elseif Factions.isPirate(team) then
        weaponId = Enums.Weapon.Type.Laser
    else
        weaponId = Enums.Weapon.Type.LaserBlue
    end
    local weapon = WeaponRegistry:get(weaponId)
    if not weapon then
        local ids = WeaponRegistry:getIds()
        weaponId = ids and ids[1]
        weapon = weaponId and WeaponRegistry:get(weaponId) or nil
    end
    if not weapon then return nil end

    local baseCount = STATION_BASE_TURRETS[station.stationArchetype or "outpost"] or 2
    local hostilityBonus = math.max(0, math.floor(((hostilityIdx or 1) - 1) * 0.75))
    local turretCount = math.max(1, math.min(#hardpoints, baseCount + hostilityBonus))

    local TurretEntity = require("Modules.Constructs.Entities.TurretEntity")
    local WeaponModels = require("Shared.Gen.Models.WeaponModels")
    local okMesh, turretMeshes = pcall(WeaponModels.getTurretMeshes, weapon)
    local meshes = okMesh and turretMeshes or {}
    local identityRot = Quat and Quat.Identity and Quat.Identity() or { x = 0, y = 0, z = 0, w = 1 }
    local turretScale = math.max(weapon.turretScale or 1, (self.cfg and self.cfg.stationScale or 1) * 0.6)

    local radius = rbCmp.getRadius and rbCmp:getRadius() or (body.getBoundingRadius and body:getBoundingRadius()) or 1.0
    local bodyScale = math.max((body.getScale and body:getScale()) or (self.cfg and self.cfg.stationScale) or 1.0, 0.0001)
    local minLocalDist = (radius / bodyScale) * 1.06

    ---@type string[]
    local mountIds = {}
    ---@type WeaponMount[]
    local turrets = {}
    ---@type table<string, WeaponMount>
    local turretsById = {}
    ---@type { mountId: string, weapon: WeaponDefinition }[]
    local loadout = {}
    for idx = 1, turretCount do
        local hp = hardpoints[idx]
        local lp = hp.localPosition
        local lpDist = math.sqrt(lp.x * lp.x + lp.y * lp.y + lp.z * lp.z)
        local bodyLocalPos = lp
        if lpDist > 0.0001 and lpDist < minLocalDist then
            local s = minLocalDist / lpDist
            bodyLocalPos = Position(lp.x * s, lp.y * s, lp.z * s)
        end
        local worldPos = rbCmp.toWorldScaled and rbCmp:toWorldScaled(bodyLocalPos) or body:getPos()
        local turretEnt = TurretEntity(hp.mountId, bodyLocalPos, meshes, {
            position = worldPos,
            localRotation = identityRot,
            scale = turretScale,
            weaponId = weaponId,
            weaponRef = weapon.weaponRef,
            mountSizeClass = hp.mountSizeClass or "M",
            mountRole = hp.mountRole or "point_defense",
            traverseRate = weapon.tracking and weapon.tracking.traverseRate,
        })
        Registry:attachEntity(station, turretEnt)
        local turretCmp = turretEnt:get(ConstructComponents.Turret)
        local turretRbCmp = turretEnt:get(PhysicsComponents.RigidBody)
        local turretBody = turretRbCmp and turretRbCmp:getRigidBody()
        if turretCmp and turretBody then
            ---@type WeaponMount
            local mountRecord = {
                mountId = hp.mountId,
                entity = turretEnt,
                component = turretCmp --[[@as TurretComponent]],
                body = turretBody,
                localPosition = Vec3f(bodyLocalPos.x, bodyLocalPos.y, bodyLocalPos.z),
                bodyLocalPosition = bodyLocalPos,
                localRotation = identityRot,
                surfaceNormal = hp.surfaceNormal,
                mountSizeClass = hp.mountSizeClass or "M",
                mountRole = hp.mountRole or "point_defense",
                parentBody = body,
                weaponId = weaponId,
                weaponRef = weapon.weaponRef,
            }
            mountIds[#mountIds + 1] = hp.mountId
            turrets[#turrets + 1] = mountRecord
            turretsById[hp.mountId] = mountRecord
            loadout[#loadout + 1] = { mountId = hp.mountId, weapon = weapon }
        end
    end
    if #mountIds == 0 then return nil end

    local fireMode = (weapon.firePolicy and weapon.firePolicy.defaultMode) or Enums.Weapon.FireMode.Volley
    local control = station:add(ConstructComponents.WeaponControl(fireMode, mountIds))
    local capacitor = station:add(ConstructComponents.WeaponCapacitor({
        banks = {
            {
                id = "station_defense",
                maxCharge = 80.0 * turretCount,
                chargeRate = 24.0 * turretCount,
            },
        },
    }))
    local trackingCmp = station:add(ConstructComponents.WeaponTracking({}))
    local targeting = station:add(ConstructComponents.Targeting(weapon.range))
    if targeting then
        targeting:setAutoAcquireEnabled(true)
    end

    local construction = {
        ship = station,
        shipHandle = { root = station, rigidBody = body, bodyComponent = rbCmp },
        shipBody = body,
        shipRadius = radius,
        control = control,
        capacitor = capacitor,
        weaponTrackingComponent = trackingCmp,
        targeting = targeting,
        turrets = turrets,
        turretsById = turretsById,
        mountIds = mountIds,
        loadout = loadout,
        defaultWeapon = weapon,
    }

    ---@cast construction ArmedShipConstruction
    local battery = self.weaponCombat:addBattery(WeaponBattery(construction, {
        name = (stationLabel or "Station") .. " battery",
        aiActive = true,
        team = team,
        hostileTeams = hostileTeams,
    }))
    station.weaponBattery = battery
    return battery
end

--- Spawn stations near planets.
function Meridian:spawnStations()
    self.stations = {}
    -- What this system's moons hold, for the lunar operations and crews
    -- (before the trade hub is given its lines)
    self:recordMoons()
    local cfg = self.cfg

    local system = self.galaxy and self.galaxy.systems[self.currentSystemId]
    local usedNames = {}
    local numStations = math.min(cfg.maxStations, #self.planets)
    for i = 1, numStations do
        local planet = self.planets[i]
        local transform = planet:get(PhysicsComponents.Transform)
        ---@cast transform -nil
        local planetPos = transform:getPos()
        local planetScale = transform:getScale()

        local orbitDist = planetScale * cfg.stationOrbitMult
        local angle = (i - 1) * math.pi * 0.7
        local stationPos = Position(
            planetPos.x + math.cos(angle) * orbitDist,
            planetPos.y,
            planetPos.z + math.sin(angle) * orbitDist
        )

        local hasHideout = self.systemHasHideout and self:systemHasHideout(numStations)
        ---@type string
        local stationArchetype
        if i == 1 then
            stationArchetype = "tradeHub"
        elseif hasHideout and i == numStations then
            stationArchetype = "hideout"
        elseif i == 2 then
            stationArchetype = "refinery"
        elseif i == 3 then
            stationArchetype = "shipyard"
        else
            stationArchetype = "miningOutpost"
        end
        local station = StationGenerator:createStation(self.rng:get31(), {
            archetype = stationArchetype,
            position = stationPos,
            scale = cfg.stationScale,
            isKinematic = true,
        })

        local stationRbCmp = station:get(PhysicsComponents.RigidBody)
        if stationRbCmp and stationRbCmp:getRigidBody() then
            self.world:addRigidBody(stationRbCmp:getRigidBody())
        end

        -- A shop and a factory floor: what it makes, and what it opens with
        -- (the ores of this system, so there is something to trade on day one)
        station:add(EconomyComponents.Stock())
        station:add(EconomyComponents.Workforce(ProductionSystem.standingCrew(station.stationArchetype)))
        station:add(EconomyComponents.OrderBook())
        station.isTradeHub = (i == 1)
        local _, hostilityIdx = self:currentHostility()
        station.systemHostility = hostilityIdx
        station.systemRuleset = system and system.ruleset and system.ruleset.name or nil
        local oreIds = self:systemOreIds()
        local op = i == 1 and LunarOps.at(self.currentSystemId or 1)
        station.lunarMineral = op and op.itemId or nil
        station.remnantSupply = i == 1 and require("Modules.Economy.Managers.RemnantOps").supplies(self.galaxy,
            self.currentSystemId or 1, hostilityIdx) or nil
        ProductionSystem:assign(station, self.rng, i == 1 or station.stationArchetype == "shipyard", oreIds, station.stationArchetype)
        StationTradeSystem:stock(station, self.rng, oreIds)

        table.insert(self.stations, station)
        local stationLabel = StationNames.forStation(system, i, {
            station = station,
            fallbackSeed = self.seed,
            used = usedNames,
        })
        self:attachStationWeaponBattery(station, stationLabel, hostilityIdx, i)
        table.insert(self.labeledEntities, { entity = station, label = stationLabel, category = "station" })
        ---@type { tick?: fun(p?: number) }|nil
        local ls = package.loaded["UI.LoadingScreen"]
        if ls and ls.tick and numStations > 0 then
            ls.tick(0.65 + 0.08 * (i / numStations))
        end
    end
    self:spawnPlayerStations()
end

--- The player's outposts in this system (PlayerStations), built from their
--- records where they were deployed. They are kept apart from
--- `self.stations`, whose keys are their places in the generated list.
function Meridian:spawnPlayerStations()
    self.playerStationEntities = self.playerStationEntities or {}
    ---@type { tick?: fun(p?: number) }|nil
    local ls = package.loaded["UI.LoadingScreen"]
    for _, record in ipairs(PlayerStations:inSystem(self.currentSystemId or 1)) do
        self:buildPlayerStation(record)
        if ls and ls.tick then ls.tick() end
    end
end

--- Build one outpost's entity: a station of its own seed, a book for its
--- market and a store (empty: an outpost's goods are the owner's, in its
--- hangar). No crew and no production of its own: its lines are the owner's.
---@param record PlayerStation
---@return Entity station
function Meridian:buildPlayerStation(record)
    local p = record.position
    local archetype = "outpost"
    if record.kind == "hideout" then
        archetype = "hideout"
    elseif record.kind == "refinery" and type(record.anchorId) == "string" and record.anchorId:sub(1, 2) == "b:" then
        archetype = "miningOutpost"
    end
    local station = StationGenerator:createStation(1000003 * record.id + 17, {
        archetype = archetype,
        position = Position(p.x, p.y, p.z),
        scale = self.cfg.stationScale * (Config.game.outposts.scale or 0.8),
        isKinematic = true,
    })
    local rbCmp = station:get(PhysicsComponents.RigidBody)
    if rbCmp and rbCmp:getRigidBody() then
        self.world:addRigidBody(rbCmp:getRigidBody())
    end
    station:add(EconomyComponents.Stock())
    station:add(EconomyComponents.OrderBook())
    ---@type OutpostEntry
    local entry = { entity = station, record = record }
    table.insert(self.playerStationEntities, entry)
    local r, g, b = Factions.color(Factions.Player)
    table.insert(self.labeledEntities, { entity = station, label = record.name, color = { r, g, b }, category = "station" })
    self:buildOutpostDefense(entry)
    return station
end

------------------------------------------------------------------------------
-- Bumps: a knock, not a tumble
------------------------------------------------------------------------------

local ffi = require("ffi")

--- The address of a rigid body, to compare two (cdata of either kind).
---@param body RigidBody|ffi.cdata*|nil
---@return ffi.cdata*|nil
local function addressOf(body)
    return body ~= nil and ffi.cast("uintptr_t", body) or nil
end

--- The player's hull's body, and its spin and velocity before the physics
--- step (`softenCollisions` compares them after).
function Meridian:beforeCollisions()
    local rbCmp = self.playerShip and self.playerShip:isValid() and self.playerShip:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    local pre = self.preStep or {}
    self.preStep = pre
    pre.rb = rb or nil
    if not rb then return end
    pre.spin = rb:getVelocityA(pre.spin)
    pre.vel = rb:getVelocity(pre.vel)
end

--- After the physics step: if the player's hull touched anything, hold the
--- change the contact made to its spin and speed to a knock
--- (Config.game.shipFlight.bump*). The hull is light to turn, so an
--- off-centre contact would otherwise spin it far faster than steering can
--- bring it back.
function Meridian:softenCollisions()
    local pre = self.preStep
    local rb = pre and pre.rb
    local spin0 = pre and pre.spin
    local v0 = pre and pre.vel
    if not rb or not spin0 or not v0 then return end
    ---@cast rb RigidBody
    local me = addressOf(rb)
    local touched = false
    ---@type RigidBody|nil
    local otherBody = nil
    local collision = Collision()
    while self.world:getNextCollision(collision) do
        local b0, b1 = collision.body0, collision.body1
        local b0Me = addressOf(b0) == me or (b0 ~= nil and b0:getParentBody() ~= nil and addressOf(b0:getParentBody()) == me)
        local b1Me = addressOf(b1) == me or (b1 ~= nil and b1:getParentBody() ~= nil and addressOf(b1:getParentBody()) == me)
        if b0Me then
            touched, otherBody = true, b1
            break
        elseif b1Me then
            touched, otherBody = true, b0
            break
        end
    end
    if not touched then return end
    -- Soft muted shield deflection bump on contact (longer cooldown so grazing rocks doesn't spam)
    require("Shared.Audio.Sfx").play("shield_fizz", 0.32, 0.85)
    -- Localized shield hex ripple at the contact side
    local now = self.simTime or 0
    if self.playerShip and self.playerShip:isValid() and now - (self._lastBumpShieldAt or -10) >= 0.45 then
        self._lastBumpShieldAt = now
        local shipPos = rb:getPos()
        ---@type number
        local dx = 0
        ---@type number
        local dy = 0
        ---@type number
        local dz = 1
        if otherBody then
            local oPos = otherBody:getPos()
            dx, dy, dz = oPos.x - shipPos.x, oPos.y - shipPos.y, oPos.z - shipPos.z
            local len = math.sqrt(dx * dx + dy * dy + dz * dz)
            if len > 1e-6 then dx, dy, dz = dx / len, dy / len, dz / len end
        end
        local r = rb:getBoundingRadius() * 1.05
        local hitPos = Position(shipPos.x + dx * r, shipPos.y + dy * r, shipPos.z + dz * r)
        local ImpactEffectEntity = require("Modules.Constructs.Entities.ImpactEffectEntity")
        self._bumpImpactSerial = (self._bumpImpactSerial or 900000) + 1
        ImpactEffectEntity(self._bumpImpactSerial, {
            position = hitPos,
            color = Color(0.35, 0.78, 1.0, 1.0),
            intensity = 0.0,
            radius = 0.001,
            duration = 0.55,
            shieldOf = self.playerShip,
        })
    end

    local cfg = Config.game.shipFlight
    --- `before` plus the change, the change no longer than `limit`.
    ---@param before Vec3f
    ---@param after Vec3f
    ---@param limit number
    ---@return Vec3f|nil
    local function held(before, after, limit)
        local dx, dy, dz = after.x - before.x, after.y - before.y, after.z - before.z
        local len = math.sqrt(dx * dx + dy * dy + dz * dz)
        if len <= limit or len < 1e-9 then return nil end
        local k = limit / len
        return Vec3f(before.x + dx * k, before.y + dy * k, before.z + dz * k)
    end
    local spin = held(spin0, rb:getVelocityA(), cfg.bumpSpin or 0.35)
    if spin then rb:setVelocityA(spin) end
    local speed0 = math.sqrt(v0.x * v0.x + v0.y * v0.y + v0.z * v0.z)
    local vel = held(v0, rb:getVelocity(),
        math.max(cfg.bumpSpeedMin or 0.05, speed0 * (cfg.bumpSpeedShare or 0.6)))
    if vel then rb:setVelocity(vel) end
end

end
