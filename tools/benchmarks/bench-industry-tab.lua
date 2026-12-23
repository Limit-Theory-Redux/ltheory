--[[----------------------------------------------------------------------------
  bench-industry-tab: benchmark steady-state frames of StationTabs.industry
  with all 179 recipes, an active shopping list, reprocessable ores on hand,
  and profit sorting enabled.

  Usage (from the repository root):
      luajit tools/benchmarks/bench-industry-tab.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]benchmarks[/\\]bench%-industry%-tab%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({
    repoRoot = repoRoot,
    loadGameConfig = true,
    quietWarn = true,
})

local nowClock = 100.0
HeadlessEnv.setGlobal("TimeStamp", {
    Now = function()
        local captured = nowClock
        return {
            ---@param other { _t?: number }
            ---@return number
            getDifference = function(_, other) return captured - (other._t or 0) end,
            getElapsed = function() return nowClock - captured end,
            _t = captured,
        }
    end,
})
HeadlessEnv.setGlobal("Window", {
    width = function() return 1920 end,
    height = function() return 1080 end,
})
HeadlessEnv.setGlobal("AlignHorizontal", { Left = 1, Center = 2, Right = 3, Stretch = 4 })
HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2, Bottom = 3, Stretch = 4 })
HeadlessEnv.setGlobal("FocusType", { Mouse = 1 })
HeadlessEnv.setGlobal("MouseControl", { Left = 1 })
HeadlessEnv.setGlobal("Input", {
    mouse = function()
        return {
            isPressed = function() return false end,
            isDown = function() return false end,
            position = function() return { x = 0, y = 0 } end,
            scroll = function() return 0 end,
        }
    end,
    isPressed = function() return false end,
    isDown = function() return false end,
    isKeyboardAltDown = function() return false end,
    isKeyboardShiftDown = function() return false end,
})
local noop = function() end
local zeroVec = { x = 0, y = 0 }
local sizeVec = { x = 100, y = 100 }
HeadlessEnv.setGlobal("Gui", setmetatable({
    beginStackContainer = noop,
    beginHorizontalContainer = noop,
    beginVerticalContainer = noop,
    endContainer = noop,
    setFixedWidth = noop,
    setFixedHeight = noop,
    setFixedSize = noop,
    setPadding = noop,
    setPaddingEx = noop,
    setMarginEx = noop,
    setSpacing = noop,
    setAlignment = noop,
    setChildrenAlignment = noop,
    setBorderWidth = noop,
    setAlpha = noop,
    setBackgroundColor = noop,
    setBorderColor = noop,
    setClip = noop,
    arc = noop,
    isMouseOver = function() return false end,
    containerPos = function() return zeroVec end,
    containerSize = function() return sizeVec end,
    containerScale = function() return 1.0 end,
}, { __index = function() return noop end }))

-- Stub UI-only rendering modules not needed for logic/layout benchmarking
HeadlessEnv.setPreload("Render.Cache", function()
    return {
        ---@param name string
        ---@param size number|nil
        ---@return { name: string, size: number|nil, getSize: fun(self: { name: string, size: number|nil }, s: string|nil): { x: number, y: number, z: number, w: number } }
        Font = function(name, size)
            return {
                name = name,
                size = size,
                ---@param s string|nil
                ---@return { x: number, y: number, z: number, w: number }
                getSize = function(_, s)
                    local h = size or 14
                    return { x = 0, y = 0, z = #(s or "") * h * 0.5, w = h }
                end,
            }
        end,
    }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.RichText", function()
    return { text = noop }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.ItemTooltip", function()
    return { link = noop, show = noop, linkHeldMouse = function() return false end }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.TextEntry", function()
    return {
        text = function() return { render = noop } end,
        number = function() return { render = noop } end,
        search = function() return { render = noop } end,
        query = function() return "" end,
    }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.LineIcon", function()
    return { draw = noop }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Motion", function()
    return {
        now = function() return nowClock end,
        press = function() return 0 end,
        mix = function(a) return a end,
        key = function(base) return base end,
        flash = function() return 0 end,
        appear = function() return 1 end,
        hover = function() return 0 end,
        spring = function(_, target) return target end,
    }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.UIJuice", function()
    return { gain = noop }
end)
HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return { play = noop, cue = noop }
end)
HeadlessEnv.setPreload("Shared.Audio.FeedbackCue", function()
    return { emit = noop }
end)
HeadlessEnv.setPreload("Modules.Progression.Academy", function()
    return { note = noop }
end)

