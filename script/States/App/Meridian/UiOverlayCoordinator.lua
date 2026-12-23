--- Centralized UI overlay coordinator and top-level mode state machine for Meridian.
---
--- Owns:
---   1. Exclusive top-level UI modes (`flight`, `system_map`, `galaxy_map`,
---      `station`, `paused`, `controls`, `settings`) via `Shared.Helpers.StateMachine`.
---   2. Registered flight overlays (`debug_menu`, `confirmation`,
---      `fleet_order_wheel`, `overview_menu`, `targets_menu`, `context_menu`,
---      `show_info`, `drawer_tab`, `overview`, `message_log`) with one
---      authoritative query and dismissal order.
---   3. Single Escape dispatcher across all modes and overlays.
---   4. Centralized, transition-driven cursor ownership policy (no per-frame
---      `CursorManager:free()` polling and no `mapClosedFrame` deferral).
---   5. Single `reset()` entry point invoked by `Meridian:endGame()`.

local StateMachine = require("Shared.Helpers.StateMachine")
local CursorManager = require("Input.CursorManager")
local CameraImpulse = require("Modules.Cameras.Managers.CameraImpulse")
local SystemMap = require("Modules.CelestialObjects.Systems.SystemMap")
local GalaxyMap = require("Modules.Navigation.Systems.GalaxyMap")
local SystemOverview = require("Modules.Navigation.Systems.SystemOverview")
local UIPageGameplay = require("UI.HmGui.Pages.Gameplay")
local TextEntry = require("UI.HmGui.Components.TextEntry")
local ContextMenu = require("UI.HmGui.Views.Gameplay.ContextMenu")
local ShowInfo = require("UI.HmGui.Views.Gameplay.ShowInfo")

---@enum UiOverlayMode
local Mode = {
    Flight    = "flight",
    SystemMap = "system_map",
    GalaxyMap = "galaxy_map",
    Station   = "station",
    Paused    = "paused",
    Controls  = "controls",
    Settings  = "settings",
}

---@type table<string, table<string, boolean>>
local TRANSITIONS = {
    [Mode.Flight] = {
        [Mode.SystemMap] = true,
        [Mode.GalaxyMap] = true,
        [Mode.Station]   = true,
        [Mode.Paused]    = true,
    },
    [Mode.Station] = {
        [Mode.Flight]    = true,
        [Mode.SystemMap] = true,
        [Mode.GalaxyMap] = true,
        [Mode.Paused]    = true,
    },
    [Mode.SystemMap] = {
        [Mode.Flight]    = true,
        [Mode.Station]   = true,
        [Mode.GalaxyMap] = true,
        [Mode.Paused]    = true,
    },
    [Mode.GalaxyMap] = {
        [Mode.Flight]    = true,
        [Mode.Station]   = true,
        [Mode.SystemMap] = true,
        [Mode.Paused]    = true,
    },
    [Mode.Paused] = {
        [Mode.Flight]   = true,
        [Mode.Station]  = true,
        [Mode.Controls] = true,
        [Mode.Settings] = true,
    },
    [Mode.Controls] = {
        [Mode.Paused]  = true,
        [Mode.Flight]  = true,
        [Mode.Station] = true,
    },
    [Mode.Settings] = {
        [Mode.Paused]  = true,
        [Mode.Flight]  = true,
        [Mode.Station] = true,
    },
}

---@class (exact) UiOverlayDescriptor
---@field id string
---@field isOpen fun(self: UiOverlayCoordinator): boolean
---@field close fun(self: UiOverlayCoordinator): boolean
---@field holdsCursor fun(self: UiOverlayCoordinator): boolean
---@field dismissGroup string|nil

---@class (exact) UiOverlayCoordinator
---@field __index UiOverlayCoordinator
---@field new fun(game: Meridian): UiOverlayCoordinator
---@field Mode table<string, string>
---@field TRANSITIONS table<string, table<string, boolean>>
---@field game Meridian
---@field fsm StateMachine
---@field drawerTab string|nil
---@field debugMenuOpen boolean
---@field overviewShown boolean
---@field _cursorHeld boolean
---@field _overlays UiOverlayDescriptor[]
local UiOverlayCoordinator = {}
UiOverlayCoordinator.__index = UiOverlayCoordinator
UiOverlayCoordinator.Mode = Mode
UiOverlayCoordinator.TRANSITIONS = TRANSITIONS

