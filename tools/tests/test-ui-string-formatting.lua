--[[----------------------------------------------------------------------------
  test-ui-string-formatting: headless regression test for player-facing UI
  strings and formatting:
    1. ControlsHelp key names (KeyboardKey0..9 -> "0".."9", non-digit Key
       names preserved) and GROUP_ORDER ("Combat" after "Flight", above "Debug")
    2. WindowsPanel.resolveStationName (live dock lookup, remote systemId:index
       via StationNames.forStation, nil/malformed/nil-galaxy fallback)
    3. Hail range distance formatting with Units.toM + SensorText.distance and
       MissionsAndLaw hailTarget / demandCargo notifications
    4. SaveAndLifecycle plain-English GameFlow.Phase messages
    5. Credits placeholder removal and empty-group skipping
    6. Plain-English error fallbacks in DebugAndFleet, StationTabs/Shared, and
       StationTabs/Factions (no raw "no" or "nil")

  Usage:
      luajit tools/tests/test-ui-string-formatting.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-ui%-string%-formatting%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })

local passed = 0
local failed = 0

---@param name string
---@param cond boolean
---@param detail? string
local function check(name, cond, detail)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(string.format("FAIL: %s%s\n", name, detail and (" (" .. tostring(detail) .. ")") or ""))
    end
end

---@param relPath string
---@return string
local function readFile(relPath)
    local path = repoRoot .. "/" .. relPath
    local f = assert(io.open(path, "r"), "unable to open " .. path)
    local text = f:read("*a")
    f:close()
    return text
end

--------------------------------------------------------------------------------
-- 1. ControlsHelp: key names and group order
--------------------------------------------------------------------------------
do
    ---@type table<string, integer>
    local buttonTable = {}
    local metaButton = readFile("engine/lib/phx/script/meta/Button.lua")
    for line in metaButton:gmatch("[^\n]+") do
        local k, v = line:match("([%w_]+)%s*=%s*(%d+)")
        if k and v then
            local num = tonumber(v)
            if num then buttonTable[k] = math.floor(num) end
        end
    end
    -- Synthetic non-digit Key enum name to verify edge case
    buttonTable.KeyboardKeyPause = 9999
    HeadlessEnv.setGlobal("Button", buttonTable)

    HeadlessEnv.setGlobal("Enums", {
        ControlCategory = {
            Digital = 1,
            Analog = 2,
        },
        ControlType = {
            Single = 1,
            Pair = 2,
            Combo = 3,
            GamepadAxis = 4,
            MouseX = 5,
            MouseDX = 6,
            MouseY = 7,
            MouseDY = 8,
            MouseWheel = 9,
        },
        DeviceType = {
            Keyboard = 1,
            Mouse = 2,
            Gamepad = 3,
        },
    })

    HeadlessEnv.setPreload("Input.BindingConflicts", function()
        return {
            clashingActions = function() return {} end,
        }
    end)
    HeadlessEnv.setPreload("Input.ActionBindings.AppActions", function()
        local ActionBindingMod = require("Input.ActionBinding")
        local ControlMod = require("Input.Control")
        return {
            Escape = ActionBindingMod({
                label = "Pause menu", group = "General",
                keyboard = { ControlMod.Single(buttonTable.KeyboardEscape) },
            }),
            Pause = ActionBindingMod({
                label = "Pause", group = "General",
                keyboard = { ControlMod.Single(buttonTable.KeyboardPause) },
            }),
            ToggleHUD = ActionBindingMod({
                label = "Toggle HUD", group = "General",
                keyboard = { ControlMod.Single(buttonTable.KeyboardF9) },
            }),
            Screenshot = ActionBindingMod({
                label = "Screenshot", group = "General",
                keyboard = { ControlMod.Single(buttonTable.KeyboardF12) },
            }),
            ToggleWireframe = ActionBindingMod({
                label = "Physics wireframes", group = "Debug",
                keyboard = { ControlMod.Single(buttonTable.KeyboardF11) },
            }),
        }
    end)

    local ActionBinding = require("Input.ActionBinding")
    local Control = require("Input.Control")
    local GeneralActions = require("Input.ActionBindings.GeneralActions")
    local ControlsHelp = require("Input.ControlsHelp")

    local moduleBindings = {
        GeneralActions.Module1,
        GeneralActions.Module2,
        GeneralActions.Module3,
        GeneralActions.Module4,
        GeneralActions.Module5,
        GeneralActions.Module6,
        GeneralActions.Module7,
        GeneralActions.Module8,
    }
    for i, binding in ipairs(moduleBindings) do
        local keyLabel = ControlsHelp.keyOf(binding)
        check(
            "ControlsHelp.keyOf(Module" .. i .. ") strips Key prefix",
            keyLabel == tostring(i),
            "got=" .. tostring(keyLabel)
        )
    end

    ---@type ActionBinding
    local zeroBinding = ActionBinding({
        keyboard = { Control.Single(buttonTable.KeyboardKey0) },
    })
    local zeroLabel = ControlsHelp.keyOf(zeroBinding)
    check("ControlsHelp.keyOf(KeyboardKey0) returns '0'", zeroLabel == "0", "got=" .. tostring(zeroLabel))

    ---@type ActionBinding
    local nonDigitBinding = ActionBinding({
        keyboard = { Control.Single(buttonTable.KeyboardKeyPause) },
    })
    local nonDigitKeyLabel = ControlsHelp.keyOf(nonDigitBinding)
    check(
        "ControlsHelp preserves non-digit Key-prefixed enum names",
        nonDigitKeyLabel == "Key pause",
        "got=" .. tostring(nonDigitKeyLabel)
    )

    local groups = ControlsHelp.groups()
    ---@type table<string, integer>
    local indexByTitle = {}
    for idx, g in ipairs(groups) do
        indexByTitle[g.title] = idx
    end
    check("ControlsHelp.groups includes Flight", indexByTitle["Flight"] ~= nil)
    check("ControlsHelp.groups includes Combat", indexByTitle["Combat"] ~= nil)
    check("ControlsHelp.groups includes Debug", indexByTitle["Debug"] ~= nil)
    if indexByTitle["Flight"] and indexByTitle["Combat"] and indexByTitle["Debug"] then
        check(
            "Combat sorts immediately after Flight",
            indexByTitle["Combat"] == indexByTitle["Flight"] + 1,
            string.format("Flight=%d Combat=%d", indexByTitle["Flight"], indexByTitle["Combat"])
        )
        check(
            "Combat sorts above Debug",
            indexByTitle["Combat"] < indexByTitle["Debug"],
            string.format("Combat=%d Debug=%d", indexByTitle["Combat"], indexByTitle["Debug"])
        )
    end
