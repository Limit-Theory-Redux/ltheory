local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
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
    S.UIJuice.action("sell", "+" .. PlayerWallet.format(credits))
    local def = Items:getDefinition(itemId)
    notify(string.format("The fence takes %d %s: +%s, no questions asked.", taken, def and def.displayName or "?",
        PlayerWallet.format(credits)), true, "trade_sell")
end

function StationTabs.fence(_station, W, H)
    local g = game()
    local cfgH = Config.game.hideouts
    local PirateLord = require("Modules.NPC.PirateLord")
    local dock = g.docked
    local mine = PirateLord:ownsFence(dock)
    local fenceRate, contrabandSell, contrabandBuy = PirateLord:fenceRates(dock)
    local key = stationKey()
    local hangar = key and PlayerFactories:hangar(key)
    local hold = PlayerCargo:get()
    local now = g.simTime or 0
    local leftW = math.floor(W * 0.56)
    local rightW = W - leftW - 24

    -- What the fence will take: hot goods and contraband, from the hold and
    -- the hangar here
    local rows, seen = {}, {}
    for _, src in ipairs({ hold, hangar }) do
        for _, r in ipairs(src and src:list() or {}) do
            local id = r.item.id
            if not seen[id] then
                seen[id] = true
                local have = hold:count(id) + (hangar and hangar:count(id) or 0)
                local contraband = StolenGoods.isContraband(id)
                local units = contraband and have
                    or (StolenGoods.hot(hold, id, now) + StolenGoods.hot(hangar, id, now))
                if units > 0 then
                    local base = r.item.startEquilibriumPrice or Config.game.trade.defaultPrice
                    rows[#rows + 1] = { item = r.item, units = units, contraband = contraband,
                        price = math.max(1, math.floor(base * (contraband and contrabandSell or fenceRate))) }
                end
            end
        end
    end
    table.sort(rows, function(a, b) return a.item.id < b.item.id end)

    -- A rival clan's hideout can be stormed and taken
    local stormH = (dock and dock.hideout and not mine) and 200 or 0
    StationFrame.panel(leftW, H)
    StationFrame.titleBar(mine and "YOUR FENCE" or "THE FENCE", string.format("stolen goods at %d%%  ·  contraband at %d%%",
        math.floor(fenceRate * 100 + 0.5), math.floor(contrabandSell * 100 + 0.5)))
    local nameW = leftW - 40 - 90 - 110 - 130 - 130 - 40
    StationFrame.columns({ { nameW, "GOODS" }, { 90, "UNITS", RIGHT }, { 110, "EACH", RIGHT }, { 130, "TOTAL", RIGHT },
        { 130, "" } })
    local visible = math.max(1, math.floor((H - 62 - 36 - 20) / 52))
    local first, last = StationFrame.list("fence", #rows, visible, 52)
    if #rows == 0 then
        Gui:beginStackContainer()
        Gui:setPadding(px(20), px(14))
        StationFrame.para(leftW - 40, "Nothing hot and no contraband in your hold or your storage here. Take a trader's "
            .. "cargo (H: hail it and demand it) or its wreck, and bring it here before it cools.", 14, C.DIM)
        Gui:endContainer()
    end
    for i = first, last do
        local r = rows[i]
        StationFrame.row(52, false)
        StationFrame.itemTwoLine(nameW, r.item, r.contraband and "contraband" or "hot: stolen", 24)
        cell(90, grouped(r.units), F.MONO, 14, C.TEXT, RIGHT)
        cell(110, grouped(r.price), F.MONO, 14, C.SUB, RIGHT)
        cell(130, grouped(r.units * r.price), F.MONO, 15, C.AMBER, RIGHT)
        Gui:beginStackContainer()
        Gui:setFixedWidth(px(130))
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        if button("SELL ALL", { height = 30, size = 11, pad = 10, kind = "primary" }) then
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

    -- Contraband for sale: into the hold
    local goods = {}
    for _, def in pairs(Items.byName or {}) do
        if StolenGoods.isContraband(def.id) then goods[#goods + 1] = def end
    end
    table.sort(goods, function(a, b) return a.id < b.id end)
    local fittings = {}
    for _, name in ipairs(cfgH.fittings or {}) do
        local def = Items:getByName(name)
        if def then fittings[#fittings + 1] = def end
    end
    if stormH > 0 and dock then
        local ok, why = PirateLord:canStorm(g, dock)
        local pending = PirateLord.pendingStorm == dock.key
        StationFrame.panel(rightW, stormH, { pad = 20, padY = 16, spacing = 10 })
        txt("TAKE THIS HIDEOUT", F.HEAD, 16, C.TEXT)
        StationFrame.para(rightW - 40, pending
            and "Your challenge is sent. Undock: the warlord and the guards come out to meet you."
            or string.format("Call out %s's warlord. Kill them and all %d guards, and this hideout is yours: your den, "
                .. "your fence, and a third of the system's hold.", require("Modules.NPC.Factions").name(dock.faction),
                Config.game.pirateLord.storm.guards), 13, C.DIM)
        Gui:beginHorizontalContainer()
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(14))
        if button(pending and "CHALLENGE SENT" or "STORM HIDEOUT", { kind = "primary", width = 220, height = 40,
                size = 14, enabled = ok and not pending }) then
            local done, reason = PirateLord:scheduleStorm(g, dock)
            if done then
                notify("The challenge is sent. Undock and fight.", true)
            else
                notify("Cannot storm: " .. (reason or "?"), false)
            end
        end
        if not ok and not pending then txt(why or "", F.BODY, 13, C.RED) end
        Gui:endContainer()
        StationFrame.endPanel()
    end
    local buyH = math.max(220, math.floor((H - stormH) * 0.5))
    StationFrame.panel(rightW, buyH)
    StationFrame.titleBar("FOR SALE", "contraband into your hold  ·  fittings into your storage", nil, 17)
    Gui:beginVerticalContainer()
    Gui:setPadding(px(16), px(10))
    Gui:setSpacing(px(8))
    for _, def in ipairs(goods) do
        local price = math.max(1, math.floor((def.startEquilibriumPrice or 100) * contrabandBuy))
        Gui:beginHorizontalContainer()
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(10))
        StationFrame.itemTwoLine(rightW - 32 - 110 - 150 - 20, def,
            string.format("%s t a unit  ·  you hold %d", grouped(def.mass or 1), hold:count(def.id)), 22)
        cell(110, StationFrame.credits(price), F.MONO, 14, C.AMBER, RIGHT)
        for _, n in ipairs({ 1, 5 }) do
            if button("BUY " .. n, { height = 30, size = 12, pad = 8 }) then
                if not PlayerWallet:has(price * n) then
                    notify("Insufficient cr", false)
                elseif hold:getFreeMass() < n * (def.mass or 1) then
                    notify("No room in the hold.", false)
                else
                    PlayerWallet:remove(price * n, "Contraband")
                    hold:add(def.id, n)
                    notify(string.format("Bought %d [%s]: in your hold.", n, def.displayName), true, "trade_buy")
                end
            end
        end
        Gui:endContainer()
    end
    -- Smugglers' fittings: into the hangar, to fit on the SHIP FITTING tab
    for _, def in ipairs(fittings) do
        local price = def.startEquilibriumPrice or 5000
        Gui:beginHorizontalContainer()
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(10))
        StationFrame.itemTwoLine(rightW - 32 - 110 - 110 - 10, def,
            string.format("a module  ·  in your storage %d", hangar and hangar:count(def.id) or 0), 24)
        cell(110, StationFrame.credits(price), F.MONO, 14, C.AMBER, RIGHT)
        if button("BUY", { height = 30, size = 12, pad = 8, enabled = hangar ~= nil and PlayerWallet:has(price) }) then
            if hangar and PlayerWallet:remove(price, def.displayName) then
                hangar:add(def.id, 1)
                notify(string.format("%s bought: in your storage here. Fit it on the SHIP FITTING tab.", def.displayName),
                    true, "trade_buy")
            end
        end
        Gui:endContainer()
    end
    Gui:endContainer()
    StationFrame.endPanel()

    -- The law, paid off: every system's heat
    local Wanted = require("Modules.NPC.Wanted")
    local heatRows, total = {}, 0
    for systemId in pairs(Wanted.heat) do
        local fine = Wanted:fine(systemId)
        if fine > 0 then
            local s = g.galaxy and g.galaxy.systems[systemId]
            heatRows[#heatRows + 1] = { name = s and s.name or "?", stars = Wanted:stars(systemId), fine = fine }
            total = total + fine
        end
    end
    table.sort(heatRows, function(a, b) return a.fine > b.fine end)
    local bribe = math.floor(total * cfgH.bribeFactor)
    StationFrame.panel(rightW, H - buyH - 16 - (stormH > 0 and stormH + 16 or 0), { pad = 20, padY = 16, spacing = 10 })
    txt("CLEAR YOUR RECORD", F.HEAD, 16, C.TEXT)
    if #heatRows == 0 then
        StationFrame.para(rightW - 40, "The law has nothing on you just now.", 13, C.DIM)
    else
        for i, r in ipairs(heatRows) do
            if i > 4 then break end
            Gui:beginStackContainer()
            Gui:setFixedWidth(px(rightW - 40))
            txt(string.format("%s  %s", r.name, string.rep("*", r.stars)), F.BODY_SEMI, 13, C.RED)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            txt("fine " .. StationFrame.credits(r.fine), F.MONO, 13, C.SUB)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
        end
        StationFrame.para(rightW - 40, string.format("The pirates know people: for %s they make every record of you "
            .. "go away, everywhere (%.0fx the fines).", StationFrame.credits(bribe), cfgH.bribeFactor), 13, C.DIM)
        if button(string.format("BRIBE  %s", StationFrame.credits(bribe)), { kind = "primary", width = rightW - 40,
                height = 44, size = 15, enabled = PlayerWallet:has(bribe) }) then
            if PlayerWallet:remove(bribe, "Bribe") then
                for systemId in pairs(Wanted.heat) do Wanted:clear(systemId) end
                notify("Paid. Somewhere, records vanish: you are wanted nowhere.", true, "trade_buy")
            end
        end
    end
    StationFrame.endPanel()
    Gui:endContainer()
end


return StationTabs.fence
