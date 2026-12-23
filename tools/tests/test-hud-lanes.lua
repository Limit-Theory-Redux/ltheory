--[[----------------------------------------------------------------------------
  test-hud-lanes: headless geometry & regression tests for the unified HudLanes
  flight HUD coordinator across 1280x720 (1.0x), 1440x900 (1.0x), and
  1920x1080 (1.0x and 1.25x).

  Usage:
      luajit tools/tests/test-hud-lanes.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-hud%-lanes%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

local passed = 0
local failed = 0

---@param name string
---@param fn fun()
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(string.format("FAIL [%s]: %s\n", name, tostring(err)))
    end
end

---@param cond boolean
---@param msg string
local function check(cond, msg)
    if not cond then error(msg, 2) end
end

---@param a number
---@param b number
---@param eps number
---@param msg string
local function checkNear(a, b, eps, msg)
    if math.abs(a - b) > eps then
        error(string.format("%s (got %.4f, expected %.4f ± %.4f)", msg, a, b, eps), 2)
    end
end

-- Viewport & HUD scale state
local viewport = { w = 1920, h = 1080, hudScale = 1.0 }
local nowClock = 10.0

HeadlessEnv.setGlobal("Window", {
    width = function() return viewport.w end,
    height = function() return viewport.h end,
})

local gameStateUi = { hudScale = 1.0 }
HeadlessEnv.setGlobal("GameState", {
    ui = gameStateUi,
    paused = false,
})

---@param w integer
---@param h integer
---@param hudScale number
local function setViewport(w, h, hudScale)
    viewport.w = w
    viewport.h = h
    viewport.hudScale = hudScale
    gameStateUi.hudScale = hudScale
end

HeadlessEnv.setGlobal("TimeStamp", {
    Now = function()
        local captured = nowClock
        return {
            ---@param other { _t: number }
            ---@return number
            getDifference = function(_, other) return captured - (other._t or 0) end,
            getElapsed = function() return nowClock - captured end,
            _t = captured,
        }
    end,
})

HeadlessEnv.setGlobal("Math", {
    ---@param v number
    ---@param lo number
    ---@param hi number
    ---@return number
    Clamp = function(v, lo, hi)
        if v < lo then return lo end
        if v > hi then return hi end
        return v
    end,
})

HeadlessEnv.setGlobal("Vec2f", function(x, y)
    return { x = x or 0, y = y or 0 }
end)

HeadlessEnv.setGlobal("Vec3f", function(x, y, z)
    return { x = x or 0, y = y or 0, z = z or 0 }
end)

HeadlessEnv.setGlobal("AlignHorizontal", { Left = 1, Center = 2, Right = 3, Stretch = 4 })
HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2, Bottom = 3, Stretch = 4 })
HeadlessEnv.setGlobal("FocusType", { Mouse = 1, Scroll = 2 })
HeadlessEnv.setGlobal("MouseControl", { Left = 1, Right = 2, ScrollY = 3 })

HeadlessEnv.setGlobal("Config", {
    game = {
        overview = { maxRows = 16, asteroidRange = 10 },
    },
})

local mouseState = { hover = false, pressedLeft = false, downLeft = false, scrollY = 0 }
HeadlessEnv.setGlobal("Input", {
    mouse = function()
        return {
            ---@param btn integer
            ---@return boolean
            isPressed = function(_, btn) return btn == 1 and mouseState.pressedLeft end,
            ---@param btn integer
            ---@return boolean
            isDown = function(_, btn) return btn == 1 and mouseState.downLeft end,
            ---@param ctrl integer
            ---@return number
            value = function(_, ctrl) return ctrl == 3 and mouseState.scrollY or 0 end,
            position = function() return { x = 100, y = 100 } end,
        }
    end,
})

---@class (exact) MockFont
---@field getSize fun(self: MockFont, text: string): { x: number, y: number, z: number }

