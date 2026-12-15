local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local Items, PlayerWallet, PlayerCargo = S.Items, S.PlayerWallet, S.PlayerCargo
local PlayerFactories = S.PlayerFactories
local BountyBoard, ContractBoard = S.BountyBoard, S.ContractBoard
local StationFrame, state = S.StationFrame, S.state
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local clip = StationFrame.clip
local button, rule = StationFrame.button, StationFrame.rule
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify = S.game, S.stationKey, S.notify

local StationTabs = {}
------------------------------------------------------------------------------
-- Contracts: what this station asks for (couriers, procurement, mining,
-- escorts) above, your contracts below with the way to hand them in; the
-- one picked on the right.

local function kindColor(kind)
    local c = ContractBoard.kindColor(kind)
    return Color(c[1], c[2], c[3], 1)
end

local function clock(seconds)
    seconds = math.max(0, seconds)
    return string.format("%d:%02d", math.floor(seconds / 60), math.floor(seconds % 60))
end

--- Where a contract is handed in, for the lists.
local function contractWhere(g, k)
    if k.ready then
        local key, label = ContractBoard.handInAt(k)
        if key == stationKey() then return "Done: hand it in here", C.GREEN end
        return "Done: hand it in at " .. (label or "?"), C.GREEN
    end
    if k.kind == "escort" then
        local r = k.record
        local c = r and r.convoy
        if c and c.ambushed then return "Under attack", C.AMBER end
        if c and c.hold then return "Waiting for you to escort it", C.SUB end
        return "Under way to " .. ((k.escortTo and k.escortTo.label) or "?"), C.SUB
    end
    if ContractBoard.isMark(k.kind) then
        local r = k.record
        return (r and not r.dead and not r.removed) and "The mark is on your HUD" or "The mark is gone", C.SUB
    end
    local key, label, system = ContractBoard.handInAt(k)
    if key == stationKey() then return "Hand in here", C.GREEN end
    if system ~= g.currentSystemId then
        local j = BountyBoard.jumpsBetween(g.galaxy, g.currentSystemId, system)
        local s = g.galaxy and g.galaxy.systems[system]
        return string.format("At %s in %s, %s", label or "?", s and s.name or "?",
            j and (j .. (j == 1 and " jump" or " jumps")) or "?"), C.SUB
    end
    return "At " .. (label or "?") .. " (on your HUD)", C.SUB
end

