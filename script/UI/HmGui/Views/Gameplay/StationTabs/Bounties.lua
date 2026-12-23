local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local E = require("UI.HmGui.Styles.EdgeStyle")
local PlayerFactories = S.PlayerFactories
local BountyBoard = S.BountyBoard
local StationFrame, state = S.StationFrame, S.state
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local truncate, truncateAffix = StationFrame.truncate, StationFrame.truncateAffix
local button, rule = StationFrame.button, StationFrame.rule
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify = S.game, S.stationKey, S.notify

local StationTabs = {}
------------------------------------------------------------------------------
-- BOUNTY BOARD
--
-- Left: the open bounties (difficulty, target, last seen, reward), then
-- your contracts beside the requisitions (Mk II fittings for
-- commendations). Right: the one picked, its bundle and the way to take it.
-- Along the top: your vouchers to cash, commendations and renown.

---@param index integer
---@return Color
local function tierColor(index)
    local c = BountyBoard.tierColor(index)
    return E.rgb(c, 1)
end

--- Cash every voucher in hand, if this station pays them: any that is not
--- a pirate's, and never for a captain flying the Black Flag.
---@param g Meridian
function StationTabs.cashVouchers(g)
    local dock = g.docked
    if require("Modules.NPC.PlayerFaction"):isPirate() then
        notify("No realm pays a pirate's bounty vouchers.", false)
        return
    end
    if not dock or require("Modules.NPC.Factions").isPirate(dock.faction) then
        notify("Pirates do not pay bounty vouchers.", false)
        return
    end
    local paid = BountyBoard:cash(g)
    if not paid then return end
    S.Sfx.play("trade_sell", 0.75)
    S.UIJuice.gain("bounty", { amount = paid.credits, unit = "cr", note = "BOUNTY PAID",
        label = string.format("%d voucher%s", paid.count, paid.count == 1 and "" or "s") })
    g:logMessage(string.format("Cashed %s: %s and %s. The law thinks better of you.",
        StationFrame.plural(paid.count, "bounty voucher"), S.PlayerWallet.format(paid.credits),
        StationFrame.plural(paid.commendations, "commendation")),
        { 1.0, 0.85, 0.35 })
end

