local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local Factions = require("Modules.NPC.Factions")
local FactionRanks = require("Modules.NPC.FactionRanks")
local Polities = require("Modules.NPC.Polities")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local PlayerFactories = S.PlayerFactories
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell, rule = StationFrame.px, StationFrame.txt, StationFrame.cell, StationFrame.rule
local button = StationFrame.button
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify = S.game, S.stationKey, S.notify

------------------------------------------------------------------------------
-- FACTIONS & SOVEREIGNTY
--
-- Mode 1 ("galaxy"): Local faction gear & merit on the left; all galaxy
--   polity standings on the right.
-- Mode 2 ("empire"): Player-founded faction wizard (before founding) or
--   sovereignty command (Economic Takeover, Military Siege, Fortification,
--   and Controlled Systems ledger).
------------------------------------------------------------------------------

local uiState = {
    mode = "galaxy", ---@type "galaxy"|"empire"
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

local function modeSwitcher()
    if button("GALAXY FACTIONS", {
            height = 28, size = 12, pad = 10,
            kind = uiState.mode ~= "empire" and "primary" or nil,
        }) then
        uiState.mode = "galaxy"
    end
    local empireLbl = PlayerFaction.founded and ("YOUR FACTION (" .. PlayerFaction.tag .. ")") or "YOUR FACTION"
    if button(empireLbl, {
            height = 28, size = 12, pad = 10,
            kind = uiState.mode == "empire" and "primary" or nil,
        }) then
        uiState.mode = "empire"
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
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:beginVerticalContainer()
        Gui:setSpacing(px(6))
        txt("FACTION NAME", F.MONO, 11, C.DIM)
        S.textField("factionName", uiState.draftName, 280, function(typed)
            uiState.draftName = typed
        end):render()
        Gui:endContainer()
        Gui:beginVerticalContainer()
        Gui:setSpacing(px(6))
        txt("TAG (2-4 CHARS)", F.MONO, 11, C.DIM)
        S.textField("factionTag", uiState.draftTag, 110, function(typed)
            uiState.draftTag = typed:upper():sub(1, 4)
        end):render()
        Gui:endContainer()
        Gui:endContainer()

        -- Territory color picker
        Gui:beginVerticalContainer()
        Gui:setSpacing(px(8))
        txt("TERRITORY COLOR (GALAXY MAP)", F.MONO, 11, C.DIM)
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
        Gui:setSpacing(px(6))
        txt("CHARTER REQUIREMENTS", F.MONO, 11, C.DIM)
        txt(string.format("%s  Deploy at least 1 player outpost (%d deployed)",
            hasOutpost and "[OK]" or "[  ]", #outposts), F.MONO, 13, hasOutpost and C.GREEN or C.AMBER)
        txt(string.format("%s  Charter fee: %s (wallet: %s)",
            hasCredits and "[OK]" or "[  ]",
            StationFrame.credits(PlayerFaction.CHARTER_COST),
            StationFrame.credits(PlayerWallet.balance)), F.MONO, 13, hasCredits and C.GREEN or C.AMBER)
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

---@param _station Entity
---@param W number
---@param H number
local function factions(_station, W, H)
    if uiState.mode == "empire" then
        renderEmpire(W, H)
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
