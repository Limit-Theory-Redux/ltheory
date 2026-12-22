-- Meridian domain controller: SaveAndLifecycle
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class Meridian
    local Meridian = MeridianClass
    local Repro = require('Shared.Tools.Repro')
    local GameRules = require('Shared.GameRules')
    local SaveError = require('Shared.Save.SaveError')
    local MusicDirector = D.MusicDirector
    local UIRouter = D.UIRouter
    local UIPageGameplay = D.UIPageGameplay
    local UIViewInGame = D.UIViewInGame
    local LoadingScreen = D.LoadingScreen
    local Phase = D.Phase
    local Registry = D.Registry
    local EconomyComponents = D.EconomyComponents
    local RenderCoreSystem = D.RenderCoreSystem
    local PlayerController = D.PlayerController
    local SaveGame = D.SaveGame
    local SystemMap = D.SystemMap
    local ConstructManager = D.ConstructManager
    local Wanted = D.Wanted
    local JumpGateSystem = D.JumpGateSystem
    local GalaxyMap = D.GalaxyMap
    local NpcSystem = D.NpcSystem
    local Reputation = D.Reputation
    local CombatLog = D.CombatLog
    local WeaponCombatSystem = D.WeaponCombatSystem
    local Skybox = D.Skybox
    local Scenarios = D.Scenarios
    local rng = D.rng
    local REBUILD_DELAY_FRAMES = D.REBUILD_DELAY_FRAMES
    local SYSTEM_BANNER_TIME = D.SYSTEM_BANNER_TIME
    local SceneConfig = D.SceneConfig
    local setGameScale = D.setGameScale
    local reputationListening = false

    local PHASE_BLOCK_REASONS = {
        [Phase.Menu] = "not available from the main menu",
        [Phase.Starting] = "not available while starting a game",
        [Phase.Loading] = "not available while loading",
        [Phase.InSystem] = "not available while in flight",
        [Phase.Docked] = "not available while docked",
        [Phase.Jumping] = "not available while jumping",
        [Phase.Dead] = "not available after ship destruction",
    }

    ---@param phase string|nil
    ---@return string
    local function phaseBlockReason(phase)
        return (phase and PHASE_BLOCK_REASONS[phase]) or "not available right now"
    end

------------------------------------------------------------------------------
-- Saving and loading (Shared/Save/SaveGame.lua: what is kept and how)
------------------------------------------------------------------------------

--- Save the game into a slot.
---@param slot string
---@param quiet boolean|nil no message on success (the autosave)
---@param async boolean|nil offload compression and disk I/O to SaveWorker
---@return boolean ok
---@return string|nil problem
---@return SaveErrorCode|nil code
function Meridian:saveGame(slot, quiet, async)
    if not self.playerShip or not self.playerShip:isValid() then return false, "no game to save" end
    -- (A death is saved as it is settled: Meridian:settleDeath)
    if not self.flow:is(Phase.InSystem, Phase.Docked) and not self.playerDead then
        return false, phaseBlockReason(self.flow and self.flow.phase)
    end
    ---@type boolean
    local ok
    ---@type string|nil
    local problem
    ---@type SaveErrorCode|nil
    local code
    if async then
        ok, problem, code = SaveGame.saveAsync(self, slot)
    else
        ok, problem, code = SaveGame.save(self, slot)
    end
    if ok then
        if not quiet then
            self:notify(string.format("Saved: %s", self.pilotName or slot), { 0.6, 0.9, 1.0 })
        end
    else
        Log.Error("Save to %s failed (%s): %s", slot, tostring(code or SaveError.Code.Unknown), tostring(problem))
        self:notify(SaveError.format(code, { action = "save" }), { 1.0, 0.4, 0.3 })
    end
    return ok, problem, code
end