---@param _station Entity
---@param W number
---@param H number
function StationTabs.bounties(_station, W, H)
    local st = state.bounty
    local g = game()
    BountyBoard:refresh(g)
    local posted = BountyBoard.offers
    -- What the search keeps, in the columns' order (a copy: the board's own
    -- list keeps its order)
    local query = StationFrame.query("bounties")
    ---@type BountyContract[]
    local offers = {}
    for _, o in ipairs(posted) do
        if StationFrame.matches(query, o.callsign, o.tierName, o.area, o.kind, o.clanName) then offers[#offers + 1] = o end
    end
    local sort = StationFrame.sorter("bounties", "reward")
    ---@param o BountyContract
    ---@return string
    local function target(o) return (o.callsign or ""):lower() end
    StationFrame.sortRows(offers, sort, {
        ---@param o BountyContract
        ---@return integer
        tier = function(o) return o.tier or 0 end,
        target = target,
        ---@param o BountyContract
        ---@return string
        where = function(o) return (o.area or ""):lower() end,
        ---@param o BountyContract
        ---@return number
        reward = function(o) return o.reward or 0 end,
    }, target)
    local contracts = BountyBoard.contracts
    local maxC = Config.game.bounties.maxContracts --[[@as integer]]
    local detailW = 460
    local leftW = W - detailW - 24
    st.index = math.max(1, math.min(st.index or 1, math.max(1, #offers)))
    local key = stationKey()
    local hangar = key and PlayerFactories:hangar(key)

    local bottomH = math.max(250, math.floor(H * 0.42))
    local tableH = H - bottomH - 16

    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(leftW), px(H))
    Gui:setSpacing(px(16))

    -- The open bounties
    local count, owed, _ = BountyBoard:voucherTotal()
    StationFrame.panel(leftW, tableH)
    StationFrame.titleBar("OPEN BOUNTIES", string.format("%d posted  ·  in this system", #posted), function()
        StationFrame.figure("Vouchers", count > 0 and string.format("%d  ·  %s", count, StationFrame.credits(owed))
            or "none", count > 0 and C.ACCENT or C.DIM)
        if count > 0 then
            if button("CLAIM REWARDS", { kind = "primary", width = 156, height = 30, size = StationFrame.type.caption }) then
                StationTabs.cashVouchers(g)
            end
            StationFrame.gap(10, 1)
        end
        StationFrame.figure("Commendations", tostring(BountyBoard.commendations), C.VALUE)
        -- Renown, and once the clans hunt you, the price they put on your head
        local Renown = require("Modules.NPC.Renown")
        StationFrame.figure("Renown", string.format("%s  ·  %s", (Renown:rank()).name,
            StationFrame.grouped(math.floor(Renown.points))), C.SUB)
        if Renown:level() >= Config.game.fame.huntedFrom then
            StationFrame.figure("Clan bounty", StationFrame.credits(Renown:price()), C.WARN)
        end
        if button("REFRESH", { kind = "outline", width = 96, height = 30, size = StationFrame.type.caption }) then
            local n = BountyBoard:redraw(g)
            notify(n > 0 and string.format("%d new bount%s posted.", n, n == 1 and "y" or "ies")
                or "No new bounties.")
            st.index = 1
        end
    end)
    local nameW = leftW - 40 - 150 - 300 - 140 - 48
    -- (the title bar is full: the search on a line of its own)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(14), px(6))
    StationFrame.search("bounties", 200, "Search bounties")
    Gui:endContainer()
    StationFrame.columns({ { 150, "DIFFICULTY", nil, "tier" }, { nameW, "TARGET", nil, "target" },
        { 300, "LAST SEEN", nil, "where" }, { 140, "REWARD", RIGHT, "reward" } }, nil, sort)
    local visible = math.max(1, math.floor((tableH - 62 - 36 - 20 - 40) / StationFrame.CARD))
    local first, last = StationFrame.list("bounties", #offers, visible, StationFrame.CARD)
    if #offers == 0 and query ~= "" then
        StationFrame.empty(leftW, string.format("No bounties match '%s'", query),
            "Try part of a name or a place, or clear the search.", "info")
    elseif #offers == 0 then
        StationFrame.empty(leftW, "No new bounties just now",
            "Wanted ships are posted as the realm learns of them. Check back later, or try a station in a rougher system.",
            "mercenary")
    end
    for i = first, last do
        local o = offers[i]
        local _, click = StationFrame.row(StationFrame.CARD, st.index == i)
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(px(150))
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(8))
        require("UI.BountyBadge").gui(px(30), o.tier)
        txt(o.tierName, F.HEAD, 16, C.TEXT)
        Gui:endContainer()
        local shipClass = BountyBoard.shipClass(o.tier)
        StationFrame.twoLine(nameW, truncateAffix("'", o.callsign, "'", nameW, F.HEAD_SEMI, 14),
            o.nemesis and ("NEMESIS  ·  " .. shipClass) or shipClass,
            C.TEXT, F.HEAD_SEMI)
        cell(300, truncate(o.area or "—", 300, F.BODY, 14), F.BODY, 14, C.SUB)
        cell(140, StationFrame.credits(o.reward), F.MONO, 15, C.VALUE, RIGHT)
        StationFrame.endRow()
        if click then st.index = i end
    end
    StationFrame.endList()
    StationFrame.more(#offers, last)
    StationFrame.endPanel()

    -- Contracts and requisitions, side by side
    local halfW = math.floor((leftW - 16) / 2)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(16))
    StationFrame.panel(halfW, bottomH)
    StationFrame.titleBar("MY CONTRACTS", string.format("%d of %d", #contracts, maxC), nil, 17)
    local contractRowH = 52
    local contractStride = contractRowH + 8
    local contractVisible = math.max(1, math.floor((bottomH - 62 - 20) / contractStride))
    local cf, cl = StationFrame.list("bountyContracts", #contracts, contractVisible, contractStride)
    if #contracts == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(px(16), px(12))
        StationFrame.para(halfW - 32, "None taken. Pick a bounty above and accept it: it waits here until you cash the voucher.", 13, C.DIM)
        Gui:endContainer()
    end
    for i = cf, cl do
        local c = contracts[i]
        if c then
            local tc = tierColor(c.tier)
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
            Gui:setFixedHeight(px(contractStride))
            Gui:setPadding(px(16), px(4))
            Gui:beginStackContainer()
            Gui:setFixedSize(px(halfW - 32), px(contractRowH))
            Gui:setBackgroundColor(C.TILE)
            Gui:setBorderWidth(1)
            Gui:setBorderColor(C.RULE)
            Gui:setPadding(px(12), 0)
            Gui:beginVerticalContainer()
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            local contractTextW = (halfW - 32 - 24) - (c.revenge and 0 or 96)
            txt(truncateAffix((c.tierName or "?") .. " '", c.callsign, "'", contractTextW, F.HEAD_SEMI, 15), F.HEAD_SEMI, 15, tc)
            ---@type string
            local where
            if c.revenge then
                where = "Hunting you"
            elseif c.record and c.record.fleeing then
                where = "Running for a gate"
            elseif c.systemId and c.systemId ~= g.currentSystemId then
                local j = BountyBoard.jumpsBetween(g.galaxy, g.currentSystemId, c.systemId)
                where = string.format("In %s, %s", c.systemName or "?", j and (j .. (j == 1 and " jump" or " jumps")) or "?")
            else
                where = "Here: on your HUD"
            end
            if c.expiresAt then
                local left = math.max(0, c.expiresAt - (g.simTime or 0))
                where = where .. string.format("  ·  %d:%02d left", math.floor(left / 60), math.floor(left % 60))
            end
            txt(where, F.BODY, 12, c.record and c.record.fleeing and C.WARN or C.DIM)
            Gui:endContainer()
            if not c.revenge then
                Gui:beginStackContainer()
                Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
                if button("ABANDON", { height = 30, size = StationFrame.type.caption, pad = 8, kind = "danger", hold = true }) then BountyBoard:abandon(c) end
                Gui:endContainer()
            end
            Gui:endContainer()
            Gui:endContainer()
        end
    end
    StationFrame.endList()
    StationFrame.more(#contracts, cl, 16)
    StationFrame.endPanel()

    -- Requisitions: Mk II fittings for commendations, into the hangar here
    local pool = BountyBoard.prizePool()
    StationFrame.panel(halfW, bottomH)
    StationFrame.titleBar("REQUISITIONS", StationFrame.plural(BountyBoard.commendations, "commendation"), nil, 17)
    local reqVisible = math.max(1, math.floor((bottomH - 62 - 10) / 44))
    local rf, rl = StationFrame.list("requisitions", #pool, reqVisible, 44)
    for i = rf, rl do
        local f = pool[i]
        local price = BountyBoard.requisitionPrice(f)
        local can = BountyBoard.commendations >= price and hangar ~= nil
        local _, click = StationFrame.row(44, false, 16, 10)
        local reqNameW = halfW - 32 - 100 - 10
        StationFrame.twoLine(reqNameW, truncate(f.displayName, reqNameW, F.BODY, 14),
            f.slot == "weapon" and (f.tool and "tool" or (tostring(f.sizeClass or ""):upper() .. " gun")) or "module")
        Gui:beginStackContainer()
        Gui:setFixedWidth(px(100))
        txt(string.format("%d CMD", price), F.MONO, 13, can and C.VALUE or C.DIM)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
        StationFrame.endRow()
        if click and hangar then
            local ok, why = BountyBoard:requisition(f, hangar)
            notify(ok and string.format("%s requisitioned: in your storage here.", f.displayName)
                or StationFrame.failureText("Cannot requisition it", why), ok)
        end
    end
    StationFrame.endList()
    StationFrame.more(#pool, rl, 16)
    StationFrame.endPanel()
    Gui:endContainer()
    Gui:endContainer()

    -- The one picked
    local o = offers[st.index]
    StationFrame.panel(detailW, H, { pad = 24, padY = 18, spacing = 10 })
    -- Word on the pirates' hideout, for a price (Modules/Sensors/PirateIntel)
    local tipPrice = Config.game.hideouts.tipPrice
    if button(string.format("BUY HIDEOUT TIP  (%s)", StationFrame.credits(tipPrice)), { width = detailW - 48, height = 34,
            size = 13, enabled = g.docked ~= nil and not g.docked.hideout }) then
        local ok, msg = require("Modules.Sensors.PirateIntel"):buyTip(g, g.docked)
        notify(msg, ok, ok and "trade_buy" or nil)
    end
    if not o then
        StationFrame.empty(detailW, "Nothing selected", "Pick a bounty on the left (or move with the arrow keys) to see who and where.")
        StationFrame.endPanel()
        return
    end
    BountyBoard.buildDossier(g, o)
    local t = BountyBoard.tier(o.tier)
    local tc = tierColor(o.tier)
    local shipClass = BountyBoard.shipClass(o.tier)
    local roleStats = t.role and Config.game.npc.roles[t.role] or nil
    local sizeClass = t.sizeClass or (roleStats and roleStats.sizeClass) or "medium"
    local sizeLabel = sizeClass:sub(1, 1):upper() .. sizeClass:sub(2)
    local armor = t.armor ~= nil and t.armor or (roleStats and roleStats.armor or 0)
    txt(string.format("%s  ·  %s", t.name:upper(),
        o.nemesis and ("NEMESIS  ·  " .. shipClass:upper()) or shipClass:upper()), F.HEAD, 16, tc)
    txt("'" .. o.callsign .. "'", F.HEAD, 30, C.TEXT)
    if o.nemesis then
        txt(string.format("Escaped you %s, beaten you %s",
            StationFrame.plural(o.nemesis.escapes or 0, "time"),
            StationFrame.plural(o.nemesis.wins or 0, "time")),
            F.BODY_SEMI, 13, C.ACCENT)
    end
    -- Dossier: clan affiliation, crime summary, and nemesis remark
    local Factions = require("Modules.NPC.Factions")
    local cr, cg, cb = Factions.color(o.clanFaction or Factions.Pirate)
    local clanColor = E.rgb({ cr, cg, cb }, 1)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(px(detailW - 48))
    Gui:setPadding(px(10), px(8))
    Gui:setSpacing(px(4))
    Gui:setBackgroundColor(E.alpha(clanColor, 0.08))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(E.alpha(clanColor, 0.35))
    Gui:beginStackContainer()
    Gui:setFixedWidth(px(detailW - 68))
    txt("CLAN AFFILIATION", F.BODY_SEMI, StationFrame.type.label, C.DIM)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    txt(o.clanName or "Independent", F.BODY_SEMI, 13, clanColor)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
    StationFrame.para(detailW - 68, o.offense or "Wanted for piracy in local space.", 12, C.TEXT)
    if o.nemesis and o.nemesisRemark then
        StationFrame.para(detailW - 68, o.nemesisRemark, 12, C.ACCENT)
    end
    Gui:endContainer()
    rule()
    ---@param label string
    ---@param value string
    ---@param color? Color
    local function pair(label, value, color)
        Gui:beginStackContainer()
        Gui:setFixedWidth(px(detailW - 48))
        txt(label, F.BODY_SEMI, 12, C.DIM)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        txt(value, F.BODY_SEMI, 14, color or C.TEXT)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end
    pair("LURKING", o.area or "—")
    local cfgB = Config.game.bounties
    local limit = (cfgB.time.base --[[@as number]]) + (cfgB.time.perTier --[[@as number]]) * o.tier
    pair("TIME", string.format("%d min to find it; it stays within %s of here", math.floor(limit / 60), StationFrame.plural(cfgB.range, "jump")))
    local shipDesc = armor > 0
        and string.format("%s (%s, Armor %d)", shipClass, sizeLabel, math.floor(armor))
        or string.format("%s (%s)", shipClass, sizeLabel)
    pair("SHIP", shipDesc)
    pair("ESCORTS", BountyBoard.escortSummary(o.tier))
    pair("WHEN BEATEN", (t.flee or 0) > 0 and string.format("runs below %d%% hull", math.floor(t.flee * 100)) or "fights to the end")
    rule()
    txt("REWARD  ·  paid when you cash the voucher", F.BODY_SEMI, 12, C.DIM)
    Gui:beginVerticalContainer()
    Gui:setSpacing(px(6))
    pair("Credits", StationFrame.credits(t.credits), C.VALUE)
    pair("Security standing", string.format("+%.2f", t.standing), C.GAIN)
    pair("Commendations", string.format("+%d", t.commendations), C.VALUE)
    local prize = t.prize or 0
    pair("Prize in its wreck", prize >= 1 and string.format("a Mk II fitting%s", prize > 1 and string.format(", %d%% a second", math.floor((prize - 1) * 100)) or "")
        or string.format("%d%% chance of a Mk II fitting", math.floor(prize * 100)), C.TEXT)
    Gui:endContainer()
    rule()

    local hasWeapons = g.playerBattery ~= nil
    local ship = g.playerShip
    local loadout = ship and ship:isValid() and ship:get(require("Modules.Constructs.Components").Loadout)
    if loadout then
        hasWeapons = false
        for _, def in ipairs(loadout:listAll()) do
            if def.slot == "weapon" and def.weaponId and not def.tool then
                hasWeapons = true
                break
            end
        end
    end
    if not hasWeapons then
        Gui:beginHorizontalContainer()
        Gui:setPadding(px(12), px(10))
        Gui:setBackgroundColor(E.alpha(C.WARN, 0.10))
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.WARN)
        StationFrame.para(detailW - 76, "Your ship has no guns fitted. Fit some before you engage.", 13, C.WARN)
        Gui:endContainer()
    end

    if button("ACCEPT CONTRACT", { kind = "primary", width = detailW - 48, height = 52, size = 17,
            enabled = #contracts < maxC }) then
        local ok, why = BountyBoard:accept(o, g)
        if ok then
            S.Sfx.play("ui_confirm", 0.75)
            S.UIJuice.banner("BOUNTY ACCEPTED",
                string.format("%s '%s'  ·  %s", t.name, o.callsign, StationFrame.credits(o.reward or 0)), "bounty")
        else
            S.Sfx.play("ui_error", 0.7)
        end
        g:notify(ok and string.format("Contract taken: %s '%s' — tracked in gold on the HUD and the maps.",
            t.name, o.callsign) or StationFrame.failureText("Cannot take it", why),
            ok and { 1.0, 0.85, 0.35 } or { 1.0, 0.4, 0.3 })
        if not ok then StationFrame.failed(StationFrame.failureText("Cannot take it", why)) end
    end
    StationFrame.endPanel()
end


return StationTabs.bounties