---@param mode string
---@return boolean
local function isMapMode(mode)
    return mode == Mode.SystemMap or mode == Mode.GalaxyMap
end

---@return UiOverlayDescriptor[]
local function buildOverlayRegistry()
    return {
        {
            id = "debug_menu",
            ---@param self UiOverlayCoordinator
            ---@return boolean
            isOpen = function(self)
                return self.debugMenuOpen == true
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            close = function(self)
                if not self.debugMenuOpen then return false end
                self.debugMenuOpen = false
                return true
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            holdsCursor = function(self)
                return self.debugMenuOpen == true and not self.game.docked
            end,
        },
        {
            id = "confirmation",
            ---@param self UiOverlayCoordinator
            ---@return boolean
            isOpen = function(self)
                return self.game:confirmationShowing()
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            close = function(self)
                if not self.game:confirmationShowing() then return false end
                self.game:answerConfirmation(false)
                return true
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            holdsCursor = function(self)
                return self.game:confirmationShowing()
            end,
        },
        {
            id = "fleet_order_wheel",
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            isOpen = function(_self)
                return require("UI.HmGui.Components.Hud.FleetOrderWheel").isOpen()
            end,
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            close = function(_self)
                return require("UI.HmGui.Components.Hud.FleetOrderWheel").cancel()
            end,
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            holdsCursor = function(_self)
                return false
            end,
        },
        {
            id = "overview_menu",
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            isOpen = function(_self)
                return require("UI.HmGui.Views.Gameplay.OverviewPanel").menuOpen()
            end,
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            close = function(_self)
                return require("UI.HmGui.Views.Gameplay.OverviewPanel").closeMenu()
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            holdsCursor = function(self)
                return self.game:overviewAvailable()
                    and require("UI.HmGui.Views.Gameplay.OverviewPanel").menuOpen()
            end,
        },
        {
            id = "targets_menu",
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            isOpen = function(_self)
                return ContextMenu.isOpen()
            end,
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            close = function(_self)
                return require("UI.HmGui.Views.Gameplay.TargetsPanel").closeMenu()
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            holdsCursor = function(self)
                return self.game:overviewAvailable() and ContextMenu.isOpen()
            end,
        },
        {
            id = "context_menu",
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            isOpen = function(_self)
                return ContextMenu.isOpen()
            end,
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            close = function(_self)
                return ContextMenu.close()
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            holdsCursor = function(self)
                return self.game:overviewAvailable() and ContextMenu.isOpen()
            end,
        },
        {
            id = "show_info",
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            isOpen = function(_self)
                return ShowInfo.isOpen()
            end,
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            close = function(_self)
                return ShowInfo.close()
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            holdsCursor = function(self)
                return self.game:overviewAvailable() and ShowInfo.isOpen()
            end,
        },
        {
            id = "drawer_tab",
            dismissGroup = "flight_panels",
            ---@param self UiOverlayCoordinator
            ---@return boolean
            isOpen = function(self)
                return self.drawerTab ~= nil and self.game:overviewAvailable()
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            close = function(self)
                if not (self.drawerTab ~= nil and self.game:overviewAvailable()) then return false end
                self.drawerTab = nil
                return true
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            holdsCursor = function(self)
                return self.drawerTab ~= nil and self.game:overviewAvailable()
            end,
        },
        {
            id = "overview",
            dismissGroup = "flight_panels",
            ---@param self UiOverlayCoordinator
            ---@return boolean
            isOpen = function(self)
                return self.overviewShown == true and self.game:overviewAvailable()
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            close = function(self)
                if not (self.overviewShown == true and self.game:overviewAvailable()) then return false end
                self.overviewShown = false
                return true
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            holdsCursor = function(self)
                return self.overviewShown == true and self.game:overviewAvailable()
            end,
        },
        {
            id = "message_log",
            ---@param self UiOverlayCoordinator
            ---@return boolean
            isOpen = function(self)
                local MessageLogPanel = require("UI.HmGui.Views.Gameplay.MessageLogPanel")
                local game = self.game
                return MessageLogPanel.shown == true
                    and game.playerShip ~= nil
                    and game:isTravelGame()
                    and not game.hudHidden
                    and not self:isMapOpen()
                    and not self:isPaused()
            end,
            ---@param self UiOverlayCoordinator
            ---@return boolean
            close = function(self)
                local MessageLogPanel = require("UI.HmGui.Views.Gameplay.MessageLogPanel")
                local game = self.game
                if not (MessageLogPanel.shown == true
                    and game.playerShip ~= nil
                    and game:isTravelGame()
                    and not game.hudHidden
                    and not self:isMapOpen()
                    and not self:isPaused()) then
                    return false
                end
                MessageLogPanel.shown = false
                return true
            end,
            ---@param _self UiOverlayCoordinator
            ---@return boolean
            holdsCursor = function(_self)
                return false
            end,
        },
    }
