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
local InitFiles    = require('Legacy.Systems.Files.InitFiles')
local UserSettings = require('Shared.UserSettings')

-- UI pages (HmGui): the Main_Menu page before a game, the Gameplay page in
-- game (In_Game view with the HUD text, Paused and Controls views for the pause
-- menu). The maps and world labels are still drawn by the state's onRender
-- through the rendering systems.
local UIRouter            = require('UI.HmGui.UICore.UIRouter')
local UIPageMainMenu      = require('UI.HmGui.Pages.MainMenu')
local UIPageGameplay      = require('UI.HmGui.Pages.Gameplay')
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
local CelestialLightingSystem  = require('Modules.Rendering.Systems.CelestialLightingSystem')
local LensFlareSystem          = require('Modules.Rendering.Systems.LensFlareSystem')
local WorldLabelRenderSystem   = require('Modules.UI.Systems.WorldLabelRenderSystem')
local RouteOverlayRenderSystem = require('Modules.UI.Systems.RouteOverlayRenderSystem')
local DrawEx                   = require('UI.DrawEx')
local ScreenProjection         = require('Shared.Helpers.ScreenProjection')
local EntityPosition           = require('Shared.Helpers.EntityPosition')
local AsteroidFieldSystem      = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local GeneralActions           = require('Input.ActionBindings.GeneralActions')
local CursorManager            = require('Input.CursorManager')
local Rulesets                 = require('Config.Gen.Rulesets')
local UniverseManager          = require('Modules.CelestialObjects.Managers.UniverseManager')
local SolarSystemVisualizer    = require('Modules.CelestialObjects.Managers.SolarSystemVisualizer')
local CoordinateRebaser        = require('Modules.CelestialObjects.Managers.CoordinateRebaser')
local OrbitalSystem            = require('Modules.CelestialObjects.Systems.OrbitalSystem')
local SystemMap                = require('Modules.CelestialObjects.Systems.SystemMap')
local MapView                  = require('Modules.Map.MapView')
local Entity                   = require('Core.ECS.Entity')
local ProjectManager           = require('Modules.Projects.Managers.ProjectManager')
local FormationSystem          = require('Modules.Formations.Systems.FormationSystem')
local EngineExhaustSystem      = require('Modules.Constructs.Systems.EngineExhaustSystem')
local MemoryReporter           = require('Modules.Profiling.MemoryReporter')
local ConstructManager         = require('Modules.Constructs.Managers.ConstructManager')
local StationGenerator         = require('Modules.Constructs.Managers.Generators.StationGenerator')
local SpawnerSystem            = require('Modules.Spawning.Systems.SpawnerSystem')
local DockingSystem            = require('Modules.Docking.Systems.DockingSystem')
local PlayerManager            = require('Modules.Player.Managers.PlayerManager')
local PlayerDockingSystem      = require('Modules.Player.Systems.PlayerDockingSystem')
-- Runs the player's operations step by step (it subscribes when loaded).
require('Modules.Player.Systems.PlayerOperationsSystem')
local _                        = require('Modules.Player.Systems.PlayerContractSystem') -- the player's security contracts
local _                        = require('Modules.Player.Systems.PlayerFinancesSystem') -- the player's book
local ShipActions              = require('Input.ActionBindings.ShipActions')
local WeaponCombatSystem       = require('Modules.Constructs.Systems.WeaponCombatSystem')
local ExplosionEffectSystem    = require('Modules.Constructs.Systems.ExplosionEffectSystem')

-- Skybox. This state also draws from the light-transport nebula, which the
-- Legacy namespace load used to register.
local Skybox = require('Shared.Generation.Skybox')
require('Shared.Generation.Nebula2')

