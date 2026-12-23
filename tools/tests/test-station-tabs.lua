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
      luajit tools/tests/test-station-tabs.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-station%-tabs%.lua$")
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

---@class (exact) TestButtonRecord
---@field label string
---@field enabled boolean

---@class (exact) TestTitleRecord
---@field title string
---@field note string|nil

---@class (exact) TestToastRecord
---@field text string
---@field ok boolean|nil

---@class (exact) TestCapture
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

---@class (exact) MockMeridian
---@field simTime number
---@field docked { key: string, faction: string, hideout: boolean }|nil
---@field currentSystemId integer
---@field galaxy { systems: table<integer, { name: string }> }
---@field notify fun(self: MockMeridian, text: string, color?: number[])
---@field confirmStandingCost fun(self: MockMeridian, title: string, cost: table<string, number>|nil, onConfirm: fun())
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

---@param _self MockMeridian
---@param _title string
---@param _cost table<string, number>|nil
---@param onConfirm fun()
function mockGame.confirmStandingCost(_self, _title, _cost, onConfirm)
    if onConfirm then onConfirm() end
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
    ---@param s string|nil
    ---@return string
    truncate = function(s) return tostring(s or "") end,
    ---@param prefix string
    ---@param s string|nil
    ---@param suffix string
    ---@return string
    truncateAffix = function(prefix, s, suffix) return prefix .. tostring(s or "") .. suffix end,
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
    ---@param n number
    ---@param word string
    ---@return string
    plural = function(n, word) return tostring(n) .. " " .. word end,
    ---@param prefix string
    ---@param err string|nil
    ---@return string
    failureText = function(prefix, err) return prefix .. ": " .. tostring(err or "") end,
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

---@class (exact) MockObject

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

---@class (exact) MockWallet
---@field balance number
---@field format fun(n: number): string
---@field formatNumber fun(n: number): string
---@field get fun(self: MockWallet): number
---@field has fun(self: MockWallet, amount: number): boolean
---@field remove fun(self: MockWallet, amount: number): boolean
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
---@class (exact) MockStock
---@field __index? MockStock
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
    return { Class = { Hullworks = "Hullworks" } }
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
        exhaustionOf = function() return 0.1 end,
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
        meritOf = function() return 0 end,
        nextAt = function() return 100 end,
        title = function() return "Initiate" end,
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

-- ============================================================================
-- Test 5: Factions.lua influence list & ledger cache, refresh, and invalidation
-- ============================================================================
print("Test 5: Factions.lua influence list & ledger cache, steady-state reuse, and immediate invalidation")
local PolitiesMock = require("Modules.NPC.Polities")
local FactionsMock = require("Modules.NPC.Factions")

mockGame.docked = { key = "st-1", faction = "f1", hideout = false }
mockGame.currentSystemId = 1
mockGame.simTime = 200.0
mockGame.galaxy = {
    systems = {
        [1] = { name = "Vega" },
        [2] = { name = "Altair" },
        [3] = { name = "Sirius" },
        [4] = { name = "Deneb" },
    },
}
mockWallet.balance = 5000000

---@type table<integer, boolean>
local ownedMap = { [1] = true, [3] = true }
---@type table<integer, number>
local shareMap = { [1] = 0.40, [2] = 0.70, [3] = 0.60, [4] = 0.002 }
---@type table<integer, string>
local sharesLineMap = {
    [1] = "You 40%  ·  Concord 60%",
    [2] = "You 70%  ·  Concord 30%",
    [3] = "You 60%  ·  Concord 40%",
    [4] = "Concord 100%",
}

PolitiesMock.hold = {
    [1] = { owner = "player", shares = { player = 0.40 } },
    [2] = { owner = "p1", shares = { player = 0.70 } },
    [3] = { owner = "player", shares = { player = 0.60 } },
    [4] = { owner = "p1", shares = { player = 0.002 } },
}
PolitiesMock.ledger = {
    [1] = { trade = 0.02, contracts = 0.05, bounties = 0.03, charting = 0.01, tiny = 0.0005 },
    [2] = { contracts = 0.04 },
    [3] = {},
}
PolitiesMock.rounds = 1

local cacheCounts = {
    sort = 0,
    sharesOf = 0,
    sharesLine = 0,
    ownsSystem = 0,
}

---@param _self MockObject
---@param sysId integer
---@return number
PolitiesMock.shareOf = function(_self, sysId)
    return shareMap[sysId] or 0
