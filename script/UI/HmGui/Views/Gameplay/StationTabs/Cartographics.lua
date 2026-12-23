local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local E = require("UI.HmGui.Styles.EdgeStyle")
local PlayerWallet = S.PlayerWallet
local ContractBoard = S.ContractBoard
local StationFrame, state = S.StationFrame, S.state
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local truncate = StationFrame.truncate
local button, rule = StationFrame.button, StationFrame.rule
local RIGHT = AlignHorizontal.Right
local game, notify = S.game, S.notify

local SystemSurveyLog = require("Modules.Exploration.Managers.SystemSurveyLog")
local Factions = require("Modules.NPC.Factions")
local Polities = require("Modules.NPC.Polities")
local Comms = require("Modules.NPC.Comms")

local StationTabs = {}
------------------------------------------------------------------------------
-- Cartographics: browse system survey logs, sell faction-valued intel
-- selectively or in bulk, and sign multi-system survey expeditions.

---@alias CartographicsLedgerRow { systemId: integer, name: string, appraisal: SystemSurveyAppraisal, ownerId: string|nil, hostility: integer }

---@param a CartographicsLedgerRow
---@param b CartographicsLedgerRow
---@return boolean
local function cmpLedgerRow(a, b)
    if a.appraisal.alreadySold ~= b.appraisal.alreadySold then
        return not a.appraisal.alreadySold
    end
    if a.appraisal.credits ~= b.appraisal.credits then
        return a.appraisal.credits > b.appraisal.credits
    end
    return a.name < b.name
end

local ledgerCache = {
    valid = false,
    revision = 0,
    ---@type Galaxy|nil
    galaxy = nil,
    ---@type integer|nil
    currentSystemId = nil,
    ---@type string|nil
    buyerFaction = nil,
    surveyVersion = -1,
    ---@type table<string, Polity|false>|nil
    polityCacheRef = nil,
    ---@type CartographicsLedgerRow[]
    allRows = {},
    unsubmittedCount = 0,
    unsubmittedTotal = 0,
}

local viewCache = {
    valid = false,
    ledgerRevision = -1,
    ---@type string|nil
    filter = nil,
    ---@type string|nil
    query = nil,
    ---@type CartographicsLedgerRow[]
    rows = {},
}

local dossierCache = {
    valid = false,
    ---@type integer|nil
    systemId = nil,
    surveyVersion = -1,
    ---@type { item: ItemDefinition, kind: string, count: integer }[]
    resources = {},
    ---@type SystemStationEntry[]
    stations = {},
    ---@type SystemAnomalyEntry[]
    anomalies = {},
    ---@type SystemSalvageSiteEntry[]
    salvageSites = {},
    ---@type string|nil
    resourceSummary = nil,
}

---@param rows CartographicsLedgerRow[]
---@return boolean
local function polityStateMatches(rows)
    if not Polities then return true end
    if ledgerCache.polityCacheRef ~= Polities.cache then return false end
    for i = 1, #rows do
        local row = rows[i]
        local owner = Polities.ownerOf and Polities:ownerOf(row.systemId) or nil
        local ownerId = owner and owner.id or nil
        if ownerId ~= row.ownerId then return false end
        local hostility = Polities.hostilityOf and Polities:hostilityOf(row.systemId) or 0
        if hostility ~= row.hostility then return false end
    end
    return true
end

local FILTERS = {
    { id = "unsubmitted", label = "Unsubmitted" },
    { id = "all",         label = "All surveyed" },
    { id = "submitted",   label = "Submitted" },
}

---@param tier integer
---@return Color
local function tierColor(tier)
    local c = ContractBoard.tierColor(tier)
    return E.rgb(c, 1)
end

---@param seconds number|nil
---@return string
local function clock(seconds)
    seconds = math.max(0, seconds or 0)
    return string.format("%d:%02d", math.floor(seconds / 60), math.floor(seconds % 60))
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

