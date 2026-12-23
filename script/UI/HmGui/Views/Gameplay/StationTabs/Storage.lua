local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local Items, PlayerCargo = S.Items, S.PlayerCargo
local MarketSystem = S.MarketSystem
local PlayerFactories = S.PlayerFactories
local StationFrame, state = S.StationFrame, S.state
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local grouped, truncate = StationFrame.grouped, StationFrame.truncate
local button, rule = StationFrame.button, StationFrame.rule
local RIGHT = AlignHorizontal.Right
local ItemActions = require("UI.HmGui.Views.Gameplay.ItemActions")
local stationKey = S.stationKey
local numberField = S.numberField
local sellNow, move, moveAll = S.sellNow, S.move, S.moveAll

local StationTabs = {}
------------------------------------------------------------------------------
-- STORAGE: the player's goods at this station (ships: the Hangar tab)

local STORAGE_FILTERS = {
    { id = "all", label = "ALL" },
    { id = "ore", label = "RESOURCES" },
    { id = "equip", label = "EQUIPMENT" },
    { id = "cons", label = "CONSUMABLES" },
    { id = "other", label = "OTHER" },
}
---@param item ItemDefinition
---@return "ore"|"equip"|"cons"|"other"
local function storageKind(item)
    local g = item.group or ""
    if g == "Ore" or g == "Raw Materials" or g == "Refined Materials" or g == "Gases" then return "ore" end
    if g == "Module" or g == "Weapon" or g == "Ship Hull" or g == "Constructs" then return "equip" end
    if g == "Consumable" or g == "Data" then return "cons" end
    return "other"
end