-- How a game starts (New Game's Scenario list)
local Scenarios = require('Config.Scenarios')
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")
local HistoryTimelapse = require('UI.HistoryTimelapse')
local SaveGame = require('Core.Save.SaveGame')
local SaveArchetypes = require('Core.Save.SaveArchetypes')
local GameSave = require('States.GameSave')
local FrameScheduler = require('Shared.Tools.FrameScheduler')
local UIPageLoadingGame = require('UI.HmGui.Pages.LoadingGame')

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

---@diagnostic disable-next-line: duplicate-set-field
function LimitTheoryRedux:onInit()
    -- Expose the scene builder to the main menu (New Game button)
    GameState.startGame = function(seed, scenario) self:newGame(seed, scenario) end
    -- The save sections of the game itself (seed, scenario, galaxy, the player's ship) read this state.
    GameSave.attach(self)

    -- Presentation: borderless fullscreen with VSync off, unless user.ini says
    -- otherwise (exclusive mode forces a mode switch that lowers frame rates).
    UserSettings.useGameDisplayDefaults()
    -- Before user.ini: init lists the soundtracks that its menuTheme is matched
    -- against. The tracks get the saved volumes in loadMusic below.
    MusicPlayer:init()
    InitFiles:readUserInits()
    -- A test run (LTHEORY_MUTE, or LTHEORY_BACKGROUND, a run nobody watches) makes no sound, and
    -- leaves the player's settings as it found them: it doesn't write user.ini when it ends.
    if os.getenv("LTHEORY_MUTE") or os.getenv("LTHEORY_BACKGROUND") then
        self.testRun = true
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
    -- Captures (LTHEORY_CAPTURE) are silent: nobody listens to them, and the
    -- render validation runs a dozen in a row. (Not saved: captures never
    -- write user.ini.)
    if os.getenv('LTHEORY_CAPTURE') then
        self:soundOff()
    end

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
    end
    Input:setCursorVisible(true)

    -- Capture variant (render validation): LTHEORY_CAPTURE_VIEW picks the menu view, only under LTHEORY_CAPTURE.
    UIPageMainMenu:setView(os.getenv('LTHEORY_CAPTURE') and os.getenv('LTHEORY_CAPTURE_VIEW') or "Title")

    -- Straight into a game, skipping the main menu: LTR_AUTOSTART=1 (with
    -- LTR_SCENARIO=<scenario id>, else the default scenario), or a test state
    -- that set `autostartScenario` (Testbeds/WeaponSystem, PlanetTest...).
    -- Under LTHEORY_CAPTURE, LTHEORY_CAPTURE_SEED fixes the seed.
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
        local capture = os.getenv('LTHEORY_CAPTURE')
        local seed = capture and tonumber(os.getenv('LTHEORY_CAPTURE_SEED'))
        -- LTR_AUTOSTART is New Game without the menu, the history's timelapse included; a test state's
        -- start and a capture go straight into the game, unless LTHEORY_CAPTURE_TIMELAPSE=<seconds>
        -- asks a capture for the timelapse, played over that many seconds.
        local captureTimelapse = capture and tonumber(os.getenv('LTHEORY_CAPTURE_TIMELAPSE'))
        if captureTimelapse then GameState.gen.historyTimelapseSeconds = captureTimelapse end
        self:startGame(seed or self.autostartSeed or rng:get64(), autostart,
            { timelapse = not self.autostartScenario and (not capture or captureTimelapse ~= nil) })
    else
        -- Menu phase: spawn a star system behind the menu (the legacy
        -- GameView background path is gone; the modern pipeline renders it).
        self:createMenuBackground()
        UIRouter:setCurrentPage("Main_Menu")
    end
end

--- Spawn the menu background star system through the modern scene pipeline
--- (UniverseManager + Rulesets + SolarSystemVisualizer) with its own camera,
--- mirroring the camera pattern of the working testbed states.
function LimitTheoryRedux:createMenuBackground()
    if self.menuWorld then return end

    self.world = Physics.Create()
    self.menuWorld = self.world

    -- Skybox + universe at menu scale (Config.gen scaleSystemBack etc.)
    setMenuScale()
    -- Capture variant (render validation): LTHEORY_CAPTURE_SEED fixes the menu scene, only under LTHEORY_CAPTURE.
    self.menuSeed = os.getenv('LTHEORY_CAPTURE') and tonumber(os.getenv('LTHEORY_CAPTURE_SEED')) or rng:get64()
    self.seed = self.menuSeed
    self:createSkybox()
    self:generateUniverse(Scenarios.default.ruleset)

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

--- Open the in-game pause menu (Escape). The Gameplay page's Paused view
--- provides Return to Game / Controls / Back to Main Menu / Exit.
function LimitTheoryRedux:openPauseMenu()
    self.pauseMenuOpen = true
    GameState:Pause()
    -- Free the cursor (visible, no grab): gameplay runs FPS-style Locked,
    -- which pins the cursor and makes the Paused view unclickable.
    CursorManager:free()
    UIPageGameplay:setView("Paused")
end

--- Close the in-game pause menu and resume the sim.
function LimitTheoryRedux:closePauseMenu()
    self.pauseMenuOpen = false
    self.controlsOpen = false
    self.savesOpen = false
    UIPageGameplay:setView("In_Game")
    GameState:Unpause()
    -- Re-apply the gameplay cursor state for the current camera mode
    -- (Locked/Confined/Free), same pattern as the map-mode close path.
    if self.player then
        self.player:setMode(self.player:getMode())
    end
    if self.dockedView then CursorManager:free() end
end

--- Show the Controls (help) screen; the game stays paused.
function LimitTheoryRedux:openControls()
    self.controlsOpen = true
    UIPageGameplay:setView("Controls")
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

--- Back from the Controls screen to the pause menu.
function LimitTheoryRedux:closeControls()
    self.controlsOpen = false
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
    self:closePauseMenu()

    self:destroyScene()
    self.weaponCombat = nil
    RenderCoreSystem:setDebugPhysics(nil)
    -- The menu makes a skybox of its own
    if self.skybox then
        Registry:destroyEntity(self.skybox, Enums.Registry.EntityDestroyMode.DestroyChildren)
        self.skybox = nil
    end

    self.scenario = nil
    self.rebuildInFrames = nil
    UIViewInGame:setPlayer(nil)
    UIViewInGame:setOverlayLines(nil)
    UIViewInGame:setScenarioHud(nil)
    self.mapMode = 0

    -- What the game's systems made outside the scene: its cameras, the map's, the orders the
    -- navigation world left, the projects and formations of its factions, the plumes' drawer.
    if self.player then self.player:destroy() end
    self.player = nil
    if self.gameMap then self.gameMap:destroy() end
    self.gameMap = nil
    GameState.ui.mapOpen = false
    Nav.clearOrders()
    ProjectManager:clear()
    FormationSystem:clear()
    EngineExhaustSystem:clear()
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
---@param options { timelapse: boolean|nil, load: LoadedSave|nil, onProgress: function|nil }|nil `load`: a save
---(`SaveGame.read`) to load into the scene instead of a new game's start; `onProgress(fraction, label)`
---hears how far its restore is
function LimitTheoryRedux:startGame(seed, scenario, options)
    -- Everything with a larger id is the game's: what its teardown must leave nothing of (`sweepGame`).
    self.gameSince = tonumber(Guid.Create())
    setGameScale()
    GameState:SetState(Enums.GameStates.InGame)

    -- In-game soundtrack: queue every non-menu track and play one.
    MusicPlayer:playAmbient()

    -- Drop the menu background (its universe/world/camera) before building
    -- the gameplay scene.
    self:cleanupMenuBackground()

    self.cfg = SceneConfig
    self.scenario = scenario or Scenarios.default
    -- Bodies stay at their generated positions unless the scenario has
    -- orbits (see onSim)
    self.staticStarSystem = not self.scenario.orbits
    -- Random universe each game: a nil seed means "surprise me", never a
    -- fixed default (the same universe on every New Game would be stale).
    self.seed = seed or rng:get64()
    self.rng = RNG.Create(self.seed)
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
    local clock = TimeStamp.Now()
    self:createSkybox()
    -- A load runs as a task (`loadGame`): its frames are drawn between the steps of the start.
    FrameScheduler:checkpoint()
    self:buildScene(options and options.timelapse, load)
    if load then
        Log.Info("Load: the world generated in %.0f ms", clock:getElapsed() * 1000)
        FrameScheduler:checkpoint()
        self:restoreSave(load, options.onProgress)
    end
    if self.historyTimelapse then
        -- The timelapse is the loading view: the game's systems wait, frozen, until it is done.
        GameState:Pause()
        CursorManager:free()
        return
    end
    self:finishStartGame()
end

--- The rest of `startGame`, after the scene was built (and its history's timelapse played): the
--- stations, the player's controller, the maps and the scenario.
function LimitTheoryRedux:finishStartGame()
    self:populateScene()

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

    -- System maps
    self.mapState = SystemMap:create()
    self.gameMap = nil -- made when first opened (`map`)
    self.mapMode = 0  -- 0=off, 1=2D, 2=the galaxy and system map
    GameState.ui.mapOpen = false

    self:setupScenario()
    self:collectSceneSystems()

    -- Swap the menu for the Gameplay page. Its In_Game view draws on top of
    -- the HUD and labels that the state's onRender draws.
    UIRouter:setCurrentPage("Gameplay")
    UIPageGameplay:setView("In_Game")
end

--- The skybox for `self.seed`: nebula, stars, light direction.
function LimitTheoryRedux:createSkybox()
    self.skybox = Skybox.Create(self.seed)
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
    self.sceneEntities = {}
    self.sceneConstructs = {}
    -- What the spawner makes (stations, ore fields, AI ships) is labelled like the scene's own things.
    SpawnerSystem:attach(self.world, self.constructManager, {
        weaponCombat = self.weaponCombat,
        onSpawned = function(entity, label, kind)
            if not label then return end
            -- A ship docked at a station would cover the station's label with its own.
            local visible = kind == "ship" and function()
                local phase = DockingSystem:phaseOf(entity)
                return phase ~= Enums.DockingPhase.Docked and phase ~= Enums.DockingPhase.Entering
            end or nil
            table.insert(self.labeledEntities, { entity = entity, label = label, visible = visible })
        end,
    })
    if self.scenario.galaxy then
        self:generateGalaxy(self.scenario.galaxy, load)
    else
        self.galaxy, self.galaxySystem = nil, nil
        self:generateUniverse(self.scenario.ruleset or Scenarios.default.ruleset)
    end
    SaveGame.markGenerated()
    self.stations = {}
    self.historyTimelapse = nil
    self.pendingDensity = nil
    if load then return end
    -- New Game runs as a task (`newGame`): its frames are drawn between the steps of the start.
    FrameScheduler:checkpoint()
    self:spawnPlayerShip()
    -- The player owns the ship, with an account and a hold (doc/script/player.md).
    PlayerManager:begin(self.playerShip)
    FrameScheduler:checkpoint()
    if self.scenario.stations ~= false then
        -- The system's planned economy, at the New Game density; plain stations when it has none.
        local density = self.scenario.economyDensity or GameState.gen.economyDensity or 0
        -- The universe's history first, which seeds the planned economy from its present.
        local years = self.scenario.historyYears or GameState.gen.historyYears or 0
        if years > 0 and density > 0 then
            local gen = GameState.gen
            local every = timelapse and self.galaxy and gen.historyTimelapse and gen.historyTimelapseEvery or nil
            local Genesis = require("Modules.History").Genesis
            Genesis:seed(self.seed, years, gen.historySystems or 200, self.galaxy, every,
                self.scenario.historySettleDifficulty or gen.historySettleDifficulty)
            FrameScheduler:checkpoint()
            local last = Genesis.last
            if last and last.frames then
                self.historyTimelapse = HistoryTimelapse(self.galaxy, last.model, last.frames, last.annals,
                    { seconds = gen.historyTimelapseSeconds })
            end
        end
        self.pendingDensity = density
    end
end

--- The stations of the scene `buildScene` built: the system's planned economy, seeded by its history.
function LimitTheoryRedux:populateScene()
    local density = self.pendingDensity
    self.pendingDensity = nil
    if density and not SpawnerSystem:populate(self.planets, density) then self:spawnStations() end
end

local TIMELAPSE_SKIP = { Button.MouseLeft, Button.KeyboardSpace, Button.KeyboardEnter, Button.KeyboardEscape }

--- The history's timelapse while it plays as New Game's loading view: a click or a key skips to the
--- present, and the start goes on once it is done.
---@param dt number Real seconds
function LimitTheoryRedux:updateHistoryTimelapse(dt)
    local timelapse = self.historyTimelapse
    for _, button in ipairs(TIMELAPSE_SKIP) do
        if Input:isPressed(button) then timelapse:skip() break end
    end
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
    if self.scenario.setup then
        self.scenario.setup(self)
    end
    -- The scenario's text, which the HUD shows under its zone line
    local overlayLines = self.scenario.overlayLines
    UIViewInGame:setOverlayLines(overlayLines and function() return overlayLines(self) end or nil)
    -- The scenario's own HUD components, which the HUD draws with its own
    UIViewInGame:setScenarioHud(self.scenario.hud)
end

--- Orbits, gravity wells and the maps' entity lists, after the scene changed.
function LimitTheoryRedux:collectSceneSystems()
    -- Orbits are set up only where they run: a static scene's bodies stay at their generated places,
    -- and predictions (the planner's, the wells') take them as fixed.
    if self.staticStarSystem then
        self.orbiters, self.followers = {}, {}
    else
        self.orbiters, self.followers = OrbitalSystem:collectOrbiters(self.universe)
    end
    GravityWellSystem:collectZones()
    self.mapState._entityListBuilt = false
    self.mapState._dotCache = nil
    SystemMap:collectEntities(self.mapState, self.playerShip)
    -- The maps open on the player's ship
    SystemMap:selectShip(self.mapState)
    if self.gameMap then self.gameMap:scanBodies() end
end

--- Generate the universe through UniverseManager + SolarSystemVisualizer.
---@param ruleset Ruleset
function LimitTheoryRedux:generateUniverse(ruleset)
    self.universe = UniverseManager:createUniverse(ruleset, self.seed)
    self:materializeUniverse()
end

--- New Game's galaxy settings; under LTHEORY_CAPTURE, LTHEORY_GALAXY_COUNT (an exact number of systems) and
--- LTHEORY_GALAXY_DIMS (2 or 3) override them, to measure a large galaxy.
---@return table
function LimitTheoryRedux:galaxySettings()
    local settings = GameState.gen.galaxy
    local count, dims = tonumber(os.getenv("LTHEORY_GALAXY_COUNT") or ""), tonumber(os.getenv("LTHEORY_GALAXY_DIMS") or "")
    if not os.getenv("LTHEORY_CAPTURE") or not (count or dims) then return settings end
    local copy = {}
    for k, v in pairs(settings) do copy[k] = v end
    copy.count = count or copy.count
    copy.dimensions = dims or copy.dimensions
    return copy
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
        self.galaxy = UniverseManager:createGalaxy(ruleset, galaxySeed, self:galaxySettings())
        self.galaxySystem = self.galaxy.start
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
--- (Back to Main Menu, Regenerate), and labelled if it has a label.
---@param entity Entity
---@param options { label: string|nil, addBody: boolean|nil, bodyAdded: boolean|nil }|nil addBody: put its rigid body into the physics world (and take it out again on removal); bodyAdded: it is in the world already (take it out on removal)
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
    if options.label then
        table.insert(self.labeledEntities, { entity = entity, label = options.label })
    end
end

--- A construct (ConstructManager handle) a scenario added: destroyed with the
--- scene, and labelled if it has a label.
---@param handle table
---@param label string|nil
function LimitTheoryRedux:addSceneConstruct(handle, label)
    table.insert(self.sceneConstructs, handle)
    if label then
        table.insert(self.labeledEntities, { entity = handle.root, label = label })
    end
end

local function forgetLabel(labels, entity)
    for i = #labels, 1, -1 do
        if labels[i].entity == entity then
            table.remove(labels, i)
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
    forgetLabel(self.labeledEntities, entity)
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
    forgetLabel(self.labeledEntities, handle.root)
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

--- Remove what a game built: the scenario's things, the stations, the star
--- system and (unless kept) the player's ship.
---@param keepShip boolean|nil
function LimitTheoryRedux:destroyScene(keepShip)
    require('Modules.Rendering.Systems.SpeedFeelSystem'):disable()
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
    self:setDockedView(false)
    -- The spawner's stations and ships go while their bodies are still in the physics world.
    SpawnerSystem:clear()
    -- What systems keep about the old world's stations and ships
    require('Modules.Factions.Systems.ThreatSystem'):clear()
    -- Beams, projectiles and effect lights, before the ships they came from
    if self.weaponCombat then
        self.weaponCombat:clear()
    end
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

    for _, station in ipairs(self.stations or {}) do
        local rbCmp = station:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then
            self.world:removeRigidBody(rbCmp:getRigidBody())
        end
        Registry:destroyEntity(station, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    self.stations = {}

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
        PlayerManager:clear()
    end

    self.planets = {}
    self.labeledEntities = {}
    self.starEntity = nil
    self.beltEntities = {}
    AsteroidFieldSystem:cleanup(self.world)

    releaseGpuMemory()
end

--- Collect planets, labels, the star and the belts from the registry views.
function LimitTheoryRedux:collectEntities()
    self.planets = {}
    self.labeledEntities = {}
    self.beltEntities = {}
    self.starEntity = nil

    -- Numbered in registry order, as the system map numbers them.
    for entity in Registry:view(CelestialComponents.Planet) do
        table.insert(self.planets, entity)
        table.insert(self.labeledEntities, { entity = entity, label = "Planet " .. #self.planets })
    end
    local moons = 0
    for entity in Registry:view(CelestialComponents.Moon) do
        moons = moons + 1
        table.insert(self.labeledEntities, { entity = entity, label = "Moon " .. moons })
    end
    for entity in Registry:view(CelestialComponents.Star) do
        self.starEntity = entity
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

--- Spawn the player's ship where the scenario says, or at the default spot: a fighter in the
--- independents' hull style (`HullStyleDefs`), as the ships the player buys are built (the player
--- has no faction).
function LimitTheoryRedux:spawnPlayerShip()
    local spawnPos = self.scenario.spawnShip and self.scenario.spawnShip(self) or self:defaultShipSpawn()
    local HullStyles = require('Shared.Definitions.HullStyleDefs')
    local generation = HullStyles.generationOf(HullStyles.forFactionType(nil), "Fighter")
    self:createPlayerShip(spawnPos, Enums.ShipType.Fighter, 1, self.rng:get31(), generation)
end

--- Build a flyable ship for the player.
---@param position Position
---@param shipType integer Enums.ShipType
---@param hullIdx integer index into Config.game.shipHulls (size)
---@param seed integer
---@param generation table|nil A styled hull's generation (`HullStyleDefs.generationOf`); nil for the
---ship type's legacy hull
function LimitTheoryRedux:createPlayerShip(position, shipType, hullIdx, seed, generation)
    local hullCfg = Config.game.shipHulls
    -- A styled hull is sized as an NPC's of its kind (the Solo hull's scale).
    local hull = generation and Enums.ShipHulls.Solo or hullIdx

    self.playerShipHandle = self.constructManager:createShip({
        seed = seed,
        shipType = shipType,
        config = {
            position = position,
            scale = hullCfg.scale[hull],
            isKinematic = false,
            -- The Legacy basic and capital generators size the hull by its
            -- index; the fighter's has its own size
            hull = (generation or shipType ~= Enums.ShipType.Fighter) and hull or nil,
            -- Mass, drag and thrust: Solo is the only flight profile so far
            flightProfile = Enums.FlightProfile.Solo,
            generation = generation,
        },
    })
    self.playerShip = self.playerShipHandle.root
    -- A save rebuilds it from its seed and hull (`States/GameSave`).
    self.playerShipHull, self.playerShipStyled = hullIdx, generation ~= nil
    SaveArchetypes.mark(self.playerShip, "player.ship")

    self.playerShip:add(ConstructComponents.TravelDrive())
    self.playerShip:add(ConstructComponents.AutoPilot())
    self.playerShip:add(ConstructComponents.ShipFlightControl())
    self.playerShip:add(ConstructComponents.ControlInput())
    self.playerShip:add(PhysicsComponents.GravityWell(
        ConstructComponents.FlightProfile.ProfileOf(self.playerShip).linearDrag))

    Log.Info("Player ship spawned at (%.1f, %.1f, %.1f)", position.x, position.y, position.z)
end

--- Swap the player's ship for a new one in the same place (a scenario's
--- showcase of hulls, say).
---@param shipType integer Enums.ShipType
---@param hullIdx integer index into Config.game.shipHulls
---@param seed integer
function LimitTheoryRedux:replacePlayerShip(shipType, hullIdx, seed)
    local oldBody = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local position = oldBody:getPos()
    -- The orbit camera goes back to following the ship (the new one)
    if self.player:getOrbitTarget() == self.playerShip then
        self.player:setOrbitTarget(nil)
    end
    self.constructManager:destroy(self.playerShipHandle)
    self:createPlayerShip(Position(position.x, position.y, position.z), shipType, hullIdx, seed)
    self.player:setShip(self.playerShip)
    PlayerManager:setShip(self.playerShip)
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
        table.insert(self.labeledEntities, { entity = station, label = "Station " .. i })
    end
end

--- Fills the autopilot's overlay (target, route, progress) from the player's order and hands it to both
--- maps. Returns it, or nil while the autopilot is off.
---@return table|nil
function LimitTheoryRedux:updateAutopilotOverlay()
    local ship = self.playerShip
    local targetPos = AutoPilotSystem:getTargetPosition(ship)
    if not targetPos then
        self.mapState.routeOverlay = nil
        if self.gameMap then self.gameMap.routeOverlay = nil end
        return nil
    end
    local overlay = autopilotOverlay
    overlay.targetPos = targetPos
    overlay.route = AutoPilotSystem:getRoute(ship, overlay.route)
    overlay.flown = AutoPilotSystem:getRouteFlown(ship, overlay.flown)
    overlay.progress = AutoPilotSystem:getProgress(ship)
    overlay.planning = AutoPilotSystem:isPlanning(ship)
    overlay.shipPos = EntityPosition.Get(ship)
    self.mapState.routeOverlay = overlay
    if self.gameMap then self.gameMap.routeOverlay = overlay end
    return overlay
end

---@param data EventData
function LimitTheoryRedux:onRender(data)
    -- A load builds the world over frames: only the loading screen draws meanwhile.
    if self.loadJob and self.loadJob.started then
        self:immediateUI(function()
            UIPageLoadingGame.drawBackdrop(Window:width(), Window:height())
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
            self:updateMenuCamera(data:deltaTime())
            CelestialLightingSystem:update(self.starEntity)
            RenderCoreSystem:render(data)
        end
        self:immediateUI(function()
            Gui:draw()
            -- A menu view's own drawing on top (New Game's galaxy preview).
            if GameState.render.menuOverlay then GameState.render.menuOverlay() end
        end)
        return
    end

    CelestialLightingSystem:update(self.starEntity)
    local overlay = self:updateAutopilotOverlay()

    -- The HUD text (In_Game view) hides with the HUD toggle and in the 3D map.
    UIViewInGame:setHudShown(not self.hudHidden and self.mapMode ~= 2)

    if self.mapMode == 2 then
        -- The map stands in for the world: the world is not drawn under it. Its own clock runs while
        -- the game is paused.
        local now = Engine:getTime()
        local realDt = self.lastMapRender and math.min(now - self.lastMapRender, 0.1) or 0
        self.lastMapRender = now
        -- A capture steps the map's clock evenly, so its fades and flights land on the same frames.
        if self.captureMode then realDt = 1 / 60 end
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
            -- The pause menu over the map.
            Gui:draw()
        end)
    else
        self.lastMapRender = nil
        RenderCoreSystem:render(data)

        self:immediateUI(function()
            -- The flares go under the HUD and the pause menu
            LensFlareSystem:draw(self.starEntity, self.labeledEntities)
            ExplosionEffectSystem:drawFlares()
            Gui:draw()
            -- These draw after Gui:draw, so they'd sit on top of the pause menu,
            -- the Controls screen and the docked screens: hide them while those are open.
            local showHud = not self.hudHidden and not self.pauseMenuOpen and not self.dockedView
            -- Name labels next to planets, stations and the nearest asteroids:
            -- the Show HUD Indicator Names setting.
            local showLabels = showHud and GameState.ui.showIndicatorNames
            -- Labels keep clear of the scenario's overlay text.
            local overlay = UIViewInGame:overlayRect()
            local reserved = overlay and { overlay } or nil
            if showLabels then
                WorldLabelRenderSystem:draw(self.labeledEntities, nil, reserved)
            end

            local spawned = AsteroidFieldSystem:getSpawnedEntities()
            if #spawned > 0 and showLabels then
                local eye = CameraManager:getEye()
                if eye then
                    for _, aInfo in ipairs(spawned) do
                        aInfo._dist = (aInfo.pos.x - eye.x)^2 + (aInfo.pos.z - eye.z)^2
                    end
                    table.sort(spawned, function(a, b) return a._dist < b._dist end)
                end
                local asteroidLabels = {}
                for i = 1, math.min(10, #spawned) do
                    table.insert(asteroidLabels, {
                        entity = spawned[i].entity,
                        label = spawned[i].label,
                    })
                end
                WorldLabelRenderSystem:draw(asteroidLabels, 20000, reserved)
            end

            if self.mapMode == 1 then
                SystemMap:collectEntities(self.mapState, self.playerShip)
                SystemMap:draw(self.mapState, 0, 0, Window:width(), Window:height())
            elseif overlay and showHud and overlay.route and #overlay.route > 0 then
                -- Flight view: a marker on the next waypoint
                RouteOverlayRenderSystem:drawNextMarker(
                    ScreenProjection.active(flightProjector), overlay.route[1], overlay.shipPos)
            end
            if self.mapMode == 0 and showHud then self:drawAimMarker() end
        end)
    end
end

-- The chase flight's aim marker: a ring with four ticks where the cursor steers (the system cursor
-- is hidden), and a faint line to it from the centre, as long as the turn it asks for.
local AIM_COLOR = Color(0.51, 0.92, 1.00, 0.9)
local AIM_LINE_COLOR = Color(0.51, 0.92, 1.00, 0.25)
local AIM_SIZE = 16

--- Draws the chase flight's aim marker, when the player steers by the cursor.
function LimitTheoryRedux:drawAimMarker()
    local x, y = self.player:aimMarker()
    if not x then return end
    local cx, cy = Window:width() / 2, Window:height() / 2
    if (x - cx) ^ 2 + (y - cy) ^ 2 > AIM_SIZE * AIM_SIZE then DrawEx.Line(cx, cy, x, y, AIM_LINE_COLOR, true) end
    DrawEx.Ring(x, y, AIM_SIZE, AIM_COLOR, false)
    DrawEx.Line(x - AIM_SIZE, y, x - 2, y, AIM_COLOR, true)
    DrawEx.Line(x, y - AIM_SIZE, x, y - 2, AIM_COLOR, true)
    DrawEx.Line(x + AIM_SIZE, y, x + 2, y, AIM_COLOR, true)
    DrawEx.Line(x, y + AIM_SIZE, x, y + 2, AIM_COLOR, true)
end

--- The galaxy and system map of the game (`Modules/Map`), made on first use from the galaxy, its
--- history and the player's system.
---@return MapView
function LimitTheoryRedux:map()
    if not self.gameMap then
        local last = require("Modules.History").Genesis.last
        self.gameMap = MapView({
            galaxy = self.galaxy, model = last and last.model, here = self.galaxySystem, playerShip = self.playerShip,
        })
        self.gameMap.routeOverlay = self.mapState and self.mapState.routeOverlay
    end
    return self.gameMap
end

--- Opens a map (1: the 2D system map, 2: the galaxy and system map) or, with 0, closes it.
---@param mode integer
function LimitTheoryRedux:setMapMode(mode)
    local was = self.mapMode
    self.mapMode = mode
    GameState.ui.mapOpen = (mode == 2)
    self.mapState.enabled = (mode == 1)
    if was == 2 and mode ~= 2 then self:map():close() end
    if mode == 1 then
        self.mapState._entityListBuilt = false
        self.mapState._dotCache = nil
        SystemMap:collectEntities(self.mapState, self.playerShip)
        CursorManager:free()
    elseif mode == 2 then
        self:map():open()
        CursorManager:free()
    else
        self.mapClosedFrame = true
    end
end

--- Scripted map views for captures: LTHEORY_MAP="<frame>:<actions>;..." runs `MapView:script`'s actions
--- at those frames of the game (counted from its first input), `open` and `close` opening and closing
--- the map.
function LimitTheoryRedux:runMapScript()
    if self.mapScript == nil then
        self.mapScript = false
        local spec = os.getenv("LTHEORY_MAP")
        if spec then
            self.mapScript = {}
            for frame, actions in spec:gmatch("(%d+):([^;]+)") do self.mapScript[tonumber(frame)] = actions end
        end
        self.mapScriptFrame = 0
    end
    if not self.mapScript then return end
    self.mapScriptFrame = self.mapScriptFrame + 1
    local actions = self.mapScript[self.mapScriptFrame]
    if not actions then return end
    Log.Info("LTHEORY_MAP frame %d: %s", self.mapScriptFrame, actions)
    if actions:find("open") and self.mapMode ~= 2 then self:setMapMode(2) end
    if self:map():script(actions) == "close" and self.mapMode ~= 0 then self:setMapMode(0) end
end

--- Whether a map's selection is somewhere the autopilot can go: anything but nothing or the player's own ship.
---@param entry table|nil A map's selected entry
---@return boolean
function LimitTheoryRedux:isFlyableTarget(entry)
    return entry ~= nil and entry.entity ~= nil and entry.entity.id ~= self.playerShip.id
end

---@param data EventData
function LimitTheoryRedux:onInput(data)
    -- Wall-clock frame time: `data:deltaTime()` is scaled by the sim's time
    -- scale, which is 0 while paused, and the maps must stay usable then.
    local now = Engine:getTime()
    local realDt = self.lastInputTime and (now - self.lastInputTime) or 0
    self.lastInputTime = now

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

    -- Escape toggles the pause menu (Return to Game / Controls / Back to Main
    -- Menu / Exit); from the Controls screen it goes back to the pause menu.
    -- In a system map it only freezes the sim (as P does), so the map stays usable.
    if Input:isPressed(ApplicationBindings.Escape) then
        if self.controlsOpen then
            self:closeControls()
        elseif self.savesOpen then
            self:closeSaves()
        elseif self.pauseMenuOpen then
            self:closePauseMenu()
        elseif self.mapMode == 2 and self.gameMap and self.gameMap:capturesKeys() then
            -- Escape leaves the map's search, not the map.
            self.gameMap:endSearch(true)
        elseif self.mapMode > 0 then
            self:togglePause()
        else
            self:openPauseMenu()
        end
    end
    if self.pauseMenuOpen then return end

    GeneralActions.CycleMapMode:update(dt)
    GeneralActions.AutoPilotToggle:update(dt)
    GeneralActions.Regenerate:update(dt)
    GeneralActions.ReloadShaders:update(dt)
    GeneralActions.QuickSave:update(dt)
    GeneralActions.QuickLoad:update(dt)
    if GeneralActions.QuickSave:isPressed() then self:quickSave() end
    if GeneralActions.QuickLoad:isPressed() then self:quickLoad() end

    -- While the map's search is typed into, the keys are its.
    local typing = self.mapMode == 2 and self.gameMap ~= nil and self.gameMap:capturesKeys()
    if GeneralActions.CycleMapMode:isPressed() and not typing then
        -- M: the galaxy and system map, then the 2D system map, then the flight view.
        self:setMapMode(({ [0] = 2, [2] = 1, [1] = 0 })[self.mapMode])
    end
    self:runMapScript()

    if self.mapClosedFrame and self.mapMode == 0 then
        self.mapClosedFrame = false
        self.player:setMode(self.player:getMode())
    end

    if self.mapMode > 0 then
        local ctrl = self.player:getActiveController()
        if ctrl and ctrl:isEnabled() then ctrl:disable() end
        self.player:setInputBlocked(true)

        if self.mapMode == 1 then
            SystemMap:updateInput(self.mapState, realDt)

            if GeneralActions.AutoPilotToggle:isPressed() and self:isFlyableTarget(self.mapState.selected) then
                local sel = self.mapState.selected
                if sel.clickPos then
                    -- A point on a belt keeps its place on the planet it goes round
                    local frame = sel._clickLocalX and sel._parentEntity or nil
                    AutoPilotSystem:engage(self.playerShip, sel.clickPos, frame)
                else
                    AutoPilotSystem:engage(self.playerShip, sel.entity)
                end
                self.mapMode = 0
                self.mapState.enabled = false
                self.mapClosedFrame = true
            end
        else
            local map = self:map()
            local typing = map:capturesKeys()
            map:input(realDt)

            if not typing and GeneralActions.AutoPilotToggle:isPressed() and self:isFlyableTarget(map:selectedEntry()) then
                AutoPilotSystem:engage(self.playerShip, map:selectedEntity())
                self:setMapMode(0)
            end
        end
        return
    else
        -- Docked, the cursor is free for the station's market and the ship's keys rest.
        self:setDockedView(PlayerDockingSystem:isDocked())
        self.player:setInputBlocked(self.dockedView == true)
        -- A camera mode applied while docked (a menu closed, say) doesn't hide the market's cursor.
        if self.dockedView and not CursorManager:isVisible() then CursorManager:free() end
    end

    if GeneralActions.AutoPilotToggle:isPressed() then
        if AutoPilotSystem:isActive(self.playerShip) then
            AutoPilotSystem:disengage(self.playerShip)
        end
    end

    if self.scenario.onInput then
        self.scenario.onInput(self, dt)
    end

    if GeneralActions.Regenerate:isPressed() then
        self:regenerateScenario()
    end

    if GeneralActions.ReloadShaders:isPressed() then
        local Material = require("Shared.Rendering.Material")
        Cache.ReloadShaders()
        Material.ReloadAll()
    end
end

--- PreSim: bookkeeping, then the writers of the ships' control input.
---@param data EventData
function LimitTheoryRedux:onPreSim(data)
    if not self.playerShip or self.historyTimelapse then return end
    local dt = data:deltaTime()

    AsteroidFieldSystem:update(dt, self.beltEntities, self.world, self.playerShip)
    MemoryReporter:update(dt)

    self.player:update(dt)
    self:updateDocking()
end

--- The dock and undock keys (read after the controller has updated the ship's bindings): the dock
--- key asks for a port at the station in reach, the undock key leaves it; the flight keys call off a
--- docking still on its way in.
function LimitTheoryRedux:updateDocking()
    if self.pauseMenuOpen or self.mapMode > 0 then return end
    if ShipActions.Dock:isPressed() then
        if not PlayerDockingSystem:dock() and PlayerDockingSystem:isDocked() then PlayerDockingSystem:undock() end
    elseif ShipActions.Undock:isPressed() then
        PlayerDockingSystem:undock()
    elseif self.player:takesTheControls() then
        PlayerDockingSystem:cancelApproach()
    end
end

--- Shows or hides the docked view: the cursor is freed for the station's market while docked, and
--- the camera mode's cursor comes back on leaving.
---@param docked boolean
function LimitTheoryRedux:setDockedView(docked)
    if (self.dockedView == true) == docked then return end
    self.dockedView = docked
    if docked then
        CursorManager:free()
    elseif self.player then
        self.player:setMode(self.player:getMode())
    end
end

--- Sim: this handler owns the order, since the bus has none inside a stage. Bodies move, then
--- ships are actuated from their control input, then physics steps.
---@param data EventData
function LimitTheoryRedux:onSim(data)
    if not self.playerShip or self.historyTimelapse then return end
    local dt = data:deltaTime()

    -- Static star system: skip orbital motion so bodies stay at their
    -- generated positions (deterministic scene while orbital mechanics
    -- are still being developed). Asteroid fields still follow parents.
        local t = Engine:getTime()
    if not self.staticStarSystem then
        OrbitalSystem:update(self.orbiters, dt, self.followers)
    end
    SubscriberProfile:mark("orbits", t) t = Engine:getTime()
    AsteroidFieldSystem:updatePositions()
    SubscriberProfile:mark("asteroid positions", t) t = Engine:getTime()
    GravityWellSystem:update(dt, self.world:getSolverSubsteps())
    SubscriberProfile:mark("gravity wells", t) t = Engine:getTime()

    TravelDriveSystem:update(dt)
    SubscriberProfile:mark("travel drive", t) t = Engine:getTime()
    ShipFlightSystem:update()
    SubscriberProfile:mark("ship flight", t) t = Engine:getTime()
    if self.scenario.update then self.scenario.update(self, dt) end
    -- Weapons: targets and turrets before the physics step, AI, aim and
    -- firing right after it (shots in flight: onPostSim)
    self.weaponCombat:preUpdate(dt)
    SubscriberProfile:mark("weapons before", t) t = Engine:getTime()
    self.world:update(dt)
    SubscriberProfile:mark("physics", t) t = Engine:getTime()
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
    self.player:setShip(self.playerShip)
    UIViewInGame:setPlayer(self.player)
    self:setupScenario()
    self:collectSceneSystems()
end

-- Saving and loading -------------------------------------------------------------------------------

--- Whether the game can be saved now: a game is running, past its history's timelapse, in a
--- scenario a save can rebuild (one whose setup spawns its own things can't).
---@return boolean ok
---@return string|nil why
function LimitTheoryRedux:canSave()
    if not self.playerShip or not self.scenario then return false, "no game is running" end
    if self.historyTimelapse then return false, "the history is still playing" end
    if self.scenario.setup then return false, "the " .. (self.scenario.name or self.scenario.id) .. " scenario can't be saved" end
    return true
end

--- Whether a save or a load is under way (`saveJob`, `loadJob`): only one at a time.
---@return string|nil what "a save" or "a load", nil when neither
function LimitTheoryRedux:saveOrLoadRunning()
    if self.saveJob and not self.saveJob.done then return "a save" end
    if self.loadJob and not self.loadJob.done then return "a load" end
    return nil
end

--- Saves the game in a slot (`GameSave`) without stopping it (`SaveGame.startSave`): the world holds
--- still for the moment it is captured, spread over frames that are still drawn, then the file is
--- written in the background. The HUD shows it (`saveJob`) until it is written. With `now`, the save
--- is made on this frame instead (tests that compare the world at one moment).
---@param slot string
---@param options { name: string|nil, quiet: boolean|nil, now: boolean|nil }|nil
---@return boolean ok
---@return string|nil error
function LimitTheoryRedux:saveGame(slot, options)
    options = options or {}
    local ok, why = self:canSave()
    local running = self:saveOrLoadRunning()
    if ok and running then ok, why = false, running .. " is under way" end
    if not ok then
        if not options.quiet then UIViewInGame:notice("Can't save: " .. why) end
        return false, why
    end
    local system = self.galaxy and self.galaxySystem and self.galaxy.systems[self.galaxySystem]
    local info = {
        name = options.name or slot, scenario = self.scenario.id, system = system and system.name or nil,
        playTime = self.playTime, credits = PlayerManager:credits(),
    }
    local opts = { seed = GameSave.seedText(self.seed), info = info }
    if options.now then
        local saved, result = pcall(SaveGame.save, GameSave.path(slot), opts)
        if not saved then
            Log.Warn("Save: %s failed: %s", slot, tostring(result))
            UIViewInGame:notice("Saving failed")
            return false, tostring(result)
        end
        Log.Info("Save: %s, %.2f MB in %.0f ms (collect %.0f, encode %.0f, compress %.0f, write %.0f)", slot,
            result.fileBytes / 1e6, result.collectMs + result.encodeMs + result.compressMs + result.writeMs,
            result.collectMs, result.encodeMs, result.compressMs, result.writeMs)
        if not options.quiet then UIViewInGame:notice("Game saved") end
        return true
    end
    self.saveJob = SaveGame.startSave(GameSave.path(slot), opts)
    self.saveJob.slot, self.saveJob.quiet = slot, options.quiet
    SaveGame.saving = self.saveJob
    return true
end

--- Loads a save without stopping the frames: a task (`FrameScheduler`) reads and checks it in the
--- background, and only then ends the running game, shows the loading screen (`loadJob`) and builds
--- the save's world over the next frames. A save this game can't load is refused before anything
--- is touched; the reason goes to `loadError` (and the HUD). Returns at once.
---@param path string
---@return boolean ok False when a save or a load is under way already
---@return string|nil error
function LimitTheoryRedux:loadGame(path)
    local running = self:saveOrLoadRunning()
    if running then return false, running .. " is under way" end
    self.loadError = nil
    local job = { kind = "load", name = path:match("([^/]+)%.ltrsave$") or path, label = "Reading the save",
        fraction = 0, holding = false, done = false }
    self.loadJob = job
    SaveGame.loading = job
    FrameScheduler:spawn("load", function()
        local ok, err = xpcall(function() self:runLoad(job, path) end, debug.traceback)
        if job.holding then
            job.holding = false
            GameState:ReleaseSim("load")
            GameState:ReleaseScene("load")
            FrameScheduler.budgetMs = job.budget
        end
        job.done, job.ok = true, ok and not job.error
        if not ok then
            job.error = tostring(err)
            Log.Warn("Load: %s failed: %s", path, job.error)
            -- Failed after the running game was ended: back to the menu, not a half-built world.
            if job.started then
                pcall(function() self:endGame() end)
                self:initMainMenu()
            end
        end
        if job.error then
            self.loadError = job.error:match("^[^\n]*")
            SaveGame.loadError = self.loadError
            UIViewInGame:notice("Loading failed: " .. self.loadError)
        end
    end)
    return true
end

--- The steps of a load, run as `loadGame`'s task.
---@param job SaveJob
---@param path string
function LimitTheoryRedux:runLoad(job, path)
    local save, err = SaveGame.readAsync(path, function(f) job.fraction = 0.05 * f end)
    if not save then
        job.error = tostring(err)
        return
    end
    -- Whether this game can load it at all, before the running game is torn down for it: a save from
    -- a newer game that needs what this one doesn't have is refused, and nothing is changed.
    local problems = SaveGame.check(save)
    if problems then
        for _, p in ipairs(problems) do Log.Warn("Load: %s: %s", path, p) end
        job.error = "a newer game made it (" .. problems[1] .. (#problems > 1 and format(", and %d more", #problems - 1) or "") .. ")"
        return
    end
    local game, why = SaveGame.sectionData(save, "game")
    if not game then
        job.error = "it has no readable game section (" .. tostring(why) .. ")"
        return
    end
    local scenario = Scenarios.find(game.scenario)
    if not scenario then
        Log.Warn("Load: no scenario '%s' in this game, loading into the default one", tostring(game.scenario))
        scenario = Scenarios.default
    end
    job.name = save.info.name or job.name
    job.info = save.info
    job.backdrop = UIPageLoadingGame.backdropOf(save)

    -- From here the running game ends: the loading screen shows and the world holds still while
    -- the save's is built, a frame's budget at a time; the scene's own systems wait for it too.
    job.started, job.holding, job.budget = true, true, FrameScheduler.budgetMs
    GameState:HoldSim("load")
    GameState:HoldScene("load")
    FrameScheduler.budgetMs = math.max(job.budget, SaveGame.FRAME_BUDGET_MS)
    UIRouter:setCurrentPage("Loading_Game")
    job.label, job.fraction = "Ending the current game", 0.06
    FrameScheduler:nextFrame()
    if self.playerShip then self:endGame() end
    -- New Game's settings as the save's game had them (what its world was generated with).
    for k, v in pairs(game.gen or {}) do
        if GameState.gen[k] ~= nil then GameState.gen[k] = v end
    end
    job.label, job.fraction = "Generating the star system", 0.1
    FrameScheduler:nextFrame()
    Log.Info("Load: %s (%s, seed %s)", path, scenario.id, game.seed)
    -- Generating the star system's bodies (their surfaces) takes most of a load.
    SolarSystemVisualizer.onProgress = function(done, total)
        job.fraction = 0.1 + 0.6 * done / math.max(1, total)
        job.label = format("Generating the star system (%d of %d bodies)", math.floor(done), total)
    end
    local ok, err = pcall(self.startGame, self, GameSave.parseSeed(game.seed), scenario, { load = save,
        onProgress = function(fraction, label) job.fraction, job.label = 0.7 + 0.3 * fraction, label end })
    SolarSystemVisualizer.onProgress = nil
    if not ok then error(err, 0) end
end

--- New Game from the menu, without stopping the frames: a task (`FrameScheduler`) builds the new
--- game's world a frame's budget at a time (each body's surface a slice at a time) behind the loading
--- screen (`loadJob`), the new galaxy turning behind it once it is generated. The history's timelapse,
--- when New Game's settings ask for one, plays after it. Returns at once; false when a save or a load
--- is under way.
---@param seed integer|nil
---@param scenario table|nil
---@return boolean ok
function LimitTheoryRedux:newGame(seed, scenario)
    if self:saveOrLoadRunning() then return false end
    scenario = scenario or Scenarios.default
    local job = { kind = "new", title = "NEW GAME", name = scenario.galaxy and "A new galaxy" or scenario.name or "",
        label = "Generating the galaxy",
        fraction = 0, done = false, started = true, holding = true, budget = FrameScheduler.budgetMs }
    self.loadJob = job
    SaveGame.loading = job
    GameState:HoldSim("load")
    GameState:HoldScene("load")
    FrameScheduler.budgetMs = math.max(job.budget, SaveGame.FRAME_BUDGET_MS)
    UIRouter:setCurrentPage("Loading_Game")
    FrameScheduler:spawn("new game", function()
        -- The galaxy is generated before the star system's bodies: it turns behind the rest.
        SolarSystemVisualizer.onProgress = function(done, total)
            if not job.backdrop and self.galaxy then
                job.backdrop = UIPageLoadingGame.backdropOfGalaxy(self.galaxy, self.galaxySystem, nil, "YOU START IN")
                job.subtitle = format("%d systems   ·   %d clusters   ·   seed %s", #self.galaxy.systems,
                    #(self.galaxy.clusters or {}), GameSave.seedText(self.seed))
            end
            job.fraction = 0.05 + 0.85 * done / math.max(1, total)
            job.label = done < total and format("Generating the star system (%d of %d bodies)", math.floor(done), total)
                or "Placing the stations and ships"
        end
        local ok, err = xpcall(function()
            FrameScheduler:nextFrame()
            self:startGame(seed, scenario, { timelapse = true })
        end, debug.traceback)
        SolarSystemVisualizer.onProgress = nil
        job.holding = false
        GameState:ReleaseSim("load")
        GameState:ReleaseScene("load")
        FrameScheduler.budgetMs = job.budget
        job.done, job.ok = true, ok
        if not ok then
            Log.Warn("New game failed: %s", tostring(err))
            pcall(function() self:endGame() end)
            self:initMainMenu()
        end
    end)
    return true
end

--- A load started from a menu (`loadGame`): false and why when one can't start now. Whether the
--- save itself loads is known once its task has read it (`loadError`).
---@param path string
---@return boolean ok
---@return string|nil error
function LimitTheoryRedux:requestLoad(path)
    local head, err = require("SaveFile").readHead(path)
    if not head then return false, err end
    return self:loadGame(path)
end

--- The save's entities and sections, in the scene `buildScene` built for it: the player's ship,
--- the stations and ships, the people, the economy, the history.
---@param save LoadedSave
---@param onProgress fun(fraction: number, label: string)|nil
function LimitTheoryRedux:restoreSave(save, onProgress)
    local clock = TimeStamp.Now()
    self.lastLoad = SaveGame.restore(save, onProgress)
    self.playerShip = PlayerManager:getShip()
    for _, entry in ipairs(SpawnerSystem:getStations()) do table.insert(self.stations, entry.entity) end
    Log.Info("Load: restored in %.0f ms (read %.0f ms, decode %.0f ms)", clock:getElapsed() * 1000, save.readMs, save.decodeMs)
    if not self.playerShip then Log.Warn("Load: the save has no player's ship") end
end

--- What a save or load that ended left to do: its notice, and an exit that waited for a save.
--- Runs every frame, the simulation held or not.
function LimitTheoryRedux:updateSaveJobs()
    local job = self.saveJob
    if job and job.done then
        self.saveJob = nil
        SaveGame.saving = nil
        if job.ok then
            local r = job.result
            Log.Info("Save: %s, %.2f MB (captured in %.0f ms over frames; compressed in %.0f ms and written in %.0f ms in the background)",
                job.slot, r.fileBytes / 1e6, r.captureMs, r.compressMs, r.writeMs)
            if not job.quiet then UIViewInGame:notice("Game saved") end
        else
            Log.Warn("Save: %s failed: %s", job.slot, tostring(job.error))
            UIViewInGame:notice("Saving failed")
        end
        if self.exitWhenSaved then self:exit() end
    end
    if self.loadJob and self.loadJob.done then
        self.loadJob = nil
        SaveGame.loading = nil
    end
end

--- Play time and the autosave.
---@param dt number Sim seconds
function LimitTheoryRedux:updateSaves(dt)
    self.playTime = (self.playTime or 0) + dt
    local every = Config.game.save and Config.game.save.autosaveMinutes or 0
    if every <= 0 or self:saveOrLoadRunning() or not self:canSave() then return end
    self.autosaveAt = self.autosaveAt or self.playTime + every * 60
    if self.playTime >= self.autosaveAt then
        self.autosaveAt = self.playTime + every * 60
        self:saveGame(GameSave.nextAutosave(), { name = "Autosave", quiet = true })
    end
end

function LimitTheoryRedux:quickSave()
    self:saveGame("quicksave", { name = "Quicksave" })
end

function LimitTheoryRedux:quickLoad()
    local path = GameSave.path("quicksave")
    if lfs.attributes(path, "mode") ~= "file" then
        UIViewInGame:notice("No quicksave yet")
        return
    end
    local ok, err = self:requestLoad(path)
    if not ok then UIViewInGame:notice("Quickload failed: " .. tostring(err)) end
end

function LimitTheoryRedux:soundOn()
    GameState.audio.soundEnabled = true
    MusicPlayer:setVolume(MusicPlayer.lastVolume)
end

function LimitTheoryRedux:soundOff()
    GameState.audio.soundEnabled = false
    MusicPlayer:setVolume(0)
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
