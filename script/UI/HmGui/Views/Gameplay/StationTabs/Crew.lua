local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local PlayerWallet = S.PlayerWallet
local PlayerStations = S.PlayerStations
local PlayerForces = S.PlayerForces
local PlayerFactories = S.PlayerFactories
local StationFrame, state = S.StationFrame, S.state
local C, F = StationFrame.C, StationFrame.F
local px, txt = StationFrame.px, StationFrame.txt
local clip = StationFrame.clip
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

local KIND_COLOR = {
    miner     = C.ORE,
    trader    = C.CYAN,
    worker    = C.GREEN,
    harvester = C.VIOLET,
    lunar     = C.GREEN,
    mercenary = C.AMBER,
    drone     = C.AMBER,
}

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
    local wageBill = PlayerForces:wageBill()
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
    local entries = {}
    if owned then
        local droneDef, hangarStock = g:droneStock()
        local drones = droneDef and hangarStock and hangarStock:count(droneDef.id) or 0
        entries[#entries + 1] = {
            isDrone = true,
            label = "Assault Drone",
            desc = string.format("Built, not hired (%d in storage here). No hourly wage.", drones),
            costTop = "FROM STORAGE",
            costSub = "0 cr/hr",
            canAct = drones > 0 and room > 0,
            color = C.AMBER,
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
        local costSub = StationFrame.credits(wage) .. "/hr"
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
            color = KIND_COLOR[kind] or C.TEXT,
            actionLabel = "HIRE",
            onAct = function() g:hireCrew(kind, key) end,
        }
    end

    local rowH = 66
    local visL = math.max(4, math.floor((H - 180) / (rowH + 1)))
    local firstL, lastL = StationFrame.list("crewRecruit", #entries, visL, rowH + 1)
    local descMax = math.max(76, math.floor(roleW / 6.2))
    for i = firstL, lastL do
        local e = entries[i]
        StationFrame.row(rowH, false)
        StationFrame.twoLine(roleW, e.label, clip(e.desc, descMax), e.color, F.BODY_SEMI)
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(px(costW))
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        txt(e.costTop, F.MONO, 13, e.canAct and C.TEXT or C.DIM)
        txt(e.costSub, F.MONO, 11, C.SUB)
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
    local netHr = math.floor(PlayerForces:fleetNetPerHour(simNow) + 0.5)
    local footerVal = wageBill > 0
        and string.format("%s/hr  ·  NET %s/hr", PlayerWallet.format(wageBill), StationFrame.creditsSigned(netHr))
        or "0 cr/hr"
    local footerCol = netHr > 0 and C.GREEN or (wageBill > 0 and C.AMBER or C.DIM)
    StationFrame.footer("PAYROLL · P&L", footerVal, footerCol)
    StationFrame.endPanel()

    --------------------------------------------------------------------------
    -- RIGHT PANEL: ACTIVE CREW & FORCES ROSTER
    --------------------------------------------------------------------------
    StationFrame.panel(rightW, H)
    local allUnits = PlayerForces:all()
    local hereUnits = PlayerForces:homedAt(key)
    local list = st.scope == "all" and allUnits or hereUnits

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
        { infoW, "UNIT & ASSIGNMENT" },
        { statW, "STATUS / P&L", RIGHT },
        { ctrlW, "ORDERS", RIGHT },
    })

    local uRowH = 66
    local visR = math.max(4, math.floor((H - 170) / (uRowH + 1)))
    local firstR, lastR = StationFrame.list("crewRoster", #list, visR, uRowH + 1)
    if #list == 0 then
        Gui:beginHorizontalContainer()
        Gui:setPadding(px(20), px(22))
        txt(st.scope == "all"
            and "No crew or forces hired yet. Recruit miners, traders, station crew, harvesters, lunar crews, or mercenaries on the left."
            or "No crew homed at this station yet. Hire on the left or switch to ALL BASES to reassign existing crew here.",
            F.BODY, 14, C.DIM)
        Gui:endContainer()
    else
        local O = PlayerForces.Order
        for i = firstR, lastR do
            local unit = list[i]
            local status = g:unitStatus(unit)
            local homeLabel = g:baseName(unit.homeKey)
            local wage = PlayerForces.unitWage(unit)
            local hullPct = math.floor(100 * status.hull / math.max(1, status.maxHull))
            local shdPct = math.floor(100 * status.shield / math.max(1, status.maxShield))
            local liveTag
            if status.here then
                liveTag = status.activity or (status.docked and "Docked" or "Active")
            else
                liveTag = "Away (" .. homeLabel .. ")"
            end

            local subLine = string.format("%s  ·  %s", orderSummary(unit, g), homeLabel)
            local statTop = status.here
                and string.format("H %d%%  S %d%%  ·  %s", hullPct, shdPct, clip(liveTag, 18))
                or "In another system"
            local unitNet = math.floor(PlayerForces.unitNetPerHour(unit, simNow) + 0.5)
            local statBot, statBotCol
            if PlayerForces.isCombat(unit.kind) then
                statBot = wage > 0 and (StationFrame.creditsSigned(-wage) .. "/hr") or "No upkeep"
                statBotCol = wage > 0 and C.AMBER or C.DIM
            elseif unit.kind == PlayerForces.Kind.Worker then
                statBot = string.format("%d shift(s)  ·  %s/hr", unit.cycles or 0, StationFrame.creditsSigned(-wage))
                statBotCol = C.SUB
            else
                local parts = {}
                if (unit.earned or 0) > 0 then parts[#parts + 1] = StationFrame.creditsSigned(math.floor(unit.earned)) end
                if (unit.delivered or 0) > 0 then parts[#parts + 1] = tostring(unit.delivered) .. "u" end
                parts[#parts + 1] = StationFrame.creditsSigned(unitNet) .. "/hr"
                statBot = table.concat(parts, "  ·  ")
                statBotCol = unitNet > 0 and C.GREEN or (unitNet < 0 and C.AMBER or C.DIM)
            end

            StationFrame.row(uRowH, false)
            local subMax = math.max(54, math.floor(infoW / 6.2))
            StationFrame.twoLine(infoW, clip(unit.name, 30), clip(subLine, subMax),
                KIND_COLOR[unit.kind] or C.TEXT, F.BODY_SEMI)

            Gui:beginVerticalContainer()
            Gui:setFixedWidth(px(statW))
            Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
            txt(clip(statTop, 28), F.MONO, 11, hullPct < 45 and C.RED or (status.here and C.TEXT or C.SUB))
            txt(clip(statBot, 30), F.MONO, 11, statBotCol)
            Gui:endContainer()

            Gui:beginHorizontalContainer()
            Gui:setFixedWidth(px(ctrlW))
            Gui:setSpacing(px(6))
            Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)

            -- Role-specific order toggle(s)
            if PlayerForces.isCombat(unit.kind) then
                local esc = unit.order == O.Escort
                local grd = unit.order == O.Guard
                if button(esc and "GUARD" or "ESCORT", { height = 26, size = 11, pad = 8,
                        kind = esc and "primary" or nil }) then
                    g:setUnitOrder(unit, esc and O.Guard or O.Escort)
                end
                if button(grd and "PATROL" or "GUARD", { height = 26, size = 11, pad = 8 }) then
                    g:setUnitOrder(unit, grd and O.Patrol or O.Guard)
                end
            elseif unit.kind == PlayerForces.Kind.Miner or unit.kind == PlayerForces.Kind.Harvester
                or unit.kind == PlayerForces.Kind.Lunar then
                local dep = unit.order == O.Deposit
                if button(dep and "MODE: DEPOSIT" or "MODE: SELL", { height = 26, size = 11, pad = 8,
                        kind = dep and "primary" or nil }) then
                    g:setUnitOrder(unit, dep and O.Sell or O.Deposit)
                end
            elseif unit.kind == PlayerForces.Kind.Trader then
                local sup = unit.order == O.Deposit
                if button(sup and "MODE: SUPPLY" or "MODE: PROFIT", { height = 26, size = 11, pad = 8,
                        kind = sup and "primary" or nil }) then
                    g:setUnitOrder(unit, sup and O.Sell or O.Deposit)
                end
            end

            -- Home base reassignment (non-drones, or drones stay at their outpost)
            if unit.kind ~= PlayerForces.Kind.Drone then
                local nextBase = nextBaseFor(unit, bases)
                if button("MOVE BASE", { height = 26, size = 11, pad = 8, enabled = nextBase ~= nil }) and nextBase then
                    g:reassignUnit(unit, nextBase.systemId, nextBase.key)
                end
            end

            -- Recall / Dismiss
            local isDrone = unit.kind == PlayerForces.Kind.Drone
            local canRelease = (not isDrone) or (unit.homeKey == key and status.here)
            if button(isDrone and "RECALL" or "DISMISS", { height = 26, size = 11, pad = 8,
                    kind = "danger", enabled = canRelease }) then
                g:releaseUnit(unit)
            end
            Gui:endContainer()

            StationFrame.endRow()
        end
    end
    StationFrame.endList()
    StationFrame.more(#list, lastR, 20)

    StationFrame.footer("ELSEWHERE", "Crew in other systems keep working while you are away", C.SUB)
    StationFrame.endPanel()
end

return drawCrew
