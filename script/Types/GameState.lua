-- For dynamic states
GameState = {
    state           = Enums.GameStates.Splashscreen, -- previously gamemode
    paused          = false,
    timeScale       = 1.0,                           -- the sim's speed while not paused (photo mode's slow motion)
    panelActive     = false,                         -- indicates whether MasterControl panel is enabled or not
    skipTitleScreen = false,
}

GameState.input = {
    invertPitch      = false,
    mouseSensitivity = 0.5, -- 0-1, 0.5 = the cameras' and flight's own sensitivity (see UserSettings)
    -- The Throttle setting: hold a set speed (Modules/Constructs/Managers/SetSpeed.lua), else thrust
    -- while the key is held.
    holdSpeed        = Config.game.playerFlight.holdSpeed,
    -- How the ship answers its steering (Input/SteeringResponse.lua)
    steeringSensitivity = Config.game.playerFlight.steeringSensitivity, -- 0-1, 0.5 = 1x
    steeringCurve       = Config.game.playerFlight.steeringCurve,       -- 0 linear .. 1 cube
    rollSensitivity     = Config.game.playerFlight.rollSensitivity,     -- 0-1, 0.5 = 1x
    -- The Aim Assist settings (Modules/Player/Managers/PlayerAim.lua)
    aimAssist           = Config.game.playerAim.assist,  -- 0 off .. 1 full
    aimAssistCone       = Config.game.playerAim.coneDeg, -- degrees
}

GameState.debug = {
    metricsEnabled     = Config.debug.metricsEnabled,
    instantJobs        = Config.debug.instantJobs,
    jobSpeed           = Config.debug.jobSpeed,
    timeAccelFactor    = Config.debug.timeAccelFactor,
    printConfig        = Config.debug.printConfig,
    showMapActionLines = Config.debug.showMapActionLines,

    physics            = {
        drawWireframes         = Config.debug.physics.drawWireframes,
        drawBoundingBoxesLocal = Config.debug.physics.drawBoundingBoxesLocal,
        drawBoundingBoxesworld = Config.debug.physics.drawBoundingBoxesworld,
    }
}

GameState.render = {
    fullscreen          = Config.render.general.fullscreen,
    fullscreenExclusive = Config.render.general.fullscreenExclusive,
    gameWindow          = nil,
    gameView            = nil,
    uiCanvas            = nil,
    resX                = Config.render.window.defaultResX,
    resY                = Config.render.window.defaultResY,
    presentMode         = Config.render.general.presentMode,
    superSampleRate     = Config.render.general.superSampleRate,
    vsync               = Config.render.general.vsync,
    brightness          = Config.render.general.brightness,
    screenDark          = Config.render.general.screenDark,
    screenBright        = Config.render.general.screenBright,
    spaceHaze           = Config.render.spaceLight.haze,
    hazeGlow            = Config.render.spaceLight.hazeGlow.gain,
    nebulaContrast      = Config.render.spaceLight.sky.contrast,
    look                = Config.render.looks.default, -- Settings > Graphics > Look (Enums.Looks)
    bloom               = Config.render.postFx.bloom.enable,
    smoothing           = Config.render.postFx.fxaa.enable,
    filmGrain           = Config.render.postFx.film.enable,
    -- How far the exposure follows the view, times the config's `strength`: 0 not at all, 1 as set there
    autoExposure        = 1,
    localExposure       = Config.render.postFx.autoExposure.localExposure.enable,
    textureQuality      = Config.render.general.textureQuality,
    effectQuality       = Config.render.general.effectQuality,
    volumeQuality       = Config.render.general.volumeQuality,
    asteroidDetail      = Config.render.general.asteroidDetail,
    nebulaBrightness    = Config.render.general.nebulaBrightness,
    sky                 = Config.render.general.sky,
    fov                 = Config.render.camera.fov,
    panini              = Config.render.camera.panini,
    zNear               = Config.render.camera.zNear,
    zFar                = Config.render.camera.zFar,
    thrusterLights      = Config.render.general.thrusterLights,
    -- Speed effects (Settings > Graphics; SpeedFeelSystem)
    speedFov            = Config.render.speedFeel.settings.fov,
    speedShake          = Config.render.speedFeel.settings.shake,
    speedBlur           = Config.render.speedFeel.settings.radialBlur,
    speedAberration     = Config.render.speedFeel.settings.aberration,
    speedVignette       = Config.render.speedFeel.settings.vignette,
    speedTravelDrive    = Config.render.speedFeel.settings.travelDrive,
    speedDust           = Config.render.speedFeel.settings.dust,
    speedIntensity      = Config.render.speedFeel.settings.intensity,
    pulseLights         = Config.render.general.pulseLights,
    photoSpace          = Config.render.photo.space.start, -- GB photo mode's pictures may take (PhotoFolder)
    renderDistances     = {
        Ship = 10000,
        Station = 100000
    }
}

