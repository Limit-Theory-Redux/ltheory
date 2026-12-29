-- The docked view and its keys for the main game state: docking and undocking, the docked screens'
-- cursor, the keys that act on the whole game, and whether typed text has the keyboard. Installs its
-- methods on the LimitTheoryRedux class.
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local CinematicDirector = require('Modules.Cameras.Systems.CinematicDirector')
local CloakSystem = require('Modules.Constructs.Systems.CloakSystem')
local CursorManager = require('Input.CursorManager')
local GalaxyRoute = require('Modules.Travel.Managers.GalaxyRoute')
local GeneralActions = require('Input.ActionBindings.GeneralActions')
local PhotoModeSystem = require('Modules.Cameras.Systems.PhotoModeSystem')
local PlayerCalls = require('Modules.Player.Managers.PlayerCalls')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local PlayerSalvageSystem = require('Modules.Player.Systems.PlayerSalvageSystem')
local ShipActions = require('Input.ActionBindings.ShipActions')
local ShipSwitch = require('Modules.Player.Managers.ShipSwitch')
local StationViewSystem = require('Modules.Cameras.Systems.StationViewSystem')
local DockedScreen = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local StationMenu = require('UI.HmGui.Views.Gameplay.Docked.StationMenu')
local TextField = require('UI.HmGui.Views.Gameplay.Docked.TextField')
local UIViewInGame = require('UI.HmGui.Views.Gameplay.InGame')

-- The frames the scene is still drawn once the docked screens cover it.
local COVERED_AFTER = 2
-- And behind the pause menu, where it shows: until what is gathered over several frames (soft light, the ground)
-- is whole.
local PAUSED_AFTER = 16
-- What the player is told when the ship can't cloak (`CloakRefusal`); the number is the seconds it still rests.
local CLOAK_REFUSALS = {
    none = "This ship has no cloak", down = "The cloak has no power, or is broken",
    capacitor = "The cloak needs a capacitor that works", empty = "The capacitor is empty",
    resting = "The cloak can start again in %d s",
}