end

---@param game Meridian
---@return UiOverlayCoordinator
function UiOverlayCoordinator.new(game)
    local self = setmetatable({
        game = game,
        fsm = nil,
        drawerTab = nil,
        debugMenuOpen = false,
        overviewShown = false,
        _cursorHeld = false,
        _overlays = buildOverlayRegistry(),
    }, UiOverlayCoordinator)

    self.fsm = StateMachine.new("UiOverlay", Mode.Flight, TRANSITIONS, function(from, to, _why)
        self:_onModeTransition(from, to)
    end)

    return self
end

--- Synchronize map enabled flags, context menus, and camera/cursor ownership
--- whenever the top-level mode changes.
---@param from string
---@param to string
function UiOverlayCoordinator:_onModeTransition(from, to)
    local game = self.game

    if from == Mode.GalaxyMap and game.galaxyMapState then
        GalaxyMap:dismissContextMenu(game.galaxyMapState)
    end

    if game.mapState then
        game.mapState.enabled = (to == Mode.SystemMap)
    end
    if game.galaxyMapState then
        game.galaxyMapState.enabled = (to == Mode.GalaxyMap)
    end

    if isMapMode(from) and not isMapMode(to) then
        if game.player then
            game.player:setInputBlocked(false)
            if to == Mode.Flight then
                game.player:setMode(game.player:getMode())
            end
        end
    end

    self:syncCursor()
end

------------------------------------------------------------------------------
-- Mode queries
------------------------------------------------------------------------------

---@return string
function UiOverlayCoordinator:getMode()
    return self.fsm:get()
end

---@param mode string
---@return boolean
function UiOverlayCoordinator:isMode(mode)
    return self.fsm:is(mode)
end

---@return boolean
function UiOverlayCoordinator:isFlight()
    return self.fsm:is(Mode.Flight)
end

---@return boolean
function UiOverlayCoordinator:isStation()
    return self.fsm:is(Mode.Station)
end

---@return boolean
function UiOverlayCoordinator:isSystemMapOpen()
    return self.fsm:is(Mode.SystemMap)
end

---@return boolean
function UiOverlayCoordinator:isGalaxyMapOpen()
    return self.fsm:is(Mode.GalaxyMap)
end

---@return boolean
function UiOverlayCoordinator:isMapOpen()
    return isMapMode(self.fsm:get())
end

--- Numeric map mode for MapFrame and cycling (0 = none, 1 = system, 2 = galaxy).
---@return integer
function UiOverlayCoordinator:getMapMode()
    local mode = self.fsm:get()
    if mode == Mode.SystemMap then return 1 end
    if mode == Mode.GalaxyMap then return 2 end
    return 0
end

---@return boolean
function UiOverlayCoordinator:isPaused()
    local mode = self.fsm:get()
    return mode == Mode.Paused or mode == Mode.Controls or mode == Mode.Settings
end

---@return boolean
function UiOverlayCoordinator:isControlsOpen()
    return self.fsm:is(Mode.Controls)
end

---@return boolean
function UiOverlayCoordinator:isSettingsOpen()
    return self.fsm:is(Mode.Settings)
end

---@return boolean
function UiOverlayCoordinator:isHudVisible()
    local game = self.game
    return not game.hudHidden and not self:isMapOpen() and not self:isPaused()
end

---@return boolean
function UiOverlayCoordinator:isFlightHudVisible()
    local game = self.game
    return not game.docked and not game.hudHidden and not self:isMapOpen() and not self:isPaused()
end

------------------------------------------------------------------------------
-- Overlay state accessors & queries
------------------------------------------------------------------------------

---@return string|nil
function UiOverlayCoordinator:getDrawerTab()
    return self.drawerTab
end

---@param tab string|nil
function UiOverlayCoordinator:setDrawerTab(tab)
    self.drawerTab = tab
    self:syncCursor()
end

---@param tab string
function UiOverlayCoordinator:toggleDrawerTab(tab)
    self.drawerTab = self.drawerTab ~= tab and tab or nil
    self:syncCursor()
