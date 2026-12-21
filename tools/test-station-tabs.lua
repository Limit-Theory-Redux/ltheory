--[[----------------------------------------------------------------------------
  test-station-tabs: headless regression tests for StationTabs bugs:
    1. Market.lua uses game().simTime (not marketFill credit cost) for
       StolenGoods.hot and StolenGoods.coolsAt timers.
    2. Industry.lua renders an undocked panel via Shared.panelled when
       stationKey() is nil, and StationTabs.panelled re-exports Shared.panelled.
    3. Factions.lua + PlayerFaction:fortify / fortifyGain keep the FORTIFY
       button label, confirmation toast, and applied control gain in sync
       (including Bastion Doctrine fortifyGain = 1.5 -> +23% share).
    4. Research.lua patternDetail disables BUILD ONE when PlayerWallet:has(price)
       is false and renders distinct blocker text ("Built at the hub." vs
       "Not enough credits.").

  Usage:
      luajit tools/test-station-tabs.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]test%-station%-tabs%.lua$")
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

---@class TestButtonRecord
---@field label string
---@field enabled boolean

---@class TestTitleRecord
---@field title string
---@field note string|nil

---@class TestToastRecord
---@field text string
---@field ok boolean|nil

---@class TestCapture
---@field texts string[]
---@field paras string[]
---@field titles TestTitleRecord[]
---@field buttons TestButtonRecord[]
---@field toasts TestToastRecord[]
---@field clickPattern string|nil
local capture = {
    texts = {},
    paras = {},
    titles = {},
    buttons = {},
    toasts = {},
    clickPattern = nil,
}

local function resetCapture()
    capture.texts = {}
    capture.paras = {}
    capture.titles = {}
    capture.buttons = {}
    capture.toasts = {}
    capture.clickPattern = nil
end

---@param haystack string[]
---@param needle string
---@return boolean
local function anyContains(haystack, needle)
    for _, entry in ipairs(haystack) do
        if entry:find(needle, 1, true) then return true end
    end
    return false
end

---@param labelPattern string
---@return TestButtonRecord|nil
local function findButton(labelPattern)
    for _, b in ipairs(capture.buttons) do
        if b.label:find(labelPattern, 1, true) then return b end
    end
    return nil
end

-- Minimal engine/UI globals required by StationFrame & StationTabs submodules
HeadlessEnv.setGlobal("Config", {
    ui = {
        general = {
            holdToConfirm = 0.6,
        },
    },
    game = {
        smuggling = {
            contrabandGroup = "Contraband",
            hotTime = 600,
        },
        trade = {
            defaultPrice = 100,
        },
    },
})

HeadlessEnv.setGlobal("Window", {
    width = function() return 1920 end,
    height = function() return 1080 end,
})

HeadlessEnv.setGlobal("AlignHorizontal", { Left = 1, Center = 2, Right = 3, Stretch = 4 })
HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2, Bottom = 3, Stretch = 4 })
HeadlessEnv.setGlobal("FocusType", { Mouse = 1 })
HeadlessEnv.setGlobal("MouseControl", { Left = 1 })

HeadlessEnv.setGlobal("TimeStamp", {
    Now = function()
        return {
            getDifference = function() return 0 end,
            getElapsed = function() return 0 end,
        }
    end,
})

HeadlessEnv.setGlobal("Input", {
    mouse = function()
        return {
            isPressed = function() return false end,
            isDown = function() return false end,
            position = function() return { x = 0, y = 0 } end,
        }
    end,
    isPressed = function() return false end,
    isDown = function() return false end,
    isKeyboardAltDown = function() return false end,
    isKeyboardShiftDown = function() return false end,
})

HeadlessEnv.setGlobal("Gui", {
    beginStackContainer = function() end,
    beginHorizontalContainer = function() end,
    beginVerticalContainer = function() end,
    endContainer = function() end,
    setFixedWidth = function() end,
    setFixedHeight = function() end,
    setFixedSize = function() end,
    setPadding = function() end,
    setPaddingEx = function() end,
    setMarginEx = function() end,
    setSpacing = function() end,
    setAlignment = function() end,
    setChildrenAlignment = function() end,
    setBorderWidth = function() end,
    setBorderColor = function() end,
    setBackgroundColor = function() end,
    setAlpha = function() end,
    arc = function() end,
    isMouseOver = function() return false end,
    rect = function() end,
    image = function() end,
})

