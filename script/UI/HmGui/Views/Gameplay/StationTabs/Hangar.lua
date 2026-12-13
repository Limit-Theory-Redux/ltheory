local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local Items, PlayerCargo = S.Items, S.PlayerCargo
local MarketSystem = S.MarketSystem
local PlayerFactories = S.PlayerFactories
local StationFrame, state = S.StationFrame, S.state
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local grouped, clip = StationFrame.grouped, StationFrame.clip
local button, rule = StationFrame.button, StationFrame.rule
local RIGHT = AlignHorizontal.Right
local ItemMenu = require("UI.HmGui.Views.Gameplay.ItemMenu")
local ItemSalvage = require("Modules.Economy.Managers.ItemSalvage")
local stationKey = S.stationKey
local numberField = S.numberField
local sellNow, move, moveAll = S.sellNow, S.move, S.moveAll

local StationTabs = {}
------------------------------------------------------------------------------
-- HANGAR

local HANGAR_FILTERS = {
    { id = "all", label = "ALL" },
    { id = "ore", label = "RESOURCES" },
    { id = "equip", label = "EQUIPMENT" },
    { id = "cons", label = "CONSUMABLES" },
    { id = "other", label = "OTHER" },
}
local function hangarKind(item)
    local g = item.group or ""
    if g == "Raw Materials" or g == "Refined Materials" or g == "Gases" or g == "Compressed Ores" then return "ore" end
    if g == "Equipment" or g == "Constructs" then return "equip" end
    if g == "Consumables" or g == "Data" then return "cons" end
    return "other"
end

