local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local Logistics = require("Modules.Economy.Managers.Logistics")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Productions = require("Shared.Registries.Productions")
local PlayerFactories = S.PlayerFactories
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local txt, cell = StationFrame.txt, StationFrame.cell
local button = StationFrame.button
local RIGHT = AlignHorizontal.Right
local stationKey, notify = S.stationKey, S.notify

------------------------------------------------------------------------------
-- LOGISTICS: the staff at one of the player's own stations
-- (Modules/Economy/Managers/Logistics.lua). On the left, what the Foremen
-- keep in stock (learned from use) and how each item stands; on the right,
-- the Foremen, their wages and the lines they run.

local ROW = 52

--- What the Foremen's lines here are making, by item id: runs left.
---@param key string
---@return table<integer, integer>
local function making(key)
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
---@param row table a Logistics:buffers row
---@param runs integer|nil runs of it under way
---@param stalls table<integer, string>
---@return string, Color
local function standing(row, runs, stalls)
    if runs then return string.format("Making · %d run%s", runs, runs == 1 and "" or "s"), C.AMBER end
    if row.have >= row.target then return "Stocked", C.GREEN end
    local why = stalls[row.item.id]
    if why then return why, C.ERROR end
    return "Under target", C.SUB
end

--- The stock the Foremen keep, an item a row.
---@param width number
---@param height number
---@param key string
local function stockPanel(width, height, key)
    local rows = Logistics:buffers(key)
    local record = Logistics.stations[key]
    local stalls = {}
    for _, s in ipairs(record and record.stalls or {}) do stalls[s.itemId] = s.text end
    local runs = making(key)
    local network = #Logistics:network(key)
    StationFrame.panel(width, height)
    StationFrame.titleBar("Stock", network > 1 and string.format("Pooled across %d stations", network)
        or "Learned from use here")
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
            row.have >= row.target and C.GREEN or C.AMBER, RIGHT)
        local word, color = standing(row, runs[row.item.id], stalls)
        cell(whyW, StationFrame.clip(word, 52), F.BODY_SEMI, 13, color, RIGHT)
        StationFrame.endRow()
    end
    StationFrame.endList()
    StationFrame.more(#rows, last)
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
    StationFrame.titleBar("Staff", "Foremen")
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
        and (StationFrame.credits(foremen * c.foreman.wagePerHour) .. " / hr") or "none", C.AMBER)
    if record and record.unpaid then
        StationFrame.para(inner, "Unpaid: they stopped work until wages are met.", 13, C.ERROR)
    end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(StationFrame.px(10))
    if button("HIRE A FOREMAN", { kind = "primary", width = 200, height = 36, size = 12,
            enabled = foremen < most and PlayerWallet:has(c.foreman.hire) }) then
        local ok, why = Logistics:hire(key)
        notify(ok and "A Foreman is hired here." or ("Cannot hire: " .. (why or "no")), ok, ok and "trade_buy" or nil)
    end
    if button("DISMISS ONE", { width = 150, height = 36, size = 12, enabled = foremen > 0 }) then
        Logistics:dismiss(key)
        notify("A Foreman is let go.", true)
    end
    Gui:endContainer()
    txt(string.format("Hiring: %s, then %s an hour each", StationFrame.credits(c.foreman.hire),
        StationFrame.credits(c.foreman.wagePerHour)), F.BODY, 12, C.DIM)
    StationFrame.rule()
    txt("THEIR LINES", F.BODY_SEMI, 12, C.SUB)
    local any = false
    for _, row in ipairs(PlayerFactories:status(key)) do
        local lease = PlayerFactories:leases(key)[row.index]
        if lease and lease.auto then
            any = true
            local state = row.running and string.format("%d%%", math.floor(row.progress * 100))
                or (row.hangarFull and "storage full") or "waiting"
            StationFrame.pair(inner, StationFrame.clip(row.recipe.displayName, 34),
                string.format("%s · %d left", state, row.runs or 1), row.running and C.GREEN or C.AMBER)
        end
    end
    if not any then
        txt(foremen > 0 and "Nothing to make: every item is stocked, or waits on inputs."
            or "No Foremen here.", F.BODY, 13, C.DIM)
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
    stockPanel(W - sideW - 24, H, key)
    staffPanel(sideW, H, key)
end