--- Load a slot: the game in progress (if any) ends, and the saved one is
--- made again from its seed and put back as it was.
---@param slot string
---@return boolean ok
---@return string|nil problem
---@return SaveErrorCode|nil code
function Meridian:loadGame(slot)
    SaveGame.flushAsync()
    -- Who asked (a menu button, a key, the death screen): in the log, so a
    -- load nobody meant can be traced to its caller
    Log.Info("Load of %s asked for (phase %s)%s", tostring(slot), self.flow and self.flow.phase or "?",
        (debug.traceback("", 2):gsub("\n%s*", " <- "):sub(1, 400)))
    if not self.flow:can(Phase.Loading) then
        return false, phaseBlockReason(self.flow and self.flow.phase)
    end
    local meta, state, fromBackup, code = SaveGame.read(slot)
    -- No meta: `state` is the problem
    if not meta or type(state) ~= "table" then
        local problem = tostring(state)
        Log.Warn("Load of %s failed (%s): %s", slot, tostring(code or SaveError.Code.Unknown), problem)
        local playerMessage = SaveError.format(code, { action = "load", pilot = SaveGame.nameOf(slot) })
        SaveGame.lastProblem = playerMessage
        if self.playerShip then self:notify(playerMessage, { 1.0, 0.4, 0.3 }) end
        return false, problem, code
    end
    SaveGame.lastProblem = nil

    -- The scene in hand goes now and the saved one is built a few frames
    -- later, as a jump does: the GPU frees the old scene's
    -- textures only once the frames that drew them are done, and building at
    -- once would need room for both
    if self._simTunnel then self:endGame() end
    self:cleanupMenuBackground()
    if GameState.paused then GameState:Unpause() end
    self.flow:to(Phase.Loading, SaveGame.nameOf(slot))
    LoadingScreen.show({
        kind = "load",
        kicker = "Relaunch",
        title = tostring(meta.name or SaveGame.nameOf(slot)),
        facts = SaveGame.launchFacts(meta),
        minTime = 1.2,
        steps = { "Locating your beacon", "Rebuilding the star system", "Restocking the stations",
            "Bringing your ship online" },
    })
    self.pendingLoad = {
        state = state,
        seed = SaveGame.unpackSeed(state.game.seed),
        scenario = Scenarios.find(state.game and state.game.scenario, state.game and state.game.settings)
            or Scenarios.default,
        slot = slot,
        fromBackup = fromBackup,
        frames = REBUILD_DELAY_FRAMES,
    }
    return true
end

--- Run a build (a new game, a load, a jump) a stage a frame behind the
--- loading screen: `fn` runs as a coroutine, handing the frame back at each
--- LoadingScreen.stage, so the screen keeps moving and its bar follows the
--- work. Meanwhile the simulation and the scene's drawing wait
--- (`buildTask`); onInput runs the next stage each frame.
---@param fn async fun()
function Meridian:runBuild(fn)
    self.buildTask = coroutine.create(fn)
    self:stepBuild()
end

--- Run a build to the end now, in this frame, with no loading screen: its
--- stages hand the frame back only inside `runBuild`'s task, so here they
--- run straight through. An error is raised with the build's traceback.
---@param fn async fun()
function Meridian:buildNow(fn)
    local task = coroutine.create(fn)
    repeat
        local ok, problem = coroutine.resume(task)
        if not ok then error(debug.traceback(task, tostring(problem)), 0) end
    until coroutine.status(task) == "dead"
    Repro.fact("building", "")
end

--- The build's next stage. An error in it is raised here, with the
--- build's own traceback.
function Meridian:stepBuild()
    local task = self.buildTask
    if not task then return end
    LoadingScreen.resetSlice()
    LoadingScreen.inTask = true
    -- Cube maps (the nebula, planets, moons) are made a few rows a frame
    TexGen.pause = LoadingScreen.yieldFrame
    local ok, problem = coroutine.resume(task)
    TexGen.pause = nil
    LoadingScreen.inTask = false
    if coroutine.status(task) == "dead" then
        self.buildTask = nil
        if ok then Repro.fact("building", "") end
    end
    if not ok then
        self.buildTask = nil
        error(debug.traceback(task, tostring(problem)), 0)
    end
end

