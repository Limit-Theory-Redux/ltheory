local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local Factions = require("Modules.NPC.Factions")
local FactionRanks = require("Modules.NPC.FactionRanks")
local Polities = require("Modules.NPC.Polities")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local PlayerArmy = require("Modules.NPC.PlayerArmy")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local Hulls = require("Shared.Registries.Hulls")
local Items = require("Shared.Registries.Items")
local PlayerFactories = S.PlayerFactories
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell, rule = StationFrame.px, StationFrame.txt, StationFrame.cell, StationFrame.rule
local button = StationFrame.button
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify = S.game, S.stationKey, S.notify

------------------------------------------------------------------------------
-- FACTIONS, SOVEREIGNTY & FLEET COMMAND
--
-- Mode 1 ("galaxy"): Local faction gear & merit on the left; all galaxy
--   polity standings on the right.
-- Mode 2 ("empire"): Player-founded faction wizard (before founding) or
--   sovereignty command (Economic Takeover, Military Siege, Fortification,
--   and Controlled Systems ledger).
-- Mode 3 ("army"): 4X / RTS Fleet Command — build fleets from Mercenary
--   squadrons or commissioned crafted hulls, repair, and dispatch via Galaxy Map.
------------------------------------------------------------------------------

local uiState = {
    mode = "galaxy", ---@type "galaxy"|"empire"|"army"
    draftName = "Vanguard Syndicate",
    draftTag = "VGD",
    draftColor = 1,
}

---@param faction string
---@return Color
local function factionColor(faction)
    local r, g, b = Factions.color(faction)
    return Color(r, g, b, 1)
end

---@param rgb number[]
---@return Color
local function rgbColor(rgb)
    return Color(rgb[1], rgb[2], rgb[3], 1)
end

--- Merit towards the next rank, as "12 / 36" and a share.
---@param faction string
---@return string, number
local function progress(faction)
    local merit, nextAt = FactionRanks:meritOf(faction), FactionRanks:nextAt(faction)
    if not nextAt then return string.format("%d merit", math.floor(merit)), 1 end
    return string.format("%d / %d merit", math.floor(merit), nextAt), merit / nextAt
end

---@param faction string
---@param rank integer
---@return string
local function rankText(faction, rank)
    if rank == 0 then return "No rank" end
    return string.format("Rank %d  ·  %s", rank, FactionRanks:title(faction, rank) or "")
end

---@param width number
---@param faction string
---@param rank integer
---@param size number
---@param color Color
local function rankLine(width, faction, rank, size, color)
    local said = progress(faction)
    local meritW = math.floor(size * 10)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    cell(width - meritW, rankText(faction, rank), F.BODY_SEMI, size, color)
    cell(meritW, said, F.BODY_SEMI, size, C.DIM, RIGHT)
    Gui:endContainer()
end

---@type table<string, boolean>
local fieldFocus = {}

--- A labelled text input that reads as one: a lit box with a hairline edge,
--- teal when hovered or typing in.
---@param id string
---@param label string
---@param value string
---@param width number
---@param onTyped fun(s: string)
local function editField(id, label, value, width, onTyped)
    Gui:beginVerticalContainer()
    Gui:setSpacing(px(6))
    StationFrame.label(label)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(width), px(38))
    local hover = Gui:isMouseOver(FocusType.Mouse)
    local focus = fieldFocus[id]
    Gui:setBackgroundColor(focus and Color(1, 1, 1, 0.08) or Color(1, 1, 1, hover and 0.07 or 0.045))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(focus and C.AMBER or (hover and C.AMBER_HI or C.DASH))
    Gui:setPaddingEx(px(10), px(6), px(10), px(6))
    S.textField(id, value, width - 20, onTyped):render()
    fieldFocus[id] = Gui:hasFocus()
    Gui:endContainer()
    Gui:endContainer()
end