-- Mock Render.Cache for deterministic font metrics
package.loaded["Render.Cache"] = {
    ---@param _name string
    ---@param size number
    ---@return MockFont
    Font = function(_name, size)
        local sz = size or 12
        return {
            ---@param text string
            ---@return { x: number, y: number, z: number }
            getSize = function(_, text)
                return { x = 0, y = sz, z = #(text or "") * sz * 0.58 }
            end,
            getLineHeight = function() return sz * 1.2 end,
        }
    end,
    Texture = function() return {} end,
}

package.loaded["Shared.Audio.Sfx"] = { play = function() end }
package.loaded["Input.ControlsHelp"] = {
    ---@param binding string|nil
    ---@return string
    keyOf = function(binding)
        if type(binding) == "string" then return binding end
        return "K"
    end,
}
package.loaded["Input.ActionBindings.GeneralActions"] = {
    Inventory = "I",
    Ship = "U",
    Standings = "Y",
    Career = "K",
    Holdings = "P",
    Academy = "B",
    Overview = "R",
    CycleMapMode = "M",
    MessageLog = "L",
    OrbitTarget = "O",
    SensorPulse = "Z",
}
package.loaded["UI.HmGui.Views.Gameplay.WindowsPanel"] = {
    TABS = {
        { id = "inventory", label = "Inventory", binding = "I" },
        { id = "ship", label = "Ship", binding = "U" },
        { id = "standings", label = "Standings", binding = "Y" },
        { id = "career", label = "Career", binding = "K" },
        { id = "holdings", label = "Holdings", binding = "P" },
        { id = "academy", label = "Academy", binding = "B" },
    },
}
package.loaded["UI.HmGui.Views.Gameplay.HarvestReadout"] = { render = function() end }
package.loaded["UI.HmGui.Components.Hud.HudFocus"] = { last = 1, alpha = function() return 1 end }
package.loaded["UI.HmGui.Components.Hud.ItemTooltip"] = {
    link = function() end,
    linkHeldMouse = function() return false end,
}
---@type table<string, integer>
local ITEM_IDS = {
    ["Deuterium Slip-Cell"] = 1, ["Aegis Flux Cartridge"] = 2,
    ["Aether Survey Probe"] = 3, ["Helium-3 Singularity Core"] = 4,
}
---@type table<integer, integer>
local aboard = {}
local holdUsed = 0
package.loaded["Modules.Economy.Managers.PlayerWallet"] = { get = function() return 12450 end }
package.loaded["Modules.Economy.Managers.PlayerCargo"] = {
    ---@param id integer
    ---@return integer
    count = function(_, id) return aboard[id] or 0 end,
    getLoad = function() return holdUsed, 1200 end,
}
package.loaded["Shared.Registries.Items"] = {
    getDefinition = function() return { displayName = "Titanium" } end,
    ---@param name string
    ---@return { id: integer }|nil
    getByName = function(_, name) return ITEM_IDS[name] and { id = ITEM_IDS[name] } or nil end,
}
package.loaded["UI.HmGui.Views.Gameplay.ContextMenu"] = {
    over = false,
    isOpen = function() return false end,
    open = function() end,
    close = function() return false end,
}
package.loaded["UI.HmGui.Components.LineIcon"] = {
    CATEGORY = { ship = "ship", station = "station", asteroid = "asteroid" },
    draw = function() end,
}
package.loaded["UI.BountyBadge"] = { draw = function() end, of = function() return nil end }
package.loaded["Modules.Physics.Components"] = { RigidBody = "rb", Transform = "tr" }
package.loaded["Modules.Constructs.Components"] = { Defense = "def" }
package.loaded["Modules.Core.Components"] = { Health = "hp" }
package.loaded["Config.Gen.UniverseScaleConfig"] = {
    formatDistance = function() return "1.2 km" end,
}
package.loaded["UI.HmGui.Components.Hud.RichText"] = {
    version = 1,
    refresh = function() end,
    ---@param _entry { at?: number, text: string }
    ---@param text string
    ---@return { text: string }[][]
    layout = function(_, _entry, text) return { { { text = text } } } end,
    renderLine = function() end,
}

local actionBarSlotsCount = 6
package.loaded["Modules.Constructs.Managers.ActionBar"] = {
    slots = function() return actionBarSlotsCount end,
}

local weaponsMountCount = 3
package.loaded["UI.HmGui.Views.Gameplay.WeaponsPanel"] = {
    SIZE = 48,
    mounts = function()
        if weaponsMountCount <= 0 then return nil end
        ---@type { name: string }[]
        local out = {}
        for i = 1, weaponsMountCount do out[i] = { name = "Laser " .. i } end
        return out
    end,
    drawSlot = function() return mouseState.hover end,
}

---@type { entity: { id: integer, isValid: fun(): boolean }, name: string, category: string, kind: string, distance: number }[]
local overviewEntries = {}
for i = 1, 20 do
    local id = i
    overviewEntries[i] = {
        entity = { id = id, isValid = function() return true end },
        name = "Contact " .. tostring(i),
        category = "ship",
        kind = "ship",
        distance = i * 0.5,
    }
end

local overviewFilters = { "ship", "station", "gate", "asteroid", "cargo", "signal", "planet" }
package.loaded["Modules.Navigation.Systems.SystemOverview"] = {
    visible = function() return overviewEntries end,
    getFilterOrder = function() return overviewFilters end,
    filters = { ship = true, station = true, gate = true, asteroid = false, cargo = true, signal = true, planet = true },
    counts = { ship = 20, station = 1, gate = 1, asteroid = 0, cargo = 0, signal = 0, planet = 0 },
    CATEGORY_NAMES = {
        ship = "Ships", station = "Stations", gate = "Gates",
        asteroid = "Rocks", cargo = "Cargo", signal = "Signals", planet = "Planets",
    },
    sortKey = "distance",
    sortDescending = false,
    selected = nil,
    ---@param a { id: integer }|nil
    ---@param b { id: integer }|nil
    ---@return boolean
    same = function(a, b) return a ~= nil and b ~= nil and a.id == b.id end,
    setFilter = function() end,
    moveFilter = function() end,
    setSort = function() end,
}

-- Recording Gui mock with configurable container measurements
---@type { padEx: { l: number, t: number, r: number, b: number }[], layers: { x: number, y: number }[], texts: string[], rowCount: integer }
local guiLog = { padEx = {}, layers = {}, texts = {}, rowCount = 0 }
local nextContainerPos = { x = 0, y = 0 }
local nextContainerSize = { x = 0, y = 0 }

local function resetGuiLog()
    guiLog.padEx = {}
    guiLog.layers = {}
    guiLog.texts = {}
    guiLog.rowCount = 0
    nextContainerPos = { x = 0, y = 0 }
    nextContainerSize = { x = 0, y = 0 }
end

HeadlessEnv.setGlobal("Gui", {
    beginStackContainer = function() end,
    beginHorizontalContainer = function() end,
    beginVerticalContainer = function() end,
    endContainer = function() end,
    ---@param pos { x: number, y: number }
    beginLayerAtPos = function(_, pos)
        guiLog.layers[#guiLog.layers + 1] = { x = pos.x, y = pos.y }
    end,
    endLayer = function() end,
    setScale = function() end,
    setGroupAlpha = function() end,
    setAlpha = function() end,
    setClipping = function() end,
    setFixedWidth = function() end,
    setFixedHeight = function() end,
    setFixedSize = function() end,
    setPadding = function() end,
    setPaddingTop = function() end,
    ---@param l number
    ---@param t number
    ---@param r number
    ---@param b number
    setPaddingEx = function(_, l, t, r, b)
        guiLog.padEx[#guiLog.padEx + 1] = { l = l, t = t, r = r, b = b }
    end,
    setMarginEx = function() end,
    setSpacing = function() end,
    setAlignment = function() end,
    setChildrenAlignment = function() end,
    setBackgroundColor = function() end,
    setBackdropBlur = function() end,
    setBackgroundFade = function() end,
    setBorderWidth = function() end,
    setBorderColor = function() end,
    rect = function() end,
    arc = function() end,
    ---@param txt string
    textOutlined = function(_, txt) guiLog.texts[#guiLog.texts + 1] = txt end,
    ---@param txt string
    text = function(_, txt)
        guiLog.texts[#guiLog.texts + 1] = txt
        if type(txt) == "string" and txt:find("Contact ", 1, true) then
            guiLog.rowCount = guiLog.rowCount + 1
        end
    end,
    isMouseOver = function() return mouseState.hover end,
    containerPos = function() return { x = nextContainerPos.x, y = nextContainerPos.y } end,
    containerSize = function() return { x = nextContainerSize.x, y = nextContainerSize.y } end,
})

-- Load real HUD modules
local E = require("UI.HmGui.Styles.EdgeStyle")
local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")
local UIMouse = require("Input.UIMouse")
local TargetsPanel = require("UI.HmGui.Views.Gameplay.TargetsPanel")
local AckAlertsPanel = require("UI.HmGui.Views.Gameplay.AckAlertsPanel")
local OverviewPanel = require("UI.HmGui.Views.Gameplay.OverviewPanel")
local ActionBarPanel = require("UI.HmGui.Views.Gameplay.ActionBarPanel")
local MenuBarPanel = require("UI.HmGui.Views.Gameplay.MenuBarPanel")
local MessageLogPanel = require("UI.HmGui.Views.Gameplay.MessageLogPanel")
local UIJuice = require("UI.HmGui.Components.Hud.UIJuice")

---@class (exact) MockHudGame
---@field playerShip { id: integer, isValid: fun(): boolean, get: fun(): nil }
---@field docked boolean
---@field hudHidden boolean
---@field mapMode integer
---@field pauseMenuOpen boolean
---@field drawerTab string|nil
---@field overviewShown boolean
---@field messageLog { at: number, text: string }[]
---@field messageLogVersion integer
---@field isTravelGame fun(): boolean
---@field overviewAvailable fun(): boolean
---@field overviewShowing fun(): boolean
---@field confirmationShowing fun(): boolean
---@field targetList fun(): { entity: { id: integer, isValid: fun(): boolean, get: fun(): nil }, name: string, kind: string, faction: integer, attack: boolean }[]
---@field maxTargets fun(): integer
---@field isActiveTarget fun(): boolean
---@field isHostileFaction fun(): boolean
---@field isTarget fun(): boolean
---@field actionSlot fun(self: MockHudGame, i: integer): ActionSlotState|nil
---@field toggleWindow fun()
---@field setOverview fun()
---@field setMapMode fun()

---@param docked boolean
---@return MockHudGame
local function makeGame(docked)
    local shipEntity = { id = 999, isValid = function() return true end, get = function() return nil end }
    local targetEntry = {
        entity = { id = 101, isValid = function() return true end, get = function() return nil end },
        name = "Corsair Scout",
        kind = "ship",
        faction = 2,
        attack = false,
    }
    return {
        playerShip = shipEntity,
        docked = docked,
        hudHidden = false,
        mapMode = 0,
        pauseMenuOpen = false,
        drawerTab = nil,
        overviewShown = true,
        messageLog = {
            { at = 12, text = "System scan complete." },
            { at = 25, text = "Target locked." },
        },
        messageLogVersion = 1,
        isTravelGame = function() return true end,
        overviewAvailable = function() return true end,
        overviewShowing = function() return true end,
        confirmationShowing = function() return false end,
        targetList = function() return { targetEntry } end,
        maxTargets = function() return 4 end,
        isActiveTarget = function() return true end,
        isHostileFaction = function() return false end,
        isTarget = function() return false end,
        ---@param i integer
        ---@return ActionSlotState|nil
        actionSlot = function(_, i)
            if i <= actionBarSlotsCount then
                return {
                    ref = "m:" .. tostring(i), name = "Mod " .. tostring(i), kind = "module", icon = "module",
                    ready = true, active = false, progress = 0, remaining = 0,
                }
            end
            return nil
        end,
        toggleWindow = function() end,
        setOverview = function() end,
        setMapMode = function() end,
    }
end

local VIEWPORTS = {
    { name = "1280x720@1.0x", w = 1280, h = 720, scale = 1.0 },
    { name = "1440x900@1.0x", w = 1440, h = 900, scale = 1.0 },
    { name = "1920x1080@1.0x", w = 1920, h = 1080, scale = 1.0 },
    { name = "1920x1080@1.25x", w = 1920, h = 1080, scale = 1.25 },
}

-- 1. HudLanes coordinate conversion & reset tests
test("HudLanes coordinate conversions and beginFrame reset", function()
    setViewport(1920, 1080, 1.25)
    local s = E.hudScale()
    checkNear(s, 1.25, 1e-6, "hudScale at 1920x1080 1.25x")
    checkNear(HudLanes.toWindowPx(100, s), 125, 1e-6, "toWindowPx")
    checkNear(HudLanes.toDesignPx(125, s), 100, 1e-6, "toDesignPx")
    checkNear(HudLanes.fromBottomWindowY(22, s, 1080), 1080 - 27.5, 1e-6, "fromBottomWindowY")
    checkNear(HudLanes.toBottomDesignPx(1080 - 27.5, s, 1080), 22, 1e-6, "toBottomDesignPx")

    HudLanes.beginFrame()
    check(HudLanes.topCenterBottom() == nil, "topCenterBottom nil after beginFrame")
    check(HudLanes.topRightBottom() == nil, "topRightBottom nil after beginFrame")
    check(HudLanes.bottomRightTop() == nil, "bottomRightTop nil after beginFrame")
    local bl, br = HudLanes.bottomCenterBounds()
    check(bl == nil and br == nil, "bottomCenterBounds nil after beginFrame")
    check(HudLanes.bottomLeftTop() == nil, "bottomLeftTop nil after beginFrame")
end)

-- 2. Top-center stack across viewport matrix (first-frame and steady-state)
for _, vp in ipairs(VIEWPORTS) do
    for _, firstFrame in ipairs({ true, false }) do
        local mode = firstFrame and "frame1" or "measured"
        test(string.format("Top-center zero overlap [%s %s]", vp.name, mode), function()
            setViewport(vp.w, vp.h, vp.scale)
            local s = E.hudScale()
            HeadlessEnv.setGlobal("Meridian", makeGame(false))
            resetGuiLog()
            HudLanes.beginFrame()

            -- 1) cameraLabel at y=30
            local camLabelH = math.ceil(E.effectiveSize(20, s) * 1.3)
            local cameraBottom = HudLanes.toWindowPx(30 + camLabelH, s)
            HudLanes.reserveTopCenter(cameraBottom)

            -- 2) TargetsPanel
            if firstFrame then
                nextContainerPos = { x = 0, y = 0 }
                nextContainerSize = { x = 0, y = 0 }
            else
                local expectedTop = HudLanes.toWindowPx(HudLanes.topCenterNextY(22, 8, s), s)
                nextContainerPos = { x = vp.w * 0.4, y = expectedTop }
                nextContainerSize = { x = 236 * s, y = (E.fitWidth(54, s) + 20) * s }
            end
            TargetsPanel.render()
            local targetsTopPx = HudLanes.toWindowPx(guiLog.padEx[1].t, s)
            local targetsBottomPx = HudLanes.topCenterBottom()
            check(targetsBottomPx ~= nil, "TargetsPanel must reserve top-center")
            ---@cast targetsBottomPx number
            check(targetsTopPx > cameraBottom, string.format("TargetsPanel top (%.1f) must be below cameraLabel bottom (%.1f)", targetsTopPx, cameraBottom))
            check(targetsBottomPx > targetsTopPx, "TargetsPanel bottom must be below its top")

            -- 3) AckAlertsPanel
            AckAlertsPanel.clear()
            AckAlertsPanel.pushItems("LOOT COLLECTED", { { id = 1, units = 5, name = "Titanium" } })
            local padBeforeAlerts = #guiLog.padEx
            if firstFrame then
                nextContainerPos = { x = 0, y = 0 }
                nextContainerSize = { x = 0, y = 0 }
            else
                local expectedTop = HudLanes.toWindowPx(HudLanes.topCenterNextY(22, 10, s), s)
                nextContainerPos = { x = vp.w * 0.4, y = expectedTop }
                nextContainerSize = { x = 380 * s, y = 96 * s }
            end
            AckAlertsPanel.render()
            local alertsTopPx = HudLanes.toWindowPx(guiLog.padEx[padBeforeAlerts + 1].t, s)
            local alertsBottomPx = HudLanes.topCenterBottom()
            check(alertsBottomPx ~= nil, "AckAlertsPanel must reserve top-center")
            ---@cast alertsBottomPx number
            check(alertsTopPx > targetsBottomPx, string.format("AckAlertsPanel top (%.1f) must be below TargetsPanel bottom (%.1f)", alertsTopPx, targetsBottomPx))
            check(alertsBottomPx > alertsTopPx, "AckAlertsPanel bottom must be below its top")

            -- 4) UIJuice banner
            UIJuice.banner("MILESTONE", "Sector charted", "info", 3.0)
            local layersBefore = #guiLog.layers
            UIJuice.renderBanners(0.25, s, vp.w)
            check(#guiLog.layers > layersBefore, "UIJuice banner must render")
            local bannerTopPx = guiLog.layers[layersBefore + 1].y
            check(bannerTopPx >= alertsBottomPx + 4, string.format("UIJuice banner top (%.1f) must sit below AckAlertsPanel bottom (%.1f)", bannerTopPx, alertsBottomPx))
            -- Drain active banner so next iteration starts clean
            UIJuice.renderBanners(5.0, s, vp.w)
        end)
    end
end

-- 3. Docked AckAlertsPanel & MessageLogPanel layout preservation
test("Docked layouts preserved for AckAlertsPanel and MessageLogPanel", function()
    setViewport(1920, 1080, 1.0)
    HeadlessEnv.setGlobal("Meridian", makeGame(true))
    resetGuiLog()
    HudLanes.beginFrame()
    HudLanes.reserveTopCenter(250)
    HudLanes.reserveBottomLeft(900)

    AckAlertsPanel.clear()
    AckAlertsPanel.pushItems("DOCKED LOOT", { { id = 1, units = 2, name = "Ore" } })
    AckAlertsPanel.render()
    check(guiLog.padEx[1].t == 146, "AckAlertsPanel docked top pad must remain 146")

    local padBeforeLog = #guiLog.padEx
    MessageLogPanel.shown = true
    MessageLogPanel.render()
    check(guiLog.padEx[padBeforeLog + 1].b == 20, "MessageLogPanel docked bottom pad must remain 20")
end)

-- 4. Right-edge stack across viewport matrix (TargetSensorPanel T3+ -> OverviewPanel -> UIJuice.renderGains)
for _, vp in ipairs(VIEWPORTS) do
    test(string.format("Right-edge zero overlap with T3+ TargetSensorPanel [%s]", vp.name), function()
        setViewport(vp.w, vp.h, vp.scale)
        local s = E.hudScale()
        HeadlessEnv.setGlobal("Meridian", makeGame(false))
        resetGuiLog()
        HudLanes.beginFrame()

        -- Simulate T3+ TargetSensorPanel (hologram + telemetry = 400 design px + 28 bottom pad)
        local sensorTopPx = HudLanes.fromBottomWindowY(28 + 400, s, vp.h)
        HudLanes.reserveBottomRight(sensorTopPx)

        -- Render OverviewPanel (20 contacts available)
        nextContainerPos = { x = 0, y = 0 }
        nextContainerSize = { x = 0, y = 0 }
        OverviewPanel.render()

        local overviewBottomPx = HudLanes.topRightBottom()
        check(overviewBottomPx ~= nil, "OverviewPanel must reserve topRightBottom")
        ---@cast overviewBottomPx number
        check(guiLog.rowCount >= 4, string.format("OverviewPanel must keep at least 4 visible rows (got %d)", guiLog.rowCount))
        check(overviewBottomPx < sensorTopPx, string.format("OverviewPanel bottom (%.1f) must be above TargetSensorPanel top (%.1f)", overviewBottomPx, sensorTopPx))

        -- Verify OverviewPanel shrinks rows at 1920x1080@1.25x compared to full 16
        if vp.scale == 1.25 then
            check(guiLog.rowCount < 16, string.format("OverviewPanel should reduce rows below 16 at 1.25x with T3+ sensor (got %d)", guiLog.rowCount))
        end

        -- Verify UIJuice.renderGains respects both OverviewPanel bottom and TargetSensorPanel top
        UIJuice.gain("credits", { amount = 500, unit = "Cr", label = "Bounty", note = "CREDITS" })
        UIJuice.gain("cargo", { amount = 12, unit = "u", label = "Titanium", note = "CARGO" })
        local layersBefore = #guiLog.layers
        UIJuice.renderGains(0.25, s, vp.w, vp.h)
        local cardH = math.floor(58 * s + 0.5)
        for i = layersBefore + 1, #guiLog.layers do
            local gy = guiLog.layers[i].y
            check(gy >= overviewBottomPx, string.format("Gain card top (%.1f) must not overlap OverviewPanel bottom (%.1f)", gy, overviewBottomPx))
            check(gy + cardH <= sensorTopPx, string.format("Gain card bottom (%.1f) must not overlap TargetSensorPanel top (%.1f)", gy + cardH, sensorTopPx))
        end
        -- Drain gains so next viewport starts clean
        UIJuice.renderGains(10.0, s, vp.w, vp.h)
    end)
end

-- 5. Bottom-edge stack across viewport matrix (6-slot, 3-gun ActionBarPanel -> MenuBarPanel -> MessageLogPanel)
for _, vp in ipairs(VIEWPORTS) do
    for _, firstFrame in ipairs({ true, false }) do
        local mode = firstFrame and "frame1" or "measured"
        test(string.format("Bottom-edge zero overlap 6-slot 3-gun [%s %s]", vp.name, mode), function()
            setViewport(vp.w, vp.h, vp.scale)
            local s = E.hudScale()
            actionBarSlotsCount = 6
            weaponsMountCount = 3
            HeadlessEnv.setGlobal("Meridian", makeGame(false))
            resetGuiLog()
            HudLanes.beginFrame()

            -- 1) ActionBarPanel
            local estBarW = ActionBarPanel.estimateWidth(6, 3)
            check(estBarW == 500, "6-slot 3-gun ActionBarPanel width must be 500 design px")
            if firstFrame then
                nextContainerPos = { x = 0, y = 0 }
                nextContainerSize = { x = 0, y = 0 }
            else
                local barPx = HudLanes.toWindowPx(estBarW, s)
                nextContainerPos = { x = (vp.w - barPx) * 0.5, y = vp.h - HudLanes.toWindowPx(22 + 48, s) }
                nextContainerSize = { x = barPx, y = HudLanes.toWindowPx(48, s) }
            end
            ActionBarPanel.render()
            local actionLeft, actionRight = HudLanes.bottomCenterBounds()
            check(actionLeft ~= nil and actionRight ~= nil, "ActionBarPanel must publish bottomCenterBounds")
            ---@cast actionLeft number
            ---@cast actionRight number
            checkNear(actionRight - actionLeft, HudLanes.toWindowPx(500, s), 1.0, "ActionBarPanel span")

            -- 2) MenuBarPanel
            local maxW = HudLanes.bottomLeftMaxWidth(MenuBarPanel.LEFT, MenuBarPanel.ACTION_BAR_GAP, s, vp.w)
            ---@type { key: string, label: string, active: boolean, fn: fun() }[]
            local sampleItems = {
                { key = "I", label = "Inventory", active = false, fn = function() end },
                { key = "U", label = "Ship", active = false, fn = function() end },
                { key = "Y", label = "Standings", active = false, fn = function() end },
                { key = "K", label = "Career", active = false, fn = function() end },
                { key = "P", label = "Holdings", active = false, fn = function() end },
                { key = "B", label = "Academy", active = false, fn = function() end },
                { key = "R", label = "Overview", active = false, fn = function() end },
                { key = "M", label = "Map", active = false, fn = function() end },
                { key = "L", label = "Log", active = false, fn = function() end },
            }
            local rows, _, maxRowW = MenuBarPanel.layoutRows(sampleItems, maxW, s)
            check(vp.w > 1440 or #rows >= 2, string.format("MenuBarPanel must wrap into 2+ rows at %s (got %d)", vp.name, #rows))
            local menuRightPx = HudLanes.toWindowPx(MenuBarPanel.LEFT + maxRowW, s)
            check(menuRightPx < actionLeft, string.format("MenuBarPanel right (%.1f) must be left of ActionBarPanel left (%.1f)", menuRightPx, actionLeft))

            local rowH = math.max(MenuBarPanel.HEIGHT, math.ceil(E.effectiveSize(E.type.caption, s) * 1.25))
            local menuH = #rows * rowH + (#rows - 1) * MenuBarPanel.ROW_GAP
            if firstFrame then
                nextContainerPos = { x = 0, y = 0 }
                nextContainerSize = { x = 0, y = 0 }
            else
                nextContainerPos = { x = HudLanes.toWindowPx(MenuBarPanel.LEFT, s), y = HudLanes.fromBottomWindowY(MenuBarPanel.BOTTOM + menuH, s, vp.h) }
                nextContainerSize = { x = HudLanes.toWindowPx(maxRowW, s), y = HudLanes.toWindowPx(menuH, s) }
            end
            MenuBarPanel.render()
            local menuTopPx = HudLanes.bottomLeftTop()
            check(menuTopPx ~= nil, "MenuBarPanel must reserve bottomLeftTop")
            ---@cast menuTopPx number

            -- 3) MessageLogPanel
            local padBeforeLog = #guiLog.padEx
            MessageLogPanel.shown = true
            MessageLogPanel.render()
            local logBottomDesign = guiLog.padEx[padBeforeLog + 1].b
            local logBottomPx = HudLanes.fromBottomWindowY(logBottomDesign, s, vp.h)
            check(logBottomPx < menuTopPx, string.format("MessageLogPanel bottom (%.1f) must sit above MenuBarPanel top (%.1f)", logBottomPx, menuTopPx))
            check(MessageLogPanel.top() < logBottomPx, "MessageLogPanel.top() must be above its bottom")
        end)
    end
