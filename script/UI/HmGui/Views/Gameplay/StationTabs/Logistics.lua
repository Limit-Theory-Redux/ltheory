local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local Logistics = require("Modules.Economy.Managers.Logistics")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Productions = require("Shared.Registries.Productions")
local Items = require("Shared.Registries.Items")
local PlayerFactories = S.PlayerFactories
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local txt, cell = StationFrame.txt, StationFrame.cell
local truncate = StationFrame.truncate
local button = StationFrame.button
local RIGHT = AlignHorizontal.Right
local stationKey, notify = S.stationKey, S.notify

------------------------------------------------------------------------------
-- LOGISTICS: the staff at one of the player's own stations
-- (Modules/Economy/Managers/Logistics.lua). On the left, in three views:
--   Stock: what the Foremen keep (learned from use, and ordered) and how
--     each item stands.
--   Orders: kits being got ready (BUILD when they are) and standing orders.
--   New order: what can be ordered here, with how many.
-- On the right, the Foremen, their wages and the lines they run.

local ROW = StationFrame.CARD

local ui = {
    view = "stock", ---@type "stock"|"orders"|"new"
    kind = "kit", ---@type "kit"|"stock" what the new-order list shows
    ---@type integer|nil the item picked for a new order
    pick = nil,
    count = 1,
    staff = "foremen", ---@type "foremen"|"quartermaster"|"crews"|"security" the right panel's view
}

local CACHE_TTL = 0.25

---@class (exact) LogisticsKitStatusEntry
---@field ready boolean
---@field short ItemDefinition|nil
---@field missing integer|nil

---@class (exact) LogisticsBuffersCache
---@field key string|nil
---@field hangar StockComponent|nil
---@field pool StockComponent|nil
---@field at number
---@field rows LogisticsBufferRow[]|nil
---@field networkSize integer

---@class (exact) LogisticsOrderableCache
---@field key string|nil
---@field hangar StockComponent|nil
---@field pool StockComponent|nil
---@field at number
---@field kits ItemDefinition[]|nil
---@field goods ItemDefinition[]|nil

---@class (exact) LogisticsKitStatusCache
---@field key string|nil
---@field hangar StockComponent|nil
---@field pool StockComponent|nil
---@field at number
---@field byOrder table<integer, LogisticsKitStatusEntry>|nil

---@class (exact) LogisticsQuartermasterCache
---@field key string|nil
---@field hangar StockComponent|nil
---@field pool StockComponent|nil
---@field at number
---@field valid boolean
---@field home string|nil

---@type LogisticsBuffersCache
local buffersCache = {
    key = nil,
    hangar = nil,
    pool = nil,
    at = -math.huge,
    rows = nil,
    networkSize = 1,
}

---@type LogisticsOrderableCache
local orderableCache = {
    key = nil,
    hangar = nil,
    pool = nil,
    at = -math.huge,
    kits = nil,
    goods = nil,
}

---@type LogisticsKitStatusCache
local kitStatusCache = {
    key = nil,
    hangar = nil,
    pool = nil,
    at = -math.huge,
    byOrder = nil,
}

---@type LogisticsQuartermasterCache
local quartermasterCache = {
    key = nil,
    hangar = nil,
    pool = nil,
    at = -math.huge,
    valid = false,
    home = nil,
}

---@return number
local function simNow()
    local g = S.game()
    return (g and g.simTime) or 0
end

---@param cKey string|nil
---@param cHangar StockComponent|nil
---@param cPool StockComponent|nil
---@param cAt number
---@param key string
---@param hangar StockComponent
---@param pool StockComponent|nil
---@param now number
---@return boolean
local function isFresh(cKey, cHangar, cPool, cAt, key, hangar, pool, now)
    return cKey == key
        and cHangar == hangar
        and cPool == pool
        and now >= cAt
        and (now - cAt) < CACHE_TTL
end

local function invalidateCaches()
    buffersCache.rows = nil
    buffersCache.at = -math.huge
    orderableCache.kits = nil
    orderableCache.goods = nil
    orderableCache.at = -math.huge
    kitStatusCache.byOrder = nil
    kitStatusCache.at = -math.huge
    quartermasterCache.valid = false
    quartermasterCache.home = nil
    quartermasterCache.at = -math.huge
end

---@param key string
---@return LogisticsBufferRow[], integer
local function getCachedBuffers(key)
    local hangar = PlayerFactories:hangar(key)
    local pool = PlayerFactories.pool
    local now = simNow()
    if buffersCache.rows
        and isFresh(buffersCache.key, buffersCache.hangar, buffersCache.pool, buffersCache.at, key, hangar, pool, now)
    then
        return buffersCache.rows, buffersCache.networkSize
    end
    local network = Logistics:network(key)
    local rows = Logistics:buffers(key, network)
    buffersCache.key = key
    buffersCache.hangar = hangar
    buffersCache.pool = pool
    buffersCache.at = now
    buffersCache.rows = rows
    buffersCache.networkSize = #network
    return rows, #network
