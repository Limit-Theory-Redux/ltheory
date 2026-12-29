-- LTheoryRedux: the main game state. Flow: main menu (HmGui) -> New Game
-- -> startGame(seed) builds the scene through UniverseManager + Rulesets
-- + SolarSystemVisualizer, then renders via RenderCoreSystem with HUD,
-- system maps, and player ship control.
Namespace.LoadInline('Legacy')
Namespace.LoadInline('Legacy.Systems')

LimitTheoryRedux = require('States.Application')

-- Sound / persistence
local SoundManager = require('Legacy.Systems.SFX.SoundManager')
local MusicPlayer  = require('Shared.Audio.MusicPlayer')
local SoundVolumes = require('Shared.Audio.SoundVolumes')
local InitFiles    = require('Legacy.Systems.Files.InitFiles')
local UserSettings = require('Shared.UserSettings')
local Looks = require('Shared.Rendering.Looks')

-- UI pages (HmGui): the Main_Menu page before a game, the Gameplay page in
-- game (In_Game view with the HUD text, Paused view for the pause menu, and the
-- screens it opens). The maps are still drawn by the state's
-- onRender through the rendering systems.
local UIRouter            = require('UI.HmGui.UICore.UIRouter')
local UIPageMainMenu      = require('UI.HmGui.Pages.MainMenu')
local UIPageGameplay      = require('UI.HmGui.Pages.Gameplay')
local SettingsView        = require('UI.HmGui.Views.MainMenu.Settings')
local DebugView           = require('UI.HmGui.Views.Gameplay.Debug')
local UIViewInGame        = require('UI.HmGui.Views.Gameplay.InGame')
local ApplicationBindings = require('States.ApplicationBindings')

-- ECS registry, physics/construct/celestial components, camera manager,
-- render core, player controller, and the simulation systems the scene
-- runs on.
local Registry                 = require('Core.ECS.Registry')
local CoreComponents           = require('Modules.Core.Components')
local PhysicsComponents        = require('Modules.Physics.Components')
local ConstructComponents      = require('Modules.Constructs.Components')
local CelestialComponents      = require('Modules.CelestialObjects.Components')
local CameraManager            = require('Modules.Cameras.Managers.CameraManager')
local CameraEntity             = require('Modules.Cameras.Entities').Camera
local RenderCoreSystem         = require('Modules.Rendering.Systems.RenderCoreSystem')
local PlayerController         = require('Modules.Constructs.Systems.PlayerController')
local AutoPilotSystem          = require('Modules.Constructs.Systems.AutoPilotSystem')
local Nav                      = require('Modules.Navigation')
local ShipFlightSystem         = require('Modules.Constructs.Systems.ShipFlightSystem')
local TravelDriveSystem        = require('Modules.Constructs.Systems.TravelDriveSystem')
local GravityWellSystem        = require('Modules.Physics.Systems.GravityWellSystem')
local GroundContactSystem      = require("Modules.CelestialObjects.Systems.GroundContactSystem")
local CelestialLightingSystem  = require('Modules.Rendering.Systems.CelestialLightingSystem')
local LensFlareSystem          = require('Modules.Rendering.Systems.LensFlareSystem')
local RouteOverlayRenderSystem = require('Modules.UI.Systems.RouteOverlayRenderSystem')
local MissionRenderSystem      = require('Modules.UI.Systems.MissionRenderSystem')
local PhotoContractRenderSystem = require('Modules.UI.Systems.PhotoContractRenderSystem')
local DiscoveryRenderSystem    = require('Modules.UI.Systems.DiscoveryRenderSystem')
local GameMenu                 = require('Modules.Map.GameMenu')
local ScreenEvents             = require('Shared.Helpers.ScreenEvents')
local GalaxyRoute              = require('Modules.Travel.Managers.GalaxyRoute')
local PlayerAssets             = require('Modules.Player.Managers.PlayerAssets')
local AssetsRenderSystem       = require('Modules.UI.Systems.AssetsRenderSystem')
local ScreenProjection         = require('Shared.Helpers.ScreenProjection')
local EntityPosition           = require('Shared.Helpers.EntityPosition')
local AsteroidFieldSystem      = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local AsteroidSpinSystem       = require('Modules.CelestialObjects.Systems.AsteroidSpinSystem')
local StationMotionSystem      = require('Modules.Constructs.Systems.StationMotionSystem')
-- Subscribes itself (PreRender): a station's drones near the camera
require('Modules.Constructs.Systems.StationDroneSystem')
local GeneralActions           = require('Input.ActionBindings.GeneralActions')
local PhotoActions             = require('Input.ActionBindings.PhotoActions')
local PhotoModeSystem          = require('Modules.Cameras.Systems.PhotoModeSystem')
local PhotoLight               = require('Modules.Cameras.Managers.PhotoLight')
local CinematicDirector        = require('Modules.Cameras.Systems.CinematicDirector')
local StationViewSystem        = require('Modules.Cameras.Systems.StationViewSystem')
local CursorManager            = require('Input.CursorManager')
local UniverseManager          = require('Modules.CelestialObjects.Managers.UniverseManager')
local SolarSystemVisualizer    = require('Modules.CelestialObjects.Managers.SolarSystemVisualizer')
local PlanetSurfaceMaps        = require('Modules.CelestialObjects.PlanetSurfaceMaps')
local CoordinateRebaser        = require('Modules.CelestialObjects.Managers.CoordinateRebaser')
local OrbitalSystem            = require('Modules.CelestialObjects.Systems.OrbitalSystem')
local MapView                  = require('Modules.Map.MapView')
local Entity                   = require('Core.ECS.Entity')
local ProjectManager           = require('Modules.Projects.Managers.ProjectManager')
local FormationSystem          = require('Modules.Formations.Systems.FormationSystem')
local EngineExhaustSystem      = require('Modules.Constructs.Systems.EngineExhaustSystem')
local JumpEffectSystem         = require('Modules.Constructs.Systems.JumpEffectSystem')
local TravelSheathSystem       = require('Modules.Constructs.Systems.TravelSheathSystem')
local ProjectileRenderSystem   = require('Modules.Constructs.Systems.ProjectileRenderSystem')
local WeatherSystem            = require('Modules.Weather.Systems.WeatherSystem')
local PlanetTerrainSystem      = require('Modules.CelestialObjects.Systems.PlanetTerrainSystem')
local MemoryReporter           = require('Modules.Profiling.MemoryReporter')
local ConstructManager         = require('Modules.Constructs.Managers.ConstructManager')
local StationGenerator         = require('Modules.Constructs.Managers.Generators.StationGenerator')
local SpawnerSystem            = require('Modules.Spawning.Systems.SpawnerSystem')
local DockingSystem            = require('Modules.Docking.Systems.DockingSystem')
-- Clamps and guide lights at stations with traffic control (it subscribes when loaded).
require('Modules.Docking.Systems.DockingEffectsSystem')
-- The holograms of stations' large berths (it subscribes when loaded).
require('Modules.Docking.Systems.BerthGuideSystem')
local PlayerManager            = require('Modules.Player.Managers.PlayerManager')
local Succession               = require('Modules.Player.Managers.Succession')
local PlayerDockingSystem      = require('Modules.Player.Systems.PlayerDockingSystem')
-- The rest of the player's systems, each subscribing when loaded: its operations run step by step,
-- its security contracts, its book, its project reports, and its ships in other systems paid as
-- time passes.
require('Modules.Player.Systems')
local MissionSystem            = require('Modules.Missions').System -- the player's missions
local Comms                    = require('Modules.Comms') -- what ships and stations near say
local Discovery                = require('Modules.Discovery') -- what the player knows, and its signals
local Intel                    = require('Modules.Intel') -- what the player learned that brokers buy
local News                     = require('Modules.News') -- what happens in the galaxy, told at stations
local Diplomacy                = require('Modules.Diplomacy') -- agreements with the galaxy's realms
local DevTools                 = require('Shared.Tools.DevTools')
local DevSwitches              = require('Shared.Tools.DevSwitches')
local GateEntrySystem          = require('Modules.Travel').EntrySystem -- the player's ship through a gate
local GateManager              = require('Modules.Travel').GateManager -- the live system's gates
local PlayerArmament           = require('Modules.Player.Managers.PlayerArmament') -- the player's ship's weapons
local PlayerAim                = require('Modules.Player.Managers.PlayerAim')      -- how the player aims them
local FlightPointer            = require('Modules.Player.Managers.FlightPointer')  -- the cursor freed in flight
local PlayerMining             = require('Modules.Player.Managers.PlayerMining') -- the player's mining laser
local PlayerProspecting        = require('Modules.Player.Managers.PlayerProspecting')
local PlayerScan               = require('Modules.Player.Managers.PlayerScan')
local PlayerScanView           = require('Modules.Player.Managers.PlayerScanView')
local ShipSwitch               = require('Modules.Player.Managers.ShipSwitch')
-- What the player knows of the battles in the system, and with it the system that finds them.
require('Modules.Player.Managers.BattleReports')
-- What the player can say in a fight.
require('Modules.Player.Managers.SurrenderCalls')
-- And to a pirate realm that hails them.
require('Modules.Player.Managers.ProtectionCalls')
local RockKnowledge            = require('Modules.Economy.Managers.RockKnowledge')
local FleetGroupKeys           = require('Modules.Player.Managers.FleetGroupKeys') -- the fleet's group keys
local MiningRenderSystem       = require('Modules.UI.Systems.MiningRenderSystem')
local SlowWorldNotice          = require('Modules.UI.Systems.SlowWorldNotice')
local SimPace                  = require('Core.Util.SimPace')
local ShipActions              = require('Input.ActionBindings.ShipActions')
local WeaponCombatSystem       = require('Modules.Constructs.Systems.WeaponCombatSystem')
local ExplosionEffectSystem    = require('Modules.Constructs.Systems.ExplosionEffectSystem')
local _                        = require('Modules.Constructs.Systems.JumpEffectSystem') -- the travel drive seen from outside
local _                        = require('Modules.Constructs.Systems.JumpShockwaveSystem') -- arrivals push ships near them
local _                        = require('Modules.Constructs.Systems.TravelSheathSystem') -- ships under way wrapped in streaming light
local _                        = require('Modules.Constructs.Systems.DriveTraceSystem') -- the traces drives leave where ships jump

-- Skybox. This state also draws from the light-transport nebula, which the
-- Legacy namespace load used to register.
local Skybox = require('Shared.Generation.Skybox')
require('Shared.Generation.Nebula2')