end

-- 6. MenuBarPanel remains single-row when ActionBarPanel is small and space is ample
test("MenuBarPanel stays single-row when horizontal budget is ample", function()
    setViewport(1920, 1080, 1.0)
    local s = E.hudScale()
    HudLanes.beginFrame()
    -- Small 2-slot, 1-gun action bar (~238px centered -> left edge at 841)
    HudLanes.reserveBottomCenter(841, 1079)
    local maxW = HudLanes.bottomLeftMaxWidth(MenuBarPanel.LEFT, MenuBarPanel.ACTION_BAR_GAP, s, 1920)
    ---@type { key: string, label: string, active: boolean, fn: fun() }[]
    local sampleItems = {
        { key = "I", label = "Inventory", active = false, fn = function() end },
        { key = "U", label = "Ship", active = false, fn = function() end },
        { key = "Y", label = "Standings", active = false, fn = function() end },
        { key = "K", label = "Career", active = false, fn = function() end },
        { key = "P", label = "Holdings", active = false, fn = function() end },
        { key = "B", label = "Academy", active = false, fn = function() end },
        { key = "R", label = "Overview", active = false, fn = function() end },
        { key = "M", label = "Map", active = false, fn = function() end },
        { key = "L", label = "Log", active = false, fn = function() end },
    }
    local rows = MenuBarPanel.layoutRows(sampleItems, maxW, s)
    check(#rows == 1, string.format("MenuBarPanel should stay 1 row when space is ample (got %d)", #rows))
end)

-- 7. Hit-testing / UIMouse.claim preservation
test("UIMouse.claim preserved on hovered flight panels", function()
    setViewport(1920, 1080, 1.0)
    HeadlessEnv.setGlobal("Meridian", makeGame(false))
    mouseState.hover = true

    local panels = {
        { name = "ActionBarPanel", fn = function() ActionBarPanel.render() end },
        { name = "MenuBarPanel", fn = function() MenuBarPanel.render() end },
        { name = "TargetsPanel", fn = function() TargetsPanel.render() end },
        { name = "AckAlertsPanel", fn = function()
            AckAlertsPanel.clear()
            AckAlertsPanel.pushItems("LOOT", { { id = 1, units = 1, name = "Ore" } })
            AckAlertsPanel.render()
        end },
        { name = "OverviewPanel", fn = function() OverviewPanel.render() end },
    }
    for _, p in ipairs(panels) do
        HudLanes.beginFrame()
        UIMouse.beginFrame()
        p.fn()
        UIMouse.endFrame()
        check(UIMouse.overPanel == true, p.name .. " must claim mouse when hovered")
    end
    mouseState.hover = false
end)

-- 8. The credits and supplies, bottom right
test("ResourcesPanel shows what is aboard and gives way beside a wide action bar", function()
    setViewport(1920, 1080, 1.0)
    local ResourcesPanel = require("UI.HmGui.Views.Gameplay.ResourcesPanel")
    ---@param readouts ResourceReadout[]
    ---@return string
    local function said(readouts)
        ---@type string[]
        local out = {}
        for i, r in ipairs(readouts) do out[i] = (r.label or "") .. "=" .. r.value end
        return table.concat(out, ";")
    end
    aboard, holdUsed = {}, 0
    check(said(ResourcesPanel.collect()) == "=12,450;Cargo=0 / 1,200;Warp cells=none", "an empty ship: " .. said(ResourcesPanel.collect()))
    aboard, holdUsed = { [1] = 6, [2] = 2 }, 1200
    local all = ResourcesPanel.collect()
    check(said(all) == "=12,450;Cargo full=1,200 / 1,200;Warp cells=6;Shield cartridges=2", "a full ship: " .. said(all))
    check(#ResourcesPanel.fit(all, 2000, 1) == 4, "with room it shows them all")
    local few = ResourcesPanel.fit(all, 240, 1)
    check(#few >= 1 and #few < 4 and few[1] == all[1], "without room the credits stay")
    check(#ResourcesPanel.fit(all, 0, 1) == 0, "with no room at all it shows none")
end)

test("Panels in the bottom right sit above the line along the foot", function()
    setViewport(1920, 1080, 1.25)
    HudLanes.beginFrame()
    checkNear(HudLanes.bottomRightNextBottom(28, 14, 1.25), 28, 1e-6, "nothing reserved")
    HudLanes.reserveBottomRight(HudLanes.fromBottomWindowY(49, 1.25, 1080))
    checkNear(HudLanes.bottomRightNextBottom(28, 14, 1.25), 63, 1e-6, "above the line")
end)

print(string.format("test-hud-lanes: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