function StationTabs.contracts(_station, W, H)
    local st = state.contracts
    local g = game()
    local dock = g.docked
    local offers = dock and ContractBoard:board(g, dock) or {}
    local contracts = ContractBoard.contracts
    local maxC = Config.game.contracts.maxActive
    local detailW = 460
    local leftW = W - detailW - 24
    st.index = math.max(1, math.min(st.index or 1, math.max(1, #offers)))

    local bottomH = math.max(250, math.floor(H * 0.42))
    local tableH = H - bottomH - 16

    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(leftW), px(H))
    Gui:setSpacing(px(16))

    -- What the station asks for
    local stale = dock and ContractBoard:nextStale(g, dock)
    StationFrame.panel(leftW, tableH)
    StationFrame.titleBar("STATION REQUESTS", string.format("%d posted%s", #offers,
        stale and ("  ·  next lapses in " .. clock(math.max(0, stale))) or ""), function()
        txt(string.format("DONE %d", ContractBoard.completed), F.MONO, 13, C.SUB)
        if dock and button("REFRESH", { kind = "outline", height = 30, size = 11, pad = 10 }) then
            local n = ContractBoard:redraw(g, dock)
            notify(n > 0 and string.format("%d lapsed request%s replaced.", n, n == 1 and "" or "s")
                or "Every request still stands.")
            st.index = 1
        end
    end)
    local titleW = leftW - 40 - 150 - 110 - 140 - 48
    StationFrame.columns({ { 150, "KIND" }, { titleW, "REQUEST" }, { 110, "TIME", RIGHT }, { 140, "REWARD", RIGHT } })
    local visible = math.max(1, math.floor((tableH - 62 - 36 - 20) / 58))
    local first, last = StationFrame.list("contracts", #offers, visible, 58)
    if #offers == 0 then
        Gui:beginStackContainer()
        Gui:setPadding(px(20), px(14))
        txt("Nothing asked for just now.", F.BODY, 14, C.DIM)
        Gui:endContainer()
    end
    for i = first, last do
        local o = offers[i]
        local kc = kindColor(o.kind)
        local _, click = StationFrame.row(58, st.index == i)
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(px(150))
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(8))
        Gui:beginStackContainer()
        Gui:setFixedSize(px(8), px(8))
        Gui:setBackgroundColor(kc)
        Gui:endContainer()
        txt(ContractBoard.KIND_NAMES[o.kind]:upper(), F.HEAD, 15, kc)
        Gui:endContainer()
        local sub = ContractBoard.carries(o.kind) and string.format("deposit %s", StationFrame.credits(o.collateral))
            or (ContractBoard.isMark(o.kind) and (o.kind == "hit" and "a security captain: a serious crime" or "a trader: a crime"))
            or (o.kind == "escort" and string.format("%d ambush%s expected", o.ambushes, o.ambushes == 1 and "" or "es"))
            or (o.rare and "rare here: premium pay" or "for this station")
        StationFrame.twoLine(titleW, clip(o.title, 52), sub, C.TEXT, F.HEAD_SEMI)
        cell(110, clock(o.duration), F.MONO, 14, C.SUB, RIGHT)
        cell(140, StationFrame.credits(o.reward), F.MONO, 15, C.AMBER, RIGHT)
        StationFrame.endRow()
        if click then st.index = i end
    end
    StationFrame.endList()
    StationFrame.more(#offers, last)
    StationFrame.endPanel()

    -- Your contracts
    StationFrame.panel(leftW, bottomH)
    StationFrame.titleBar("MY CONTRACTS", string.format("%d of %d", #contracts, maxC), nil, 17)
    local rowH = 56
    local myVisible = math.max(1, math.floor((bottomH - 62 - 10) / (rowH + 8)))
    local mf, ml = StationFrame.list("mycontracts", #contracts, myVisible, rowH + 8)
    if #contracts == 0 then
        Gui:beginStackContainer()
        Gui:setPadding(px(16), px(12))
        StationFrame.para(leftW - 32, "None.", 13, C.DIM)
        Gui:endContainer()
    end
    for i = mf, ml do
        local k = contracts[i]
        if k then
            local kc = kindColor(k.kind)
            local can, why = ContractBoard:canDeliver(g, dock, k)
            Gui:beginHorizontalContainer()
            Gui:setFixedSize(px(leftW - 32), px(rowH))
            Gui:setBackgroundColor(C.TILE)
            Gui:setBorderWidth(1)
            Gui:setBorderColor(C.RULE)
            Gui:setPadding(px(12), 0)
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setSpacing(px(12))
            Gui:beginVerticalContainer()
            Gui:setFixedWidth(px(leftW - 32 - 24 - 150 - 140 - 24))
            txt(clip(k.title or "?", 64), F.HEAD_SEMI, 14, kc)
            local where, wc = contractWhere(g, k)
            if why and why:find("on hand") then where = where .. "  ·  " .. why end
            if k.expiresAt then where = where .. "  ·  " .. clock(k.expiresAt - (g.simTime or 0)) .. " left" end
            txt(where, F.BODY, 12, wc)
            Gui:endContainer()
            cell(150, StationFrame.credits(k.reward), F.MONO, 14, C.AMBER, RIGHT)
            Gui:beginStackContainer()
            Gui:setFixedWidth(px(140))
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            if k.kind ~= "escort" or k.ready then
                if button(can and "HAND IN" or "ABANDON", { height = 30, size = 12, pad = 8,
                        kind = can and "primary" or nil }) then
                    if can then
                        local ok, err = ContractBoard:deliver(g, dock, k)
                        if ok then
                            S.Sfx.play("trade_sell", 0.75)
                            S.UIJuice.action("sell", "+" .. PlayerWallet.format(k.reward),
                                "CONTRACT COMPLETE", k.title or "")
                        else
                            S.Sfx.play("ui_error", 0.7)
                            S.UIJuice.pulse("error")
                        end
                        g:notify(ok and string.format("Contract done: +%s%s.", PlayerWallet.format(k.reward),
                            (k.collateral or 0) > 0 and string.format(" (deposit of %s back)", PlayerWallet.format(k.collateral)) or "")
                            or ("Cannot hand it in: " .. (err or "no")), ok and { 0.45, 0.95, 0.6 } or { 1.0, 0.4, 0.3 })
                        if not ok then StationFrame.failed("Cannot hand it in: " .. (err or "no")) end
                    else
                        k.expiresAt = g.simTime or 0 -- lapses (a courier's deposit with it) on the next step
                        S.UIJuice.pulse("error")
                        g:notify("Contract abandoned" .. ((k.collateral or 0) > 0 and ": the deposit is forfeit." or "."),
                            { 1.0, 0.6, 0.35 })
                    end
                end
            end
            Gui:endContainer()
            Gui:endContainer()
        end
    end
    StationFrame.endList()
    StationFrame.more(#contracts, ml, 16)
    StationFrame.endPanel()
    Gui:endContainer()

    -- The one picked
    local o = offers[st.index]
    StationFrame.panel(detailW, H, { pad = 24, padY = 22, spacing = 14 })
    if not o then
        txt("Nothing selected.", F.BODY, 15, C.DIM)
        StationFrame.endPanel()
        return
    end
    local kc = kindColor(o.kind)
    txt(ContractBoard.KIND_NAMES[o.kind]:upper() .. " CONTRACT", F.HEAD, 16, kc)
    StationFrame.para(detailW - 48, o.title, 22, C.TEXT)
    rule()
    local function pair(label, value, color)
        Gui:beginStackContainer()
        Gui:setFixedWidth(px(detailW - 48))
        txt(label, F.BODY_SEMI, 12, C.DIM)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        txt(value, F.BODY_SEMI, 14, color or C.TEXT)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end
    local item = o.itemId and Items:getDefinition(o.itemId)
    pair("FROM", o.issuerLabel or "-")
    pair("TIME", clock(o.duration))
    if ContractBoard.isMark(o.kind) then
        pair("MARK", o.markName or "?")
        pair("ESCORTS", tostring(o.escorts or 0), C.AMBER)
    elseif ContractBoard.carries(o.kind) then
        local tonnes = o.units * (item and item.mass or 5)
        pair("TO", string.format("%s%s", o.destLabel or "?", o.jumps > 0 and string.format(", %d jump%s", o.jumps,
            o.jumps == 1 and "" or "s") or ", this system"))
        pair("CARGO", o.kind == "smuggle" and string.format("%d %s, %d t", o.units, item and item.displayName or "?", tonnes)
            or string.format("%d packages, %d t", o.units, tonnes))
        pair("DEPOSIT", StationFrame.credits(o.collateral), C.AMBER)
        local free = PlayerCargo:get():getFreeMass()
        pair("ROOM IN YOUR HOLD", string.format("%d t", math.floor(free)), free >= tonnes and C.GREEN or C.RED)
    elseif o.kind == "procure" or o.kind == "mining" then
        local have = PlayerCargo:get():count(o.itemId)
        local hangar = dock and dock.key and PlayerFactories:hangar(dock.key)
        have = have + (hangar and hangar:count(o.itemId) or 0)
        pair("WANTED", string.format("%d %s", o.units, item and item.displayName or "?"))
        pair("YOU HAVE HERE", tostring(have), have >= o.units and C.GREEN or C.SUB)
        if item and item.startEquilibriumPrice then
            pair("MARKET VALUE", StationFrame.credits(o.units * item.startEquilibriumPrice))
        end
    elseif o.kind == "escort" then
        pair("TO", o.escortTo and o.escortTo.label or "?")
        pair("TRADER", "'" .. o.convoy .. "'")
        pair("AMBUSHES", string.format("%d expected", o.ambushes), C.AMBER)
    end
    rule()
    pair("REWARD", StationFrame.credits(o.reward), C.AMBER)
    pair("STANDING", string.format("+%.2f with the station's owners", Config.game.contracts.standing), C.GREEN)
    rule()
    local blockReason = nil
    if #contracts >= maxC then
        blockReason = string.format("Contract limit reached (%d / %d active).", #contracts, maxC)
    elseif ContractBoard.carries(o.kind) then
        local tonnes = o.units * (item and item.mass or 5)
        local free = PlayerCargo:get():getFreeMass()
        if not PlayerWallet:has(o.collateral or 0) then
            blockReason = string.format("Need %s for the deposit.", StationFrame.credits(o.collateral or 0))
        elseif free < tonnes then
            blockReason = string.format("Not enough hold space (%d t needed, %d t free).", tonnes, math.floor(free))
        end
    end
    if blockReason then
        Gui:beginHorizontalContainer()
        Gui:setPadding(px(12), px(10))
        Gui:setBackgroundColor(Color(C.RED.r, C.RED.g, C.RED.b, 0.12))
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.RED)
        StationFrame.para(detailW - 76, blockReason, 13, C.RED)
        Gui:endContainer()
    end
    if button("ACCEPT CONTRACT", { kind = "primary", width = detailW - 48, height = 52, size = 17,
            enabled = blockReason == nil }) then
        ---@type boolean, string|nil
        local ok, why = false, "dock first"
        if dock then ok, why = ContractBoard:accept(g, dock, o) end
        if ok then
            S.Sfx.play("ui_confirm", 0.75)
            S.UIJuice.action("contract", "CONTRACT ACCEPTED", "CONTRACT SIGNED",
                string.format("%s  ·  %s", o.title or "Contract", StationFrame.credits(o.reward or 0)))
        else
            S.Sfx.play("ui_error", 0.7)
            S.UIJuice.pulse("error")
        end
        g:notify(ok and ("Contract taken: " .. o.title) or ("Cannot take it: " .. (why or "no")),
            ok and { 0.45, 0.95, 0.6 } or { 1.0, 0.4, 0.3 })
        if not ok then StationFrame.failed("Cannot take it: " .. (why or "no")) end
    end
    StationFrame.endPanel()
end


return StationTabs.contracts
