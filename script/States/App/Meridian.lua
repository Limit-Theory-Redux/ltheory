-- Meridian: the main game state. Flow: main menu (HmGui) -> New Game
-- -> startGame(seed) builds the scene through UniverseManager + Rulesets
-- + SolarSystemVisualizer, then renders via RenderCoreSystem with HUD,
-- system maps, and player ship control.

---@class (exact) Meridian : Application
---@field public npcs NpcSystem|nil
---@field public statusLines (fun())|nil this frame's status lines, drawn over the UI (drawStatusLines)
---@field public galaxy Galaxy|nil the galaxy of the game being played
---@field public player PlayerController|nil
---@field public playerShip Entity|nil
---@field public playerBattery WeaponBattery|nil
---@field public currentSystemId integer|nil
---@field public seed GameSeed|nil
---@field public simTime number|nil
---@field public universe Entity|nil
---@field public starEntity Entity|nil
---@field public labeledEntities WorldLabel[]
---@field public beltEntities Entity[]|nil
---@field public stations Entity[]|nil
---@field public gates JumpGatePlacement[]|nil
---@field public docked StationDock|nil the station the player is docked at
---@field public _jumpFsm StateMachine|nil formal jump sequence state machine
---@field public jump MeridianJump|nil a jump under way
---@field public jumpDepart { gate: JumpGatePlacement|{ destination: GalaxySystem }, drive: boolean|nil, from: integer, to: integer, left: number }|nil the view fading into a jump's loading screen
---@field public arrivalGrace { left: number }|nil just arrived and unseen while holding still
---@field public target Entity|nil
---@field public selectedTarget Entity|{ entity?: Entity, [string]: unknown }|nil
---@field public buildTask thread|nil
---@field public _sceneBuildFsm StateMachine|nil formal cooperative scene build state machine
---@field public _sceneBuild MeridianSceneBuild|nil queued scene build waiting for delay frames
---@field public loading boolean|nil true while a saved game is being restored
---@field public startingUp boolean|nil true while a new or loaded game is starting up
---@field public ui UiOverlayCoordinator|nil
---@field public mapState SystemMapState|nil
---@field public galaxyMapState GalaxyMapState|nil
---@field public hudHidden boolean|nil
---@field public playerDead MeridianPlayerDeath|nil
---@field public gpuLostHandled boolean|nil the lost GPU device was dealt with (saved, said)
---@field public newGameProblem string|nil why Start refused (all pilot slots taken)
---@field public saveSlot string|nil the character's save slot (SaveGame.SLOTS): the game saves itself there
---@field public systemBanner number|nil
---@field public bountyRng RNG|nil
---@field public lawRng RNG|nil
---@field public hunterTimer number|nil
---@field public interactHold number|nil seconds F has been held on a hold-to-do interaction
---@field public _harvestFsm StateMachine|nil formal harvesting tool state machine
---@field public _harvestJob HarvestJob|nil active harvesting job payload (nil when idle)
---@field public interactHeld boolean|nil it went off and F is still down
---@field public academyPoll number|nil seconds to the Academy's next poll
---@field public cloak MeridianCloak|nil
---@field public attacking boolean|nil
---@field public lookingAt Entity|nil
---@field public afterInit fun(self: Meridian)|nil a test state's own set-up, run at the end of onInit
---@field public autostartScenario Scenario|nil a test state's: start straight into this scenario
---@field public autostartSeed GameSeed|nil a test state's: with this seed
---@field public debugGod boolean|nil the debug menu's god mode: no damage, no pirates' ambushes
---@field public savedStationStock table<string, { units?: table<integer, integer> }>|nil a loaded game's station stock by station key, until each station is built
---@field public windowFocused boolean|nil
---@field public playerStationEntities OutpostEntry[]|nil the outposts in this system
---@field public lastProblem string|nil
---@field public planets Entity[]|nil
---@field public starSystem Entity|nil
---@field public travelBodies MeridianTravelBody[]|nil
---@field public targets TargetListEntry[]|nil
---@field public weaponGroups table<string, integer>|nil
---@field public battleLog BattleLogEntry[]|nil
---@field public forceRecords table<integer, NpcRecord>|nil
---@field public armyRecords table<integer, NpcRecord>|nil
---@field public lunarBeams table<NpcRecord, MiningBeam>|nil
---@field public sceneEntities { entity: Entity, ownsBody?: boolean }[]|nil
---@field public sceneConstructs ConstructHandle[]|nil
---@field public preStep MeridianPreStep|nil
---@field public _outpostIncomeTimer number|nil
---@field public revealedHideouts table<string, boolean>|nil
---@field public hostilityAccepted table<string, boolean>|nil
---@field public surveyedRocks table<MiningRock, boolean>|nil
---@field public jumpFade number|nil
---@field public plumeShips { entity?: Entity, team?: string }[]|nil
---@field public messageLog { text: string, color?: Color, at: number, count?: integer }[]|nil
---@field public messageLogVersion integer|nil
---@field public lunarOp { op: LunarOp, record: NpcRecord|nil, acc: number }|nil
---@field public gateRefusedUntil number|nil sim time until which a refused gate stays quiet
---@field public gateSpool { gate: JumpGatePlacement, left: number }|nil
---@field public driveJump MeridianDriveJump|nil
---@field public voiceState MeridianVoiceState|nil
---@field public scenarioData MeridianScenarioData
---@field public _actionBarSyncShip PlayerShip|nil
---@field public _actionBarSyncEntity Entity|nil
---@field public _actionBarSyncRevision integer|nil
---@field public _actionSlotPool table<integer, ActionSlotState>|nil
---@field public _renderFrame integer|nil
---@field public _weaponMountsCachedFrame integer|nil
---@field public _weaponMountsCachedBattery WeaponBattery|nil
---@field public _weaponMountsCachedShip Entity|nil
---@field public _weaponMountsCachedTarget Entity|nil
---@field public _weaponMountsBeaming table<string, boolean>|nil
---@field public _weaponMountsBeamingKeys string[]|nil
---@field public _weaponMountsPool WeaponMountStatus[]|nil
---@field public _weaponMountsList WeaponMountStatus[]|nil
---@field public _bumpImpactSerial integer|nil
---@field public _lastBumpShieldAt number|nil
---@field public _postSimTunnel integer|nil
---@field public _prevDriveState string|nil
---@field public _simTunnel integer|nil
---@field public arrivalAction { kind: string, entity?: Entity, kind_?: string, anchor?: OutpostAnchor, dockTimer?: number }|nil
---@field public cfg { defaultSeed: integer, shipSpawnOffset: number, starSpawnOffset: number, maxStations: integer, stationScale: number, stationOrbitMult: number }
---@field public confirmation { kind: string, faction?: string, anywhere?: boolean, title: string, lines: string[], confirm: string, cancel: string, onConfirm: fun(), onCancel?: fun() }
---@field public constructManager ConstructManager|nil
---@field public convoyRng RNG|nil
---@field public course integer[]|nil
---@field public dockFade { kind: string, label: string, fsm: StateMachine, phase: string, elapsed: number, outDur: number, holdDur: number, inDur: number, onBlack?: fun() }|nil
---@field public flow GameFlow|nil
---@field public followers FollowerEntry[]|nil
---@field public gateWatch JumpGateWatch|nil
---@field public homeStation SavedHomeStation|nil
---@field public jumpDriveReady number|nil
---@field public jumpGates JumpGatePlacement[]|nil
---@field public lastScanAt number|nil
---@field public leadTimer number|nil
---@field public liveLogisticsMarket LogisticsMarket|nil
---@field public lookReturnMode integer|nil
---@field public lootRng RNG|nil
---@field public marketIntelTimer number|nil
---@field public menuOrbitAngle number
---@field public menuOrbitPitch number
---@field public menuOrbitRadius number
---@field public menuOrbitSpeed number
---@field public menuPlanetPos Position
---@field public menuSeed GameSeed|nil
---@field public menuWorld Physics|nil
---@field public miningScan number|nil
---@field public miningTarget MineableRockInfo|nil
---@field public npcLossHooked boolean|nil
---@field public orbiters OrbiterEntry[]|nil
---@field public parkedTradeTimer number|nil
---@field public pendingHomeDock boolean|nil
---@field public pendingShipChange { ship?: PlayerShip, debugHull?: HullDefinition, debugRebuild?: boolean, hull?: HullDefinition }|nil
---@field public pilotName string|nil
---@field public playerMounts table<string, WeaponMount>|nil
---@field public playerShipHandle ConstructHandle|nil
---@field public playerShipSpec { shipType: integer, hullIdx: integer, seed: GameSeed }
---@field public playerTurretRiders TurretRider|nil
---@field public revengeTimer number|nil
---@field public rng RNG|nil
---@field public rockTarget MineableRockInfo|nil
---@field public salvageTarget SalvageHulk|nil
---@field public scanNoticeAt number|nil
---@field public scenario Scenario|nil
---@field public sensorTimer number|nil
---@field public _cachedMapNpcs MeridianMapEntry[]|nil
---@field public skybox Entity|nil
---@field public startScenarioId string|nil
---@field public startSettings CustomSettings|nil
---@field public staticStarSystem boolean|nil
---@field public systemOrigin Position|nil
---@field public targetFaction string|nil
---@field public targetName string|nil
---@field public wageTimer number|nil
---@field public warpFlash number|nil
---@field public warpSettle number|nil
---@field public weaponCombat WeaponCombatSystem|nil
---@field public weaponGroupEnabled table<integer, boolean>|nil
---@field public world Physics|nil
--- A game's seed: a uint64 from the engine's RNG (boxed cdata, not a Lua
--- number: tonumber it, or keep to + - * %, before maths that need a number),
--- or a plain number (a fixed test seed). SaveGame.packSeed keeps it exactly.
---@alias GameSeed integer|uint64

--- A large celestial body tracked for travel-drive avoidance and surface scans.
---@class (exact) MeridianTravelBody : TravelDriveBody
---@field name? string

--- Pre-physics-step snapshot of the player's rigid body for collision softening.
---@class (exact) MeridianPreStep
---@field rb? RigidBody|nil
---@field spin? Vec3f|nil
---@field vel? Vec3f|nil

--- Active jump-drive charge state.
---@class (exact) MeridianDriveJump
---@field to integer destination system id
---@field time number seconds remaining before jump