function StationTabs.hangar(station, W, H)
    local st = state.hangar
    local key = stationKey()
    local store = key and PlayerFactories:hangar(key)
    local hold = PlayerCargo:get()
    if not store then
        StationFrame.panel(W, H, { pad = 24 })
        txt("No hangar here.", F.BODY, 16, C.DIM)
        StationFrame.endPanel()
        return
    end

    local midW = 132
    local leftW = math.floor((W - midW - 48) * 0.58)
    local rightW = W - midW - 48 - leftW

    -- The player's other ships and spare hulls here
    local shipCards = S.shipCards(key)
    local shipRows = math.ceil(#shipCards / 2)
    local shipsH = #shipCards > 0 and (70 + S.shipCardsHeight(shipRows)) or 0
    local listH = H - (shipsH > 0 and shipsH + 16 or 0)

    -- The station hangar (hulls are in the berths beside it: STORED SHIPS)
    local all = {}
    for _, row in ipairs(store:list()) do
        if not store:isBerthed(row.item.id) then all[#all + 1] = row end
    end
    local rows = {}
    for _, row in ipairs(all) do
        if st.filter == "all" or hangarKind(row.item) == st.filter then rows[#rows + 1] = row end
    end
    local totalValue = 0
    local priceById = {}
    for _, row in ipairs(all) do
        local q = station and MarketSystem:quote(station, row.item.id)
        local p = q and (q.bid or q.last) or 0
        priceById[row.item.id] = q and (q.bid or q.last) or nil
        totalValue = totalValue + p * row.units
    end
    st.sort = st.sort or { key = "name", asc = true }
    table.sort(rows, function(a, b)
        local va, vb
        if st.sort.key == "units" then
            va, vb = a.units or 0, b.units or 0
        elseif st.sort.key == "mass" then
            va = (a.item.mass or 0) * a.units
            vb = (b.item.mass or 0) * b.units
        elseif st.sort.key == "value" then
            va = (priceById[a.item.id] or 0) * a.units
            vb = (priceById[b.item.id] or 0) * b.units
        else
            va = string.lower(a.item.displayName or "")
            vb = string.lower(b.item.displayName or "")
        end
        if va == vb then
            return string.lower(a.item.displayName or "") < string.lower(b.item.displayName or "")
        end
        if st.sort.asc then return va < vb else return va > vb end
    end)

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(px(leftW))
    Gui:setSpacing(px(16))
    StationFrame.panel(leftW, listH)
    StationFrame.titleBar("STATION HANGAR", string.format("%d stacks  ·  %s / %s t", #all,
        grouped(store:getUsedMass()), grouped(store:getCapacity() or 0)))
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(12))
    local pick = StationFrame.filters(HANGAR_FILTERS, st.filter)
    if pick then st.filter = pick end
    Gui:endContainer()
    rule()
    local nameW = leftW - 40 - 36 - 110 - 110 - 150 - 64
    StationFrame.columns({
        { 36, "" },
        { nameW, "ITEM", nil, "name" },
        { 110, "QTY", RIGHT, "units" },
        { 110, "MASS", RIGHT, "mass" },
        { 150, "EST. VALUE", RIGHT, "value" },
    }, nil, st.sort)
    local visible = math.max(1, math.floor((listH - 62 - 56 - 36 - 50 - 24) / 56))
    local first, last = StationFrame.list("hangar", #rows, visible, 56)
    if #rows == 0 then
        Gui:beginStackContainer()
        Gui:setPadding(px(20), px(14))
        txt(#all == 0 and "Nothing in your hangar here." or "Nothing of that kind.", F.BODY, 14, C.DIM)
        Gui:endContainer()
    end
    local menuFor = nil
    for i = first, last do
        local row = rows[i]
        local price = priceById[row.item.id]
        local hover, click = StationFrame.row(56, st.where == "hangar" and st.itemId == row.item.id)
        StationFrame.badge(row.item, 36)
        StationFrame.itemTwoLine(nameW, row.item, row.item.group, 30)
        cell(110, grouped(row.units), F.MONO, 14, C.TEXT, RIGHT)
        cell(110, grouped((row.item.mass or 0) * row.units) .. " t", F.MONO, 14, C.SUB, RIGHT)
        cell(150, price and grouped(price * row.units) or "-", F.MONO, 14, price and C.CYAN or C.DIM, RIGHT)
        StationFrame.endRow()
        if click then st.where, st.itemId, st.qty = "hangar", row.item.id, nil end
        if hover and Input:mouse():isPressed(MouseControl.Right) then menuFor = row end
    end
    if menuFor then
        local r = menuFor
        local n = r.units
        local times = n > 1 and (" x" .. grouped(n)) or ""
        ItemMenu.open(r.item.displayName, {
            { label = "Salvage" .. times .. " for parts", enabled = ItemSalvage.can(r.item),
                run = function()
                    local parts = ItemSalvage.salvage(store, r.item, n, nil)
                    if parts then
                        S.notify(string.format("Salvaged %s%s: %s", r.item.displayName, times,
                            ItemSalvage.describe(parts)), { 0.55, 0.85, 0.80 })
                    end
                end },
            { label = "Move" .. times .. " to the ship", enabled = true,
                run = function() move(r.item, store, hold, n, "to the ship") end },
            { label = "Sell" .. times, enabled = station ~= nil and priceById[r.item.id] ~= nil,
                run = function() if station then sellNow(station, r.item.id, n) end end },
        })
    end
    StationFrame.endList()
    StationFrame.more(#rows, last)
    StationFrame.footer("HANGAR TOTAL", StationFrame.credits(totalValue))
    StationFrame.endPanel()

    -- Stored ships and hulls
    if shipsH > 0 then
        StationFrame.panel(leftW, shipsH, { pad = 20, padY = 16, spacing = 12 })
        txt("STORED SHIPS", F.HEAD, 16, C.SUB)
        S.drawShipCards(shipCards, leftW - 40, 2)
        StationFrame.endPanel()
    end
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
        txt(clip(item.displayName, 16), F.HEAD_SEMI, 15, C.AMBER)
        txt(st.where == "hold" and "in your hold" or "in the hangar", F.BODY, 12, C.DIM)
        st.qty = math.max(1, math.min(st.qty or have, have))
        txt("QTY", F.BODY_SEMI, 12, C.DIM)
        Gui:beginStackContainer()
        Gui:setFixedSize(px(110), px(40))
        Gui:setBackgroundColor(C.TILE)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.EDGE)
        numberField("hangarQty", st.qty, function(n) st.qty = math.min(n, have) end):render()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(4))
        if button("1", { width = 34, height = 30, size = 12, pad = 2 }) then st.qty = 1 end
        if button("1/2", { width = 34, height = 30, size = 12, pad = 2 }) then st.qty = math.max(1, math.floor(have / 2)) end
        if button("ALL", { width = 34, height = 30, size = 11, pad = 2 }) then st.qty = have end
        Gui:endContainer()
    else
        txt("Pick a row", F.BODY, 13, C.DIM)
    end
    if button("SHIP  >", { kind = "primary", width = 120, height = 52, size = 15,
            enabled = item ~= nil and st.where == "hangar" }) then
        move(item, store, hold, st.qty, "to the ship")
    end
    if button("<  HANGAR", { kind = "outline", width = 120, height = 52, size = 15,
            enabled = item ~= nil and st.where == "hold" }) then
        move(item, hold, store, st.qty, "to the hangar")
    end
    if button("DEPOSIT ALL", { kind = "outline", width = 120, height = 36, size = 12,
            enabled = #hold:list() > 0 }) then
        moveAll(hold, store, "to the hangar")
        if st.where == "hold" then st.itemId = nil end
    end
    if item and st.where == "hangar" and station then
        if button("SELL ALL", { width = 120, height = 36, size = 12 }) then sellNow(station, item.id, have) end
    end
    Gui:endContainer()

    -- The active ship and its hold
    StationFrame.activeShip(rightW, H, {
        station = station,
        selected = st.where == "hold" and st.itemId or nil,
        onPick = function(id) st.where, st.itemId, st.qty = "hold", id, nil end,
        rows = math.floor((H - 380) / 56),
        sort = st.holdSort,
    })
end


return StationTabs.hangar