---@class MockMeridian
---@field simTime number
---@field docked { key: string, faction: string, hideout: boolean }|nil
---@field currentSystemId integer
---@field galaxy { systems: table<integer, { name: string }> }
local mockGame = {
    simTime = 100,
    docked = { key = "st-1", faction = "f1", hideout = false },
    currentSystemId = 1,
    galaxy = {
        systems = {
            [1] = { name = "Vega" },
        },
    },
}

---@param _self MockMeridian
---@param text string
---@param color number[]|nil
function mockGame.notify(_self, text, color)
    local ok = not (color and color[1] == 1.0 and color[2] == 0.4)
    capture.toasts[#capture.toasts + 1] = { text = text, ok = ok }
end

HeadlessEnv.setGlobal("Meridian", mockGame)

-- Preload controllable mocks for UI & gameplay dependencies
local mockColor = { r = 1, g = 1, b = 1, a = 1 }

HeadlessEnv.setPreload("UI.HmGui.Styles.EdgeStyle", function()
    return {
        color = { white = mockColor },
        rgb = function() return mockColor end,
        alpha = function() return mockColor end,
    }
end)

HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return { play = function() end }
end)

HeadlessEnv.setPreload("Shared.Audio.FeedbackCue", function()
    return {}
end)

HeadlessEnv.setPreload("UI.HmGui.Components.Hud.UIJuice", function()
    return { gain = function() end }
end)

HeadlessEnv.setPreload("UI.HmGui.Components.TextEntry", function()
    return {
        number = function() return {} end,
        text = function() return {} end,
    }
end)

HeadlessEnv.setPreload("UI.HmGui.Components.ScrollBar", function()
    return { anyHovered = function() return false end }
end)

HeadlessEnv.setPreload("UI.HmGui.Components.Hud.ItemTooltip", function()
    return {
        register = function() end,
        link = function() end,
    }
end)

HeadlessEnv.setPreload("Shared.Definitions.ItemTiers", function()
    return {
        fittingOf = function() return nil end,
        styleOf = function() return { label = "Common", color = mockColor } end,
    }
end)

