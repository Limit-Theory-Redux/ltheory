--[[----------------------------------------------------------------------------
  test-cargo-hold-units-and-volume-sort: headless regression test verifying
  that cargo hold capacity and row volume displays use m³ across gameplay and
  station UI views, that volume columns sort by (item.volume or item.mass or 0)
  * units (with alphabetical tie-breaking and mass fallback when volume is
  omitted), and that cargo weight telemetry remains in tonnes (t).

  Usage:
      luajit tools/tests/test-cargo-hold-units-and-volume-sort.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-cargo%-hold%-units%-and%-volume%-sort%.lua$")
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

------------------------------------------------------------------------------
-- Minimal engine globals for HmGui views
------------------------------------------------------------------------------

HeadlessEnv.setGlobal("AlignHorizontal", { Left = 1, Center = 2, Right = 3, Stretch = 4 })
HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2, Bottom = 3, Stretch = 4 })
HeadlessEnv.setGlobal("FocusType", { Mouse = 1, Scroll = 2 })
HeadlessEnv.setGlobal("MouseControl", { Left = 1, Right = 2 })
HeadlessEnv.setGlobal("Button", {
    KeyboardDown = 1,
    KeyboardUp = 2,
    KeyboardEnter = 3,
    KeyboardNumpadEnter = 4,
    KeyboardAltLeft = 5,
    KeyboardAltRight = 6,
    KeyboardQ = 7,
    KeyboardE = 8,
    KeyboardW = 9,
    KeyboardS = 10,
    KeyboardA = 11,
    KeyboardD = 12,
    KeyboardTab = 13,
    KeyboardEscape = 14,
})

HeadlessEnv.setGlobal("TimeStamp", {
    Now = function()
        return {
            getElapsed = function() return 10.0 end,
        }
    end,
})

HeadlessEnv.setGlobal("Window", {
    width = function() return 1920 end,
    height = function() return 1080 end,
    size = function() return { x = 1920, y = 1080 } end,
})

HeadlessEnv.setGlobal("ResourceType", { Texture = 1 })
HeadlessEnv.setGlobal("Resource", {
    Exists = function() return false end,
})
HeadlessEnv.setGlobal("Config", {
    game = {
        dispoMin = -1.0,
        dispoMax = 1.0,
        dispoHostileThreshold = -0.35,
        dispoFriendlyThreshold = 0.35,
    },
})

local mockColor = Color
HeadlessEnv.setGlobal("Color", setmetatable({
    ---@param c { r?: number, g?: number, b?: number, a?: number }|nil
    ---@param a? number
    ---@return Color
    from = function(c, a)
        if type(c) == "table" then
            return mockColor(c.r or 1, c.g or 1, c.b or 1, a or c.a or 1)
        end
        return mockColor(1, 1, 1, a or 1)
    end,
}, {
    __call = function(_, r, g, b, a)
        return mockColor(r, g, b, a)
    end,
}))

local mouseLeftPressed = false
local mouseObj = {
    isPressed = function(_, btn)
        return btn == 1 and mouseLeftPressed
    end,
    isDown = function() return false end,
    scroll = function() return { x = 0, y = 0 } end,
    position = function() return { x = 0, y = 0 } end,
}

HeadlessEnv.setGlobal("Input", {
    mouse = function() return mouseObj end,
    isPressed = function() return false end,
    isDown = function() return false end,
})

---@type string[]
local drawnTexts = {}
local hoverIndex = 0
local hoverAtCall = nil

local function resetTexts()
    drawnTexts = {}
    hoverIndex = 0
end