---@param _station Entity
---@param W number
---@param H number
function StationTabs.cartographics(_station, W, H)
    local st = state.cartographics
    local g = game()
    local dock = g.docked
    local buyerFaction = dock and dock.faction or nil
    local buyerName = buyerFaction and Factions.name(buyerFaction) or "Local Authority"

    -- Collect visited systems from SystemSurveyLog with appraisals for this station's faction
    -- (cached across steady-state frames until galaxy, system, buyer, survey log, or polity state changes)
    local surveyVersion = SystemSurveyLog.version or 0
    if not ledgerCache.valid
        or ledgerCache.galaxy ~= g.galaxy
        or ledgerCache.currentSystemId ~= g.currentSystemId
        or ledgerCache.buyerFaction ~= buyerFaction
        or ledgerCache.surveyVersion ~= surveyVersion
        or not polityStateMatches(ledgerCache.allRows)
    then
        ---@type CartographicsLedgerRow[]
        local allRows = {}
        local unsubmittedCount, unsubmittedTotal = 0, 0
        for sysId, rec in pairs(SystemSurveyLog.systems or {}) do
            if rec.visited then
                local info = SystemSurveyLog:appraisal(g, sysId, buyerFaction)
                if info then
                    local sys = g.galaxy and g.galaxy.systems and g.galaxy.systems[sysId]
                    local name = sys and sys.name or ("System " .. tostring(sysId))
                    local owner = (Polities and Polities.ownerOf) and Polities:ownerOf(sysId) or nil
                    local ownerId = owner and owner.id or nil
                    local hostility = (Polities and Polities.hostilityOf) and Polities:hostilityOf(sysId) or 0
                    if not info.alreadySold then
                        unsubmittedCount = unsubmittedCount + 1
                        unsubmittedTotal = unsubmittedTotal + info.credits
                    end
                    allRows[#allRows + 1] = {
                        systemId = sysId,
                        name = name,
                        appraisal = info,
                        ownerId = ownerId,
                        hostility = hostility,
                    }
                end
            end
        end
        ledgerCache.valid = true
        ledgerCache.revision = ledgerCache.revision + 1
        ledgerCache.galaxy = g.galaxy
        ledgerCache.currentSystemId = g.currentSystemId
        ledgerCache.buyerFaction = buyerFaction
        ledgerCache.surveyVersion = surveyVersion
        ledgerCache.polityCacheRef = Polities and Polities.cache or nil
        ledgerCache.allRows = allRows
        ledgerCache.unsubmittedCount = unsubmittedCount
        ledgerCache.unsubmittedTotal = unsubmittedTotal
    end

    local allRows = ledgerCache.allRows
    local unsubmittedCount = ledgerCache.unsubmittedCount
    local unsubmittedTotal = ledgerCache.unsubmittedTotal

    local query = StationFrame.query("cartographics")
    if not viewCache.valid
        or viewCache.ledgerRevision ~= ledgerCache.revision
        or viewCache.filter ~= st.filter
        or viewCache.query ~= query
    then
        ---@type CartographicsLedgerRow[]
        local rows = {}
        for i = 1, #allRows do
            local row = allRows[i]
            local keep = st.filter == "all"
                or (st.filter == "unsubmitted" and not row.appraisal.alreadySold)
                or (st.filter == "submitted" and row.appraisal.alreadySold)
            if keep and StationFrame.matches(query, row.name, row.appraisal.rivalryReason) then
                rows[#rows + 1] = row
            end
        end
        table.sort(rows, cmpLedgerRow)
        viewCache.valid = true
        viewCache.ledgerRevision = ledgerCache.revision
        viewCache.filter = st.filter
        viewCache.query = query
        viewCache.rows = rows
    end
    local rows = viewCache.rows

    local surveyOffers = dock and ContractBoard:surveyBoard(g, dock) or {}
    ---@type Contract[]
    local activeSurveys = {}
    for _, k in ipairs(ContractBoard.contracts) do
        if k.kind == "survey" then activeSurveys[#activeSurveys + 1] = k end
    end

    local detailW = 460
    local leftW = W - detailW - 24
    local bottomH = math.max(250, math.floor(H * 0.42))
    local tableH = H - bottomH - 16

    st.index = math.max(1, math.min(st.index or 1, math.max(1, #rows)))
    st.offerIndex = math.max(1, math.min(st.offerIndex or 1, math.max(1, #surveyOffers)))
    if st.focus == "expedition" and #surveyOffers == 0 and #rows > 0 then
        st.focus = "ledger"
    elseif (not st.focus or st.focus == "ledger") and #rows == 0 and #surveyOffers > 0 then
        st.focus = "expedition"
    end

    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(leftW), px(H))
    Gui:setSpacing(px(16))

    -- Top-left: System Survey Ledger
    StationFrame.panel(leftW, tableH)
    StationFrame.titleBar("CARTOGRAPHICS LEDGER", string.format("%s  ·  %d unsubmitted", buyerName, unsubmittedCount), function()
        StationFrame.search("cartographics", 170, "Search systems")
        if button(unsubmittedCount > 0
                and string.format("SELL ALL (%s)", StationFrame.credits(unsubmittedTotal))
                or "NOTHING TO SELL", {
            kind = unsubmittedCount > 0 and "primary" or nil,
            height = 30, size = StationFrame.type.caption, pad = 10,
            enabled = unsubmittedCount > 0 and buyerFaction ~= nil,
        }) then
            local count, credits = SystemSurveyLog:sellAllTo(g, buyerFaction)
            if count > 0 then
                S.Sfx.play("trade_sell", 0.75)
                S.UIJuice.gain("cartographics", {
                    amount = credits, unit = "cr",
                    label = string.format("%d system%s", count, count == 1 and "" or "s"),
                    note = "SURVEY DATA SOLD",
                })
                notify(string.format("Sold %d survey log%s to %s for %s.",
                    count, count == 1 and "" or "s", buyerName, PlayerWallet.format(credits)))
            end
        end
    end)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(16), px(6))
    local pickedFilter = StationFrame.filters(FILTERS, st.filter or "unsubmitted")
    if pickedFilter then
        st.filter = pickedFilter
        st.index = 1
        st.focus = "ledger"
    end
    Gui:endContainer()

    local intelW = 260
    local bonusW = 190
    local payW = 140
    local sysW = leftW - 40 - intelW - bonusW - payW - 48
    StationFrame.columns({
        { sysW, "SYSTEM" },
        { intelW, "SURVEY INTEL" },
        { bonusW, "FACTION BONUS" },
        { payW, "PAYOUT", RIGHT },
    })
    local visible = math.max(1, math.floor((tableH - 62 - 36 - 40 - 20) / StationFrame.CARD))
    local first, last = StationFrame.list("cartographics_ledger", #rows, visible, StationFrame.CARD)
    if #rows == 0 then
        StationFrame.empty(leftW, "No survey records in this view",
            "Jump to frontier systems, prospect resources, and scan anomalies to build sellable cartographic logs.",
            "info")
    end
    for i = first, last do
        local row = rows[i]
        local info = row.appraisal
        local selected = (st.focus ~= "expedition") and (st.index == i)
        local _, click = StationFrame.row(StationFrame.CARD, selected)
        local distSub = info.jumps == 0 and "Current system"
            or string.format("%d jump%s away", info.jumps, info.jumps == 1 and "" or "s")
        if info.isUpdate then
            distSub = distSub .. " · new intel"
        end
        StationFrame.twoLine(sysW, truncate(row.name, sysW, F.HEAD_SEMI, 14), distSub,
            info.alreadySold and C.DIM or C.TEXT, F.HEAD_SEMI)
        local intelStr = string.format("%d res · %d stn · %d anom · %d salv",
            info.resourceCount, info.stationCount, info.anomalyCount, info.salvageSiteCount or 0)
        cell(intelW, intelStr, F.BODY, 13, C.SUB)
        local mult = info.distanceMult * info.rivalryMult
        StationFrame.twoLine(bonusW, string.format("x%.2f", mult), truncate(info.rivalryReason, bonusW, F.BODY, 12),
            mult > 1.3 and C.ACCENT or C.SUB, F.MONO)
        cell(payW, info.alreadySold and "SOLD" or StationFrame.credits(info.credits),
            F.MONO, 14, info.alreadySold and C.DIM or C.VALUE, RIGHT)
        StationFrame.endRow()
        if click then
            st.index = i
            st.focus = "ledger"
        end
    end
    StationFrame.endList()
    StationFrame.more(#rows, last)
    StationFrame.endPanel()

    -- Bottom-left: Multi-system Survey Expeditions (offers + active)
    StationFrame.panel(leftW, bottomH)
    StationFrame.titleBar("SURVEY EXPEDITIONS",
        string.format("%d offered  ·  %d active", #surveyOffers, #activeSurveys), nil, 17)
    ---@type { active: boolean, contract?: Contract, offer?: Contract, offerIdx?: integer }[]
    local combined = {}
    for _, k in ipairs(activeSurveys) do combined[#combined + 1] = { active = true, contract = k } end
    for idx, o in ipairs(surveyOffers) do combined[#combined + 1] = { active = false, offer = o, offerIdx = idx } end
    local rowH = StationFrame.CARD
    local expVisible = math.max(1, math.floor((bottomH - 62 - 12) / (rowH + 6)))
    local ef, el = StationFrame.list("cartographics_expeditions", #combined, expVisible, rowH + 6)
    if #combined == 0 then
        StationFrame.empty(leftW, "No survey expeditions available",
            "Reachable frontier systems are required to charter multi-system survey expeditions.", "info")
    end
    local expTitleW = leftW - 32 - 24 - 140 - 150 - 24
    for i = ef, el do
        local entry = combined[i]
        local k = entry.active and entry.contract or nil
        if k then
            local can = ContractBoard:canDeliver(g, dock, k)
            Gui:beginHorizontalContainer()
            Gui:setFixedSize(px(leftW - 32), px(rowH))
            Gui:setBackgroundColor(C.TILE)
            Gui:setBorderWidth(1)
            Gui:setBorderColor(can and C.GAIN or C.RULE)
            Gui:setPadding(px(12), 0)
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setSpacing(px(12))
            Gui:beginVerticalContainer()
            Gui:setFixedWidth(px(expTitleW))
            txt(truncate(string.format("[T%d ACTIVE] %s", k.tier or 1, k.title or "Survey"), expTitleW, F.HEAD_SEMI, 14), F.HEAD_SEMI, 14, C.ACCENT)
            local prog = k.progress or 0
            local goal = k.goal or #(k.surveySystems or {})
            ---@type string
            local sub
            if k.ready then
                sub = "Complete — hand in at " .. (k.issuerLabel or "station")
            else
                ---@type string[]
                local parts = {}
                for _, t in ipairs(k.surveySystems or {}) do
                    local req = math.max(1, t.required or k.minScans or 1)
                    local cur = t.visited and req or (t.discoveries or 0)
                    parts[#parts + 1] = string.format("%s %d/%d", t.name or "?", cur, req)
                end
                local detail = #parts > 0 and ("  ·  " .. table.concat(parts, ", ")) or ""
                sub = string.format("%d/%d systems%s", prog, goal, detail)
            end
            if k.expiresAt then sub = sub .. "  ·  " .. clock(k.expiresAt - (g.simTime or 0)) .. " left" end
            txt(truncate(sub, expTitleW, F.BODY, 12), F.BODY, 12, k.ready and C.GAIN or C.SUB)
            Gui:endContainer()
            cell(140, StationFrame.credits(k.reward), F.MONO, 14, C.VALUE, RIGHT)
            Gui:beginStackContainer()
            Gui:setFixedWidth(px(150))
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            if button(can and "HAND IN" or "ABANDON", { height = 30, size = 12, pad = 8,
                    kind = can and "primary" or "danger", hold = not can }) then
                if can then
                    local ok, err = ContractBoard:deliver(g, dock, k)
                    if ok then
                        S.Sfx.play("trade_sell", 0.75)
                        S.UIJuice.gain("contract", { amount = k.reward or 0, unit = "cr",
                            label = "Survey Expedition", note = "EXPEDITION PAID" })
                        Comms.emitContractEvent(g, k, "complete")
                        notify(string.format("Survey expedition complete: +%s.", PlayerWallet.format(k.reward or 0)))
                    else
                        notify(StationFrame.failureText("Cannot hand in", err), false)
                    end
                else
                    k.expiresAt = g.simTime or 0
                    notify("Survey expedition abandoned.", false)
                end
            end
            Gui:endContainer()
            Gui:endContainer()
        else
            local o = entry.offer
            if o then
            local isSel = (st.focus == "expedition") and (st.offerIndex == entry.offerIdx)
            local _, click = StationFrame.row(rowH, isSel)
            StationFrame.twoLine(expTitleW, truncate(o.title, expTitleW, F.HEAD_SEMI, 14),
                string.format("T%d %s  ·  %s", o.tier or 1, o.tierName or "Local", clock(o.duration)),
                C.TEXT, F.HEAD_SEMI)
            cell(140, StationFrame.credits(o.reward), F.MONO, 14, C.VALUE, RIGHT)
            cell(150, string.format("+%.2f rep", o.standing or 0.03), F.MONO, 13, C.GAIN, RIGHT)
            StationFrame.endRow()
            if click then
                st.offerIndex = entry.offerIdx
                st.focus = "expedition"
            end
            end
        end
    end
    StationFrame.endList()
    StationFrame.more(#combined, el, 16)
    StationFrame.endPanel()
    Gui:endContainer()

    -- Right detail panel
    StationFrame.panel(detailW, H, { pad = 24, padY = 22, spacing = 12 })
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

    if st.focus == "expedition" and surveyOffers[st.offerIndex] then
        local o = surveyOffers[st.offerIndex]
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(10))
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        txt("Survey Expedition", F.HEAD, 16, C.ACCENT)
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
        pair("ISSUER", o.issuerLabel or "—")
        pair("DURATION", clock(o.duration))
        local minScans = math.max(1, o.minScans or 1)
        pair("TARGETS", StationFrame.plural(o.goal or #(o.surveySystems or {}), "system"), C.VALUE)
        pair("DISCOVERIES", string.format("%d per system", minScans), C.WARN)
        for _, target in ipairs(o.surveySystems or {}) do
            local req = math.max(1, target.required or minScans)
            pair("  · SYSTEM", string.format("%s (%d scan%s)", target.name, req, req == 1 and "" or "s"), C.SUB)
        end
        rule()
        pair("REWARD", StationFrame.credits(o.reward), C.VALUE)
        pair("STANDING", string.format("+%.2f with %s", o.standing or 0.03, buyerName), C.GAIN)
        if (o.meritBonus or 0) > 0 then
            pair("MERIT BONUS", string.format("+%d faction merit", o.meritBonus), C.ACCENT)
        end
        rule()
        local maxC = Config.game.contracts.maxActive --[[@as integer]]
        local atCap = #ContractBoard.contracts >= maxC
        if atCap then
            StationFrame.para(detailW - 48, string.format("Contract limit reached (%d / %d active).",
                #ContractBoard.contracts, maxC), 13, C.WARN)
        end
        if button("ACCEPT EXPEDITION", { kind = "primary", width = detailW - 48, height = 50, size = 16,
                enabled = not atCap and dock ~= nil }) and dock then
            local ok, why = ContractBoard:acceptSurvey(g, dock, o)
            if ok then
                S.Sfx.play("ui_confirm", 0.75)
                S.UIJuice.banner("EXPEDITION CHARTERED",
                    string.format("%s  ·  %s", o.title or "Survey", StationFrame.credits(o.reward or 0)), "contract")
                Comms.emitContractEvent(g, o, "accept")
                notify("Survey expedition accepted: " .. (o.title or "Survey"))
            else
                notify(StationFrame.failureText("Cannot accept expedition", why), false)
            end
        end
    elseif rows[st.index] then
        local row = rows[st.index]
        local info = row.appraisal
        txt("SYSTEM SURVEY DOSSIER", F.HEAD, 15, C.ACCENT)
        txt(row.name, F.HEAD, 22, C.TEXT)
        rule()
        pair("BUYER", buyerName)
        pair("DISTANCE", info.jumps == 0 and "Local system" or string.format("%s (×%.2f)", StationFrame.plural(info.jumps, "jump"), info.distanceMult))
        pair("INTEL VALUE", string.format("%s (×%.2f)", info.rivalryReason, info.rivalryMult),
            info.rivalryMult > 1.0 and C.ACCENT or C.SUB)
        if info.isUpdate then
            pair("TOTAL TELEMETRY", StationFrame.credits(info.totalBaseCredits))
            pair("PREVIOUSLY PAID", StationFrame.credits(info.paidBaseCredits), C.DIM)
            pair("UNPAID DELTA", StationFrame.credits(info.baseCredits), C.VALUE)
        else
            pair("BASE TELEMETRY", StationFrame.credits(info.alreadySold and info.totalBaseCredits or info.baseCredits))
        end
        rule()
        if not dossierCache.valid
            or dossierCache.systemId ~= row.systemId
            or dossierCache.surveyVersion ~= surveyVersion
        then
            local resources = SystemSurveyLog:resourcesIn(row.systemId)
            local stations = SystemSurveyLog:stationsIn(row.systemId)
            local anomalies = SystemSurveyLog:anomaliesIn(row.systemId)
            local salvageSites = SystemSurveyLog:salvageSitesIn(row.systemId)
            ---@type string|nil
            local resourceSummary = nil
            if #resources > 0 then
                ---@type string[]
                local rNames = {}
                for i = 1, math.min(4, #resources) do rNames[#rNames + 1] = resources[i].item.displayName end
                resourceSummary = table.concat(rNames, ", ") .. (#resources > 4 and ", ..." or "")
            end
            dossierCache.valid = true
            dossierCache.systemId = row.systemId
            dossierCache.surveyVersion = surveyVersion
            dossierCache.resources = resources
            dossierCache.stations = stations
            dossierCache.anomalies = anomalies
            dossierCache.salvageSites = salvageSites
            dossierCache.resourceSummary = resourceSummary
        end
        local resources = dossierCache.resources
        local stations = dossierCache.stations
        local anomalies = dossierCache.anomalies
        local salvageSites = dossierCache.salvageSites
        pair("RESOURCES LOGGED", tostring(#resources), C.VALUE)
        if dossierCache.resourceSummary then
            StationFrame.para(detailW - 48, dossierCache.resourceSummary, 12, C.SUB)
        end
        pair("STATIONS OBSERVED", tostring(#stations), C.VALUE)
        pair("ANOMALIES SCANNED", tostring(#anomalies), #anomalies > 0 and C.ACCENT or C.SUB)
        pair("SALVAGE SITES", tostring(#salvageSites), #salvageSites > 0 and C.ACCENT or C.SUB)
        rule()
        pair("PAYOUT", info.alreadySold and "ALREADY SUBMITTED" or StationFrame.credits(info.credits),
            info.alreadySold and C.DIM or C.VALUE)
        if not info.alreadySold then
            if info.standing > 0 or info.merit > 0 then
                pair("STANDING", string.format("+%.2f  ·  +%d merit", info.standing, info.merit), C.GAIN)
            else
                pair("STANDING", "Maxed for this system", C.DIM)
            end
        end
        rule()
        local sellLabel = info.alreadySold and "ALREADY SOLD TO THIS FACTION"
            or (info.isUpdate and "SELL NEW SURVEY DATA" or "SELL SURVEY DATA")
        if button(sellLabel, {
            kind = not info.alreadySold and "primary" or nil,
            width = detailW - 48, height = 50, size = 15,
            enabled = not info.alreadySold and buyerFaction ~= nil,
        }) then
            local ok, res = SystemSurveyLog:sellTo(g, row.systemId, buyerFaction)
            if ok and type(res) == "table" then
                S.Sfx.play("trade_sell", 0.75)
                S.UIJuice.gain("cartographics", {
                    amount = res.credits, unit = "cr",
                    label = row.name, note = "SURVEY DATA SOLD",
                })
                notify(string.format("Sold %s survey to %s for %s.", row.name, buyerName, PlayerWallet.format(res.credits)))
            else
                notify(StationFrame.failureText("Cannot sell survey", type(res) == "string" and res or nil), false)
            end
        end
    else
        StationFrame.empty(detailW, "Cartographics Bureau",
            "Select a surveyed system to appraise its intel value, or pick a multi-system survey expedition below.")
    end
    StationFrame.endPanel()
end

return StationTabs.cartographics
