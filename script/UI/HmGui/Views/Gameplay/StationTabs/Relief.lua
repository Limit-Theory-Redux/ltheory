local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local E = require("UI.HmGui.Styles.EdgeStyle")
local Relief = require("Modules.Economy.Managers.Relief")
local Polities = require("Modules.NPC.Polities")
local Gatefire = require("Modules.Navigation.Managers.Gatefire")
local Navigators = require("Modules.Navigation.Managers.Navigators")
local BountyBoard = S.BountyBoard
local Items, PlayerWallet = S.Items, S.PlayerWallet
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell, rule = StationFrame.px, StationFrame.txt, StationFrame.cell, StationFrame.rule
local button, truncate = StationFrame.button, StationFrame.truncate
local RIGHT = AlignHorizontal.Right
local game, notify = S.game, S.notify

------------------------------------------------------------------------------
-- RELIEF: the galaxy's crises (Modules/Economy/Managers/Relief.lua), on one
-- board every station shows. The list on the left; the one picked on the
-- right, with the ways to meet it: hand the goods in (at its station), fund
-- a convoy, or plot a course there.

local uiState = { index = 1 }

---@param kind string
---@param alpha number|nil
---@return Color
local function kindColor(kind, alpha)
    local c = Relief.KIND_COLORS[kind] or { 0.8, 0.8, 0.8 }
    return E.rgb(c, alpha or 1)
end