--- A new game from the menu: the loading screen goes up, and the game is
--- built behind it once it has been seen (`pendingStart`, onInput).
---@param seed GameSeed|nil nil: a new one
---@param scenario Scenario|nil
---@param pilotName string the new character's name
function Meridian:requestNewGame(seed, scenario, pilotName)
    Log.Info("New game asked for: scenario %s, seed %s (phase %s)", scenario and scenario.id or "default",
        tostring(seed), self.flow.phase)
    -- A new pilot takes a slot of its own (a pilot is never overwritten
    -- unasked: with all taken, one has to be deleted first)
    SaveGame.invalidate()
    local slot = SaveGame.freeSlot()
    if not slot then
        self.newGameProblem = string.format("All %d pilots are taken: delete one under Load Game first.",
            #SaveGame.SLOTS)
        return
    end
    pilotName = (pilotName or ""):match("^%s*(.-)%s*$")
    if pilotName == "" then
        self.newGameProblem = "Give your pilot a name."
        return
    end
    self.newGameProblem = nil
    if not self.flow:to(Phase.Starting, "new game") then
        Log.Warn("New game refused: the game is %s", self.flow.phase)
        return
    end
    LoadingScreen.show({
        kind = "new",
        kicker = "First launch",
        title = pilotName,
        facts = { scenario and scenario.name or "Sandbox" },
        minTime = 1.4,
        steps = { "Charting the galaxy", "Igniting the star", "Forming the planets", "Seeding the stations",
            "Fueling your ship" },
    })
    self.pendingStart = { seed = seed, scenario = scenario, slot = slot, name = pilotName,
        frames = REBUILD_DELAY_FRAMES }
end

--- The second half of a load: build the saved game.
function Meridian:finishLoadGame()
    local pending = assert(self.pendingLoad, "no load is waiting")
    self.pendingLoad = nil
    -- The pilot goes on saving into its own slot
    self.saveSlot = pending.slot
    ---@async
    local function build()
        self.loading, self.startingUp = true, true
        self:startGame(pending.seed, pending.scenario, pending.state)
        self.loading, self.startingUp = false, false
        -- A save in another system goes on to it (a jump, its own build)
        if not self.jump then LoadingScreen.finish() end
        self:welcome(true)
        if pending.fromBackup then
            self:notify("The last save was damaged: the one before it was loaded.", { 1.0, 0.7, 0.3 })
        end
    end
    self:runBuild(build)
end

--- The log's first line, and the ship's greeting, on a new game and on a load.
---@param returning boolean a saved game loaded
function Meridian:welcome(returning)
    self:logMessage(string.format("Welcome to Meridian, %s.", self.pilotName or "pilot"), { 0.6, 0.9, 1.0 })
    D.ShipVoice.play(returning and "welcome_back" or "welcome_aboard")
end

--- Save the character into its slot, quietly: the only saving there is
--- (docking, a jump, a death, leaving the game). Not while a save is being
--- loaded (that docking is the load's own).
function Meridian:autosave()
    if self.loading or not self.saveSlot then return end
    self:saveGame(self.saveSlot, true, true)
end

--- The GPU device lost (a driver reset, a hang, out of memory): nothing
--- reaches the screen again until a restart. Once, as it happens: say why,
--- save the character, and ask for a restart.
function Meridian:checkGpuLost()
    if self.gpuLostHandled or not Core.FFI.Engine.GpuLost() then return end
    self.gpuLostHandled = true
    ---@type string
    local why = Core.FFI.Engine.GpuProblem()
    Log.Error("The graphics device was lost (%s). Saving the character; restart the game.", why)
    SaveGame.flushAsync()
    if self.playerShip and not self.playerDead and not self.loading and self.saveSlot then
        self:saveGame(self.saveSlot, true, false)
    end
    self:notify("Graphics device lost: the game was saved. Please restart.", { 1.0, 0.45, 0.35 })
end

--- Start a game: the scenario's star system (ruleset-driven generation, then
--- materialization of planets/rings/belts), the player's ship, the stations
--- and the scenario's own things; then the systems that run it.
---@param seed GameSeed|nil the game's seed (nil: a new one)
---@param scenario Scenario|nil nil = the default scenario
---@param load SaveGameState|nil a saved game's state (SaveGame): the game is the
---  saved one, made again from its seed and put back as it was
---@async
function Meridian:startGame(seed, scenario, load)
    -- A death is over with the old game (its controller and ship go with it)
    if self.playerDead then
        self.hudHidden = self.playerDead.hudWasHidden or false
        self.playerDead = nil
    end
    setGameScale()
    GameState:SetState(Enums.GameStates.InGame)

    -- In-game soundtrack: queue every non-menu track and play one.
    MusicDirector:start(self)

    -- Drop the menu background (its universe/world/camera) before building
    -- the gameplay scene.
    self:cleanupMenuBackground()

    self.cfg = SceneConfig
    self.scenario = scenario or Scenarios.default
    Log.Info("Starting %s: scenario %s, seed %s", load and "a saved game" or "a new game",
        self.scenario.id or "?", tostring(seed))
    -- The scenario the game began as: a jump replaces self.scenario with a
    -- plain description, and a save has to name the scenario it came from
    self.startScenarioId = self.scenario.id
    self.startSettings = self.scenario.settings
    GameRules:set(self.scenario.rules)
    -- Bodies stay at their generated positions unless the scenario has
    -- orbits (see onStateSim)
    self.staticStarSystem = not self.scenario.orbits
    -- Random universe each game: a nil seed means "surprise me", never a
    -- fixed default (the same universe on every New Game would be stale).
    local gameSeed = seed or rng:get64()
    self.seed = gameSeed
    self.rng = RNG.Create(gameSeed)
    -- What a crash report needs to start this game again (its repro line)
    Repro.fact("seed", Repro.seedText(gameSeed))
    Repro.fact("scenario", self.scenario.id or "")
    Repro.fact("game", load and "loaded from a save" or "new")
    Repro.fact("system", "")
    -- The Draw HUD setting; V still toggles the HUD during the game.
    self.hudHidden = not GameState.ui.drawHud
    self.world = Physics.Create()
    self.constructManager = ConstructManager(Registry, self.world)
    -- Every armed ship's weapons (WeaponBattery) run through this
    self.weaponCombat = WeaponCombatSystem(self.world)
    -- The star system's NPC ships (combat scenarios only)
    self.npcs = NpcSystem(self)
    -- A new scene: no fight carries over into it
    require("Modules.Constructs.Systems.FlightRecorder"):reset()
    if not reputationListening then
        reputationListening = true
        Reputation:onChange(function(faction, old, new) self:onReputationChanged(faction, old, new) end)
        require("Modules.NPC.FactionRanks"):onRankUp(function(faction, rank) self:onFactionRankUp(faction, rank) end)
        Wanted:onChange(function(systemId, old, new) self:onWantedChanged(systemId, old, new) end)
        CombatLog:onHit(function(event) self:onCombatHit(event); self:battleText(event) end)
        CombatLog:onKill(function(event) self:onCombatKill(event) end)
    end
    RenderCoreSystem:setDebugPhysics(self.world)

    LoadingScreen.stage("Charting the galaxy", 0.10)
    self:createSkybox()
    self:resetGalaxy()
    -- A saved game: what the player owns and has done goes back before
    -- anything is built, so the ship is built in the saved hull
    if load then
        LoadingScreen.stage("Restoring your holdings", 0.18)
        SaveGame.restoreManagers(self, load)
    end
    self:buildScene()
    LoadingScreen.stage("Taking the helm", 0.92)

    -- Player controller owns camera modes, input routing, and ship reference
    local orbit = Config.game.orbitCamera --[[@as table<string, number>]]
    local free = Config.game.freeCamera --[[@as table<string, number>]]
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
            moveSpeed        = free.moveSpeed,
            fastMultiplier   = free.fastMultiplier,
            mouseSensitivity = free.mouseSensitivity,
        },
    })
    self.player:setUiCursorHoldCheck(function()
        return self:uiCoordinator():holdsCursor()
    end)
    UIViewInGame:setPlayer(self.player)

    -- System & galaxy maps (2D schematic system map + galaxy map)
    self.mapState = SystemMap:create()
    self.galaxyMapState = GalaxyMap:create()
    self:uiCoordinator():reset()
    self.player:applyCursorForMode()

    self:setupScenario()
    self:collectSceneSystems()

    self._simTunnel = EventBus:subscribe(Event.Sim, self, self.onStateSim)
    self._postSimTunnel = EventBus:subscribe(Event.PostSim, self, self.onStatePostSim)

    -- Swap the menu for the Gameplay page. Its In_Game view draws on top of
    -- the HUD and labels that the state's onRender draws.
    UIRouter:setCurrentPage("Gameplay")
    UIPageGameplay:setView("In_Game")

    -- The game is up (a load may now dock, or jump to its saved system)
    self.flow:to(Phase.InSystem, "game built")
    if load then self:finishLoad(load) end
