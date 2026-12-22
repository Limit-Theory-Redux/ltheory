-- The docked view and its keys for the main game state: docking and undocking, the docked screens'
-- cursor, the keys that act on the whole game, and whether typed text has the keyboard. Installs its
-- methods on the LimitTheoryRedux class.
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local CinematicDirector = require('Modules.Cameras.Systems.CinematicDirector')
local CursorManager = require('Input.CursorManager')
local GalaxyRoute = require('Modules.Travel.Managers.GalaxyRoute')
local GeneralActions = require('Input.ActionBindings.GeneralActions')
local PhotoModeSystem = require('Modules.Cameras.Systems.PhotoModeSystem')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local PlayerSalvageSystem = require('Modules.Player.Systems.PlayerSalvageSystem')
local ShipActions = require('Input.ActionBindings.ShipActions')

---@param LimitTheoryRedux table
return function(LimitTheoryRedux)

    --- The map's search takes typed text: the app's hotkeys and the ship's keys leave the letters to it.
    ---@return boolean
    function LimitTheoryRedux:capturesText()
        return self.mapMode == 2 and self.gameMap ~= nil and self.gameMap:capturesKeys()
    end

    --- The dock and undock keys (read after the controller has updated the ship's bindings): the dock
    --- key asks for a port at the station in reach, the undock key leaves it; the flight keys call off a
    --- docking still on its way in. The salvage key, held, cuts into the wreck in reach.
    function LimitTheoryRedux:updateDocking()
        if self.pauseMenuOpen or self.mapMode > 0
            or PhotoModeSystem:isActive() or CinematicDirector:isActive() then
            PlayerSalvageSystem:cut(false)
            return
        end
        PlayerSalvageSystem:cut(ShipActions.Salvage:isDown() and not PlayerDockingSystem:isDocked())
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

    --- The keys that act on the game as a whole: the autopilot off, the scenario's own, everything built
    --- again, and the shaders read again.
    ---@param dt number
    function LimitTheoryRedux:handleGameKeys(dt)
        if GeneralActions.AutoPilotToggle:isPressed() then
            if AutoPilotSystem:isActive(self.playerShip) then
                AutoPilotSystem:disengage(self.playerShip)
                GalaxyRoute:clear()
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
end