---@param station Entity
---@param W number
---@param H number
function StationTabs.storage(station, W, H)
    local st = state.storage
    local key = stationKey()
    local store = key and PlayerFactories:hangar(key)
    local hold = PlayerCargo:get()
    if not store then
        StationFrame.panel(W, H, { pad = 24 })
        txt("No storage here.", F.BODY, 16, C.DIM)
        StationFrame.endPanel()
        return
    end

    local midW = 132
    local leftW = math.floor((W - midW - 48) * 0.58)
    local rightW = W - midW - 48 - leftW

    local listH = H

    -- The goods (hulls are in the berths beside them: the Hangar tab)
    ---@type { item: ItemDefinition, units: integer }[]
    local all = {}
    for _, row in ipairs(store:list()) do
        if not store:isBerthed(row.item.id) then all[#all + 1] = row end
    end
    local query = StationFrame.query("storage")
    ---@type { item: ItemDefinition, units: integer }[]
    local rows = {}
    for _, row in ipairs(all) do
        if (st.filter == "all" or storageKind(row.item) == st.filter)
            and StationFrame.matches(query, row.item.displayName, row.item.group) then
            rows[#rows + 1] = row
        end
    end
    local totalValue = 0
    ---@type table<integer, number|nil>
    local priceById = {}
    for _, row in ipairs(all) do
        local q = station and MarketSystem:quote(station, row.item.id)
        local p = q and (q.bid or q.last) or 0
        priceById[row.item.id] = q and (q.bid or q.last) or nil
        totalValue = totalValue + p * row.units
    end
    local sort = StationFrame.sorter("storage", "name")
    ---@param row UIStockRow
    ---@return string
    local function name(row) return string.lower(row.item.displayName or "") end
    StationFrame.sortRows(rows, sort, {
        name = name,
        ---@param row UIStockRow
        ---@return integer
        units = function(row) return row.units or 0 end,
        ---@param row UIStockRow
        ---@return number
        mass = function(row) return (row.item.volume or row.item.mass or 0) * row.units end,
        ---@param row UIStockRow
        ---@return number
        value = function(row) return (priceById[row.item.id] or 0) * row.units end,
    }, name)

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(px(leftW))
    Gui:setSpacing(px(16))
    StationFrame.panel(leftW, listH)
    StationFrame.titleBar("STATION STORAGE", string.format("%s  ·  %s / %s m³", StationFrame.plural(#all, "stack"),
        grouped(math.floor(store:getUsedVolume() + 0.5)), grouped(store:getCapacity() or 0)))
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(12))
    local pick = StationFrame.filters(STORAGE_FILTERS, st.filter)
    if pick then st.filter = pick end
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    StationFrame.search("storage", 180, "Search storage")
    Gui:endContainer()
    Gui:endContainer()
    rule()
    local nameW = leftW - 40 - 36 - 110 - 110 - 150 - 64
    StationFrame.columns({
        { 36, "" },
        { nameW, "ITEM", nil, "name" },
        { 110, "QTY", RIGHT, "units" },
        { 110, "VOLUME", RIGHT, "mass" },
        { 150, "EST. VALUE", RIGHT, "value" },
    }, nil, sort)
    local visible = math.max(1, math.floor((listH - 62 - 56 - 36 - 50 - 24) / StationFrame.CARD))
    local first, last = StationFrame.list("storage", #rows, visible, StationFrame.CARD)
    if #rows == 0 then
        StationFrame.empty(leftW, #all == 0 and "Nothing in storage here" or "Nothing of that kind",
            #all == 0 and "Move goods from your hold with the arrows, or buy on the Market: they wait here for you."
                or "Pick another kind above, or clear the search.", "cargo")
    end
    ---@type { item: ItemDefinition, units: integer }|nil
    local menuFor = nil
    for i = first, last do
        local row = rows[i]
        local price = priceById[row.item.id]
        local hover, click = StationFrame.row(StationFrame.CARD, st.where == "storage" and st.itemId == row.item.id)
        StationFrame.badge(row.item, 36)
        StationFrame.itemTwoLine(nameW, row.item, row.item.group, 30, true)
        cell(110, grouped(row.units), F.MONO, 14, C.TEXT, RIGHT)
        local rowVol = (row.item.volume ~= nil and row.item.volume or (row.item.mass or 0)) * row.units
        cell(110, StationFrame.volume(rowVol), F.MONO, 14, C.SUB, RIGHT)
        cell(150, price and StationFrame.credits(price * row.units) or "—", F.MONO, 14, price and C.VALUE or C.DIM, RIGHT)
        StationFrame.endRow()
        if click then st.where, st.itemId, st.qty = "storage", row.item.id, nil end
        if hover and Input:mouse():isPressed(MouseControl.Right) then menuFor = row end
    end
    if menuFor then ItemActions.open(menuFor.item, "storage", menuFor.units) end
    StationFrame.endList()
    StationFrame.more(#rows, last)
    StationFrame.footer("STORAGE TOTAL", StationFrame.credits(totalValue))
    StationFrame.endPanel()

    Gui:endContainer()

    -- The transfer column
    local item = st.itemId and Items:getDefinition(st.itemId)
    local from = st.where == "hold" and hold or store
    local have = item and from:count(item.id) or 0
    if item and have == 0 then st.itemId, item = nil, nil end
    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(midW), px(H))
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setSpacing(px(14))
    txt("SELECTED", F.BODY_SEMI, 12, C.DIM)
    if item then
        StationFrame.badge(item, 44)
        txt(truncate(item.displayName, midW - 16, F.HEAD_SEMI, 15), F.HEAD_SEMI, 15, C.TEXT)
        txt(st.where == "hold" and "in your hold" or "in storage", F.BODY, 12, C.DIM)
        st.qty = math.max(1, math.min(st.qty or have, have))
        txt("QTY", F.BODY_SEMI, 12, C.DIM)
        Gui:beginStackContainer()
        Gui:setFixedSize(px(110), px(40))
        Gui:setBackgroundColor(C.TILE)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.EDGE)
        numberField("storageQty", st.qty, function(n) st.qty = math.min(n, have) end):render()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(4))
        if button("1", { width = 34, height = 30, size = 12, pad = 2 }) then st.qty = 1 end
        if button("1/2", { width = 34, height = 30, size = 12, pad = 2 }) then st.qty = math.max(1, math.floor(have / 2)) end
        if button("ALL", { width = 38, height = 30, size = StationFrame.type.caption, pad = 2 }) then st.qty = have end
        Gui:endContainer()
    else
        txt("Pick a row", F.BODY, 13, C.DIM)
    end
    if button("SHIP  →", { kind = "primary", width = 120, height = 52, size = 15,
            enabled = item ~= nil and st.where == "storage" }) and item then
        move(item, store, hold, st.qty, "to the ship")
    end
    if button("←  STORAGE", { kind = "outline", width = 120, height = 52, size = 15,
            enabled = item ~= nil and st.where == "hold" }) and item then
        move(item, hold, store, st.qty, "to storage")
    end
    if button("DEPOSIT ALL", { kind = "outline", width = 120, height = 36, size = 12,
            enabled = #hold:list() > 0 }) then
        moveAll(hold, store, "to storage")
        if st.where == "hold" then st.itemId = nil end
    end
    if item and st.where == "storage" and station then
        local kind = StationFrame.iconKind(item)
        local holdSell = kind == "ship" or kind == "module"
        if button("SELL ALL", { width = 120, height = 36, size = 12, kind = holdSell and "danger" or nil, hold = holdSell }) then
            sellNow(station, item.id, have)
        end
    end
    Gui:endContainer()

    -- The active ship and its hold
    StationFrame.activeShip(rightW, H, {
        station = station,
        selected = st.where == "hold" and st.itemId or nil,
        onPick = function(id) st.where, st.itemId, st.qty = "hold", id, nil end,
        rows = math.floor((H - 380) / StationFrame.CARD),
    })
end


return StationTabs.storage
