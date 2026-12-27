-- The player's death and who they go on as, in the running game: installs its methods on the LimitTheoryRedux class.
-- What happens is `Succession`'s; here are the screen, the keys and the way into the next ship, which may be in
-- another star system.
--
-- Design: doc/script/player.md ("When your ship is lost")
local UIRouter = require('UI.HmGui.UICore.UIRouter')
local UIPageGameplay = require('UI.HmGui.Pages.Gameplay')
local UIPageLoadingGame = require('UI.HmGui.Pages.LoadingGame')
local CursorManager = require('Input.CursorManager')
local GeneralActions = require('Input.ActionBindings.GeneralActions')
local SaveGame = require('Core.Save.SaveGame')
local FrameScheduler = require('Shared.Tools.FrameScheduler')
local SimRandom = require('Shared.Helpers.SimRandom')
local EnterScreen = require('UI.EnterScreen')
local DrawEx = require('UI.DrawEx')
local SolarSystemVisualizer = require('Modules.CelestialObjects.Managers.SolarSystemVisualizer')
local PhotoModeSystem = require('Modules.Cameras.Systems.PhotoModeSystem')
local CinematicDirector = require('Modules.Cameras.Systems.CinematicDirector')
local MissionRenderSystem = require('Modules.UI.Systems.MissionRenderSystem')
local ConstructionSites = require('Modules.Construction.Managers.ConstructionSites')
local FarAssets = require('Modules.Player.Managers.FarAssets')
local Succession = require('Modules.Player.Managers.Succession')

-- Frames between the old system's teardown and the new one's build: the GPU frees the old system's textures only
-- once the frames that drew them are done.
local GPU_RELEASE_FRAMES = 4

local dark = Color(0, 0, 0, 0)