end

--- The rest of loading, once the game's own start has run: into the saved
--- system the way a jump goes (if the save was elsewhere), and the ship where
--- it was.
---@param state SaveGameState
function Meridian:finishLoad(state)
    local saved = state.game and state.game.system or 1
    if self.galaxy and saved ~= self.currentSystemId and self.galaxy.systems[saved] then
        -- The rebuild a jump does (finishJump), arriving where the save was
        -- rather than at a gate
        self.flow:to(Phase.Jumping, "to the saved system")
        self.jump = { from = nil, to = saved, name = self.galaxy.systems[saved].name,
                      frames = REBUILD_DELAY_FRAMES, arrival = state.player or {} }
        self:destroyScene(true)
        if self.skybox then
            Registry:destroyEntity(self.skybox, Enums.Registry.EntityDestroyMode.DestroyChildren)
            self.skybox = nil
        end
        UIViewInGame:setPlayer(nil)
        return
    end
    self:placeShipFromSave(state.player or {})
    self:dockFromSave(state.player or {})
end

--- The ship where the save had it (a new one of the saved kind, at rest).
---@param player SavedPlayer { position, forward }
function Meridian:placeShipFromSave(player)
    local p, f = player.position, player.forward
    if not p then return end
    self:respawnPlayerShip(Position(p.x, p.y, p.z), f and Vec3f(f.x, f.y, f.z) or nil)
