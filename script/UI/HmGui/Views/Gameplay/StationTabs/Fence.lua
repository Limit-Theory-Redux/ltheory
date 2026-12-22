local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local Copy = require("Shared.Copy")
local Items, PlayerWallet, PlayerCargo = S.Items, S.PlayerWallet, S.PlayerCargo
local PlayerFactories = S.PlayerFactories
local StolenGoods = S.StolenGoods
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local grouped = StationFrame.grouped
local button = StationFrame.button
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify = S.game, S.stationKey, S.notify

local StationTabs = {}
------------------------------------------------------------------------------
-- The fence (a pirate hideout): stolen goods and contraband bought at a
-- cut, contraband sold, and the law paid off.

--- Sell the fence every illegal unit of an item in the hold and the hangar
--- here: all of a contraband, only the hot units of anything else.
---@param itemId integer
---@param price number
---@param contraband boolean
---@param key string|nil
---@param now number
local function fenceSell(itemId, price, contraband, key, now)
    local taken = 0
    for _, store in ipairs({ PlayerCargo:get(), key and PlayerFactories:hangar(key) or false }) do
        if store then
            if contraband then
                taken = taken + store:remove(itemId, store:count(itemId))
            else
                local _, hotTaken = store:removeHotFirst(itemId, store:hotCount(itemId, now), now)
                taken = taken + hotTaken
            end
        end
    end
    if taken <= 0 then return end
    local credits = math.floor(taken * price)
    PlayerWallet:add(credits, "Fence")
    require("Modules.NPC.Infamy"):fenced(credits)
    local def = Items:getDefinition(itemId)
    S.UIJuice.gain("sell", { key = "fenced:" .. itemId, amount = credits, unit = "cr",
        label = def and def.displayName or "?", note = "FENCED" })
    notify(string.format("The fence takes %d %s: +%s, no questions asked.", taken, def and def.displayName or "?",
        PlayerWallet.format(credits)), true, "trade_sell")
end