end

---@param key string
---@return ItemDefinition[], ItemDefinition[]
local function getCachedOrderable(key)
    local hangar = PlayerFactories:hangar(key)
    local pool = PlayerFactories.pool
    local now = simNow()
    if orderableCache.kits and orderableCache.goods
        and isFresh(orderableCache.key, orderableCache.hangar, orderableCache.pool, orderableCache.at,
            key, hangar, pool, now)
    then
        return orderableCache.kits, orderableCache.goods
    end
    local kits, goods = Logistics.orderable(key)
    orderableCache.key = key
    orderableCache.hangar = hangar
    orderableCache.pool = pool
    orderableCache.at = now
    orderableCache.kits = kits
    orderableCache.goods = goods
    return kits, goods
end

---@param key string
---@param orders LogisticsOrder[]
---@return table<integer, LogisticsKitStatusEntry>
local function getCachedKitStatuses(key, orders)
    local hangar = PlayerFactories:hangar(key)
    local pool = PlayerFactories.pool
    local now = simNow()
    if kitStatusCache.byOrder
        and isFresh(kitStatusCache.key, kitStatusCache.hangar, kitStatusCache.pool, kitStatusCache.at,
            key, hangar, pool, now)
    then
        return kitStatusCache.byOrder
    end
    local network = Logistics:network(key)
    ---@type table<integer, LogisticsKitStatusEntry>
    local byOrder = {}
    for i = 1, #orders do
        local order = orders[i]
        if order.kind == "kit" then
            local ready, short, missing = Logistics:kitStatus(key, order, network)
            byOrder[order.id] = { ready = ready, short = short, missing = missing }
        end
    end
    kitStatusCache.key = key
    kitStatusCache.hangar = hangar
    kitStatusCache.pool = pool
    kitStatusCache.at = now
    kitStatusCache.byOrder = byOrder
    return byOrder
end

---@param key string
---@return string|nil
local function getCachedQuartermaster(key)
    local hangar = PlayerFactories:hangar(key)
    local pool = PlayerFactories.pool
    local now = simNow()
    if quartermasterCache.valid
        and isFresh(quartermasterCache.key, quartermasterCache.hangar, quartermasterCache.pool, quartermasterCache.at,
            key, hangar, pool, now)
    then
        return quartermasterCache.home
    end
    local home = Logistics:quartermasterOf(key)
    quartermasterCache.key = key
    quartermasterCache.hangar = hangar
    quartermasterCache.pool = pool
    quartermasterCache.at = now
    quartermasterCache.valid = true
    quartermasterCache.home = home
    return home
end

--- A staff's rank here, and the hours to the next.
---@param inner number
---@param record LogisticsStation
---@param staff LogisticsStaff
local function rankRow(inner, record, staff)
    local name, toNext = Logistics.rankOf(record, staff)
    StationFrame.pair(inner, "Rank", toNext and string.format("%s · next in %.1f h", name, toNext) or name,
        Logistics.rank(record, staff) > 0 and C.GAIN or C.TEXT)
end

local ROLES = { { nil, "NONE" }, { "Refinery", "REFINING" }, { "Factory", "MANUFACTURING" }, { "Hullworks", "SHIPBUILDING" } }
local ROLE_LABEL = { Refinery = "refining", Factory = "manufacturing", Hullworks = "shipbuilding" }

--- The right panel's views, in its title bar.
local function staffSwitcher()
    for _, v in ipairs({ { "foremen", "FOREMEN" }, { "quartermaster", "QUARTERMASTER" }, { "crews", "CREWS" },
        { "security", "SECURITY" } }) do
        if button(v[2], { height = 28, size = 12, pad = 10, kind = ui.staff == v[1] and "primary" or nil }) then
            ui.staff = v[1]
        end
    end
end

--- The views' buttons, in the left panel's title bar.
local function viewSwitcher()
    for _, v in ipairs({ { "stock", "STOCK" }, { "orders", "ORDERS" }, { "new", "NEW ORDER" } }) do
        if button(v[2], { height = 28, size = 12, pad = 10, kind = ui.view == v[1] and "primary" or nil }) then
            ui.view = v[1]
        end
    end
end

--- What the Foremen's lines here are making, by item id: runs left.
---@param key string
---@return table<integer, integer>
local function making(key)
    ---@type table<integer, integer>
    local out = {}
    for _, lease in ipairs(PlayerFactories:leases(key)) do
        local recipe = lease.auto and Productions:getDefinition(lease.id)
        if recipe then
            for _, entry in ipairs(recipe.outputs) do
                out[entry.item.id] = (out[entry.item.id] or 0) + (lease.runs or 1)
            end
        end
    end
    return out
end

--- How one item stands: a word or a reason, and its colour.
---@class LogisticsBufferRow
---@field item ItemDefinition
---@field have number
---@field target number
---@field rate? number
---@field [string] unknown