end

--- Docked again at the station the save was docked at.
---@param player SavedPlayer { docked = station key }
function Meridian:dockFromSave(player)
    if not player.docked then return end
    local places = self.npcs and self.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.key == player.docked then
            self:dockPlayer(dock, true)
            return
        end
    end
    Log.Warn("Load: the station the save was docked at (%s) is not here", tostring(player.docked))
end

--- A saved game's stock for a station of the saved system, as it is built.
---@param station Entity
---@param key string
function Meridian:applySavedStationStock(station, key)
    local saved = self.savedStationStock and self.savedStationStock[key]
    if not saved then return end
    self.savedStationStock[key] = nil
    local stock = station:get(EconomyComponents.Stock)
    if not stock then return end
    stock.units = {}
    for itemId, n in pairs(saved.units or {}) do stock.units[itemId] = n end
end

--- The skybox for a seed (default `self.seed`): nebula, stars, light direction.
---@param seed GameSeed|nil
function Meridian:createSkybox(seed)
    self.skybox = Skybox.Create((assert(seed or self.seed, "a skybox needs a seed")))
end

--- The star system, the player's ship and the stations, from the scenario.
---@async
function Meridian:buildScene()
    self.sceneEntities = {}
    self.sceneConstructs = {}
    LoadingScreen.stage("Forming the star system", 0.25)
    self:generateUniverse(assert(self.scenario.ruleset or Scenarios.default.ruleset, "the default scenario has a ruleset"),
        self.seed)
    LoadingScreen.stage("Fueling your ship", 0.55)
    self:spawnPlayerShip()
    LoadingScreen.stage("Building stations", 0.65)
    if self.scenario.gates ~= false and self.scenario.stations ~= false then
        -- The realms and clans the stations belong to
        self:ensureGalaxy()
    end
    if self.scenario.stations ~= false then
        self:spawnStations()
    else
        self.stations = {}
    end
    LoadingScreen.stage("Opening the gates", 0.75)
    self.jumpGates = {}
    if self.scenario.gates ~= false and self.scenario.stations ~= false then
        self:spawnJumpGates()
    end
    self.gateWatch = JumpGateSystem:watch(self.jumpGates)
    LoadingScreen.stage("Ships under way", 0.82)
    self:populateSystem()
    -- The system's banner at the start of a game too
    self.systemBanner = self.galaxy and SYSTEM_BANNER_TIME or nil
end

--- Whether this is the travel game (the star-system scenarios): stations,
--- gates, NPCs, combat and the player's gunship. The showcases and tests
--- leave it out.
---@return boolean
end
