local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local PlayerWallet = S.PlayerWallet
local PlayerStations = S.PlayerStations
local PlayerForces = S.PlayerForces
local PlayerFactories = S.PlayerFactories
local Factions = require("Modules.NPC.Factions")
local Navigators = require("Modules.Navigation.Managers.Navigators")
local StationFrame, state = S.StationFrame, S.state
local C, F = StationFrame.C, StationFrame.F
local px, txt = StationFrame.px, StationFrame.txt
local truncate = StationFrame.truncate
local button, rule = StationFrame.button, StationFrame.rule
local RIGHT = AlignHorizontal.Right
local game, stationKey = S.game, S.stationKey

--- Unified CREW & FORCES tab on every docked NPC station and player outpost:
---   * Left panel:  Recruit autonomous crew (Miners, Traders, Station Crew,
---                  Harvesters), Mercenaries, and (at player outposts) launch
---                  Combat Drones from the hangar. Shows local berth usage and
---                  total hourly payroll.
---   * Right panel: Manage your active crew & combat forces (filter: THIS BASE
---                  or ALL BASES), inspect live status/earnings, toggle orders
---                  (Deposit/Sell, Profit/Supply, Guard/Patrol/Escort),
---                  reassign home base, or dismiss/recall.


---@class (exact) CrewBaseOption
---@field key string
---@field name string
---@field room integer
---@field systemId integer

---@param unit PlayerUnit
---@param g Meridian
---@return string
local function orderSummary(unit, g)
    local O = PlayerForces.Order
    if unit.kind == PlayerForces.Kind.Miner or unit.kind == PlayerForces.Kind.Harvester
        or unit.kind == PlayerForces.Kind.Lunar then
        return unit.order == O.Deposit and "Deposit to storage" or "Auto-sell for cr"
    elseif unit.kind == PlayerForces.Kind.Trader then
        return unit.order == O.Deposit and "Supply home factory" or "Trade for profit"
    elseif unit.kind == PlayerForces.Kind.Worker then
        return "Staffing home station (+1 hand)"
    else
        if unit.order == O.Escort then return "Escorting your ship" end
        if unit.order == O.Patrol then return "Patrolling system" end
        return "Guarding " .. g:baseName(unit.homeKey)
    end
end