end

--------------------------------------------------------------------------------
-- 2. WindowsPanel.resolveStationName
--------------------------------------------------------------------------------
do
    local stubModules = {
        "UI.HmGui.Views.Gameplay.ItemActions",
        "UI.HmGui.Components.Motion",
        "Input.UIMouse",
        "Shared.Audio.Sfx",
        "UI.HmGui.Styles.EdgeStyle",
        "Modules.Economy.Managers.PlayerCargo",
        "Modules.Economy.Managers.PlayerWallet",
        "Modules.Economy.Managers.PlayerStations",
        "Modules.Economy.Managers.PlayerForces",
        "Modules.Constructs.Managers.PlayerFleet",
        "Modules.NPC.Reputation",
        "Modules.NPC.Factions",
        "Modules.Core.Components",
        "Modules.Constructs.Components",
        "Modules.Progression.ProfessionTracks",
        "UI.HmGui.Components.Hud.ItemTooltip",
        "Shared.Definitions.ItemTiers",
        "UI.HmGui.Components.ScrollBar",
    }
    for _, modName in ipairs(stubModules) do
        if not package.loaded[modName] then
            HeadlessEnv.setPreload(modName, function()
                if modName == "UI.HmGui.Styles.EdgeStyle" then
                    return { color = {} }
                end
                return {}
            end)
        end
    end

    local StationNames = require("Shared.Generation.StationNames")
    local WindowsPanel = require("UI.HmGui.Views.Gameplay.WindowsPanel")

    local remoteSystem = { id = 3, name = "Aurelia", seed = 424242 }
    ---@cast remoteSystem GalaxySystem
    local expectedRemote = StationNames.forStation(remoteSystem, 2, { fallbackSeed = 99 })

    local fakeGame = {
        seed = 99,
        npcs = {
            places = {
                docks = {
                    { key = "1:2", label = "Meridian Free Port" },
                },
            },
        },
        galaxy = {
            systems = {
                [1] = { id = 1, name = "Solis", seed = 11111 },
                [3] = remoteSystem,
            },
        },
    }
    ---@cast fakeGame Meridian

    local liveName = WindowsPanel.resolveStationName(fakeGame, "1:2")
    check("resolveStationName prefers live dock label", liveName == "Meridian Free Port", "got=" .. tostring(liveName))

    local remoteName = WindowsPanel.resolveStationName(fakeGame, "3:2")
    check(
        "resolveStationName resolves remote systemId:index via StationNames.forStation",
        remoteName == expectedRemote and remoteName ~= "3:2",
        "got=" .. tostring(remoteName) .. " expected=" .. tostring(expectedRemote)
    )

    check(
        "resolveStationName falls back on nil stationKey",
        WindowsPanel.resolveStationName(fakeGame, nil) == "Unknown station"
    )
    check(
        "resolveStationName falls back on empty stationKey",
        WindowsPanel.resolveStationName(fakeGame, "") == "Unknown station"
    )
    check(
        "resolveStationName falls back on unparseable stationKey",
        WindowsPanel.resolveStationName(fakeGame, "bad-key") == "Unknown station"
    )
    check(
        "resolveStationName falls back on zero station index",
        WindowsPanel.resolveStationName(fakeGame, "3:0") == "Unknown station"
    )
    local noGalaxyGame = { seed = 99 }
    ---@cast noGalaxyGame Meridian
    check(
        "resolveStationName falls back safely when game.galaxy is nil",
        WindowsPanel.resolveStationName(noGalaxyGame, "3:2") == "Unknown station"
    )
    check(
        "resolveStationName falls back safely when game is nil",
        WindowsPanel.resolveStationName(nil, "3:2") == "Unknown station"
    )