---@param _station Entity
---@param W number
---@param H number
function StationTabs.fence(_station, W, H)
    local g = game()
    local cfgH = Config.game.hideouts
    local PirateLord = require("Modules.NPC.PirateLord")
    local Polities = require("Modules.NPC.Polities")
    local dock = g.docked
    local mine = PirateLord:ownsFence(dock)
    local fenceRate, contrabandSell = PirateLord:fenceRates(dock)
    local key = stationKey()
    local hangar = key and PlayerFactories:hangar(key)
    local hold = PlayerCargo:get()
    local now = g.simTime or 0
    local dockSys = dock and dock.key and tonumber(dock.key:match("^(%d+):")) or nil
    local dockSystemId = (dock and dock.outpost and dock.outpost.systemId)
        or (dockSys and math.floor(dockSys)) or g.currentSystemId or 1
    local sys = g.galaxy and g.galaxy.systems and g.galaxy.systems[dockSystemId]
    local hostility = Polities:hostilityOf(dockSystemId) or (sys and sys.hostility) or Config.game.hostility.homeLevel
    local seed = tonumber(g.seed) or 1
    local leftW = math.floor(W * 0.56)
    local rightW = W - leftW - 24

    -- What the fence will take: hot goods and contraband, from the hold and
    -- the hangar here
    ---@type { item: ItemDefinition, units: integer, contraband: boolean, price: integer, note: string }[]
    local rows = {}
    ---@type table<integer, boolean>
    local seen = {}
    ---@type StockComponent[]
    local sources = { hold }
    if hangar then sources[#sources + 1] = hangar end
    for _, src in ipairs(sources) do
        for _, r in ipairs(src:list()) do
            local id = r.item.id
            if not seen[id] then
                seen[id] = true
                local have = hold:count(id) + (hangar and hangar:count(id) or 0)
                local contraband = StolenGoods.isContraband(id)
                local units = contraband and have
                    or (StolenGoods.hot(hold, id, now) + StolenGoods.hot(hangar, id, now))
                if units > 0 then
                    local base = r.item.startEquilibriumPrice or Config.game.trade.defaultPrice
                    ---@type integer, string
                    local price, note
                    if contraband then
                        local sellPrice, _, mult = PirateLord:contrabandPrices(dock, id, base, seed, dockSystemId, hostility)
                        price = sellPrice
                        note = "contraband  ·  " .. PirateLord:contrabandDemandLabel(mult)
                    else
                        price = math.max(1, math.floor(base * fenceRate))
                        note = "hot: stolen"
                    end
                    rows[#rows + 1] = { item = r.item, units = units, contraband = contraband,
                        price = price, note = note }
                end
            end
        end
    end
    table.sort(rows, function(a, b) return a.item.id < b.item.id end)

    -- A rival clan's hideout can be stormed and taken
    local stormH = (dock and dock.hideout and not mine) and 172 or 0
    StationFrame.panel(leftW, H)
    StationFrame.titleBar(mine and "YOUR FENCE" or "THE FENCE",
        string.format("stolen goods at %d%%  ·  contraband base %d%% (local demand)",
            math.floor(fenceRate * 100 + 0.5), math.floor(contrabandSell * 100 + 0.5)))
    local nameW = leftW - 40 - 90 - 110 - 130 - 130 - 40
    if #rows == 0 then
        StationFrame.empty(leftW, "Nothing to sell", "No hot goods and no contraband in your hold or your storage "
            .. "here. Take a trader's cargo (H: hail it and demand it) or its wreck, and bring it here before it cools.")
    else
        StationFrame.columns({ { nameW, "GOODS" }, { 90, "UNITS", RIGHT }, { 110, "EACH", RIGHT },
            { 130, "TOTAL", RIGHT }, { 130, "" } })
    end
    local visible = math.max(1, math.floor((H - 62 - 36 - 20) / StationFrame.CARD))
    local first, last = StationFrame.list("fence", #rows, visible, StationFrame.CARD)
    for i = first, last do
        local r = rows[i]
        StationFrame.row(StationFrame.CARD, false)
        StationFrame.itemTwoLine(nameW, r.item, r.note, 24)
        cell(90, grouped(r.units), F.MONO, 14, C.TEXT, RIGHT)
        cell(110, StationFrame.credits(r.price), F.MONO, 14, C.SUB, RIGHT)
        cell(130, StationFrame.credits(r.units * r.price), F.MONO, 15, C.VALUE, RIGHT)
        Gui:beginStackContainer()
        Gui:setFixedWidth(px(130))
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        if button("SELL ALL", { width = StationFrame.split(110, 1)[1], height = 30, size = StationFrame.type.caption, kind = "primary" }) then
            fenceSell(r.item.id, r.price, r.contraband, key, now)
        end
        Gui:endContainer()
        StationFrame.endRow()
    end
    StationFrame.endList()
    StationFrame.more(#rows, last)
    StationFrame.endPanel()

    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(rightW), px(H))
    Gui:setSpacing(px(16))

    -- Contraband for sale: explicit tradeable list, into the hold
    ---@type ItemDefinition[]
    local goods = {}
    for _, name in ipairs(cfgH.contrabandForSale or {}) do
        local def = Items:getByName(name)
        if def and StolenGoods.isContraband(def.id) then goods[#goods + 1] = def end
    end
    table.sort(goods, function(a, b) return a.id < b.id end)
    ---@type ItemDefinition[]
    local fittings = {}
    for _, name in ipairs(cfgH.fittings or {}) do
        local def = Items:getByName(name)
        if def then fittings[#fittings + 1] = def end
    end
    if stormH > 0 and dock then
        local ok, why = PirateLord:canStorm(g, dock)
        local pending = PirateLord.pendingStorm == dock.key
        local bodyW = rightW - 2 * StationFrame.BODY_PAD
        StationFrame.panel(rightW, stormH)
        StationFrame.titleBar("Take this hideout", require("Modules.NPC.Factions").name(dock.faction))
        StationFrame.body(12)
        StationFrame.para(bodyW, pending
            and "Your challenge is sent. Undock: the warlord and the guards come out to meet you."
            or string.format("Call out the clan's warlord. Kill them and all %d guards, and this hideout is yours: "
                .. "your den, your fence, and a third of the system's hold.", Config.game.pirateLord.storm.guards),
            13, C.SUB)
        Gui:beginHorizontalContainer()
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(14))
        if button(pending and "CHALLENGE SENT" or "STORM HIDEOUT", { kind = "primary", width = 200, height = 36,
                size = 12, enabled = ok and not pending }) then
            g:confirmStandingCost("Storming " .. (dock.label or "this hideout"), PirateLord:stormStanding(dock), function()
                local done, reason = PirateLord:scheduleStorm(g, dock)
                if done then
                    notify("The challenge is sent. Undock and fight.", true)
                else
                    notify("Cannot storm: " .. (reason or "?"), false)
                end
            end)
        end
        if not ok and not pending then txt(why or "", F.BODY, 13, C.WARN) end
        Gui:endContainer()
        StationFrame.endBody()
        StationFrame.endPanel()
    end
    -- As tall as its rows (the title, 46 a row, the padding), the rest to the record
    local buyH = math.min(math.floor((H - stormH) * 0.62), 62 + 16 + 48 * (#goods + #fittings))
    StationFrame.panel(rightW, buyH)
    StationFrame.titleBar("For sale", "contraband to your hold  ·  fittings to your storage")
    -- Fixed columns: the goods, the price, and the buttons flush right
    local priceW, buyW = 110, 150
    local saleNameW = rightW - 2 * StationFrame.BODY_PAD - priceW - buyW - 2 * 12
    local twoBuy, oneBuy = StationFrame.split(buyW, 2, 8), StationFrame.split(buyW, 1)
    ---@param def ItemDefinition
    ---@param note string
    ---@param price number
    ---@param buttons fun()
    local function saleRow(def, note, price, buttons)
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(px(46))
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(12))
        StationFrame.itemTwoLine(saleNameW, def, note, 30)
        cell(priceW, StationFrame.credits(price), F.MONO, 14, C.VALUE, RIGHT)
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(px(buyW))
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setSpacing(px(8))
        buttons()
        Gui:endContainer()
        Gui:endContainer()
    end
    Gui:beginVerticalContainer()
    Gui:setPadding(px(StationFrame.BODY_PAD), px(8))
    Gui:setSpacing(px(2))
    for _, def in ipairs(goods) do
        local _, price, mult = PirateLord:contrabandPrices(
            dock, def.id, def.startEquilibriumPrice or 100, seed, dockSystemId, hostility)
        local demandLabel = PirateLord:contrabandDemandLabel(mult)
        local stock, cap = PirateLord:contrabandStock(key, def.id, now)
        local unitVol = def.volume or def.mass or 1
        saleRow(def, string.format("%s  ·  stock %d/%d  ·  hold %d  ·  %s m³",
            demandLabel, stock, cap, hold:count(def.id), grouped(unitVol)), price,
            function()
                for i, n in ipairs({ 1, 5 }) do
                    if button("BUY " .. n, { width = twoBuy[i], height = 30, size = StationFrame.type.caption,
                            enabled = stock >= n }) then
                        if stock < n then
                            notify(stock == 0 and "Out of stock."
                                or string.format("Only %d left in stock.", stock), false)
                        elseif not PlayerWallet:has(price * n) then
                            notify("Not enough credits.", false)
                        elseif hold:getFreeVolume() < n * unitVol then
                            notify("No room in the hold.", false)
                        elseif PirateLord:takeContrabandStock(key, def.id, n, now) then
                            PlayerWallet:remove(price * n, "Contraband")
                            hold:add(def.id, n)
                            notify(string.format("Bought %d [%s]: in your hold.", n, def.displayName), true, "trade_buy")
                        else
                            notify("Out of stock.", false)
                        end
                    end
                end
            end)
    end
    -- Smugglers' fittings: into the hangar, to fit on the Fitting tab
    for _, def in ipairs(fittings) do
        local price = def.startEquilibriumPrice or 5000
        saleRow(def, string.format("a module  ·  in your storage %d", hangar and hangar:count(def.id) or 0), price,
            function()
                if button("BUY", { width = oneBuy[1], height = 30, size = StationFrame.type.caption,
                        enabled = hangar ~= nil and PlayerWallet:has(price) }) then
                    if hangar and PlayerWallet:remove(price, def.displayName) then
                        hangar:add(def.id, 1)
                        notify(string.format("%s bought: in your storage here. Fit it on the %s tab.",
                            def.displayName, Copy.stationTabLabel("refit")), true, "trade_buy")
                    end
                end
            end)
    end
    Gui:endContainer()
    StationFrame.endPanel()

    -- The law, paid off: every system's heat
    local Wanted = require("Modules.NPC.Wanted")
    ---@type { name: string, stars: integer, fine: number }[]
    local heatRows = {}
    local total = 0
    for systemId in pairs(Wanted.heat --[[@as table<integer, number>]]) do
        local fine = Wanted:fine(systemId)
        if fine > 0 then
            local s = g.galaxy and g.galaxy.systems[systemId]
            heatRows[#heatRows + 1] = { name = s and s.name or "?", stars = Wanted:stars(systemId), fine = fine }
            total = total + fine
        end
    end
    table.sort(heatRows, function(a, b) return a.fine > b.fine end)
    local bribe = math.floor(total * cfgH.bribeFactor)
    local recW = rightW - 2 * StationFrame.BODY_PAD
    StationFrame.panel(rightW, H - buyH - 16 - (stormH > 0 and stormH + 16 or 0))
    StationFrame.titleBar("Clear your record", #heatRows > 0
        and string.format("wanted in %d system%s", #heatRows, #heatRows == 1 and "" or "s") or "clean")
    StationFrame.body(10)
    if #heatRows == 0 then
        StationFrame.para(recW, "The law has nothing on you just now.", 13, C.DIM)
    else
        for i, r in ipairs(heatRows) do
            if i > 4 then break end
            Gui:beginStackContainer()
            Gui:setFixedWidth(px(recW))
            txt(string.format("%s  %s", r.name, string.rep("*", r.stars)), F.BODY_SEMI, 13, C.WARN)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            txt("fine " .. StationFrame.credits(r.fine), F.BODY_SEMI, 14, C.SUB)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
        end
        StationFrame.para(recW, string.format("The pirates know people: they make every record of you go away, "
            .. "everywhere, for %.0f× the fines.", cfgH.bribeFactor), 13, C.DIM)
        if button(string.format("BRIBE  ·  %s", StationFrame.credits(bribe)), { kind = "primary",
                width = StationFrame.split(recW, 1)[1], height = 38, size = 12, enabled = PlayerWallet:has(bribe) }) then
            if PlayerWallet:remove(bribe, "Bribe") then
                for systemId in pairs(Wanted.heat --[[@as table<integer, number>]]) do Wanted:clear(systemId) end
                notify("Paid. Somewhere, records vanish: you are wanted nowhere.", true, "trade_buy")
            end
        end
    end
    StationFrame.endBody()
    StationFrame.endPanel()
    Gui:endContainer()
end


return StationTabs.fence
