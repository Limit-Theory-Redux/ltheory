--[[----------------------------------------------------------------------------
  test-industry-tab-caches: headless LuaJIT unit & regression tests for
  version-stamped manager and view caches backing the docked Industry tab.

  Usage (from the repository root):
      luajit tools/tests/test-industry-tab-caches.lua

  Exit status 1 on any assertion failure.
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-industry%-tab%-caches%.lua$")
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
local searchQuery = ""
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
HeadlessEnv.setGlobal("Resource", {
    Exists = function() return false end,
})
HeadlessEnv.setGlobal("ResourceType", {
    Tex2D = 1,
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
    return { text = noop, paragraph = noop }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.ItemTooltip", function()
    return { link = noop, show = noop, linkHeldMouse = function() return false end }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.TextEntry", function()
    return {
        text = function() return { render = noop } end,
        number = function() return { render = noop } end,
        search = function() return { render = noop } end,
        query = function() return searchQuery end,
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
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
local ShoppingList = require("Modules.Economy.Managers.ShoppingList")
local MarketEvents = require("Modules.Economy.Managers.MarketEvents")
local ProfessionTracks = require("Modules.Progression.ProfessionTracks")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local StationFrame = require("UI.HmGui.Views.Gameplay.StationFrame")
local Shared = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local industryTab = require("UI.HmGui.Views.Gameplay.StationTabs.Industry")

local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

-- Find a deterministic reprocessable sample ore and recipes for tests
local sampleOre = nil ---@type ItemDefinition|nil
for _, def in pairs(Items.byName) do
    if def.group == "Ore"
        and PlayerFactories:reprocessPreview(nil, "1:1", def.id, 100) ~= nil
        and (sampleOre == nil or def.id < sampleOre.id)
    then
        sampleOre = def
    end
end
assert(sampleOre ~= nil, "Expected at least one reprocessable Ore item in Items registry")

local allRecipes = Productions:getAll()
assert(#allRecipes >= 100, "Expected full recipe catalog")

local sampleFactoryRecipe = nil ---@type ProductionDefinition|nil
local unownedRecipe = nil ---@type ProductionDefinition|nil
PlayerBlueprints:reset()
for _, r in ipairs(allRecipes) do
    if PlayerFactories.isRentable(r) then
        if not sampleFactoryRecipe and r.inputs and #r.inputs >= 1 then
            sampleFactoryRecipe = r
        end
        if not unownedRecipe and not PlayerBlueprints:owns(r.id) then
            unownedRecipe = r
        end
    end
end
assert(sampleFactoryRecipe ~= nil and unownedRecipe ~= nil, "Expected rentable and unowned recipes")

------------------------------------------------------------------------------
-- 1. StockComponent.version monotonic counter
------------------------------------------------------------------------------
do
    local s = StockComponent(1000)
    check(s.version == 0, "StockComponent starts with version 0")
    s:add(sampleOre.id, 0)
    check(s.version == 0, "StockComponent:add(0) does not increment version")
    s:add(sampleOre.id, 10)
    check(s.version == 1, "StockComponent:add increments version")
    s:restore(sampleOre.id, 5)
    check(s.version == 2, "StockComponent:restore increments version")
    s:remove(sampleOre.id, 0)
    check(s.version == 2, "StockComponent:remove(0) does not increment version")
    s:remove(sampleOre.id, 4)
    check(s.version == 3, "StockComponent:remove increments version")
    s:set(sampleOre.id, 11) -- already 11
    check(s.version == 3, "StockComponent:set with unchanged value does not increment version")
    s:set(sampleOre.id, 20)
    check(s.version == 4, "StockComponent:set with new value increments version")
    s:clear()
    check(s.version == 5, "StockComponent:clear increments version when non-empty")
    s:clear()
    check(s.version == 5, "StockComponent:clear does not increment version when already empty")

    local other = StockComponent(1000)
    s:add(sampleOre.id, 10)
    local vSrc, vDst = s.version, other.version
    s:moveTo(other, sampleOre.id, 5, 0)
    check(s.version > vSrc and other.version > vDst, "StockComponent:moveTo increments both source and destination versions")
end

------------------------------------------------------------------------------
-- 2. ShoppingList.version and requirements() memoization
------------------------------------------------------------------------------
do
    PlayerCargo:reset()
    PlayerFactories:reset()
    ShoppingList:reset()
    local v0 = ShoppingList.version
    ShoppingList:addRecipe(sampleFactoryRecipe.id, 2)
    check(ShoppingList.version > v0, "ShoppingList:addRecipe increments version")
    local v1 = ShoppingList.version
    ShoppingList:setQty(sampleFactoryRecipe.id, 3)
    check(ShoppingList.version > v1, "ShoppingList:setQty increments version")
    local v2 = ShoppingList.version
    ShoppingList:removeRecipe(sampleFactoryRecipe.id)
    check(ShoppingList.version > v2, "ShoppingList:removeRecipe increments version")
    local v3 = ShoppingList.version
    ShoppingList:clear()
    check(ShoppingList.version > v3, "ShoppingList:clear increments version")
    local v4 = ShoppingList.version
    ShoppingList:restore({ entries = { { recipeId = sampleFactoryRecipe.id, qty = 2 } } })
    check(ShoppingList.version > v4, "ShoppingList:restore increments version")

    local req1 = ShoppingList:requirements("1:1")
    local req2 = ShoppingList:requirements("1:1")
    check(req1 == req2, "ShoppingList:requirements returns cached summary on steady-state call")

    local firstInput = sampleFactoryRecipe.inputs[1].item
    local need1 = ShoppingList:itemNeed(firstInput.id, "1:1")
    check(need1 ~= nil and need1.have == 0, "ShoppingList:itemNeed reflects initial 0 stock")

    -- Mutating hangar stock invalidates requirements cache
    local hangar = PlayerFactories:hangar("1:1")
    hangar:add(firstInput.id, 5)
    local req3 = ShoppingList:requirements("1:1")
    check(req3 ~= req1, "ShoppingList:requirements invalidates on hangar StockComponent mutation")
    local need2 = ShoppingList:itemNeed(firstInput.id, "1:1")
    check(need2 ~= nil and need2.have == 5, "ShoppingList:itemNeed reflects updated hangar stock")

    -- Mutating ship hold stock invalidates requirements cache
    local hold = PlayerCargo:get()
    hold:add(firstInput.id, 3)
    local req4 = ShoppingList:requirements("1:1")
    check(req4 ~= req3, "ShoppingList:requirements invalidates on ship hold StockComponent mutation")
    local need3 = ShoppingList:itemNeed(firstInput.id, "1:1")
    check(need3 ~= nil and need3.have == 8, "ShoppingList:itemNeed reflects updated hold stock")

    -- Reset invalidates cache and bumps version
    local v5 = ShoppingList.version
    ShoppingList:reset()
    check(ShoppingList.version > v5, "ShoppingList:reset increments version")
    local req5 = ShoppingList:requirements("1:1")
    check(req5 ~= req4 and #req5.list == 0, "ShoppingList:reset clears cached requirements")
end

------------------------------------------------------------------------------
-- 3. PlayerBlueprints.version monotonic counter
------------------------------------------------------------------------------
do
    PlayerWallet:reset()
    PlayerWallet:add(10000000, "test")
    local v0 = PlayerBlueprints.version
    PlayerBlueprints:reset()
    check(PlayerBlueprints.version > v0, "PlayerBlueprints:reset increments version")

    local v1 = PlayerBlueprints.version
    local ok = PlayerBlueprints:buyLicense(unownedRecipe)
    check(ok == true and PlayerBlueprints.version > v1, "PlayerBlueprints:buyLicense increments version")

    local v2 = PlayerBlueprints.version
    local okDup = PlayerBlueprints:buyLicense(unownedRecipe)
    check(okDup == false and PlayerBlueprints.version == v2, "Failed buyLicense does not increment version")

    local v3 = PlayerBlueprints.version
    PlayerBlueprints:grantCopy(sampleFactoryRecipe.id, 2)
    check(PlayerBlueprints.version > v3, "PlayerBlueprints:grantCopy increments version")

    local v4 = PlayerBlueprints.version
    local consumed = PlayerBlueprints:consumeCopy(sampleFactoryRecipe.id)
    check(consumed == true and PlayerBlueprints.version > v4, "PlayerBlueprints:consumeCopy increments version")

    local v5 = PlayerBlueprints.version
    PlayerBlueprints:recordCompletion(unownedRecipe.id)
    check(PlayerBlueprints.version > v5, "PlayerBlueprints:recordCompletion increments version for owned recipe")
end

------------------------------------------------------------------------------
-- 4. PlayerFactories:offered & PlayerStations:recipes caching
------------------------------------------------------------------------------
local stationKey = "1:1"
local stationStock = StockComponent()
local stationProd = ProductionComponent()
local stationBook = OrderBookComponent()
local station = {
    id = 1,
    name = "Test Hub",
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
StationTradeSystem:stock(station --[[@as StationEntity]], HeadlessEnv.createRNG(7) --[[@as RNG]], {})

do
    PlayerFactories:reset()
    PlayerStations:reset()

    local getAllCalls = 0
    local origGetAll = Productions.getAll
    rawset(Productions, "getAll", function(self)
        getAllCalls = getAllCalls + 1
        return origGetAll(self)
    end)

    local off1 = PlayerFactories:offered(station --[[@as Entity]], stationKey)
    local callsAfterFirst = getAllCalls
    local off2 = PlayerFactories:offered(station --[[@as Entity]], stationKey)
    check(off1 == off2, "PlayerFactories:offered returns cached table reference for NPC station")
    check(getAllCalls == callsAfterFirst, "PlayerFactories:offered performs 0 Productions:getAll calls on cache hit")

    -- Side effect: record.rentableLines is still updated when archetype changes
    station.stationArchetype = "trade_hub"
    local expectedLines = PlayerFactories:totalLines(stationKey, station --[[@as Entity]])
    PlayerFactories:offered(station --[[@as Entity]], stationKey)
    check(PlayerFactories:at(stationKey).rentableLines == expectedLines,
        "PlayerFactories:offered preserves record.rentableLines update side effect")
    station.stationArchetype = "industrial_hub"

    -- Outpost recipes cached by kind
    local anchor = { id = "o:1:1", position = { x = 0, y = 0, z = 0 } }
    local out1 = PlayerStations:deploy("refinery", 1, anchor, "Solis")
    local out2 = PlayerStations:deploy("refinery", 1, anchor, "Solis")
    assert(out1 and out2)
    local k1, k2 = PlayerStations.keyOf(out1.id), PlayerStations.keyOf(out2.id)
    local r1 = PlayerStations:recipes(k1)
    local callsAfterOutpost1 = getAllCalls
    local r2 = PlayerStations:recipes(k2)
    check(r1 == r2, "PlayerStations:recipes returns cached table for same outpost kind")
    check(getAllCalls == callsAfterOutpost1, "PlayerStations:recipes performs 0 Productions:getAll calls on cache hit")

    rawset(Productions, "getAll", origGetAll)
end

------------------------------------------------------------------------------
-- 5. PlayerFactories:reprocessableOres & reprocessableOreCount caching
------------------------------------------------------------------------------
do
    PlayerFactories:reset()
    PlayerCargo:reset()
    ProfessionTracks:reset()
    local hangar = PlayerFactories:hangar(stationKey)
    hangar:add(sampleOre.id, 100)

    local previewCalls = 0
    local origPreview = PlayerFactories.reprocessPreview
    rawset(PlayerFactories, "reprocessPreview", function(self, st, k, id, units)
        previewCalls = previewCalls + 1
        return origPreview(self, st, k, id, units)
    end)

    local ores1 = PlayerFactories:reprocessableOres(station --[[@as Entity]], stationKey)
    check(previewCalls == 1, "First reprocessableOres call builds preview once")
    local ores2 = PlayerFactories:reprocessableOres(station --[[@as Entity]], stationKey)
    check(ores1 == ores2 and previewCalls == 1, "Second steady-state reprocessableOres call reuses cache with 0 preview builds")
    check(PlayerFactories:reprocessableOreCount(stationKey) == #ores1,
        "reprocessableOreCount matches #reprocessableOres")

    -- Mutating hangar invalidates cache
    hangar:add(sampleOre.id, 50)
    local ores3 = PlayerFactories:reprocessableOres(station --[[@as Entity]], stationKey)
    check(ores3 ~= ores1 and previewCalls == 2 and ores3[1].total == 150,
        "reprocessableOres invalidates on hangar StockComponent mutation")

    -- Mutating ship hold invalidates cache
    PlayerCargo:get():add(sampleOre.id, 25)
    local ores4 = PlayerFactories:reprocessableOres(station --[[@as Entity]], stationKey)
    check(ores4 ~= ores3 and previewCalls == 3 and ores4[1].total == 175,
        "reprocessableOres invalidates on ship hold StockComponent mutation")

    rawset(PlayerFactories, "reprocessPreview", origPreview)
end

------------------------------------------------------------------------------
-- 6. StationTabs.industry steady-state caching & invalidation
------------------------------------------------------------------------------
do
    HeadlessEnv.setGlobal("Meridian", {
        currentSystemId = 1,
        simTime = nowClock,
        docked = { key = stationKey, entity = station, faction = "p1" },
        galaxy = { systems = { [1] = { id = 1, name = "Solis", ruleset = { name = "Frontier" } } } },
        notify = noop,
    })

    PlayerWallet:reset()
    PlayerWallet:add(10000000, "test")
    PlayerCargo:reset()
    PlayerFactories:reset()
    PlayerBlueprints:reset()
    ShoppingList:reset()
    MarketEvents:reset()
    ProfessionTracks:reset()
    MarketEvents.liveSystem = 1
    MarketEvents.now = nowClock

    local hangar = PlayerFactories:hangar(stationKey)
    hangar:add(sampleOre.id, 100)
    ShoppingList:addRecipe(sampleFactoryRecipe.id, 2)

    Shared.state.industry.mode = "manufacture"
    Shared.state.industry.filter = "all"
    Shared.state.industry.buildableOnly = false
    Shared.state.industry.buildListOnly = false
    searchQuery = ""
    local sort = StationFrame.sorter("recipes", "profit", false)
    sort.key = "profit"
    sort.asc = false

    local sortCalls, getAllCalls, previewCalls = 0, 0, 0
    local origSortRows = StationFrame.sortRows
    local origGetAll = Productions.getAll
    local origPreview = PlayerFactories.reprocessPreview
    rawset(StationFrame, "sortRows", function(rows, s, by, tie)
        sortCalls = sortCalls + 1
        return origSortRows(rows, s, by, tie)
    end)
    rawset(Productions, "getAll", function(self)
        getAllCalls = getAllCalls + 1
        return origGetAll(self)
    end)
    rawset(PlayerFactories, "reprocessPreview", function(self, st, k, id, units)
        previewCalls = previewCalls + 1
        return origPreview(self, st, k, id, units)
    end)

    -- Frame 1: builds caches
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 1, "Frame 1 sorts recipe rows once")
    check(previewCalls == 0, "Manufacture mode performs 0 reprocessPreview builds even on frame 1")

    -- Steady-state frames: 0 scans, 0 sorts, 0 previews
    local getAllBefore = getAllCalls
    for _ = 1, 10 do
        industryTab(station --[[@as Entity]], 1800, 960)
    end
    check(sortCalls == 1, "Steady-state frames perform 0 StationFrame.sortRows calls")
    check(getAllCalls == getAllBefore, "Steady-state frames perform 0 Productions:getAll scans")
    check(previewCalls == 0, "Steady-state manufacture frames perform 0 reprocessPreview builds")

    -- Invalidation 1: Buying a license
    local okLic = PlayerBlueprints:buyLicense(unownedRecipe)
    check(okLic == true, "License purchase succeeded")
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 2, "Buying a license invalidates recipeViewCache on next frame")

    -- Invalidation 2: Hangar stock mutation (e.g. Buy Missing / job output)
    hangar:add(sampleFactoryRecipe.inputs[1].item.id, 10)
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 3, "Hangar StockComponent mutation invalidates recipeViewCache on next frame")

    -- Invalidation 3: Ship hold mutation
    PlayerCargo:get():add(sampleFactoryRecipe.inputs[1].item.id, 5)
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 4, "Ship hold StockComponent mutation invalidates recipeViewCache on next frame")

    -- Invalidation 4: Background job completion (recordCompletion)
    PlayerBlueprints:recordCompletion(unownedRecipe.id)
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 5, "PlayerBlueprints:recordCompletion invalidates recipeViewCache on next frame")

    -- Invalidation 5: ShoppingList edit
    ShoppingList:setQty(sampleFactoryRecipe.id, 4)
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 6, "ShoppingList mutation invalidates recipeViewCache on next frame")

    -- Invalidation 6: Filter & search query changes
    Shared.state.industry.filter = "parts"
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 7, "Filter change invalidates recipeViewCache")
    Shared.state.industry.filter = "all"
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 8, "Restoring filter invalidates recipeViewCache")

    searchQuery = "steel"
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 9, "Search query change invalidates recipeViewCache")
    searchQuery = ""
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 10, "Clearing search query invalidates recipeViewCache")

    -- Invalidation 7: Station stock change when sort.key == "profit"
    stationStock:add(sampleFactoryRecipe.inputs[1].item.id, 25)
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 11, "Station stock mutation invalidates recipeViewCache when sort.key == 'profit'")

    -- Invalidation 8: Active market event change when sort.key == "profit"
    MarketEvents.events[#MarketEvents.events + 1] = {
        id = 99,
        kind = "fire",
        systemId = 1,
        items = { [sampleFactoryRecipe.inputs[1].item.id] = true },
        factor = 1.5,
        startsAt = 50,
        endsAt = 250,
        title = "Test Fire",
        text = "Test",
    }
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 12, "Active market event invalidates recipeViewCache when sort.key == 'profit'")
    MarketEvents.events = {}
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 13, "Ending market event invalidates recipeViewCache when sort.key == 'profit'")

    -- Invalidation 9: Industrialist profession rank-up
    ProfessionTracks:addXp("industrialist", 500)
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 14, "Industrialist discountMultiplier change invalidates recipeViewCache")

    -- Non-profit sort ignores station stock changes
    sort.key = "name"
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 15, "Changing sort key to 'name' invalidates recipeViewCache")
    stationStock:add(sampleFactoryRecipe.inputs[1].item.id, 25)
    industryTab(station --[[@as Entity]], 1800, 960)
    check(sortCalls == 15, "Station stock mutation does NOT rebuild cache when sort.key ~= 'profit'")

    -- Reprocess mode caches previews on steady-state frames
    Shared.state.industry.mode = "reprocess"
    industryTab(station --[[@as Entity]], 1800, 960)
    check(previewCalls == 1, "Reprocess mode builds previews on first frame")
    for _ = 1, 5 do
        industryTab(station --[[@as Entity]], 1800, 960)
    end
    check(previewCalls == 1, "Reprocess mode performs 0 preview builds on steady-state frames")

    rawset(StationFrame, "sortRows", origSortRows)
    rawset(Productions, "getAll", origGetAll)
    rawset(PlayerFactories, "reprocessPreview", origPreview)
end

print(string.format("test-industry-tab-caches: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
