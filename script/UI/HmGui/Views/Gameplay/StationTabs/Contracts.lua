local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local E = require("UI.HmGui.Styles.EdgeStyle")
local Items, PlayerWallet, PlayerCargo = S.Items, S.PlayerWallet, S.PlayerCargo
local PlayerFactories = S.PlayerFactories
local BountyBoard, ContractBoard = S.BountyBoard, S.ContractBoard
local StationFrame, state = S.StationFrame, S.state
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local truncate = StationFrame.truncate
local button, rule = StationFrame.button, StationFrame.rule
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify = S.game, S.stationKey, S.notify

local StationTabs = {}
------------------------------------------------------------------------------
-- Contracts: what this station asks for (couriers, procurement, mining,
-- escorts) above, your contracts below with the way to hand them in; the
-- one picked on the right.

-- Each contract kind's icon (a LineIcon)
local KIND_ICONS = { courier = "cargo", procure = "cargo", mining = "miner", escort = "ship",
    suppress = "weapon", raid = "weapon", hit = "weapon", smuggle = "cargo", salvage = "asteroid", survey = "station" }

---@param kind string
---@return Color
local function kindColor(kind)
    local c = ContractBoard.kindColor(kind)
    return E.rgb(c, 1)
end

---@param tier integer
---@return Color
local function tierColor(tier)
    local c = ContractBoard.tierColor(tier)
    return E.rgb(c, 1)
end

---@param tier integer|nil
---@param tierName string|nil
local function drawTierBadge(tier, tierName)
    local idx = tier or 1
    local tc = tierColor(idx)
    Gui:beginStackContainer()
    Gui:setPadding(px(7), px(2))
    Gui:setBackgroundColor(E.alpha(tc, 0.14))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(tc)
    txt(string.format("T%d %s", idx, tierName or ContractBoard.tier(idx).name or "Local"), F.MONO_MED, 11, tc)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

---@param seconds number
---@return string
local function clock(seconds)
    seconds = math.max(0, seconds)
    return string.format("%d:%02d", math.floor(seconds / 60), math.floor(seconds % 60))
end