local guiMethods = {
    text = function(_, str)
        drawnTexts[#drawnTexts + 1] = tostring(str)
    end,
    isMouseOver = function()
        hoverIndex = hoverIndex + 1
        if hoverAtCall ~= nil and hoverIndex == hoverAtCall then
            return true
        end
        return false
    end,
    containerPos = function() return { x = 0, y = 0 } end,
    containerSize = function() return { x = 400, y = 600 } end,
    containerMinSize = function() return { x = 400, y = 600 } end,
    containerScale = function() return 1 end,
    updateContainerOffset = function() return { x = 0, y = 0 } end,
    textSize = function(_, s) return { x = #tostring(s) * 8, y = 14 } end,
}

local noop = function() end
HeadlessEnv.setGlobal("Gui", setmetatable(guiMethods, {
    __index = function() return noop end,
}))

---@type { render: fun() }|nil
local pausedContent = nil
HeadlessEnv.setGlobal("UICore", {
    View = function(def)
        local view = def or {}
        ---@param content { render: fun() }
        function view:addContent(content)
            pausedContent = content
        end
        return view
    end,
})

------------------------------------------------------------------------------
-- Mock cargo, wallet, fleet, and UI helper modules
------------------------------------------------------------------------------

local mockCargoRows = {}
local mockUsedVolume = 350
local mockCapacityVolume = 1200
local mockCargoMass = 840
local mockCargoListCalls = 0
---@type { version: integer }|nil
local mockActiveStock = nil

local mockPlayerCargo = {
    getLoad = function() return mockUsedVolume, mockCapacityVolume end,
    getCargoMass = function() return mockCargoMass end,
    get = function() return mockActiveStock end,
    list = function()
        mockCargoListCalls = mockCargoListCalls + 1
        return mockCargoRows
    end,
    weightPenalty = function()
        return {
            mass = mockCargoMass,
            ratio = mockCargoMass / 1800,
            flightMult = 0.90,
            turnMult = 0.88,
            warpSpeedMult = 0.92,
            warpChargeMult = 1.06,
        }
    end,
}

local mockShip = {
    id = "ship_1",
    name = "Vanguard",
    hullId = "hull_m",
    class = "M",
}

local mockHull = {
    id = "hull_m",
    class = "M",
    displayName = "Vanguard",
    stats = { shieldRegen = 4.5, cargoCapacity = 1200 },
}

local mockLoadout = {
    weapons = {},
    modules = {},
    stats = {
        maxShield = 500,
        armor = 200,
        maxHealth = 1000,
        weaponRange = 1.0,
        weaponTracking = 1.0,
        thrust = 1.0,
        turn = 1.0,
        cargoMass = 0,
    },
    getModuleSlots = function() return 0 end,
    getAuxiliarySlots = function() return 0 end,
    getKeystoneSlots = function() return 0 end,
    getWeapon = function() return nil end,
    getModule = function() return nil end,
}

local mockPlayerShip = {
    isValid = function() return true end,
    get = function(_, comp)
        if comp == "Health" then
            return { getCurrentHealth = function() return 900 end, getMaxHealth = function() return 1000 end }
        elseif comp == "Defense" then
            return { getCurrentShield = function() return 400 end, getMaxShield = function() return 500 end }
        elseif comp == "Loadout" then
            return mockLoadout
        end
        return nil
    end,
}

local mockMeridian = {
    playerShip = mockPlayerShip,
    simTime = 3720,
    currentSystemId = 1,
    galaxy = { systems = { [1] = { name = "Sol" } } },
    currentHostility = function() return { name = "Calm" } end,
    harvestStatus = function()
        return {
            kind = "Asteroid",
            source = "Ferrite Vein",
            sourceFrac = 0.65,
            color = { r = 0.2, g = 0.8, b = 0.9, a = 1 },
            left = 42,
            item = "Iron Ore",
            cycle = 0.5,
            gained = 12,
            remaining = 3.0,
        }
    end,
}
HeadlessEnv.setGlobal("Meridian", mockMeridian)

local stubFont = {
    getSize = function(_, s) return { x = 0, y = 0, z = #tostring(s) * 8, w = 14 } end,
}
local stubColor = Color(1, 1, 1, 1)
local stubEdgeColors = setmetatable({}, { __index = function() return stubColor end })
local stubEdgeStyle = {
    MIN_DESIGN_PX = 12,
    MIN_EFFECTIVE_PX = 11,
    type = { caption = 12, label = 12, mono = 12, body = 13, title = 14, value = 15, display = 18 },
    color = stubEdgeColors,
    ---@param c Color
    ---@param a number
    ---@return Color
    alpha = function(c, a) return Color(c.r, c.g, c.b, a) end,
    ---@param t number[]
    ---@param a? number
    ---@return Color
    rgb = function(t, a) return Color(t[1], t[2], t[3], a or 1) end,
    font = function() return stubFont end,
    mono = function() return stubFont end,
    truncate = function(text) return tostring(text or "") end,
    label = function(text) drawnTexts[#drawnTexts + 1] = tostring(text) end,
    cell = function(text) drawnTexts[#drawnTexts + 1] = tostring(text) end,
    para = function(text) drawnTexts[#drawnTexts + 1] = tostring(text or "") end,
    splitRow = function(width, left, right, opts)
        local rightW = opts and opts.rightWidth or 0
        if type(left) == "function" then
            left(math.max(0, width - rightW))
        elseif type(left) == "string" and left ~= "" then
            drawnTexts[#drawnTexts + 1] = left
        end
        if type(right) == "function" then
            right(rightW)
        elseif type(right) == "string" and right ~= "" then
            drawnTexts[#drawnTexts + 1] = right
        end
    end,
    hairline = noop,
    bar = noop,
    frost = noop,
    fade = noop,
    gap = noop,
    keycap = noop,
    screenScale = function() return 1 end,
    hudScale = function() return 1 end,
    fitWidth = function(w) return w end,
    menuItem = function() return false, false end,
    tab = function() return false, false end,
}

HeadlessEnv.setPreload("UI.HmGui.Styles.EdgeStyle", function() return stubEdgeStyle end)
HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerCargo", function() return mockPlayerCargo end)
HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerWallet", function()
    return {
        balance = 12500,
        get = function() return 12500 end,
        format = function(n) return tostring(math.floor((n or 0) + 0.5)) .. " cr" end,
    }
end)
HeadlessEnv.setPreload("Modules.Constructs.Managers.PlayerFleet", function()
    return {
        active = function() return mockShip end,
        hullOf = function() return mockHull end,
        traitOf = function() return nil end,
        describe = function() return "Medium Frigate" end,
        classLine = function() return "Class M" end,
        fittingCount = function() return 0 end,
        list = function() return { mockShip } end,
        byId = function() return mockShip end,
    }
end)
HeadlessEnv.setPreload("Modules.Core.Components", function() return { Health = "Health" } end)
HeadlessEnv.setPreload("Modules.Constructs.Components", function()
    return { Defense = "Defense", Loadout = "Loadout" }
end)
HeadlessEnv.setPreload("UI.HmGui.Views.Gameplay.ItemActions", function() return { open = noop } end)
HeadlessEnv.setPreload("UI.HmGui.Components.Motion", function()
    return {
        appear = function() return 1 end,
        now = function() return 0 end,
        key = function(s) return s end,
        flash = function() return 0 end,
        mix = function(a) return a end,
        hover = function() return 0 end,
        press = function() return 0 end,
        ease = function(_, v) return v or 0 end,
        alpha = function(c) return c end,
    }
end)
HeadlessEnv.setPreload("Input.UIMouse", function() return { claim = noop } end)
HeadlessEnv.setPreload("Shared.Audio.Sfx", function() return { play = noop } end)
HeadlessEnv.setPreload("Input.ControlsHelp", function() return { keyOf = function() return "" end } end)
HeadlessEnv.setPreload("Input.ActionBindings.GeneralActions", function() return {} end)
HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerStations", function() return { list = function() return {} end } end)
HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerForces", function() return { list = function() return {} end } end)
local mockHeldByCalls = 0
local mockPolitiesState = {
    list = {
        { id = "p1", kind = "security", name = "Sol Accord" },
        { id = "p2", kind = "pirate", name = "Red Fang" },
    },
    currentId = 1,
    shareVersion = 1,
    heldCounts = { p1 = 4, p2 = 2 },
    ---@param self { heldCounts: table<string, integer> }
    ---@param pid string
    ---@return integer
    heldBy = function(self, pid)
        mockHeldByCalls = mockHeldByCalls + 1
        return self.heldCounts[pid] or 0
    end,
}

HeadlessEnv.setPreload("Modules.NPC.Reputation", function()
    return {
        get = function() return 0.25 end,
        describe = function() return "neutral" end,
    }
end)
HeadlessEnv.setPreload("Modules.NPC.Factions", function()
    return {
        Security = "security",
        Pirate = "pirate",
        Trader = "trader",
        list = function() return {} end,
        polities = function() return mockPolitiesState end,
        ---@param kind string
        ---@return string
        here = function(kind)
            if mockPolitiesState.currentId == 1 then
                return kind == "security" and "p1" or "p2"
            end
            return kind == "security" and "p1" or "other"
        end,
        archetype = function() return nil end,
        ---@param f string
        ---@return string
        name = function(f) return f end,
    }
end)
HeadlessEnv.setPreload("Modules.Progression.ProfessionTracks", function() return {} end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.ItemTooltip", function()
    return {
        hover = noop,
        linkHeldMouse = function() return false end,
        ---@param item { displayName?: string }|nil
        link = function(item)
            if type(item) == "table" and item.displayName then
                drawnTexts[#drawnTexts + 1] = tostring(item.displayName)
            end
        end,
    }
end)
HeadlessEnv.setPreload("Shared.Definitions.ItemTiers", function()
    return { colorOf = function() return stubColor end, classLabel = function(size) return tostring(size) end }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.ScrollBar", function()
    return {
        anyHovered = function() return false end,
        drag = function() return nil end,
        draw = noop,
        dragging = function() return false end,
        hovered = function() return false end,
    }
end)
HeadlessEnv.setPreload("Render.Cache", function()
    return { Font = function() return stubFont end }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.RichText", function()
    return {
        draw = noop,
        paragraph = function(str) drawnTexts[#drawnTexts + 1] = tostring(str) end,
        text = function(str) drawnTexts[#drawnTexts + 1] = tostring(str) end,
        linkHeldMouse = function() return false end,
    }
end)
HeadlessEnv.setPreload("Modules.Economy.Systems.MarketSystem", function()
    return { quote = function() return nil end }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.TextEntry", function()
    return {
        draw = noop,
        render = function() return "" end,
        focused = function() return false end,
        query = function() return "" end,
        search = noop,
        text = function() return { render = noop } end,
    }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Default.TextView", function()
    return { anyFocused = function() return false end, typing = function() return false end }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.LineIcon", function()
    return setmetatable({ draw = noop }, { __index = function() return noop end })
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.UIJuice", function()
    return { walletDisplay = function(v) return v, nil, nil, nil end }
end)
HeadlessEnv.setPreload("Shared.Registries.WeaponRegistry", function() return { get = function() return nil end } end)
HeadlessEnv.setPreload("Config.Gen.UniverseScaleConfig", function() return { formatDistance = function(_, d) return tostring(d) end } end)

------------------------------------------------------------------------------
-- Assertions helper
------------------------------------------------------------------------------

local passed = 0
local failed = 0

---@param name string
---@param cond boolean|integer|nil
---@param detail? string
local function check(name, cond, detail)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(string.format("FAIL: %s%s\n", name, detail and (" (" .. detail .. ")") or ""))
    end
end

---@param needle string
---@return boolean
local function hasExactText(needle)
    for _, t in ipairs(drawnTexts) do
        if t == needle then return true end
    end
    return false
end

---@param first string
---@param second string
---@return boolean
local function hasAdjacentTexts(first, second)
    for i = 1, #drawnTexts - 1 do
        if drawnTexts[i] == first and drawnTexts[i + 1] == second then return true end
    end
    return false
end

---@param pattern string
---@return boolean, string|nil
local function hasTextMatching(pattern)
    for _, t in ipairs(drawnTexts) do
        if t:find(pattern) then return true, t end
    end
    return false, nil
end

---@param needle string
---@return integer|nil
local function indexOfText(needle)
    for i, t in ipairs(drawnTexts) do
        if t == needle then return i end
    end
    return nil
end

------------------------------------------------------------------------------
-- Test items where volume differs from mass, plus fallback & tie-break cases
------------------------------------------------------------------------------

-- Dense Lead:     mass=50 * 10 = 500 t,  volume=2 * 10  = 20 m³
-- Bulky Foam:     mass=2  * 10 = 20 t,   volume=25 * 10 = 250 m³
-- Legacy Crate:   mass=8  * 10 = 80 t,   volume=nil     -> fallback 80 m³
-- Alpha Gas:      mass=1  * 10 = 10 t,   volume=8 * 10  = 80 m³ (ties Legacy Crate, "alpha gas" < "legacy crate")
mockCargoRows = {
    { item = { id = 1, displayName = "Dense Lead", mass = 50, volume = 2, startEquilibriumPrice = 10, group = "Ore" }, units = 10 },
    { item = { id = 2, displayName = "Bulky Foam", mass = 2, volume = 25, startEquilibriumPrice = 5, group = "Goods" }, units = 10 },
    { item = { id = 3, displayName = "Legacy Crate", mass = 8, startEquilibriumPrice = 7, group = "Goods" }, units = 10 },
    { item = { id = 4, displayName = "Alpha Gas", mass = 1, volume = 8, startEquilibriumPrice = 6, group = "Gas" }, units = 10 },
}

------------------------------------------------------------------------------
-- 1. WindowsPanel: Inventory volume sorting & Ship tab m³ suffix
------------------------------------------------------------------------------

local WindowsPanel = require("UI.HmGui.Views.Gameplay.WindowsPanel")
local invTabBody = nil
local shipTabBody = nil
local standingsTabBody = nil
for _, tab in ipairs(WindowsPanel.TABS) do
    if tab.id == "inventory" then invTabBody = tab.body end
    if tab.id == "ship" then shipTabBody = tab.body end
    if tab.id == "standings" then standingsTabBody = tab.body end
end
check("WindowsPanel exposes inventory, ship, and standings tabs",
    invTabBody ~= nil and shipTabBody ~= nil and standingsTabBody ~= nil)

local testGame = mockMeridian --[[@as Meridian]]

-- Frame 1: click the 3rd sort header ("VOLUME") to switch invSortKey to "mass" (descending)
if invTabBody then
    resetTexts()
    hoverAtCall = 3
    mouseLeftPressed = true
    invTabBody(testGame)

    -- Frame 2: render sorted by volume descending
    resetTexts()
    hoverAtCall = nil
    mouseLeftPressed = false
    invTabBody(testGame)
end

local iBulky = indexOfText("Bulky Foam")
local iAlpha = indexOfText("Alpha Gas")
local iLegacy = indexOfText("Legacy Crate")
local iDense = indexOfText("Dense Lead")
check("WindowsPanel renders all 4 inventory items", iBulky and iAlpha and iLegacy and iDense)
if iBulky and iAlpha and iLegacy and iDense then
    check("WindowsPanel VOLUME sort puts Bulky Foam (250 m³) before Alpha Gas (80 m³)", iBulky < iAlpha)
    check("WindowsPanel VOLUME sort breaks 80 m³ tie alphabetically (Alpha Gas before Legacy Crate)", iAlpha < iLegacy)
    check("WindowsPanel VOLUME sort puts Legacy Crate (80 m³ fallback) before Dense Lead (20 m³)", iLegacy < iDense)
end
check("WindowsPanel Inventory cargo hold capacity uses m³", hasExactText(" / 1,200 m³"))
check("WindowsPanel Inventory row volume uses m³", hasExactText("250 m³") and hasExactText("80 m³") and hasExactText("20 m³"))
check("WindowsPanel Inventory Cargo weight telemetry remains in tonnes (t)", hasExactText("840 t"))

-- Ship tab
resetTexts()
if shipTabBody then shipTabBody(testGame) end
check("WindowsPanel Ship tab Cargo stat uses m³", hasExactText(" / 1,200 m³"))
local hasTonnesInShip, badShipText = hasTextMatching("/ 1,200 t")
check("WindowsPanel Ship tab Cargo stat does not use t", not hasTonnesInShip, badShipText)

-- 1b. WindowsPanel Inventory cache reuse and invalidation (version, sort click, stock swap)
if invTabBody then
    local stockA = { version = 1 }
    local stockB = { version = 1 }
    mockActiveStock = stockA
    mockCargoListCalls = 0
    resetTexts()
    invTabBody(testGame)
    check("WindowsPanel Inventory cold frame calls PlayerCargo:list() once", mockCargoListCalls == 1)

    -- Steady-state frame: same stock, same version, same sort -> cache hit
    resetTexts()
    invTabBody(testGame)
    check("WindowsPanel Inventory steady-state frame reuses cache (0 list() calls)", mockCargoListCalls == 1)

    -- Stock mutation bumps version -> cache miss
    stockA.version = 2
    resetTexts()
    invTabBody(testGame)
    check("WindowsPanel Inventory rebuilds cache when stock.version changes", mockCargoListCalls == 2)

    -- Switching active ship changes stock table reference (even with same version) -> cache miss
    stockB.version = 2
    mockActiveStock = stockB
    resetTexts()
    invTabBody(testGame)
    check("WindowsPanel Inventory rebuilds cache when active stock reference changes", mockCargoListCalls == 3)

    -- Steady-state on new stock -> cache hit
    resetTexts()
    invTabBody(testGame)
    check("WindowsPanel Inventory reuses cache on new stock steady-state frame", mockCargoListCalls == 3)

    -- Clicking sort header ("UNITS", hover index 2) invalidates cache on next frame
    resetTexts()
    hoverAtCall = 2
    mouseLeftPressed = true
    invTabBody(testGame)
    hoverAtCall = nil
    mouseLeftPressed = false
    resetTexts()
    invTabBody(testGame)
    check("WindowsPanel Inventory rebuilds cache after sort header click", mockCargoListCalls == 4)

    mockActiveStock = nil
end

-- 1c. WindowsPanel Standings cache reuse and invalidation (shareVersion, currentId)
if standingsTabBody then
    mockHeldByCalls = 0
    resetTexts()
    standingsTabBody(testGame)
    check("WindowsPanel Standings cold frame queries heldBy for each polity", mockHeldByCalls == 2)
    check("WindowsPanel Standings displays initial held system count", hasTextMatching("4 systems"))

    -- Steady-state frame: same shareVersion and currentId -> cache hit
    resetTexts()
    standingsTabBody(testGame)
    check("WindowsPanel Standings steady-state frame reuses cache (0 heldBy calls)", mockHeldByCalls == 2)

    -- Ownership change bumps shareVersion -> cache miss
    mockPolitiesState.heldCounts.p1 = 5
    mockPolitiesState.shareVersion = 2
    resetTexts()
    standingsTabBody(testGame)
    check("WindowsPanel Standings rebuilds cache when shareVersion changes", mockHeldByCalls == 4)
    check("WindowsPanel Standings reflects updated held system count", hasTextMatching("5 systems"))

    -- Jumping to another system changes currentId -> cache miss
    mockPolitiesState.currentId = 2
    resetTexts()
    standingsTabBody(testGame)
    check("WindowsPanel Standings rebuilds cache when currentId changes", mockHeldByCalls == 6)
end

------------------------------------------------------------------------------
-- 2. Paused: session summary Cargo row uses m³
------------------------------------------------------------------------------

require("UI.HmGui.Views.Gameplay.Paused")
check("Paused registered render content", pausedContent ~= nil and type(pausedContent.render) == "function")
resetTexts()
if pausedContent then pausedContent.render() end
check("Paused session summary Cargo row uses m³", hasExactText("350 / 1,200 m³"))
local hasTonnesInPaused, badPausedText = hasTextMatching("350 / 1,200 t")
check("Paused session summary Cargo row does not use t", not hasTonnesInPaused, badPausedText)

------------------------------------------------------------------------------
-- 3. HarvestReadout: HOLD readout uses m³
------------------------------------------------------------------------------

local HarvestReadout = require("UI.HmGui.Views.Gameplay.HarvestReadout")
resetTexts()
HarvestReadout.render(testGame)
check("HarvestReadout HOLD readout uses m³", hasExactText("350 / 1,200 m³"))
local hasTonnesInHarvest, badHarvestText = hasTextMatching("350 / 1,200 t")
check("HarvestReadout HOLD readout does not use t", not hasTonnesInHarvest, badHarvestText)

------------------------------------------------------------------------------
-- 4. StationFrame: docked hold rail (header, VOLUME column, sort, rows) & station header
------------------------------------------------------------------------------

local StationFrame = require("UI.HmGui.Views.Gameplay.StationFrame")

-- Set docked hold sort to "mass" descending (the VOLUME column sort key)
local holdSort = StationFrame.sorter("hold", "name")
holdSort.key = "mass"
holdSort.asc = false

resetTexts()
StationFrame.activeShip(420, 600, { rows = 10 })

check("StationFrame docked hold capacity uses m³", hasExactText(" / 1,200 m³"))
local hasTonnesInHold, badHoldText = hasTextMatching("/ 1,200 t")
check("StationFrame docked hold capacity does not use t", not hasTonnesInHold, badHoldText)
check("StationFrame docked hold column header is VOLUME", hasTextMatching("^VOLUME"))
check("StationFrame docked hold column header is not MASS", not hasTextMatching("^MASS"))

local sBulky = indexOfText("Bulky Foam")
local sAlpha = indexOfText("Alpha Gas")
local sLegacy = indexOfText("Legacy Crate")
local sDense = indexOfText("Dense Lead")
check("StationFrame docked hold renders all 4 items", sBulky and sAlpha and sLegacy and sDense)
if sBulky and sAlpha and sLegacy and sDense then
    check("StationFrame docked hold sorts Bulky Foam (250 m³) before Alpha Gas (80 m³)", sBulky < sAlpha)
    check("StationFrame docked hold breaks 80 m³ tie alphabetically (Alpha Gas before Legacy Crate)", sAlpha < sLegacy)
    check("StationFrame docked hold puts Legacy Crate (80 m³ fallback) before Dense Lead (20 m³)", sLegacy < sDense)
end
check("StationFrame docked hold row volumes use m³",
    hasAdjacentTexts("250", "m³") and hasAdjacentTexts("80", "m³") and hasAdjacentTexts("20", "m³"))
check("StationFrame docked hold rows do not use t",
    not hasExactText("t") and not hasTextMatching("^%d[%d,]* t$"))

-- Station header via StationFrame.draw
resetTexts()
StationFrame.draw({
    title = "Orbital Hub",
    facts = {},
    tabs = { { id = "hangar", label = "HANGAR" } },
    active = "hangar",
    body = noop,
})
check("StationFrame header Cargo figure uses m³", hasExactText(" / 1,200 m³"))
local hasTonnesInHeader, badHeaderText = hasTextMatching("/ 1,200 t")
check("StationFrame header Cargo figure does not use t", not hasTonnesInHeader, badHeaderText)

------------------------------------------------------------------------------
-- 5. StationTabs/Fitting: Cargo hold attribute readout uses m³
------------------------------------------------------------------------------

HeadlessEnv.setPreload("UI.HmGui.Views.Gameplay.StationTabs.Shared", function()
    return {
        PlayerCargo = mockPlayerCargo,
        PlayerFactories = {
            list = function() return {} end,
            hangar = function() return { list = function() return {} end } end,
        },
        ShipFittingSystem = {
            available = function() return {} end,
            compatible = function() return {} end,
            mounts = function() return {} end,
            fittableFrom = function() return {} end,
            computeStats = function() return {} end,
        },
        PlayerFleet = {
            active = function() return mockShip end,
            hullOf = function() return mockHull end,
            traitOf = function() return nil end,
            describe = function() return "Medium Frigate" end,
            classLine = function() return "Class M" end,
            fittingCount = function() return 0 end,
            presetsFor = function() return {} end,
            list = function() return { mockShip } end,
            byId = function() return mockShip end,
            atStation = function() return { mockShip } end,
            shipsAt = function() return { mockShip } end,
        },
        StationFrame = StationFrame,
        state = { fitting = { saved = false, presetName = "", history = {} } },
        game = function() return mockMeridian end,
        stationKey = function() return "st_1" end,
        notify = noop,
        shipCards = function() return {} end,
        SHIP_CARD_H = 60,
    }
end)

local fittingRender = require("UI.HmGui.Views.Gameplay.StationTabs.Fitting")
local dummyStation = {}
resetTexts()
fittingRender(dummyStation --[[@as Entity]], 1400, 800)
check("StationTabs/Fitting Cargo hold readout uses m³", hasAdjacentTexts("1,200", "m³"))
local hasTonnesInFitting, badFittingText = hasTextMatching("1,200 t")
check("StationTabs/Fitting Cargo hold readout does not use t", not hasTonnesInFitting, badFittingText)

------------------------------------------------------------------------------
-- Summary
------------------------------------------------------------------------------

print(string.format("test-cargo-hold-units-and-volume-sort: %d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