---@param seconds number
---@return string
local function clock(seconds)
    seconds = math.max(0, seconds)
    if seconds >= 3600 then
        return string.format("%dh %02dm", math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
    end
    return string.format("%d:%02d", math.floor(seconds / 60), math.floor(seconds % 60))
end

--- Who has met how much: the player (green), their convoys under way
--- (faint green), the owner and guild (grey), what is left (dark).
---@param width number
---@param height number
---@param a ReliefAppeal
local function progressBar(width, height, a)
    local coming = 0
    for _, cv in ipairs(a.convoys) do coming = coming + cv.units end
    local parts = {
        { Relief.progress(a), E.color.friendly },
        { math.min(1, coming / math.max(1, a.need)), E.alpha(E.color.friendly, 0.35) },
        { a.rivals, E.alpha(E.color.sub, 0.8) },
    }
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(px(width), px(height))
    Gui:setBackgroundColor(C.TILE)
    Gui:setSpacing(0)
    local acc = { used = 0 }
    for _, p in ipairs(parts) do
        local pw = math.min(width - acc.used, math.floor(width * p[1] + 0.5))
        if pw > 0 then
            Gui:beginStackContainer()
            Gui:setFixedSize(px(pw), px(height))
            Gui:setBackgroundColor(p[2])
            Gui:endContainer()
            acc.used = acc.used + pw
        end
    end
    Gui:endContainer()
end

---@param g Meridian
---@param a ReliefAppeal
---@return string
local function whereText(g, a)
    local system = g.galaxy and g.galaxy.systems[a.systemId]
    local name = system and system.name or "?"
    if a.systemId == g.currentSystemId then
        return a.kind == "blockade" and (name .. ", this system") or (a.label .. ", this system")
    end
    local j = BountyBoard.jumpsBetween(g.galaxy, g.currentSystemId, a.systemId)
    local at = a.kind == "blockade" and name or (a.label .. " in " .. name)
    return string.format("%s, %s", at, j and (j .. (j == 1 and " jump" or " jumps")) or "?")
end

---@param _station Entity
---@param W number
---@param H number
return function(_station, W, H)
    local g = game()
    local dock = g.docked
    local list = Relief:board()
    local t = g.simTime or 0
    local detailW = 460
    local leftW = W - detailW - 24
    uiState.index = math.max(1, math.min(uiState.index, math.max(1, #list)))

    -- The board
    StationFrame.panel(leftW, H)
    local grateful = 0
    for _, untilT in pairs(Relief.grateful) do if untilT > t then grateful = grateful + 1 end end
    StationFrame.titleBar("RELIEF APPEALS", string.format("%d open  ·  galaxy-wide%s", #list,
        grateful > 0 and string.format("  ·  %d system%s grateful", grateful, grateful == 1 and "" or "s") or ""))
    local titleW = leftW - 40 - 130 - 120 - 150 - 48
    local rowH = 64
    local visible = math.max(1, math.floor((H - 62 - 36 - 20) / rowH))
    if #list == 0 then
        StationFrame.empty(leftW, "No appeals just now", "Shortages, ships lost and pirate blockades post "
            .. "here as they happen, anywhere in the galaxy. Check back after a jump or two.")
    else
        StationFrame.columns({ { 130, "CRISIS" }, { titleW, "APPEAL" }, { 120, "TIME", RIGHT },
            { 150, "PROGRESS", RIGHT } })
    end
    local first, last = StationFrame.list("relief", #list, visible, rowH)
    for i = first, last do
        local a = list[i]
        local kc = kindColor(a.kind)
        local _, click = StationFrame.row(rowH, uiState.index == i)
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(px(130))
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(8))
        Gui:beginStackContainer()
        Gui:setFixedSize(px(8), px(8))
        Gui:setBackgroundColor(kc)
        Gui:endContainer()
        txt(Relief.KIND_NAMES[a.kind]:upper(), F.HEAD, 15, kc)
        Gui:endContainer()
        StationFrame.twoLine(titleW, truncate(Relief.title(a), titleW, F.HEAD_SEMI, 14),
            truncate(whereText(g, a), titleW, F.BODY, 12), C.TEXT, F.HEAD_SEMI)
        cell(120, clock(a.expiresAt - t), F.MONO, 14, C.SUB, RIGHT)
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(px(150))
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setSpacing(px(4))
        txt(string.format("you %d%%", math.floor(Relief.progress(a) * 100 + 0.5)), F.MONO, 13,
            Relief.progress(a) > 0 and C.GAIN or C.DIM)
        progressBar(130, 6, a)
        Gui:endContainer()
        StationFrame.endRow()
        if click then uiState.index = i end
    end
    StationFrame.endList()
    StationFrame.more(#list, last)
    StationFrame.endPanel()

    -- The one picked
    local a = list[uiState.index]
    local bodyW = detailW - 2 * StationFrame.BODY_PAD
    StationFrame.panel(detailW, H)
    if not a then
        StationFrame.titleBar("How relief works")
        StationFrame.body(14)
        StationFrame.para(bodyW, "Meeting an appeal moves its system toward you, more than any contract, "
            .. "and leaves it grateful for a day: your share there holds and your contracts there count for more.",
            13, C.SUB)
        for n, step in ipairs({
            { "Hand in", "Dock where the appeal is posted with the goods it wants in your hold." },
            { "Fund a convoy", "Pay from anywhere; it counts a little less, and some convoys are lost." },
            { "Fight", "A blockade wants pirates shot down in its system, or guns hired to do it." },
        }) do
            Gui:beginHorizontalContainer()
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
            Gui:setSpacing(px(12))
            StationFrame.letter(tostring(n), C.ACCENT, 26)
            Gui:beginVerticalContainer()
            Gui:setSpacing(px(3))
            txt(step[1], F.BODY_SEMI, 14, C.TEXT)
            StationFrame.para(bodyW - 38, step[2], 13, C.DIM)
            Gui:endContainer()
            Gui:endContainer()
        end
        StationFrame.endBody()
        StationFrame.endPanel()
        return
    end
    local kc = kindColor(a.kind)
    StationFrame.titleBar(Relief.KIND_NAMES[a.kind], string.format("severity %.1f", a.severity))
    StationFrame.body(10)
    StationFrame.para(bodyW, Relief.title(a), 20, C.TEXT, F.BODY_SEMI)
    StationFrame.bar(bodyW, 2, 1, kc)
    StationFrame.gap(1, 2)
    ---@param label string
    ---@param value string
    ---@param color? Color
    local function pair(label, value, color) StationFrame.pair(bodyW, label, value, color) end
    local owner = Polities:ownerOf(a.systemId)
    pair("Where", truncate(whereText(g, a), bodyW - 70, F.BODY_SEMI, 14))
    pair("Held by", owner and owner.name or "?")
    pair("Time left", clock(a.expiresAt - t), C.VALUE)
    if a.kind == "blockade" then
        pair("Pirates down", string.format("%d of %d", math.floor(a.got), a.need))
    else
        local def = a.itemId and Items:getDefinition(a.itemId)
        pair("Wanted", string.format("%d %s", a.need, def and def.displayName or "?"))
        pair("Handed in", string.format("%d by you, %d by convoy", math.floor(a.got), math.floor(a.funded)))
        if def and def.startEquilibriumPrice then
            pair("Pays", string.format("%s a unit", StationFrame.credits(math.floor(def.startEquilibriumPrice
                * Config.game.relief.payMult))), C.VALUE)
        end
    end
    pair("Your part", string.format("%d%% met  ·  %d%% credit  ·  others %d%%",
        math.floor(Relief.progress(a) * 100 + 0.5), math.floor(Relief.credit(a) * 100 + 0.5),
        math.floor(a.rivals * 100 + 0.5)), C.GAIN)
    progressBar(bodyW, 8, a)
    pair("Influence", string.format("up to +%.1f%% share there",
        Relief.influenceOf(a) * Polities:resist(a.systemId) * 100), C.GAIN)
    StationFrame.gap(1, 6)
    rule()
    StationFrame.gap(1, 4)

    -- In person
    if a.kind ~= "blockade" then
        local can, why = Relief:canDeliver(g, dock, a)
        if button(can > 0 and string.format("HAND IN %d", can) or "HAND IN", { kind = "primary",
                width = StationFrame.split(bodyW, 1)[1], height = 42, size = 13, enabled = can > 0 }) and dock then
            local units, pay = Relief:deliver(g, dock, a)
            if units > 0 then
                S.Sfx.play("trade_sell", 0.75)
                notify(string.format("Relief handed in: %s, +%s.", StationFrame.plural(units, "unit"), PlayerWallet.format(pay)), true)
            end
        end
        if can <= 0 and why then txt(why, F.BODY, 12, C.DIM) end
    else
        StationFrame.para(bodyW, a.systemId == g.currentSystemId
            and "Every pirate you shoot down here counts." or "Go there and shoot pirates down.", 13, C.SUB)
    end

    -- By convoy
    local q, qwhy = Relief:quote(g, a)
    local fundLabel = a.kind == "blockade" and "HIRE GUNS" or "FUND CONVOY"
    if q then
        local enough = PlayerWallet:has(q.cost)
        if button(string.format("%s  ·  %s", fundLabel, StationFrame.credits(q.cost)), {
                width = StationFrame.split(bodyW, 1)[1], height = 38, size = 12, kind = "outline", enabled = enough }) then
            local ok, err = Relief:fund(g, a)
            notify(ok and string.format("%s under way: %d in %s.", a.kind == "blockade" and "Hired guns" or "Convoy",
                q.units, clock(q.eta)) or StationFrame.failureText(
                a.kind == "blockade" and "Cannot hire guns" or "Cannot fund convoy", err), ok)
        end
        txt(string.format("%d %s  ·  arrives in %s  ·  %d%% risk  ·  counts %d%%", q.units,
            a.kind == "blockade" and "kills" or "units", clock(q.eta), math.floor(q.loss * 100 + 0.5),
            math.floor(Config.game.relief.convoyWeight * 100 + 0.5)), F.BODY, 12, enough and C.SUB or C.WARN)
    elseif qwhy then
        txt(qwhy, F.BODY, 12, C.DIM)
    end

    if a.systemId ~= g.currentSystemId and g.galaxy then
        if button("SET COURSE", { width = StationFrame.split(bodyW, 1)[1], height = 34,
                size = 12 }) then
            local route = Gatefire.route(g.galaxy, g.currentSystemId, a.systemId, g:playerHullClass(), Navigators.licensed())
            if route and #route > 0 then
                g:setCourse(route)
                notify("Course plotted to " .. whereText(g, a), true)
            end
        end
    end
    StationFrame.endBody()
    StationFrame.endPanel()
end
