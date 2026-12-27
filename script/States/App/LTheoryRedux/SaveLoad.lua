-- Saving and loading for the main game state: installs its methods on the LimitTheoryRedux class.
local UIRouter = require('UI.HmGui.UICore.UIRouter')
local UIViewInGame = require('UI.HmGui.Views.Gameplay.InGame')
local UIPageLoadingGame = require('UI.HmGui.Pages.LoadingGame')
local SolarSystemVisualizer = require('Modules.CelestialObjects.Managers.SolarSystemVisualizer')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerWarehouse = require('Modules.Player.Managers.PlayerWarehouse')
local Scenarios = require('Config.Scenarios')
local SaveGame = require('Core.Save.SaveGame')
local GameSave = require('States.GameSave')
local FrameScheduler = require('Shared.Tools.FrameScheduler')
local EnterScreen = require('UI.EnterScreen')
local CoreComponents = require('Modules.Core.Components')

---@param LimitTheoryRedux table
return function(LimitTheoryRedux)

    --- Whether the game can be saved now: a game is running, past its history's timelapse, in a
    --- scenario a save can rebuild (one whose setup spawns its own things can't), and the player's
    --- ship is not destroyed: a save of that would take the place of a good one.
    ---@return boolean ok
    ---@return string|nil why
    function LimitTheoryRedux:canSave()
        if not self.playerShip or not self.scenario then return false, "no game is running" end
        if self.historyTimelapse then return false, "the history is still playing" end
        if self.scenario.setup then return false, "the " .. (self.scenario.name or self.scenario.id) .. " scenario can't be saved" end
        local ship = self.playerShip
        local health = ship:isValid() and ship:get(CoreComponents.Health)
        if not ship:isValid() or (health and health:isDestroyed()) then return false, "your ship is lost" end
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
            -- What happened to the player last: shown while the save loads.
            story = require("Modules.Player.Managers.PlayerStory"):lines(3),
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
            if job.ok and self.lastLoad then
                local notes = #self.lastLoad:reportLines()
                if notes > 0 then
                    UIViewInGame:notice(format("Loaded with %d notes: part of the save was skipped or changed (see the log)", notes))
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
        -- Its systems stay laid out as they were, also those not seen yet.
        GameState.gen.spaceVersion = game.gen and game.gen.spaceVersion or 0
        require("Config.Gen.Rulesets.Galaxy.GalaxySettings").upToDate(GameState.gen.galaxy)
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
    --- when New Game's settings ask for one, is the loading screen: the history runs beside the star
    --- system's bodies and plays as it is made, and ends, played or skipped, on the screen the player
    --- enters the game from (`UI/EnterScreen`), which asks for the key once the world is built; without
    --- a timelapse the game begins as soon as it is. Returns at once; false when a save or a load is
    --- under way.
    ---@param seed integer|nil
    ---@param scenario table|nil
    ---@return boolean ok
    function LimitTheoryRedux:newGame(seed, scenario)
        if self:saveOrLoadRunning() then return false end
        scenario = scenario or Scenarios.default
        local job = { kind = "new", title = "NEW GAME", name = scenario.galaxy and "A new galaxy" or scenario.name or "",
            label = "Generating the galaxy",
            fraction = 0, done = false, started = true, holding = true, budget = FrameScheduler.budgetMs,
            unattended = self.unattended }
        self.loadJob = job
        SaveGame.loading = job
        GameState:HoldSim("load")
        GameState:HoldScene("load")
        FrameScheduler.budgetMs = math.max(job.budget, SaveGame.FRAME_BUDGET_MS)
        UIRouter:setCurrentPage("Loading_Game")
        FrameScheduler:spawn("new game", function()
            -- The galaxy is generated before the star system's bodies: it turns behind the rest.
            SolarSystemVisualizer.onProgress = function(done, total)
                job.timelapse = self.historyTimelapse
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
                self:startGame(seed, scenario, { newGame = true, timelapse = true })
                -- The world is built: the timelapse's last screen (`job.enter`) may ask for the key. The
                -- rest of the start is made behind the black it leaves, which the game comes up out of.
                local timelapse = self.historyTimelapse
                if timelapse then
                    job.timelapse, job.fraction, job.label, job.ready = timelapse, 1, "Ready", true
                    while not (job.enter and job.enter:isDone()) do FrameScheduler:nextFrame() end
                    self.historyTimelapse = nil
                    self:finishStartGame()
                    -- The place it named is the player's to look for.
                    require('Modules.Missions').NamedPlace.keep(job.enter.story.place)
                    GameState:Unpause()
                    EnterScreen.arrive()
                end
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
        -- One taken from the fleet loaded as the fleet's: the player takes it again.
        require("Modules.Player.Managers.PlayerShipSwap"):resume(self)
        for _, entry in ipairs(SpawnerSystem:getStations()) do table.insert(self.stations, entry.entity) end
        -- The warehouses here whose station the save didn't bring back.
        PlayerWarehouse:enter(self.galaxySystem)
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
        if every <= 0 or self.autosaveOff or self:saveOrLoadRunning() or not self:canSave() then return end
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

end