end

---@return boolean
function UiOverlayCoordinator:isDebugMenuOpen()
    return self.debugMenuOpen == true
end

---@param open boolean
function UiOverlayCoordinator:setDebugMenuOpen(open)
    self.debugMenuOpen = open and true or false
    self:syncCursor()
end

function UiOverlayCoordinator:toggleDebugMenu()
    self.debugMenuOpen = not self.debugMenuOpen
    self:syncCursor()
end

---@return boolean
function UiOverlayCoordinator:isOverviewShown()
    return self.overviewShown == true
end

---@param shown boolean
function UiOverlayCoordinator:setOverviewShown(shown)
    self.overviewShown = shown and true or false
    if self.overviewShown then
        SystemOverview:update(self.game, 0, true)
    end
    self:syncCursor()
end

--- Whether any registered flight overlay is currently open.
---@return boolean
function UiOverlayCoordinator:hasActiveOverlay()
    for _, overlay in ipairs(self._overlays) do
        if overlay.isOpen(self) then
            return true
        end
    end
    return false
end

--- Whether the UI coordinator currently owns the cursor (and camera switches
--- must not lock or hide it).
---@return boolean
function UiOverlayCoordinator:holdsCursor()
    if not self:isFlight() then
        return true
    end
    if self.game.playerDead then
        return true
    end
    for _, overlay in ipairs(self._overlays) do
        if overlay.holdsCursor(self) then
            return true
        end
    end
    return false
end

--- Edge-triggered cursor synchronization. Updates mouse steering and cursor
--- ownership only when `holdsCursor()` changes state.
function UiOverlayCoordinator:syncCursor()
    local held = self:holdsCursor()
    if held == self._cursorHeld then
        return
    end
    self._cursorHeld = held
    local player = self.game.player
    if player then
        player:setMouseSteering(not held)
    end
    if held then
        CursorManager:free()
    elseif player and self:isFlight() and not self.game.docked then
        player:applyCursorForMode()
    end
end

------------------------------------------------------------------------------
-- Top-level mode transitions
------------------------------------------------------------------------------

function UiOverlayCoordinator:openPauseMenu()
    if not self.fsm:to(Mode.Paused, "open pause menu") then return end
    GameState:Pause()
    CameraImpulse.reset()
    CursorManager:free()
    UIPageGameplay:setView("Paused")
end

function UiOverlayCoordinator:closePauseMenu()
    require("UI.HmGui.Views.MainMenu.Settings").exit = nil
    GameState:Unpause()
    local game = self.game
    if game.docked then
        self:openStationScreen()
        return
    end
    if not self.fsm:to(Mode.Flight, "close pause menu") then return end
    UIPageGameplay:setView("In_Game")
    if game.player then
        game.player:setMode(game.player:getMode())
    end
end

function UiOverlayCoordinator:openSettings()
    if not self.fsm:to(Mode.Settings, "open settings") then return end
    local SettingsView = require("UI.HmGui.Views.MainMenu.Settings")
    SettingsView.exit = function() self:closeSettings() end
    UIPageGameplay:setView("Settings")
end

function UiOverlayCoordinator:closeSettings()
    local SettingsView = require("UI.HmGui.Views.MainMenu.Settings")
    SettingsView.exit = nil
    if not self.fsm:to(Mode.Paused, "close settings") then return end
    UIPageGameplay:setView("Paused")
end

function UiOverlayCoordinator:openControls()
    if not self.fsm:to(Mode.Controls, "open controls") then return end
    UIPageGameplay:setView("Controls")
end

function UiOverlayCoordinator:closeControls()
    if not self.fsm:to(Mode.Paused, "close controls") then return end
    UIPageGameplay:setView("Paused")
end

function UiOverlayCoordinator:openStationScreen()
    if not self.game.docked then return end
    if not self.fsm:to(Mode.Station, "open station screen") then return end
    CursorManager:free()
    UIPageGameplay:setView("Station")
end

function UiOverlayCoordinator:leaveStationScreen()
    if not self.fsm:to(Mode.Flight, "undocked") then return end
    UIPageGameplay:setView("In_Game")
end