--- Where a contract is handed in, for the lists.
---@param g Meridian
---@param k Contract
---@return string, Color
local function contractWhere(g, k)
    if k.ready then
        local key, label = ContractBoard.handInAt(k)
        if key == stationKey() then return "Done: hand it in here", C.GAIN end
        return "Done: hand it in at " .. (label or "?"), C.GAIN
    end
    if k.kind == "escort" then
        local r = k.record
        local c = r and r.convoy
        if c and c.ambushed then return "Under attack", C.WARN end
        if c and c.hold then return "Waiting for you to escort it", C.SUB end
        return "Under way to " .. ((k.escortTo and k.escortTo.label) or "?"), C.SUB
    end
    if k.kind == "suppress" then
        local prog = k.progress or 0
        local goal = k.goal or 1
        return string.format("%d/%d hostiles cleared", prog, goal), prog >= goal and C.GAIN or C.WARN
    end
    if ContractBoard.isMark(k.kind) then
        local r = k.record
        return (r and not r.dead and not r.removed) and "The mark is on your HUD" or "The mark is gone", C.SUB
    end
    if k.kind == "survey" then
        local prog = k.progress or 0
        local goal = k.goal or #(k.surveySystems or {})
        ---@type string[]
        local parts = {}
        for _, t in ipairs(k.surveySystems or {}) do
            local req = math.max(1, t.required or k.minScans or 1)
            local cur = t.visited and req or (t.discoveries or 0)
            parts[#parts + 1] = string.format("%s %d/%d", t.name or "?", cur, req)
        end
        local detail = #parts > 0 and ("  ·  " .. table.concat(parts, ", ")) or ""
        return string.format("%d/%d systems%s", prog, goal, detail), prog >= goal and C.GAIN or C.SUB
    end
    local key, label, system = ContractBoard.handInAt(k)
    if key == stationKey() then return "Hand in here", C.GAIN end
    if system ~= g.currentSystemId then
        local j = BountyBoard.jumpsBetween(g.galaxy, g.currentSystemId, system)
        local s = g.galaxy and g.galaxy.systems[system]
        return string.format("At %s in %s, %s", label or "?", s and s.name or "?",
            j and (j .. (j == 1 and " jump" or " jumps")) or "?"), C.SUB
    end
    return "At " .. (label or "?") .. " (on your HUD)", C.SUB
end

---@param _station Entity
---@param W number
---@param H number
function StationTabs.contracts(_station, W, H)
    local st = state.contracts
    local g = game()
    local dock = g.docked
    local posted = dock and ContractBoard:board(g, dock) or {}
    -- What the search keeps, in the columns' order
    local query = StationFrame.query("contracts")
    ---@type Contract[]
    local offers = {}
    for _, o in ipairs(posted) do
        if StationFrame.matches(query, o.title, ContractBoard.KIND_NAMES[o.kind], o.tierName) then offers[#offers + 1] = o end
    end
    local sort = StationFrame.sorter("contracts", "reward")
    ---@param o Contract
    ---@return string
    local function title(o) return (o.title or ""):lower() end
    StationFrame.sortRows(offers, sort, {
        ---@param o Contract
        ---@return string
        kind = function(o) return (ContractBoard.KIND_NAMES[o.kind] or ""):lower() end,
        request = title,
        ---@param o Contract
        ---@return number
        time = function(o) return o.duration or 0 end,
        ---@param o Contract
        ---@return number
        reward = function(o) return o.reward or 0 end,
    }, title)
    local contracts = ContractBoard.contracts
    local maxC = Config.game.contracts.maxActive --[[@as integer]]
    local detailW = 460
    local leftW = W - detailW - 24
    st.index = math.max(1, math.min(st.index or 1, math.max(1, #offers)))

    local bottomH = math.max(250, math.floor(H * 0.42))
    local tableH = H - bottomH - 16

    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(leftW), px(H))
    Gui:setSpacing(px(16))

    -- What the station asks for
    StationFrame.panel(leftW, tableH)
    StationFrame.titleBar("STATION CONTRACTS", string.format("%d posted", #posted), function()
        StationFrame.search("contracts", 180, "Search contracts")
        txt(string.format("DONE %d", ContractBoard.completed), F.MONO, 13, C.SUB)
        if dock and button("REFRESH", { kind = "outline", height = 30, size = StationFrame.type.caption, pad = 10 }) then
            local n = ContractBoard:redraw(g, dock)
            notify(n > 0 and string.format("%d new contract%s posted.", n, n == 1 and "" or "s")
                or "No new contracts.")
            st.index = 1
        end
    end)
    local titleW = leftW - 40 - 150 - 110 - 140 - 48
    StationFrame.columns({ { 150, "KIND", nil, "kind" }, { titleW, "REQUEST", nil, "request" },
        { 110, "TIME", RIGHT, "time" }, { 140, "REWARD", RIGHT, "reward" } }, nil, sort)
    local visible = math.max(1, math.floor((tableH - 62 - 36 - 20) / StationFrame.CARD))
    local first, last = StationFrame.list("contracts", #offers, visible, StationFrame.CARD)
    if #offers == 0 and query ~= "" then
        StationFrame.empty(leftW, string.format("No contracts match '%s'", query),
            "Try part of a kind or a request, or clear the search.", "info")
    elseif #offers == 0 then
        StationFrame.empty(leftW, "Nothing asked for just now",
            "New work is posted as the station runs short of things. Larger stations post more; try one nearby.",
            "station")
    end
    for i = first, last do
        local o = offers[i]
        local kc = kindColor(o.kind)
        local _, click = StationFrame.row(StationFrame.CARD, st.index == i)
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(px(150))
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(8))
        StationFrame.iconBadge(KIND_ICONS[o.kind] or "station", 30, kc)
        txt(ContractBoard.KIND_NAMES[o.kind], F.HEAD, 15, C.TEXT)
        Gui:endContainer()
        local sub = string.format("T%d %s  ·  ", o.tier or 1, o.tierName or "Local") .. (
            ContractBoard.carries(o.kind) and string.format("deposit %s", StationFrame.credits(o.collateral))
            or (ContractBoard.isMark(o.kind) and (o.kind == "hit" and "a security captain: a serious crime" or "a trader: a crime"))
            or (o.kind == "escort" and string.format("%d ambush%s expected", o.ambushes, o.ambushes == 1 and "" or "es"))
            or (o.kind == "suppress" and string.format("%s across %s", StationFrame.plural(o.goal or 0, "hostile"), StationFrame.plural(o.ambushes or 1, "wave")))
            or (o.kind == "survey" and string.format("%s · %s each", StationFrame.plural(o.goal or #(o.surveySystems or {}), "system"), StationFrame.plural(math.max(1, o.minScans or 1), "scan")))
            or (o.rare and "rare here: premium pay" or "for this station")
        )
        StationFrame.twoLine(titleW, truncate(o.title, titleW, F.HEAD_SEMI, 14), sub, C.TEXT, F.HEAD_SEMI)
        cell(110, clock(o.duration), F.MONO, 14, C.SUB, RIGHT)
        cell(140, StationFrame.credits(o.reward), F.MONO, 15, C.VALUE, RIGHT)
        StationFrame.endRow()
        if click then st.index = i end
    end
    StationFrame.endList()
    StationFrame.more(#offers, last)
    StationFrame.endPanel()

    -- Your contracts
    StationFrame.panel(leftW, bottomH)
    StationFrame.titleBar("MY CONTRACTS", string.format("%d of %d", #contracts, maxC), nil, 17)
    local rowH = StationFrame.CARD
    local myVisible = math.max(1, math.floor((bottomH - 62 - 10) / (rowH + 8)))
    local mf, ml = StationFrame.list("mycontracts", #contracts, myVisible, rowH + 8)
    if #contracts == 0 then
        StationFrame.empty(leftW, "No contracts taken", "Pick one above and sign it: it shows here until done.",
            "info")
    end
    local myTitleW = leftW - 32 - 24 - 150 - 140 - 24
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
            Gui:setFixedWidth(px(myTitleW))
            txt(truncate(string.format("[T%d] %s", k.tier or 1, k.title or "?"), myTitleW, F.HEAD_SEMI, 14), F.HEAD_SEMI, 14, kc)
            local where, wc = contractWhere(g, k)
            if why and why:find("on hand") then where = where .. "  ·  " .. why end
            if k.expiresAt then where = where .. "  ·  " .. clock(k.expiresAt - (g.simTime or 0)) .. " left" end
            txt(where, F.BODY, 12, wc)
            Gui:endContainer()
            cell(150, StationFrame.credits(k.reward), F.MONO, 14, C.VALUE, RIGHT)
            Gui:beginStackContainer()
            Gui:setFixedWidth(px(140))
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            if k.kind ~= "escort" or k.ready then
                if button(can and "HAND IN" or "ABANDON", { height = 30, size = 12, pad = 8,
                        kind = can and "primary" or "danger", hold = not can, popupHold = not can }) then
                    if can then
                        local ok, err = ContractBoard:deliver(g, dock, k)
                        if ok then
                            S.FeedbackCue.emit("contract_complete")
                            S.UIJuice.gain("contract", { amount = k.reward or 0, unit = "cr",
                                label = ContractBoard.KIND_NAMES[k.kind] or "Contract", note = "CONTRACT PAID" })
                            require("Modules.NPC.Comms").emitContractEvent(g, k, "complete")
                        else
                            S.Sfx.play("ui_error", 0.7)
                        end
                        g:notify(ok and string.format("Contract paid: +%s%s.", PlayerWallet.format(k.reward),
                            (k.collateral or 0) > 0 and string.format(" (deposit of %s back)", PlayerWallet.format(k.collateral)) or "")
                            or StationFrame.failureText("Cannot hand it in", err), ok and { 0.45, 0.95, 0.6 } or { 1.0, 0.4, 0.3 })
                        if not ok then StationFrame.failed(StationFrame.failureText("Cannot hand it in", err)) end
                    else
                        k.expiresAt = g.simTime or 0 -- lapses (a courier's deposit with it) on the next step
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
        StationFrame.empty(detailW, "Nothing selected", "Pick a contract on the left (or move with the arrow keys) to read its terms.")
        StationFrame.endPanel()
        return
    end
    local kc = kindColor(o.kind)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(10))
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    txt(ContractBoard.KIND_NAMES[o.kind] .. " contract", F.HEAD, 16, kc)
    drawTierBadge(o.tier, o.tierName)
    Gui:endContainer()
    StationFrame.para(detailW - 48, o.title, 20, C.TEXT)
    if o.briefing and o.briefing ~= "" then
        Gui:beginHorizontalContainer()
        Gui:setPadding(px(12), px(10))
        Gui:setBackgroundColor(C.TILE)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.RULE)
        StationFrame.para(detailW - 76, o.briefing, 13, C.SUB)
        Gui:endContainer()
    end
    rule()
    ---@param label string
    ---@param value string
    ---@param color Color|nil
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
    pair("FROM", o.issuerLabel or "—")
    pair("TIME", clock(o.duration))
    if ContractBoard.isMark(o.kind) then
        local tierCfg = ContractBoard.tier(o.tier)
        pair("MARK", o.markName or "?")
        pair("ESCORTS", tostring(o.escorts or 0), C.VALUE)
        if (tierCfg.markHullMult or 1.0) > 1.0 then
            pair("TARGET THREAT", string.format("×%.2f hull/shield", tierCfg.markHullMult), C.WARN)
        end
    elseif ContractBoard.carries(o.kind) then
        local unitVol = item and (item.volume ~= nil and item.volume or item.mass) or 5
        local volume = o.units * unitVol
        pair("TO", string.format("%s%s", o.destLabel or "?", o.jumps > 0 and string.format(", %d jump%s", o.jumps,
            o.jumps == 1 and "" or "s") or ", this system"))
        pair("CARGO", o.kind == "smuggle" and string.format("%d %s, %s", o.units, item and item.displayName or "?", StationFrame.volume(volume))
            or string.format("%s, %s", StationFrame.plural(o.units, "package"), StationFrame.volume(volume)))
        pair("DEPOSIT", StationFrame.credits(o.collateral), C.VALUE)
        local free = PlayerCargo:get():getFreeMass()
        pair("ROOM IN YOUR HOLD", StationFrame.volume(math.floor(free)), free >= volume and C.GAIN or C.WARN)
        if o.kind == "courier" and (o.interceptorChance or 0) > 0 then
            pair("HAZARD", string.format("%d%% pirate intercept risk", math.floor(o.interceptorChance * 100 + 0.5)), C.WARN)
        elseif o.kind == "smuggle" and (o.scanCadenceMult or 1.0) > 1.0 then
            pair("CUSTOMS RISK", string.format("×%.2f security scan speed", o.scanCadenceMult), C.WARN)
        end
    elseif o.kind == "procure" or o.kind == "mining" then
        local have = PlayerCargo:get():count(o.itemId)
        local hangar = dock and dock.key and PlayerFactories:hangar(dock.key)
        have = have + (hangar and hangar:count(o.itemId) or 0)
        pair("WANTED", string.format("%d %s", o.units, item and item.displayName or "?"))
        pair("YOU HAVE HERE", tostring(have), have >= o.units and C.GAIN or C.SUB)
        if item and item.startEquilibriumPrice then
            pair("MARKET VALUE", StationFrame.credits(o.units * item.startEquilibriumPrice))
        end
    elseif o.kind == "escort" then
        pair("TO", o.escortTo and o.escortTo.label or "?")
        pair("TRADER", "'" .. o.convoy .. "'")
        pair("AMBUSHES", string.format("%d expected", o.ambushes), C.WARN)
    elseif o.kind == "suppress" then
        pair("TARGETS", string.format("%s (%s)", StationFrame.plural(o.goal or 0, "hostile"), StationFrame.plural(o.ambushes or 1, "wave")), C.WARN)
    elseif o.kind == "salvage" then
        pair("SITE", string.format("%s (Tier %d)", o.siteName or "?", o.siteTier or 1), C.VALUE)
        pair("CYCLES", string.format("%d required", o.goal or 2), C.TEXT)
        if (o.defenders or 0) > 0 then
            pair("HAZARD", string.format("%d site defender%s", o.defenders, o.defenders == 1 and "" or "s"), C.WARN)
        end
    elseif o.kind == "survey" and type(o.surveySystems) == "table" then
        ---@type string[]
        local names = {}
        for _, t in ipairs(o.surveySystems) do names[#names + 1] = t.name end
        local minScans = math.max(1, o.minScans or 1)
        pair("TARGETS", StationFrame.plural(#o.surveySystems, "system"), C.VALUE)
        pair("ROUTE", truncate(table.concat(names, ", "), detailW - 118, F.BODY_SEMI, 14), C.SUB)
        pair("SCANS REQUIRED", string.format("%d discover%s per system", minScans, minScans == 1 and "y" or "ies"), C.WARN)
    end
    rule()
    pair("REWARD", StationFrame.credits(o.reward), C.VALUE)
    pair("STANDING", string.format("+%.2f with the station's owners", o.standing or Config.game.contracts.standing), C.GAIN)
    if (o.meritBonus or 0) > 0 then
        pair("MERIT BONUS", string.format("+%d faction merit", o.meritBonus), C.ACCENT)
    end
    local xpTrack, xpAmount = ContractBoard.xpReward(o)
    if xpTrack and xpAmount > 0 then
        local trackLabel = xpTrack:sub(1, 1):upper() .. xpTrack:sub(2)
        pair("CAREER XP", string.format("+%d %s XP", xpAmount, trackLabel), C.ACCENT)
    end
    rule()
    local blockReason = nil
    if #contracts >= maxC then
        blockReason = string.format("Contract limit reached (%d / %d active).", #contracts, maxC)
    elseif ContractBoard.carries(o.kind) then
        local unitVol = item and (item.volume ~= nil and item.volume or item.mass) or 5
        local volume = o.units * unitVol
        local free = PlayerCargo:get():getFreeMass()
        if not PlayerWallet:has(o.collateral or 0) then
            blockReason = string.format("Need %s for the deposit.", StationFrame.credits(o.collateral or 0))
        elseif free < volume then
            blockReason = string.format("Not enough hold space (%s needed, %s free).",
                StationFrame.volume(volume), StationFrame.volume(math.floor(free)))
        end
    end
    if blockReason then
        Gui:beginHorizontalContainer()
        Gui:setPadding(px(12), px(10))
        Gui:setBackgroundColor(E.alpha(C.WARN, 0.12))
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.WARN)
        StationFrame.para(detailW - 76, blockReason, 13, C.WARN)
        Gui:endContainer()
    end
    if button("ACCEPT CONTRACT", { kind = "primary", width = detailW - 48, height = 52, size = 17,
            enabled = blockReason == nil }) then
        ---@type boolean, string|nil
        local ok, why = false, "dock first"
        if dock then ok, why = ContractBoard:accept(g, dock, o) end
        if ok then
            S.Sfx.play("ui_confirm", 0.75)
            S.UIJuice.banner("CONTRACT SIGNED",
                string.format("%s  ·  %s", o.title or "Contract", StationFrame.credits(o.reward or 0)), "contract")
            require("Modules.NPC.Comms").emitContractEvent(g, o, "accept")
        else
            S.Sfx.play("ui_error", 0.7)
        end
        g:notify(ok and ("Contract taken: " .. o.title) or StationFrame.failureText("Cannot take it", why),
            ok and { 0.45, 0.95, 0.6 } or { 1.0, 0.4, 0.3 })
        if not ok then StationFrame.failed(StationFrame.failureText("Cannot take it", why)) end
    end
    StationFrame.endPanel()
end


return StationTabs.contracts