end

--------------------------------------------------------------------------------
-- 3. Hail range formatting (Units.toM + SensorText.distance + MissionsAndLaw)
--------------------------------------------------------------------------------
do
    local Units = require("Shared.Units")
    local SensorText = require("Modules.Sensors.SensorText")

    local hailRange = Config.game.piracy.hailRange
    local formattedHail = SensorText.distance(Units.toM(hailRange))
    check(
        "SensorText.distance(Units.toM(cfg.hailRange)) formats 60 km with units",
        formattedHail == "60 km",
        "got=" .. tostring(formattedHail)
    )
    check(
        "raw hailRange without Units.toM would be wrong (sanity guard)",
        SensorText.distance(hailRange) == "6 m",
        "got=" .. tostring(SensorText.distance(hailRange))
    )

    -- Exercise MissionsAndLaw:hailTarget (station & ship) and demandCargo
    local attachMissionsAndLaw = require("States.App.Meridian.MissionsAndLaw")
    local FakeMeridian = {}
    ---@cast FakeMeridian Meridian
    local missionDeps = {
        Comms = {},
        Factions = {},
        Reputation = {},
        Wanted = {},
        BountyBoard = {},
    }
    ---@cast missionDeps MeridianDeps
    attachMissionsAndLaw(FakeMeridian, missionDeps)

    ---@type string[]
    local notices = {}
    local farTarget = { isValid = function() return true end }
    local state = setmetatable({
        docked = nil,
        playerDead = false,
        target = farTarget,
        _mockDock = nil --[[@as { label: string, position: { x: number, y: number, z: number }, radius: number }|nil]],
        npcs = {
            recordOf = function()
                return {
                    label = "Trader Alpha",
                    role = "trader",
                    body = { getPos = function() return { x = 100, y = 0, z = 0 } end },
                }
            end,
        },
        isTravelGame = function() return true end,
        shipPosition = function() return { x = 0, y = 0, z = 0 } end,
        ---@param self { _mockDock: { label: string, position: { x: number, y: number, z: number }, radius: number }|nil }
        ---@return { label: string, position: { x: number, y: number, z: number }, radius: number }|nil
        dockOf = function(self)
            return self._mockDock
        end,
        ---@param _ table<string, unknown>
        ---@param msg string
        notify = function(_, msg)
            notices[#notices + 1] = msg
        end,
    }, { __index = FakeMeridian })
    ---@cast state Meridian

    -- Station hail out of range
    rawset(state, "_mockDock", { label = "Vanguard Dock", position = { x = 100, y = 0, z = 0 }, radius = 1 })
    state:hailTarget(false)
    check(
        "station hail alert includes formatted hail range with units",
        notices[1] == "Too far to hail Vanguard Dock: close to 60 km.",
        "got=" .. tostring(notices[1])
    )

    -- Ship hail out of range
    rawset(state, "_mockDock", nil)
    state:hailTarget(false)
    check(
        "ship hail alert includes formatted hail range with units",
        notices[2] == "Too far to hail Trader Alpha: close to 60 km.",
        "got=" .. tostring(notices[2])
    )

    -- Piracy demandCargo hail out of range
    state:demandCargo()
    check(
        "piracy demandCargo hail alert includes formatted hail range with units",
        notices[3] == "Too far to hail Trader Alpha: close to 60 km.",
        "got=" .. tostring(notices[3])
    )
end

--------------------------------------------------------------------------------
-- 4. SaveAndLifecycle: GameFlow.Phase mapped to plain English
--------------------------------------------------------------------------------
do
    local GameFlow = require("States.App.GameFlow")
    local attachSaveAndLifecycle = require("States.App.Meridian.SaveAndLifecycle")
    local FakeMeridian = {}
    ---@cast FakeMeridian Meridian
    local saveDeps = {
        Phase = GameFlow.Phase,
        SaveGame = { flushAsync = function() end },
    }
    ---@cast saveDeps MeridianDeps
    attachSaveAndLifecycle(FakeMeridian, saveDeps)

    for _, phaseName in pairs(GameFlow.Phase) do
        local flow = GameFlow.new()
        flow.phase = phaseName
        local state = setmetatable({
            playerShip = { isValid = function() return true end },
            playerDead = false,
            flow = flow,
        }, { __index = FakeMeridian })
        ---@cast state Meridian

        if phaseName ~= GameFlow.Phase.InSystem and phaseName ~= GameFlow.Phase.Docked then
            ---@type boolean, string|nil
            local ok, msg = state:saveGame("slot1")
            check(
                "saveGame rejects phase " .. phaseName .. " with plain English",
                ok == false and type(msg) == "string" and not msg:find(phaseName, 1, true) and not msg:find("not now", 1, true),
                "got=" .. tostring(msg)
            )
        end

        if not flow:can(GameFlow.Phase.Loading) then
            ---@type boolean, string|nil
            local ok, msg = state:loadGame("slot1")
            check(
                "loadGame rejects phase " .. phaseName .. " with plain English",
                ok == false and type(msg) == "string" and not msg:find(phaseName, 1, true) and not msg:find("not now", 1, true),
                "got=" .. tostring(msg)
            )
        end
    end

    -- Unknown phase fallback
    local unknownFlow = GameFlow.new()
    unknownFlow.phase = "SomeFuturePhase"
    local unknownState = setmetatable({
        playerShip = { isValid = function() return true end },
        playerDead = false,
        flow = unknownFlow,
    }, { __index = FakeMeridian })
    ---@cast unknownState Meridian
    ---@type boolean, string|nil
    local okUnk, msgUnk = unknownState:saveGame("slot1")
    check(
        "saveGame uses plain fallback for unknown phase",
        okUnk == false and msgUnk == "not available right now",
        "got=" .. tostring(msgUnk)
    )
end

--------------------------------------------------------------------------------
-- 5. Credits: no placeholder contributor and empty groups skipped
--------------------------------------------------------------------------------
do
    dofile(repoRoot .. "/script/Config/Credits.lua")

    local creditsRaw = readFile("script/Config/Credits.lua")
    check("Config/Credits.lua does not contain 'Your Name Here'", creditsRaw:find("Your Name Here", 1, true) == nil)
    check("Config/Credits.lua does not contain 'Pull list from GitHub'", creditsRaw:find("Pull list from GitHub", 1, true) == nil)

    ---@type { [1]: string, [2]: table<string, unknown> }[]
    local formatted = Config.credits:formatted()
    local sawContributorsHeader = false
    local sawMaintainersHeader = false
    for _, entry in ipairs(formatted) do
        local text = entry[1]
        if text:find("CONTRIBUTORS", 1, true) then sawContributorsHeader = true end
        if text:find("MAINTAINERS", 1, true) then sawMaintainersHeader = true end
    end
    check("Config.credits:formatted() omits empty CONTRIBUTORS heading", not sawContributorsHeader)
    check("Config.credits:formatted() keeps populated MAINTAINERS heading", sawMaintainersHeader)

    -- Exercise MainMenu/Credits.lua view rendering with mocked UI globals
    ---@type string[]
    local renderedTexts = {}
    ---@type (fun(ctx: table<string, unknown>))|nil
    local creditsRawFn = nil
    HeadlessEnv.setGlobal("UICore", {
        ---@param tbl { addContent?: fun() }
        ---@return { addContent: fun()? }
        View = function(tbl)
            tbl.addContent = function() end
            return tbl
        end,
    })
    HeadlessEnv.setGlobal("UIComponent", {
        ---@param tbl { y?: number, fn?: fun(ctx: table<string, unknown>) }
        ---@return { y: number?, fn: fun(ctx: table<string, unknown>)? }
        MenuRaw = function(tbl)
            if tbl.y == 180 and tbl.fn then creditsRawFn = tbl.fn end
            return tbl
        end,
        ---@param tbl table<string, unknown>
        ---@return table<string, unknown>
        MenuScreen = function(tbl) return tbl end,
        ---@param tbl table<string, unknown>
        ---@return table<string, unknown>
        MenuPanel = function(tbl) return tbl end,
        ---@param tbl table<string, unknown>
        ---@return table<string, unknown>
        MenuClose = function(tbl) return tbl end,
        ---@param tbl table<string, unknown>
        ---@return table<string, unknown>
        MenuButton = function(tbl) return tbl end,
    })
    HeadlessEnv.setGlobal("AlignHorizontal", { Stretch = 1, Center = 2 })
    HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2 })
    HeadlessEnv.setGlobal("Gui", {
        beginVerticalContainer = function() end,
        beginStackContainer = function() end,
        endContainer = function() end,
        setAlignment = function() end,
        setChildrenAlignment = function() end,
        setMarginEx = function() end,
        setSpacing = function() end,
        setFixedSize = function() end,
        setBackgroundColor = function() end,
        ---@param _ table<string, unknown>
        ---@param s string
        text = function(_, s) renderedTexts[#renderedTexts + 1] = s end,
    })
    HeadlessEnv.setPreload("Render.Cache", function() return { Font = function() return {} end } end)
    HeadlessEnv.setPreload("UI.HmGui.UICore.UIRouter", function() return {} end)
    HeadlessEnv.setPreload("UI.HmGui.Styles.MenuStyle", function()
        return {
            color = { heading = {}, subheading = {}, text = {} },
            fontOf = function() return {} end,
            ---@param s string
            ---@return string
            sentenceCase = function(s) return s:sub(1, 1):upper() .. s:sub(2):lower() end,
        }
    end)

    -- Add an extra empty dynamic group to ensure `others` also skips empties
    rawset(Config.credits, "EMPTY_EXTRA_GROUP", {})
    dofile(repoRoot .. "/script/UI/HmGui/Views/MainMenu/Credits.lua")
    rawset(Config.credits, "EMPTY_EXTRA_GROUP", nil)

    check("MainMenu/Credits.lua registered creditsList renderer", creditsRawFn ~= nil)
    if creditsRawFn then
        creditsRawFn({})
        local renderedAll = table.concat(renderedTexts, "\n")
        check("MainMenu/Credits omits empty Contributors heading", renderedAll:find("Contributors", 1, true) == nil)
        check("MainMenu/Credits omits empty dynamic heading", renderedAll:find("Empty_extra_group", 1, true) == nil)
        check("MainMenu/Credits renders Maintainers heading", renderedAll:find("Maintainers", 1, true) ~= nil)
    end
end

--------------------------------------------------------------------------------
-- 6. Error fallbacks: DebugAndFleet, StationTabs/Shared, StationTabs/Factions
--------------------------------------------------------------------------------
do
    -- 6a. DebugAndFleet: processShipChange, stripShip, decommissionShip with nil reason
    local attachDebugAndFleet = require("States.App.Meridian.DebugAndFleet")
    local FakeMeridian = {}
    ---@cast FakeMeridian Meridian
    local fleetDeps = {
        PlayerFleet = {
            active = function() return nil end,
            setActive = function() return false, nil end,
            strip = function() return 0, nil end,
            decommission = function() return false, nil end,
            record = function() end,
            activeId = -1,
        },
        PlayerFactories = {
            hangar = function() return {} end,
        },
        PhysicsComponents = {},
    }
    ---@cast fleetDeps MeridianDeps
    attachDebugAndFleet(FakeMeridian, fleetDeps)

    ---@type string[]
    local fleetNotices = {}
    local fleetState = setmetatable({
        docked = { key = "1:1", position = { x = 0, y = 0, z = 0 } },
        pendingShipChange = nil --[[@as { ship: { id: integer, name: string } }|nil]],
        ---@param _ table<string, unknown>
        ---@param msg string
        notify = function(_, msg) fleetNotices[#fleetNotices + 1] = msg end,
    }, { __index = FakeMeridian })
    ---@cast fleetState Meridian

    local dummyShip = { id = 1, name = "Viper" }
    ---@cast dummyShip PlayerShip
    fleetState.pendingShipChange = { ship = dummyShip }
    fleetState:processShipChange()
    fleetState:stripShip(dummyShip)
    fleetState:decommissionShip(dummyShip)

    check(
        "DebugAndFleet:processShipChange does not fall back to 'no'",
        fleetNotices[1] ~= nil and not fleetNotices[1]:match(": no$") and fleetNotices[1]:find("Cannot take that ship:", 1, true) == 1,
        "got=" .. tostring(fleetNotices[1])
    )
    check(
        "DebugAndFleet:stripShip does not fall back to 'no'",
        fleetNotices[2] ~= nil and not fleetNotices[2]:match(": no$") and fleetNotices[2]:find("Nothing came off:", 1, true) == 1,
        "got=" .. tostring(fleetNotices[2])
    )
    check(
        "DebugAndFleet:decommissionShip does not fall back to 'no'",
        fleetNotices[3] ~= nil and not fleetNotices[3]:match(": no$") and fleetNotices[3]:find("Cannot break that ship up:", 1, true) == 1,
        "got=" .. tostring(fleetNotices[3])
    )

    -- 6b. StationTabs/Shared: placeOrder with nil result.reason
    ---@type string[]
    local sharedNotices = {}
    HeadlessEnv.setPreload("Modules.Economy.Systems.MarketSystem", function()
        return {
            placeOrder = function() return { filled = 0, resting = nil, reason = nil } end,
        }
    end)
    HeadlessEnv.setPreload("Shared.Definitions.Items", function() return { getDefinition = function() return nil end } end)
    HeadlessEnv.setPreload("UI.HmGui.Components.UIJuice", function() return { gain = function() end } end)
    HeadlessEnv.setPreload("UI.HmGui.Views.Gameplay.StationFrame", function() return {} end)
    HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerFactories", function() return {} end)
    HeadlessEnv.setPreload("Modules.Constructs.Managers.ShipRepairs", function() return {} end)
    HeadlessEnv.setPreload("Modules.Economy.Managers.StationTax", function() return {} end)
    HeadlessEnv.setPreload("Modules.Economy.Managers.StationEquity", function() return {} end)
    HeadlessEnv.setPreload("Modules.Economy.Managers.MarketIntel", function() return {} end)
    HeadlessEnv.setPreload("Modules.Economy.Managers.RoutePlanner", function() return {} end)
    HeadlessEnv.setPreload("UI.HmGui.Components.TextEntry", function() return {} end)

    local Shared = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
    ---@param msg string
    rawset(Shared, "notify", function(msg) sharedNotices[#sharedNotices + 1] = msg end)
    rawset(Shared, "stationKey", function() return "1:1" end)
    local fakeStation = {}
    ---@cast fakeStation Entity
    Shared.placeOrder(fakeStation, "buy", 1, 10, 100)
    check(
        "StationTabs/Shared.placeOrder does not fall back to 'no'",
        sharedNotices[1] ~= nil and sharedNotices[1] ~= "Order refused: no" and sharedNotices[1]:find("Order refused:", 1, true) == 1,
        "got=" .. tostring(sharedNotices[1])
    )

    -- 6c. StationTabs/Factions: verify nil/empty err guards are in place (no raw tostring(err))
    local factionsSrc = readFile("script/UI/HmGui/Views/Gameplay/StationTabs/Factions.lua")
    check(
        "Factions.lua no longer concatenates unguarded tostring(err) on fleet create",
        factionsSrc:find('"Cannot create fleet: " .. tostring(err))', 1, true) ~= nil
            and factionsSrc:find('notify("Cannot create fleet: " .. tostring(err), false)', 1, true) == nil
    )
    check(
        "Factions.lua no longer concatenates unguarded tostring(err) on fleet repair",
        factionsSrc:find('or ("Repair failed: " .. tostring(err))', 1, true) == nil
    )
    check(
        "Factions.lua no longer concatenates unguarded tostring(err) on recruit",
        factionsSrc:find('or ("Cannot recruit: " .. tostring(err))', 1, true) == nil
    )
    check(
        "Factions.lua no longer concatenates unguarded tostring(err) on commission",
        factionsSrc:find('or ("Cannot commission: " .. tostring(err))', 1, true) == nil
    )
end

--------------------------------------------------------------------------------
-- 7. StationFrame.failureText, StationFrame.plural, ShowInfo.roleLabel,
--    Crew ledger casing, and US English copy polish
--------------------------------------------------------------------------------
do
    -- Load real StationFrame with minimal mocked UI dependencies
    rawset(package.loaded, "UI.HmGui.Views.Gameplay.StationFrame", nil)
    rawset(package.preload, "UI.HmGui.Views.Gameplay.StationFrame", nil)
    rawset(package.loaded, "UI.HmGui.Styles.EdgeStyle", nil)
    HeadlessEnv.setGlobal("Color", function(r, g, b, a) return { r = r, g = g, b = b, a = a } end)
    HeadlessEnv.setGlobal("TimeStamp", { Now = function() return { getDifference = function() return 0 end } end })
    HeadlessEnv.setPreload("UI.HmGui.Styles.EdgeStyle", function()
        return {
            color = {
                bg = {}, panel = {}, panelHover = {}, rule = {}, dash = {},
                text = {}, sub = {}, dim = {}, value = {},
                accent = {}, accentHi = {}, gain = {}, warn = {}, error = {},
                bgSolid = {}, pressFill = {}, pressEdge = {},
            },
            alpha = function(c) return c end,
            font = function() return {} end,
            gap = function() end,
            para = function() end,
            rgb = function() return {} end,
        }
    end)
    HeadlessEnv.setPreload("UI.HmGui.Components.Hud.RichText", function() return {} end)

    local StationFrame = require("UI.HmGui.Views.Gameplay.StationFrame")

    -- 7a. StationFrame.failureText
    check(
        "StationFrame.failureText formats non-empty reason",
        StationFrame.failureText("Cannot sign truce", "insufficient credits") == "Cannot sign truce: insufficient credits"
    )
    check(
        "StationFrame.failureText falls back cleanly on nil reason",
        StationFrame.failureText("Cannot sign truce", nil) == "Cannot sign truce. Action unavailable."
    )
    check(
        "StationFrame.failureText falls back cleanly on empty reason",
        StationFrame.failureText("Cannot buy", "") == "Cannot buy. Action unavailable."
    )
    check(
        "StationFrame.failureText falls back cleanly on whitespace-only reason",
        StationFrame.failureText("Cannot fit", "   ") == "Cannot fit. Action unavailable."
    )

    -- Verify zero literal `or "no"` fallbacks remain across all 10 StationTabs
    local stationTabs = {
        "Factions.lua", "Logistics.lua", "Research.lua", "Contracts.lua",
        "Bounties.lua", "Cartographics.lua", "Fitting.lua", "Equity.lua",
        "Industry.lua", "Relief.lua",
    }
    for _, tabFile in ipairs(stationTabs) do
        local src = readFile("script/UI/HmGui/Views/Gameplay/StationTabs/" .. tabFile)
        check(
            tabFile .. " has no literal 'or \"no\"' error fallback",
            src:find('or "no"', 1, true) == nil
        )
    end

    -- 7b. StationFrame.plural
    check("StationFrame.plural(0, 'stack') == '0 stacks'", StationFrame.plural(0, "stack") == "0 stacks")
    check("StationFrame.plural(1, 'stack') == '1 stack'", StationFrame.plural(1, "stack") == "1 stack")
    check("StationFrame.plural(3, 'round') == '3 rounds'", StationFrame.plural(3, "round") == "3 rounds")
    check("StationFrame.plural(1, 'round') == '1 round'", StationFrame.plural(1, "round") == "1 round")
    check("StationFrame.plural(1, 'time') == '1 time'", StationFrame.plural(1, "time") == "1 time")
    check("StationFrame.plural(2, 'shift') == '2 shifts'", StationFrame.plural(2, "shift") == "2 shifts")
    check("StationFrame.plural supports custom plural", StationFrame.plural(2, "entry", "entries") == "2 entries")

    -- 7c. ShowInfo.roleLabel
    rawset(package.loaded, "UI.HmGui.Views.Gameplay.ShowInfo", nil)
    local ShowInfo = require("UI.HmGui.Views.Gameplay.ShowInfo")
    local roleCount = 0
    local npcRoles = Config.game.npc.roles --[[@as table<string, { label?: string }>]]
    for roleKey, roleDef in pairs(npcRoles) do
        roleCount = roleCount + 1
        local got = ShowInfo.roleLabel(roleKey)
        check(
            "ShowInfo.roleLabel('" .. roleKey .. "') matches config label",
            got == roleDef.label,
            "got=" .. tostring(got) .. " expected=" .. tostring(roleDef.label)
        )
    end
    check("Config.game.npc.roles has all 23 roles", roleCount == 23, "got=" .. tostring(roleCount))
    check("ShowInfo.roleLabel('pirateScout') == 'Pirate Scout'", ShowInfo.roleLabel("pirateScout") == "Pirate Scout")
    check("ShowInfo.roleLabel('blockadeRunner') == 'Blockade Runner'", ShowInfo.roleLabel("blockadeRunner") == "Blockade Runner")
    check("ShowInfo.roleLabel('hiredWorker') == 'Station Crew'", ShowInfo.roleLabel("hiredWorker") == "Station Crew")
    check("ShowInfo.roleLabel('lunarOperation') == 'Lunar Extraction'", ShowInfo.roleLabel("lunarOperation") == "Lunar Extraction")
    check("ShowInfo.roleLabel falls back by splitting camelCase", ShowInfo.roleLabel("customScoutShip") == "Custom Scout Ship")

    -- 7d. Crew.lua ledger title casing & Relief.lua specific action prefixes
    local crewSrc = readFile("script/UI/HmGui/Views/Gameplay/StationTabs/Crew.lua")
    check(
        "Crew.lua passes mixed-case unit name and Ledger to StationFrame.titleBar",
        crewSrc:find('selectedUnit.name .. "  ·  Ledger"', 1, true) ~= nil
            and crewSrc:find('selectedUnit.name:upper() .. "  ·  LEDGER"', 1, true) == nil
    )
    local reliefSrc = readFile("script/UI/HmGui/Views/Gameplay/StationTabs/Relief.lua")
    check(
        "Relief.lua uses specific failure prefixes for guns vs convoy",
        reliefSrc:find('"Cannot hire guns"', 1, true) ~= nil
            and reliefSrc:find('"Cannot fund convoy"', 1, true) ~= nil
    )

    -- 7e. SignalTracker stage constant and player copy use US English
    local signalTrackerSrc = readFile("script/Modules/Sensors/SignalTracker.lua")
    check(
        "SignalTracker uses US English ANALYZED stage value",
        signalTrackerSrc:find('Analysed   = "ANALYZED"', 1, true) ~= nil
    )
    check(
        "SignalTracker uses US English in player-facing status strings",
        signalTrackerSrc:find('"Fully analyzed"', 1, true) ~= nil
            and signalTrackerSrc:find('"Analyzing"', 1, true) ~= nil
            and signalTrackerSrc:find('to analyze"', 1, true) ~= nil
    )
end

--------------------------------------------------------------------------------
-- Summary
--------------------------------------------------------------------------------
if failed > 0 then
    io.stderr:write(string.format("test-ui-string-formatting: %d FAILED, %d passed.\n", failed, passed))
    os.exit(1)
end
print(string.format("test-ui-string-formatting: ALL %d CHECKS PASSED.", passed))
