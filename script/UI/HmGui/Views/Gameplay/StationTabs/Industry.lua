local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local PlayerWallet, PlayerCargo = S.PlayerWallet, S.PlayerCargo
local MarketSystem, StationTradeSystem = S.MarketSystem, S.StationTradeSystem
local PlayerStations, PlayerFactories, PlayerBlueprints = S.PlayerStations, S.PlayerFactories, S.PlayerBlueprints
local ProductionDefinition, MarketEvents = S.ProductionDefinition, S.MarketEvents
local StationFrame, state = S.StationFrame, S.state
local Economy = require("Modules.Economy.Components")
local ShoppingList = require("Modules.Economy.Managers.ShoppingList")
local ProfessionTracks = require("Modules.Progression.ProfessionTracks")
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
local TextEntry = require("UI.HmGui.Components.TextEntry")
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local grouped, truncate, truncateAffix = StationFrame.grouped, StationFrame.truncate, StationFrame.truncateAffix
local button, rule = StationFrame.button, StationFrame.rule
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify, panelled = S.game, S.stationKey, S.notify, S.panelled

local StationTabs = {}
------------------------------------------------------------------------------
-- Industry: Direct Ore Reprocessing, Blueprint Library (with Mastery & BPCs),
-- live material checklist with one-click "Buy Missing", and Active Jobs.

---@class (exact) IndustryRecipeRow
---@field recipe ProductionDefinition
---@field canRuns integer
---@field profit number

local RECIPE_FILTERS = {
    { id = "all", label = "ALL" },
    { id = "owned", label = "OWNED" },
    { id = "parts", label = "PARTS" },
    { id = "gear", label = "GEAR" },
    { id = "ships", label = "SHIPS" },
}

---@param e IndustryRecipeRow
---@return string
local function recipeNameKey(e)
    return (e.recipe.displayName or ""):lower()
end

---@param e IndustryRecipeRow
---@return number
local function recipeProfitKey(e)
    return e.profit
end

---@param e IndustryRecipeRow
---@return integer
local function recipeRunsKey(e)
    return e.canRuns
end

local RECIPE_SORT_BY = {
    name = recipeNameKey,
    profit = recipeProfitKey,
    runs = recipeRunsKey,
}

---@return integer count, number sig, integer|nil liveSystem
local function marketEventSignature()
    local liveSystem = MarketEvents.liveSystem
    if not liveSystem then return 0, 0, nil end
    local events = MarketEvents.events
    if not events or #events == 0 then return 0, 0, liveSystem end
    local now = MarketEvents.now or 0
    local count = 0
    local sig = 0
    for i = 1, #events do
        local e = events[i]
        if e.systemId == liveSystem then
            count = count + 1
            local w = MarketEvents.weight(e, now)
            sig = sig + (e.id or i) * 1009 + (e.factor or 1) * 31 + w * 1000003
        end
    end
    return count, sig, liveSystem
end

local recipeViewCache = {
    valid = false,
    ---@type Entity|nil
    station = nil,
    ---@type string|nil
    stationKey = nil,
    outpost = false,
    ---@type ProductionDefinition[]|nil
    allRecipes = nil,
    blueprintVersion = -1,
    ---@type StockComponent|nil
    hangar = nil,
    hangarVersion = -1,
    ---@type StockComponent|nil
    hold = nil,
    holdVersion = -1,
    shoppingVersion = -1,
    ---@type string|nil
    filter = nil,
    buildableOnly = false,
    buildListOnly = false,
    ---@type string|nil
    query = nil,
    ---@type string|nil
    sortKey = nil,
    sortAsc = false,
    discountMult = -1,
    ---@type StockComponent|nil
    stationStock = nil,
    stationStockVersion = -1,
    marketEventCount = -1,
    marketEventSig = 0,
    ---@type integer|nil
    marketEventSystem = nil,
    ---@type IndustryRecipeRow[]
    rows = {},
}

---@param recipe ProductionDefinition
---@return "ships"|"gear"|"parts"
local function recipeCategory(recipe)
    if recipe.class == ProductionDefinition.Class.Hullworks then return "ships" end
    local out = recipe.outputs and recipe.outputs[1] and recipe.outputs[1].item
    if out and (out.group == "Module" or out.group == "Weapon") then return "gear" end
    if out and (out.group == "Ship Hull" or out.group == "Constructs") then return "ships" end
    return "parts"
end

---@param entries { item: ItemDefinition, count: number }[]|nil
---@param station Entity|nil
---@return integer
local function recipeValue(entries, station)
    local total = 0
    if entries then
        for _, e in ipairs(entries) do
            local p = station and StationTradeSystem:basePrice(station, e.item.id)
                or e.item.startEquilibriumPrice or Config.game.trade.defaultPrice
            total = total + p * e.count
        end
    end
    return math.floor(total + 0.5)
end