--- Per-tick ship voice transition state (ShipVoiceHooks.lua).
---@class (exact) MeridianVoiceState
---@field ship Entity
---@field systemId integer|nil
---@field dockedOrDead boolean
---@field shieldFrac number
---@field curShield number
---@field shieldDepleted boolean
---@field hullFrac number
---@field capFrac number
---@field capWasReady boolean
---@field driveState string
---@field apActive boolean
---@field hostileCount integer
---@field hostileScanTimer number
---@field outOfRangeActive boolean
---@field apUsedWarp? boolean
---@field apLongNav? boolean

--- Per-scenario scratchpad types owned by the active scenario.
---@class (exact) ExplosionShowcaseData
---@field anchor Entity
---@field serial integer
---@field explosion Entity|nil
---@field seed GameSeed
---@field preset integer
---@field sizeScale number
---@field durationScale number
---@field frozen boolean

---@class (exact) SensorTestbedData
---@field objects { entity: Entity, handle?: ConstructHandle|nil, model?: Entity|nil, modelHandle?: ConstructHandle|nil, marker?: boolean, spec: SensorTestbedObjectSpec }[]
---@field setupIndex integer
---@field hull string
---@field wantTarget Entity|boolean|nil
---@field tuning { shown: boolean, selected: integer, repeatIn: number }
---@field scanFrames? integer

---@class (exact) MoonShowcaseData
---@field moon Entity|nil

---@class (exact) MeridianScenarioFields : SensorTestbedData, MoonShowcaseData
---@field anchor? Position|Entity
---@field drones? WeaponTestbedDrone[]
---@field respawns? { slot: integer, time: number }[]
---@field spawnCount? table<integer, integer>
---@field droneSeeds? GameSeed[]
---@field capitalScale? number
---@field destroyed? integer
---@field battery? WeaponBattery
---@field capital? ArmedShipConstruction|nil
---@field serial? integer
---@field explosion? Entity|nil
---@field seed? GameSeed
---@field preset? integer
---@field sizeScale? number
---@field durationScale? number
---@field frozen? boolean

---@alias MeridianScenarioData MeridianScenarioFields|WeaponTestbedData|ExplosionShowcaseData

--- A jump to another system: the scene goes, then finishJump builds the
--- destination a few frames later.
---@class (exact) MeridianJump
---@field from integer|nil the system left (nil: arriving from a save)
---@field to integer the destination system
---@field name string the destination's name
---@field frames integer frames left before the build
---@field drive boolean|nil the jump drive (no gate: arrives in open space)
---@field arrival SavedPlayer|nil a loaded game's ship, placed where it was saved

---@alias SceneBuildKind "start"|"load"|"jump"

--- A queued cooperative scene build waiting for delay frames and LoadingScreen.ready().
---@class (exact) MeridianSceneBuild
---@field kind SceneBuildKind
---@field frames integer
---@field build async fun()

--- The player's ship was destroyed: the death screen's state.
---@class (exact) MeridianPlayerDeath
---@field time number seconds since
---@field killer string|nil
---@field cause string|nil environmental hazard cause when not killed by a ship
---@field hudWasHidden boolean|nil
---@field lostVouchers integer|nil
---@field nemesis string|nil the bounty target that did it, and what it became
---@field dock StationDock|nil where the pilot comes back (`settleDeath`)
---@field hullReplaced boolean|nil the lost hull was insured: a new one of it waits there
---@field newHull string|nil the hull that waits there
---@field sentHome integer|nil units a Dead Man's Covenant sent to storage there (nil: none signed)
---@field wreckItems integer|nil number of recoverable item stacks left in player wreck
---@field system string|nil the star system it was lost in
---@field hull string|nil the hull that was lost
---@field recorder FlightRecorderSummary|nil the fight that led to it (none: no fight)

--- One of the player's outposts in the scene: its station and its record.
---@class (exact) OutpostEntry
---@field entity Entity
---@field record PlayerStation
---@field defense OutpostDefense|nil its defence platform, while it is in the scene

---@class (exact) OutpostDefense
---@field handle ConstructHandle the construction's ship handle
---@field entity Entity
---@field battery WeaponBattery|nil
---@field label WorldLabel its entry in labeledEntities
---@field wreck number|nil seconds the wreck has left, once shot down

---@class (exact) MeridianCloak
---@field charge number
---@field active boolean

--- The player's ship in a save: where it was, or the station it was docked at.
---@class (exact) SavedPlayer
---@field position { x: number, y: number, z: number }|nil
---@field forward { x: number, y: number, z: number }|nil
---@field docked string|nil the station's key

-- The game is the application object itself, with the methods below
---@class (exact) Meridian
---@field mapFadeMode integer|nil the map mode the last frame drew (drawMapFade)
---@field mapFadeLeft number|nil seconds left of the map's dip
Meridian = require('States.Application')

-- Sound / persistence
local SoundManager = require('Shared.Audio.SoundManager')
local MusicPlayer = require('Shared.Audio.MusicPlayer')
local MusicDirector = require('Shared.Audio.MusicDirector')
local Sfx = require('Shared.Audio.Sfx')
local FeedbackCue = require('Shared.Audio.FeedbackCue')
local HudFocus = require("UI.HmGui.Components.Hud.HudFocus")
local RadialFlightHud = require("UI.HmGui.Components.Hud.RadialFlightHud")
local ShipVoice = require('Shared.Audio.ShipVoice')
local InitFiles = require('Core.Util.InitFiles')
local UserSettings = require('Shared.UserSettings')
local SaveGame = require('Shared.Save.SaveGame')
local SaveError = require('Shared.Save.SaveError')
local Repro = require('Shared.Tools.Repro')
local GameRules = require('Shared.GameRules')

-- UI pages (HmGui): the Main_Menu page before a game, the Gameplay page in
-- game (In_Game view with the HUD text, Paused and Controls views for the pause
-- menu). The maps and world labels are still drawn by the state's onRender
-- through the rendering systems.
local UIRouter = require('UI.HmGui.UICore.UIRouter')
local UIPageMainMenu = require('UI.HmGui.Pages.MainMenu')
local UIPageGameplay = require('UI.HmGui.Pages.Gameplay')
local UIViewInGame = require('UI.HmGui.Views.Gameplay.InGame')
local AppActions = require('Input.ActionBindings.AppActions')

-- ECS registry, physics/construct/celestial components, camera manager,
-- render core, player controller, and the simulation systems the scene
-- runs on.
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local FlightRecorder = require('Modules.Constructs.Systems.FlightRecorder')
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local CameraEntity = require('Modules.Cameras.Entities').Camera
local RenderCoreSystem = require('Modules.Rendering.Systems.RenderCoreSystem')
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local GravityWellSystem = require('Modules.Physics.Systems.GravityWellSystem')
local CelestialLightingSystem = require('Modules.Rendering.Systems.CelestialLightingSystem')
local LensFlareSystem = require('Modules.Rendering.Systems.LensFlareSystem')
local WorldLabelRenderSystem = require('Modules.UI.Systems.WorldLabelRenderSystem')
local NpcSystem = require('Modules.NPC.Systems.NpcSystem')
local TargetBrackets = require('UI.TargetBrackets')
local TextEntry = require('UI.HmGui.Components.TextEntry')
-- General actions read (updated) by their own systems, not Meridian's input
local UPDATED_ELSEWHERE = {
    CycleCamera = true,       -- PlayerController
    SensorPulse = true,       -- MeridianSensors
    SensorScan = true,        -- MeridianSensors
    RenderInfoOverlay = true, -- Application
}
local AsteroidFieldSystem = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local GeneralActions = require('Input.ActionBindings.GeneralActions')
local CursorManager = require('Input.CursorManager')
local OrbitalSystem = require('Modules.CelestialObjects.Systems.OrbitalSystem')
local SystemMap = require('Modules.CelestialObjects.Systems.SystemMap')
local MemoryReporter = require('Modules.Profiling.MemoryReporter')
local BountyBoard = require('Modules.Economy.Managers.BountyBoard')
local MeridianSensors = require('Modules.Sensors.MeridianSensors')
local ContractBoard = require('Modules.Economy.Managers.ContractBoard')
local MarketEvents = require('Modules.Economy.Managers.MarketEvents')
local Attrition = require('Modules.Economy.Managers.Attrition')
local Repairs = require('Modules.Economy.Managers.Repairs')
local PriceHistory = require('Modules.Economy.Managers.PriceHistory')
local Freight = require('Modules.Economy.Managers.Freight')
local Demand = require('Modules.Economy.Managers.Demand')
local Wanted = require('Modules.NPC.Wanted')
local GalaxyMap = require('Modules.Navigation.Systems.GalaxyMap')
local Reputation = require('Modules.NPC.Reputation')
local Polities = require('Modules.NPC.Polities')
local EnginePlumeSystem = require('Modules.Rendering.Systems.EnginePlumeSystem')
local PlayerWallet = require('Modules.Economy.Managers.PlayerWallet')
local Copy = require('Shared.Copy')
local MarketSystem = require('Modules.Economy.Systems.MarketSystem')
local GalaxyEconomy = require('Modules.Economy.Managers.GalaxyEconomy')
local ProductionSystem = require('Modules.Economy.Systems.ProductionSystem')
local CoreComponentsAll = require('Modules.Core.Components')
local Factions = require('Modules.NPC.Factions')
local AbilitySystem = require('Modules.Constructs.Systems.AbilitySystem')
local LoadingScreen = require('UI.LoadingScreen')
local GameFlow = require('States.App.GameFlow')
local Phase = GameFlow.Phase
local UiOverlayCoordinator = require('States.App.Meridian.UiOverlayCoordinator')
local MapFrame = require('UI.MapFrame')
local ExplosionEffectSystem = require('Modules.Constructs.Systems.ExplosionEffectSystem')
local CameraImpulse = require('Modules.Cameras.Managers.CameraImpulse')

-- Skybox. This state also draws from the light-transport nebula, which the
-- Legacy namespace load used to register.
require('Shared.Generation.Nebula2')

