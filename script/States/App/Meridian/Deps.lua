-- Shared module dependencies and scene constants for Meridian.* domain controllers.
-- Loaded once by Meridian.lua and passed to each submodule under States/App/Meridian/.

local GameFlow = require('States.App.GameFlow')

---@class (exact) MeridianDeps
---@field SoundManager SoundManager|fun(): SoundManager
---@field UIMouse UIMouse
---@field MusicPlayer MusicPlayer|fun(): MusicPlayer
---@field MusicDirector MusicDirector
---@field Sfx Sfx
---@field FeedbackCue FeedbackCue
---@field ShipVoice ShipVoice
---@field InitFiles InitFiles
---@field UserSettings { applyAll: fun(), reset: fun(group: string) }
---@field UIRouter UIRouter
---@field UIPageMainMenu UIPage
---@field UIPageGameplay UIPage
---@field UIViewInGame InGameView
---@field DrawEx DrawEx
---@field LoadingScreen LoadingScreen
---@field GameFlow GameFlow
---@field Phase table<string, string>
---@field MapFrame MapFrame
---@field Registry Registry
---@field CoreComponents { Children: ChildrenComponent, Parent: ParentComponent, Seed: SeedComponent, Tag: TagComponent, Type: TypeComponent, Empty: EmptyComponent, Health: HealthComponent, Name: NameComponent }
---@field CoreComponentsAll { Children: ChildrenComponent, Parent: ParentComponent, Seed: SeedComponent, Tag: TagComponent, Type: TypeComponent, Empty: EmptyComponent, Health: HealthComponent, Name: NameComponent }
---@field PhysicsComponents { Density: DensityComponent, Mass: MassComponent, RigidBody: RigidBodyComponent, Transform: TransformComponent }
---@field ConstructComponents { ShipData: ShipDataComponent, Engines: EnginesComponent, Defense: DefenseComponent, TravelDrive: TravelDriveComponent, AutoPilot: AutoPilotComponent, ShipFlightControl: ShipFlightControlComponent, Targetable: TargetableComponent, Turret: TurretComponent, Targeting: TargetingComponent, WeaponControl: WeaponControlComponent, WeaponCapacitor: WeaponCapacitorComponent, WeaponTracking: WeaponTrackingComponent, Beam: BeamComponent, Loadout: LoadoutComponent, StationPart: StationPartComponent, StationDrone: StationDroneComponent, FlightProfile?: { ProfileOf: fun(ship: Entity): { maxSpeed: number } } }
---@field CelestialComponents { Age: AgeComponent, Atmosphere: AtmosphereComponent, Composition: CompositionComponent, Density: DensityComponent, Eccentricity: EccentricityComponent, Gravity: GravityComponent, Luminosity: LuminosityComponent, MagneticField: MagneticFieldComponent, Metallicity: MetallicityComponent, RotationPeriod: RotationPeriodComponent, Stability: StabilityComponent, Temperature: TemperatureComponent, TidalLock: TidalLockComponent, Thickness: ThicknessComponent, AsteroidBelt: AsteroidBeltComponent, Gen: { PlanetRing: PlanetRingComponent }, Simulation: { CloudMotion: CloudMotionComponent, PlanetaryRingMotion: PlanetaryRingMotionComponent } }
---@field EconomyComponents { Expiry: ExpiryComponent, Item: ItemComponent, OrderBook: OrderBookComponent, Ownership: OwnershipComponent, PlayerBankAccount: PlayerBankAccount, Production: ProductionComponent, Quantity: QuantityComponent, Stock: StockComponent, Workforce: WorkforceComponent }
---@field RenderComponent RenderComponent|fun(meshesOrRenderFn?: MeshWithMaterial[]|RenderComponentFn): RenderComponent
---@field CameraManager CameraManager
---@field CameraEntity fun(): Entity
---@field RenderCoreSystem RenderCoreSystem
---@field PlayerController PlayerController|fun(ship: Entity, opts?: table<string, number|boolean>): PlayerController
---@field AutoPilotSystem AutoPilotSystem
---@field ShipFlightSystem ShipFlightSystem
---@field GravityWellSystem GravityWellSystem
---@field CelestialLightingSystem CelestialLightingSystem
---@field LensFlareSystem LensFlareSystem
---@field WorldLabelRenderSystem WorldLabelRenderSystem
---@field AsteroidFieldSystem AsteroidFieldSystem
---@field GeneralActions table<string, ActionBinding>
---@field CursorManager CursorManager
---@field SystemOverview SystemOverview
---@field SaveGame SaveGame
---@field Rulesets table<string, Ruleset>
---@field UniverseManager UniverseManager
---@field SolarSystemVisualizer SolarSystemVisualizer
---@field CoordinateRebaser CoordinateRebaser
---@field OrbitalSystem OrbitalSystem
---@field SystemMap SystemMap
---@field MemoryReporter { sample: fun() }
---@field ConstructManager ConstructManager|fun(registry: Registry, world: Physics): ConstructManager
---@field StationGenerator StationGenerator
---@field StationNames StationNames
---@field PlayerStations PlayerStations
---@field ActionBar ActionBar
---@field MiningBeam MiningBeam
---@field BountyBoard BountyBoard
---@field ContractBoard ContractBoard
---@field SalvageSites SalvageSites
---@field ResourceZones ResourceZones
---@field MarketEvents MarketEvents
---@field Attrition Attrition
---@field Demand Demand
---@field Freight Freight
---@field Repairs Repairs
---@field Manifests Manifests
---@field PriceHistory PriceHistory
---@field Wanted Wanted
---@field StolenGoods StolenGoods
---@field Actions { Action: NpcAction, Wait: NpcWait, MoveTo: NpcMoveTo, Attack: NpcAttack, Flee: NpcFlee, LeaveSystem: NpcLeaveSystem, Orbit: NpcOrbit, Repeat: NpcRepeat, DockAt: NpcDockAt, Undock: NpcUndock, MineAt: NpcMineAt, Convoy: NpcConvoy }
---@field PlayerForces PlayerForces
---@field LootSystem LootSystem
---@field LootData LootData
---@field Items Items
---@field GalaxyGenerator GalaxyGenerator
---@field JumpGateGenerator JumpGateGenerator
---@field JumpGateSystem JumpGateSystem
---@field GalaxyMap GalaxyMap
---@field NpcSystem NpcSystem|fun(game: Meridian): NpcSystem
---@field Comms Comms
---@field Reputation Reputation
---@field Polities Polities
---@field CombatLog CombatLog
---@field EnginePlumeSystem EnginePlumeSystem
---@field WeaponSystem WeaponSystem
---@field PlayerWallet PlayerWallet
---@field PlayerCargo PlayerCargo
---@field PlayerFactories PlayerFactories
---@field MarketSystem MarketSystem
---@field GalaxyEconomy GalaxyEconomy
---@field MarketIntel MarketIntel
---@field StationTradeSystem StationTradeSystem
---@field ProductionSystem ProductionSystem
---@field LunarOps LunarOps
---@field AsteroidOre AsteroidOre
---@field Factions Factions
---@field GunshipRecipe { build: fun(seed: GameSeed, faction: string, stats: GunshipStats, hull?: HullDefinition|nil): ArmedShipRecipe }
---@field PlayerFleet PlayerFleet
---@field ShipFittingSystem ShipFittingSystem
---@field AbilitySystem AbilitySystem
---@field Hulls Hulls
---@field Fittings Fittings
---@field ArmedShipBuilder ArmedShipBuilder
---@field WeaponBattery WeaponBattery|fun(armed: ArmedShipConstruction, opts?: WeaponBatteryOptions): WeaponBattery
---@field UniverseScaleConfig UniverseScaleConfig
---@field WeaponCombatSystem WeaponCombatSystem|fun(world: Physics): WeaponCombatSystem
---@field ExplosionEffectSystem ExplosionEffectSystem
---@field Skybox { Create: fun(seed: GameSeed): Entity }
---@field Scenarios Scenarios
---@field rng RNG
---@field REBUILD_DELAY_FRAMES integer
---@field SYSTEM_BANNER_TIME number
---@field SceneConfig { defaultSeed: integer, shipSpawnOffset: number, starSpawnOffset: number, maxStations: integer, stationScale: number, stationOrbitMult: number }
---@field releaseGpuMemory fun()
---@field setMenuScale fun()
---@field setGameScale fun()
local Deps = {
    -- Sound / persistence
    SoundManager = require('Shared.Audio.SoundManager'),
    UIMouse = require("Input.UIMouse"),
    MusicPlayer = require('Shared.Audio.MusicPlayer'),
    MusicDirector = require('Shared.Audio.MusicDirector'),
    Sfx = require('Shared.Audio.Sfx'),
    FeedbackCue = require('Shared.Audio.FeedbackCue'),
    ShipVoice = require('Shared.Audio.ShipVoice'),
    InitFiles = require('Core.Util.InitFiles'),
    UserSettings = require('Shared.UserSettings'),

    -- UI pages & helpers
    UIRouter = require('UI.HmGui.UICore.UIRouter'),
    UIPageMainMenu = require('UI.HmGui.Pages.MainMenu'),
    UIPageGameplay = require('UI.HmGui.Pages.Gameplay'),
    UIViewInGame = require('UI.HmGui.Views.Gameplay.InGame'),
    DrawEx = require('UI.DrawEx'),
    LoadingScreen = require('UI.LoadingScreen'),
    GameFlow = GameFlow,
    Phase = GameFlow.Phase,
    MapFrame = require('UI.MapFrame'),

    -- ECS & core systems
    Registry = require('Core.ECS.Registry'),
    CoreComponents = require('Modules.Core.Components'),
    CoreComponentsAll = require('Modules.Core.Components'),
    PhysicsComponents = require('Modules.Physics.Components'),
    ConstructComponents = require('Modules.Constructs.Components'),
    CelestialComponents = require('Modules.CelestialObjects.Components'),
    EconomyComponents = require('Modules.Economy.Components'),
    RenderComponent = require('Modules.Rendering.Components').Render,

    CameraManager = require('Modules.Cameras.Managers.CameraManager'),
    CameraEntity = require('Modules.Cameras.Entities').Camera,
    RenderCoreSystem = require('Modules.Rendering.Systems.RenderCoreSystem'),
    PlayerController = require('Modules.Constructs.Systems.PlayerController'),
    AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem'),
    ShipFlightSystem = require('Modules.Constructs.Systems.ShipFlightSystem'),
    GravityWellSystem = require('Modules.Physics.Systems.GravityWellSystem'),
    CelestialLightingSystem = require('Modules.Rendering.Systems.CelestialLightingSystem'),
    LensFlareSystem = require('Modules.Rendering.Systems.LensFlareSystem'),
    WorldLabelRenderSystem = require('Modules.UI.Systems.WorldLabelRenderSystem'),
    AsteroidFieldSystem = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem'),
    GeneralActions = require('Input.ActionBindings.GeneralActions'),
    CursorManager = require('Input.CursorManager'),
    SystemOverview = require('Modules.Navigation.Systems.SystemOverview'),
    SaveGame = require('Shared.Save.SaveGame'),
    Rulesets = require('Config.Gen.Rulesets'),
    UniverseManager = require('Modules.CelestialObjects.Managers.UniverseManager'),
    SolarSystemVisualizer = require('Modules.CelestialObjects.Managers.SolarSystemVisualizer'),
    CoordinateRebaser = require('Modules.CelestialObjects.Managers.CoordinateRebaser'),
    OrbitalSystem = require('Modules.CelestialObjects.Systems.OrbitalSystem'),
    SystemMap = require('Modules.CelestialObjects.Systems.SystemMap'),
    MemoryReporter = require('Modules.Profiling.MemoryReporter'),
    ConstructManager = require('Modules.Constructs.Managers.ConstructManager'),
    StationGenerator = require('Modules.Constructs.Managers.Generators.StationGenerator'),
    StationNames = require('Shared.Generation.StationNames'),
    PlayerStations = require('Modules.Economy.Managers.PlayerStations'),
    ActionBar = require('Modules.Constructs.Managers.ActionBar'),
    MiningBeam = require('Modules.Constructs.Systems.MiningBeam'),
    BountyBoard = require('Modules.Economy.Managers.BountyBoard'),
    ContractBoard = require('Modules.Economy.Managers.ContractBoard'),
    SalvageSites = require('Modules.Exploration.Managers.SalvageSites'),
    ResourceZones = require('Modules.Exploration.Managers.ResourceZones'),
    MarketEvents = require('Modules.Economy.Managers.MarketEvents'),
    Attrition = require('Modules.Economy.Managers.Attrition'),
    Demand = require('Modules.Economy.Managers.Demand'),
    Freight = require('Modules.Economy.Managers.Freight'),
    Repairs = require('Modules.Economy.Managers.Repairs'),
    Manifests = require('Modules.Economy.Managers.Manifests'),
    PriceHistory = require('Modules.Economy.Managers.PriceHistory'),
    Wanted = require('Modules.NPC.Wanted'),
    StolenGoods = require('Modules.Economy.Managers.StolenGoods'),
    Actions = require('Modules.NPC.Actions'),
    PlayerForces = require('Modules.Economy.Managers.PlayerForces'),
    LootSystem = require('Modules.Economy.Systems.LootSystem'),
    LootData = require('Shared.Data.LootData'),
    Items = require('Shared.Registries.Items'),
    GalaxyGenerator = require('Modules.Navigation.Managers.GalaxyGenerator'),
    JumpGateGenerator = require('Modules.Navigation.Managers.JumpGateGenerator'),
    JumpGateSystem = require('Modules.Navigation.Systems.JumpGateSystem'),
    GalaxyMap = require('Modules.Navigation.Systems.GalaxyMap'),
    NpcSystem = require('Modules.NPC.Systems.NpcSystem'),
    Comms = require('Modules.NPC.Comms'),
    Reputation = require('Modules.NPC.Reputation'),
    Polities = require('Modules.NPC.Polities'),
    CombatLog = require('Modules.Constructs.Systems.CombatLog'),
    EnginePlumeSystem = require('Modules.Rendering.Systems.EnginePlumeSystem'),
    WeaponSystem = require('Modules.Constructs.Systems.WeaponSystem'),
    PlayerWallet = require('Modules.Economy.Managers.PlayerWallet'),
    PlayerCargo = require('Modules.Economy.Managers.PlayerCargo'),
    PlayerFactories = require('Modules.Economy.Managers.PlayerFactories'),
    MarketSystem = require('Modules.Economy.Systems.MarketSystem'),
    GalaxyEconomy = require('Modules.Economy.Managers.GalaxyEconomy'),
    MarketIntel = require('Modules.Economy.Managers.MarketIntel'),
    StationTradeSystem = require('Modules.Economy.Systems.StationTradeSystem'),
    ProductionSystem = require('Modules.Economy.Systems.ProductionSystem'),
    LunarOps = require('Modules.Economy.Managers.LunarOps'),
    AsteroidOre = require('Shared.Helpers.AsteroidOre'),
    Factions = require('Modules.NPC.Factions'),
    GunshipRecipe = require('Modules.NPC.Managers.GunshipRecipe'),
    PlayerFleet = require('Modules.Constructs.Managers.PlayerFleet'),
    ShipFittingSystem = require('Modules.Constructs.Systems.ShipFittingSystem'),
    AbilitySystem = require('Modules.Constructs.Systems.AbilitySystem'),
    Hulls = require('Shared.Definitions.HullDefs'),
    Fittings = require('Shared.Registries.Fittings'),
    ArmedShipBuilder = require('Modules.Constructs.Managers.ArmedShipBuilder'),
    WeaponBattery = require('Modules.Constructs.Systems.WeaponBattery'),
    UniverseScaleConfig = require('Config.Gen.UniverseScaleConfig'),
    WeaponCombatSystem = require('Modules.Constructs.Systems.WeaponCombatSystem'),
    ExplosionEffectSystem = require('Modules.Constructs.Systems.ExplosionEffectSystem'),
    Skybox = require('Shared.Generation.Skybox'),
    Scenarios = require('Config.Scenarios'),

    -- Shared state & helpers
    rng = RNG.FromTime(),
    REBUILD_DELAY_FRAMES = 4,
    SYSTEM_BANNER_TIME = 6.0,
    SceneConfig = {
        defaultSeed      = 12345,
        shipSpawnOffset  = 1.3,
        starSpawnOffset  = 3.0,
        maxStations      = 2,
        stationScale     = 0.55,
        stationOrbitMult = 2.5,
    },
}

function Deps.releaseGpuMemory()
    collectgarbage('collect')
    collectgarbage('collect')
end

function Deps.setMenuScale()
    Config.gen.scaleSystem    = Config.gen.scaleSystemBack
    Config.gen.scalePlanet    = Config.gen.scalePlanetBack
    Config.gen.scalePlanetMod = Config.gen.scalePlanetModBack
    GameState.render.zNear    = Config.gen.zNearBack
    GameState.render.zFar     = Config.gen.zFarBack
end

function Deps.setGameScale()
    Config.gen.scaleSystem    = Config.gen.scaleSystemReal
    Config.gen.scalePlanet    = Config.gen.scalePlanetReal
    Config.gen.scalePlanetMod = Config.gen.scalePlanetModReal
    GameState.render.zNear    = Config.gen.zNearReal
    GameState.render.zFar     = Config.gen.zFarReal
end

return Deps