require("Shared.Definitions")

local Productions = require("Shared.Registries.Productions")
local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local StockComponent = require("Modules.Economy.Components.StockComponent")
local ProductionComponent = require("Modules.Economy.Components.ProductionComponent")
local OrderBookComponent = require("Modules.Economy.Components.OrderBookComponent")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
local ShoppingList = require("Modules.Economy.Managers.ShoppingList")
local MarketEvents = require("Modules.Economy.Managers.MarketEvents")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local StationFrame = require("UI.HmGui.Views.Gameplay.StationFrame")
local Shared = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local industryTab = require("UI.HmGui.Views.Gameplay.StationTabs.Industry")

local stationKey = "1:1"
local stationStock = StockComponent()
local stationProd = ProductionComponent()
local stationBook = OrderBookComponent()
local station = {
    id = 1,
    name = "Bench Hub",
    isTradeHub = true,
    stationArchetype = "industrial_hub",
    systemHostility = 1,
    systemRuleset = "Frontier",
    isValid = function() return true end,
    get = function(_, comp)
        if comp == Economy.Stock then return stationStock end
        if comp == Economy.Production then return stationProd end
        if comp == Economy.OrderBook then return stationBook end
        return nil
    end,
    add = function(_, inst)
        if inst == stationStock then return stationStock end
        return inst
    end,
}

-- Populate station stock so basePrice exercises scarcity math
local rng = HeadlessEnv.createRNG(42)
StationTradeSystem:stock(station --[[@as StationEntity]], rng --[[@as RNG]], {})

HeadlessEnv.setGlobal("Meridian", {
    currentSystemId = 1,
    simTime = nowClock,
    docked = { key = stationKey, entity = station, faction = "p1" },
    galaxy = { systems = { [1] = { id = 1, name = "Solis", ruleset = { name = "Frontier" } } } },
    notify = noop,
})

PlayerWallet:reset()
PlayerWallet:add(500000, "bench")
PlayerCargo:reset()
PlayerFactories:reset()
PlayerBlueprints:reset()
ShoppingList:reset()
MarketEvents:reset()
MarketEvents.liveSystem = 1
MarketEvents.now = nowClock

local hangar = PlayerFactories:hangar(stationKey)
local hold = PlayerCargo:get()
-- Seed ores and refined inputs so both reprocessableOres and runsPossible do real work
for _, def in pairs(Items.byName) do
    if def.group == "Ore" then
        hangar:add(def.id, 120)
        hold:add(def.id, 40)
    elseif def.group == "Refined Materials" or def.group == "Components" then
        hangar:add(def.id, 50)
    end
end

-- Queue a couple of multi-step recipes into ShoppingList
local allRecipes = Productions:getAll()
local queued = 0
for _, r in ipairs(allRecipes) do
    if r.class == "Hullworks" or r.class == "Factory" then
        if r.inputs and #r.inputs >= 2 then
            ShoppingList:addRecipe(r.id, 2)
            queued = queued + 1
            if queued >= 3 then break end
        end
    end
end

-- Configure profit sorting on the Industry recipe list
Shared.state.industry.mode = "manufacture"
Shared.state.industry.filter = "all"
Shared.state.industry.buildableOnly = false
Shared.state.industry.buildListOnly = false
local sort = StationFrame.sorter("recipes", "profit", false)
sort.key = "profit"
sort.asc = false

-- Warmup
local WARMUP = 20
for _ = 1, WARMUP do
    industryTab(station --[[@as Entity]], 1800, 960)
end

-- Measure steady-state frames
local FRAMES = 300
collectgarbage("collect")
collectgarbage("stop")
local memBeforeKb = collectgarbage("count")
local t0 = os.clock()
for _ = 1, FRAMES do
    industryTab(station --[[@as Entity]], 1800, 960)
end
local elapsed = os.clock() - t0
local memAfterKb = collectgarbage("count")
collectgarbage("restart")

local offeredCount = #PlayerFactories:offered(station --[[@as Entity]], stationKey)
local msPerFrame = (elapsed * 1000.0) / FRAMES
local kbPerFrame = (memAfterKb - memBeforeKb) / FRAMES

print(string.format(
    "bench-industry-tab: recipes=%d offered=%d frames=%d total=%.2f ms (%.3f ms/frame) alloc=%.1f KB (%.2f KB/frame)",
    #allRecipes, offeredCount, FRAMES, elapsed * 1000.0, msPerFrame, memAfterKb - memBeforeKb, kbPerFrame
))