--- A requirement: a box, ticked (filled) when met, then what it asks and
--- where the player stands.
---@param met boolean
---@param text string
---@param note string|nil
local function checkLine(met, text, note)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(10))
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(16), px(16))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(met and C.AMBER or C.DASH)
    if met then
        Gui:beginStackContainer()
        Gui:setFixedSize(px(8), px(8))
        Gui:setBackgroundColor(C.AMBER)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
    end
    Gui:endContainer()
    txt(text, F.BODY, 14, met and C.TEXT or C.SUB)
    if note then txt(note, F.BODY, 13, C.DIM) end
    Gui:endContainer()
end

local function modeSwitcher()
    if button("FACTIONS", {
            height = 28, size = 12, pad = 10,
            kind = uiState.mode == "galaxy" and "primary" or nil,
        }) then
        uiState.mode = "galaxy"
    end
    local empireLbl = PlayerFaction.founded and ("EMPIRE (" .. PlayerFaction.tag .. ")") or "YOUR FACTION"
    if button(empireLbl, {
            height = 28, size = 12, pad = 10,
            kind = uiState.mode == "empire" and "primary" or nil,
        }) then
        uiState.mode = "empire"
    end
    local armyLbl = string.format("FLEET COMMAND (%d)", #PlayerArmy.fleets)
    if button(armyLbl, {
            height = 28, size = 12, pad = 10,
            kind = uiState.mode == "army" and "primary" or nil,
        }) then
        uiState.mode = "army"
    end
end

---@param W number
---@param H number
local function renderEmpire(W, H)
    local g = game()
    local sysId = g.currentSystemId or 1
    local galaxy = g.galaxy
    local sysName = galaxy and galaxy.systems[sysId] and galaxy.systems[sysId].name or ("System " .. tostring(sysId))
    local sideW = 460
    local mainW = W - sideW - 24

    if not PlayerFaction.founded then
        -- LEFT PANEL: FOUND YOUR FACTION WIZARD
        StationFrame.panel(mainW, H)
        StationFrame.titleBar("FOUND YOUR FACTION", "Endgame Sovereignty", modeSwitcher)
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setPadding(px(24), px(20))
        Gui:setSpacing(px(16))

        StationFrame.para(mainW - 48,
            "Establish your own sovereign polity on the Galaxy Map. Claim any system through "
            .. "Economic Takeover (outpost + charter) or Military Siege (defeat the local defence fleet), "
            .. "collect passive system tariffs, and defend your borders against rival realms and pirate clans.",
            14, C.SUB)

        rule()

        -- Name & Tag inputs
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(20))
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
        editField("factionName", "Faction name", uiState.draftName, 300, function(typed)
            uiState.draftName = typed
        end)
        editField("factionTag", "Tag (2-4 characters)", uiState.draftTag, 140, function(typed)
            uiState.draftTag = typed:upper():sub(1, 4)
        end)
        Gui:endContainer()

        -- Territory color picker
        Gui:beginVerticalContainer()
        Gui:setSpacing(px(8))
        StationFrame.label("Territory color")
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(8))
        for idx, swatch in ipairs(PlayerFaction.COLORS) do
            local sel = (uiState.draftColor == idx)
            if button(swatch.name:upper(), {
                    height = 30, size = 11, pad = 12,
                    kind = sel and "primary" or nil,
                }) then
                uiState.draftColor = idx
            end
        end
        Gui:endContainer()
        Gui:endContainer()

        rule()

        -- Charter requirements
        local outposts = PlayerStations:all()
        local hasOutpost = #outposts >= 1
        local hasCredits = PlayerWallet.balance >= PlayerFaction.CHARTER_COST
        Gui:beginVerticalContainer()
        Gui:setSpacing(px(10))
        StationFrame.label("Charter requirements")
        checkLine(hasOutpost, "Deploy at least one player outpost",
            string.format("%d deployed", #outposts))
        checkLine(hasCredits, "Charter fee of " .. StationFrame.credits(PlayerFaction.CHARTER_COST),
            "wallet " .. StationFrame.credits(PlayerWallet.balance))
        Gui:endContainer()

        local canFound = hasOutpost and hasCredits
        if button(string.format("FOUND FACTION  (%s)", StationFrame.credits(PlayerFaction.CHARTER_COST)), {
                width = 300, height = 40, size = 14,
                kind = canFound and "primary" or nil,
                enabled = canFound,
            }) then
            local ok, err = PlayerFaction:found(uiState.draftName, uiState.draftTag, uiState.draftColor, sysId)
            notify(ok and string.format("%s [%s] founded! Territory claimed on Galaxy Map.",
                PlayerFaction.name, PlayerFaction.tag) or ("Cannot found: " .. (err or "no")), ok)
        end

        Gui:endContainer()
        StationFrame.endPanel()

        -- RIGHT PANEL: HOW SOVEREIGNTY WORKS
        StationFrame.panel(sideW, H)
        StationFrame.titleBar("CONQUEST & BENEFITS")
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setPadding(px(20), px(18))
        Gui:setSpacing(px(14))
        txt("1. ECONOMIC TAKEOVER", F.BODY_SEMI, 14, C.CYAN)
        StationFrame.para(sideW - 40,
            "Deploy an outpost in any system and purchase a Sovereignty Charter. Cheaper when rival control is low.",
            13, C.SUB)
        txt("2. MILITARY SIEGE", F.BODY_SEMI, 14, C.AMBER)
        StationFrame.para(sideW - 40,
            "Launch a siege in any rival system, undock, and destroy the Capital Defence Fleet to seize control for 0 cr.",
            13, C.SUB)
        txt("3. SYSTEM TARIFFS & DEFENCE", F.BODY_SEMI, 14, C.GREEN)
        StationFrame.para(sideW - 40,
            "Owned systems pay passive traffic tariffs every minute. Station outposts and combat crew to reinforce control against neighbouring border raids.",
            13, C.SUB)
        Gui:endContainer()
        StationFrame.endPanel()
        return
    end

    -- FOUNDED: EMPIRE & SOVEREIGNTY COMMAND
    local owned = PlayerFaction:ownedSystems()
    local fCol = rgbColor(PlayerFaction:color())
    local ownerHere = Polities:ownerOf(sysId)
    local ctrlHere = Polities:controlOf(sysId)
    local isYoursHere = PlayerFaction:ownsSystem(sysId)
    local outpostsHere = #PlayerStations:inSystem(sysId)
    local garrisonHere = PlayerFaction:garrisonCount(sysId)

    -- LEFT PANEL: FACTION HEADER + CURRENT SYSTEM OPERATIONS
    StationFrame.panel(mainW, H)
    StationFrame.titleBar(string.format("[%s] %s", PlayerFaction.tag, PlayerFaction.name),
        string.format("%d system%s held", #owned, #owned == 1 and "" or "s"), modeSwitcher)

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(24), px(18))
    Gui:setSpacing(px(16))

    -- Empire KPI strip
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(28))
    Gui:beginVerticalContainer()
    txt("SYSTEMS HELD", F.MONO, 10, C.DIM)
    txt(tostring(#owned), F.HEAD, 22, fCol)
    Gui:endContainer()
    Gui:beginVerticalContainer()
    txt("TARIFF INCOME", F.MONO, 10, C.DIM)
    txt(StationFrame.credits(PlayerFaction:totalTariffPerHour()) .. "/hr", F.HEAD, 22, C.GREEN)
    Gui:endContainer()
    Gui:beginVerticalContainer()
    txt("LIFETIME TARIFFS", F.MONO, 10, C.DIM)
    txt(StationFrame.credits(PlayerFaction.totalTaxEarned or 0), F.HEAD, 22, C.TEXT)
    Gui:endContainer()
    Gui:endContainer()

    rule()

    -- Current system sovereignty card
    txt("CURRENT SYSTEM: " .. sysName:upper(), F.MONO, 12, C.CYAN)
    local ownerLabel = ownerHere and ownerHere.name or "Unclaimed"
    local ownerCol = ownerHere and rgbColor(ownerHere.color) or C.DIM
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(12))
    txt("Held by:", F.BODY, 14, C.SUB)
    txt(string.format("%s (%d%% control)", ownerLabel, math.floor(ctrlHere * 100 + 0.5)), F.BODY_SEMI, 14, ownerCol)
    Gui:endContainer()
    StationFrame.bar(mainW - 48, 8, ctrlHere, ownerCol)
    txt(string.format("Your presence here: %d outpost%s  ·  %d combat garrison%s",
        outpostsHere, outpostsHere == 1 and "" or "s",
        garrisonHere, garrisonHere == 1 and "" or "s"), F.MONO, 12, C.SUB)

    if isYoursHere then
        local tariffHr = PlayerFaction:systemTariffPerMin(sysId) * 60
        txt(string.format("System tariff yield: +%s/hr", StationFrame.credits(tariffHr)), F.MONO, 13, C.GREEN)
        local canFort = ctrlHere < 0.99 and PlayerWallet.balance >= PlayerFaction.FORTIFY_COST
        if button(string.format("FORTIFY CONTROL +15%% (%s)", StationFrame.credits(PlayerFaction.FORTIFY_COST)), {
                width = 300, height = 38, size = 13,
                kind = canFort and "primary" or nil,
                enabled = canFort,
            }) then
            local ok, err = PlayerFaction:fortify(sysId)
            notify(ok and string.format("%s control fortified (+15%%).", sysName)
                or ("Cannot fortify: " .. (err or "no")), ok)
        end
    else
        -- Hybrid Conquest Options
        local econCost = PlayerFaction:economicTakeoverCost(sysId)
        local canEcon = outpostsHere >= 1 and PlayerWallet.balance >= econCost
        local siegeScheduled = (PlayerFaction.pendingSiegeSystemId == sysId)
        local siegeActive = (PlayerFaction.activeSiege and PlayerFaction.activeSiege.systemId == sysId)

        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(14))
        if button(string.format("ECONOMIC TAKEOVER (%s)", StationFrame.credits(econCost)), {
                width = 270, height = 40, size = 13,
                kind = canEcon and "primary" or nil,
                enabled = canEcon,
            }) then
            local ok, err = PlayerFaction:economicTakeover(sysId)
            notify(ok and string.format("%s claimed via Economic Takeover!", sysName)
                or ("Takeover failed: " .. (err or "no")), ok)
        end

        local siegeLbl = siegeActive and "SIEGE IN PROGRESS"
            or (siegeScheduled and "SIEGE ARMED (UNDOCK)" or "LAUNCH MILITARY SIEGE")
        if button(siegeLbl, {
                width = 230, height = 40, size = 13,
                enabled = not siegeActive and not siegeScheduled,
            }) then
            local ok, err = PlayerFaction:scheduleSiege(sysId)
            notify(ok and ("Military Siege armed for " .. sysName .. " — undock to engage the defence fleet!")
                or ("Cannot siege: " .. (err or "no")), ok)
        end
        Gui:endContainer()

        if outpostsHere < 1 then
            txt("Economic Takeover requires deploying at least 1 outpost in " .. sysName .. ".", F.BODY, 12, C.DIM)
        end
    end

    Gui:endContainer()
    StationFrame.endPanel()

    -- RIGHT PANEL: CONTROLLED SYSTEMS LEDGER
    StationFrame.panel(sideW, H)
    StationFrame.titleBar("CONTROLLED SYSTEMS", string.format("%d held", #owned))
    local rowH = 62
    local vis = math.max(4, math.floor((H - 120) / (rowH + 1)))
    local first, last = StationFrame.list("empireSystems", #owned, vis, rowH + 1)
    if #owned == 0 then
        Gui:beginHorizontalContainer()
        Gui:setPadding(px(20), px(20))
        txt("No systems currently held. Claim one on the left!", F.BODY, 14, C.DIM)
        Gui:endContainer()
    else
        for i = first, last do
            local oid = owned[i]
            local sName = galaxy and galaxy.systems[oid] and galaxy.systems[oid].name or ("System " .. oid)
            local ctrl = math.floor(Polities:controlOf(oid) * 100 + 0.5)
            local rateHr = PlayerFaction:systemTariffPerMin(oid) * 60
            local ops = #PlayerStations:inSystem(oid)
            local sub = string.format("%d%% ctrl  ·  +%s/hr  ·  %d outpost%s",
                ctrl, StationFrame.credits(rateHr), ops, ops == 1 and "" or "s")
            StationFrame.row(rowH, false, 16, 10)
            StationFrame.twoLine(sideW - 140, sName, sub, fCol, F.BODY_SEMI)
            if oid == sysId then
                cell(96, "HERE", F.MONO, 11, C.CYAN, RIGHT)
            elseif galaxy then
                if button("COURSE", { width = 96, height = 28, size = 11 }) then
                    local route = GalaxyGenerator:route(galaxy, sysId, oid)
                    if route and #route > 0 then
                        g:setCourse(route)
                        notify("Course plotted to " .. sName, true)
                    end
                end
            end
            StationFrame.endRow()
        end
    end
    StationFrame.endList()
    StationFrame.more(#owned, last, 16)
    StationFrame.endPanel()
end

---@param W number
---@param H number
local function renderArmy(W, H)
    local g = game()
    local sysId = g.currentSystemId or 1
    local galaxy = g.galaxy
    local key = stationKey()
    local hangar = key and PlayerFactories:hangar(key)
    local sideW = 480
    local mainW = W - sideW - 24
    local fleet = PlayerArmy:selectedFleet()

    -- LEFT PANEL: FLEET SELECTOR, STATUS, AND WARSHIP ROSTER
    StationFrame.panel(mainW, H)
    StationFrame.titleBar("FLEET COMMAND",
        string.format("Upkeep %s/hr", StationFrame.credits(PlayerArmy:totalUpkeepPerHour())),
        modeSwitcher)

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(14))
    Gui:setSpacing(px(12))

    -- Fleet selector tabs + New Fleet button
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(8))
    for _, f in ipairs(PlayerArmy.fleets) do
        local isSel = fleet ~= nil and f.id == fleet.id
        if button(string.format("%s (%d)", f.name, #f.ships), {
                height = 30, size = 11, pad = 10,
                kind = isSel and "primary" or nil,
            }) then
            PlayerArmy.selectedFleetId = f.id
            fleet = f
        end
    end
    if #PlayerArmy.fleets < PlayerArmy.MAX_FLEETS then
        if button("+ NEW FLEET", { height = 30, size = 11, pad = 10 }) then
            local created, err = PlayerArmy:createFleet(nil, sysId)
            if created then
                fleet = created
                notify("Created " .. created.name, true)
            else
                notify("Cannot create fleet: " .. tostring(err), false)
            end
        end
    end
    Gui:endContainer()

    if not fleet then
        StationFrame.para(mainW - 40,
            "No fleets assembled yet. Recruit Mercenary Squadrons or Commission crafted ship hulls on the right to form your 1st Strike Fleet, then open the Galaxy Map (M) and right-click any star system to dispatch them!",
            14, C.SUB)
        Gui:endContainer()
        StationFrame.endPanel()
    else
        local locName = galaxy and galaxy.systems[fleet.systemId] and galaxy.systems[fleet.systemId].name
            or ("System " .. tostring(fleet.systemId))
        local inTransit = fleet.route ~= nil and #fleet.route > 0
        local statusTxt
        if inTransit and fleet.route then
            local destId = fleet.targetSystemId or fleet.route[#fleet.route]
            local destName = galaxy and galaxy.systems[destId] and galaxy.systems[destId].name or ("System " .. tostring(destId))
            statusTxt = string.format("IN TRANSIT -> %s (%d jump%s)  ·  %s",
                destName, #fleet.route, #fleet.route == 1 and "" or "s", fleet.order:upper())
        else
            statusTxt = string.format("Stationed in %s  ·  Order: %s", locName, fleet.order:upper())
        end

        local power = PlayerArmy.fleetPower(fleet)
        local hpPct = PlayerArmy.fleetHealthPct(fleet)
        local upkeep = PlayerArmy.fleetUpkeep(fleet)

        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(24))
        Gui:beginVerticalContainer()
        txt("COMBAT POWER", F.MONO, 10, C.DIM)
        txt(tostring(power), F.HEAD, 22, C.CYAN)
        Gui:endContainer()
        Gui:beginVerticalContainer()
        txt("FLEET HULL", F.MONO, 10, C.DIM)
        txt(string.format("%d%%", hpPct), F.HEAD, 22, hpPct < 50 and C.RED or C.GREEN)
        Gui:endContainer()
        Gui:beginVerticalContainer()
        txt("SHIPS", F.MONO, 10, C.DIM)
        txt(string.format("%d / %d", #fleet.ships, PlayerArmy.MAX_SHIPS_PER_FLEET), F.HEAD, 22, C.TEXT)
        Gui:endContainer()
        Gui:beginVerticalContainer()
        txt("UPKEEP", F.MONO, 10, C.DIM)
        txt(StationFrame.credits(upkeep) .. "/hr", F.HEAD, 22, C.AMBER)
        Gui:endContainer()
        Gui:endContainer()

        txt(statusTxt, F.MONO, 12, inTransit and C.AMBER or C.CYAN)
        if fleet.lastReport then
            txt("Last report: " .. fleet.lastReport, F.BODY, 13, C.SUB)
        end

        -- Fleet actions: Repair, Hold, Disband
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(10))
        local repCost = PlayerArmy.repairCost(fleet)
        if repCost > 0 then
            local canRep = (not inTransit) and PlayerWallet.balance >= repCost
            if button(string.format("REPAIR FLEET (%s)", StationFrame.credits(repCost)), {
                    height = 30, size = 11, pad = 12,
                    kind = canRep and "primary" or nil,
                    enabled = canRep,
                }) then
                local ok, err = PlayerArmy:repairFleet(fleet.id)
                notify(ok and (fleet.name .. " repaired to 100% hull.") or ("Repair failed: " .. tostring(err)), ok)
            end
        end
        if fleet.order ~= "idle" and not inTransit then
            if button("HOLD / IDLE", { height = 30, size = 11, pad = 12 }) then
                fleet.order = "idle"
                fleet.lastReport = "Holding position in " .. locName
            end
        end
        if button("DISBAND FLEET", { height = 30, size = 11, pad = 12 }) then
            local name = fleet.name
            PlayerArmy:disbandFleet(fleet.id)
            if g.syncArmyShips then g:syncArmyShips() end
            notify(name .. " disbanded.", true)
        end
        Gui:endContainer()

        txt("Tip: Open Galaxy Map (M) and right-click any star system to dispatch " .. fleet.name .. " (Garrison / Patrol / Raid / Invade).",
            F.BODY, 12, C.DIM)
        Gui:endContainer()

        rule()
        StationFrame.columns({
            { mainW - 40 - 110 - 110 - 90, "WARSHIP" },
            { 110, "POWER", RIGHT },
            { 110, "HULL", RIGHT },
            { 90, "UPKEEP", RIGHT },
        })
        local rH = 48
        local vis = math.max(3, math.floor((H - 360) / (rH + 1)))
        local first, last = StationFrame.list("armyShips", #fleet.ships, vis, rH + 1)
        for i = first, last do
            local s = fleet.ships[i]
            local sPct = math.floor(100 * math.max(0, s.hp) / math.max(1, s.maxHp) + 0.5)
            StationFrame.row(rH, false, 16, 8)
            StationFrame.twoLine(mainW - 40 - 110 - 110 - 90, s.name,
                s.commissioned and "Commissioned Navy" or "Mercenary Squadron",
                s.commissioned and C.CYAN or C.TEXT, F.BODY_SEMI)
            cell(110, tostring(s.power), F.MONO, 13, C.CYAN, RIGHT)
            cell(110, string.format("%d%%", sPct), F.MONO, 13, sPct < 45 and C.RED or C.GREEN, RIGHT)
            cell(90, StationFrame.credits(s.upkeep) .. "/h", F.MONO, 11, C.DIM, RIGHT)
            StationFrame.endRow()
        end
        StationFrame.endList()
        StationFrame.more(#fleet.ships, last, 16)
        StationFrame.endPanel()
    end

    -- RIGHT PANEL: RECRUIT MERCENARIES + COMMISSION HULLS FROM STORAGE
    StationFrame.panel(sideW, H)
    StationFrame.titleBar("BUILD YOUR ARMY", "Mercenaries & Commissioned Hulls")

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(16), px(12))
    Gui:setSpacing(px(8))
    StationFrame.label("Recruit mercenary squadrons", C.AMBER)
    Gui:endContainer()

    for _, cKey in ipairs(PlayerArmy.SQUADRON_ORDER) do
        local spec = PlayerArmy.SQUADRONS[cKey]
        local canHire = PlayerWallet.balance >= spec.cost
        StationFrame.row(58, false, 16, 10)
        StationFrame.twoLine(sideW - 32 - 20 - 72 - 80 - 8, spec.name,
            string.format("Pwr %d  ·  %s/hr upkeep", spec.power, StationFrame.credits(spec.upkeep)),
            C.TEXT, F.BODY_SEMI)
        cell(72, StationFrame.credits(spec.cost), F.MONO, 12, canHire and C.AMBER or C.DIM, RIGHT)
        if button("RECRUIT", { width = 80, pad = 8, height = 28, size = 11, kind = canHire and "primary" or nil, enabled = canHire }) then
            local ok, err = PlayerArmy:recruitSquadron(fleet and fleet.id or nil, cKey, sysId)
            if ok and g.syncArmyShips then g:syncArmyShips() end
            notify(ok and (spec.name .. " joined your fleet!") or ("Cannot recruit: " .. tostring(err)), ok, ok and "trade_buy" or nil)
        end
        StationFrame.endRow()
    end

    rule()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(16), px(12))
    Gui:setSpacing(px(4))
    StationFrame.label("Commission hulls from storage (low upkeep)", C.CYAN)
    Gui:endContainer()

    local storedHulls = {}
    if hangar then
        for _, hull in ipairs(Hulls:getAll()) do
            local qty = hull.itemId and hangar:count(hull.itemId) or 0
            if qty > 0 then
                storedHulls[#storedHulls + 1] = { hull = hull, qty = qty }
            end
        end
    end
    if #storedHulls == 0 then
        Gui:beginHorizontalContainer()
        Gui:setPadding(px(16), px(12))
        StationFrame.para(sideW - 32,
            "No spare ship hulls in storage here. Craft hulls at a Drydock or buy them on the Market to commission low-upkeep Navy warships.",
            12, C.DIM)
        Gui:endContainer()
    else
        local visH = math.max(2, math.floor((H - 390) / 56))
        local firstH, lastH = StationFrame.list("armyHulls", #storedHulls, visH, 56)
        for i = firstH, lastH do
            local entry = storedHulls[i]
            local hull = entry.hull
            local item = hull.itemId and Items:getDefinition(hull.itemId)
            local basePrice = (item and item.startEquilibriumPrice) or 12000
            local crewFee = math.max(1500, math.floor(basePrice * 0.15 + 0.5))
            local canCom = PlayerWallet.balance >= crewFee
            StationFrame.row(54, false, 16, 10)
            StationFrame.twoLine(sideW - 216, string.format("%s  (x%d)", hull.name, entry.qty),
                string.format("Class %s  ·  Crew fee %s", hull.class or "S", StationFrame.credits(crewFee)),
                C.CYAN, F.BODY_SEMI)
            if button("COMMISSION", { width = 104, height = 28, size = 11, kind = canCom and "primary" or nil, enabled = canCom }) then
                local ok, err = PlayerArmy:commissionHull(fleet and fleet.id or nil, hull, hangar, sysId)
                if ok and g.syncArmyShips then g:syncArmyShips() end
                notify(ok and (hull.name .. " commissioned into your fleet!") or ("Cannot commission: " .. tostring(err)), ok)
            end
            StationFrame.endRow()
        end
        StationFrame.endList()
    end
    StationFrame.endPanel()
end

---@param _station Entity
---@param W number
---@param H number
local function factions(_station, W, H)
    if uiState.mode == "empire" then
        renderEmpire(W, H)
        return
    elseif uiState.mode == "army" then
        renderArmy(W, H)
        return
    end

    local dock = game().docked
    local faction = dock and dock.faction or ""
    local gear = FactionRanks.gear(faction)
    local key = stationKey()
    local hangar = key and PlayerFactories:hangar(key)
    local sideW = 460
    local mainW = W - sideW - 24
    local rank = FactionRanks:rankOf(faction)
    local given = FactionRanks.awarded[faction] or 0

    StationFrame.panel(mainW, H)
    local line = FactionRanks.lineOf(faction)
    StationFrame.titleBar(Factions.name(faction),
        line and (line:sub(1, 1):upper() .. line:sub(2) .. " gear") or nil,
        modeSwitcher)
    -- (top: the gear table follows right under it)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(14))
    Gui:setSpacing(px(12))
    if #gear == 0 then
        txt("Nothing to offer.", F.BODY, 15, C.DIM)
        Gui:endContainer()
        StationFrame.endPanel()
    else
        local _, share = progress(faction)
        rankLine(mainW - 40, faction, rank, 17, factionColor(faction))
        StationFrame.bar(mainW - 40, 8, share, factionColor(faction))
        txt("Earn merit with their contracts, and by cashing bounty vouchers at their stations.", F.BODY, 13, C.DIM)
        Gui:endContainer()

        StationFrame.columns({ { 70, "RANK" }, { mainW - 40 - 70 - 140 - 130 - 48, "FITTING" },
            { 140, "PRICE", RIGHT }, { 130, "" } })
        for _, f in ipairs(gear) do
            local need = f.rank or 1
            StationFrame.row(64, false, 20, 16)
            cell(70, tostring(need), F.MONO, 16, rank >= need and C.TEXT or C.DIM)
            StationFrame.itemTwoLine(mainW - 40 - 70 - 140 - 130 - 48, f.itemId, f.description or "", 40)
            local can, why = FactionRanks:canBuy(faction, f)
            if rank < need then
                -- Locked: what it will cost, and the rank it needs
                cell(140, StationFrame.credits(FactionRanks.price(f)), F.MONO, 14, C.DIM, RIGHT)
                cell(130, FactionRanks:title(faction, need) or "", F.BODY_SEMI, 13, C.DIM, RIGHT)
            else
                local price = FactionRanks.price(f)
                cell(140, StationFrame.credits(price), F.MONO, 14, can and C.AMBER or C.DIM, RIGHT)
                if need > given then
                    cell(130, "Owed", F.BODY_SEMI, 13, C.GREEN, RIGHT)
                elseif button("BUY", { width = 130, height = 30, size = 12, enabled = can and hangar ~= nil }) then
                    local ok, reason = FactionRanks:buy(faction, f, hangar)
                    notify(ok and string.format("%s bought: in your storage here.", f.displayName)
                        or ("Cannot buy it: " .. (reason or "no")), ok, ok and "trade_buy" or nil)
                end
            end
            StationFrame.endRow()
            if rank >= need and not can and why then
                txt("  " .. why, F.BODY, 12, C.RED)
            end
        end
        StationFrame.endPanel()
    end

    -- Every realm and clan
    StationFrame.panel(sideW, H)
    StationFrame.titleBar("YOUR RANKS")
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(px(20), px(14))
    Gui:setSpacing(px(14))
    for _, polity in ipairs(Factions.polities().list) do
        if not polity.isPlayer then
            local r = FactionRanks:rankOf(polity.id)
            local _, share = progress(polity.id)
            Gui:beginVerticalContainer()
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
            Gui:setSpacing(px(4))
            txt(polity.name, F.BODY_SEMI, 15, factionColor(polity.id))
            rankLine(sideW - 40, polity.id, r, 13, C.SUB)
            StationFrame.bar(sideW - 40, 6, share, factionColor(polity.id))
            Gui:endContainer()
        end
    end
    Gui:endContainer()
    StationFrame.endPanel()
end

return factions