---@param LimitTheoryRedux table
return function(LimitTheoryRedux)

    --- The player's ship was destroyed: whatever covers the view of it closes, and the camera shows it from outside.
    function LimitTheoryRedux:closeForDeath()
        if PhotoModeSystem:isActive() then PhotoModeSystem:exit() end
        if CinematicDirector:isActive() then CinematicDirector:stop() end
        self.pausedFromMap = nil
        if self.mapMode ~= 0 then self:setMapMode(0) end
        self:closeDockedScreens()
        if not self.player then return end
        self.player:setTyping(false)
        self.player:setInputBlocked(true)
        self.modeBeforeDeath = self.player:getMode()
        self.player:setMode(self.modeBeforeDeath == Enums.CameraMode.FirstPerson and Enums.CameraMode.Chase
            or self.modeBeforeDeath)
    end

    --- The keys between two lives: only the quick load is left of the game's (the pause menu has its own). Once the
    --- choice is made and the picture is dark, the player goes on.
    ---@param dt number
    ---@param realDt number
    function LimitTheoryRedux:updateNextLife(dt, realDt)
        self.player:setInputBlocked(true)
        local life = Succession.life
        ---@cast life LostLife
        if life.phase == "choosing" and not CursorManager:isVisible() then CursorManager:free() end
        if life.phase ~= "leaving" then
            if not (self.scenario and self.scenario.setup) then
                GeneralActions.QuickLoad:update(dt)
                if GeneralActions.QuickLoad:isPressed() then self:quickLoad() end
            end
            return
        end
        -- A save made just before the end is captured while the world holds still: the change waits for it.
        if not Succession:darken(realDt) or self:saveOrLoadRunning() then return end
        if not Succession:isOpen(life.chosen) then
            -- They were lost in the meantime: the choice is asked again.
            life.phase, life.chosen, life.dark = "choosing", nil, 0
            return
        end
        self:goOnAs(life.chosen)
    end

    --- Darkens the picture as the player leaves a life (`Succession:darken`).
    ---@param w number
    ---@param h number
    function LimitTheoryRedux:drawNextLife(w, h)
        local life = Succession.life
        if not life or life.dark <= 0 then return end
        dark.a = life.dark
        DrawEx.SimpleRect(0, 0, w, h, dark)
    end

    --- The player goes on as `choice`, unseen behind the dark.
    ---@param choice LifeChoice
    function LimitTheoryRedux:goOnAs(choice)
        Succession:settle(choice)
        if choice.far then return self:goOnElsewhere(choice.far) end
        local ship = choice.ship
        Succession:leaveWreck()
        if not ship then
            local station = Succession.stationNear(self.playerShip)
            if choice.kind == "heir" then Succession:payForShip(station) end
            ship = self:createNextShip(station, SimRandom.get("PlayerLives"):get31())
        end
        self:boardNextShip(ship)
    end

    --- Puts the player in the ship they go on in, and gives them its controls and the picture back.
    ---@param ship Entity
    function LimitTheoryRedux:boardNextShip(ship)
        Succession:takeSeat(self, ship)
        -- One still on the screen was for who they were.
        MissionRenderSystem:clear()
        self.player:resetSteering()
        self.player:setMode(self.modeBeforeDeath or self.player:getMode())
        self.modeBeforeDeath = nil
        EnterScreen.arrive()
    end

    --- The player goes on as a captain of theirs who is in another system or between two: the system they are in, or
    --- were heading for, is built as a jump builds one, behind the loading screen. One already on their way here
    --- arrives at once.
    ---@param far FarCaptain
    function LimitTheoryRedux:goOnElsewhere(far)
        FarAssets:endFlight(far.record)
        if far.system == self.galaxySystem then
            local ship = FarAssets:bringIn(far.record, far.system)
            assert(ship, "a captain's ship did not come back from its record")
            FarAssets:placeArrival(ship, far.from, 0)
            Succession:leaveWreck()
            return self:boardNextShip(ship)
        end
        local target = self.galaxy.systems[far.system]
        local job = { kind = "succession", title = "GOING ON", name = target.name or ("System " .. far.system),
            label = "Leaving the system", fraction = 0, done = false, started = true, holding = true,
            budget = FrameScheduler.budgetMs }
        job.backdrop = UIPageLoadingGame.backdropOfGalaxy(self.galaxy, far.system, nil, "YOU GO ON IN")
        self.loadJob = job
        SaveGame.loading = job
        GameState:HoldSim("load")
        GameState:HoldScene("load")
        FrameScheduler.budgetMs = math.max(job.budget, SaveGame.FRAME_BUDGET_MS)
        UIRouter:setCurrentPage("Loading_Game")
        FrameScheduler:spawn("next life", function()
            local ok, err = xpcall(function() self:runNextLife(job, far) end, debug.traceback)
            SolarSystemVisualizer.onProgress = nil
            job.holding = false
            GameState:ReleaseSim("load")
            GameState:ReleaseScene("load")
            FrameScheduler.budgetMs = job.budget
            job.done, job.ok = true, ok
            if ok then
                UIRouter:setCurrentPage("Gameplay")
                UIPageGameplay:setView("In_Game")
                EnterScreen.arrive()
            else
                Log.Warn("Going on in system %s failed: %s", tostring(far.system), tostring(err))
                -- A half-built system is no game: back to the menu.
                pcall(function() self:endGame() end)
                self:initMainMenu()
            end
        end)
    end

    --- The steps of `goOnElsewhere`'s task. The destroyed ship is the player's until the new system has their next
    --- one: the system is built round a ship.
    ---@param job table
    ---@param far FarCaptain
    function LimitTheoryRedux:runNextLife(job, far)
        FrameScheduler:nextFrame()
        -- A station whose hull is being made is waited for: it goes into the system's records whole.
        ConstructionSites.settle()
        Succession:leaveWreck()
        self:leaveSystem()
        require('Modules.Rendering.Systems.SpeedFeelSystem'):enable(self)
        for _ = 1, GPU_RELEASE_FRAMES do FrameScheduler:nextFrame() end
        SolarSystemVisualizer.onProgress = function(done, total)
            job.fraction = 0.05 + 0.65 * done / math.max(1, total)
            job.label = format("Generating the star system (%d of %d bodies)", math.floor(done), total)
        end
        FarAssets.awaited = { record = far.record }
        self:enterSystem(far.system, nil, job)
        local ship = FarAssets.awaited.ship
        FarAssets.awaited = nil
        assert(ship, "a captain's ship did not come back from its record")
        if far.from then FarAssets:placeArrival(ship, far.from, 0) end
        self:boardNextShip(ship)
        job.fraction, job.label = 1, "Ready"
    end

end