-- Controllable StationFrame mock that records titles, paragraphs, texts, and buttons
local mockStationFrame = {
    C = {
        TEXT = mockColor,
        SUB = mockColor,
        DIM = mockColor,
        ACCENT = mockColor,
        WARN = mockColor,
        GAIN = mockColor,
        VALUE = mockColor,
        SELECT = mockColor,
        TILE = mockColor,
        RULE = mockColor,
        ROW_RULE = mockColor,
        HOVER = mockColor,
        EDGE = mockColor,
    },
    F = {
        HEAD = "head",
        HEAD_SEMI = "head_semi",
        BODY = "body",
        BODY_SEMI = "body_semi",
        MONO = "mono",
    },
    type = {
        label = 12,
        caption = 12,
        mono = 12,
    },
    BODY_PAD = 20,
    STEP_VALUE_W = 80,
    STEP_H = 30,
    CARD = 64,
    ---@param v number
    ---@return number
    px = function(v) return v end,
    ---@param n number
    ---@return string
    grouped = function(n) return tostring(math.floor(n + 0.5)) end,
    ---@param s string
    ---@return string
    clip = function(s) return s end,
    ---@param n number
    ---@return string
    credits = function(n) return tostring(math.floor(n + 0.5)) .. " cr" end,
    ---@param n number
    ---@return string
    creditsExact = function(n) return tostring(math.floor(n + 0.5)) .. " cr" end,
    ---@param n number
    ---@return string
    creditsPerHour = function(n) return tostring(math.floor(n + 0.5)) .. " cr/h" end,
    ---@param n number
    ---@return string
    creditsPerHourSigned = function(n)
        local v = math.floor(n + 0.5)
        return (v >= 0 and "+" or "") .. tostring(v) .. " cr/h"
    end,
    ---@param n number
    ---@return string
    volume = function(n) return tostring(math.floor(n + 0.5)) .. " m³" end,
    ---@param text string
    figureTxt = function(text)
        capture.texts[#capture.texts + 1] = tostring(text)
    end,
    panel = function() end,
    endPanel = function() end,
    body = function() end,
    endBody = function() end,
    ---@param title string
    ---@param note string|nil
    ---@param rightFn fun()|nil
    titleBar = function(title, note, rightFn)
        capture.titles[#capture.titles + 1] = { title = title, note = note }
        if rightFn then rightFn() end
    end,
    ---@param text string
    txt = function(text)
        capture.texts[#capture.texts + 1] = tostring(text)
    end,
    ---@param _w number
    ---@param text string
    para = function(_w, text)
        capture.paras[#capture.paras + 1] = tostring(text)
    end,
    ---@param label string
    ---@param opts { enabled?: boolean }|nil
    ---@return boolean
    button = function(label, opts)
        local enabled = true
        if opts and opts.enabled ~= nil then enabled = opts.enabled == true end
        capture.buttons[#capture.buttons + 1] = { label = label, enabled = enabled }
        if enabled and capture.clickPattern and label:find(capture.clickPattern, 1, true) then
            return true
        end
        return false
    end,
    rule = function() end,
    gap = function() end,
    label = function() end,
    cell = function() end,
    columns = function() end,
    ---@param _id string
    ---@param total integer
    ---@param visible integer
    ---@return integer, integer
    list = function(_id, total, visible)
        if total <= 0 then return 1, 0 end
        return 1, math.min(total, visible)
    end,
    endList = function() end,
    more = function() end,
    row = function() return false, false end,
    endRow = function() end,
    navSlot = function() return false, false end,
    itemTwoLine = function() end,
    twoLine = function() end,
    pair = function() end,
    tile = function() end,
    tiles = function() end,
    filters = function() return nil end,
    bar = function() end,
    search = function() return "" end,
    searchText = function() return "" end,
    query = function() return "" end,
    ---@param value number
    ---@return number
    stepper = function(value) return value end,
    empty = function() end,
    iconKind = function() return "cargo" end,
    failed = function() end,
    textField = function() return {} end,
}

HeadlessEnv.setPreload("UI.HmGui.Views.Gameplay.StationFrame", function()
    return mockStationFrame
end)

-- Controllable gameplay domain mocks
local mockItem = {
    id = 101,
    name = "Titanium",
    displayName = "Titanium",
    group = "Refined",
    mass = 1,
    startEquilibriumPrice = 2000,
    description = "Refined titanium plates.",
}

---@class MockObject

HeadlessEnv.setPreload("Shared.Registries.Items", function()
    return {
        ---@param _self MockObject
        ---@param id integer
        ---@return table<string, string|number>|nil
        getDefinition = function(_self, id)
            if id == mockItem.id then return mockItem end
            return nil
        end,
        getByName = function() return mockItem end,
    }
end)

HeadlessEnv.setPreload("Shared.Registries.Hulls", function()
    return { forItem = function() return nil end }
end)

---@class MockWallet
---@field balance number
local mockWallet = {
    balance = 1000000,
    ---@param n number
    ---@return string
    format = function(n) return tostring(math.floor(n + 0.5)) .. " cr" end,
    ---@param n number
    ---@return string
    formatNumber = function(n) return tostring(math.floor(n + 0.5)) end,
    ---@param self MockWallet
    ---@return number
    get = function(self) return self.balance end,
    ---@param self MockWallet
    ---@param amount number
    ---@return boolean
    has = function(self, amount) return self.balance >= amount end,
    ---@param self MockWallet
    ---@param amount number
    ---@return boolean
    remove = function(self, amount)
        if self.balance < amount then return false end
        self.balance = self.balance - amount
        return true
    end,
}

HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerWallet", function()
    return mockWallet
end)

-- Controllable StockComponent-like store for StolenGoods tests
---@class MockStock
---@field counts table<integer, integer>
---@field hotLots table<integer, { units: integer, untilTime: number }[]>
local MockStock = {}
MockStock.__index = MockStock

---@param itemId integer
---@return integer
function MockStock:count(itemId)
    return self.counts[itemId] or 0
end

---@param itemId integer
---@param units integer
---@param untilTime number
function MockStock:addHot(itemId, units, untilTime)
    self.counts[itemId] = (self.counts[itemId] or 0) + units
    local lots = self.hotLots[itemId]
    if not lots then
        lots = {}
        self.hotLots[itemId] = lots
    end
    lots[#lots + 1] = { units = units, untilTime = untilTime }
end

---@param itemId integer
---@param now number
---@return integer
function MockStock:hotCount(itemId, now)
    local lots = self.hotLots[itemId]
    if not lots then return 0 end
    local total = 0
    for _, lot in ipairs(lots) do
        if lot.untilTime > now then total = total + lot.units end
    end
    return total
end

---@param itemId integer
---@param now number
---@return number|nil
function MockStock:hotUntil(itemId, now)
    local lots = self.hotLots[itemId]
    if not lots then return nil end
    local latest = nil
    for _, lot in ipairs(lots) do
        if lot.untilTime > now and (not latest or lot.untilTime > latest) then
            latest = lot.untilTime
        end
    end
    return latest
end

---@return { item: table<string, string|number>, units: integer }[]
function MockStock:list()
    return {}
end

---@return MockStock
local function newMockStock()
    return setmetatable({
        counts = {},
        hotLots = {},
    }, MockStock)
end

local mockHangar = newMockStock()
local mockHold = newMockStock()

HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerCargo", function()
    return {
        get = function() return mockHold end,
    }
end)

HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerFactories", function()
    return {
        hangar = function() return mockHangar end,
    }
end)

HeadlessEnv.setPreload("Modules.Economy.Managers.ShoppingList", function()
    return {
        isEmpty = function() return true end,
        requirements = function() return { totalMissingTypes = 0, missing = {}, items = {} } end,
        count = function() return 0 end,
    }
end)

-- Market book with a high instant-fill credit cost (50000 cr) to expose the
-- old bug where fill credits were passed as `now` to StolenGoods timers.
local mockBook = {
    version = 1,
    items = function() return { mockItem.id } end,
    listed = function() return { mockItem.id } end,
    bid = function() return 45000 end,
    ask = function() return 50000 end,
    last = function() return 50000 end,
    quote = function() return { ask = 50000, bid = 45000, last = 50000 } end,
    ---@param _self MockObject
    ---@param side string
    ---@return { owner: string, units: integer, price: number }[]
    orders = function(_self, side)
        if side == "sell" then
            return { { owner = "station", units = 10, price = 50000 } }
        end
        return { { owner = "station", units = 10, price = 45000 } }
    end,
}

HeadlessEnv.setPreload("Modules.Economy.Systems.MarketSystem", function()
    return {
        book = function() return mockBook end,
        listing = function()
            return { { item = mockItem, bid = 45000, ask = 50000, last = 50000 } }
        end,
        quote = function() return { ask = 50000, bid = 45000, last = 50000 } end,
        playerOrders = function() return {} end,
        playerRates = function() return { fee = 0.01, tax = 0.02, embargo = false, tariff = 1.0 } end,
    }
end)

HeadlessEnv.setPreload("Modules.Economy.Systems.StationTradeSystem", function() return {} end)
HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerStations", function()
    return {
        isOwnedKey = function() return false end,
        inSystem = function() return {} end,
    }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerForces", function()
    return {
        garissons = {},
        inSystem = function() return {} end,
    }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerBlueprints", function() return {} end)
HeadlessEnv.setPreload("Shared.Types.ProductionDefinition", function()
    return { Class = { Drydock = "Drydock" } }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.BountyBoard", function() return {} end)
HeadlessEnv.setPreload("Modules.Economy.Managers.ContractBoard", function() return {} end)
HeadlessEnv.setPreload("Modules.Economy.Managers.MarketEvents", function()
    return {
        affecting = function() return {} end,
        forItem = function() return {} end,
        forStation = function() return {} end,
    }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.MarketIntel", function() return {} end)
HeadlessEnv.setPreload("Modules.Economy.Managers.PriceHistory", function()
    return { series = function() return {} end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.ShipFittingSystem", function() return {} end)
HeadlessEnv.setPreload("Modules.Constructs.Managers.PlayerFleet", function() return {} end)

-- Sovereignty / Factions / Research mocks
local mockFortifyScale = 1.0
local mockResearchState = {
    isHubResult = true,
    knowsPattern = true,
    patternPrice = 25000,
    patternDef = {
        itemId = 501,
        displayName = "Pulse Laser Mk II",
        description = "Overclocked pulse array.",
        pattern = true,
    },
    fromDef = {
        itemId = 500,
        displayName = "Pulse Laser",
    },
}

HeadlessEnv.setPreload("Modules.NPC.SovereignResearch", function()
    return {
        rank = 1,
        hubKey = "st-1",
        hubLabel = "Vega Hub",
        active = nil,
        owed = {},
        ---@param _self MockObject
        ---@param key string
        ---@return number
        scale = function(_self, key)
            if key == "fortifyGain" then return mockFortifyScale end
            return 1.0
        end,
        has = function() return false end,
        hasArray = function() return false end,
        nextRank = function() return nil end,
        gear = function() return {} end,
        projects = function() return {} end,
        allPatterns = function()
            return {
                { pattern = mockResearchState.patternDef, from = mockResearchState.fromDef },
            }
        end,
        ---@return boolean
        isHub = function() return mockResearchState.isHubResult end,
        ---@return boolean
        knows = function() return mockResearchState.knowsPattern end,
        ---@return integer
        buildPrice = function() return mockResearchState.patternPrice end,
        build = function() return true, nil end,
    }
end)

---@type { systemId: integer, delta: number }[]
local mockPolityFortifyCalls = {}
local mockControl = 0.50

HeadlessEnv.setPreload("Modules.NPC.Polities", function()
    return {
        PLAYER = "player",
        list = {},
        ledger = {},
        hold = {},
        systems = {
            [1] = {
                owner = "player",
                shares = { player = 0.50 },
            },
        },
        ownerOf = function()
            return { id = "player", name = "Vanguard Syndicate", color = { 0.3, 0.8, 1.0 }, isPlayer = true }
        end,
        controlOf = function() return mockControl end,
        shareOf = function() return mockControl end,
        sharesOf = function() return { { id = "player", name = "Vanguard Syndicate", share = mockControl, color = { 0.3, 0.8, 1.0 } } } end,
        holderName = function() return "Vanguard Syndicate", { 0.3, 0.8, 1.0 } end,
        sharesLine = function() return "You 50%" end,
        recentHistory = function() return {} end,
        ---@param _self MockObject
        ---@param systemId integer
        ---@param delta number
        fortify = function(_self, systemId, delta)
            mockPolityFortifyCalls[#mockPolityFortifyCalls + 1] = { systemId = systemId, delta = delta }
            mockControl = math.min(1.0, mockControl + delta)
        end,
    }
end)

HeadlessEnv.setPreload("Modules.NPC.Factions", function()
    return {
        Trader = "trader",
        name = function() return "Concord" end,
        color = function() return 0.4, 0.7, 1.0 end,
        lore = function() return nil end,
        polities = function() return { list = {} } end,
    }
end)

HeadlessEnv.setPreload("Modules.NPC.FactionRanks", function()
    return {
        awarded = {},
        gear = function() return {} end,
        rankOf = function() return 0 end,
        lineOf = function() return nil end,
    }
end)

HeadlessEnv.setPreload("Modules.NPC.Reputation", function()
    return {
        get = function() return 0 end,
        tier = function() return "Neutral" end,
        isHostile = function() return false end,
        isFriendly = function() return false end,
        cooling = function() return false end,
        baseline = function() return 0 end,
        describe = function() return "neutral" end,
        reparations = function() return nil end,
        modify = function() end,
    }
end)

HeadlessEnv.setPreload("Modules.NPC.PlayerArmy", function()
    return {
        fleets = {},
        SQUADRON_ORDER = {},
    }
end)

HeadlessEnv.setPreload("Modules.Navigation.Managers.GalaxyGenerator", function()
    return {
        systems = {
            [1] = { name = "Vega" },
        },
    }
end)

-- Load real modules under test
local Shared = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local MarketTab = require("UI.HmGui.Views.Gameplay.StationTabs.Market")
local IndustryTab = require("UI.HmGui.Views.Gameplay.StationTabs.Industry")
local FactionsTab = require("UI.HmGui.Views.Gameplay.StationTabs.Factions")
local ResearchTab = require("UI.HmGui.Views.Gameplay.StationTabs.Research")
local PlayerFaction = require("Modules.NPC.PlayerFaction")

-- Simple assertion harness
local passed = 0
local failed = 0
local mockStation = ({}) --[[@as Entity]]

---@param cond boolean
---@param label string
local function check(cond, label)
    if cond then
        passed = passed + 1
        print("  PASS  " .. label)
    else
        failed = failed + 1
        print("  FAIL  " .. label)
    end
end

-- ============================================================================
-- Test 1: Market.lua passes game().simTime (not fill credits) to StolenGoods
-- ============================================================================
print("Test 1: Market.lua stolen-goods timers use game().simTime")
resetCapture()
mockGame.docked = { key = "st-1", faction = "f1", hideout = false }
mockGame.simTime = 100
mockHangar = newMockStock()
mockHold = newMockStock()
-- 2 hot units in storage cooling at t=225 (2:05 left), 3 hot in hold cooling at t=290 (3:10 left)
-- Instant fill cost is 50,000 cr (>> 290), which previously hid all hot goods!
mockHangar:addHot(mockItem.id, 2, 225)
mockHold:addHot(mockItem.id, 3, 290)
Shared.state.market.itemId = mockItem.id
Shared.state.market.side = "buy"
Shared.state.market.qty = 1
Shared.state.market.price = 50000

MarketTab(mockStation, 1600, 900)
check(anyContains(capture.paras, "5 hot (stolen): 2 in storage, 3 in the hold."),
    "reports exact hot unit counts from storage and hold despite 50,000 cr fill cost")
check(anyContains(capture.paras, "Cools in 3:10"),
    "computes Cools in 3:10 from simTime=100 and coolsAt=290")

-- Advance simTime past coolsAt: hot goods should now be cooled
resetCapture()
mockGame.simTime = 300
MarketTab(mockStation, 1600, 900)
check(not anyContains(capture.paras, "hot (stolen)"),
    "clears hot warning once simTime passes coolsAt")

-- ============================================================================
-- Test 2: Industry.lua undocked fallback uses Shared.panelled without crashing
-- ============================================================================
print("Test 2: Industry.lua undocked panel via Shared.panelled")
resetCapture()
mockGame.docked = nil
local industryOk, industryErr = pcall(IndustryTab, mockStation, 1600, 900)
check(industryOk, "Industry tab does not error when undocked" .. (industryErr and (" (" .. tostring(industryErr) .. ")") or ""))
check(#capture.titles == 1 and capture.titles[1].title == "INDUSTRY" and capture.titles[1].note == "not docked",
    "renders INDUSTRY title bar with 'not docked' note via Shared.panelled")

-- Verify StationTabs facade re-exports Shared.panelled without circular require
-- Preload remaining sibling tabs as no-ops so StationTabs.lua loads cleanly in isolation
for _, mod in ipairs({
    "Hangar", "Storage", "Fitting", "Bounties", "Contracts", "Cartographics",
    "Fence", "Crew", "Nearby", "Career", "Relief", "Logistics", "Equity", "Academy",
}) do
    HeadlessEnv.setPreload("UI.HmGui.Views.Gameplay.StationTabs." .. mod, function()
        return function() end
    end)
end
local StationTabs = require("UI.HmGui.Views.Gameplay.StationTabs")
check(StationTabs.panelled == Shared.panelled, "StationTabs.panelled re-exports Shared.panelled")
check(StationTabs.industry == IndustryTab, "StationTabs.industry exposes Industry tab")

-- ============================================================================
-- Test 3: Factions.lua fortify toast matches PlayerFaction:fortify scaled gain
-- ============================================================================
print("Test 3: Factions.lua fortify button and toast match PlayerFaction:fortifyGain()")
mockGame.docked = { key = "st-1", faction = "player", hideout = false }
mockGame.currentSystemId = 1
mockWallet.balance = 5000000
PlayerFaction.founded = true
PlayerFaction.name = "Vanguard Syndicate"
PlayerFaction.totalTaxEarned = 0
PlayerFaction.ownedSystems = function() return { 1 } end
PlayerFaction.ownsSystem = function() return true end
PlayerFaction.garrisonCount = function() return 1 end
PlayerFaction.totalTariffPerHour = function() return 1000 end
PlayerFaction.systemTariffPerMin = function() return 20 end
PlayerFaction.isPirate = function() return false end
PlayerFaction.color = function() return { 0.3, 0.8, 1.0 } end

-- Switch Factions tab to "empire" mode
resetCapture()
capture.clickPattern = "YOUR FACTION"
FactionsTab(mockStation, 1600, 900)

-- Case 3a: Bastion Doctrine unlocked (fortifyGain = 1.5 -> 0.225 -> +23% share)
mockFortifyScale = 1.5
mockControl = 0.50
mockPolityFortifyCalls = {}
resetCapture()
capture.clickPattern = "FORTIFY"
FactionsTab(mockStation, 1600, 900)

local fortifyBtnBastion = findButton("FORTIFY")
check(fortifyBtnBastion ~= nil and fortifyBtnBastion.label:find("+23% SHARE", 1, true) ~= nil,
    "FORTIFY button shows +23% SHARE with Bastion Doctrine (fortifyGain=1.5)")
check(#mockPolityFortifyCalls == 1 and math.abs(mockPolityFortifyCalls[1].delta - 0.225) < 1e-6,
    "PlayerFaction:fortify applies 0.225 scaled control gain to Polities:fortify")
check(#capture.toasts == 1 and capture.toasts[1].text == "Vega fortified (+23% share).",
    "fortify confirmation toast reports (+23% share) matching applied gain")

-- Case 3b: Baseline (fortifyGain = 1.0 -> 0.15 -> +15% share)
mockFortifyScale = 1.0
mockControl = 0.50
mockPolityFortifyCalls = {}
resetCapture()
capture.clickPattern = "FORTIFY"
FactionsTab(mockStation, 1600, 900)

local fortifyBtnBase = findButton("FORTIFY")
check(fortifyBtnBase ~= nil and fortifyBtnBase.label:find("+15% SHARE", 1, true) ~= nil,
    "FORTIFY button shows +15% SHARE at baseline (fortifyGain=1.0)")
check(#capture.toasts == 1 and capture.toasts[1].text == "Vega fortified (+15% share).",
    "fortify confirmation toast reports (+15% share) at baseline")

-- ============================================================================
-- Test 4: Research.lua patternDetail checks PlayerWallet:has(price) for BUILD ONE
-- ============================================================================
print("Test 4: Research.lua BUILD ONE wallet check and distinct blocker text")
mockGame.docked = { key = "st-1", faction = "player", hideout = false }
mockResearchState.knowsPattern = true
mockResearchState.patternPrice = 25000

-- Switch Research tab to "patterns" view
resetCapture()
capture.clickPattern = "MK II PATTERNS"
ResearchTab({}, 1600, 900)

-- Case 4a: At hub, insufficient credits -> disabled + "Not enough credits."
mockResearchState.isHubResult = true
mockWallet.balance = 1000
resetCapture()
ResearchTab({}, 1600, 900)

local buildBtnPoor = findButton("BUILD ONE")
check(buildBtnPoor ~= nil and buildBtnPoor.enabled == false,
    "BUILD ONE is disabled at hub when wallet lacks credits")
check(anyContains(capture.texts, "Not enough credits."),
    "shows 'Not enough credits.' blocker text when docked at hub without enough credits")
check(not anyContains(capture.texts, "Built at the hub."),
    "does not show 'Built at the hub.' when already at hub")

-- Case 4b: Not at hub, enough credits -> disabled + "Built at the hub."
mockResearchState.isHubResult = false
mockWallet.balance = 100000
resetCapture()
ResearchTab({}, 1600, 900)

local buildBtnAway = findButton("BUILD ONE")
check(buildBtnAway ~= nil and buildBtnAway.enabled == false,
    "BUILD ONE is disabled when not docked at the research hub")
check(anyContains(capture.texts, "Built at the hub."),
    "shows 'Built at the hub.' blocker text when not at the hub")

-- Case 4c: At hub, enough credits -> enabled + no blocker text
mockResearchState.isHubResult = true
mockWallet.balance = 100000
resetCapture()
ResearchTab({}, 1600, 900)

local buildBtnReady = findButton("BUILD ONE")
check(buildBtnReady ~= nil and buildBtnReady.enabled == true,
    "BUILD ONE is enabled at hub when wallet has enough credits")
check(not anyContains(capture.texts, "Built at the hub.") and not anyContains(capture.texts, "Not enough credits."),
    "hides blocker text when BUILD ONE is enabled")

print(string.format("\ntest-station-tabs: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