-- How a game starts (New Game's Scenario list)
local Scenarios = require('Config.Scenarios')
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")
local HistoryTimelapse = require('UI.HistoryTimelapse')
local EnterScreen = require('UI.EnterScreen')
local SaveGame = require('Core.Save.SaveGame')
local GameSave = require('States.GameSave')
local FrameScheduler = require('Shared.Tools.FrameScheduler')
local StartupWindow  = require('Shared.Tools.StartupWindow')
local IntroSequence  = require('UI.Intro.IntroSequence')
local UIPageLoadingGame = require('UI.HmGui.Pages.LoadingGame')
local UIPageJumpTransit = require('UI.HmGui.Pages.JumpTransit')

local rng = RNG.FromTime()

-- Reused every frame: the autopilot's overlay for the maps and the flight view, and the flight view's projector.
local autopilotOverlay = {}
local flightProjector = {}

-- Scene tuning: spawn placement + station layout for this state. Camera
-- defaults and ship scale live in the generic game config (orbitCamera,
-- freeCamera, shipHulls).
local SceneConfig = {
    defaultSeed        = 12345,

    -- Ship spawn
    shipSpawnOffset    = 1.3,     -- Multiplier of planet radius (just outside the surface), without belt rocks
    starSpawnOffset    = 3.0,     -- Multiplier of star radius, without planets

    -- Station spawn
    maxStations        = 2,       -- Max stations to spawn (limited by planet count)
    stationScale       = 0.3,     -- ~3km station
    stationOrbitMult   = 2.5,     -- Multiplier of planet radius for station orbit distance
}

--- Free the GPU memory of a scene that was just destroyed. Its textures and
--- meshes are freed by the finalizers of their Lua objects, and the frame GC is
--- paced by Lua memory, which barely sees them (a planet's surface texture is
--- tens of MB on the GPU and a few bytes in Lua): without a full collection,
--- building a few star systems in a row runs out of GPU memory.
-- Frames between tearing a scene down and building it again (Regenerate): the
-- renderer keeps up to three frames in flight.
local REBUILD_DELAY_FRAMES = 4

local function releaseGpuMemory()
    if FrameScheduler:inTask() then
        -- In a task (a load, New Game), the two cycles run a slice at a time between frames: with
        -- a large world in the heap (its rings' rocks), a full collection takes most of a second.
        for _ = 1, 2 do
            for _ = 1, 100000 do
                local finished = GC.Step(256)
                FrameScheduler:checkpoint()
                if finished then break end
            end
        end
        return
    end
    collectgarbage('collect')
    collectgarbage('collect') -- the second pass runs the finalizers queued by the first
end

local function setMenuScale()
    -- sizes for background star system
    Config.gen.scaleSystem    = Config.gen.scaleSystemBack
    Config.gen.scalePlanet    = Config.gen.scalePlanetBack
    Config.gen.scalePlanetMod = Config.gen.scalePlanetModBack
    GameState.render.zNear    = Config.gen.zNearBack
    GameState.render.zFar     = Config.gen.zFarBack
end

local function setGameScale()
    -- Use the "real" system generation sizes for a gameplay star system
    Config.gen.scaleSystem    = Config.gen.scaleSystemReal
    Config.gen.scalePlanet    = Config.gen.scalePlanetReal
    Config.gen.scalePlanetMod = Config.gen.scalePlanetModReal
    GameState.render.zNear    = Config.gen.zNearReal
    GameState.render.zFar     = Config.gen.zFarReal
end

---In photo mode the world keeps the clock's speed, unless the player slows it down there.
---@diagnostic disable-next-line: duplicate-set-field
function LimitTheoryRedux:keepsClock() return PhotoModeSystem:isActive() end

---@diagnostic disable-next-line: duplicate-set-field
function LimitTheoryRedux:onInit()
    -- Expose the scene builder to the main menu (New Game button)
    GameState.startGame = function(seed, scenario) self:newGame(seed, scenario) end
    -- The save sections of the game itself (seed, scenario, galaxy, the player's ship) read this state.
    GameSave.attach(self)

    -- Presentation: borderless fullscreen with VSync off, unless user.ini says
    -- otherwise (exclusive mode forces a mode switch that lowers frame rates).
    UserSettings.useGameDisplayDefaults()
    -- The window shows once the menu (or the loading screen) is drawn. Soon after, StartupWindow logs
    -- LTR_LAUNCHER_READY; the launcher waits for that line only if it finds its text in this file.
    StartupWindow.hold()
    -- Before user.ini: init lists the soundtracks that its menuTheme is matched
    -- against. The tracks get the saved volumes in loadMusic below.
    MusicPlayer:init()
    InitFiles:readUserInits()
    -- A test run (LTHEORY_MUTE, or LTHEORY_BACKGROUND, a run nobody watches) makes no sound, and
    -- leaves the player's settings as it found them: it doesn't write user.ini when it ends.
    if os.getenv("LTHEORY_MUTE") or os.getenv("LTHEORY_BACKGROUND") then
        self.testRun, self.unattended = true, true
        GameState.audio.soundEnabled = false
        GameState.audio.masterVolume = 0
        MusicPlayer.volume = MusicPlayer:getEffectiveVolume()
        MusicPlayer:setGlobalVolume()
    end

    Window:setSize(GameState.render.resX, GameState.render.resY)
    Window:setCenteredPosition()
    -- Display mode, VSync, field of view, brightness, bloom, smoothing, texture quality
    UserSettings.applyAll()

    Window:setCursorPosition(Vec2f(GameState.ui.cursorX, GameState.ui.cursorY))
    SoundManager:init()
    MusicPlayer:loadMusic()
    SoundVolumes.apply(0)
    require('Modules.Audio.Systems.SoundSystem'):prepare()
    -- Captures (LTHEORY_CAPTURE) are silent: nobody listens to them, and the
    -- render validation runs a dozen in a row. (Not saved: captures never
    -- write user.ini.)
    if os.getenv('LTHEORY_CAPTURE') then
        self:soundOff()
    end

    -- The pipelines the game draws with are made ahead from here, while the menu shows (every
    -- material's, the lane's, those the game ships and those earlier runs learned), and the driver's
    -- compiled pipelines are kept across runs where it keeps them (Vulkan).
    Renderer:setPipelineCacheDir(Config.paths.files)
    require('Modules.Travel.Managers.LaneScene').prewarm()
    require('Modules.Travel.Systems.OwnWormholeSystem').prewarm()
    require('Modules.Sights').System.prewarm()
    RenderCoreSystem:warmLearned()

    self:initMainMenu(true)
end

function LimitTheoryRedux:initMainMenu(isAppInit)
    GameState:SetState(Enums.GameStates.MainMenu)
    setMenuScale()

    -- Register UI pages once
    if isAppInit then
        UIRouter:addPage(UIPageMainMenu)
        UIRouter:addPage(UIPageGameplay)
        UIRouter:addPage(UIPageLoadingGame)
        UIRouter:addPage(UIPageJumpTransit)
    end
    Input:setCursorVisible(true)

    -- Capture variant (render validation): LTHEORY_CAPTURE_VIEW picks the menu view, only under LTHEORY_CAPTURE.
    UIPageMainMenu:setView(os.getenv('LTHEORY_CAPTURE') and os.getenv('LTHEORY_CAPTURE_VIEW') or "Title")

    -- Straight into a game, skipping the main menu: LTR_AUTOSTART=1 (with
    -- LTR_SCENARIO=<scenario id>, else New Game's first scenario), or a test state
    -- that set `autostartScenario` (Testbeds/WeaponSystem, PlanetTest...).
    -- Under LTHEORY_CAPTURE, LTHEORY_CAPTURE_SEED fixes the seed.
    local autostart = isAppInit and self.autostartScenario
    if isAppInit and not autostart and os.getenv("LTR_AUTOSTART") == "1" then
        local id = os.getenv("LTR_SCENARIO")
        autostart = Scenarios.find(id)
        if not autostart then
            if id then Log.Warn("LTR_SCENARIO: there is no scenario '%s', starting New Game's first one", id) end
            autostart = Scenarios.newGame
        end
    end
    if autostart then
        local capture = os.getenv('LTHEORY_CAPTURE')
        local seed = capture and tonumber(os.getenv('LTHEORY_CAPTURE_SEED'))
        -- LTR_AUTOSTART is New Game without the menu, the history's timelapse included; a test state's
        -- start is not New Game unless it sets `autostartNewGame` (its history then made without the
        -- timelapse), and a capture goes straight into the game (Testbeds/HistoryTimelapse captures
        -- the timelapse).
        local newGame = not self.autostartScenario or self.autostartNewGame == true
        -- An auto-started game is a scripted or test run: it writes no autosaves (LTR_AUTOSAVE=1 lets
        -- it), so the player's rotating autosave slots keep their own games.
        self.autosaveOff = os.getenv("LTR_AUTOSAVE") ~= "1"
        -- Nobody may be there to press the key that enters a new game (`UI/EnterScreen`).
        self.unattended = true
        if newGame and not self.autostartScenario and not capture then
            -- New Game as the menu starts it: built over frames, its history's timelapse the loading screen.
            self:newGame(seed or rng:get64(), autostart)
        else
            self:startGame(seed or self.autostartSeed or rng:get64(), autostart, { newGame = newGame })
        end
    else
        -- Menu phase: spawn a star system behind the menu (the legacy
        -- GameView background path is gone; the modern pipeline renders it).
        self:createMenuBackground(self:introPart(isAppInit))
        if IntroSequence:isActive() then UIPageMainMenu:setView("Intro") end
        UIRouter:setCurrentPage("Main_Menu")
    end
end

--- What of the intro plays before the menu (`UI/Intro/IntroSequence`): at the start all of it, or only its
--- splash while its setting is off; nothing once the splash has been passed. Only in the game itself, not in
--- a test app or a run nobody watches; a test state sets `introForced` to have it.
---@param isAppInit boolean the game starts
---@return "intro"|"splash"|nil
function LimitTheoryRedux:introPart(isAppInit)
    if self.introForced then return "intro" end
    if __app__ ~= "LTheoryRedux" or self.testRun or not Config.render.cinematic.attractMode
        or os.getenv("LTHEORY_CAPTURE") or require("UI.HmGui.Views.MainMenu.Title"):isPassed() then return nil end
    return isAppInit and GameState.ui.intro and "intro" or "splash"
end

--- Spawn the menu background star system through the modern scene pipeline
--- (UniverseManager + Rulesets + SolarSystemVisualizer) with its own camera,
--- mirroring the camera pattern of the working testbed states.
---@param introPart "intro"|"splash"|nil what of the intro plays in it first
function LimitTheoryRedux:createMenuBackground(introPart)
    if self.menuWorld then return end

    self.world = Physics.Create()
    self.menuWorld = self.world

    -- Skybox + universe at menu scale (Config.gen scaleSystemBack etc.)
    setMenuScale()
    -- Capture variant (render validation): LTHEORY_CAPTURE_SEED fixes the menu scene, only under LTHEORY_CAPTURE.
    self.menuSeed = self.fixedMenuSeed or os.getenv('LTHEORY_CAPTURE') and tonumber(os.getenv('LTHEORY_CAPTURE_SEED'))
        or rng:get64()
    self.seed = self.menuSeed
    -- (a capture's scene is the plain one, for its pictures to compare)
    self:generateUniverse(os.getenv('LTHEORY_CAPTURE') and Scenarios.default.ruleset
        or require("Config.Gen.Rulesets").MenuSystem)
    self:createSkybox()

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

    -- The intro films it first, and hands over to the cinematic camera.
    if introPart and IntroSequence:start({ world = self.world, star = self.starEntity, seed = self.menuSeed },
        function() UIPageMainMenu:setView(require("UI.HmGui.Views.MainMenu.ScreenSetup").menuView()) end,
        introPart == "splash") then return end

    -- Attract mode: the cinematic camera films the menu's star system. Render
    -- validation captures keep the fixed orbit: they must not depend on time.
    if Config.render.cinematic.attractMode and not os.getenv('LTHEORY_CAPTURE') then
        CinematicDirector:start(true)
    end
end

--- Advance the menu camera on its orbit around the menu planet.
---@param dt number
function LimitTheoryRedux:updateMenuCamera(dt)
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
    local targetPos = Vec3f(self.menuPlanetPos.x, self.menuPlanetPos.y, self.menuPlanetPos.z)
    local camPos = Vec3f(targetPos.x + x, targetPos.y + y, targetPos.z + z)

    transform:setPos(Position(camPos.x, camPos.y, camPos.z))
    local lookDir = (targetPos - camPos):normalize()
    transform:setRot(Quat.FromLook(lookDir, Vec3f(0, 1, 0)))
end

--- Tear down the menu background before the game builds its own scene.
function LimitTheoryRedux:cleanupMenuBackground()
    if not self.menuWorld then return end
    IntroSequence:stop()
    CinematicDirector:reset()

    if self.universe then
        -- Bodies must leave the physics world before their entities die.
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
        Skybox.Destroy(self.skybox)
        self.skybox = nil
    end
    CameraManager:destroyCamera("MenuCamera")

    self.universe = nil
    self.planets = {}
    self.occluders = {}
    self.beltEntities = {}
    self.starEntity = nil
    self.menuWorld = nil
    self.world = nil

    releaseGpuMemory()
end

--- Open the in-game pause menu (Escape). The Gameplay page's Paused view
--- provides Return to Game / Save Game / Load Game / Settings / Main Menu / Exit Game.
--- From a map, the map closes under it and opens again when it closes.
function LimitTheoryRedux:openPauseMenu()
    self.pauseMenuOpen = true
    ScreenEvents:report("menuOpen")
    if self.mapMode and self.mapMode > 0 then
        self.pausedFromMap = self.mapMode
        self:setMapMode(0)
    end
    GameState:Pause()
    -- Free the cursor (visible, no grab): gameplay runs FPS-style Locked,
    -- which pins the cursor and makes the Paused view unclickable.
    CursorManager:free()
    UIPageGameplay:setView("Paused")
end

--- Close the in-game pause menu and resume the sim.
function LimitTheoryRedux:closePauseMenu()
    if self.pauseMenuOpen then ScreenEvents:report("menuClose") end
    self.pauseMenuOpen = false
    self.debugOpen = false
    if self.settingsOpen then
        self.settingsOpen = false
        SettingsView:clearOpenedFrom()
    end
    self.savesOpen = false
    UIPageGameplay:setView("In_Game")
    GameState:Unpause()
    -- Re-apply the gameplay cursor state for the current camera mode
    -- (Locked/Confined/Free), same pattern as the map-mode close path.
    if self.player then
        self.player:setMode(self.player:getMode())
    end
    if self.dockedView then CursorManager:free() end
    if self.pausedFromMap then
        local mode = self.pausedFromMap
        self.pausedFromMap = nil
        self:setMapMode(mode)
    end
end

--- Show the developer tools' Debug screen (from the pause menu, while they are on); the game stays
--- paused.
function LimitTheoryRedux:openDebug()
    self.debugOpen = true
    UIPageGameplay:setView("Debug")
end

--- Back from the Debug screen to the pause menu.
function LimitTheoryRedux:closeDebug()
    self.debugOpen = false
    UIPageGameplay:setView("Paused")
end

--- Show the saved games to load (from the pause menu); the game stays paused.
function LimitTheoryRedux:openSaves()
    self.savesOpen = true
    UIPageGameplay:setView("Saves")
end

--- Back from the saved games to the pause menu.
function LimitTheoryRedux:closeSaves()
    self.savesOpen = false
    UIPageGameplay:setView("Paused")
end

--- Show the Settings screen over the game; the game stays paused, and Back
--- (or Escape) leads to the pause menu.
function LimitTheoryRedux:openSettings()
    self.settingsOpen = true
    SettingsView:openFrom(UIPageGameplay, function() self:closeSettings() end)
end

--- Back from the Settings screen to the pause menu.
function LimitTheoryRedux:closeSettings()
    self.settingsOpen = false
    SettingsView:clearOpenedFrom()
    UIPageGameplay:setView("Paused")
end

--- P freezes the sim without opening the pause menu.
function LimitTheoryRedux:togglePause()
    if self.pauseMenuOpen then return end
    if GameState.paused then GameState:Unpause() else GameState:Pause() end
end

function LimitTheoryRedux:toggleHUD()
    self.hudHidden = not self.hudHidden
end

--- Tear down the gameplay scene and return to the main menu.
function LimitTheoryRedux:returnToMainMenu()
    self:endGame()

    -- The menu needs a free cursor (closePauseMenu re-applied the gameplay
    -- capture just above); Release it before switching back to the menu.
    CursorManager:free()

    self:initMainMenu()
end

--- Tear down the gameplay scene: what ends a game, before the menu or another game (a load) comes.
function LimitTheoryRedux:endGame()
    -- The game ends: no map to go back to.
    self.pausedFromMap = nil
    GalaxyRoute:clear()
    self:closePauseMenu()
    DevSwitches.reset()

    self:destroyScene()
    self.weaponCombat = nil
    -- The world and what holds it go, or the old scene's colliders stay until the next game.
    self.constructManager = nil
    self.world = nil
    RenderCoreSystem:setDebugPhysics(nil)
    -- The menu makes a skybox of its own
    if self.skybox then
        Skybox.Destroy(self.skybox)
        self.skybox = nil
    end

    self.scenario = nil
    self.rebuildInFrames = nil
    -- A player's contract holds its job board slot: not in the next game.
    require("Modules.Economy.Systems.EconomyAgentSystem"):setExternalClaim("player", nil)
    UIViewInGame:setPlayer(nil)
    UIViewInGame:setOverlayLines(nil)
    UIViewInGame:setScenarioHud(nil)
    self.mapMode = 0

    -- What the game's systems made outside the scene: its cameras, the map's, the orders the
    -- navigation world left, the projects and formations of its factions, the player's missions, the
    -- drawers of the plumes, jumps, sheaths and shots, the storms, the planets' ground, and the stations' moving parts
    -- and drones.
    if self.player then self.player:destroy() end
    self.player = nil
    if self.gameMap then self.gameMap:destroy() end
    self.gameMap = nil
    -- The game's history goes with it: another game without one must not show it.
    require("Modules.History").Genesis.last = nil
    Nav.clearOrders()
    ProjectManager:clear()
    MissionSystem:clear()
    PlayerAssets:clear()
    require('Modules.Player.Managers.PlayerFleet'):clearSelection()
    require('Modules.Player.Managers.PlayerWings'):clear()
    require('Modules.Player.Managers.CommandList'):clear()
    require('Modules.Player.Managers.AssetAlerts'):clear()
    require('Modules.Player.Managers.FarAssets'):clear()
    require('Modules.Salvage.Managers.LeftWrecks'):clear()
    require('Modules.Player.Managers.PlayerFaction'):clear()
    require('Modules.Player.Managers.PlayerCommission'):clear()
    require('Modules.Player.Systems.PlayerStorySystem'):clear()
    require('Modules.Economy.Managers.LaserDesigns').clear()
    require('Modules.Factions.Systems.LureSystem'):forget()
    PlayerArmament:clear()
    PlayerAim:clear()
    FlightPointer:clear()
    PlayerScan:clear()
    Discovery.Signals:clear()
    Discovery.System:clear()
    Intel.Store:clear()
    News.System:clear()
    Diplomacy.System:clear()
    GateEntrySystem:clear()
    DiscoveryRenderSystem:clear()
    MissionRenderSystem:clear()
    PlayerProspecting:clear()
    PlayerScanView:clear()
    require('Modules.Player.Managers.PlayerActions'):clear()
    RockKnowledge:clear()
    FormationSystem:clear()
    EngineExhaustSystem:clear()
    JumpEffectSystem:clear()
    require('Modules.Travel.Systems.GateGuideSystem'):clear()
    require('Modules.Travel.Managers.GateManager'):leave()
    require('Modules.Docking.Systems.BerthGuideSystem'):clear()
    require('Modules.Construction.Systems.ConstructionRenderSystem'):clear()
    TravelSheathSystem:clear()
    ProjectileRenderSystem:clear()
    WeatherSystem:clear()
    PlanetTerrainSystem:clear()
    StationMotionSystem:clear()
    require('Modules.Constructs.Systems.StationDroneSystem'):clear()
    require('Modules.Constructs.Systems.ShieldSystem'):clearDrawer()
    self:sweepGame()
end

--- Destroys whatever the game made that is still in the registry after its teardown: every
--- entity made since it began (`gameSince`). Each one is a teardown that forgot it, named in the
--- log so it can be given to its owner; `lastSweep` counts them (0 when the teardown was whole).
function LimitTheoryRedux:sweepGame()
    self.lastSweep = 0
    if not self.gameSince then return end
    local left = {}
    for id in pairs(Registry.entities) do
        if id > self.gameSince then left[#left + 1] = id end
    end
    table.sort(left)
    local NameComponent = require("Modules.Core.Components.NameComponent")
    for _, id in ipairs(left) do
        local entity = Entity(id)
        if Registry:hasEntity(entity) then
            local name = entity:get(NameComponent)
            Log.Warn("Teardown: %s (%d) outlived its game; destroyed", name and name:getName() or "an entity", id)
            Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
            self.lastSweep = self.lastSweep + 1
        end
    end
    self.gameSince = nil
end

--- Start a game: the scenario's star system (ruleset-driven generation, then
--- materialization of planets/rings/belts), the player's ship, the stations
--- and the scenario's own things; then the systems that run it. With `timelapse` (New Game), the
--- history's ownership timelapse (`UI/HistoryTimelapse`) plays once the history has run, and the
--- rest of the start (`finishStartGame`) waits until it is done or skipped.
---@param seed integer|nil nil = a random seed
---@param scenario Scenario|nil nil = the default scenario
---@param options { newGame: boolean|nil, timelapse: boolean|nil, load: LoadedSave|nil, onProgress: function|nil }|nil
---`newGame`: a New Game, which runs the universe's history (`GenConfig.historyYears`) unless the scenario
---sets its own `historyYears`. `load`: a save (`SaveGame.read`) to load into the scene instead of a new
---game's start; `onProgress(fraction, label)` hears how far its restore is
function LimitTheoryRedux:startGame(seed, scenario, options)
    -- Everything with a larger id is the game's: what its teardown must leave nothing of (`sweepGame`).
    self.gameSince = tonumber(Guid.Create())
    -- The star system it starts in began with it (`sweepSystem`, after a jump).
    self.systemSince = self.gameSince
    setGameScale()
    GameState:SetState(Enums.GameStates.InGame)

    -- In-game soundtrack: queue every non-menu track and play one.
    MusicPlayer:playAmbient()

    -- Drop the menu background (its universe/world/camera) before building
    -- the gameplay scene.
    self:cleanupMenuBackground()

    self.cfg = SceneConfig
    self.scenario = scenario or Scenarios.default
    self.isNewGame = options and options.newGame or false
    -- Bodies stay at their generated positions unless the scenario has
    -- orbits (see onSim)
    self.staticStarSystem = not self.scenario.orbits
    -- A nil seed is a new random universe. The seed fixes the world and its systems' choices (`SimRandom`).
    self.seed = seed or rng:get64()
    self.rng = RNG.Create(self.seed)
    require("Shared.Helpers.SimRandom").seedFrom(self.seed)
    -- The Draw HUD setting; V still toggles the HUD during the game.
    self.hudHidden = not GameState.ui.drawHud
    self.world = Physics.Create()
    self.world:setLengthUnit(Config.game.physics.lengthUnit)
    self.world:setContactNaturalFrequency(Config.game.physics.contactNaturalFrequency)
    self:attachNavigation()
    self.constructManager = ConstructManager(Registry, self.world)
    -- Every armed ship's weapons (WeaponBattery) run through this
    self.weaponCombat = WeaponCombatSystem(self.world)
    RenderCoreSystem:setDebugPhysics(self.world)

    self.playTime = 0
    self.autosaveAt = nil
    local load = options and options.load
    -- (A load has set it to the save's.)
    if not load then GameState.gen.spaceVersion = Config.gen.spaceVersion end
    local clock = TimeStamp.Now()
    -- A load runs as a task (`loadGame`): its frames are drawn between the steps of the start.
    FrameScheduler:checkpoint()
    self:buildScene(options and options.timelapse, load)
    -- After the star system: a system that draws its own star gets no sun baked into the nebula.
    self:createSkybox()
    FrameScheduler:checkpoint()
    if load then
        Log.Info("Load: the world generated in %.0f ms", clock:getElapsed() * 1000)
        self:restoreSave(load, options.onProgress)
    end
    -- The stations are built here, in the start's task, so their hulls and bakes spread over frames
    -- like the bodies'; the timelapse only shows the history. A load's stations and ships are the
    -- save's.
    if not load then
        self:populateScene()
        self:placePlayerShip()
    end
    -- The system's gates to its linked systems (a galaxy's), at its edge.
    GravityWellSystem:collectZones()
    self:materializeGates()
    if self.playerShip then
        local ship = self.playerShip:get(PhysicsComponents.Transform)
        if ship then PlanetSurfaceMaps.settle(ship:getPos()) end
    end
    if self.historyTimelapse then
        -- The timelapse is the loading view: the game's systems wait, frozen, until it is done.
        GameState:Pause()
        CursorManager:free()
        return
    end
    self:finishStartGame()
end

--- The rest of `startGame`, after the scene and its stations were built (and its history's timelapse
--- played): the player's controller, the maps and the scenario.
function LimitTheoryRedux:finishStartGame()
    -- Player controller owns camera modes, input routing, and ship reference
    local orbit = Config.game.orbitCamera
    local free = Config.game.freeCamera
    self.player = PlayerController(self.playerShip, {
        orbit = {
            distance    = orbit.distance,
            minDistance = orbit.minDistance,
            maxDistance = orbit.maxDistance,
            zoomSpeed   = orbit.zoomSpeed,
            zoomRatio   = orbit.zoomRatio,
            smoothing   = orbit.smoothing,
        },
        free = {
            moveSpeed      = free.moveSpeed,
            fastMultiplier = free.fastMultiplier,
            mouseSensitivity = free.mouseSensitivity,
        },
    })
    UIViewInGame:setPlayer(self.player)

    -- The map
    self.gameMap = nil -- made when first opened (`map`)
    self.mapMode = 0  -- 0=off, 2=the galaxy and system map
    ---@type table|nil The autopilot's route overlay, for the map (`updateAutopilotOverlay`)
    self.routeOverlay = nil

    -- What the player knows: a save's, or the start's (after the stations, which it may name).
    Discovery.System:start(self)
    DiscoveryRenderSystem:listen()
    GateEntrySystem:start(self)
    require('Modules.Player.Managers.FarAssets'):setGame(self)
    require('Modules.Factions.Systems.HunterSystem'):setGame(self)
    require('Modules.Factions.Systems.LureSystem'):setGame(self)
    require('Modules.Convoys.Systems.ConvoySystem'):setGame(self)
    require('Modules.Travel.Systems.PassingWormholeSystem'):setGame(self)
    require('Modules.Travel.Systems.GateMendSystem'):setGame(self)
    require('Modules.Travel.Systems.ExpeditionSystem'):setGame(self)
    self:setupScenario()
    self:collectSceneSystems()
    -- A new game's first missions; a load brings back its own.
    if self.isNewGame then require('Modules.Missions').Guide.begin() end

    -- Swap the menu for the Gameplay page. Its In_Game view draws on top of
    -- the HUD and labels that the state's onRender draws.
    UIRouter:setCurrentPage("Gameplay")
    UIPageGameplay:setView("In_Game")
end

--- The skybox for `self.seed`: nebula, stars, light direction. Made after the
--- star system: when the system has a star, no sun is baked into the nebula (the
--- star is drawn where it is, and the space fog glows round it from anywhere in
--- the system, where one baked direction would be wrong almost everywhere).
function LimitTheoryRedux:createSkybox()
    self.skybox = Skybox.Create(self:systemSeed(), self.starEntity ~= nil)
end

--- The seed of the star system the player is in, which its sky is made from: the game's own for the
--- system it started in (or a scenario without a galaxy), the galaxy's for any other.
---@return integer
function LimitTheoryRedux:systemSeed()
    local graph, id = self.galaxy, self.galaxySystem
    if not graph or not id or id == graph.start then return self.seed end
    return graph.systems[id].seed
end

--- The big sight of a galaxy's star system (doc/script/big-sights.md), if this one has any.
function LimitTheoryRedux:makeSight()
    if not self.galaxy then return end
    require("Modules.Sights").System:enter(self:systemSeed(), self.world)
    FrameScheduler:checkpoint()
end

--- The star system, the player's ship and the universe's history, from the scenario; the stations
--- follow (`populateScene`). With `timelapse`, a galaxy's history is recorded for its timelapse
--- (`self.historyTimelapse`), when New Game's settings ask for it.
---With `load`, the scene is the save's: the galaxy and star system it was generated as, without the
---player's ship, the stations or a history, which the save then brings (`restoreSave`).
---@param timelapse boolean|nil
---@param load LoadedSave|nil
function LimitTheoryRedux:buildScene(timelapse, load)
    -- What is made from here to `markGenerated` is the world the seed gives: a save keys it instead
    -- of storing it (`SaveKeys`).
    SaveGame.begin()
    require('Modules.Audio.Systems.SoundSystem'):expectSystem()
    self.sceneEntities = {}
    self.sceneConstructs = {}
    self.historyTimelapse = nil
    self.historyRun = nil
    self.wantsTimelapse = timelapse
    -- A scene without a history of its own must not show the last game's (`Genesis.last`); a load's
    -- comes back with its save.
    require("Modules.History").Genesis.last = nil
    self:attachSpawner()
    if self.scenario.galaxy then
        self:generateGalaxy(self.scenario.galaxy, load)
    else
        self.galaxy, self.galaxySystem = nil, nil
        self:generateUniverse(self.scenario.ruleset or Scenarios.default.ruleset)
    end
    SaveGame.markGenerated()
    self:makeSight()
    self.stations = {}
    if load then return end
    -- New Game runs as a task (`newGame`): its frames are drawn between the steps of the start.
    FrameScheduler:checkpoint()
    self:spawnPlayerShip()
    -- The player owns the ship, with an account and a hold (doc/script/player.md).
    PlayerManager:begin(self.playerShip)
    FrameScheduler:checkpoint()
    -- The universe's history (begun with the galaxy, else now) seeds the planned economy from its
    -- present, before the stations are placed.
    local run = self.historyRun or self:beginHistory()
    self.historyRun = nil
    if run then
        local Genesis = require("Modules.History").Genesis
        Genesis:finish(run)
        Genesis:seedFrom(run, self.galaxy)
        FrameScheduler:checkpoint()
    end
    -- Who the player is follows from the history: the start's people name them, unless New Game did.
    if self.isNewGame then PlayerManager:beginLife(self.galaxySystem, GameState.player.newName) end
end

--- Starts the universe's history (`Genesis:begin`) when the game has one: New Game's length unless
--- the scenario sets one, none for a test's own start or a scenario without stations. In a task it runs
--- as a task of its own, beside the rest of the start. With New Game's timelapse, its frames are
--- played as they come (`self.historyTimelapse`).
---@return GenesisRun|nil
function LimitTheoryRedux:beginHistory()
    local density = self:economyDensity()
    local years = self.scenario.historyYears or (self.isNewGame and GameState.gen.historyYears) or 0
    if not density or density <= 0 or years <= 0 then return nil end
    local gen = GameState.gen
    local every = self.wantsTimelapse and self.galaxy and gen.historyTimelapse and gen.historyTimelapseEvery or nil
    -- A history longer than the default takes its pictures further apart, so the film gets no more of them.
    if every then every = math.max(every, math.ceil(years * every / Config.gen.historyYears)) end
    local frames, timelapse = nil, nil
    if every then
        frames = {}
        timelapse = HistoryTimelapse(self.galaxy, nil, frames, nil, { seconds = gen.historyTimelapseSeconds,
            total = 1 + math.ceil(years / every), complete = false })
        self.historyTimelapse = timelapse
    end
    return require("Modules.History").Genesis:begin({ seed = self.seed, years = years, galaxy = self.galaxy,
        systems = gen.historySystems, record = every, frames = frames,
        onModel = timelapse and function(model) timelapse:setModel(model) end or nil,
        onDone = timelapse and function(run) timelapse:finish(run.model, run.annals) end or nil,
        spread = self.scenario.historySpread or (self.isNewGame and gen.historySpread) or nil,
        settleDifficulty = self.scenario.historySettleDifficulty or gen.historySettleDifficulty })
end

--- Attaches the spawner to the scene: the stations and ships it makes hide a star's flare like the
--- scene's own things.
function LimitTheoryRedux:attachSpawner()
    SpawnerSystem:attach(self.world, self.constructManager, {
        weaponCombat = self.weaponCombat,
        onSpawned = function(entity, label, kind)
            if kind == "denseField" then table.insert(self.beltEntities, entity) end
            if label then table.insert(self.occluders, { entity = entity }) end
        end,
    })
end

--- The share of the system's planned economy the game spawns: the scenario's, else New Game's; nil
--- for a scenario without stations.
---@return number|nil
function LimitTheoryRedux:economyDensity()
    if self.scenario.stations == false then return nil end
    return self.scenario.economyDensity or GameState.gen.economyDensity or 0
end

--- The stations of the scene `buildScene` built: the system's planned economy at its density
--- (`economyDensity`), seeded by its history; plain stations when it has none.
function LimitTheoryRedux:populateScene()
    local density = self:economyDensity()
    if density and not SpawnerSystem:populate(self.planets, density) then self:spawnStations() end
end

--- The history's timelapse while it plays as New Game's loading view: a click or a key skips to the
--- present, and the start goes on once it is done.
---@param dt number Real seconds
function LimitTheoryRedux:updateHistoryTimelapse(dt)
    local timelapse = self.historyTimelapse
    timelapse:handleInput()
    -- The first frame's time includes the history itself.
    timelapse:update(math.min(dt, 0.1))
    if not timelapse.done then return end
    self.historyTimelapse = nil
    self:finishStartGame()
    GameState:Unpause()
end

--- Run the scenario's setup (after the scene and the player controller exist).
function LimitTheoryRedux:setupScenario()
    self.scenarioData = {}
    -- The speed effects, as Settings has them (a scenario may try others)
    require('Modules.Rendering.Systems.SpeedFeelSystem'):enable(self)
    -- Engines, guns, blasts, work and signals (Settings: Audio)
    require('Modules.Audio.Systems.SoundSystem'):enable(self)
    -- Small rocks, gravel and dust round the camera in asteroid fields (Settings: Asteroid Detail)
    require('Modules.CelestialObjects.Systems.AsteroidDebrisSystem'):enable(self)
    -- In rubble pockets, rocks round the player's ship it can push and hit
    require('Modules.CelestialObjects.Systems.AsteroidRubbleSystem'):enable(self)
    -- Wrecks' pieces hit the player's ship, and the nearest are pushed aside
    require('Modules.Salvage.Systems.DebrisContactSystem'):enable(self)
    -- A star's heat drains the shields and hulls of ships too close to it
    require('Modules.CelestialObjects.Systems.StarHeatSystem'):enable()
    require('Modules.Sensors.Systems.SensorSystem'):enable(self) -- ships' sensors, the player's ship's too
    if self.scenario.setup then
        self.scenario.setup(self)
    end
    -- The scenario's text, which the HUD shows under its zone line
    local overlayLines = self.scenario.overlayLines
    UIViewInGame:setOverlayLines(overlayLines and function() return overlayLines(self) end or nil)
    -- The scenario's own HUD components, which the HUD draws with its own
    UIViewInGame:setScenarioHud(self.scenario.hud)
end

--- Orbits, gravity wells and the map's bodies, after the scene changed.
function LimitTheoryRedux:collectSceneSystems()
    -- Orbits are set up only where they run: a static scene's bodies stay at their generated places,
    -- and predictions (the planner's, the wells') take them as fixed.
    if self.staticStarSystem then
        self.orbiters, self.followers = {}, {}
    else
        self.orbiters, self.followers = OrbitalSystem:collectOrbiters(self.universe)
    end
    GravityWellSystem:collectZones()
    if self.gameMap then self.gameMap:scanBodies() end
end

--- Generate the universe through UniverseManager + SolarSystemVisualizer.
---@param ruleset Ruleset
function LimitTheoryRedux:generateUniverse(ruleset)
    self.universe = UniverseManager:createUniverse(ruleset, self.seed, nil, self.world)
    self:materializeUniverse()
end

--- Generate a galaxy from `self.seed` and New Game's galaxy settings, and the universe of its start
--- system (`UniverseManager:createGalaxy`, `createGalaxySystem`). The galaxy is plain data, kept as
--- `self.galaxy` (what a save stores: `GalaxyGraph:toData`, `States/GameSave`).
---With `load`, the galaxy is the save's, as it was generated then.
---@param ruleset Ruleset A galaxy ruleset
---@param load LoadedSave|nil
function LimitTheoryRedux:generateGalaxy(ruleset, load)
    local saved = load and SaveGame.sectionData(load, "galaxy")
    if saved then
        self.galaxy = require("Shared.Galaxy.GalaxyGraph").fromData(saved)
        local game = SaveGame.sectionData(load, "game")
        self.galaxySystem = game and game.galaxySystem or self.galaxy.start
    else
        -- The galaxy's seed: a plain number from the game's seed (as New Game's preview has it).
        local galaxySeed = require("Config.Gen.Rulesets.Galaxy.GalaxySettings").galaxySeed(self.seed)
        -- New Game's galaxy settings, unless the scenario brings its own.
        local settings = self.scenario and self.scenario.galaxySettings or GameState.gen.galaxy
        self.galaxy = UniverseManager:createGalaxy(ruleset, galaxySeed, settings)
        self.galaxySystem = self.galaxy.start
        -- Its history runs beside the star system's bodies (a task of its own, in a task), and its
        -- timelapse plays as they are made.
        self.historyRun = self:beginHistory()
    end
    local clock = TimeStamp.Now()
    self.universe = UniverseManager:createGalaxySystem(self.galaxy, self.galaxySystem)
    Log.Debug("Galaxy system %s generated in %.0f ms", tostring(self.galaxySystem), clock:getElapsed() * 1000)
    FrameScheduler:checkpoint()
    self:materializeUniverse()
end

--- Rebase, materialize and collect the generated universe.
function LimitTheoryRedux:materializeUniverse()
    if not self.universe then
        Log.Error("Failed to generate universe!")
        return
    end

    -- Rebase all entities to star-system-local coordinates (near origin)
    self.systemOrigin = CoordinateRebaser:rebaseStarSystem()

    SolarSystemVisualizer:materialize(self.world)

    self:collectEntities()
end

--- Something a scenario added to the scene: it is removed with the scene
--- (Back to Main Menu, Regenerate).
---@param entity Entity
---@param options { occludes: boolean|nil, addBody: boolean|nil, bodyAdded: boolean|nil }|nil occludes: it hides a star's flare; addBody: put its rigid body into the physics world (and take it out again on removal); bodyAdded: it is in the world already (take it out on removal)
function LimitTheoryRedux:addSceneEntity(entity, options)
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
    if options.occludes then table.insert(self.occluders, { entity = entity }) end
end

--- A construct (ConstructManager handle) a scenario added: destroyed with the
--- scene.
---@param handle table
function LimitTheoryRedux:addSceneConstruct(handle)
    table.insert(self.sceneConstructs, handle)
    table.insert(self.occluders, { entity = handle.root })
end

local function forgetOccluder(occluders, entity)
    for i = #occluders, 1, -1 do
        if occluders[i].entity == entity then
            table.remove(occluders, i)
        end
    end
end

--- Remove something `addSceneEntity` added, now.
---@param entity Entity
function LimitTheoryRedux:removeSceneEntity(entity)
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
    forgetOccluder(self.occluders, entity)
    if self.player and self.player:getOrbitTarget() == entity then
        self.player:setOrbitTarget(nil)
    end
    Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

--- Destroy a construct `addSceneConstruct` added, now.
---@param handle table
function LimitTheoryRedux:removeSceneConstruct(handle)
    for i, h in ipairs(self.sceneConstructs) do
        if h == handle then
            table.remove(self.sceneConstructs, i)
            break
        end
    end
    forgetOccluder(self.occluders, handle.root)
    if self.player and self.player:getOrbitTarget() == handle.root then
        self.player:setOrbitTarget(nil)
    end
    self.constructManager:destroy(handle)
end

--- Start the orbit camera around an entity (a scenario's planet, station...).
---@param entity Entity
---@param distances table|nil zoom range, see `orbitDistances`
function LimitTheoryRedux:setOrbitFocus(entity, distances)
    self.player:setOrbitTarget(entity, distances)
    -- From the lit side: a little off the sun's direction, from slightly above
    local sun = CameraManager:getStarDir()
    self.player:setOrbitAngles(math.atan2(sun.x, sun.z) + 0.5, 0.25)
    self.player:setMode(Enums.CameraMode.Orbit)
end

--- A zoom range for orbiting something of this radius.
---@param radius number
---@return table
function LimitTheoryRedux:orbitDistances(radius)
    return {
        distance    = radius * 3.0,
        minDistance = radius * 1.2,
        maxDistance = radius * 40.0,
        zoomRatio   = 0.15,
    }
end

--- Give the game's physics world a navigation world, which flies the orders the ships are given
--- (the player's autopilot among them).
function LimitTheoryRedux:attachNavigation()
    Nav.attach(self.world)
    self.navAttached = true
end

--- Destroys `entity` with its children, its children's subtrees first, each its own step
--- (`FrameScheduler:checkpoint` between them): a universe's star system, its planets, their moons.
---@param entity Entity
local function destroyByParts(entity)
    local children = entity:get(CoreComponents.Children)
    if children then
        local list = {}
        for child in children:iterChildren() do list[#list + 1] = child end
        for _, child in ipairs(list) do
            if Registry:hasEntity(child) then destroyByParts(child) end
        end
    end
    if Registry:hasEntity(entity) then
        Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    FrameScheduler:checkpoint()
end

--- Remove what a game built: the scenario's things, the stations, the star
--- system and (unless kept) the player's ship.
---@param keepShip boolean|nil
function LimitTheoryRedux:destroyScene(keepShip)
    -- Their cameras go with the scene
    PhotoModeSystem:reset()
    CinematicDirector:reset()
    StationViewSystem:reset()
    require('Modules.Rendering.Systems.SpeedFeelSystem'):disable()
    -- On a jump the ship is heard on through the lane.
    if keepShip then
        require('Modules.Audio.Systems.SoundSystem'):leave()
    else
        require('Modules.Audio.Systems.SoundSystem'):disable()
    end
    require('Modules.CelestialObjects.Systems.AsteroidRubbleSystem'):disable()
    require('Modules.Salvage.Systems.DebrisContactSystem'):disable()
    require('Modules.CelestialObjects.Systems.StarHeatSystem'):disable()
    require('Modules.CelestialObjects.Systems.AsteroidDebrisSystem'):disable()
    require('Modules.Sensors.Systems.SensorSystem'):disable()
    if self.scenario and self.scenario.teardown then
        self.scenario.teardown(self)
    end
    -- The orders end while the ships' bodies are still in the physics world; the autopilot lets go
    -- of its ended order.
    if self.navAttached then
        Nav.detach()
        self.navAttached = false
        AutoPilotSystem:update()
    end
    -- A player's ship in a port leaves it before the stations go.
    if self.playerShip and DockingSystem:phaseOf(self.playerShip) then DockingSystem:release(self.playerShip) end
    -- A course plotted in that port goes with it.
    PlayerDockingSystem:plot(nil)
    self:setDockedView(false)
    -- The spawner's stations and ships go while their bodies are still in the physics world.
    SpawnerSystem:clear()
    -- What systems keep about the old world's stations and ships
    require('Modules.Factions.Systems.ThreatSystem'):clear()
    require('Modules.Factions.Systems.WarFrontSystem'):clear()
    require('Modules.Factions.Systems.AdmiralSystem'):clear()
    require('Modules.Factions.Systems.HomeFleetSystem'):clear()
    require('Modules.Factions.Systems.OfficerSystem'):clear(keepShip)
    require('Modules.Factions.Systems.CommissionSystem'):clear()
    -- The system's offences and its own ledger (the history's keeps the lasting rows)
    require('Modules.Factions.Systems.LawSystem'):clear()
    require('Modules.Factions.Systems.LawlessnessSystem'):clear()
    require('Modules.Factions.Systems.PirateRealmSystem'):clear()
    require('Modules.Factions.Systems.SelfDefenceSystem'):clear()
    require('Modules.Factions.Systems.RaidSystem'):clear()
    require('Modules.Factions.Systems.RaiderSystem'):clear()
    require('Modules.Factions.Systems.StationRaidSystem'):clear()
    require('Modules.Factions.Systems.LureSystem'):clear()
    require('Modules.Factions.Systems.SurrenderSystem'):clear()
    require('Modules.Projects.Systems.RescueProjectSystem'):clear()
    require('Modules.Player.Managers.PlayerCalls'):clear()
    require('Modules.Factions.Systems.BattleSystem'):clear()
    require('Modules.Player.Managers.BattleReports'):clear()
    Comms.clear()
    -- The system's hunts and the wings in it (the history's hunts go on, `HunterSystem:leave`)
    require('Modules.Factions.Systems.HunterSystem'):clear()
    -- The game ends: the live history lets go of it (a jump keeps it, `leaveSystem`).
    if not keepShip then
        require('Modules.Strategy.Systems.LiveHistorySystem'):clear()
        require('Modules.History').PlayerDeeds:clear()
    end
    -- So do the convoys between its systems (a jump keeps them, `ConvoySystem:leave`).
    if not keepShip then
        require('Modules.Convoys.Systems.ConvoySystem'):clear()
        require('Modules.Travel.Systems.PassingWormholeSystem'):clear()
        require('Modules.Travel.Systems.ExpeditionSystem'):clear()
    end
    -- Beams, projectiles and effect lights, before the ships they came from
    if self.weaponCombat then
        self.weaponCombat:clear()
    end
    -- Before the things it may follow go
    if self.player then
        self.player:setOrbitTarget(nil)
    end

    -- Run as a task (a jump tears the system down behind its lane), the teardown goes over frames
    -- (`FrameScheduler:checkpoint`); called directly, at once.
    for i = #(self.sceneEntities or {}), 1, -1 do
        self:removeSceneEntity(self.sceneEntities[i].entity)
        FrameScheduler:checkpoint()
    end
    for i = #(self.sceneConstructs or {}), 1, -1 do
        self:removeSceneConstruct(self.sceneConstructs[i])
        FrameScheduler:checkpoint()
    end

    for _, station in ipairs(self.stations or {}) do
        local rbCmp = station:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then
            self.world:removeRigidBody(rbCmp:getRigidBody())
        end
        Registry:destroyEntity(station, Enums.Registry.EntityDestroyMode.DestroyChildren)
        FrameScheduler:checkpoint()
    end
    self.stations = {}

    if self.universe then
        destroyByParts(self.universe)
        self.universe = nil
    end
    require('Modules.CelestialObjects.Systems.NebulaCloudSystem'):clear()
    require('Modules.Sights').System:clear()

    if not keepShip then
        if self.playerShipHandle then
            self.constructManager:destroy(self.playerShipHandle)
        elseif self.playerShip then
            Registry:destroyEntity(self.playerShip, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
        self.playerShipHandle = nil
        self.playerShip = nil
        PlayerManager:clear()
    end

    self.planets = {}
    self.occluders = {}
    self.starEntity, self.starEntities = nil, {}
    self.beltEntities = {}
    AsteroidFieldSystem:cleanup(self.world)

    releaseGpuMemory()
end

--- Collect planets, what can hide a star's flare (`occluders`), the star and the belts from the registry views.
function LimitTheoryRedux:collectEntities()
    self.planets = {}
    self.occluders = {}
    self.beltEntities = {}
    self.starEntity = nil

    -- Numbered in registry order, as the system map numbers them.
    for entity in Registry:view(CelestialComponents.Planet) do
        table.insert(self.planets, entity)
        table.insert(self.occluders, { entity = entity })
    end
    for entity in Registry:view(CelestialComponents.Moon) do
        table.insert(self.occluders, { entity = entity })
    end
    self.starEntities = {}
    for entity in Registry:view(CelestialComponents.Star) do
        self.starEntity = entity
        table.insert(self.starEntities, entity)
    end
    for entity in Registry:view(CelestialComponents.AsteroidBelt) do
        table.insert(self.beltEntities, entity)
    end
end

--- The position belt asteroid data is relative to: the parent body when it
--- has a transform, else the belt's own transform.
---@param beltEntity Entity
---@return number x, number y, number z
local function beltRenderOrigin(beltEntity)
    local originEntity = beltEntity
    local parentCmp = beltEntity:get(CoreComponents.Parent)
    if parentCmp then
        local p = parentCmp:getParent()
        if p and p:get(PhysicsComponents.Transform) then originEntity = p end
    end
    local t = originEntity:get(PhysicsComponents.Transform)
    if not t then return 0, 0, 0 end
    local p = t:getPos()
    return p.x, p.y, p.z
end

--- The asteroid of any belt nearest to a point.
---@param belts Entity[]
---@param point Position
---@return table|nil asteroid Its baked data
---@return number x, number y, number z Its world position
local function nearestBeltAsteroid(belts, point)
    local best, bestDistSq, bx, by, bz = nil, math.huge, 0, 0, 0
    for _, beltEntity in ipairs(belts) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        local asteroids = beltCmp and beltCmp:getAsteroidData() or {}
        local ox, oy, oz = beltRenderOrigin(beltEntity)
        for i = 1, #asteroids do
            local a = asteroids[i]
            local dx = (ox + a.px) - point.x
            local dy = (oy + a.py) - point.y
            local dz = (oz + a.pz) - point.z
            local d = dx * dx + dy * dy + dz * dz
            if d < bestDistSq then
                best, bestDistSq = a, d
                bx, by, bz = ox + a.px, oy + a.py, oz + a.pz
            end
        end
    end
    return best, bx, by, bz
end

--- Where the player's ship starts when the scenario doesn't say: next to the
--- belt rock nearest the first planet (so the first thing the player sees is
--- a rock up close, with the ring/planet nearby); without rocks, just outside
--- the first planet; without planets, well clear of the star.
---@return Position
function LimitTheoryRedux:defaultShipSpawn()
    local cfg = self.cfg
    local planet = self.planets and self.planets[1]

    if planet then
        local planetPos = planet:get(PhysicsComponents.Transform):getPos()

        local a, ax, ay, az = nearestBeltAsteroid(self.beltEntities or {}, planetPos)
        if a then
            -- Just off the rock's surface, on the side away from the planet
            local clearDist = a.scale * 2.0
            local px, py, pz = planetPos.x, planetPos.y, planetPos.z
            local nx, ny, nz = ax - px, ay - py, az - pz
            local len = math.sqrt(nx * nx + ny * ny + nz * nz)
            if len > 1e-9 then nx, ny, nz = nx / len, ny / len, nz / len end
            return Position(ax + nx * clearDist, ay + ny * clearDist, az + nz * clearDist)
        end

        -- No rocks: just outside the planet, on its side away from the star
        local radius = planet:get(PhysicsComponents.Transform):getScale()
        local sx, sy, sz = 0, 0, 0
        if self.starEntity then
            local p = self.starEntity:get(PhysicsComponents.Transform):getPos()
            sx, sy, sz = p.x, p.y, p.z
        end
        local nx, ny, nz = planetPos.x - sx, planetPos.y - sy, planetPos.z - sz
        local len = math.sqrt(nx * nx + ny * ny + nz * nz)
        if len > 1e-9 then nx, ny, nz = nx / len, ny / len, nz / len else nx, ny, nz = 1, 0, 0 end
        local d = radius * cfg.shipSpawnOffset
        return Position(planetPos.x + nx * d, planetPos.y + ny * d, planetPos.z + nz * d)
    end

    -- No planets: well clear of the star (it sits at the origin otherwise)
    if self.starEntity then
        local t = self.starEntity:get(PhysicsComponents.Transform)
        local p = t:getPos()
        return Position(p.x + t:getScale() * cfg.starSpawnOffset, p.y, p.z)
    end
    return Position(0, 0, 0)
end

--- Spawn stations near planets.
function LimitTheoryRedux:spawnStations()
    self.stations = {}
    local cfg = self.cfg

    local numStations = math.min(cfg.maxStations, #self.planets)
    for i = 1, numStations do
        local planet = self.planets[i]
        local transform = planet:get(PhysicsComponents.Transform)
        local planetPos = transform:getPos()
        local planetScale = transform:getScale()

        local orbitDist = planetScale * cfg.stationOrbitMult
        local angle = (i - 1) * math.pi * 0.7
        local stationPos = Position(
            planetPos.x + math.cos(angle) * orbitDist,
            planetPos.y,
            planetPos.z + math.sin(angle) * orbitDist
        )

        local station = StationGenerator:createStation(self.rng:get31(), {
            position = stationPos,
            scale = cfg.stationScale,
            isKinematic = true,
        })

        local stationRbCmp = station:get(PhysicsComponents.RigidBody)
        if stationRbCmp and stationRbCmp:getRigidBody() then
            self.world:addRigidBody(stationRbCmp:getRigidBody())
        end

        table.insert(self.stations, station)
        table.insert(self.occluders, { entity = station })
    end
end

--- Fills the autopilot's overlay (target, route, progress) from the player's order and hands it to the
--- map. Returns it, or nil while the autopilot is off.
---@return table|nil
function LimitTheoryRedux:updateAutopilotOverlay()
    local ship = self.playerShip
    local targetPos = AutoPilotSystem:getTargetPosition(ship)
    if not targetPos then
        self.routeOverlay = nil
        if self.gameMap then self.gameMap.routeOverlay = nil end
        return nil
    end
    local overlay = autopilotOverlay
    overlay.targetPos = targetPos
    overlay.route = AutoPilotSystem:getRoute(ship, overlay.route)
    -- Only the map draws the lines.
    local onMap = self.mapMode == 2
    overlay.line = onMap and AutoPilotSystem:getRouteLine(ship, overlay.line) or nil
    overlay.flown = onMap and AutoPilotSystem:getRouteFlownLine(ship, overlay.flown) or nil
    overlay.progress = AutoPilotSystem:getProgress(ship)
    overlay.planning = AutoPilotSystem:isPlanning(ship)
    overlay.shipPos = EntityPosition.Get(ship)
    self.routeOverlay = overlay
    if self.gameMap then self.gameMap.routeOverlay = overlay end
    return overlay
end

--- The menus, the pause and the screens over a docked ship are drawn at a modest rate: they would keep the GPU at its
--- limit for nothing. Work spread over frames (a load, a jump, whatever is being made) goes on as fast as it can.
--- A new game whose world is built waits for the player's key, a screen like the menus.
-- Above any screen's rate: drawn at the screen's own (`Engine:getEvenFps`).
local HELD_FPS = 1000

---@return number
function LimitTheoryRedux:maxFps()
    local job = self.loadJob
    local waiting = job and job.ready and not (job.enter and job.enter:isDone())
    -- While it waits, the one task left is the new game's own.
    if self.captureMode or (job and not waiting) or FrameScheduler:count() > (waiting and 1 or 0) then return 0 end
    local state = GameState:GetCurrentState()
    local menu = waiting or state == Enums.GameStates.MainMenu or state == Enums.GameStates.Splashscreen
        or GameState.paused or self.mapMode == 2 or self.dockedView
    if not menu then return 0 end
    -- A held button drags something (a slider, the map): it keeps up with the cursor at the screen's rate.
    if Input:mouse():isDown(MouseControl.Left) then return HELD_FPS end
    -- Over the living scene (a wing led from close by) the map is play, not a menu.
    local map = self.mapMode == 2 and not GameState.paused and self.gameMap
    if map and map:worldAlpha() > 0 then return HELD_FPS end
    return Config.render.general.menuFps
end

---@param data EventData
function LimitTheoryRedux:onRender(data)
    -- A load builds the world over frames: only the loading screen draws meanwhile.
    -- A jump's lane: the ship under its drive in the wormhole, the next system built unseen.
    if self.loadJob and self.loadJob.started and self.lane then
        local now = Engine:getTime()
        local realDt = self.lastLaneRender and math.min(now - self.lastLaneRender, 0.1) or 0
        self.lastLaneRender = now
        self:updateLane(realDt)
        RenderCoreSystem:render(data)
        local lane = self.lane
        self:immediateUI(function()
            -- The new system's star shines in the lens as the lane's light gives way to its own, unless a bend of
            -- the tunnel hides it.
            if lane.portalAt and lane.share < 1 then
                local shown = (1 - lane.share) * lane:starSeen()
                for _, star in ipairs(self.starEntities or {}) do
                    LensFlareSystem:drawStar(star, self.occluders, false, shown)
                end
            end
            UIPageJumpTransit.drawOverlay(Window:width(), Window:height())
            Gui:draw()
        end)
        return
    end
    self.lastLaneRender = nil
    if self.loadJob and self.loadJob.started then
        local transit = self.loadJob.kind == "jump"
        self:immediateUI(function()
            if transit then
                UIPageJumpTransit.drawBackdrop(Window:width(), Window:height())
            else
                UIPageLoadingGame.drawBackdrop(Window:width(), Window:height())
            end
            Gui:draw()
        end)
        return
    end
    if self.historyTimelapse then
        self:immediateUI(function()
            self.historyTimelapse:draw(0, 0, Window:width(), Window:height())
        end)
        return
    end
    if not self.playerShip then
        -- Menu phase: the background star system renders through the modern
        -- core first; the HmGui pages draw on top via Gui:draw below.
        if self.menuWorld then
            if CinematicDirector:isActive() then
                CinematicDirector:update(self.realDt or 0)
            elseif not IntroSequence:hasCamera() then
                self:updateMenuCamera(data:deltaTime())
            end
            CelestialLightingSystem:update(self.starEntity)
            RenderCoreSystem:render(data)
        end
        self:immediateUI(function()
            -- A menu view's own drawing (New Game's galaxy preview) over the page, under what pops
            -- up over it (its dropdown lists and tooltips: HmGui's later layers).
            if GameState.render.menuOverlay then
                Gui:drawLayers(0, 1)
                GameState.render.menuOverlay()
                Gui:drawLayers(1, 1000)
            else
                Gui:draw()
            end
            IntroSequence:draw()
        end)
        return
    end

    CinematicDirector:update(self.realDt or 0)
    -- Photo mode and the cinematic camera film without the HUD
    local filming = PhotoModeSystem:isActive() or CinematicDirector:isActive()
    local covered = self:isSceneCovered(filming)
    if self.mapMode ~= 2 and not filming then self:updateStationView(covered) end
    -- A photo's sun, for the drawing of this frame alone (`putBack` below)
    if PhotoModeSystem:isActive() then PhotoLight.turnSun(CameraManager:getEye()) end
    CelestialLightingSystem:update(self.starEntity)
    local overlay = self:updateAutopilotOverlay()

    -- The HUD text (In_Game view) hides with the HUD toggle and in the 3D map.
    UIViewInGame:setHudShown(not self.hudHidden and self.mapMode ~= 2 and not filming and not Succession:isBetween())

    if self.mapMode == 2 then
        -- The map stands in for the world: the world is not drawn under it. Its own clock runs while
        -- the game is paused.
        local now = Engine:getTime()
        local realDt = self.lastMapRender and math.min(now - self.lastMapRender, 0.1) or 0
        self.lastMapRender = now
        local map = self:map()
        map:prepare(realDt)
        -- Under the map, the system's scene through the map's camera, when its view shows it.
        if map:worldAlpha() > 0 then
            map:useWorldCamera(true)
            RenderCoreSystem:render(data)
        else
            map:useWorldCamera(false)
        end
        self:immediateUI(function()
            map:draw(Window:width(), Window:height())
            -- A mission's card waits while a game menu's screen covers the map.
            if not self.pauseMenuOpen and GameMenu.onMap() then MissionRenderSystem:drawCards(Window:width(), Window:height()) end
            -- The pause menu over the map.
            Gui:draw()
        end)
    else
        self.lastMapRender = nil
        local t = Engine:getTime()
        -- A photo has them in its picture: under its colour table and grain, and in a hi-res shot
        local flaresInPicture = PhotoModeSystem:isActive()
        if flaresInPicture then RenderCoreSystem:setOverPicture(function() self:drawFlares() end) end
        if not covered or not RenderCoreSystem:renderStill() then RenderCoreSystem:render(data) end
        SubscriberProfile:mark("render: scene", t)

        t = Engine:getTime()
        self:immediateUI(function()
            -- The flares go under the HUD and the pause menu
            local th = Engine:getTime()
            if not flaresInPicture then self:drawFlares() end
            SubscriberProfile:mark("hud: flares", th) th = Engine:getTime()
            -- What a photo commission asks for, under the photo panel.
            if PhotoModeSystem:isActive() then PhotoContractRenderSystem:draw(Window:width(), Window:height()) end
            Gui:draw()
            -- How to leave the cinematic camera, for a moment after it starts.
            if filming then CinematicDirector:drawHint(Window:width(), Window:height()) end
            SubscriberProfile:mark("hud: gui", th) th = Engine:getTime()
            -- These draw after Gui:draw, so they'd sit on top of the pause menu,
            -- the screens it opens and the docked screens: hide them while those are open.
            local showHud = not self.hudHidden and not self.pauseMenuOpen and not self.dockedView and not filming
                and not Succession:isBetween()
                and not StationViewSystem:isActive()
            if overlay and showHud and overlay.route and #overlay.route > 0 then
                -- Flight view: a marker on the next waypoint
                RouteOverlayRenderSystem:drawNextMarker(
                    ScreenProjection.active(flightProjector), overlay.route[1], overlay.shipPos)
            end
            -- The tracked mission's mark and the tracker (Settings > Interface > Mission Tracker), and the missions'
            -- cards (in the docked screens' message line; in the station view they wait).
            local trackerBottom
            -- The panels that go without news stay while the cursor is free to click them.
            local holdPanels = self.player and self.player:isCursorFree()
            if self.mapMode == 0 and showHud and GameState.ui.hudMissions ~= "off" then
                MissionRenderSystem:drawFlight(ScreenProjection.active(flightProjector))
                local bottom, x, y, w, h = MissionRenderSystem:drawTracker(Window:width(), Window:height(), holdPanels)
                trackerBottom = bottom
                if x then FlightPointer:spot(x, y, w, h, "missions") end
            end
            if self.mapMode == 0 and showHud and GameState.ui.hudRadio ~= "off" then
                MissionRenderSystem:drawCalls(ScreenProjection.active(flightProjector))
            end
            -- The player's assets, under the tracker.
            if self.mapMode == 0 and showHud then
                local x, y, w, h = AssetsRenderSystem:drawHud(Window:width(), Window:height(),
                    trackerBottom and trackerBottom + 16 or 96)
                if x then FlightPointer:spot(x, y, w, h, "assets") end
            end
            -- What discovery found: the detected things' rings, the signals' marks and its strip.
            if self.mapMode == 0 and showHud then
                local projector = ScreenProjection.active(flightProjector)
                DiscoveryRenderSystem:drawMarks(ScreenProjection.toScreen, projector, 1)
                local x, y, w, h = DiscoveryRenderSystem:drawStrip(Window:width(), Window:height(), holdPanels,
                    UIViewInGame:shipPanelBox())
                if x then FlightPointer:spot(x, y, w, h, "scan") end
                -- Mining: the prospected rocks' marks, the pulse's ring and, with a full hold, the ore's buyer.
                MiningRenderSystem:drawMarks(projector)
            end
            -- The world slowed down by a very low frame rate.
            if showHud then
                SlowWorldNotice.draw(Window:width(), Window:height(),
                    SimPace.ofClock(self.simPace.speed, self.simPace:typical()))
            end
            -- Between two lives every card waits: who they are for isn't settled.
            if not self.hudHidden and not self.pauseMenuOpen and not filming and not self:isStationShown()
                and not Succession:isBetween() then
                -- Over the docked screens a card would cover their heads: a mission's is told in their message
                -- line, and a discovery's waits until they are closed.
                local tell = self:dockedTell()
                MissionRenderSystem:drawCards(Window:width(), Window:height(), tell)
                if not tell then DiscoveryRenderSystem:drawCards(Window:width(), Window:height()) end
            end
            -- The cursor freed in flight: its pointer, the thing under it and the edge's frame.
            FlightPointer:draw(self.player, Window:width(), Window:height(),
                self.mapMode == 0 and not self.pauseMenuOpen and not filming)
            -- Just out of a jump's gate, the light of the mist it came through fading into the new system.
            local fade = self:arrivalFade()
            if fade > 0 then
                UIPageJumpTransit.drawArrival(Window:width(), Window:height(), fade)
            end
            -- Just begun, the game comes up out of the black.
            EnterScreen.drawArrival(Window:width(), Window:height())
            self:drawNextLife(Window:width(), Window:height())
        end)
        SubscriberProfile:mark("render: hud", t)
    end
    PhotoLight.putBack()
end

--- The lens flares of the stars and of explosions, into the open pass.
---@private
function LimitTheoryRedux:drawFlares()
    for _, star in ipairs(self.starEntities or {}) do
        LensFlareSystem:drawStar(star, self.occluders)
    end
    ExplosionEffectSystem:drawFlares()
end

--- The galaxy and system map of the game (`Modules/Map`), made on first use from the galaxy, its
--- history and the player's system and ship, and made again when any of them is another than it was
--- made from (a rebuilt scene, a load). While the ship it knew is still there, another one flown is told to it
--- (`MapView:setPlayerShip`): the view stays as it is.
---@return MapView
function LimitTheoryRedux:map()
    local last = require("Modules.History").Genesis.last
    local model = last and last.model
    local shipId = self.playerShip and self.playerShip.id
    local map = self.gameMap
    local known = map and map.playerShip
    if known and shipId and known.id ~= shipId and Registry:hasEntity(known) then map:setPlayerShip(self.playerShip) end
    if map and (map.data.graph ~= self.galaxy or map.data.model ~= model or map.here ~= self.galaxySystem
            or (map.playerShip and map.playerShip.id) ~= shipId) then
        map:close()
        map:destroy()
        map = nil
        self.gameMap = nil
    end
    if not map then
        map = MapView({
            galaxy = self.galaxy, model = model, here = self.galaxySystem, playerShip = self.playerShip,
            pilot = self:mapPilot(),
            openScreen = function(name)
                local DockedScreen = require("UI.HmGui.Views.Gameplay.Docked.DockedScreen")
                if not DockedScreen.place() then return false end
                if name then
                    self:setMapMode(0)
                    DockedScreen.open(name)
                end
                return true
            end,
        })
        map.routeOverlay = self.routeOverlay
        self.gameMap = map
        -- Remade while it shows: it opens again.
        if self.mapMode == 2 then map:open() end
    end
    return map
end

--- The course plotted while the ship is in a port, or nil.
---@return PlayerCourse|nil
local function waitingCourse()
    return PlayerDockingSystem:isInPort() and PlayerDockingSystem:plotted() or nil
end

--- Plots `course` while the ship is in a port, to be flown once it is out, and says so.
---@param course PlayerCourse
---@return boolean plotted False in flight: the caller engages the autopilot
local function plotInPort(course)
    if not PlayerDockingSystem:isInPort() then return false end
    PlayerDockingSystem:plot(course)
    UIViewInGame:noticef("Course set: the autopilot flies it once you have undocked")
    return true
end

--- What the map flies the player's ship with: the autopilot and the travel drive (`MapPilot`). In a port it
--- plots the course the autopilot flies after undocking.
---@return MapPilot
function LimitTheoryRedux:mapPilot()
    return {
        active = function() return waitingCourse() ~= nil or AutoPilotSystem:isActive(self.playerShip) end,
        waiting = function() return waitingCourse() ~= nil end,
        target = function()
            local course = waitingCourse()
            if course then return course.entity end
            local ap = self.playerShip:get(ConstructComponents.AutoPilot)
            return ap and ap:isActive() and ap:getTargetEntity() or nil
        end,
        targetName = function()
            local course = waitingCourse()
            if not course then return AutoPilotSystem:getTargetName(self.playerShip) end
            if course.place then return course.place.name end
            if not course.entity then return "Position" end
            local name = course.entity:get(require('Modules.Core.Components.NameComponent'))
            return name and name:getName() or tostring(course.entity)
        end,
        -- A gate is flown through, which jumps; anything else is flown to. It takes the place of a journey.
        engage = function(entity)
            GalaxyRoute:clear()
            if plotInPort({ entity = entity }) then return true end
            if GateManager:isGate(entity) then return GateEntrySystem:flyThrough(entity) end
            AutoPilotSystem:engage(self.playerShip, entity)
        end,
        engagePoint = function(pos)
            GalaxyRoute:clear()
            if not plotInPort({ point = pos }) then AutoPilotSystem:engage(self.playerShip, pos) end
        end,
        engagePlace = function(place)
            GalaxyRoute:clear()
            if not plotInPort({ place = place }) then AutoPilotSystem:engagePlace(self.playerShip, place) end
        end,
        placeKey = function()
            local course = waitingCourse()
            if course then return course.place and course.place.key or nil end
            local ap = self.playerShip:get(ConstructComponents.AutoPilot)
            local place = ap and ap:getPlace()
            return place and place.key or nil
        end,
        cancel = function()
            PlayerDockingSystem:plot(nil)
            AutoPilotSystem:disengage(self.playerShip)
            GalaxyRoute:clear()
        end,
        drive = function() return self.player:driveState() end,
        toggleDrive = function() self.player:toggleDrive() end,
    }
end

--- What the cursor freed in flight does (`FlightPointer:update`): the HUD panels' keys, the autopilot,
--- docking and an own ship's orders.
---@return table
function LimitTheoryRedux:pointerActions()
    local actions = self.pointerActionsCache
    if actions and actions.ship == self.playerShip then return actions end
    actions = {
        ship = self.playerShip,
        pilot = self:mapPilot(),
        missions = function() self:toggleMissions() end,
        assets = function() self:toggleAssets() end,
        scan = function() Discovery.System:startScan() end,
        isGate = function(entity) return GateManager:isGate(entity) end,
        dockable = function(entity) return PlayerDockingSystem.inReach == entity end,
        dock = function() PlayerDockingSystem:dock() end,
        -- One of the player's own ships: its standing orders, those it can carry out and has not now.
        ordersFor = function(entity)
            local asset = PlayerAssets:rowOf(entity)
            local rows = {}
            if not (asset and asset.kind == "ship") then return rows end
            for _, o in ipairs(PlayerAssets.ordersFor(asset)) do
                if o[3] and o[1] ~= asset.orders then
                    local name = AssetsRenderSystem.OrderNames[o[1]] or o[2]
                    rows[#rows + 1] = { "Orders: " .. name:sub(1, 1) .. name:sub(2):lower(),
                        function() PlayerAssets:setOrders(asset.entity, o[1]) end }
                end
            end
            return rows
        end,
        flyRow = function(entity) return ShipSwitch:row(entity) end,
    }
    self.pointerActionsCache = actions
    return actions
end

--- Opens the map (2: the galaxy and system map) or, with 0, closes it.
---@param mode integer
function LimitTheoryRedux:setMapMode(mode)
    local was = self.mapMode
    self.mapMode = mode
    if mode ~= 0 and was == 0 then require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "map" }) end
    if was == 2 and mode ~= 2 and self.gameMap then self.gameMap:close() end
    if (was == 2) ~= (mode == 2) then
        local screen = GameMenu.onMap() and "map" or "menu"
        ScreenEvents:report(screen .. (mode == 2 and "Open" or "Close"))
    end
    if mode == 2 then
        self:map():open()
        CursorManager:free()
    else
        self.mapClosedFrame = true
    end
end

--- A game menu's key (`GameMenu`): opens the menu on its tab, shows its tab while the menu shows
--- another, and closes the menu while it shows its own.
---@param key string The tab's
function LimitTheoryRedux:toggleMenu(key)
    if self.mapMode ~= 2 then
        GameMenu.show(key)
        self:setMapMode(2)
    elseif GameMenu.current ~= key then
        GameMenu.show(key)
    else
        self:setMapMode(0)
    end
end

--- K: the Command tab (the map of what the player commands).
function LimitTheoryRedux:toggleAssets()
    self:toggleMenu("command")
end

--- Y: the Missions tab.
function LimitTheoryRedux:toggleMissions()
    self:toggleMenu("missions")
end

---@param data EventData
function LimitTheoryRedux:onInput(data)
    -- Wall-clock frame time: `data:deltaTime()` is scaled by the sim's time
    -- scale, which is 0 while paused, and the maps must stay usable then.
    local now = Engine:getTime()
    local realDt = self.lastInputTime and (now - self.lastInputTime) or 0
    self.lastInputTime = now
    -- The render of the frame keeps it (the cinematic camera)
    self.realDt = realDt
    IntroSequence:update(realDt)

    if self:handleAppInput() then return end
    self:updateSaveJobs()
    -- A load builds the world over frames: nothing of the game's input runs on it meanwhile.
    if self.loadJob and self.loadJob.started then return end
    if self.historyTimelapse then
        self:updateHistoryTimelapse(realDt)
        return
    end

    -- Regenerate waits a few frames between tearing down and building
    if self.rebuildInFrames then
        self.rebuildInFrames = self.rebuildInFrames - 1
        if self.rebuildInFrames <= 0 then
            self.rebuildInFrames = nil
            self:finishRegenerate()
        end
    end

    if not self.playerShip then return end
    local dt = data:deltaTime()

    -- The picture goes dark on the way to the next life: nothing opens over it.
    if Succession:isLeaving() then return self:updateNextLife(dt, realDt) end
    if self:handleFilmingInput(realDt) then return end

    -- Escape toggles the pause menu, from flight and from the maps alike; from
    -- the screens it opens (Debug, Settings, Load Game) it goes back to the
    -- pause menu.
    if Input:isPressed(ApplicationBindings.Escape) then
        if self.debugOpen then
            DebugView:escape()
        elseif self.settingsOpen then
            SettingsView:escape() -- asks about unsaved changes first, like Back
        elseif self.savesOpen then
            self:closeSaves()
        elseif self.pauseMenuOpen then
            self:closePauseMenu()
        elseif self:capturesText() then
            -- Escape leaves the map's search, a name typed there or a drag, not the map; a docked text field reads it itself.
            if self.mapMode == 2 then self.gameMap:letGoKeys() end
        elseif self.mapMode == 2 and self.gameMap:closeBattle() then
            -- The window on a battle closes first.
        elseif self.mapMode == 2 and require('Modules.Map.Screens.RealmsPage').closeTalk() then
            -- So does a talk with a leader.
        elseif self.mapMode == 0 and self.player and self.player:isCursorFree() then
            -- Escape steers again with the cursor freed in flight.
            FlightPointer:close(self.player)
        elseif not self:closeDockedScreens() then
            self:openPauseMenu()
        end
    end
    if self.pauseMenuOpen then return end
    DevTools:update(self)
    DevSwitches.update()
    if Succession:isBetween() then return self:updateNextLife(dt, realDt) end

    GeneralActions.CycleMapMode:update(dt)
    GeneralActions.Missions:update(dt)
    GeneralActions.Assets:update(dt)
    GeneralActions.ShipMenu:update(dt)
    GeneralActions.Codex:update(dt)
    GeneralActions.AutoPilotToggle:update(dt)
    GeneralActions.Regenerate:update(dt)
    GeneralActions.ReloadShaders:update(dt)
    GeneralActions.CycleLook:update(dt)
    -- Only where a game can be saved: a testbed scenario binds these keys to its own actions (the
    -- Weapon Testbed's AI toggle and trigger).
    if not (self.scenario and self.scenario.setup) then
        GeneralActions.QuickSave:update(dt)
        GeneralActions.QuickLoad:update(dt)
        if GeneralActions.QuickSave:isPressed() then self:quickSave() end
        if GeneralActions.QuickLoad:isPressed() then self:quickLoad() end
    end

    -- While the map's search is typed into, the keys are its.
    local typing = self:capturesText()
    -- The game menu's tabs (M the map, back to the flight view from it).
    local asked = self.menuAsked
    if asked then
        -- A docked screen asked for one.
        self.menuAsked = nil
        asked()
    end
    if GeneralActions.CycleMapMode:isPressed() and not typing then self:toggleMenu("map") end
    if GeneralActions.ShipMenu:isPressed() and not typing then self:toggleMenu("ship") end
    if GeneralActions.Codex:isPressed() and not typing then self:toggleMenu("codex") end
    if GeneralActions.Missions:isPressed() and not typing then self:toggleMissions() end
    if GeneralActions.Assets:isPressed() and not typing then self:toggleAssets() end
    if GeneralActions.CycleLook:isPressed() and not typing then self:cycleLook() end
    if ShipActions.SystemScan:isPressed() and not typing and self.mapMode == 0 then Discovery.System:startScan() end
    if self.playerShip and self.player then
        if ShipActions.Mine:isPressed() and not typing and self.mapMode == 0 then PlayerMining:toggle(self.playerShip) end
        -- Targets: what the player looks at, the next contact near the reticle, or none.
        if ShipActions.LockAhead:isPressed() and not typing and self.mapMode == 0 then
            FlightPointer:lockAhead(self.player)
        end
        if ShipActions.LockTarget:isPressed() and not typing and self.mapMode == 0 then
            PlayerAim:targetNearestReticle(self.playerShip)
        end
        -- Held, once: the lock's own press has gone before it.
        local holding = ShipActions.StepTarget:isHeld(Config.game.playerAim.stepHoldS)
        if holding and not self.steppedTarget and not typing and self.mapMode == 0 then
            PlayerAim:targetNearestReticle(self.playerShip)
        end
        self.steppedTarget = holding
        if ShipActions.ClearTarget:isPressed() and not typing and self.mapMode == 0 then
            PlayerAim:clearTarget()
            FlightPointer:select(nil)
        end
        if ShipActions.Prospect:isPressed() and not typing and self.mapMode == 0 then PlayerProspecting:pulse(self.playerShip) end
        -- The fleet's groups (digits; Ctrl+digit makes one; a held digit opens the order wheel while
        -- flying), unless the HUD modes' wheel or photo mode has the digits.
        if self.mapMode == 0 then
            FleetGroupKeys:update(dt, not typing and not GeneralActions.HudModes:isDown() and not PhotoModeSystem:isActive(),
                not PlayerDockingSystem:isDocked())
        end
        PlayerMining:update(self.playerShip)
        PlayerProspecting:update(self.playerShip)
        -- One key scans the target, and without one to scan it shows the ore in the rock ahead.
        local scanning = ShipActions.ScanView:isDown() and self:hasLetterKeys()
            and not PhotoModeSystem:isActive() and not PlayerDockingSystem:isDocked()
        if PlayerScan:update(self.playerShip, scanning, dt) then PlayerScanView:toggle() end
        PlayerScanView:update(self.playerShip, dt)
    end

    if self.mapClosedFrame and self.mapMode == 0 then
        self.mapClosedFrame = false
        self.player:setMode(self.player:getMode())
    end

    if self.mapMode > 0 then
        local ctrl = self.player:getActiveController()
        if ctrl and ctrl:isEnabled() then ctrl:disable() end
        self.player:setInputBlocked(true)

        local map = self:map()
        local mapTyping = map:capturesKeys()
        map:input(realDt)
        -- The search's letters are not the ship's (the travel drive's key is read with the map open).
        self.player:setTyping(map:capturesKeys())

        -- The autopilot's key flies to the selection or cancels, and the map stays open to watch.
        if not mapTyping and GeneralActions.AutoPilotToggle:isPressed() then map:runPilotAction() end
        return
    else
        -- Docked, the cursor is free for the station's market and the ship's keys rest.
        self.player:setTyping(typing)
        self:setDockedView(PlayerDockingSystem:isDocked())
        self.player:setInputBlocked(self.dockedView == true)
        -- A camera mode applied while docked (a menu closed, say) doesn't hide the market's cursor.
        if self.dockedView and not CursorManager:isVisible() then CursorManager:free() end
        -- Right click frees the cursor in flight, to point at things and the HUD (`FlightPointer`).
        if self.playerShip and not typing then FlightPointer:update(self.player, self:pointerActions(), realDt) end
    end

    self:handleGameKeys(dt)
end

--- The next look (Config.render.looks), as the Settings' Look: kept in user.ini with the other settings.
function LimitTheoryRedux:cycleLook()
    GameState.render.look = Looks.next(Looks.current())
    UserSettings.applyLook()
    UIViewInGame:notice("Look: " .. Looks.name(Looks.current()))
end

--- Photo mode (O) and the cinematic camera (U): their keys while one is on,
--- in place of the flight's. Escape leaves either. In a map, or with a menu
--- open, they don't start.
---@param realDt number wall-clock seconds since the last frame
---@return boolean consumed the frame's input went to photo mode or the cinematic camera
function LimitTheoryRedux:handleFilmingInput(realDt)
    self:syncPhotoView()
    PhotoActions.Toggle:update(realDt)
    PhotoActions.Cinematic:update(realDt)
    PhotoActions.NextShot:update(realDt)

    local free = self:hasLetterKeys()
    if PhotoActions.Toggle:isPressed() and (free or PhotoModeSystem:isActive()) then
        if CinematicDirector:isActive() then CinematicDirector:stop() end
        PhotoModeSystem:toggle(self.playerShip)
        if not PhotoModeSystem:isActive() then self:resumeFlightCamera() end
    elseif PhotoActions.Cinematic:isPressed() and (free or CinematicDirector:isActive()) then
        if PhotoModeSystem:isActive() then PhotoModeSystem:exit() end
        if CinematicDirector:isActive() then
            CinematicDirector:stop()
            self:resumeFlightCamera()
        else
            CinematicDirector:start()
        end
    end

    local photo, cinematic = PhotoModeSystem:isActive(), CinematicDirector:isActive()
    if not (photo or cinematic) then return false end

    if Input:isPressed(ApplicationBindings.Escape) then
        if photo then PhotoModeSystem:exit() else CinematicDirector:stop() end
        self:resumeFlightCamera()
        return true
    end
    -- The ship's keys rest (the player's camera controller is off: the active camera is the film's)
    self.player:setInputBlocked(true)
    if photo then
        PhotoModeSystem:handleInput(realDt)
    elseif PhotoActions.NextShot:isPressed() then
        CinematicDirector:nextShot()
    end
    return true
end

--- Photo mode's panel (the Gameplay page's Photo view) in place of the HUD's view while photo mode
--- is on, and the HUD's back once it is off.
function LimitTheoryRedux:syncPhotoView()
    local view = UIPageGameplay:getCurrentView()
    local name = view and view.name
    if PhotoModeSystem:isActive() then
        if name == "In_Game" then UIPageGameplay:setView("Photo") end
    elseif name == "Photo" then
        UIPageGameplay:setView("In_Game")
    end
end

--- Back to the player's camera mode, its controller and cursor, after filming.
function LimitTheoryRedux:resumeFlightCamera()
    self.player:setInputBlocked(false)
    self.player:setMode(self.player:getMode())
    if self.dockedView then CursorManager:free() end
end

--- PreSim: bookkeeping, then the writers of the ships' control input.
---@param data EventData
function LimitTheoryRedux:onPreSim(data)
    if not self.playerShip or self.historyTimelapse then return end
    local dt = data:deltaTime()

    AsteroidFieldSystem:update(dt, self.beltEntities, self.world, self.playerShip)
    MemoryReporter:update(dt)

    Succession:update(self, dt)
    self.player:update(dt)
    -- The aim follows the cursor the controller just moved; the trigger fires along it.
    PlayerAim:update(self.player, PlayerArmament.battery, self.world, dt)
    PlayerArmament:setTrigger(self.mapMode ~= 2 and not Succession:isBetween() and self.player:fireHeld())
    if not Succession:isBetween() then self:updateDocking() end
end

--- Sim: this handler owns the order, since the bus has none inside a stage. Bodies move, then
--- ships are actuated from their control input, then physics steps.
---@param data EventData
function LimitTheoryRedux:onSim(data)
    if not self.playerShip or self.historyTimelapse then return end
    local dt = data:deltaTime()

    local t = Engine:getTime()
    -- A static star system's bodies stay at their generated places (no orbital motion); asteroid
    -- fields still follow their parents.
    if not self.staticStarSystem then
        OrbitalSystem:update(self.orbiters, dt, self.followers)
    end
    SubscriberProfile:mark("orbits", t) t = Engine:getTime()
    AsteroidFieldSystem:updatePositions()
    AsteroidSpinSystem:update()
    SubscriberProfile:mark("asteroid positions", t) t = Engine:getTime()
    StationMotionSystem:update()
    SubscriberProfile:mark("station motion", t) t = Engine:getTime()
    GravityWellSystem:update(dt, self.world:getSolverSubsteps())
    SubscriberProfile:mark("gravity wells", t) t = Engine:getTime()

    TravelDriveSystem:update(dt, self.world:getSolverSubsteps())
    SubscriberProfile:mark("travel drive", t) t = Engine:getTime()
    ShipFlightSystem:update(dt)
    SubscriberProfile:mark("ship flight", t) t = Engine:getTime()
    if self.scenario.update then self.scenario.update(self, dt) end
    -- Weapons: targets and turrets before the physics step, AI, aim and
    -- firing right after it (shots in flight: onPostSim)
    self.weaponCombat:preUpdate(dt)
    SubscriberProfile:mark("weapons before", t) t = Engine:getTime()
    self.world:update(dt)
    SubscriberProfile:mark("physics", t) t = Engine:getTime()
    GroundContactSystem:update(self.world, dt)
    SubscriberProfile:mark("ground", t) t = Engine:getTime()
    self.weaponCombat:update(dt)
    SubscriberProfile:mark("weapons after", t)
    if self.scenario.postUpdate then self.scenario.postUpdate(self, dt) end
end

---@param data EventData
function LimitTheoryRedux:onPostSim(data)
    if not self.playerShip or self.historyTimelapse then return end
    self:updateSaves(data:deltaTime())
    -- Projectiles, beams, expired effect lights
    self.weaponCombat:postUpdate(data:deltaTime())
    -- Explosions age, and go when they are done
    ExplosionEffectSystem:update(data:deltaTime())
end

--- Regenerate (B): what the scenario does for it, or by default a new seed
--- and everything built again.
function LimitTheoryRedux:regenerateScenario()
    if self.scenario.regenerate then
        self.scenario.regenerate(self)
    else
        self.seed = self.rng:get31()
        self:regenerate()
    end
end

--- Build the star system, the player's ship, the stations and the scenario's
--- things again from `self.seed` (Regenerate picks a new seed first).
---
--- The old scene goes now and the new one comes a few frames later: the GPU
--- frees the old scene's textures only once the frames that drew them are
--- done, and building at once would need room for both (a Standard Solar
--- System alone takes about 4 GB).
function LimitTheoryRedux:regenerate()
    self:destroyScene()
    UIViewInGame:setPlayer(nil) -- no ship for the HUD meanwhile
    self.rebuildInFrames = REBUILD_DELAY_FRAMES
end

--- The second half of `regenerate`: build the scene again.
function LimitTheoryRedux:finishRegenerate()
    self.rng = RNG.Create(self.seed)
    self:attachNavigation()
    self:buildScene()
    self:populateScene()
    self:placePlayerShip()
    self.player:setShip(self.playerShip)
    UIViewInGame:setPlayer(self.player)
    self:setupScenario()
    self:collectSceneSystems()
end

-- The player's ship: built, and swapped for another.
require('States.App.LTheoryRedux.PlayerShip')(LimitTheoryRedux)
-- Saving and loading.
require('States.App.LTheoryRedux.SaveLoad')(LimitTheoryRedux)
-- Travelling to another star system.
require('States.App.LTheoryRedux.SystemSwitch')(LimitTheoryRedux)
-- The player's death, and who they go on as.
require('States.App.LTheoryRedux.NextLife')(LimitTheoryRedux)
-- The docked view, and what typed text keeps from the keys.
require('States.App.LTheoryRedux.DockedInput')(LimitTheoryRedux)

function LimitTheoryRedux:soundOn()
    GameState.audio.soundEnabled = true
    MusicPlayer:setVolume(MusicPlayer.lastVolume)
    SoundVolumes.apply()
end

function LimitTheoryRedux:soundOff()
    GameState.audio.soundEnabled = false
    MusicPlayer:setVolume(0)
    SoundVolumes.apply()
end

--* any operations we want to do before exiting the game
function LimitTheoryRedux:exit()
    -- A save being written is finished first: the game closes once it is on disk.
    if self.saveJob and not self.saveJob.done then
        self.exitWhenSaved = true
        UIViewInGame:notice("Finishing the save, then closing")
        return
    end
    -- Update Session vars ; temporary until we have a save state
    GameState.player.startupCamera = GameState.player.currentCamera
    -- Write player-specific game variables to preserve them across gameplay sessions (not a test
    -- run's: it changed them for itself)
    if not self.testRun then InitFiles:writeUserInits() end

    Engine:exit()
end

return LimitTheoryRedux