function UiOverlayCoordinator:openSystemMap()
    local game = self.game
    if not self.fsm:to(Mode.SystemMap, "open system map") then return end
    if game.mapState then
        game.mapState.enabled = true
        game.mapState._entityListBuilt = false
        SystemMap:collectEntities(game.mapState, game.universe, game.playerShip, game:refreshMapNpcs())
    end
    if game.galaxyMapState then
        game.galaxyMapState.enabled = false
    end
    CursorManager:free()
end

function UiOverlayCoordinator:openGalaxyMap()
    local game = self.game
    if not self.fsm:to(Mode.GalaxyMap, "open galaxy map") then return end
    if game.mapState then
        game.mapState.enabled = false
    end
    if game.galaxyMapState then
        game.galaxyMapState.enabled = true
        GalaxyMap:open(game.galaxyMapState, game.galaxy, game.currentSystemId, game.course)
    end
    CursorManager:free()
end

--- Open a map by numeric mode (1 = 2D system map, 2 = galaxy map, 0 = close).
---@param mode integer
function UiOverlayCoordinator:setMapMode(mode)
    if mode == 1 then
        self:openSystemMap()
    elseif mode == 2 then
        self:openGalaxyMap()
    else
        self:closeMap()
    end
end

function UiOverlayCoordinator:closeMap()
    if not self:isMapOpen() then return end
    local target = self.game.docked and Mode.Station or Mode.Flight
    self.fsm:to(target, "close map")
end

------------------------------------------------------------------------------
-- Escape dispatch & overlay dismissal
------------------------------------------------------------------------------

--- Dismiss the highest-priority open flight overlay (or dismiss group).
---@return boolean dismissed
function UiOverlayCoordinator:dismissFlightOverlays()
    local matchedGroup = nil
    local dismissed = false
    for _, overlay in ipairs(self._overlays) do
        if matchedGroup then
            if overlay.dismissGroup == matchedGroup then
                if overlay.close(self) then
                    dismissed = true
                end
            else
                break
            end
        elseif overlay.close(self) then
            dismissed = true
            if overlay.dismissGroup then
                matchedGroup = overlay.dismissGroup
            else
                break
            end
        end
    end
    if dismissed then
        self:syncCursor()
    end
    return dismissed
end

--- Single authoritative Escape dispatcher for Meridian.
---@return boolean handled
function UiOverlayCoordinator:handleEscape()
    local game = self.game

    if TextEntry.typing() then
        TextEntry.blur()
        return true
    end

    if self:isControlsOpen() then
        self:closeControls()
        return true
    end

    if self:isSettingsOpen() then
        require("UI.HmGui.Views.MainMenu.Settings").back()
        return true
    end

    if self:isMapOpen() then
        if self.debugMenuOpen then
            self:setDebugMenuOpen(false)
        elseif game:confirmationShowing() then
            game:answerConfirmation(false)
            self:syncCursor()
        elseif not (self:isGalaxyMapOpen() and game.galaxyMapState
                and GalaxyMap:dismissContextMenu(game.galaxyMapState)) then
            self:closeMap()
        end
        return true
    end

    if self:isPaused() then
        self:closePauseMenu()
        return true
    end

    if not self:dismissFlightOverlays() then
        self:openPauseMenu()
    end
    return true
end

------------------------------------------------------------------------------
-- Full reset (endGame / new session)
------------------------------------------------------------------------------

function UiOverlayCoordinator:reset()
    local game = self.game

    if game.galaxyMapState then
        GalaxyMap:dismissContextMenu(game.galaxyMapState)
        game.galaxyMapState.enabled = false
    end
    if game.mapState then
        game.mapState.enabled = false
    end

    require("UI.HmGui.Views.MainMenu.Settings").exit = nil
    GameState:Unpause()

    self.drawerTab = nil
    self.debugMenuOpen = false
    self.overviewShown = false
    game.confirmation = nil

    require("UI.HmGui.Components.Hud.FleetOrderWheel").reset()
    require("UI.HmGui.Views.Gameplay.OverviewPanel").closeMenu()
    require("UI.HmGui.Views.Gameplay.TargetsPanel").closeMenu()
    ContextMenu.close()
    ShowInfo.close()

    local MessageLogPanel = require("UI.HmGui.Views.Gameplay.MessageLogPanel")
    MessageLogPanel.shown = true
    MessageLogPanel.expanded = false

    self.fsm:reset(Mode.Flight)
    self._cursorHeld = false

    if game.player then
        game.player:setMouseSteering(true)
        game.player:setInputBlocked(false)
    end
    CursorManager:free()
end

return UiOverlayCoordinator