---@param station Entity
---@param W number
---@param H number
function StationTabs.industry(station, W, H)
    local g = game()
    local key = stationKey()
    if not key then
        panelled("INDUSTRY", "not docked", nil, W, H)
        return
    end
    local st = state.industry
    local shopReq = ShoppingList:requirements(key)
    local shopCount = ShoppingList:count()
    local outpost = PlayerStations.isOwnedKey(key)
    local hangar = PlayerFactories:hangar(key)
    local allRecipes = PlayerFactories:offered(station, key)
    local oreCount = PlayerFactories:reprocessableOreCount(key)
    local yield, taxRate = PlayerFactories:reprocessRates(station, key)

    local gap = 24
    local leftW = math.floor(W * 0.44)
    local rightW = W - leftW - gap

    -- LEFT PANEL: Manufacturing Blueprints, Ore Reprocessing, Reverse Eng., or Build List
    StationFrame.panel(leftW, H)
    StationFrame.titleBar("INDUSTRY",
        outpost and "your outpost · 0% tax"
            or string.format("reprocess %d%% · fee %d%%", math.floor(yield * 100 + 0.5), math.floor(taxRate * 100 + 0.5)),
        function()
            if button("RECIPES", { height = 28, size = 12, pad = 10,
                    kind = st.mode == "manufacture" and "primary" or nil }) then
                st.mode = "manufacture"
            end
            local blLabel = shopCount > 0 and string.format("BUILD LIST (%d)", shopCount) or "BUILD LIST"
            if button(blLabel, { height = 28, size = 12, pad = 10,
                    kind = st.mode == "buildlist" and "primary" or nil }) then
                st.mode = "buildlist"
            end
            local oreLabel = oreCount > 0 and string.format("REPROCESS (%d)", oreCount) or "REPROCESS"
            if button(oreLabel, { height = 28, size = 12, pad = 10,
                    kind = st.mode == "reprocess" and "primary" or nil }) then
                st.mode = "reprocess"
            end
            if button("REVERSE ENG.", { height = 28, size = 12, pad = 10,
                    kind = st.mode == "research" and "primary" or nil }) then
                st.mode = "research"
            end
        end)

    if st.mode == "buildlist" then
        local Productions = require("Shared.Registries.Productions")
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setPadding(px(20), px(10))
        Gui:setSpacing(px(12))
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        txt("Queued recipes & expanded material checklist (highlighted across Market & Industry).", F.BODY, 12, C.SUB)
        if shopCount > 0 then
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            if button("CLEAR ALL", { height = 26, size = StationFrame.type.caption, pad = 10 }) then
                ShoppingList:clear()
                notify("Cleared build list.", true)
            end
            Gui:endContainer()
        end
        Gui:endContainer()
        rule()

        if shopCount == 0 then
            StationFrame.empty(leftW, "Build list is empty",
                "Select any recipe in RECIPES and click + BUILD LIST to track materials across Industry and Market.",
                "info")
        else
            -- Queued Recipes
            Gui:beginVerticalContainer()
            Gui:setPadding(px(16), px(8))
            Gui:setSpacing(px(6))
            txt(string.format("QUEUED RECIPES (%d)", shopCount), F.BODY_SEMI, 11, C.DIM)
            for _, entry in ipairs(ShoppingList.entries) do
                local r = Productions:getDefinition(entry.recipeId)
                if r then
                    local outItem = r.outputs and r.outputs[1] and r.outputs[1].item
                    Gui:beginStackContainer()
                    Gui:setFixedWidth(px(leftW - 32))
                    Gui:beginHorizontalContainer()
                    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                    Gui:setSpacing(px(6))
                    if outItem then
                        ItemTooltip.link(outItem, { font = F.BODY_SEMI, size = px(13), maxChars = 28 })
                    else
                        txt(truncate(r.displayName, leftW - 32 - 132, F.BODY_SEMI, 13), F.BODY_SEMI, 13, C.TEXT)
                    end
                    Gui:endContainer()
                    Gui:beginHorizontalContainer()
                    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
                    Gui:setSpacing(px(4))
                    if button("-", { height = 24, width = 24, size = 12 }) then
                        ShoppingList:setQty(r.id, entry.qty - 1)
                    end
                    cell(34, "×" .. tostring(entry.qty), F.MONO, 12, C.VALUE, AlignHorizontal.Center)
                    if button("+", { height = 24, width = 24, size = 12 }) then
                        ShoppingList:setQty(r.id, entry.qty + 1)
                    end
                    if button("×", { height = 24, width = 26, size = StationFrame.type.caption }) then
                        ShoppingList:removeRecipe(r.id)
                    end
                    Gui:endContainer()
                    Gui:endContainer()
                end
            end
            Gui:endContainer()
            rule()

            -- Expanded Material Requirements
            local needW, statusW = 110, 90
            local matW = math.max(160, leftW - 28 - 40 - needW - statusW)
            StationFrame.columns({
                { matW, "REQUIRED MATERIAL" },
                { needW, "HAVE / NEED", RIGHT },
                { statusW, "STATUS", RIGHT },
            })
            local rowH = 38
            local vis = math.max(3, math.floor((H - 220 - shopCount * 30) / (rowH + 1)))
            local first, last = StationFrame.list("indBuildList", #shopReq.list, vis, rowH + 1)
            for i = first, last do
                local m = shopReq.list[i]
                StationFrame.row(rowH, false)
                Gui:beginHorizontalContainer()
                Gui:setFixedWidth(px(matW))
                Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:setSpacing(px(6))
                ItemTooltip.link(m.item, { font = F.BODY_SEMI, size = px(13), maxChars = 26 })
                if m.isIntermediate then
                    txt("CRAFT", F.MONO, StationFrame.type.mono, C.ACCENT)
                end
                Gui:endContainer()
                cell(needW, string.format("%s / %s", grouped(m.have), grouped(m.needed)), F.MONO, 12,
                    m.missing > 0 and C.WARN or C.GAIN, RIGHT)
                cell(statusW, m.missing > 0 and ("SHORT " .. grouped(m.missing)) or "READY", F.BODY_SEMI, StationFrame.type.caption,
                    m.missing > 0 and C.WARN or C.GAIN, RIGHT)
                StationFrame.endRow()
            end
            StationFrame.endList()
            StationFrame.more(#shopReq.list, last, 20)
        end
    elseif st.mode == "research" then
        local DataResearch = require("Modules.Economy.Managers.DataResearch")
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setPadding(px(20), px(10))
        Gui:setSpacing(px(12))
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        txt("Decode salvaged data and relics into recipe runs, Mk II modules and anomaly leads.", F.BODY, 13, C.SUB)
        Gui:endContainer()
        rule()

        local qtyW, actW = 92, 128
        local nameW = leftW - 40 - 32 - qtyW - actW
        StationFrame.columns({
            { nameW, "DATA ITEM & REWARDS" },
            { qtyW, "ON HAND", RIGHT },
            { actW, "ACTION", RIGHT },
        })
        local programs = DataResearch.list(key) --[[@as { have: integer, def: ItemDefinition, program: { item: string, cost: integer, bpcRuns: integer[], rareModChance: number, label: string, desc: string, revealLead: string, xp: number, summary: string } }[] ]]
        local rowH = 48
        local vis = math.max(3, math.floor((H - 180) / (rowH + 1)))
        local first, last = StationFrame.list("indResearch", #programs, vis, rowH + 1)
        if #programs == 0 then
            StationFrame.empty(leftW, "No programs to run",
                "Recovered data from wrecks and anomalies unlocks programs that decode it into recipes.", "info")
        else
            for i = first, last do
                local row = programs[i]
                local canRun = row.have >= row.program.cost
                StationFrame.row(rowH, false)
                Gui:beginVerticalContainer()
                Gui:setFixedWidth(px(nameW))
                txt(string.format("%s  (uses %d)", row.def.displayName, row.program.cost), F.BODY_SEMI, 14, canRun and C.TEXT or C.DIM)
                txt(row.program.summary, F.BODY, StationFrame.type.caption, C.SUB)
                Gui:endContainer()
                cell(qtyW, tostring(row.have), F.MONO, 14, canRun and C.GAIN or C.DIM, RIGHT)
                Gui:beginHorizontalContainer()
                Gui:setFixedWidth(px(actW))
                Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
                if button("DECODE", { height = 28, size = 12, pad = 12, kind = canRun and "primary" or nil, enabled = canRun }) then
                    local ok, msg = DataResearch.decode(g, key, row.program)
                    notify(msg, ok, ok and "industry_craft" or nil)
                end
                Gui:endContainer()
                StationFrame.endRow()
            end
        end
        StationFrame.endList()
        StationFrame.more(#programs, last, 20)
    elseif st.mode == "reprocess" then
        local ores = PlayerFactories:reprocessableOres(station, key)
        -- Direct Ore Reprocessing view
        -- Material and product share what the number columns leave, the
        -- material a little more (its name is the row's subject); each
        -- clips its names to the width it gets.
        local feeW, profitW, actW = 74, 92, 108
        local nameSpace = math.max(300, leftW - 28 - 64 - feeW - profitW - actW)
        local oreW = math.floor(nameSpace * 0.56)
        local prodW = nameSpace - oreW
        local oreChars = math.max(14, math.floor((oreW - 36) / 7.5))
        local prodChars = math.max(12, math.floor(prodW / 7.5))
        StationFrame.columns({
            { oreW, "MATERIAL" },
            { prodW, "PRODUCT" },
            { feeW, "FEE", RIGHT },
            { profitW, "PROFIT", RIGHT },
            { actW, "ACTION", RIGHT },
        })
        local rowH = StationFrame.CARD
        local vis = math.max(3, math.floor((H - 134) / (rowH + 1)))
        local first, last = StationFrame.list("indReprocess", #ores, vis, rowH + 1)
        if #ores == 0 then
            StationFrame.empty(leftW, "Nothing to reprocess",
                "Mine rocks, salvage hulks or buy ore on the Market; raw ore, salvage and waste in your hold or storage show here.",
                "asteroid")
        else
            for i = first, last do
                local row = ores[i]
                local prev = row.preview
                local outs = prev and prev.outputs or {}
                local hasBatch = prev and prev.batches > 0
                local fee = prev and prev.tax or 0
                local profit = nil
                if prev and hasBatch then
                    local oreUsed = prev.oreUsed or (prev.batches * (row.orePerBatch or 1))
                    local inVal = recipeValue({ { item = row.item, count = oreUsed } }, station)
                    local outVal = recipeValue(outs, station)
                    profit = outVal - inVal - fee
                end

                StationFrame.row(rowH)
                StationFrame.itemTwoLine(oreW, row.item, string.format("%s on hand", grouped(row.total)), oreChars)

                -- Product column: hoverable primary product link + quantity/extra outputs
                Gui:beginVerticalContainer()
                Gui:setFixedWidth(px(prodW))
                Gui:setSpacing(px(1))
                if #outs > 0 then
                    local firstOut = outs[1]
                    ItemTooltip.link(firstOut.item, { font = F.BODY_SEMI, size = px(13), maxChars = prodChars })
                    local subParts = { "×" .. grouped(firstOut.count) }
                    for j = 2, #outs do
                        subParts[#subParts + 1] = string.format("%s ×%s", outs[j].item.displayName, grouped(outs[j].count))
                    end
                    txt(truncate(table.concat(subParts, "  ·  "), prodW, F.BODY, 12), F.BODY, 12, C.DIM)
                else
                    txt(string.format("Need %d for 1 batch", row.orePerBatch or 1), F.BODY, 12, C.DIM)
                end
                Gui:endContainer()

                -- Fee column
                local feeText = not hasBatch and "-" or (fee > 0 and StationFrame.credits(fee) or "FREE")
                cell(feeW, feeText, F.MONO, 12, not hasBatch and C.DIM or (fee == 0 and C.GAIN or C.SUB), RIGHT)

                -- Profit column
                local profitText = profit ~= nil and StationFrame.creditsSigned(profit) or "-"
                local profitCol = profit == nil and C.DIM or (profit >= 0 and C.GAIN or C.WARN)
                cell(profitW, profitText, F.MONO, 12, profitCol, RIGHT)

                -- Action column (right-aligned under ACTION header)
                Gui:beginHorizontalContainer()
                Gui:setFixedWidth(px(actW))
                Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
                local canRep = hasBatch and (fee == 0 or PlayerWallet:has(fee))
                if button("REPROCESS", { height = 30, size = 12, pad = 10, kind = canRep and "primary" or nil, enabled = canRep }) then
                    local ok, msg = PlayerFactories:reprocess(station, key, row.item.id, row.total)
                    notify(msg, ok, ok and "industry_reprocess" or nil)
                end
                Gui:endContainer()
                StationFrame.endRow()
            end
        end
        StationFrame.endList()
        StationFrame.more(#ores, last, 20)
    else
        -- Blueprint filter bar + Buildable now checkbox toggle
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setPadding(px(20), px(9))
        Gui:setSpacing(px(8))
        for _, f in ipairs(RECIPE_FILTERS) do
            if button(f.label, { height = 26, size = 12, pad = 10,
                    kind = st.filter == f.id and "primary" or nil }) then
                st.filter = f.id
            end
        end
        local buildLabel = (st.buildableOnly and "☑ " or "☐ ") .. "BUILDABLE"
        if button(buildLabel, { height = 26, size = 12, pad = 10,
                kind = st.buildableOnly and "on" or nil }) then
            st.buildableOnly = not st.buildableOnly
        end
        if shopCount > 0 then
            local blFilterLabel = (st.buildListOnly and "☑ " or "☐ ") .. "BUILD LIST"
            if button(blFilterLabel, { height = 26, size = 12, pad = 10,
                    kind = st.buildListOnly and "on" or nil }) then
                st.buildListOnly = not st.buildListOnly
            end
        else
            st.buildListOnly = false
        end
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        StationFrame.search("recipes", 150, "Search recipes")
        Gui:endContainer()
        Gui:endContainer()
        rule()

        local query = StationFrame.query("recipes")
        local sort = StationFrame.sorter("recipes", "name")
        local hold = PlayerCargo:get()
        local blueprintVersion = PlayerBlueprints.version or 0
        local hangarVersion = hangar and (hangar.version or 0) or -1
        local holdVersion = hold and (hold.version or 0) or -1
        local shoppingVersion = ShoppingList.version or 0
        local buildableOnly = st.buildableOnly == true
        local buildListOnly = st.buildListOnly == true
        local sortAsc = sort.asc == true
        local discountMult = ProfessionTracks:discountMultiplier("industrialist")
        local sortProfit = sort.key == "profit"
        local stationStock = sortProfit and station and station:get(Economy.Stock) or nil
        local stationStockVersion = stationStock and (stationStock.version or 0) or -1
        local evCount, evSig, evSystem = 0, 0, nil
        if sortProfit then
            evCount, evSig, evSystem = marketEventSignature()
        end

        local cacheHit = recipeViewCache.valid
            and recipeViewCache.station == station
            and recipeViewCache.stationKey == key
            and recipeViewCache.outpost == outpost
            and recipeViewCache.allRecipes == allRecipes
            and recipeViewCache.blueprintVersion == blueprintVersion
            and recipeViewCache.hangar == hangar
            and recipeViewCache.hangarVersion == hangarVersion
            and recipeViewCache.hold == hold
            and recipeViewCache.holdVersion == holdVersion
            and recipeViewCache.shoppingVersion == shoppingVersion
            and recipeViewCache.filter == st.filter
            and recipeViewCache.buildableOnly == buildableOnly
            and recipeViewCache.buildListOnly == buildListOnly
            and recipeViewCache.query == query
            and recipeViewCache.sortKey == sort.key
            and recipeViewCache.sortAsc == sortAsc
            and recipeViewCache.discountMult == discountMult
            and (not sortProfit or (
                recipeViewCache.stationStock == stationStock
                and recipeViewCache.stationStockVersion == stationStockVersion
                and recipeViewCache.marketEventCount == evCount
                and recipeViewCache.marketEventSig == evSig
                and recipeViewCache.marketEventSystem == evSystem
            ))

        if not cacheHit then
            ---@type IndustryRecipeRow[]
            local filtered = {}
            for _, r in ipairs(allRecipes) do
                local owned = outpost or PlayerBlueprints:canBuild(r.id)
                local cat = recipeCategory(r)
                local catOk = st.filter == "all"
                    or (st.filter == "owned" and owned)
                    or st.filter == cat
                local blOk = (not buildListOnly) or (shopReq.relevantRecipes[r.id] == true)
                if catOk and blOk and StationFrame.matches(query, r.displayName) then
                    local canRuns = PlayerFactories:runsPossible(key, r, true)
                    if not buildableOnly or canRuns >= 1 then
                        -- (the profit, priced off the market, only when sorting on it)
                        local profit = 0
                        if sortProfit then
                            local copy = not (outpost or PlayerBlueprints:owns(r.id)) and PlayerBlueprints:copyRuns(r.id) > 0
                            profit = recipeValue(r.outputs, station) - recipeValue(r.inputs, station)
                                - PlayerFactories:feeFor(r, key, copy)
                        end
                        filtered[#filtered + 1] = { recipe = r, canRuns = canRuns, profit = profit }
                    end
                end
            end
            StationFrame.sortRows(filtered, sort, RECIPE_SORT_BY, recipeNameKey)
            recipeViewCache.valid = true
            recipeViewCache.station = station
            recipeViewCache.stationKey = key
            recipeViewCache.outpost = outpost
            recipeViewCache.allRecipes = allRecipes
            recipeViewCache.blueprintVersion = blueprintVersion
            recipeViewCache.hangar = hangar
            recipeViewCache.hangarVersion = hangarVersion
            recipeViewCache.hold = hold
            recipeViewCache.holdVersion = holdVersion
            recipeViewCache.shoppingVersion = shoppingVersion
            recipeViewCache.filter = st.filter
            recipeViewCache.buildableOnly = buildableOnly
            recipeViewCache.buildListOnly = buildListOnly
            recipeViewCache.query = query
            recipeViewCache.sortKey = sort.key
            recipeViewCache.sortAsc = sortAsc
            recipeViewCache.discountMult = discountMult
            recipeViewCache.stationStock = stationStock
            recipeViewCache.stationStockVersion = stationStockVersion
            recipeViewCache.marketEventCount = evCount
            recipeViewCache.marketEventSig = evSig
            recipeViewCache.marketEventSystem = evSystem
            recipeViewCache.rows = filtered
        end
        local filtered = recipeViewCache.rows

        local profitW, statusW = 88, 96
        local bpW = math.max(200, leftW - 28 - 48 - profitW - statusW - 20)
        StationFrame.columns({
            { bpW, "RECIPE", nil, "name" },
            { profitW, "PROFIT", RIGHT, "profit" },
            { statusW + 20, "LICENSE", RIGHT },
        }, nil, sort)
        local rowH = 48
        local vis = math.max(3, math.floor((H - 180) / (rowH + 1)))
        local first, last = StationFrame.list("indRecipes", #filtered, vis, rowH + 1)
        if #filtered == 0 then
            StationFrame.empty(leftW, "No recipes match", "Pick another filter or clear the search.", "info")
        else
            for i = first, last do
                local entry = filtered[i]
                local r, canRuns = entry.recipe, entry.canRuns
                local owned = outpost or PlayerBlueprints:owns(r.id)
                local bpcRuns = PlayerBlueprints:copyRuns(r.id)
                local useCopyRow = (not owned and bpcRuns > 0)
                local selected = st.recipeId == r.id
                ---@type string, Color
                local licLabel, licColor
                if outpost then
                    licLabel, licColor = "Outpost", C.VALUE
                elseif useCopyRow then
                    licLabel, licColor = string.format("%d run%s", bpcRuns, bpcRuns == 1 and "" or "s"), C.ACCENT
                elseif owned then
                    local m = PlayerBlueprints:mastery(r.id)
                    licLabel = m.tier
                    licColor = m.tier == "Master" and C.VALUE or (m.tier == "Skilled" and C.GAIN or C.SUB)
                else
                    licLabel, licColor = StationFrame.credits(PlayerBlueprints.licenseCost(r)), C.DIM
                end
                local rowFee = PlayerFactories:feeFor(r, key, useCopyRow)
                local rowProfit = recipeValue(r.outputs, station) - recipeValue(r.inputs, station) - rowFee

                local _, clicked = StationFrame.row(rowH, selected)
                local outItem = r.outputs and r.outputs[1]
                local outNeed = outItem and outItem.item and shopReq.items[outItem.item.id] or nil
                local queuedQty = ShoppingList:qtyFor(r.id)
                Gui:beginHorizontalContainer()
                Gui:setFixedWidth(px(bpW))
                Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:setSpacing(px(4))
                if outItem and outItem.item then
                    ItemTooltip.link(outItem.item, { font = F.BODY_SEMI, size = px(13), maxChars = math.floor(bpW / 8) - 6 })
                    if (outItem.count or 1) > 1 then
                        txt("×" .. grouped(outItem.count), F.MONO, StationFrame.type.mono, C.DIM)
                    end
                else
                    local recNameW = (queuedQty > 0 or (outNeed and outNeed.missing > 0)) and math.max(80, bpW - 80) or bpW
                    txt(truncate(r.displayName, recNameW, F.BODY_SEMI, 13), F.BODY_SEMI, 13, (owned or bpcRuns > 0) and C.TEXT or C.SUB)
                end
                if queuedQty > 0 then
                    txt("★×" .. tostring(queuedQty), F.MONO, StationFrame.type.mono, C.VALUE)
                elseif outNeed and outNeed.missing > 0 then
                    txt("★NEED " .. grouped(outNeed.missing), F.MONO, StationFrame.type.mono, C.WARN)
                end
                Gui:endContainer()
                cell(profitW, StationFrame.creditsSigned(rowProfit), F.MONO, 12,
                    rowProfit >= 0 and C.GAIN or C.WARN, RIGHT)
                cell(statusW + 20, licLabel, F.BODY_SEMI, 12, licColor, RIGHT)
                StationFrame.endRow()
                if clicked then
                    st.recipeId = r.id
                    st.runs = math.max(1, math.min(st.runs or 1, math.max(1, canRuns)))
                end
            end
        end
        StationFrame.endList()
        StationFrame.more(#filtered, last, 20)
    end
    StationFrame.endPanel()

    -- Find selected blueprint (default to first owned/buildable recipe)
    local chosen = nil
    for _, r in ipairs(allRecipes) do
        if r.id == st.recipeId then chosen = r break end
    end
    if not chosen then
        for _, r in ipairs(allRecipes) do
            if PlayerBlueprints:canBuild(r.id) and PlayerFactories:runsPossible(key, r, true) > 0 then
                chosen = r break
            end
        end
        chosen = chosen or allRecipes[1]
        st.recipeId = chosen and chosen.id or nil
        st.runs = 1
    end

    -- RIGHT COLUMN: Blueprint Detail (top) + Active Jobs (bottom)
    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(rightW), px(H))
    Gui:setSpacing(px(16))

    local detailH = math.floor((H - 16) * 0.62)
    local jobsH = H - detailH - 16

    -- TOP: Selected Blueprint Detail
    StationFrame.panel(rightW, detailH, { pad = 22, padY = 18, spacing = 10 })
    if not chosen then
        txt("Select a recipe on the left.", F.BODY, 15, C.DIM)
    else
        local owned = outpost or PlayerBlueprints:owns(chosen.id)
        local bpcRuns = PlayerBlueprints:copyRuns(chosen.id)
        local mastery = PlayerBlueprints:mastery(chosen.id)
        local useCopy = (not owned and bpcRuns > 0)
        local speedMult = useCopy and PlayerBlueprints.copyBonus().speedMult or (mastery.speedMult or 1.0)
        local runSecs = math.max(1, math.ceil(chosen.duration / (Config.game.production.timeScale * speedMult)))
        local fee = PlayerFactories:feeFor(chosen, key, useCopy)
        local inCost = recipeValue(chosen.inputs, station)
        local outVal = recipeValue(chosen.outputs, station)
        local profit = outVal - inCost - fee

        -- Header: hoverable [Product] link on the first line with license/mastery badge on the right
        local chosenOut = chosen.outputs and chosen.outputs[1]
        local chosenLabel = (chosenOut and chosenOut.item and chosenOut.item.displayName) or chosen.displayName
        Gui:beginStackContainer()
        Gui:setFixedWidth(px(rightW - 44))
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(8))
        if chosenOut and chosenOut.item then
            ItemTooltip.link(chosenOut.item, { font = F.HEAD, size = px(20), maxChars = 34 })
            if (chosenOut.count or 1) > 1 then
                txt("×" .. grouped(chosenOut.count), F.MONO, 14, C.SUB)
            end
        else
            txt(chosenLabel:upper(), F.HEAD, 20, C.TEXT)
        end
        Gui:endContainer()
        ---@type string, Color
        local badgeText, badgeColor
        if outpost then
            badgeText, badgeColor = "OUTPOST LINE", C.VALUE
        elseif useCopy then
            badgeText, badgeColor = string.format("%d run%s", bpcRuns, bpcRuns == 1 and "" or "s"), C.ACCENT
        elseif owned then
            badgeText = mastery.nextTier
                and string.format("%s  ·  %d/%d runs to %s", mastery.tier, mastery.runs, mastery.nextRuns,
                    mastery.nextTier)
                or string.format("%s (%d run%s)", mastery.tier, mastery.runs, mastery.runs == 1 and "" or "s")
            badgeColor = mastery.tier == "Master" and C.VALUE or (mastery.tier == "Skilled" and C.GAIN or C.SUB)
        else
            badgeText, badgeColor = "UNLICENSED", C.WARN
        end
        txt(badgeText, F.MONO, 12, badgeColor)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()

        -- Economics summary strip (includes buildable runs folded from the list)
        local canBuildRuns = PlayerFactories:runsPossible(key, chosen, true)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(18))
        StationFrame.stat("INPUT COST", StationFrame.credits(inCost), C.SUB, nil, 15)
        StationFrame.stat("OUTPUT VALUE", StationFrame.credits(outVal), C.TEXT, nil, 15)
        StationFrame.stat("EST. PROFIT", StationFrame.creditsSigned(profit),
            profit >= 0 and C.GAIN or C.WARN, nil, 15)
        StationFrame.stat("RUN TIME", runSecs .. "s", C.VALUE, nil, 15)
        StationFrame.stat("CAN BUILD", canBuildRuns > 0 and ("×" .. tostring(canBuildRuns)) or "0",
            canBuildRuns > 0 and C.GAIN or C.DIM, nil, 15)
        StationFrame.stat("STATION FEE", fee > 0 and StationFrame.credits(fee) or "FREE",
            fee == 0 and C.GAIN or C.SUB, nil, 15)
        Gui:endContainer()
        rule()

        -- Material checklist (hangar + docked ship hold)
        local hold = PlayerCargo:get()
        local runs = math.max(1, (st.runs or 1) --[[@as integer]])
        ---@type { item: ItemDefinition, short: integer }[]
        local missingItems = {}
        local totalMissingCost = 0
        txt(string.format("MATERIALS FOR %d RUN%s", runs, runs == 1 and "" or "S"), F.BODY_SEMI, 12, C.DIM)
        for _, inp in ipairs(chosen.inputs) do
            local need = inp.count * runs
            local have = hangar:count(inp.item.id) + (hold and hold:count(inp.item.id) or 0)
            local short = math.max(0, need - have)
            if short > 0 then
                missingItems[#missingItems + 1] = { item = inp.item, short = short }
                local ask = MarketSystem:quote(station, inp.item.id)
                local unitP = (ask and ask.ask) or StationTradeSystem:basePrice(station, inp.item.id)
                totalMissingCost = totalMissingCost + math.ceil(unitP * short)
            end
            Gui:beginStackContainer()
            Gui:setFixedWidth(px(rightW - 44))
            Gui:beginHorizontalContainer()
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            ItemTooltip.link(inp.item, { font = F.BODY, size = px(13), maxChars = 34 })
            Gui:endContainer()
            txt(string.format("%d / %d", have, need), F.MONO, 13, short > 0 and C.WARN or C.GAIN)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
        end

        rule()

        -- Action bar: Buy License OR Run selector + Buy Missing + Start Job + Build List
        if not owned and bpcRuns <= 0 then
            local licCost = PlayerBlueprints.licenseCost(chosen)
            local canBuy = PlayerWallet:has(licCost)
            Gui:beginHorizontalContainer()
            Gui:setSpacing(px(12))
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            if button(string.format("BUY LICENSE  ·  %s", StationFrame.credits(licCost)), {
                    kind = "primary", height = 40, size = 14, pad = 18, enabled = canBuy }) then
                local ok, why = PlayerBlueprints:buyLicense(chosen)
                if ok then S.UIJuice.gain("research", { title = chosenLabel, note = "LICENSE ACQUIRED" }) end
                notify(ok and ("Licensed: " .. chosenLabel) or StationFrame.failureText("Cannot license", why),
                    ok, ok and "trade_buy" or nil)
            end
            if button("+ BUILD LIST", { height = 36, size = 12, pad = 12 }) then
                ShoppingList:addRecipe(chosen.id, runs)
                notify(string.format("Added %s ×%d to Build List.", chosenLabel, runs), true)
            end
            txt("Permanent license · levels up as you craft", F.BODY, 13, C.DIM)
            Gui:endContainer()
        else
            local free = PlayerFactories:freeLines(key, station)
            local canRuns = PlayerFactories:runsPossible(key, chosen, true)
            Gui:beginHorizontalContainer()
            Gui:setSpacing(px(10))
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            txt("RUNS", F.BODY_SEMI, 12, C.DIM)
            if button("-", { height = 34, width = 32, size = 14 }) then
                st.runs = math.max(1, runs - 1)
            end
            local maxRuns = useCopy and bpcRuns or 999
            Gui:beginStackContainer()
            Gui:setFixedSize(px(64), px(34))
            Gui:setBackgroundColor(C.TILE)
            Gui:setBorderWidth(px(1))
            Gui:setBorderColor(C.RULE)
            Gui:setChildrenAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
            TextEntry.number("industryRuns", runs, {
                width = px(64),
                size = px(15),
                color = C.TEXT,
                selection = C.SELECT,
                align = { AlignHorizontal.Center, AlignVertical.Center },
            }, function(n) st.runs = n end, 1, maxRuns):render()
            Gui:endContainer()
            if button("+", { height = 34, width = 32, size = 14 }) then
                st.runs = math.min(maxRuns, runs + 1)
            end
            if canRuns > 1 and button("MAX (" .. canRuns .. ")", { height = 34, size = 12, pad = 10 }) then
                st.runs = useCopy and math.min(canRuns, bpcRuns) or canRuns
            end

            if button("+ BUILD LIST", { height = 34, size = 12, pad = 10 }) then
                ShoppingList:addRecipe(chosen.id, runs)
                notify(string.format("Added %s ×%d to Build List.", chosenLabel, runs), true)
            end

            if #missingItems > 0 then
                local buyLabel = string.format("BUY MISSING (~%s)", StationFrame.credits(totalMissingCost))
                if button(buyLabel, { height = 34, size = 12, pad = 12, enabled = PlayerWallet:has(totalMissingCost) }) then
                    local boughtAll = true
                    for _, m in ipairs(missingItems) do
                        local res = MarketSystem:buyAtMarket(station, key, m.item.id, m.short)
                        if not res or (res.filled or 0) < m.short then boughtAll = false end
                        if res and (res.filled or 0) > 0 then
                            S.UIJuice.gain("buy", { key = "bought:" .. m.item.id, amount = res.filled,
                                label = m.item.displayName or "?", note = "PURCHASED" })
                        end
                    end
                    notify(boughtAll and "Bought missing materials into storage."
                        or "Some materials were unavailable on this station's market.", boughtAll,
                        boughtAll and "trade_buy" or nil)
                end
            end

            local canStart = free > 0 and canRuns >= 1
            local startLabel = free <= 0 and "NO FREE LINES"
                or "START JOB"
            if button(startLabel, { kind = "primary", height = 36, size = 13, pad = 16, enabled = canStart }) then
                local ok, why = PlayerFactories:lease(key, chosen.id, runs, useCopy, true)
                notify(ok and string.format("Started %s (%d run%s).", chosenLabel, runs, runs == 1 and "" or "s")
                    or StationFrame.failureText("Cannot start job", why), ok, ok and "industry_craft" or nil)
            end
            Gui:endContainer()
        end
    end
    StationFrame.endPanel()

    -- BOTTOM: Active Jobs
    local leases = PlayerFactories:status(key)
    local totalLines = PlayerFactories:totalLines(key, station)
    StationFrame.panel(rightW, jobsH)
    StationFrame.titleBar("ACTIVE JOBS", string.format("%d of %d lines in use", #leases, totalLines))
    local jRowH = 48
    local jVis = math.max(1, math.floor((jobsH - 86) / (jRowH + 1)))
    local jFirst, jLast = StationFrame.list("indJobs", #leases, jVis, jRowH + 1)
    if #leases == 0 then
        StationFrame.empty(rightW, "No jobs running", "Reprocess ore, or pick a recipe above and start a line.",
            "worker")
    else
        local barW, stopW = 160, 82
        local jNameW = rightW - 40 - 32 - barW - stopW
        for i = jFirst, jLast do
            local lease = leases[i]
            ---@type string
            local statusStr
            if lease.running then
                statusStr = string.format("Building · %d%%", math.floor(lease.progress * 100))
            elseif not lease.crewed then
                statusStr = "Waiting: no station crew"
            elseif lease.hangarFull then
                local store = PlayerFactories:hangar(key)
                statusStr = string.format("Paused: storage full (%s / %s m³), see Storage tab",
                    grouped(math.floor(store:getUsedVolume() + 0.5)), grouped(store:getCapacity() or 0))
            else
                statusStr = "Waiting: " .. (PlayerFactories:missingFor(key, lease.recipe) or "inputs")
            end
            local runsTxt = lease.runs and string.format(" (%d left)", lease.runs) or " (repeating)"
            StationFrame.row(jRowH)
            StationFrame.twoLine(jNameW, truncateAffix("", lease.recipe.displayName, runsTxt, jNameW, F.BODY_SEMI, 14),
                truncate(statusStr, jNameW, F.BODY, 12), C.TEXT, F.BODY_SEMI)
            Gui:beginVerticalContainer()
            Gui:setFixedWidth(px(barW))
            Gui:setSpacing(px(4))
            StationFrame.bar(barW, 10, lease.progress, lease.running and C.VALUE or C.WARN)
            Gui:endContainer()
            Gui:beginStackContainer()
            Gui:setFixedWidth(px(stopW))
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            if button("STOP", { height = 28, size = StationFrame.type.caption, pad = 10 }) then
                PlayerFactories:release(key, lease.index)
                notify("Job stopped.")
            end
            Gui:endContainer()
            StationFrame.endRow()
        end
    end
    StationFrame.endList()
    StationFrame.more(#leases, jLast, 20)
    StationFrame.endPanel()

    Gui:endContainer()
end


return StationTabs.industry