GameState.audio = {
    manager       = nil,
    soundEnabled  = Config.audio.general.soundEnabled,
    masterVolume  = Config.audio.general.masterVolume,
    effectsVolume = Config.audio.general.effectsVolume,
    interfaceVolume = Config.audio.general.interfaceVolume,
    musicVolume   = Config.audio.general.musicVolume,
    menuTheme     = Config.audio.general.mainMenu
}

GameState.ui = {
    screenSetupDue                   = false, -- set at a first start, until the screen setup was seen
    controlBarHeight                 = Config.ui.general.controlBarHeight,
    hudStyle                         = Config.ui.general.hudStyle,
    cursorStyle                      = Config.ui.general.cursorStyle,
    cursorX                          = Config.ui.general.cursorX,
    cursorY                          = Config.ui.general.cursorY,
    sensorsDisplayed                 = Config.ui.general.sensorsDisplayed,

    hudScale                         = Config.ui.general.hudScale,

    drawHud                          = Config.ui.general.drawHud,
    showIndicatorNames               = Config.ui.general.showIndicatorNames,
    hudPopupTime                     = Config.ui.general.hudPopupTime,
    hudPreset                        = Config.ui.general.hudPreset,
    hudMissions                      = Config.ui.general.hudMissions,
    hudRadio                         = Config.ui.general.hudRadio,
    tutorials                        = Config.ui.general.tutorials,
    stationView                      = Config.ui.general.stationView,
    devTools                         = Config.ui.general.devTools,
    perfPanel                        = Config.ui.general.perfPanel,
    lowFpsSlowdown                   = Config.ui.general.lowFpsSlowdown,
    intro                            = Config.ui.general.intro,

    -- Trackers
    showTrackers                     = Config.ui.general.showTrackers,
    maxTrackingRange                 = Config.ui.general.maxTrackingRange,
    trackerBracketingRenderDistances = {
        Planet   = Config.ui.general.trackerBracketingRenderDistances.Planet,
        Asteroid = Config.ui.general.trackerBracketingRenderDistances.Asteroid,
        Jumpgate = Config.ui.general.trackerBracketingRenderDistances.Jumpgate,
        Station  = Config.ui.general.trackerBracketingRenderDistances.Station,
        Ship     = Config.ui.general.trackerBracketingRenderDistances.Ship,
        Colony   = Config.ui.general.trackerBracketingRenderDistances.Colony,
    },
    trackerObjectOcclusion           = Config.ui.general.trackerObjectOcclusion,

    tacMapRange                      = Enums.HudTacMapRanges.Normal,

    mapSystemPanSpeed                = 0.5,
    mapSystemZoomSpeed               = 0.1,

    backgroundClockEnabled           = false
}

GameState.player = {
    humanPlayer          = nil,
    humanPlayerName      = "[Human Player Name]",
    newName              = nil, -- the name New Game was given for the player; nil: the start's people name them
    humanPlayerShipName  = "[Human Player Ship Name]",

    playerFactionName    = "[Human Player Faction]",

    currentControl       = Config.ui.general.defaultControl,

    currentShip          = nil,
    shipHull             = Enums.ShipHulls.Solo,
    weaponGroup          = 1,

    currentCamera        = Enums.CameraMode.FirstPerson,
    lastCamera           = nil,
    startupCamera        = Enums.CameraMode.FirstPerson,

    currentMapSystemPos  = Vec3f(0, 0, 0),
    currentMapSystemZoom = 0.001,
    currentMapSystemPan  = 40.0,

    autonavActive        = false,
}

