local ConstructComponents = require("Modules.Constructs.Components")
local PlayerManager       = require("Modules.Player.Managers.PlayerManager")

---The developer tools' switches: what stays changed until it is switched back or the game ends (`reset`). None is
---kept in the player's settings or a save.
---@class DevSwitches
local DevSwitches = {
    -- Whether the weapons and the travel drive of the ship the player flies are always charged.
    fullPower = false,
    -- Whether what the player's target is about shows in flight.
    watching = false,
    ---@type table<string, boolean> What the renderer's settings changed here were before
    before = {},
}

---What the renderer draws of space, by the names of its settings (`RenderCoreSystem.settings`).
DevSwitches.Effects = { "nebulaClouds", "volumetricFog", "godRays", "ambientOcclusion", "starShadows" }

DevSwitches.Speeds = { 1, 2, 5, 10 }

---What helps the ship the player flies, by the signs that show in flight while it is on.
---@type { text: string, isOn: fun(): boolean }[]
DevSwitches.Signs = {
    { text = "NO DAMAGE", isOn = function() return require("Shared.Tools.DevCheats").isSafe() end },
    { text = "ALWAYS CHARGED", isOn = function() return DevSwitches.fullPower end },
}

-- Seconds between two looks at the target it shows in flight.
local WATCH_S = 0.25

local function renderer() return require("Modules.Rendering.Systems.RenderCoreSystem") end
local function weather() return require("Modules.Weather.Systems.WeatherSystem") end
local function inGame() return require("UI.HmGui.Views.Gameplay.InGame") end
local function game() return require("Shared.Tools.DevTools").game end
local function overlay() return require("Shared.Tools.RenderInfoOverlay") end
local function panel() return require("Shared.Tools.PerfPanel") end

---@param id string One of `Effects`
---@return boolean
function DevSwitches.isEffectOn(id) return renderer().settings[id] == true end

---@param id string
---@param on boolean
function DevSwitches.setEffect(id, on)
    local settings = renderer().settings
    if DevSwitches.before[id] == nil then DevSwitches.before[id] = settings[id] == true end
    settings[id] = on
end

---Whether ion storms form.
---@return boolean
function DevSwitches.isWeatherOn() return weather().enabled end

---Off: the storms there are end, and none forms. On: the system's weather starts afresh.
---@param on boolean
function DevSwitches.setWeather(on)
    local system = weather()
    if system.enabled == on then return end
    if DevSwitches.before.weather == nil then DevSwitches.before.weather = system.enabled end
    system:clear()
    system.sceneKey = nil
    system.enabled = on
end

---Whether the flight HUD shows, as its key switches it.
---@return boolean
function DevSwitches.isHudOn() return not (game() and game().hudHidden) end

---@param on boolean
function DevSwitches.setHud(on)
    if not game() then return end
    if DevSwitches.before.hud == nil then DevSwitches.before.hud = DevSwitches.isHudOn() end
    game().hudHidden = not on
end

---@return boolean
function DevSwitches.isPanelOn() return panel():shown() end

---@param on boolean
function DevSwitches.setPanel(on)
    if DevSwitches.before.panel == nil then DevSwitches.before.panel = panel().forced == true end
    panel():force(on)
end

---@return boolean
function DevSwitches.isRenderInfoOn() return overlay().visible end

---@param on boolean
function DevSwitches.setRenderInfo(on)
    if overlay().visible ~= on then overlay():toggle() end
end

---Whether the outlines of the physics bodies are drawn.
---@return boolean
function DevSwitches.areOutlinesOn() return GameState.debug.physics.drawWireframes == true end

---@param on boolean
function DevSwitches.setOutlines(on)
    if DevSwitches.before.outlines == nil then DevSwitches.before.outlines = DevSwitches.areOutlinesOn() end
    GameState.debug.physics.drawWireframes = on
end

---How many times as fast the game runs: its place in `Speeds`.
---@return integer|nil
function DevSwitches.speed()
    for i, speed in ipairs(DevSwitches.Speeds) do
        if GameState.timeScale == speed then return i end
    end
    return nil
end

---@param index integer
function DevSwitches.setSpeed(index) GameState.timeScale = DevSwitches.Speeds[index] end

---Shows what the player's target is about in flight (`DevOrders.describe`), where a scenario has its text.
---@param on boolean
function DevSwitches.setWatching(on)
    if DevSwitches.watching == on then return end
    DevSwitches.watching = on
    if not on then return inGame():setOverlayLines(DevSwitches.before.lines or nil) end
    DevSwitches.before.lines = inGame().overlayLines or false
    local lines, readAt = {}, -math.huge
    inGame():setOverlayLines(function()
        local now = Engine:getTime()
        if now - readAt < WATCH_S then return lines end
        readAt, lines = now, {}
        local picked = require("Modules.Player.Managers.PlayerAim"):getPicked()
        for line in require("Shared.Tools.DevOrders").describe(picked):gmatch("[^\n]+") do lines[#lines + 1] = line end
        return lines
    end)
end

---Fills what `fullPower` keeps full. Once a frame while a game runs.
function DevSwitches.update()
    if not DevSwitches.fullPower then return end
    local ship = PlayerManager:getShip()
    local capacitor = ship and ship:get(ConstructComponents.WeaponCapacitor)
    for _, bank in ipairs(capacitor and capacitor:getBanks() or {}) do bank.charge = bank.maxCharge end
    local drive = ship and ship:get(ConstructComponents.TravelDrive)
    if drive and drive:getState() == "charging" then drive:setChargeTime(Config.game.travelDrive.chargeRequired) end
    -- What hits have knocked out of a running drive.
    if drive and drive:getState() == "active" then drive:setLostCharge(0) end
end

---Puts everything back as the game has it: when a game ends.
function DevSwitches.reset()
    DevSwitches.fullPower = false
    DevSwitches.setWatching(false)
    require("Shared.Tools.DevCheats").setSafe(false)
    if DevSwitches.speed() ~= 1 then DevSwitches.setSpeed(1) end
    if DevSwitches.before.outlines ~= nil then DevSwitches.setOutlines(DevSwitches.before.outlines) end
    if DevSwitches.before.hud ~= nil then DevSwitches.setHud(DevSwitches.before.hud) end
    if DevSwitches.before.panel ~= nil then DevSwitches.setPanel(DevSwitches.before.panel) end
    for _, id in ipairs(DevSwitches.Effects) do
        if DevSwitches.before[id] ~= nil then renderer().settings[id] = DevSwitches.before[id] end
    end
    if DevSwitches.before.weather ~= nil then weather().enabled = DevSwitches.before.weather end
    DevSwitches.before = {}
end

return DevSwitches
