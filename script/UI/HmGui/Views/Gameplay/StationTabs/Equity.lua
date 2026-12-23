local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local StationEquity = require("Modules.Economy.Managers.StationEquity")
local Polities = require("Modules.NPC.Polities")
local PlayerWallet = S.PlayerWallet
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell, rule = StationFrame.px, StationFrame.txt, StationFrame.cell, StationFrame.rule
local button, truncate = StationFrame.button, StationFrame.truncate
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify = S.game, S.stationKey, S.notify

------------------------------------------------------------------------------
-- EQUITY: shares in this station on the left (buy, sell, fund its growth);
-- every stake the player holds on the right, to buy more of or sell from
-- anywhere (Modules/Economy/Managers/StationEquity.lua).

---@param width number
---@param height number
---@param frac number
---@param color Color
local function stakeBar(width, height, frac, color)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(width), px(height))
    Gui:setBackgroundColor(C.TILE)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(math.max(0, math.floor(width * frac + 0.5))), px(height))
    Gui:setBackgroundColor(color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    -- The majority line
    Gui:beginStackContainer()
    Gui:setFixedSize(px(2), px(height + 6))
    Gui:setBackgroundColor(C.ACCENT)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    Gui:endContainer()
end

---@param g Meridian
---@param key string
---@param label string
---@param n integer
local function buy(g, key, label, n)
    local ok, why = StationEquity:buy(g, key, label, n)
    if ok then S.Sfx.play("trade_buy", 0.75) end
    notify(ok and string.format("Bought %d share%s of %s.", n, n == 1 and "" or "s", label)
        or StationFrame.failureText("Cannot buy", why), ok)
end

---@param _station Entity
---@param W number
---@param H number
return function(_station, W, H)
    local g = game()
    local dock = g.docked
    local key = stationKey()
    if not key then return end
    local label = dock and dock.label or "Station"
    local leftW = math.floor((W - 24) * 0.5)
    local rightW = W - leftW - 24
    local held = StationEquity:sharesIn(key)
    local value = StationEquity:value(g, key)
    local left, why = StationEquity:canBuy(g, key)
    local gains = Config.game.influence.gains

    -- This station
    local bodyW = leftW - 2 * StationFrame.BODY_PAD
    local majority = StationEquity:isMajority(key)
    StationFrame.panel(leftW, H)
    StationFrame.titleBar("Shares in " .. label, majority and "your majority" or "100 shares  ·  majority at 51")
    StationFrame.body(12)
    local owner = Polities:ownerOf(g.currentSystemId)
    StationFrame.para(bodyW, string.format("Held by %s but for yours. A majority flies your colors: no "
        .. "market fees here, it pays your faction's tariffs, and it weighs heavily in the system's contest.",
        owner and owner.name or "its owner"), 13, C.SUB)
    StationFrame.gap(1, 2)
    StationFrame.pair(bodyW, "Station worth", value and StationFrame.credits(math.floor(value)) or "unknown")
    local price = StationEquity:price(g, key)
    StationFrame.pair(bodyW, "Next share", price and StationFrame.credits(math.ceil(price)) or "-", C.ACCENT)
    StationFrame.pair(bodyW, "Your stake", string.format("%.1f of 100%s", held, majority and "  ·  majority" or ""),
        majority and C.ACCENT or C.TEXT)
    stakeBar(bodyW, 8, held / 100, majority and C.ACCENT or C.GAIN)
    if value then
        local hourly, capped = StationEquity:hourlyDividend(g, key)
        local divText = StationFrame.creditsPerHour(math.floor(hourly))
        StationFrame.pair(bodyW, "Dividends", capped and (divText .. " (capped)") or divText, C.GAIN)
    end
    -- The border war's rounds, as hours: what the stake adds to your hold on the system
    local perHour = 3600 / Config.game.polities.tick
    StationFrame.pair(bodyW, "Sway in the system", StationFrame.perHour(string.format("+%.1f%%", (gains.equityPer10 * held / 10
        + (majority and gains.majority or 0)) * Polities:resist(g.currentSystemId) * 100 * perHour)), C.GAIN)
    StationFrame.gap(1, 4)

    -- Buy and sell: three to a row, filling the width
    local bw = StationFrame.split(bodyW, 3)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(10))
    -- As many as are left to buy, each count once
    ---@type table<integer, boolean>
    local shown = {}
    local nb = 0
    for _, want in ipairs({ 1, 5, 10 }) do
        local n = math.max(1, math.min(want, left))
        if not shown[n] then
            shown[n] = true
            nb = nb + 1
            local cost = StationEquity:cost(g, key, n)
            local can = left > 0 and cost ~= nil and PlayerWallet:has(cost)
            if button(string.format("BUY %d  ·  %s", n, cost and StationFrame.credits(cost) or "-"),
                    { width = bw[nb], height = 38, size = 12, kind = n == 1 and "primary" or nil, enabled = can }) then
                buy(g, key, label, n)
            end
        end
    end
    Gui:endContainer()
    if left <= 0 and why then txt(why, F.BODY, 12, C.DIM) end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(10))
    for i, n in ipairs({ 1, 5 }) do
        if button(string.format("SELL %d  ·  %s", n, StationFrame.credits(StationEquity:proceeds(g, key, math.min(n, held)))),
                { width = bw[i], height = 34, size = 12, kind = "outline", enabled = held >= 1 }) then
            local got = StationEquity:sell(g, key, n)
            notify(string.format("Sold shares of %s: +%s.", label, PlayerWallet.format(got)), true)
        end
    end
    if button("SELL ALL", { width = bw[3], height = 34, size = 12, kind = "danger", hold = true, popupHold = true, enabled = held > 0 }) then
        local got = StationEquity:sell(g, key, held)
        notify(string.format("Sold your stake in %s: +%s.", label, PlayerWallet.format(got)), true)
    end
    Gui:endContainer()
    StationFrame.gap(1, 6)
    rule()
    StationFrame.gap(1, 2)

    -- Fund its growth
    local q, qwhy = StationEquity:investQuote(g, key)
    StationFrame.heading("Fund an expansion", q and string.format("+%.1f shares", q.shares) or nil)
    if q then
        StationFrame.para(bodyW, string.format("Pay the labor of a %s: the new shares are yours, and the "
            .. "station grows once its materials come in (it will ask for them).", q.plan.name), 13, C.SUB)
        if button(string.format("INVEST  ·  %s", StationFrame.credits(q.cost)), { width = StationFrame.split(bodyW, 1)[1],
                height = 38, size = 12, kind = "outline", enabled = PlayerWallet:has(q.cost) }) then
            local ok, err = StationEquity:invest(g, key, label)
            notify(ok and string.format("Investment made: %s at %s.", q.plan.name, label)
                or StationFrame.failureText("Cannot invest", err), ok)
        end
    else
        txt(qwhy or "Not now.", F.BODY, 13, C.DIM)
    end
    StationFrame.endBody()
    StationFrame.endPanel()

    -- Every stake
    StationFrame.panel(rightW, H)
    local list = StationEquity:list()
    local worth = 0
    for _, e in ipairs(list) do worth = worth + (e.stake.value or 0) * e.stake.shares / 100 end
    StationFrame.titleBar("YOUR HOLDINGS", string.format("%d station%s  ·  %s", #list, #list == 1 and "" or "s",
        StationFrame.credits(math.floor(worth))))
    if #list == 0 then
        StationFrame.empty(rightW, "No stakes yet", "Buy into the stations you trade with: they pay dividends "
            .. "every hour, pull their systems your way, and at 51 shares fly your colors. Your stakes "
            .. "show here, to add to or sell from anywhere.")
        StationFrame.endPanel()
        return
    end
    local nameW = rightW - 40 - 90 - 120 - 190 - 36
    StationFrame.columns({ { nameW, "STATION" }, { 90, "SHARES", RIGHT }, { 120, "DIVIDENDS", RIGHT }, { 190, "", RIGHT } })
    local rowH = StationFrame.CARD
    local first, last = StationFrame.list("equity", #list, math.max(1, math.floor((H - 62 - 36 - 20) / rowH)), rowH)
    for i = first, last do
        local e = list[i]
        local s = e.stake
        StationFrame.row(rowH)
        local system = g.galaxy and g.galaxy.systems[s.systemId]
        StationFrame.twoLine(nameW, truncate(s.label, nameW, F.HEAD_SEMI, 14), (system and system.name or "?")
            .. (e.key == key and "  ·  here" or ""), StationEquity:isMajority(e.key) and C.ACCENT or C.TEXT, F.HEAD_SEMI)
        cell(90, string.format("%.1f", s.shares), F.MONO, 14, StationEquity:isMajority(e.key) and C.ACCENT or C.TEXT, RIGHT)
        cell(120, StationFrame.credits(math.floor(s.earned)), F.MONO, 13, C.GAIN, RIGHT)
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(px(190))
        Gui:setSpacing(px(8))
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        if button("+1", { width = 56, height = 30, size = StationFrame.type.caption, enabled = (StationEquity:canBuy(g, e.key)) > 0 }) then
            buy(g, e.key, s.label, 1)
        end
        if button("SELL ALL", { width = 110, height = 30, size = StationFrame.type.caption, kind = "danger", hold = true, popupHold = true }) then
            local got = StationEquity:sell(g, e.key, s.shares)
            notify(string.format("Sold your stake in %s: +%s.", s.label, PlayerWallet.format(got)), true)
        end
        Gui:endContainer()
        StationFrame.endRow()
    end
    StationFrame.endList()
    StationFrame.more(#list, last)
    StationFrame.endPanel()
end