---@param row LogisticsBufferRow a Logistics:buffers row
---@param runs integer|nil runs of it under way
---@param stalls table<integer, string>
---@return string, Color
local function standing(row, runs, stalls)
    if runs then return string.format("Making · %d run%s", runs, runs == 1 and "" or "s"), C.ACCENT end
    if row.have >= row.target then return "Stocked", C.GAIN end
    local why = stalls[row.item.id]
    if why then return why, C.ERROR end
    return "Under target", C.SUB
end

--- The stock the Foremen keep, an item a row.
---@param width number
---@param height number
---@param key string
local function stockPanel(width, height, key)
    local rows, network = getCachedBuffers(key)
    local record = Logistics.stations[key]
    ---@type table<integer, string>
    local stalls = {}
    if record and record.stalls then
        for _, s in ipairs(record.stalls) do stalls[s.itemId] = s.text end
    end
    local runs = making(key)
    StationFrame.panel(width, height)
    StationFrame.titleBar("Stock", network > 1 and string.format("Pooled across %d stations", network)
        or "Learned from use here", viewSwitcher)
    local itemW = 300
    local useW, stockW = 100, 150
    local whyW = width - 40 - itemW - useW - stockW - 48
    StationFrame.columns({ { itemW, "ITEM" }, { useW, "USE / HR", RIGHT }, { stockW, "STOCK / TARGET", RIGHT },
        { whyW, "", RIGHT } })
    if #rows == 0 then
        StationFrame.body(8)
        StationFrame.para(width - 2 * StationFrame.BODY_PAD,
            "Nothing used here yet. Run lines here (the Industry tab) and the Foremen learn what you use: "
            .. "they keep a few hours of it in stock, refined goods and parts. Hulls, modules and weapons "
            .. "are yours to build.", 14, C.SUB)
        StationFrame.endBody()
    end
    local visible = math.max(3, math.floor((height - 130) / ROW))
    local first, last = StationFrame.list("logistics_stock", #rows, visible, ROW)
    for i = first, last do
        local row = rows[i]
        StationFrame.row(ROW, false)
        StationFrame.itemTwoLine(itemW, row.item, row.item.group or "", 30)
        cell(useW, string.format("%.1f", row.rate), F.MONO, 14, C.TEXT, RIGHT)
        cell(stockW, string.format("%d / %d", row.have, row.target), F.MONO, 14,
            row.have >= row.target and C.GAIN or C.ACCENT, RIGHT)
        local word, color = standing(row, runs[row.item.id], stalls)
        cell(whyW, truncate(word, whyW, F.BODY_SEMI, 13), F.BODY_SEMI, 13, color, RIGHT)
        StationFrame.endRow()
    end
    StationFrame.endList()
    StationFrame.more(#rows, last)
    StationFrame.endPanel()
end

--- The orders here: kits first, then standing orders.
---@param width number
---@param height number
---@param key string
local function ordersPanel(width, height, key)
    local record = Logistics.stations[key]
    local orders = record and record.orders or {}
    StationFrame.panel(width, height)
    StationFrame.titleBar("Orders", string.format("%d placed here", #orders), viewSwitcher)
    local itemW = 300
    local actW = 230
    local whyW = width - 40 - itemW - actW - 48
    StationFrame.columns({ { itemW, "ORDER" }, { whyW, "" }, { actW, "", RIGHT } })
    if #orders == 0 then
        StationFrame.body(8)
        StationFrame.para(width - 2 * StationFrame.BODY_PAD,
            "No orders. NEW ORDER: a kit has the Foremen get everything ready for so many of a ship, "
            .. "module or weapon built here, then you press BUILD; a standing order keeps so many of a good "
            .. "in stock, used or not.", 14, C.SUB)
        StationFrame.endBody()
    end
    local visible = math.max(3, math.floor((height - 130) / ROW))
    local first, last = StationFrame.list("logistics_orders", #orders, visible, ROW)
    ---@type table<integer, LogisticsKitStatusEntry>|nil
    local kitStatuses = nil
    for i = first, last do
        local order = orders[i]
        local item = Items:getDefinition(order.itemId)
        if item then
            StationFrame.row(ROW, false)
            StationFrame.itemTwoLine(itemW, item, order.kind == "kit"
                and string.format("Kit for %d", order.count) or string.format("Keep %d in stock", order.count), 30)
            ---@type string, Color
            local word, color
            local ready = false
            if order.kind == "kit" then
                if not kitStatuses then kitStatuses = getCachedKitStatuses(key, orders) end
                local entry = kitStatuses[order.id]
                ---@type ItemDefinition|nil, integer|nil
                local short, missing
                if entry then
                    ready, short, missing = entry.ready, entry.short, entry.missing
                else
                    ready, short, missing = Logistics:kitStatus(key, order)
                end
                if ready then
                    word, color = "Ready: everything is in storage", C.GAIN
                elseif short then
                    local why = Logistics:why(key, short.id)
                    word = string.format("%d %s short%s", missing or 0, short.displayName, why and (": " .. why) or "")
                    color = why and C.ERROR or C.ACCENT
                else
                    word, color = "This station no longer builds it", C.ERROR
                end
            else
                local have = PlayerFactories:hangar(key):count(order.itemId)
                local why = have < order.count and Logistics:why(key, order.itemId)
                word = why and string.format("%d / %d: %s", have, order.count, why)
                    or string.format("%d / %d", have, order.count)
                color = have >= order.count and C.GAIN or (why and C.ERROR or C.ACCENT)
            end
            cell(whyW, truncate(word, whyW, F.BODY_SEMI, 13), F.BODY_SEMI, 13, color)
            Gui:beginHorizontalContainer()
            Gui:setFixedWidth(StationFrame.px(actW))
            Gui:setSpacing(StationFrame.px(8))
            if order.kind == "kit" and button("BUILD", { kind = "primary", width = 100, height = 30, size = 12,
                    enabled = ready }) then
                local ok, why = Logistics:build(key, order.id)
                invalidateCaches()
                notify(ok and string.format("Building %d %s on a line here.", order.count, item.displayName)
                    or StationFrame.failureText("Cannot build", why), ok)
            end
            if button("CANCEL", { width = 100, height = 30, size = 12 }) then
                Logistics:cancel(key, order.id)
                invalidateCaches()
                notify("Order taken back.", true)
            end
            Gui:endContainer()
            StationFrame.endRow()
        end
    end
    StationFrame.endList()
    StationFrame.more(#orders, last)
    StationFrame.endPanel()
end

--- A new order: what can be ordered here, how many, and the button.
---@param width number
---@param height number
---@param key string
local function newOrderPanel(width, height, key)
    local inner = width - 2 * StationFrame.BODY_PAD
    local kits, goods = getCachedOrderable(key)
    local list = ui.kind == "kit" and kits or goods
    StationFrame.panel(width, height)
    StationFrame.titleBar("New order", nil, viewSwitcher)
    StationFrame.body(10)
    local pick = StationFrame.filters({ { id = "kit", label = "Kits: ships, modules, weapons" },
        { id = "stock", label = "Standing orders: goods" } }, ui.kind)
    if pick then
        ui.kind = pick
        ui.pick = nil
    end
    local picked = ui.pick and Items:getDefinition(ui.pick)
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(StationFrame.px(14))
    txt(picked and picked.displayName or "Pick one below", F.BODY_SEMI, 15, picked and C.TEXT or C.DIM)
    ui.count = math.max(1, StationFrame.stepper(ui.count, ui.kind == "kit"
        and { { "-1", -1 }, { "+1", 1 }, { "+5", 5 } }
        or { { "-50", -50 }, { "-10", -10 }, { "+10", 10 }, { "+50", 50 } }))
    if button(ui.kind == "kit" and "GET A KIT READY" or "KEEP IN STOCK",
            { kind = "primary", width = 200, height = 36, size = 12, enabled = picked ~= nil }) and picked then
        local ok, why = Logistics:order(key, ui.kind, picked.id, ui.count)
        invalidateCaches()
        notify(ok and (ui.kind == "kit" and string.format("Kit ordered: %d %s.", ui.count, picked.displayName)
            or string.format("Keeping %d %s in stock.", ui.count, picked.displayName))
            or StationFrame.failureText("Cannot order", why), ok)
        if ok then ui.view = "orders" end
    end
    Gui:endContainer()
    if not Logistics.unlocked() then
        StationFrame.para(inner, "Research the Logistics Office to place orders.", 13, C.ERROR)
    end
    StationFrame.endBody()
    local visible = math.max(3, math.floor((height - 230) / ROW))
    local first, last = StationFrame.list("logistics_new_" .. ui.kind, #list, visible, ROW)
    for i = first, last do
        local item = list[i]
        local _, click = StationFrame.row(ROW, ui.pick == item.id)
        StationFrame.itemTwoLine(width - 80, item, item.group or "", 50)
        StationFrame.endRow()
        if click then
            ui.pick = item.id
            if ui.kind == "stock" and ui.count < 10 then ui.count = 50 end
        end
    end
    StationFrame.endList()
    StationFrame.more(#list, last)
    StationFrame.endPanel()
end

--- The Foremen: hire and dismiss, wages, and what their lines run.
---@param width number
---@param height number
---@param key string
local function staffPanel(width, height, key)
    local inner = width - 2 * StationFrame.BODY_PAD
    local c = Config.game.logistics
    local record = Logistics.stations[key]
    local foremen = record and record.foremen or 0
    local most = Logistics.maxForemen(key)
    StationFrame.panel(width, height)
    StationFrame.titleBar("Staff", nil, staffSwitcher)
    StationFrame.body(10)
    if not Logistics.unlocked() then
        StationFrame.para(inner, "Research the Logistics Office (the Research tab, Projects) to hire Foremen: "
            .. "they run your free lines here on their own, keeping refined goods and parts in stock.", 14, C.SUB)
        StationFrame.endBody()
        StationFrame.endPanel()
        return
    end
    StationFrame.para(inner, string.format("A Foreman runs %d of this station's free lines, making what you "
        .. "use. Lines you run by hand are left alone.", c.foreman.lines), 13, C.DIM)
    StationFrame.pair(inner, "Foremen", string.format("%d / %d", foremen, most), C.TEXT)
    StationFrame.pair(inner, "Lines they may run", string.format("%d of %d", Logistics:foremanLines(key),
        PlayerStations:lines(key)), C.TEXT)
    StationFrame.pair(inner, "Wages", foremen > 0
        and StationFrame.creditsPerHour(foremen * c.foreman.wagePerHour) or "none", C.VALUE)
    if record and record.unpaid then
        StationFrame.para(inner, "Unpaid: they stopped work until wages are met.", 13, C.ERROR)
    end
    if record and foremen > 0 then rankRow(inner, record, "foremen") end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(StationFrame.px(10))
    if button("HIRE A FOREMAN", { kind = "primary", width = 200, height = 36, size = 12,
            enabled = foremen < most and PlayerWallet:has(c.foreman.hire) }) then
        local ok, why = Logistics:hire(key)
        invalidateCaches()
        notify(ok and "A Foreman is hired here." or StationFrame.failureText("Cannot hire", why), ok, ok and "trade_buy" or nil)
    end
    if button("DISMISS ONE", { width = 150, height = 36, size = 12, kind = "danger", hold = true, enabled = foremen > 0 }) then
        Logistics:dismiss(key)
        invalidateCaches()
        notify("A Foreman is let go.", true)
    end
    Gui:endContainer()
    txt(string.format("Hiring: %s, then %s each", StationFrame.credits(c.foreman.hire),
        StationFrame.creditsPerHour(c.foreman.wagePerHour)), F.BODY, 12, C.DIM)
    StationFrame.rule()
    txt("STATION ROLE", F.BODY_SEMI, 12, C.SUB)
    local role = record and record.role
    Gui:beginHorizontalContainer()
    Gui:setSpacing(StationFrame.px(8))
    for _, v in ipairs(ROLES) do
        if button(v[2], { height = 28, size = 12, pad = 10, kind = role == v[1] and "primary" or nil }) then
            local ok, why = Logistics:setRole(key, v[1])
            invalidateCaches()
            if not ok then notify(StationFrame.failureText("Cannot change the role", why), false) end
        end
    end
    Gui:endContainer()
    txt(string.format("Its %s lines run %d%% faster. %s", (role and ROLE_LABEL[role]) or "role's",
        math.floor(c.roles.bonus * 100),
        role and ("Changing it costs " .. StationFrame.credits(c.roles.change) .. ".") or "The first is free."),
        F.BODY, 11, C.DIM)
    StationFrame.rule()
    txt("THEIR LINES", F.BODY_SEMI, 12, C.SUB)
    local any = false
    for _, row in ipairs(PlayerFactories:status(key)) do
        local lease = PlayerFactories:leases(key)[row.index]
        if lease and lease.auto then
            any = true
            local state = row.running and string.format("%d%%", math.floor(row.progress * 100))
                or (row.hangarFull and "storage full") or "waiting"
            StationFrame.pair(inner,
                truncate(tostring(row.recipe.displayName):upper(), math.floor(inner * 0.62), F.BODY_SEMI, StationFrame.type.label),
                string.format("%s · %d left", state, row.runs or 1), row.running and C.GAIN or C.ACCENT)
        end
    end
    if not any then
        txt(foremen > 0 and "Nothing to make: every item is stocked, or waits on inputs."
            or "No Foremen here.", F.BODY, 13, C.DIM)
    end
    StationFrame.endBody()
    StationFrame.endPanel()
end

--- The Quartermaster: hire and dismiss, the threshold, what waits for
--- approval and the last buys.
---@param width number
---@param height number
---@param key string
local function quartermasterPanel(width, height, key)
    local inner = width - 2 * StationFrame.BODY_PAD
    local q = Config.game.logistics.quartermaster
    local home = getCachedQuartermaster(key)
    StationFrame.panel(width, height)
    StationFrame.titleBar("Staff", nil, staffSwitcher)
    StationFrame.body(10)
    if not Logistics.unlocked() then
        StationFrame.para(inner, "Research the Logistics Office (the Research tab, Projects) to hire a Quartermaster.",
            14, C.SUB)
        StationFrame.endBody()
        StationFrame.endPanel()
        return
    end
    StationFrame.para(inner, string.format("One to a network. Buys what nobody of yours can make (raw materials, "
        .. "goods no line here makes) once it has been short a while: here, or by courier from up to %s "
        .. "away. Dearer buys wait for you here.", StationFrame.plural(Config.game.logistics.courier.maxJumps, "jump")), 13, C.DIM)
    if not home then
        StationFrame.pair(inner, "Quartermaster", "none", C.DIM)
        if button("HIRE A QUARTERMASTER", { kind = "primary", width = 240, height = 36, size = 12,
                enabled = PlayerWallet:has(q.hire) }) then
            local ok, why = Logistics:hireQuartermaster(key)
            invalidateCaches()
            notify(ok and "A Quartermaster is hired here." or StationFrame.failureText("Cannot hire", why), ok,
                ok and "trade_buy" or nil)
        end
        txt(string.format("Hiring: %s, then %s", StationFrame.credits(q.hire),
            StationFrame.creditsPerHour(q.wagePerHour)), F.BODY, 12, C.DIM)
        StationFrame.endBody()
        StationFrame.endPanel()
        return
    end
    local record = Logistics:at(home)
    local here = home == key
    local homeStation = PlayerStations:byKey(home)
    StationFrame.pair(inner, "Quartermaster", here and "here" or ("at " .. (homeStation and homeStation.name or "?")),
        C.TEXT)
    rankRow(inner, record, "quartermaster")
    StationFrame.pair(inner, "Buys in", string.format("this system and %s out",
        StationFrame.plural(Config.game.logistics.courier.maxJumps, "jump")), C.TEXT)
    if button(record.sellSurplus and "SELLING SURPLUS: ON" or "SELLING SURPLUS: OFF",
            { width = 240, height = 30, size = 12, kind = record.sellSurplus and "primary" or nil }) then
        record.sellSurplus = not record.sellSurplus
    end
    local s = Config.game.logistics.surplus
    txt(string.format("Sells what is over %d× its target (or %d of what has none) to %s, "
        .. "never ships, modules or weapons.", s.keepFactor, s.keepMin,
        Logistics.tradeNetwork() and string.format("the best buyer up to %s away (couriers' fee taken off)",
            StationFrame.plural(Config.game.logistics.courier.maxJumps, "jump"))
        or "this system's stations (Trade Network research: further)"), F.BODY, 11, C.DIM)
    if record.unpaid then StationFrame.para(inner, "Unpaid: stopped work until wages are met.", 13, C.ERROR) end
    txt("BUYS WITHOUT ASKING UP TO", F.BODY_SEMI, 12, C.SUB)
    ---@type integer
    local step = q.thresholdStep
    local t = StationFrame.stepper(record.threshold, { { "-" .. step * 5, -step * 5 }, { "-" .. step, -step },
        { "+" .. step, step }, { "+" .. step * 5, step * 5 } })
    if t ~= record.threshold then Logistics:setThreshold(home, math.floor(t)) end
    StationFrame.rule()
    txt(string.format("WAITING FOR YOU (%d)", #record.approvals), F.BODY_SEMI, 12, C.SUB)
    if #record.approvals == 0 then txt("Nothing.", F.BODY, 13, C.DIM) end
    for _, a in ipairs(record.approvals) do
        local item = Items:getDefinition(a.itemId)
        local label = string.format("%d %s", a.units, item and item.displayName or "?")
        StationFrame.pair(inner,
            truncate(label:upper(), math.floor(inner * 0.65), F.BODY_SEMI, StationFrame.type.label),
            StationFrame.credits(a.cost), PlayerWallet:has(a.cost) and C.VALUE or C.WARN)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(StationFrame.px(8))
        if button("APPROVE", { kind = "primary", width = 120, height = 28, size = 12 }) then
            local ok, why = Logistics:approve(home, a.id)
            invalidateCaches()
            notify(ok and "Bought: it is in storage." or StationFrame.failureText("Cannot buy", why), ok, ok and "trade_buy" or nil)
        end
        if button("REFUSE", { width = 120, height = 28, size = 12 }) then
            Logistics:deny(home, a.id)
            invalidateCaches()
            notify("Refused: not asked again for a while.", true)
        end
        Gui:endContainer()
    end
    if #record.inbound > 0 then
        StationFrame.rule()
        txt("ON THE WAY", F.BODY_SEMI, 12, C.SUB)
        for _, parcel in ipairs(record.inbound) do
            local item = Items:getDefinition(parcel.itemId)
            local label = string.format("%d %s", parcel.units, item and item.displayName or "?")
            StationFrame.pair(inner,
                truncate(label:upper(), math.floor(inner * 0.68), F.BODY_SEMI, StationFrame.type.label),
                parcel.eta > 0 and string.format("%d:%02d", math.floor(parcel.eta / 60), math.floor(parcel.eta % 60))
                    or "no room", parcel.eta > 0 and C.TEXT or C.ERROR)
        end
    end
    if #record.outbound > 0 then
        StationFrame.rule()
        txt("SHIPPED TO BUYERS", F.BODY_SEMI, 12, C.SUB)
        for _, parcel in ipairs(record.outbound) do
            local item = Items:getDefinition(parcel.itemId)
            local label = string.format("%d %s", parcel.units, item and item.displayName or "?")
            StationFrame.pair(inner,
                truncate(label:upper(), math.floor(inner * 0.58), F.BODY_SEMI, StationFrame.type.label),
                string.format("+%s  %d:%02d", StationFrame.credits(parcel.credits), math.floor(parcel.eta / 60),
                    math.floor(parcel.eta % 60)), C.GAIN)
        end
    end
    StationFrame.rule()
    txt("LAST TRADES", F.BODY_SEMI, 12, C.SUB)
    if #record.bought == 0 then txt("None yet.", F.BODY, 13, C.DIM) end
    for _, b in ipairs(record.bought) do
        local item = Items:getDefinition(b.itemId)
        local label = string.format("%s %d %s", b.sold and "Sold" or "Bought", b.units, item and item.displayName or "?")
        StationFrame.pair(inner,
            truncate(label:upper(), math.floor(inner * 0.65), F.BODY_SEMI, StationFrame.type.label),
            (b.sold and "+" or "-") .. StationFrame.credits(b.cost), b.sold and C.GAIN or C.TEXT)
    end
    if here and button("DISMISS", { width = 150, height = 32, size = 12, kind = "danger", hold = true }) then
        Logistics:dismissQuartermaster(key)
        invalidateCaches()
        notify("The Quartermaster is let go.", true)
    end
    StationFrame.endBody()
    StationFrame.endPanel()
end

--- The Crew chief: hire and dismiss, and where the crews homed here are sent.
---@param width number
---@param height number
---@param key string
local function crewsPanel(width, height, key)
    local inner = width - 2 * StationFrame.BODY_PAD
    local c = Config.game.logistics.crewChief
    local record = Logistics.stations[key]
    local chief = record and record.crewChief
    StationFrame.panel(width, height)
    StationFrame.titleBar("Staff", nil, staffSwitcher)
    StationFrame.body(10)
    if not Logistics.unlocked() then
        StationFrame.para(inner, "Research the Logistics Office (the Research tab, Projects) to hire a Crew chief.",
            14, C.SUB)
        StationFrame.endBody()
        StationFrame.endPanel()
        return
    end
    StationFrame.para(inner, "Sends the miners and harvesters homed here after the raw material your network is "
        .. "shortest of, in their own system, to deposit here. The Quartermaster gives them a while before buying "
        .. "it. A crew with nothing wanted goes back to its own orders.", 13, C.DIM)
    if not chief then
        if button("HIRE A CREW CHIEF", { kind = "primary", width = 220, height = 36, size = 12,
                enabled = PlayerWallet:has(c.hire) }) then
            local ok, why = Logistics:hireCrewChief(key)
            notify(ok and "A Crew chief is hired here." or StationFrame.failureText("Cannot hire", why), ok,
                ok and "trade_buy" or nil)
        end
        txt(string.format("Hiring: %s, then %s", StationFrame.credits(c.hire),
            StationFrame.creditsPerHour(c.wagePerHour)), F.BODY, 12, C.DIM)
    else
        if record then rankRow(inner, record, "crewChief") end
        if button("DISMISS", { width = 150, height = 32, size = 12, kind = "danger", hold = true }) then
            Logistics:dismissCrewChief(key)
            notify("The Crew chief is let go.", true)
        end
    end
    StationFrame.rule()
    local crews = Logistics.crewsAt(key)
    txt(string.format("CREWS HOMED HERE (%d)", #crews), F.BODY_SEMI, 12, C.SUB)
    if #crews == 0 then txt("None: hire miners and harvesters in the Crew tab.", F.BODY, 13, C.DIM) end
    for _, unit in ipairs(crews) do
        local item = unit.focus and Items:getDefinition(unit.focus)
        local doing = item and ("after " .. item.displayName) or "own orders"
        if unit.awaySystemId then
            local sys = Logistics.galaxy and Logistics.galaxy.systems and Logistics.galaxy.systems[unit.awaySystemId]
            doing = doing .. ", in " .. (sys and sys.name or "a nearby system")
        end
        local leftW = math.floor(inner * 0.44)
        local rightW = inner - leftW - 12
        StationFrame.pair(inner,
            truncate(tostring(unit.name or ""):upper(), leftW, F.BODY_SEMI, StationFrame.type.label),
            truncate(doing, rightW, F.BODY_SEMI, 14), item and C.ACCENT or C.DIM)
    end
    StationFrame.endBody()
    StationFrame.endPanel()
end

--- The Security chief: hire and dismiss, how many warships go with the
--- crews, who escorts whom, and the losses.
---@param width number
---@param height number
---@param key string
local function securityPanel(width, height, key)
    local inner = width - 2 * StationFrame.BODY_PAD
    local c = Config.game.logistics.security
    local record = Logistics.stations[key]
    local chief = record and record.security
    StationFrame.panel(width, height)
    StationFrame.titleBar("Staff", nil, staffSwitcher)
    StationFrame.body(10)
    if not Logistics.unlocked() then
        StationFrame.para(inner, "Research the Logistics Office (the Research tab, Projects) to hire a Security chief.",
            14, C.SUB)
        StationFrame.endBody()
        StationFrame.endPanel()
        return
    end
    StationFrame.para(inner, string.format("Sends the warships homed here (not those flying with you) with the "
        .. "crews homed here, the most dangerous work first. Pirates ambush crews at work in dangerous systems; "
        .. "each escort beats off %d%% of them.", math.floor(c.escortCover * 100)), 13, C.DIM)
    if not chief or not record then
        if button("HIRE A SECURITY CHIEF", { kind = "primary", width = 240, height = 36, size = 12,
                enabled = PlayerWallet:has(c.hire) }) then
            local ok, why = Logistics:hireSecurity(key)
            notify(ok and "A Security chief is hired here." or StationFrame.failureText("Cannot hire", why), ok,
                ok and "trade_buy" or nil)
        end
        txt(string.format("Hiring: %s, then %s", StationFrame.credits(c.hire),
            StationFrame.creditsPerHour(c.wagePerHour)), F.BODY, 12, C.DIM)
        StationFrame.endBody()
        StationFrame.endPanel()
        return
    end
    if record.unpaid then StationFrame.para(inner, "Unpaid: stopped work until wages are met.", 13, C.ERROR) end
    rankRow(inner, record, "security")
    txt("WARSHIPS WITH THE CREWS", F.BODY_SEMI, 12, C.SUB)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(StationFrame.px(8))
    for _, v in ipairs({ { "crews", "ALL" }, { "split", "HALF" }, { "station", "NONE: GUARD HERE" } }) do
        if button(v[2], { height = 28, size = 12, pad = 10, kind = record.posture == v[1] and "primary" or nil }) then
            Logistics:setPosture(key, v[1])
        end
    end
    Gui:endContainer()
    StationFrame.rule()
    local ships = Logistics.warshipsAt(key)
    txt(string.format("WARSHIPS HOMED HERE (%d)", #ships), F.BODY_SEMI, 12, C.SUB)
    if #ships == 0 then txt("None: hire mercenaries or launch drones in the Crew tab.", F.BODY, 13, C.DIM) end
    local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
    for _, ship in ipairs(ships) do
        local ward = ship.ward and PlayerForces:get(ship.ward)
        local leftW = math.floor(inner * 0.44)
        local rightW = inner - leftW - 12
        local doing = ward and ("escorting " .. ward.name) or "own orders"
        StationFrame.pair(inner,
            truncate(tostring(ship.name or ""):upper(), leftW, F.BODY_SEMI, StationFrame.type.label),
            truncate(doing, rightW, F.BODY_SEMI, 14), ward and C.ACCENT or C.DIM)
    end
    StationFrame.rule()
    txt(string.format("REPORT (%s beaten off)", StationFrame.plural(record.repelled, "ambush", "ambushes")), F.BODY_SEMI, 12, C.SUB)
    if #record.losses == 0 then txt("Nothing to report.", F.BODY, 13, C.DIM) end
    for _, loss in ipairs(record.losses) do
        local leftW = math.floor(inner * 0.42)
        local rightW = inner - leftW - 12
        local what = (loss.repelled and "beat off pirates in " or "lost in ") .. (loss.where or "?")
        StationFrame.pair(inner,
            truncate(tostring(loss.name or ""):upper(), leftW, F.BODY_SEMI, StationFrame.type.label),
            truncate(what, rightW, F.BODY_SEMI, 14),
            loss.repelled and C.GAIN or C.WARN)
    end
    if button("DISMISS", { width = 150, height = 32, size = 12, kind = "danger", hold = true }) then
        Logistics:dismissSecurity(key)
        notify("The Security chief is let go.", true)
    end
    StationFrame.endBody()
    StationFrame.endPanel()
end

return function(_station, W, H)
    local key = stationKey()
    if not key or not PlayerStations.isOwnedKey(key) then
        StationFrame.panel(W, H)
        StationFrame.titleBar("Logistics", nil)
        StationFrame.endPanel()
        return
    end
    local sideW = 520
    if ui.view == "orders" then
        ordersPanel(W - sideW - 24, H, key)
    elseif ui.view == "new" then
        newOrderPanel(W - sideW - 24, H, key)
    else
        stockPanel(W - sideW - 24, H, key)
    end
    if ui.staff == "quartermaster" then
        quartermasterPanel(sideW, H, key)
    elseif ui.staff == "crews" then
        crewsPanel(sideW, H, key)
    elseif ui.staff == "security" then
        securityPanel(sideW, H, key)
    else
        staffPanel(sideW, H, key)
    end
end