-- How a game starts (New Game's Scenario list)
local Scenarios = require('Config.Scenarios')

local rng = RNG.FromTime()

--- Free the GPU memory of a scene that was just destroyed. Its textures and
--- meshes are freed by the finalizers of their Lua objects, and the frame GC is
--- paced by Lua memory, which barely sees them (a planet's surface texture is
--- tens of MB on the GPU and a few bytes in Lua): without a full collection,
--- building a few star systems in a row runs out of GPU memory.
-- Seconds the name and hostility of a system just entered stay on screen

-- Standing changes reach the game state (registered once; the state is a
-- single object)

local function releaseGpuMemory()
    collectgarbage('collect')
    collectgarbage('collect') -- the second pass runs the finalizers queued by the first
end

--- The seed MERIDIAN_CAPTURE_SEED fixes for a render capture, if this is
--- one (MERIDIAN_CAPTURE) and it is set.
---@return GameSeed|nil
local function captureSeed()
    if not os.getenv('MERIDIAN_CAPTURE') then return nil end
    return Repro.parseSeed(os.getenv('MERIDIAN_CAPTURE_SEED'))
end

local function setMenuScale()
    -- sizes for background star system
    Config.gen.scaleSystem    = Config.gen.scaleSystemBack
    Config.gen.scalePlanet    = Config.gen.scalePlanetBack
    Config.gen.scalePlanetMod = Config.gen.scalePlanetModBack
    GameState.render.zNear    = Config.gen.zNearBack
    GameState.render.zFar     = Config.gen.zFarBack
end

function Meridian:onInit()
    -- Two actions on one key: said once, at start-up (Input/BindingConflicts)
    require("Input.BindingConflicts").report()
    -- Where the game is in its life: one state, checked moves (GameFlow)
    self.flow = GameFlow.new()
    self.ui = UiOverlayCoordinator.new(self)
    self:traceNpcLoss()
    -- Expose the scene builder to the main menu (New Game button)
    ---@param seed GameSeed|nil
    ---@param scenario Scenario|nil
    ---@param name string
    GameState.startGame = function(seed, scenario, name) self:requestNewGame(seed, scenario, name) end

    -- Presentation: borderless fullscreen with VSync off, unless user.ini says
    -- otherwise (exclusive mode forces a mode switch that lowers frame rates).
    UserSettings.useGameDisplayDefaults()
    -- Before user.ini: init lists the soundtracks that its menuTheme is matched
    -- against. The tracks get the saved volumes in loadMusic below.
    MusicPlayer:init()
    InitFiles:readUserInits()

    Window:setSize(GameState.render.resX, GameState.render.resY)
    Window:setCenteredPosition()
    -- Display mode, VSync, field of view, brightness, bloom, smoothing, texture quality
    UserSettings.applyAll()

    Window:setCursorPosition(Vec2f(GameState.ui.cursorX, GameState.ui.cursorY))
    SoundManager:init()
    MusicPlayer:loadMusic()
    -- Captures (MERIDIAN_CAPTURE) are silent: nobody listens to them, and the
    -- render validation runs a dozen in a row. (Not saved: captures never
    -- write user.ini.)
    if os.getenv('MERIDIAN_CAPTURE') then
        self:soundOff()
    end

    self:initMainMenu(true)
    -- A test state's own set-up (States/App/Tests)
    if self.afterInit then self:afterInit() end
end

---@param isAppInit boolean?
function Meridian:initMainMenu(isAppInit)
    GameState:SetState(Enums.GameStates.MainMenu)
    setMenuScale()

    -- Register UI pages once
    if isAppInit then
        UIRouter:addPage(UIPageMainMenu)
        UIRouter:addPage(UIPageGameplay)
    end
    Input:setCursorVisible(true)

    -- Capture variant (render validation): MERIDIAN_CAPTURE_VIEW picks the menu view, only under MERIDIAN_CAPTURE.
    UIPageMainMenu:setView(os.getenv('MERIDIAN_CAPTURE') and os.getenv('MERIDIAN_CAPTURE_VIEW') or "Title")

    -- Straight into a game, skipping the main menu: LTR_AUTOSTART=1 (with
    -- LTR_SCENARIO=<scenario id>, else the default scenario), or a test state
    -- that set `autostartScenario` (Testbeds/WeaponSystem, PlanetTest...).
    -- LTR_SEED fixes the seed (a crash report's repro line sets it); under
    -- MERIDIAN_CAPTURE, MERIDIAN_CAPTURE_SEED does.
    local autostart = isAppInit and self.autostartScenario
    if isAppInit and not autostart and os.getenv("LTR_AUTOSTART") == "1" then
        local id = os.getenv("LTR_SCENARIO")
        autostart = Scenarios.find(id)
        if not autostart then
            if id then Log.Warn("LTR_SCENARIO: there is no scenario '%s', starting the default one", id) end
            autostart = Scenarios.default
        end
    end
    if autostart then
        local seed = captureSeed() or Repro.envSeed() or self.autostartSeed or rng:get64()
        ---@async
        local function build() self:startGame(seed, autostart) end
        self:buildNow(build)
    elseif isAppInit and not os.getenv('MERIDIAN_CAPTURE') then
        -- Start-up: the menu's star system is built behind a loading screen,
        -- a stage a frame, so the window draws at once; the menu comes up
        -- when it is done. (Captures build it at once: they shoot a fixed frame.)
        LoadingScreen.show({ kind = "start", title = "Starting", minTime = 0,
            steps = { "Lighting the stars", "Forming the star system" } })
        ---@async
        local function build()
            self:createMenuBackground()
            UIRouter:setCurrentPage("Main_Menu")
            LoadingScreen.finish()
        end
        self:runBuild(build)
    else
        -- Back to the menu: a star system behind it, built now
        ---@async
        local function build()
            self:createMenuBackground()
            UIRouter:setCurrentPage("Main_Menu")
        end
        self:buildNow(build)
    end
end

--- Spawn the menu background star system through the modern scene pipeline
--- (UniverseManager + Rulesets + SolarSystemVisualizer) with its own camera,
--- mirroring the camera pattern of the working testbed states. Its stages
--- hand the frame back inside a build (Meridian:runBuild).
---@async
function Meridian:createMenuBackground()
    if self.menuWorld then return end
    LoadingScreen.stage("Lighting the stars", 0.1)

    self.world = Physics.Create()
    self.menuWorld = self.world

    -- Skybox + universe at menu scale (Config.gen scaleSystemBack etc.)
    setMenuScale()
    -- Capture variant (render validation): MERIDIAN_CAPTURE_SEED fixes the menu scene, only under MERIDIAN_CAPTURE.
    self.menuSeed = captureSeed() or rng:get64()
    self.seed = self.menuSeed
    self:createSkybox()
    LoadingScreen.stage("Forming the star system", 0.45)
    -- (Its seed: a ruleset need not carry one of its own; Frontier does not)
    self:generateUniverse(Scenarios.default.ruleset, self.menuSeed)

    -- Orbit camera around the first planet (same registration pattern as
    -- PlanetTest: no controller, transform driven by updateMenuCamera).
    local camEntity = CameraEntity()
    CameraManager:registerCamera("MenuCamera", camEntity)
    CameraManager:setActiveCamera("MenuCamera")

    local planetPos = Position(0, 0, 0)
    local planetRadius = 100
    if self.planets and self.planets[1] then
        local planet = self.planets[1]
        local t = planet:get(PhysicsComponents.Transform)
        if t then
            planetPos = t:getPos()
            planetRadius = math.max(t:getScale(), 100)
        end
    end
    self.menuPlanetPos = planetPos
    self.menuOrbitAngle = 0.0
    self.menuOrbitSpeed = 0.02
    self.menuOrbitPitch = 0.25
    self.menuOrbitRadius = planetRadius * 4.0
    self:updateMenuCamera(0)
end

--- Advance the menu camera on its orbit around the menu planet.
---@param dt number
function Meridian:updateMenuCamera(dt)
    if not self.menuWorld then return end

    self.menuOrbitAngle = self.menuOrbitAngle + (self.menuOrbitSpeed * (dt or 0))

    local camEntity = CameraManager:getActiveCameraEntity()
    if not camEntity then return end
    local transform = camEntity:get(PhysicsComponents.Transform)
    if not transform then return end

    local r = self.menuOrbitRadius
    local x = math.cos(self.menuOrbitAngle) * r
    local y = math.sin(self.menuOrbitPitch) * r
    local z = math.sin(self.menuOrbitAngle) * r
    local p = self.menuPlanetPos
    -- Keep full 64-bit double precision for the camera position (converting
    -- planet coords at AU distances through 32-bit Vec3f causes rapid jiggle).
    transform:setPos(Position(p.x + x, p.y + y, p.z + z))
    local lookDir = Vec3f(-x, -y, -z):normalize()
    transform:setRot(Quat.FromLook(lookDir, Vec3f(0, 1, 0)))
end

--- Tear down the menu background before the game builds its own scene.
function Meridian:cleanupMenuBackground()
    if not self.menuWorld then return end

    if self.universe then
        -- Bodies must leave the physics world before their entities die.
        ---@type { entity: Entity, rb: RigidBody }[]
        local bodies = {}
        for entity, rbCmp in Registry:iterEntities(PhysicsComponents.RigidBody) do
            local rb = rbCmp and rbCmp:getRigidBody()
            if rb then
                table.insert(bodies, { entity = entity, rb = rb })
            end
        end
        for _, b in ipairs(bodies) do
            self.menuWorld:removeRigidBody(b.rb)
        end
        Registry:destroyEntity(self.universe, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end

    -- The skybox entity is standalone (not attached to the universe).
    if self.skybox then
        Registry:destroyEntity(self.skybox, Enums.Registry.EntityDestroyMode.DestroyChildren)
        self.skybox = nil
    end

    CameraManager:destroyCamera("MenuCamera")

    self.universe = nil
    self.planets = {}
    self.labeledEntities = {}
    self.beltEntities = {}
    self.starEntity = nil
    self.menuWorld = nil
    self.world = nil

    releaseGpuMemory()
end

--- Return the UI overlay coordinator (initializing lazily if called before onInit).
---@return UiOverlayCoordinator
function Meridian:uiCoordinator()
    if not self.ui then
        self.ui = UiOverlayCoordinator.new(self)
    end
    return self.ui
end

---@return boolean
function Meridian:isMapOpen()
    return self:uiCoordinator():isMapOpen()
end

---@return boolean
function Meridian:isSystemMapOpen()
    return self:uiCoordinator():isSystemMapOpen()
end

---@return boolean
function Meridian:isGalaxyMapOpen()
    return self:uiCoordinator():isGalaxyMapOpen()
end

---@return integer
function Meridian:getMapMode()
    return self:uiCoordinator():getMapMode()
end

---@return boolean
function Meridian:isPaused()
    return self:uiCoordinator():isPaused()
end

---@return boolean
function Meridian:isHudVisible()
    return self:uiCoordinator():isHudVisible()
end

---@return boolean
function Meridian:isFlightHudVisible()
    return self:uiCoordinator():isFlightHudVisible()
end

---@return string|nil
function Meridian:getDrawerTab()
    return self:uiCoordinator():getDrawerTab()
end

---@param tab string|nil
function Meridian:setDrawerTab(tab)
    self:uiCoordinator():setDrawerTab(tab)
end

---@return boolean
function Meridian:isDebugMenuOpen()
    return self:uiCoordinator():isDebugMenuOpen()
end

---@param open boolean
function Meridian:setDebugMenuOpen(open)
    self:uiCoordinator():setDebugMenuOpen(open)
end

---@return boolean
function Meridian:isOverviewShown()
    return self:uiCoordinator():isOverviewShown()
end

--- Open the in-game pause menu (Escape). The Gameplay page's Paused view
--- provides Return to Game / Controls / Back to Main Menu / Exit.
function Meridian:openPauseMenu()
    self:uiCoordinator():openPauseMenu()
end

--- Close the in-game pause menu and resume the sim.
function Meridian:closePauseMenu()
    self:uiCoordinator():closePauseMenu()
end

--- Show the Controls (help) screen; the game stays paused.
--- The Settings screen from the pause menu (Options); its Back comes here.
function Meridian:openSettings()
    self:uiCoordinator():openSettings()
end

function Meridian:closeSettings()
    self:uiCoordinator():closeSettings()
end

function Meridian:openControls()
    self:uiCoordinator():openControls()
end

--- Back from the Controls screen to the pause menu.
function Meridian:closeControls()
    self:uiCoordinator():closeControls()
end

--- P freezes the sim without opening the pause menu.
function Meridian:togglePause()
    if self:isPaused() then return end
    if GameState.paused then
        GameState:Unpause()
    else
        GameState:Pause()
        CameraImpulse.reset()
    end
end

function Meridian:toggleHUD()
    self.hudHidden = not self.hudHidden
end

--- Tear down the gameplay scene and return to the main menu.
function Meridian:returnToMainMenu()
    SaveGame.flushAsync()
    -- The pilot as it is (a death was saved as it was settled); synchronous on shutdown
    if not self.playerDead and not self.loading and self.saveSlot then
        self:saveGame(self.saveSlot, true, false)
    end
    if self.playerDead then
        self.hudHidden = self.playerDead.hudWasHidden or false
        self.playerDead = nil
    end
    self:endGame()
    self.saveSlot = nil
    -- The menu needs a free cursor (closePauseMenu re-applied the gameplay
    -- capture); release it before switching back to the menu.
    CursorManager:free()
    self:initMainMenu()
end

--- End the game in progress: its systems stop and its scene goes. What
--- follows is the main menu, or (loading a save) another game.
function Meridian:endGame()
    self.docked = nil
    self:uiCoordinator():reset()

    if self._simTunnel then
        EventBus:unsubscribe(self._simTunnel)
        self._simTunnel = nil
    end
    if self._postSimTunnel then
        EventBus:unsubscribe(self._postSimTunnel)
        self._postSimTunnel = nil
    end

    self:destroyScene()
    if self.player then
        self.player:destroy()
        self.player = nil
    end
    self.constructManager = nil
    self.world = nil
    self.weaponCombat = nil
    RenderCoreSystem:setDebugPhysics(nil)
    -- The menu makes a skybox of its own
    if self.skybox then
        Registry:destroyEntity(self.skybox, Enums.Registry.EntityDestroyMode.DestroyChildren)
        self.skybox = nil
    end

    self.scenario = nil
    self.startSettings = nil
    GameRules:set(nil)
    UIViewInGame:setPlayer(nil)
    UIViewInGame:setOverlayLines(nil)
    MeridianSensors:reset()
    self:resetShipVoiceState(true)
    UIViewInGame:setScenarioHud(nil)
    self.playerShip = nil
    self.flow:to(Phase.Menu, "game ended")
end


function Meridian:isTravelGame()
    return self.scenario ~= nil and self.scenario.stations ~= false and self.scenario.combat ~= false
end

--- The current system's hostility level (Config.game.hostility.levels).
---@return NpcHostilityLevel|nil level, integer|nil index
function Meridian:currentHostility()
    local levels = Config.game.hostility.levels
    local system = self.galaxy and self.galaxy.systems[self.currentSystemId]
    local index = system and system.hostility or Config.game.hostility.homeLevel
    return levels[index], index
end

-- Seconds within which the same log line again stacks onto the last
local LOG_STACK_SECONDS = 60

--- Record a line in the scrollable message log without pushing a fleeting
--- bottom-of-screen alert (used for alerts routed to AckAlertsPanel).
---@param text string
---@param color ColorLike|nil
function Meridian:logMessage(text, color)
    local c = color and Color.from(color, 1.0) or Color(0.9, 0.9, 0.9, 1.0)
    self.messageLog = self.messageLog or {}
    -- The same line again soon after: one line, counted (x3), at the latest time
    local now = self.simTime or 0
    local last = self.messageLog[#self.messageLog]
    if last and last.text == text and now - last.at < LOG_STACK_SECONDS then
        last.count, last.at, last.color = (last.count or 1) + 1, now, c
        self.messageLogVersion = (self.messageLogVersion or 0) + 1
        return
    end
    table.insert(self.messageLog, { text = text, color = c, at = now })
    while #self.messageLog > 120 do table.remove(self.messageLog, 1) end
    self.messageLogVersion = (self.messageLogVersion or 0) + 1
end

--- A line in the log (status notices and the like). What the player must not
--- miss goes through `alert`.
---@param text string
---@param color ColorLike|nil
function Meridian:notify(text, color)
    self:logMessage(text, color)
end

--- Something the player tried was blocked (no tool fitted, out of reach,
--- docked): the reason in the log, in red, and the error sound.
---@param text string
function Meridian:blocked(text)
    Sfx.play("ui_error", 0.6)
    self:logMessage(text, Color(1.0, 0.45, 0.38, 1.0))
end

-- Seconds an alert's banner stays up
local ALERT_SECONDS = 6.0

--- Something the player must not miss: a banner at the top for a few seconds
--- (click to clear) and a line in the log.
---@param kicker string the banner's heading, short and in capitals
---@param text string
---@param color ColorLike|nil
function Meridian:alert(kicker, text, color)
    local c = color and Color.from(color, 1.0) or Color(0.9, 0.9, 0.9, 1.0)
    require("UI.HmGui.Components.Hud.UIJuice").banner(kicker, text, c, ALERT_SECONDS)
    self:logMessage(text, c)
end

--- A standing changed: who shoots whom changes with it, and the log says so
--- (nothing on screen to dismiss: kills change standings all the time).
---@param faction string
---@param old number
---@param new number
function Meridian:onReputationChanged(faction, old, new)
    self:refreshHostilities()
    -- A crime's few points with the pirates go unannounced
    if Wanted.quiet then return end
    local r, g, b = Factions.color(faction)
    local delta = new - old
    local name = Factions.name(faction)
    local standing = Reputation:describe(faction)
    if Reputation.cause == "drift" then
        self:logMessage(string.format("%s's grudge has cooled: %s now.", name, standing), { r, g, b })
        return
    elseif Reputation.cause == "reparations" then
        self:logMessage(string.format("%s accepts your reparations: %s now.", name, standing), { r, g, b })
        return
    end
    self:logMessage(string.format("%s %s of you (%+.2f): %s now.", name,
        delta >= 0 and "thinks better" or "thinks less", delta, standing), { r, g, b })
end

--- Wanted stars changed in a system: security turns on the player (or
--- stops), and the player hears about it.
---@param systemId integer
---@param old integer
---@param new integer
function Meridian:onWantedChanged(systemId, old, new)
    if systemId ~= self.currentSystemId then return end
    self:refreshHostilities()
    if new > old then
        self:alert("WANTED", string.format("Wanted here (%d star%s): %s.", new, new == 1 and "" or "s",
            new >= Config.game.wanted.huntersAt and "security hunters are coming for you"
            or (new == 1 and "security will attack on sight, and lawful stations fine you" or "the law is after you")),
            { 1.0, 0.35, 0.3 })
        if new >= Config.game.wanted.huntersAt then
            ShipVoice.play("bounty_on_vessel")
        elseif old == 0 and ShipVoice.timeSince("contraband_detected") > 2.0 then
            ShipVoice.play("security_hostile")
        elseif old > 0 then
            ShipVoice.play("bounty_on_vessel")
        end
    elseif new == 0 then
        self:notify("You are no longer wanted here.", { 0.6, 0.9, 1.0 })
        ShipVoice.play("wanted_cleared")
    end
end

---@param team string
---@return table<string, boolean>
local function hostileTeamSet(team)
    ---@type table<string, boolean>
    local set = {}
    for _, hostile in ipairs(Factions.hostileTeams(team)) do
        set[hostile] = true
    end
    return set
end

--- Who shoots whom, after a standing, law, diplomacy, or ownership change.
function Meridian:refreshHostilities()
    if self.npcs then self.npcs:refreshHostility() end
    if self.playerBattery then
        self.playerBattery.hostileTeams = hostileTeamSet(Factions.Player)
    end
    -- The outposts' guns engage whom the player is hostile to
    for _, entry in ipairs(self.playerStationEntities or {}) do
        local battery = entry.defense and entry.defense.battery
        if battery then
            battery.hostileTeams = hostileTeamSet(Factions.Player)
        end
    end
    ---@type table<Entity, StationDock>|nil
    local dockByEntity = nil
    local docks = self.npcs and self.npcs.places and self.npcs.places.docks
    if docks then
        dockByEntity = {}
        for _, dock in ipairs(docks) do
            if dock.entity then
                dockByEntity[dock.entity] = dock
            end
        end
    end
    for index, station in ipairs(self.stations or {}) do
        if station and station:isValid() then
            local team = self:resolveStationTeam(station, index)
            local targetable = station:get(ConstructComponents.Targetable)
            if targetable then
                targetable:setTeam(team)
            end
            local battery = station.weaponBattery
            if battery then
                battery.team = team
                battery.hostileTeams = hostileTeamSet(team)
            end
            local dock = dockByEntity and dockByEntity[station] or nil
            if dock then
                dock.faction = (team == Factions.Player) and Polities.PLAYER or team
            end
        end
    end
end

---@param ent Entity|nil
---@return Position|Vec3f|nil
local function entityWorldPos(ent)
    if not ent or not ent:isValid() then return nil end
    local rbCmp = ent:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb and rb.getPos then
        return rb:getPos()
    end
    local tr = ent:get(PhysicsComponents.Transform)
    if tr and tr.getPos then
        return tr:getPos()
    end
    return nil
end

--- A hit the weapons landed (CombatLog): the player's hits on an NPC cost
--- standing with its faction (once a second per ship, not per bolt).
---@param event CombatLogEvent
function Meridian:onCombatHit(event)
    if self.playerShip and (event.attacker == self.playerShip or event.target == self.playerShip) then
        HudFocus.wake()
        self:recordHit(event)
        if event.hazard then return end
        local isHull = (event.hullDamage or 0) > 0.5
        local incoming = event.target == self.playerShip
        local hitPos = entityWorldPos(incoming and event.attacker or event.target)
        Sfx.playSpatial(
            isHull and "hull_hit" or "shield_hit",
            hitPos,
            incoming and 0.90 or 0.50,
            0.08,
            nil,
            incoming and 0 or 100.0
        )
        if incoming then
            RadialFlightHud.recordIncomingHit(hitPos, isHull, event.damage)
            CameraImpulse.emit(isHull and "hullHit" or "shieldHit",
                isHull and (event.hullDamage or 0) or (event.damage or 0))
            if event.attacker ~= self.playerShip then
                ShipVoice.play("under_attack", { skipCue = true })
            end
        else
            RadialFlightHud.recordOutgoingHit(isHull, event.killed)
        end
    end
    if not self.playerShip or event.attacker ~= self.playerShip or not self.npcs then return end
    local record = self.npcs:recordOf(event.target)
    -- The player's own ships: friendly fire costs no standing with anyone
    if not record or record.faction == Factions.Player then return end
    local now = self.simTime or 0
    if not record.blamedAt or now - record.blamedAt >= 1.0 then
        record.blamedAt = now
        Reputation:playerDamaged(record.faction)
        -- Shooting at lawful ships is a crime (not at security already
        -- after the player: that is self-defence)
        if Wanted.isLawful(record.faction) and not (Factions.isLawful(record.faction) and Wanted:stars() >= 1) then
            Wanted:crime("hit")
        end
    end
end

--- A hit on or by the player's ship, into the flight recorder (the death
--- screen's account of the fight).
---@param event CombatLogEvent
function Meridian:recordHit(event)
    local ship = assert(self.playerShip)
    local incoming = event.target == ship
    local shield, hull = nil, 1
    if incoming then
        local defense = ship:get(ConstructComponents.Defense)
        if defense and defense:getMaxShield() > 0 then
            shield = math.max(0, defense:getCurrentShield()) / defense:getMaxShield()
        end
        local health = ship:get(CoreComponentsAll.Health)
        if health and health:getMaxHealth() > 0 then
            hull = math.max(0, health:getCurrentHealth()) / health:getMaxHealth()
        end
    end
    FlightRecorder:hit(self.simTime or 0, {
        incoming = incoming,
        -- A callsign's quotes ('Crooked Nettle') are for the HUD, not the record
        attacker = incoming and event.attacker and (self:contactName(event.attacker):gsub("^'(.*)'$", "%1")) or nil,
        weapon = event.weapon,
        hazard = event.hazard,
        damage = event.damage or 0,
        shield = shield,
        hull = hull,
        killed = incoming and event.killed or false,
    })
end

--- A killing blow (CombatLog). The player's: standing moves (the faction
--- likes the player less, its enemies more), and an outlaw's (a ship whose
--- faction the bounty issuer is hostile to) bounty is paid.
---@param event CombatLogEvent
function Meridian:onCombatKill(event)
    if not self.npcs then return end
    -- Who shot whom down, NPC or not: a pirate that kills a hauler takes
    -- its cargo home (onNpcDestroyed)
    local victim = self.npcs:recordOf(event.target)
    if victim then victim.killer = self.npcs:recordOf(event.attacker) end
    -- An outpost's guns or one of the player's own ships: an outlaw's
    -- bounty is the owner's; no standing moves
    if self:isOutpostDefense(event.attacker) or self:isPlayerUnit(event.attacker) then
        local record = self.npcs:recordOf(event.target)
        local economy = Config.game.economy
        local contract = record and BountyBoard:claim(record)
        if contract then self:announceVoucher(contract) end
        if record and Factions.isHostile(Factions.here(economy.bountyIssuer), record.faction) then
            local bounty = economy.bounties[record.role] or economy.defaultBounty
            PlayerWallet:add(bounty, "Bounty (outpost defenses): " .. record.label)
            self:logMessage(string.format("Your forces destroyed %s: bounty +%s", record.label,
                PlayerWallet.format(bounty)), { 1.0, 0.85, 0.35 })
        end
        if record then
            require("Modules.NPC.SovereignCampaign"):onNpcKilled(self, record, false)
            require("Modules.NPC.PlayerFaction"):onNpcKilled(self, record)
            require("Modules.NPC.PirateLord"):onNpcKilled(self, record)
        end
        return
    end
    if not self.playerShip or event.attacker ~= self.playerShip then return end
    local record = self.npcs:recordOf(event.target)
    if not record then return end
    record.killedByPlayer = true
    require("Modules.Constructs.Systems.ModuleTraits").onKill(self.playerShip, self)
    local contract = BountyBoard:claim(record)
    if contract then
        self:announceVoucher(contract)
    else
        ShipVoice.play("target_destroyed")
    end
    local economy = Config.game.economy
    if Factions.isHostile(Factions.here(economy.bountyIssuer), record.faction) then
        local baseBounty = economy.bounties[record.role] or economy.defaultBounty
        local Renown = require("Modules.NPC.Renown")
        local now = self.simTime or 0
        local _, hostility = self:currentHostility()
        local streakCount = Renown:recordStreakKill(now)
        local totalMult, streakMult = Renown:bountyMultiplier(hostility, now)
        local bounty = math.floor(baseBounty * totalMult + 0.5)
        PlayerWallet:add(bounty, "Bounty: " .. record.label)
        Renown:kill()
        local streakPct = math.floor((streakMult - 1) * 100 + 0.5)
        local streakTag = streakPct > 0
            and string.format(" (streak x%d +%d%%)", streakCount, streakPct)
            or ""
        self:logMessage(string.format("%s destroyed: bounty +%s%s", record.label, PlayerWallet.format(bounty), streakTag),
            { 1.0, 0.85, 0.35 })
        ContractBoard:onPirateKilled(self, record)
    else
        self:notify(record.label .. " destroyed", { 0.9, 0.9, 0.9 })
    end
    Reputation:playerDestroyed(record.faction)
    -- Pirates down firm the realm's hold here; its navy down, the clan's
    Polities:onPlayerKill(record.faction)
    require("Modules.Economy.Managers.Relief"):onKill(self, record)
    require("Modules.NPC.SovereignCampaign"):onNpcKilled(self, record, true)
    require("Modules.NPC.PlayerFaction"):onNpcKilled(self, record)
    require("Modules.NPC.PirateLord"):onNpcKilled(self, record)
    -- Killing a lawful ship is a crime; security's own the worst
    if Wanted.isLawful(record.faction) then
        Wanted:crime(Factions.isLawful(record.faction) and "killSecurity" or "kill")
    end
end

--- A bounty target down: its voucher, to cash at a station.
---@param contract BountyContract
function Meridian:announceVoucher(contract)
    FeedbackCue.emit("bounty_voucher")
    ShipVoice.play("bounty_eliminated", { skipCue = true })
    self:logMessage(string.format("%s '%s' destroyed. Return to any lawful station to redeem your reward.",
        contract.tierName or "Bounty", contract.callsign), { 1.0, 0.85, 0.35 })
    if contract.nemesis then
        self:logMessage(string.format("Your nemesis '%s' is finished.", contract.callsign), { 1.0, 0.85, 0.35 })
    end
    -- A limited-run copy of a schematic in the wreck, now and then
    -- (Config.game.progression.copyDrops)
    local drops = Config.game.progression.copyDrops
    if math.random() < drops.chance then
        local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
        local drop = PlayerBlueprints:randomDrop()
        if drop then
            local runs = math.random(drops.runs[1], drops.runs[2])
            PlayerBlueprints:grantCopy(drop.id, runs)
            local bonus = PlayerBlueprints.copyBonus()
            self:notify(string.format("Found %s of %s in the wreck, at %d%% of the fee and %d%% faster.", Copy.plural(runs, "run"), drop.displayName, math.floor(bonus.feeMult * 100 + 0.5),
                math.floor((bonus.speedMult - 1) * 100 + 0.5)), { 0.45, 0.95, 0.65 })
        end
    end
end

--- The station the player is docked at, if it keeps a shop (an NPC
--- station; not one of the player's outposts or a hideout).
---@return Entity|nil
function Meridian:dockedShop()
    local dock = self.docked
    if not dock or dock.outpost or dock.hideout or not dock.entity or not dock.entity:isValid() then
        return nil
    end
    return dock.entity
end

--- The hull points missing, what repairing them all would cost here, and
--- of what (Repairs: the station's Gravewrought Plating, else dear).
---@return number missing, number cost, RepairQuote|nil quote
function Meridian:hullRepairQuote()
    local health = self.playerShip and self.playerShip:get(CoreComponentsAll.Health)
    if not health then return 0, 0, nil end
    local missing = math.floor(health:getMaxHealth() - health:getCurrentHealth())
    if missing <= 0 then return 0, 0, nil end
    local quote = Repairs:quote(self:dockedShop(), missing)
    return missing, quote.cost, quote
end

--- Repair the hull at the station (docked): as much as the credits pay for,
--- out of the station's plating where it has some.
function Meridian:repairHull()
    local health = self.playerShip:get(CoreComponentsAll.Health)
    local missing = self:hullRepairQuote()
    if missing <= 0 then
        self:notify("The hull needs no repair.", { 0.6, 0.9, 1.0 })
        return
    end
    local station = self:dockedShop()
    local points = Repairs:affordable(station, missing, PlayerWallet:get())
    if points <= 0 then
        self:notify("Not enough credits to repair the hull.", { 1.0, 0.4, 0.3 })
        return
    end
    local cost = Repairs:quote(station, points).cost
    if not PlayerWallet:remove(cost, "Hull repair") then return end
    local quote = Repairs:apply(station, points)
    if not health then return end
    health:setCurrentHealth(health:getCurrentHealth() + points)
    self:notify(string.format("Hull repaired to %d%% for %s (%s).",
        math.floor(health:getCurrentHealth() / math.max(1, health:getMaxHealth()) * 100 + 0.5),
        PlayerWallet.format(cost), Repairs.describe(quote)), { 0.6, 0.9, 1.0 })
end

---@param data EventData
function Meridian:onRender(data)
    self._renderFrame = (self._renderFrame or 0) + 1
    -- The cursor's look: busy while a build or a loading screen runs
    local loading = LoadingScreen.current
    CursorManager:update(data:deltaTime(), self.buildTask ~= nil or (loading ~= nil and not loading.finished))

    -- A build under way: the scene is half made (no player controller yet,
    -- say), so only the loading screen over it
    if self.buildTask then
        -- (no clear: the loading screen fades in over the last frame)
        self:immediateUI(function()
            Gui:draw()
            self:drawDockFade(data:deltaTime())
            LoadingScreen.draw()
        end)
        return
    end
    if not self.playerShip then
        -- Menu phase: the background star system renders through the modern
        -- core first; the HmGui pages draw on top via Gui:draw below.
        if self.menuWorld then
            self:updateMenuCamera(data:deltaTime())
            CelestialLightingSystem:update(self.starEntity)
            RenderCoreSystem:render(data)
        else
            self:clearBackbuffer()
        end
        self:immediateUI(function()
            Gui:draw()
            self:drawDockFade(data:deltaTime())
            LoadingScreen.draw()
        end)
        return
    end

    CelestialLightingSystem:update(self.starEntity)
    if self.jumpFade then
        self.jumpFade = self.jumpFade - data:deltaTime()
        if self.jumpFade <= 0 then self.jumpFade = nil end
    end
    if self.systemBanner and not self.jump then
        self.systemBanner = self.systemBanner - data:deltaTime()
        if self.systemBanner <= 0 then self.systemBanner = nil end
    end

    -- The HUD text (In_Game view) hides with the HUD toggle and in the 3D map.
    UIViewInGame:setHudShown(not self.hudHidden)

    if self.docked and not self:isMapOpen() then
        -- Docked: the station screen is the whole picture. Nothing of the
        -- world is drawn (the scene, its flares, the names over ships and
        -- planets, the navigation lines), so none of it shows through or
        -- pokes out over the screen; the world goes on underneath.
        self:clearBackbuffer()
        self:immediateUI(function()
            Gui:draw()
            self:drawMapFade(data:deltaTime())
            self:drawDockFade(data:deltaTime())
            LoadingScreen.draw()
        end)
    else
        RenderCoreSystem:render(data)

        self:immediateUI(function()
            -- The flares go under the HUD and the pause menu
            Profiler.Begin('UI.Flares')
            LensFlareSystem:draw(self.starEntity, self.labeledEntities)
            ExplosionEffectSystem:drawFlares()
            Profiler.End()
            -- The world's labels and the navigation lines go under the UI:
            -- every panel, window and menu covers them. (Hidden while the
            -- pause menu or the Controls screen is open all the same.)
            local showHud = not self.hudHidden and not self:isPaused()
            -- Names next to ships, stations, gates and celestials: the Show
            -- HUD Indicator Names setting.
            local showLabels = showHud and GameState.ui.showIndicatorNames
            -- (cleared even with no labels: the markers drawn later keep off them)
            Profiler.Begin('UI.Labels')
            WorldLabelRenderSystem:beginFrame()
            TargetBrackets.update(self)
            if showLabels then
                -- (none for a locked target: its reticle carries its name and distance)
                WorldLabelRenderSystem:draw(self.labeledEntities, TargetBrackets.covers)
            end
            -- The reticles round the locked targets
            if showHud and not self:isMapOpen() and self:isTravelGame() then
                TargetBrackets.draw(self, Window:width(), Window:height())
            end
            -- (the nearest rocks are marked with the other things to work:
            -- UI/InteractMarkers)
            Profiler.End()

            Profiler.Begin('UI.Navigation')
            self:drawNavigation(data:deltaTime())
            Profiler.End()
            -- Both the system map and the galaxy map sit under the UI so their
            -- HmGui overlay panels (MapOverlays) and confirmation dialogs draw
            -- cleanly over the map canvas while MapFrame draws last.
            if self:isGalaxyMapOpen() then
                GalaxyMap:draw(self.galaxyMapState, 0, 0, Window:width(), Window:height())
            elseif self:isSystemMapOpen() then
                local ap = self.playerShip:get(ConstructComponents.AutoPilot)
                if ap and ap:isActive() then
                    local tPos = ap:getTargetPos()
                    local tEnt = ap:getTargetEntity()
                    if tEnt then
                        local tRb = tEnt:get(PhysicsComponents.RigidBody)
                        if tRb and tRb:getRigidBody() then tPos = tRb:getRigidBody():getPos() end
                    end
                    self.mapState.autopilotTargetPos = tPos
                    self.mapState.autopilotPos = ap.interceptPos or tPos
                else
                    self.mapState.autopilotPos = nil
                    self.mapState.autopilotTargetPos = nil
                end
                SystemMap:collectEntities(self.mapState, self.universe, self.playerShip, self:cachedMapNpcs())
                SystemMap:draw(self.mapState, 0, 0, Window:width(), Window:height())
            end
            Profiler.Begin('UI.Gui')
            Gui:draw()
            Profiler.End()
            self:drawStatusLines()
            -- The jump's fade, over everything
            self:drawJumpFade()
            self:drawMapFrame()
            self:drawMapFade(data:deltaTime())
            self:drawDockFade(data:deltaTime())
            LoadingScreen.draw()
        end)
    end
end

---@param data EventData
function Meridian:onInput(data)
    local saveProblem, saveCode = SaveGame.pollAsync()
    if saveProblem then
        Log.Error("Async save failed (%s): %s", tostring(saveCode or SaveError.Code.Unknown), tostring(saveProblem))
        if self.playerShip then
            self:notify(SaveError.format(saveCode, { action = "save" }), { 1.0, 0.4, 0.3 })
        end
    end
    ShipVoice.update(data and data:deltaTime() or 0)
    -- LTR_PROBE: a test or diagnosis script's look at the game, every frame,
    -- builds, jumps and fades included (the ship can be missing then)
    Repro.probe(self, data and data:deltaTime() or 0)
    -- The flow and the flags it stands for agree (logged once if not; not
    -- mid-build, when the flags are half set)
    if self.flow and not self.buildTask then self.flow:check(self) end
    -- A build under way or waiting for its delay frames (new game, load, jump):
    -- step or count down through SceneBuild, and skip gameplay input meanwhile
    if self:tickSceneBuild() then return end

    if self:handleAppInput() then return end

    -- A jump's fade into the loading screen: the world goes on under it, but
    -- the player's keys do nothing more here
    if self.jumpDepart then
        self:updateJumpDepart(data and data:deltaTime() or 0)
        return
    end

    if not self.playerShip then return end
    local dt = data:deltaTime()

    -- Single Escape dispatcher in UiOverlayCoordinator.
    if AppActions.Escape:isPressed() then
        self:uiCoordinator():handleEscape()
    end
    if self:isPaused() then return end
    -- Typing in a field (an order's units, the galaxy map's search): the
    -- keys are the field's (a jump drive charging goes on charging)
    if TextEntry.typing() then
        self:updateJumpDrive(dt)
        return
    end
    -- ~: the debug menu
    if Input:isPressed(Button.KeyboardBackquote) then self:toggleDebugMenu() end
    -- The ship lost: nothing but the camera (and the death screen's buttons)
    if self.playerDead then return end

    -- Every general action reads its keys once a frame here, but the ones
    -- read where they are used (UPDATED_ELSEWHERE) and the action bar's
    -- (below). An action left out of both never fires: B (the Academy), K, P
    -- and H once did nothing for that.
    ---@class (exact) MeridianActionBinding
    ---@field update fun(self: MeridianActionBinding, dt: number)
    for name, binding in pairs(GeneralActions --[[@as table<string, MeridianActionBinding>]]) do
        if not UPDATED_ELSEWHERE[name] and not name:match("^Module%d$") then binding:update(dt) end
    end
    for slot, binding in ipairs({ GeneralActions.Module1, GeneralActions.Module2,
                                  GeneralActions.Module3, GeneralActions.Module4,
                                  GeneralActions.Module5, GeneralActions.Module6,
                                  GeneralActions.Module7, GeneralActions.Module8 }) do
        binding:update(dt)
        if binding:isPressed() and not self.docked then
            self:useAction(slot)
        end
    end

    if GeneralActions.CycleMapMode:isPressed() then
        -- 2D map, then the galaxy map when there is a galaxy
        self:setMapMode((self:getMapMode() + 1) % (self.galaxy and 3 or 2))
    elseif self:isMapOpen() and Input:mouse():isPressed(MouseControl.Left) then
        -- A click on a tab of the map's top bar opens that map
        local pos = Input:mouse():position()
        local tab = MapFrame.tabAt(pos.x, pos.y)
        if tab and tab ~= self:getMapMode() then self:setMapMode(tab) end
    end

    -- The jump drive charges with a map open too (it is set from the galaxy map)
    self:updateJumpDrive(dt)

    if self:isMapOpen() then
        local ctrl = self.player:getActiveController()
        if ctrl and ctrl:isEnabled() then ctrl:disable() end
        self.player:setInputBlocked(true)

        if self:isGalaxyMapOpen() then
            -- (a question over the map holds its input until it is answered)
            if not self:confirmationShowing() then
                GalaxyMap:updateInput(self.galaxyMapState, dt)

                -- J: the jump drive to the selected system
                if GeneralActions.Jump:isPressed() and self.galaxyMapState.selectedId then
                    self:engageJumpDrive(self.galaxyMapState.selectedId)
                end
                local route = self.galaxyMapState.route
                if GeneralActions.AutoPilotToggle:isPressed() and route and #route > 0 then
                    self:setCourse(route)
                    self:closeMap()
                end
            end
        else
            SystemMap:updateInput(self.mapState, dt)

            local sel = self.mapState.selected
            if GeneralActions.AutoPilotToggle:isPressed() and sel then
                if sel.clickPos then
                    local parentEnt = sel._parentEntity
                    local localX = sel._clickLocalX
                    local localZ = sel._clickLocalZ
                    AutoPilotSystem:engagePosition(self.playerShip, sel.clickPos, nil, parentEnt, localX, localZ)
                else
                    AutoPilotSystem:engageEntity(self.playerShip, sel.entity)
                end
                self:closeMap()
            end
        end
        return
    else
        self.player:setInputBlocked(false)
    end

    -- O: orbit the locked target at optimal range, or stop (as the right-click
    -- "Orbit at optimal" does)
    if GeneralActions.OrbitTarget:isPressed() and not self.docked and not self:isMapOpen() and self.playerShip then
        self:orbitAtOptimal(nil)
    end

    -- Hold position in a gravity well: the pull cancelled, hanging over the body
    if GeneralActions.HoldPosition:isPressed() and not self.docked and not self:isMapOpen() and self.playerShip then
        if GravityWellSystem.hold then
            GravityWellSystem:setHold(false)
            self:notify("Holding position: off. The well pulls again.", { 0.75, 0.85, 1.0 })
        elseif GravityWellSystem.currentZone then
            GravityWellSystem:setHold(true)
            self:notify(string.format("Holding position over %s (Backspace to release).",
                GravityWellSystem.currentZone.parentName or "the body"), { 0.51, 0.92, 1.0 })
        else
            self:notify("Nothing to hold against: no gravity well here.", { 0.75, 0.8, 0.85 })
        end
    end

    if not self.docked and not self:isMapOpen() and self.playerShip then
        if GeneralActions.ToggleWeaponGroup1:isPressed() then self:toggleWeaponGroup(1) end
        if GeneralActions.ToggleWeaponGroup2:isPressed() then self:toggleWeaponGroup(2) end
        if GeneralActions.ToggleWeaponGroup3:isPressed() then self:toggleWeaponGroup(3) end
    end

    for _, w in ipairs({ { GeneralActions.Inventory, "inventory" }, { GeneralActions.Ship, "ship" },
                         { GeneralActions.Standings, "standings" }, { GeneralActions.Career, "career" },
                         { GeneralActions.Holdings, "holdings" }, { GeneralActions.Academy, "academy" } }) do
        if w[1]:isPressed() and self:overviewAvailable() and self:isTravelGame() then self:toggleWindow(w[2]) end
    end

    if GeneralActions.Overview:isPressed() and self:overviewAvailable() then
        self:setOverview(not self:isOverviewShown())
    end

    if GeneralActions.MessageLog:isPressed() and not self:isMapOpen() and self:isTravelGame() then
        require("UI.HmGui.Views.Gameplay.MessageLogPanel").toggle()
    end

    if Input:isPressed(Button.KeyboardHome) and not self.docked and not self:isMapOpen() and self:isTravelGame() then
        self:navigateHome()
    end

    if GeneralActions.TargetNearest:isPressed() and self:isTravelGame() and not self.docked then
        if Input:isDown(Button.KeyboardShiftLeft) or Input:isDown(Button.KeyboardShiftRight) then
            require("Modules.Sensors.SignalTracker"):cycle(self)
        elseif Input:isDown(Button.KeyboardControlLeft) or Input:isDown(Button.KeyboardControlRight) then
            self:targetNextRock()
        else
            self:targetNearestHostile()
        end
    end

    -- F: whatever is in reach (Meridian:interaction; its prompt is pinned on
    -- it). A jump is held for a moment, not tapped (its prompt's key fills up).
    local fDown = GeneralActions.Interact:isDown()
    if not fDown then self.interactHold, self.interactHeld = nil, nil end
    if self:isTravelGame() and not self:isMapOpen() then
        local it = (fDown or GeneralActions.Interact:isPressed()) and self:interaction() or nil
        if it and it.hold then
            if fDown and not self.interactHeld then
                self.interactHold = (self.interactHold or 0) + dt
                if self.interactHold >= Config.ui.general.holdToConfirm then
                    self.interactHold, self.interactHeld = nil, true
                    Sfx.play("ui_confirm", 0.6)
                    self:interact()
                end
            end
        elseif it and GeneralActions.Interact:isPressed() then
            self:interact()
        end
    end

    if GeneralActions.Hail:isPressed() and self:isTravelGame() and not self.docked then
        local demandCargo = Input:isDown(Button.KeyboardShiftLeft) or Input:isDown(Button.KeyboardShiftRight)
        self:hailTarget(demandCargo)
    end

    if GeneralActions.Cloak:isPressed() and self:isTravelGame() then
        if self.cloak.active then
            self:setCloak(false)
        elseif MeridianSensors:isCloakLocked() then
            self:notify(string.format("Cloak disrupted by active pulse (%.0fs).",
                math.ceil(MeridianSensors.pulseExposureTimer)), { 1.0, 0.85, 0.40 })
        elseif self.cloak.charge < Config.game.cloak.minCharge then
            self:notify("Cloak still charging.", { 0.7, 0.7, 1.0 })
        else
            self:setCloak(true)
        end
    end

    MeridianSensors:handleInput(self, dt)

    if self.scenario.onInput then
        self.scenario.onInput(self, dt)
    end

    if GeneralActions.ReloadShaders:isPressed() then
        local Material = require("Shared.Rendering.Material")
        Cache.ReloadShaders()
        Material.ReloadAll()
    end
end

---@param data EventData
function Meridian:onStateSim(data)
    self._weaponMountsCachedFrame = nil
    if not self.playerShip or self:isSceneTransitioning() then return end
    local dt = data:deltaTime()

    -- Static star system: skip orbital motion so bodies stay at their
    -- generated positions (deterministic scene while orbital mechanics
    -- are still being developed). Asteroid fields still follow parents.
    -- Every step of the sim is its own profiler scope (F10, or the stats
    -- server's /profile.json): the gameplay scripts are the main thread's
    -- largest cost, and without these the whole frame reads as one block.
    if not self.staticStarSystem then
        Profiler.Begin('Sim.Orbits')
        OrbitalSystem:update(self.orbiters, dt, self.followers)
        Profiler.End()
    end
    Profiler.Begin('Sim.AsteroidFields')
    AsteroidFieldSystem:updatePositions(dt)
    Profiler.End()
    Profiler.Begin('Sim.GravityWells')
    GravityWellSystem:update(dt, self.playerShip)
    -- Deep in a well, the ship is harder to see
    self:updatePlayerVisibility()
    Profiler.End()
    Profiler.Begin('Sim.AsteroidSpawns')
    AsteroidFieldSystem:update(dt, self.beltEntities, self.world, self.playerShip)
    Profiler.End()
    Profiler.Begin('Sim.MapTrails')
    -- 3D system map removed
    Profiler.End()

    MemoryReporter:update()

    Profiler.Begin('Sim.Player')
    self:checkPlayerDeath(dt)
    self.player:update(dt)
    self:updateCloak(dt)
    self:updateArrivalGrace(dt)
    self:syncActionBar()
    Profiler.Begin('Sim.Player.Sensors')
    self:updateSensors(dt)
    MeridianSensors:update(self, dt)
    -- Scans, pulses and the autopilot to a signal; pirate trails; bounty sightings
    require("Modules.Sensors.SignalTracker"):update(self, dt)
    require("Modules.Sensors.PirateIntel"):update(self, dt)
    self:updateBountyLeads(dt)
    Profiler.End()
    -- The realms and clans fight over their borders
    Profiler.Begin('Sim.Player.Factions')
    if self.galaxy then
        Polities:update(dt, self.seed or 1)
        require("Modules.NPC.PlayerFaction"):update(self, dt)
        require("Modules.NPC.PlayerArmy"):update(self, dt)
        require("Modules.NPC.SovereignCampaign"):update(self, dt)
        require("Modules.Economy.Managers.Relief"):update(self, dt)
        require("Modules.Economy.Managers.StationEquity"):update(self, dt)
        require("Modules.NPC.PirateLord"):update(self, dt)
        require("Modules.NPC.SovereignResearch"):update(self, dt)
        -- Grudges cool (not the realms', under the Black Flag)
        local PlayerFaction = require("Modules.NPC.PlayerFaction")
        Reputation:update(dt, function(faction) return PlayerFaction:heldGrudge(faction) end)
    end
    Profiler.End()
    -- the Academy's polled task (a blueprint at Skilled)
    self.academyPoll = (self.academyPoll or 0) - dt
    if self.academyPoll <= 0 then
        self.academyPoll = 1
        require("Modules.Progression.Academy"):poll()
    end
    Profiler.Begin('Sim.Player.Work')
    self:updateMining(dt)
    self:updateSalvage(dt)
    self:updateResourceHarvesting(dt)
    if not self.playerDead then
        AbilitySystem:update(self.playerShip, dt)
        require("Modules.Constructs.Systems.ModuleTraits").update(self.playerShip, dt)
        require("Modules.Constructs.Systems.Deception").update(self, dt)
    elseif self.playerShip then
        AbilitySystem:clearShip(self.playerShip)
    end
    require("Modules.Constructs.Managers.CarrierBays").update(self)
    self:updateRevenge(dt)
    self:updateWanted(dt)
    require("Modules.NPC.Proctors").update(self, dt)
    require("Modules.NPC.StrayRaids").update(self, dt)
    -- Hot goods age on read inside StockComponent
    self:updateScans(dt)
    Profiler.End()
    -- Contracts run out; targets elsewhere may move on
    Profiler.Begin('Sim.Player.Boards')
    for _, m in ipairs(BountyBoard:update(self, dt)) do
        if m.quiet then self:logMessage(m.text, m.color) else self:notify(m.text, m.color) end
    end
    -- Station contracts run out; escorted traders keep pace and get ambushed
    for _, m in ipairs(ContractBoard:update(self, dt)) do self:notify(m.text, m.color) end
    self:updateEscorts(dt)
    self:updateMarks()
    self:updateHideouts()
    -- A ship the refit screen asked for: the rebuild happens here, not inside
    -- the screen's own draw
    self:processShipChange()
    Profiler.End()
    -- The overview: its list, the cursor it holds, and what it set going
    Profiler.Begin('Sim.Player.Overview')
    self:updateOverview(dt)
    Profiler.End()
    self.simTime = (self.simTime or 0) + dt
    self:checkGpuLost()
    -- News: market events start and end; one here re-prices the stations
    for _, m in ipairs(MarketEvents:update(self, self.simTime)) do
        require("Modules.Economy.Managers.MarketNews"):post(self, m.systemId, m.text, m.color)
    end
    if MarketEvents.liveChanged then
        MarketEvents.liveChanged = nil
        for _, d in ipairs(self.npcs and self.npcs.places and self.npcs.places.docks or {}) do
            if d.entity and d.entity:isValid() then d.entity.marketRefreshedAt = nil end
        end
    end
    -- The other systems' economies, in the background, a little each frame
    Profiler.Begin('Sim.Player.GalaxyEconomy')
    GalaxyEconomy:update(dt, self.simTime, self.currentSystemId or 1, self.galaxy,
        Config.game.galaxyEconomy.frameBudget)
    Profiler.End()
    -- Dynamic procedural soundtrack reacts to combat, warp, docking and system mood
    Profiler.Begin('Sim.Player.Music')
    MusicDirector:update(self, dt)
    Profiler.End()
    -- Ship AI voice observer for shields, hull, capacitor, warp, autopilot, hostiles
    self:updateShipVoice(dt)
    -- The player's shields recharge (DefenseComponent:update had no caller)
    local playerDefense = self.playerShip:get(ConstructComponents.Defense)
    if playerDefense and not self.docked and not self.playerDead then playerDefense:update(dt) end
    -- Debug: nothing hurts the ship
    if self.debugGod then self:debugRepair() end
    Profiler.End()
    -- NPC ships fly (kinematic) before the physics step, like scenario things
    Profiler.Begin('Sim.NPCs')
    self.npcs:update(dt)
    self:updateOutpostDefenses(dt)
    self:updatePlayerForces(dt)
    -- Sovereign Command Core (K · C): project fleetAura (+damage, +tracking, +shield regen)
    -- onto all player-owned escorts/mercenaries/drones within 60 km (6.0 GU). A
    -- Hollow Crown lends them the flagship's shield over the same distance.
    if self.playerShip and self.playerShip:isValid() and not self.docked and self.npcs then
        local loadout = self.playerShip:get(ConstructComponents.Loadout)
        local aura = loadout and loadout:getStat("fleetAura", 0) or 0
        local crown = loadout ~= nil and loadout:getStat("shieldLoan", 0) > 0
        local pPos = self:shipPosition()
        for _, npc in ipairs(self.npcs.records or {}) do
            if npc.unit and npc.entity and npc.entity:isValid() then
                local flight = npc.entity:get(ConstructComponents.ShipFlightControl)
                local inRange = false
                if (aura > 0 or crown) and pPos then
                    local tr = npc.entity:get(PhysicsComponents.Transform)
                    local nPos = tr and tr:getPos()
                    inRange = nPos ~= nil and pPos:distance(nPos) <= 6.0
                end
                if flight then flight.shieldPatron = crown and inRange and self.playerShip or nil end
                if inRange and aura > 0 then
                    if flight then
                        flight.weaponOverclockDmg = 1.0 + aura
                        flight.fireControlTrack = 1.0 + aura
                        flight._auraApplied = true
                    end
                    local def = npc.entity:get(ConstructComponents.Defense)
                    if def and def:getMaxShield() > 0 and def:getCurrentShield() < def:getMaxShield()
                        and (def:getShieldRegenDelay() or 0) <= 0
                    then
                        def:setCurrentShield(def:getCurrentShield() + def:getShieldRegen() * aura * dt)
                    end
                elseif flight and flight._auraApplied then
                    flight.weaponOverclockDmg = nil
                    flight.fireControlTrack = nil
                    flight._auraApplied = nil
                end
            end
        end
    end
    self:updateLunarOperation(dt)
    self:updateLunarBeams(dt)
    self:updateLoot(dt)
    Profiler.End()
    -- The stations' factory floors, and the goods they cannot make arriving
    Profiler.Begin('Sim.Economy')
    ProductionSystem:update(self.stations or {}, dt)
    self:updatePlayerFactories(dt)
    -- The markets beyond work through what the gate haulers took out
    Freight.update(dt)
    -- The stations' people, and their builders, use up the goods
    Demand:update(self.stations or {}, dt, self.npcs.rng, 1)
    -- The gates burn, and the Vesperate feeds them from the stations' shelves
    require("Modules.Navigation.Managers.Gatefire").update(self, dt)
    require("Modules.Navigation.Managers.GateRaids").update(self, dt)
    -- Ships lost here being built again out of the stations' stock
    for _, order in ipairs(Attrition:update(dt)) do
        if order.role == "security" and not order.shippedIn then
            require("Modules.Economy.Managers.MarketNews"):post(self, self.currentSystemId,
                string.format("%s has rebuilt a patrol ship from its own stock of parts.", self:contactName(order.station)),
                { 0.6, 0.9, 1.0 })
        end
    end
    -- The books: lapsed orders go, and the stations re-post theirs as their
    -- stock moves
    local stations, keys = self:marketStations()
    MarketSystem:update(stations, keys, dt, self.simTime or 0)
    PriceHistory:update(self, dt, self.simTime or 0)
    self.marketIntelTimer = (self.marketIntelTimer or 0) - dt
    if self.marketIntelTimer <= 0 then
        self.marketIntelTimer = Config.game.market.refreshInterval
        self:recordMarketIntel()
    end
    Profiler.End()
    if self.scenario.update then
        Profiler.Begin('Sim.Scenario')
        self.scenario.update(self, dt)
        Profiler.End()
    end
    -- Weapons: targets and turrets before the physics step, AI, aim and
    -- firing right after it (shots in flight: onStatePostSim)
    Profiler.Begin('Sim.Weapons.PreUpdate')
    self.weaponCombat:preUpdate(dt)
    Profiler.End()
    Profiler.Begin('Sim.Physics')
    self:beforeCollisions()
    self.world:update(dt)
    self:softenCollisions()
    Profiler.End()
    self:updateJumps(dt)
    if self:isSceneTransitioning() then return end -- the scene (and the scenario) just went
    Profiler.Begin('Sim.Weapons.Turrets')
    self.weaponCombat:syncTurrets()
    Profiler.End()
    Profiler.Begin('Sim.Weapons.Update')
    self.weaponCombat:update(dt)
    Profiler.End()
    if self.scenario.postUpdate then
        Profiler.Begin('Sim.Scenario.Post')
        self.scenario.postUpdate(self, dt)
        Profiler.End()
    end
end

---@param data EventData
function Meridian:onStatePostSim(data)
    self._weaponMountsCachedFrame = nil
    if not self.playerShip or self:isSceneTransitioning() then return end
    -- Projectiles, beams, expired effect lights
    Profiler.Begin('Sim.Weapons.PostUpdate')
    self.weaponCombat:postUpdate(data:deltaTime())
    Profiler.End()
    -- Explosions age, and go when they are done
    Profiler.Begin('Sim.Explosions')
    ExplosionEffectSystem:update(data:deltaTime())
    Profiler.End()
    -- Engine plumes: every ship's, by how hard it is pushing (after the
    -- step, so they sit where the ships ended up)
    Profiler.Begin('Sim.EnginePlumes')
    local ships = self.plumeShips or {}
    self.plumeShips = ships
    local n = 0
    if not self.docked and not self.playerDead then
        n = n + 1
        ships[n] = ships[n] or {}
        ships[n].entity, ships[n].team = self.playerShip, Factions.Player
    end
    for _, record in ipairs(self.npcs and self.npcs.records or {}) do
        if NpcSystem:isTargetable(record) then
            n = n + 1
            ships[n] = ships[n] or {}
            ships[n].entity, ships[n].team = record.entity, record.faction
        end
    end
    for i = #ships, n + 1, -1 do ships[i] = nil end
    EnginePlumeSystem:update(data:deltaTime(), ships)
    Profiler.End()
end

function Meridian:soundOn()
    GameState.audio.soundEnabled = true
    MusicPlayer:setVolume(MusicPlayer.lastVolume)
    ShipVoice.refreshVolume()
end

function Meridian:soundOff()
    GameState.audio.soundEnabled = false
    MusicPlayer:setVolume(0)
    ShipVoice.refreshVolume()
end

--* any operations we want to do before exiting the game
function Meridian:exit()
    SaveGame.flushAsync()
    -- A pilot in flight or docked is saved synchronously on the way out
    if self.playerShip and not self.playerDead and not self.loading and self.saveSlot then
        self:saveGame(self.saveSlot, true, false)
    end
    -- Update Session vars ; temporary until we have a save state
    GameState.player.startupCamera = GameState.player.currentCamera
    -- Write player-specific game variables to preserve them across gameplay sessions
    InitFiles:writeUserInits()

    Engine:exit()
end

------------------------------------------------------------------------------
-- Domain controllers (States/App/Meridian/*.lua)
------------------------------------------------------------------------------
local Deps = require('States.App.Meridian.Deps')
for _, modName in ipairs({
    'SaveAndLifecycle',
    'HarvestingAndTools',
    'DockingAndMarket',
    'DebugAndFleet',
    'OverviewAndAutopilot',
    'TargetingAndCombat',
    'SensorsAndHud',
    'MissionsAndLaw',
    'WorldAndScene',
    'OutpostsAndForces',
    'TravelAndJump',
    'ShipVoiceHooks',
}) do
    require('States.App.Meridian.' .. modName)(Meridian, Deps)
end

return Meridian