---@param unit PlayerUnit
---@param bases CrewBaseOption[]
---@return CrewBaseOption|nil
local function nextBaseFor(unit, bases)
    if #bases < 2 then return nil end
    local curIdx = 0
    for i, b in ipairs(bases) do
        if b.key == unit.homeKey then curIdx = i break end
    end
    for step = 1, #bases do
        local idx = ((curIdx + step - 1) % #bases) + 1
        local cand = bases[idx]
        if cand.key ~= unit.homeKey and cand.room >= 1 then
            return cand
        end
    end
    return nil
end

--- One line of the recruiting list.
---@class (exact) CrewRecruitRow
---@field isDrone boolean|nil
---@field kind string|nil
---@field label string
---@field desc string
---@field costTop string
---@field costSub string
---@field canAct boolean
---@field icon string
---@field actionLabel string
---@field onAct fun()

--- The navigator the player has, or those to be had here: licensed ones at a
--- lawful station, strays where nobody asks.
---@param entries CrewRecruitRow[]
---@param g Meridian
---@param key string
---@param owned boolean
local function addNavigators(entries, g, key, owned)
    local held = Navigators.held
    if held then
        if held.stray then
            local kind = Config.game.navigators.strays[held.grade]
            entries[#entries + 1] = {
                label = held.name,
                desc = "Your navigator, a stray. " .. (held.seen and "Proctors are looking for them" or "Nobody knows"),
                costTop = "ABOARD", costSub = string.format("%d%% of earnings", math.floor(kind.share * 100 + 0.5)),
                canAct = true, icon = "gate", actionLabel = "LET GO",
                onAct = function() Navigators.dismiss(g) end,
            }
            if not owned and g.docked and not g.docked.hideout and Factions.isLawful(g.docked.faction) then
                entries[#entries + 1] = {
                    label = "Turn in " .. held.name,
                    desc = "The Vesperate pays for strays taken alive. They won't come back",
                    costTop = "PAYS", costSub = StationFrame.credits(require("Modules.NPC.Proctors").reward(held)),
                    canAct = true, icon = "gate", actionLabel = "TURN IN",
                    onAct = function() require("Modules.NPC.Proctors").handOver(g) end,
                }
            end
            return
        end
        local grade = Config.game.navigators.grades[held.grade]
        local wait = held.replacedAt and math.max(0, held.replacedAt - (g.simTime or 0))
        entries[#entries + 1] = {
            label = wait and "Navigator lost" or held.name,
            desc = wait and string.format("Imre-Dask sends another in %d min", math.ceil(wait / 60))
                or ("Your navigator. " .. grade.text),
            costTop = "LEASED", costSub = StationFrame.creditsPerHour(Navigators.perHour()),
            canAct = true, icon = "gate", actionLabel = "DISMISS",
            onAct = function() Navigators.dismiss(g) end,
        }
        return
    end
    local dock = g.docked
    if owned or not dock then return end
    ---@param offer NavigatorOffer
    local function take(offer)
        local ok, reason = Navigators.lease(g, offer)
        if not ok and reason then g:notify(reason, { 1.0, 0.6, 0.4 }) end
    end
    local _, hostility = g:currentHostility()
    for _, offer in ipairs(Navigators.strayOffers(key, dock.hideout == true, hostility or 0, g.simTime or 0)) do
        local kind = Config.game.navigators.strays[offer.grade]
        entries[#entries + 1] = {
            label = offer.name,
            desc = string.format("A stray. %s: %s", kind.rank, kind.text:sub(1, 1):lower() .. kind.text:sub(2)),
            costTop = StationFrame.credits(kind.fee),
            costSub = string.format("%d%% of earnings", math.floor(kind.share * 100 + 0.5)),
            canAct = PlayerWallet:has(kind.fee), icon = "gate", actionLabel = "HIRE",
            onAct = function() take(offer) end,
        }
    end
    if dock.hideout or Factions.isPirate(dock.faction) then return end
    local refused = Navigators.refusal()
    for _, offer in ipairs(Navigators.offers(key)) do
        local grade = Config.game.navigators.grades[offer.grade]
        entries[#entries + 1] = {
            label = offer.name,
            desc = refused or ("Jumps without gates, lower tolls. " .. grade.text),
            costTop = StationFrame.credits(grade.fee), costSub = StationFrame.creditsPerHour(grade.perHour),
            canAct = not refused and PlayerWallet:has(grade.fee), icon = "gate", actionLabel = "LEASE",
            onAct = function() take(offer) end,
        }
    end
end

---@param _station Entity
---@param W number
---@param H number
local function drawCrew(_station, W, H)
    local g = game()
    local key = stationKey()
    if not key then
        StationFrame.panel(W, H)
        StationFrame.titleBar("CREW & FORCES", "not docked")
        StationFrame.endPanel()
        return
    end

    local st = state.crew
    local owned = PlayerStations.isOwnedKey(key)
    local maxBerths = PlayerForces.maxPerBase()
    local room = PlayerForces:room(key)
    local used = maxBerths - room
    local lease = Navigators.perHour()
    local wageBill = PlayerForces:wageBill() + lease
    local bases = g:availableBases()

    local gap = 24
    local leftW = math.floor(W * 0.43)
    local rightW = W - leftW - gap

    --------------------------------------------------------------------------
    -- LEFT PANEL: RECRUIT CREW & LAUNCH DRONES
    --------------------------------------------------------------------------
    StationFrame.panel(leftW, H)
    StationFrame.titleBar("RECRUIT CREW",
        string.format("%d/%d berths used here", used, maxBerths))

    -- Payroll summary bar
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(10))
    Gui:setSpacing(px(12))
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    txt("Pilots bring their own ship. One-time hire fee + hourly wage. Lost permanently if destroyed.",
        F.BODY, 12, C.SUB)
    Gui:endContainer()
    rule()

    local costW, actW = 136, 98
    local roleW = leftW - 40 - 32 - costW - actW
    StationFrame.columns({
        { roleW, "ROLE" },
        { costW, "HIRE / WAGE", RIGHT },
        { actW, "ACTION", RIGHT },
    })

    -- Build recruitable rows (Assault Drone at player outposts + all hireable crew)
    ---@type CrewRecruitRow[]
    local entries = {}
    if Navigators.held then addNavigators(entries, g, key, owned) end
    if owned then
        local droneDef, hangarStock = g:droneStock()
        local drones = droneDef and hangarStock and hangarStock:count(droneDef.id) or 0
        entries[#entries + 1] = {
            isDrone = true,
            label = "Assault Drone",
            desc = string.format("Built, not hired (%d in storage here). No hourly wage.", drones),
            costTop = "FROM STORAGE",
            costSub = StationFrame.creditsPerHour(0),
            canAct = drones > 0 and room > 0,
            icon = "drone",
            actionLabel = "LAUNCH",
            onAct = function() g:launchDrone() end,
        }
    end
    for _, kind in ipairs(PlayerForces.HIREABLE_ORDER) do
        local kc = PlayerForces.configOf(kind) or {}
        local fee = kc.hireCost or 0
        local wage = kc.wagePerHour or 0
        local canHire = room > 0 and PlayerWallet:has(fee)
        -- A crew that is hired with gear (a Bakunawa Hull and Lunar Lance)
        -- needs it in this station's storage
        local costSub = StationFrame.creditsPerHour(wage)
        local gear = PlayerForces.gearOf(kind)
        if #gear > 0 then
            local hangar = PlayerFactories:hangar(key)
            for _, def in ipairs(gear) do
                if hangar:count(def.id) < 1 then canHire = false end
            end
            costSub = costSub .. " + gear"
        end
        entries[#entries + 1] = {
            kind = kind,
            label = kc.label or kind,
            desc = kc.description or "",
            costTop = StationFrame.credits(fee),
            costSub = costSub,
            canAct = canHire,
            icon = kind,
            actionLabel = "HIRE",
            onAct = function() g:hireCrew(kind, key) end,
        }
    end

    if not Navigators.held then addNavigators(entries, g, key, owned) end

    local rowH = StationFrame.CARD
    local visL = math.max(4, math.floor((H - 180) / (rowH + 1)))
    local firstL, lastL = StationFrame.list("crewRecruit", #entries, visL, rowH + 1)
    for i = firstL, lastL do
        local e = entries[i]
        StationFrame.row(rowH, false)
        StationFrame.iconLine(roleW, e.icon, e.label, truncate(e.desc, roleW - 32, F.BODY, 12), F.BODY_SEMI)
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(px(costW))
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        txt(e.costTop, F.MONO, 13, e.canAct and C.TEXT or C.DIM)
        txt(e.costSub, F.MONO, StationFrame.type.mono, C.SUB)
        Gui:endContainer()
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(px(actW))
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        if button(e.actionLabel, { height = 28, size = 12, pad = 12,
                kind = e.canAct and "primary" or nil, enabled = e.canAct }) then
            e.onAct()
        end
        Gui:endContainer()
        StationFrame.endRow()
    end
    StationFrame.endList()
    StationFrame.more(#entries, lastL, 20)

    local simNow = g.simTime or 0
    local netHr = math.floor(PlayerForces:fleetNetPerHour(simNow) - lease + 0.5)
    local footerVal = wageBill > 0
        and string.format("%s  ·  NET %s", StationFrame.creditsPerHour(wageBill), StationFrame.creditsPerHourSigned(netHr))
        or StationFrame.creditsPerHour(0)
    local footerCol = netHr > 0 and C.GAIN or (wageBill > 0 and C.WARN or C.DIM)
    StationFrame.footer("PAYROLL · P&L", footerVal, footerCol)
    StationFrame.endPanel()

    --------------------------------------------------------------------------
    -- RIGHT COLUMN: ACTIVE CREW & FORCES ROSTER (+ SELECTED UNIT LEDGER)
    --------------------------------------------------------------------------
    local allUnits = PlayerForces:all()
    local hereUnits = PlayerForces:homedAt(key)
    -- (a copy, in the columns' order: the forces' own lists keep theirs)
    ---@type PlayerUnit[]
    local list = {}
    for _, unit in ipairs(st.scope == "all" and allUnits or hereUnits) do list[#list + 1] = unit end
    local rosterSort = StationFrame.sorter("crewRoster", "name")
    ---@param unit PlayerUnit
    ---@return string
    local function unitName(unit) return (unit.name or ""):lower() end
    local sortNow = g.simTime or 0
    StationFrame.sortRows(list, rosterSort, {
        name = unitName,
        ---@param unit PlayerUnit
        ---@return number
        net = function(unit) return PlayerForces.unitNetPerHour(unit, sortNow) end,
    }, unitName)

    local selectedUnit = st.selectedUnitId and PlayerForces:get(st.selectedUnitId) or nil
    if not selectedUnit then st.selectedUnitId = nil end

    local ledgerGap = 14
    local rosterH = selectedUnit and math.floor((H - ledgerGap) * 0.52) or H
    local ledgerH = selectedUnit and (H - rosterH - ledgerGap) or 0

    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(rightW), px(H))
    Gui:setSpacing(px(ledgerGap))

    StationFrame.panel(rightW, rosterH)
    StationFrame.titleBar("YOUR CREW & FORCES",
        string.format("%d here  ·  %d total", #hereUnits, #allUnits),
        function()
            if button("THIS BASE (" .. #hereUnits .. ")", { height = 28, size = 12, pad = 10,
                    kind = st.scope ~= "all" and "primary" or nil }) then
                st.scope = "here"
            end
            if button("ALL BASES (" .. #allUnits .. ")", { height = 28, size = 12, pad = 10,
                    kind = st.scope == "all" and "primary" or nil }) then
                st.scope = "all"
            end
        end)

    local statW, ctrlW = 210, 290
    local infoW = rightW - 40 - 32 - statW - ctrlW
    StationFrame.columns({
        { infoW, "UNIT & ASSIGNMENT", nil, "name" },
        { statW, "STATUS / P&L", RIGHT, "net" },
        { ctrlW, "ORDERS", RIGHT },
    }, nil, rosterSort)

    local uRowH = StationFrame.CARD
    local visR = math.max(2, math.floor((rosterH - 170) / (uRowH + 1)))
    local firstR, lastR = StationFrame.list("crewRoster", #list, visR, uRowH + 1)
    if #list == 0 then
        StationFrame.empty(rightW, st.scope == "all" and "No crew hired yet" or "No crew homed here",
            st.scope == "all" and "Recruit miners, traders, station crew, harvesters, lunar crews or mercenaries on the left."
                or "Hire on the left, or switch to all bases to reassign crew here.", "worker")
    else
        local O = PlayerForces.Order
        for i = firstR, lastR do
            local unit = list[i]
            local status = g:unitStatus(unit)
            local homeLabel = g:baseName(unit.homeKey)
            local wage = PlayerForces.unitWage(unit)
            local hullPct = math.floor(100 * status.hull / math.max(1, status.maxHull))
            local shdPct = math.floor(100 * status.shield / math.max(1, status.maxShield))
            ---@type string
            local liveTag
            if status.here then
                liveTag = status.activity or (status.docked and "Docked" or "Active")
            else
                liveTag = "Away (" .. homeLabel .. ")"
            end

            local subLine = string.format("%s  ·  %s", orderSummary(unit, g), homeLabel)
            local statTop = status.here
                and string.format("H %d%%  S %d%%  ·  %s", hullPct, shdPct, liveTag)
                or "In another system"
            local unitNet = math.floor(PlayerForces.unitNetPerHour(unit, simNow) + 0.5)
            ---@type string, Color
            local statBot, statBotCol
            if PlayerForces.isCombat(unit.kind) then
                statBot = wage > 0 and StationFrame.creditsPerHourSigned(-wage) or "No upkeep"
                statBotCol = wage > 0 and C.SUB or C.DIM
            elseif unit.kind == PlayerForces.Kind.Worker then
                statBot = string.format("%s  ·  %s", StationFrame.plural(unit.cycles or 0, "shift"), StationFrame.creditsPerHourSigned(-wage))
                statBotCol = C.SUB
            else
                ---@type string[]
                local parts = {}
                if (unit.earned or 0) > 0 then parts[#parts + 1] = StationFrame.creditsSigned(math.floor(unit.earned)) end
                if (unit.delivered or 0) > 0 then parts[#parts + 1] = tostring(unit.delivered) .. "u" end
                parts[#parts + 1] = StationFrame.creditsPerHourSigned(unitNet)
                statBot = table.concat(parts, "  ·  ")
                statBotCol = unitNet > 0 and C.GAIN or (unitNet < 0 and C.WARN or C.DIM)
            end

            local isSel = st.selectedUnitId == unit.id
            local _, rowClicked = StationFrame.row(uRowH, isSel)
            StationFrame.iconLine(infoW, unit.kind,
                truncate(unit.name, infoW - 32, F.BODY_SEMI, 14),
                truncate(subLine, infoW - 32, F.BODY, 12), F.BODY_SEMI)

            Gui:beginVerticalContainer()
            Gui:setFixedWidth(px(statW))
            Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
            txt(truncate(statTop, statW, F.MONO, 12), F.MONO, 12, hullPct < 45 and C.WARN or (status.here and C.TEXT or C.SUB))
            txt(truncate(statBot, statW, F.MONO, 12), F.MONO, 12, statBotCol)
            Gui:endContainer()

            Gui:beginHorizontalContainer()
            Gui:setFixedWidth(px(ctrlW))
            Gui:setSpacing(px(6))
            Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)

            local controlClicked = false
            -- Role-specific orders: a switch, the current one lit
            ---@type StationOptionItem[]|nil
            local choices
            if PlayerForces.isCombat(unit.kind) then
                choices = { { id = O.Guard, label = "Guard" }, { id = O.Patrol, label = "Patrol" },
                    { id = O.Escort, label = "Escort" } }
            elseif unit.kind == PlayerForces.Kind.Trader then
                choices = { { id = O.Deposit, label = "Supply" }, { id = O.Sell, label = "Profit" } }
            elseif unit.kind ~= PlayerForces.Kind.Worker then
                choices = { { id = O.Deposit, label = "Deposit" }, { id = O.Sell, label = "Sell" } }
            end
            if choices then
                local picked = StationFrame.segmented(choices, unit.order)
                if picked then
                    g:setUnitOrder(unit, picked)
                    controlClicked = true
                end
            end

            -- Home base reassignment (non-drones, or drones stay at their outpost)
            if unit.kind ~= PlayerForces.Kind.Drone then
                local nextBase = nextBaseFor(unit, bases)
                if button("MOVE BASE", { height = 26, size = StationFrame.type.caption, pad = 8, enabled = nextBase ~= nil }) and nextBase then
                    g:reassignUnit(unit, nextBase.systemId, nextBase.key)
                    controlClicked = true
                end
            end

            -- Recall / Dismiss
            local isDrone = unit.kind == PlayerForces.Kind.Drone
            local canRelease = (not isDrone) or (unit.homeKey == key and status.here)
            if button(isDrone and "RECALL" or "DISMISS", { height = 26, size = StationFrame.type.caption, pad = 8, hold = not isDrone,
                    popupHold = true, kind = "danger", enabled = canRelease }) then
                g:releaseUnit(unit)
                if st.selectedUnitId == unit.id then st.selectedUnitId = nil end
                controlClicked = true
            end
            Gui:endContainer()

            StationFrame.endRow()
            if rowClicked and not controlClicked then
                st.selectedUnitId = isSel and nil or unit.id
            end
        end
    end
    StationFrame.endList()
    StationFrame.more(#list, lastR, 20)

    if not selectedUnit then
        StationFrame.footer("LEDGER", "Click any crew member to inspect their live activity & P&L ledger", C.SUB)
    end
    StationFrame.endPanel()

    --------------------------------------------------------------------------
    -- SELECTED UNIT ACTIVITY LEDGER PANEL
    --------------------------------------------------------------------------
    if selectedUnit then
        local uStatus = g:unitStatus(selectedUnit)
        local uHome = g:baseName(selectedUnit.homeKey)
        local uLive = uStatus.here
            and (uStatus.activity or (uStatus.docked and "Docked" or "Active"))
            or ("Working offscreen (" .. uHome .. ")")
        local earned = math.floor((selectedUnit.earned or 0) + 0.5)
        local wages = math.floor((selectedUnit.wagesPaid or 0) + 0.5)
        local netCash = earned - wages
        local depUnits = selectedUnit.delivered or 0
        local depVal = math.floor((selectedUnit.depositedValue or 0) + 0.5)

        StationFrame.panel(rightW, ledgerH)
        StationFrame.titleBar(
            selectedUnit.name .. "  ·  Ledger",
            string.format("%s  ·  %s", uLive, orderSummary(selectedUnit, g)),
            function()
                if button("CLOSE", { height = 26, size = StationFrame.type.caption, pad = 10 }) then
                    st.selectedUnitId = nil
                end
            end)

        -- Lifetime P&L + storage delivery summary strip
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setPadding(px(20), px(10))
        Gui:setSpacing(px(22))
        StationFrame.stat("CASH EARNED", StationFrame.creditsSigned(earned), earned > 0 and C.GAIN or C.DIM, nil, 14)
        StationFrame.stat("WAGES PAID", wages > 0 and StationFrame.creditsSigned(-wages) or "0 cr",
            wages > 0 and C.WARN or C.DIM, nil, 14)
        StationFrame.stat("NET CASH", StationFrame.creditsSigned(netCash),
            netCash > 0 and C.GAIN or (netCash < 0 and C.WARN or C.DIM), nil, 14)
        if not PlayerForces.isCombat(selectedUnit.kind) and selectedUnit.kind ~= PlayerForces.Kind.Worker then
            local depStr = depUnits > 0
                and (depVal > 0 and string.format("%du (~%s)", depUnits, StationFrame.credits(depVal)) or (depUnits .. "u"))
                or "0u"
            StationFrame.stat("DEPOSITED", depStr, depUnits > 0 and C.VALUE or C.DIM, nil, 14)
        end
        StationFrame.stat("CYCLES", tostring(selectedUnit.cycles or 0), C.SUB, nil, 14)
        Gui:endContainer()
        rule()

        local ledger = selectedUnit.ledger or {}
        local timeW, amtW = 92, 160
        local actColW = rightW - 40 - 32 - timeW - amtW
        StationFrame.columns({
            { timeW, "WHEN" },
            { actColW, "ACTIVITY" },
            { amtW, "VALUE / CASH", RIGHT },
        })

        local ledRowH = 32
        local visLed = math.max(2, math.floor((ledgerH - 178) / (ledRowH + 1)))
        local firstLed, lastLed = StationFrame.list("crewLedger", #ledger, visLed, ledRowH + 1)
        if #ledger == 0 then
            StationFrame.empty(rightW, "No ledger entries yet",
                "Currently: " .. uLive .. ". Completed sales, deposits, and wage ticks will appear here.", "info")
        else
            for i = firstLed, lastLed do
                -- Show newest entries first
                local entry = ledger[#ledger - i + 1]
                local age = math.max(0, math.floor(simNow - (entry.time or 0)))
                ---@type string
                local whenStr
                if age < 60 then
                    whenStr = string.format("%ds ago", age)
                elseif age < 3600 then
                    whenStr = string.format("%dm ago", math.floor(age / 60))
                else
                    whenStr = string.format("%dh %dm ago", math.floor(age / 3600), math.floor((age % 3600) / 60))
                end

                ---@type string, Color
                local amtStr, amtCol
                if (entry.credits or 0) > 0 then
                    amtStr = StationFrame.creditsSigned(math.floor(entry.credits + 0.5))
                    amtCol = C.GAIN
                elseif (entry.credits or 0) < 0 then
                    amtStr = StationFrame.creditsSigned(math.floor(entry.credits - 0.5))
                    amtCol = C.WARN
                elseif (entry.value or 0) > 0 then
                    amtStr = "~" .. StationFrame.credits(math.floor(entry.value + 0.5)) .. " (stock)"
                    amtCol = C.VALUE
                else
                    amtStr = "—"
                    amtCol = C.DIM
                end

                StationFrame.row(ledRowH, false)
                StationFrame.cell(timeW, whenStr, F.MONO, StationFrame.type.mono, C.DIM)
                StationFrame.cell(actColW, truncate(entry.text or "", actColW, F.BODY, 12), F.BODY, 12, C.TEXT)
                StationFrame.cell(amtW, amtStr, F.MONO, 12, amtCol, RIGHT)
                StationFrame.endRow()
            end
        end
        StationFrame.endList()
        StationFrame.more(#ledger, lastLed, 20)
        StationFrame.endPanel()
    end

    Gui:endContainer()
end

return drawCrew