---@param LimitTheoryRedux table
return function(LimitTheoryRedux)

    --- The map's search and the docked screens' text fields take typed text: the app's hotkeys and the
    --- ship's keys leave the letters to them.
    ---@return boolean
    function LimitTheoryRedux:capturesText()
        if self.dockedView and self.mapMode == 0 then return TextField.isTyping() end
        return self.mapMode == 2 and self.gameMap ~= nil and self.gameMap:capturesKeys()
    end

    --- Whether a letter key acts on the game's view: no menu or map is open, and no text is typed.
    ---@return boolean
    function LimitTheoryRedux:hasLetterKeys()
        return not self.pauseMenuOpen and self.mapMode == 0 and not self:capturesText()
    end

    --- The keys that only act in space: the salvage key, held, cuts into the wreck in reach, and the cloak key
    --- switches the ship's cloaks on or off.
    ---@param inSpace boolean
    function LimitTheoryRedux:updateSpaceKeys(inSpace)
        PlayerSalvageSystem:cut(ShipActions.Salvage:isDown() and inSpace)
        if inSpace and ShipActions.Cloak:isPressed() then
            local refusal = CloakSystem:toggle(self.playerShip)
            if refusal then
                UIViewInGame:noticef(CLOAK_REFUSALS[refusal], math.ceil(CloakSystem:pauseLeft(self.playerShip)))
            end
        end
    end

    --- The dock and undock keys (read after the controller has updated the ship's bindings): the dock
    --- key asks for a port at the station in reach, the undock key leaves it; the flight keys call off a
    --- docking still on its way in, and the answer key says what the radio line offers. The dock key, held on a
    --- picked ship of the player's, takes them over to it. None act while text is typed, and the station's menu
    --- keeps the pad's A (the undock button) for its entries.
    function LimitTheoryRedux:updateDocking()
        if not self:hasLetterKeys() or PhotoModeSystem:isActive() or CinematicDirector:isActive() then
            PlayerSalvageSystem:cut(false)
            PlayerCalls:letGo()
            ShipSwitch:letGo()
            return
        end
        self:updateSpaceKeys(not PlayerDockingSystem:isDocked())
        if not PlayerDockingSystem.waitingAt and PlayerCalls:answer(ShipActions.Answer) then return end
        if ShipSwitch:update(ShipActions.FlyShip) then return end
        if ShipActions.Dock:isPressed() then
            if not PlayerDockingSystem:dock() and PlayerDockingSystem:isDocked() then PlayerDockingSystem:undock() end
        elseif ShipActions.Undock:isPressed()
            and not (StationMenu.isShown() and Input:isPressed(Button.GamepadSouth)) then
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

    --- Moves the station view on by a frame, before the scene renders. The mouse is the camera's while the
    --- station's menu shows, but not on it.
    ---@param covered boolean the camera stands still (`isSceneCovered`)
    function LimitTheoryRedux:updateStationView(covered)
        local steers = self.dockedView == true and not self.pauseMenuOpen and not DockedScreen.isOpen()
        StationViewSystem:update(self.player, covered and 0 or self.realDt or 0, steers,
            steers and not StationMenu.isOver())
    end

    --- Whether the docked screens or the pause menu cover the scene, called once a frame: the picture behind
    --- them stands still then, for drawing it would cost them as much as flight does. It is drawn until the
    --- station view's camera has settled, for the first frames they show, and under Settings, which change it.
    ---@param filming boolean
    ---@return boolean
    function LimitTheoryRedux:isSceneCovered(filming)
        local moving = StationViewSystem:isActive() and not StationViewSystem:isSettled()
        local covered = self.dockedView == true and self.mapMode == 0 and not self.pauseMenuOpen and not self.hudHidden
            and not filming and not moving and DockedScreen.isOpen()
        local paused = self.pauseMenuOpen and GameState.paused and self.mapMode == 0 and not self.settingsOpen
            and not self.debugOpen and not filming
        self.coveredFrames = (covered or paused) and (self.coveredFrames or 0) + 1 or 0
        return self.coveredFrames > (paused and PAUSED_AFTER or COVERED_AFTER)
    end

    --- Whether the picture is the station's, with no screen over it: what isn't about it waits.
    ---@return boolean
    function LimitTheoryRedux:isStationShown()
        return StationViewSystem:getShare() > 0.5 and not DockedScreen.isOpen()
    end

    --- While the docked screens are open: what tells a line in their message strip; else nil.
    function LimitTheoryRedux:dockedTell()
        return self.dockedView and DockedScreen.isOpen() and DockedScreen.notify or nil
    end

    --- Escape in the docked screens goes back to the station view, when there is one.
    ---@return boolean closed
    function LimitTheoryRedux:closeDockedScreens()
        return self.dockedView == true and self.mapMode == 0 and DockedScreen.close()
    end

    --- The keys that act on the game as a whole: the autopilot off, the scenario's own, everything built
    --- again, and the shaders read again. They wait while text is typed: most are letters or digits.
    ---@param dt number
    function LimitTheoryRedux:handleGameKeys(dt)
        local typing = self:capturesText()
        if GeneralActions.AutoPilotToggle:isPressed() and not typing then
            -- A course or a journey that waits for the undocking is called off as one under way is.
            local plotted = PlayerDockingSystem:isInPort() and PlayerDockingSystem:plotted()
            if AutoPilotSystem:isActive(self.playerShip) or GalaxyRoute.waiting or plotted then
                if plotted then PlayerDockingSystem:plot(nil) end
                AutoPilotSystem:disengage(self.playerShip)
                GalaxyRoute:clear()
            end
        end

        if self.scenario.onInput and not typing then
            self.scenario.onInput(self, dt)
        end

        if GeneralActions.Regenerate:isPressed() and not typing then
            self:regenerateScenario()
        end

        if GeneralActions.ReloadShaders:isPressed() and not typing then
            local Material = require("Shared.Rendering.Material")
            Cache.ReloadShaders()
            Material.ReloadAll()
        end
    end
end