end
---@param _self MockObject
---@param sysId integer
---@return { id: string, share: number }[]
PolitiesMock.sharesOf = function(_self, sysId)
    cacheCounts.sharesOf = cacheCounts.sharesOf + 1
    return { { id = "player", share = shareMap[sysId] or 0 } }
end
---@param _self MockObject
---@param sysId integer
---@return string
PolitiesMock.sharesLine = function(_self, sysId)
    cacheCounts.sharesLine = cacheCounts.sharesLine + 1
    return sharesLineMap[sysId] or "None"
end

PlayerFaction.founded = true
PlayerFaction.name = "Vanguard Syndicate"
rawset(PlayerFaction, "ownsSystem",
    ---@param _self PlayerFaction
    ---@param sysId integer
    ---@return boolean
    function(_self, sysId)
        cacheCounts.ownsSystem = cacheCounts.ownsSystem + 1
        return ownedMap[sysId] == true
    end)
rawset(PlayerFaction, "ownedSystems", function()
    ---@type integer[]
    local out = {}
    for id, yes in pairs(ownedMap) do
        if yes then out[#out + 1] = id end
    end
    return out
end)
PlayerFaction.claimable = function() return { 2 } end
---@param _self PlayerFaction
---@param sysId integer
---@return boolean
PlayerFaction.canClaim = function(_self, sysId)
    return sysId == 2 and not ownedMap[2]
end
PlayerFaction.claimCost = function() return 50000 end
PlayerFaction.claimStanding = function() return {} end
---@param _self PlayerFaction
---@param sysId integer
---@return boolean, string|nil
PlayerFaction.claim = function(_self, sysId)
    ownedMap[sysId] = true
    sharesLineMap[sysId] = "You 75%  ·  Concord 25%"
    PolitiesMock.ledger[sysId] = { charter = 0.05 }
    return true, nil
end

-- Cold render in "empire" mode populates cache
resetCapture()
FactionsTab(mockStation, 1600, 900)

-- Verify influence row ordering: held systems first (Sirius 60% before Vega 40%), then Altair 70%, Deneb excluded
---@type integer|nil, integer|nil, integer|nil
local idxSirius, idxVega, idxAltair = nil, nil, nil
local foundDeneb = false
for idx, text in ipairs(capture.texts) do
    if text == "Sirius" and not idxSirius then idxSirius = idx end
    if text == "Vega" and not idxVega then idxVega = idx end
    if text == "Altair" and not idxAltair then idxAltair = idx end
    if text == "Deneb" then foundDeneb = true end
end
check(idxSirius ~= nil and idxVega ~= nil and idxAltair ~= nil and idxSirius < idxVega and idxVega < idxAltair,
    "influenceList sorts held systems first (Sirius > Vega) then unheld by descending share (Altair)")
check(not foundDeneb, "influenceList excludes unheld systems below 0.5% share (Deneb)")
check(anyContains(capture.texts, "contracts +5.0%  ·  bounties +3.0%  ·  trade +2.0%"),
    "ledgerText formats top 3 entries sorted descending")
check(anyContains(capture.texts, "nothing lately: your share fades"),
    "ledgerText shows fade message when ledger is empty")

-- Steady-state frames within 0.25s refresh window: zero sorts, zero sharesOf/sharesLine, minimal ownsSystem
cacheCounts.sort = 0
cacheCounts.sharesOf = 0
cacheCounts.sharesLine = 0
cacheCounts.ownsSystem = 0

local origSort = table.sort
rawset(table, "sort", function(t, cmp)
    cacheCounts.sort = cacheCounts.sort + 1
    return origSort(t, cmp)
end)

local steadyOk, steadyErr = pcall(function()
    for step = 1, 5 do
        mockGame.simTime = 200.0 + step * 0.04
        resetCapture()
        FactionsTab(mockStation, 1600, 900)
    end
end)
rawset(table, "sort", origSort)

check(steadyOk, "steady-state FactionsTab renders without error" .. (steadyErr and (" (" .. tostring(steadyErr) .. ")") or ""))
check(cacheCounts.sort == 0, "steady-state frames perform 0 table.sort calls (got " .. cacheCounts.sort .. ")")
check(cacheCounts.sharesOf == 0, "steady-state frames perform 0 Polities:sharesOf calls (got " .. cacheCounts.sharesOf .. ")")
check(cacheCounts.sharesLine == 0, "steady-state frames perform 0 Polities:sharesLine calls (got " .. cacheCounts.sharesLine .. ")")
check(cacheCounts.ownsSystem == 5,
    "steady-state frames do not call PlayerFaction:ownsSystem in influenceList (expected 5 from currentSystem, got " .. cacheCounts.ownsSystem .. ")")

-- Mutate underlying data within refresh window -> still cached until 0.25s elapses
PolitiesMock.ledger[1] = { relief = 0.09 }
sharesLineMap[1] = "You 49%  ·  Concord 51%"
mockGame.simTime = 200.24
resetCapture()
FactionsTab(mockStation, 1600, 900)
check(anyContains(capture.texts, "contracts +5.0%  ·  bounties +3.0%  ·  trade +2.0%"),
    "retains cached ledger string while within 0.25s refresh interval")

-- Advance simTime past 0.25s -> refreshes automatically
mockGame.simTime = 200.26
resetCapture()
FactionsTab(mockStation, 1600, 900)
check(anyContains(capture.texts, "relief +9.0%"),
    "refreshes ledger string once 0.25s refresh interval elapses")
check(anyContains(capture.texts, "You 49%  ·  Concord 51%"),
    "refreshes sharesLine once 0.25s refresh interval elapses")

-- Immediate invalidation on CLAIM at the exact same simTime
mockGame.simTime = 200.30
resetCapture()
capture.clickPattern = "CLAIM "
FactionsTab(mockStation, 1600, 900)

-- Next frame at SAME simTime (0s elapsed) must reflect Altair as HELD ahead of Sirius
resetCapture()
FactionsTab(mockStation, 1600, 900)
local idxAltairAfter, idxSiriusAfter = nil, nil
for idx, text in ipairs(capture.texts) do
    if text == "Altair" and not idxAltairAfter then idxAltairAfter = idx end
    if text == "Sirius" and not idxSiriusAfter then idxSiriusAfter = idx end
end
check(idxAltairAfter ~= nil and idxSiriusAfter ~= nil and idxAltairAfter < idxSiriusAfter,
    "claiming Altair immediately invalidates cache and promotes Altair ahead of Sirius at same simTime")
check(anyContains(capture.texts, "charter +5.0%"),
    "claiming Altair immediately refreshes cached ledger text at same simTime")

-- Immediate invalidation on diplomacy actions (signTruce, signPact, declareWar)
PolitiesMock.list = {
    { id = "p1", kind = "security", name = "Concord", short = "Concord", color = { 0.5, 0.7, 1.0 }, isPlayer = false },
}
FactionsMock.polities = function()
    return PolitiesMock
end
PlayerFaction.diplomacyStatus = function()
    return {
        stance = "rivalry",
        truceRemaining = 0,
        canTruce = true,
        truceCost = 1000,
        canPact = true,
        pactCost = 1000,
        canDeclareWar = true,
    }
end
PlayerFaction.signTruce = function()
    PolitiesMock.ledger[1] = { truce_event = 0.07 }
    return true, nil
end
PlayerFaction.signPact = function()
    PolitiesMock.ledger[1] = { pact_event = 0.08 }
    return true, nil
end
PlayerFaction.declareWar = function()
    PolitiesMock.ledger[1] = { war_event = 0.06 }
    return true, nil
end

local diplomacyChecks = {
    { button = "TRUCE ", expected = "truce_event +7.0%", label = "signTruce" },
    { button = "PACT ", expected = "pact_event +8.0%", label = "signPact" },
    { button = "WAR", expected = "war_event +6.0%", label = "declareWar" },
}
for _, dc in ipairs(diplomacyChecks) do
    -- Switch to galaxy mode
    resetCapture()
    capture.clickPattern = "FACTIONS"
    FactionsTab(mockStation, 1600, 900)

    -- Trigger diplomacy action at same simTime
    resetCapture()
    capture.clickPattern = dc.button
    FactionsTab(mockStation, 1600, 900)

    -- Switch back to empire mode at same simTime
    resetCapture()
    capture.clickPattern = "YOUR FACTION"
    FactionsTab(mockStation, 1600, 900)

    -- Render empire mode at same simTime and verify immediate invalidation
    resetCapture()
    FactionsTab(mockStation, 1600, 900)
    check(anyContains(capture.texts, dc.expected),
        dc.label .. " immediately invalidates influence cache at same simTime")
end

print(string.format("\ntest-station-tabs: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