GameState.world = {
    -- TODO: World related states here later (system state, ai, economy etc)
    currentUniverse = nil,
    currentSystem = nil,
}

GameState.gen = {
    debug                 = Config.gen.debug,
    nFields               = Config.gen.nFields,
    nFieldsMax            = Config.gen.nFieldsMax,
    nAsteroids            = Config.gen.nAsteroids,
    nPlanets              = Config.gen.nPlanets,
    nPlanetsMax           = Config.gen.nPlanetsMax,
    nStations             = Config.gen.nStations,
    nAIPlayers            = Config.gen.nAIPlayers,
    randomizeAIPlayers    = Config.gen.randomizeAIPlayers,
    nEconNPCs             = Config.gen.nEconNPCs,
    randomizeEconNPCs     = Config.gen.randomizeEconNPCs,
    nEscortNPCs           = Config.gen.nEscortNPCs,
    randomizeEscortNPCs   = Config.gen.randomizeEscortNPCs,
    nPirateNPCs           = Config.gen.nPirateNPCs,
    randomizePirateNPCs   = Config.gen.randomizePirateNPCs,
    uniqueShips           = Config.gen.uniqueShips,
    nebulaBrightnessScale = Config.gen.nebulaBrightnessScale,
    economyDensity        = Config.gen.economyDensity,
    startKnowledge        = Config.gen.startKnowledge,
    historyYears          = Config.gen.historyYears,
    historySystems        = Config.gen.historySystems,
    historySettleDifficulty = Config.gen.historySettleDifficulty,
    historySpread         = Config.gen.historySpread,
    spaceVersion          = Config.gen.spaceVersion,
    historyTimelapse      = Config.gen.historyTimelapse,
    historyTimelapseEvery = Config.gen.historyTimelapseEvery,
    historyTimelapseSeconds = Config.gen.historyTimelapseSeconds,
    galaxy                = DeepClone(Config.gen.galaxy)
}

function GameState:SetState(state)
    self.state = state

    if self.state == Enums.GameStates.MainMenu or self.state == Enums.GameStates.Splashscreen then
        self.player.currentControl = Enums.ControlModes.Background -- enable game startup mode
    else
        self.player.currentControl = Enums.ControlModes.Ship       -- enable flight mode
    end
end

function GameState:GetCurrentState()
    return self.state
end

function GameState:Pause()
    self.paused = true
end

-- Holds on the simulation (`HoldSim`): while any is held, the frame's simulation stages (PreSim,
-- Sim, PostSim) are not delivered at all, not even with no time passing, while input and rendering
-- go on. For work spread over frames that needs the world to stand still: a save capturing it, a
-- load rebuilding it.
GameState.simHolds = 0

---@param reason string For the log
function GameState:HoldSim(reason)
    self.simHolds = self.simHolds + 1
    Log.Debug("GameState: simulation held (%s), %d holds", reason, self.simHolds)
end

-- Holds on the scene (`HoldScene`), while it is torn down and built again (a load, a new game): the
-- frame's render stages reach only the application itself and what runs whatever the scene
-- (`runsWithoutScene` set on the subscriber, the music, say), so no scene system runs on a scene
-- without its camera or its player.
GameState.sceneHolds = 0

---@param reason string For the log
function GameState:HoldScene(reason)
    self.sceneHolds = self.sceneHolds + 1
    Log.Debug("GameState: scene held (%s), %d holds", reason, self.sceneHolds)
end

---@param reason string For the log
function GameState:ReleaseScene(reason)
    self.sceneHolds = math.max(0, self.sceneHolds - 1)
    Log.Debug("GameState: scene released (%s), %d holds", reason, self.sceneHolds)
end

---@param reason string For the log
function GameState:ReleaseSim(reason)
    self.simHolds = math.max(0, self.simHolds - 1)
    Log.Debug("GameState: simulation released (%s), %d holds", reason, self.simHolds)
end

function GameState:Unpause()
    self.paused = false
end
