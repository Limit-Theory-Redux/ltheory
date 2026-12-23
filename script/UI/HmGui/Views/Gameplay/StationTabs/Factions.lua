local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local E = require("UI.HmGui.Styles.EdgeStyle")
local Factions = require("Modules.NPC.Factions")
local FactionRanks = require("Modules.NPC.FactionRanks")
local Polities = require("Modules.NPC.Polities")
local Reputation = require("Modules.NPC.Reputation")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local PlayerArmy = require("Modules.NPC.PlayerArmy")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Gatefire = require("Modules.Navigation.Managers.Gatefire")
local Navigators = require("Modules.Navigation.Managers.Navigators")
local Hulls = require("Shared.Registries.Hulls")
local Items = require("Shared.Registries.Items")
local Copy = require("Shared.Copy")
local PlayerFactories = S.PlayerFactories
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell, rule = StationFrame.px, StationFrame.txt, StationFrame.cell, StationFrame.rule
local button, grouped = StationFrame.button, StationFrame.grouped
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
    draftColor = 1,
    draftPath = "lawful", ---@type "lawful"|"pirate"
}

---@return string
local function cycleMapKey()
    if not rawget(_G, "Button") and not package.loaded["Input.ControlsHelp"] then
        return "M"
    end
    local ControlsHelp = require("Input.ControlsHelp")
    local GeneralActions = require("Input.ActionBindings.GeneralActions")
    return ControlsHelp.keyOf(GeneralActions.CycleMapMode) or "M"
end

---@class (exact) InfluenceLedgerEntry
---@field why string
---@field v number

---@class (exact) InfluenceRow
---@field id integer
---@field mine number
---@field held boolean

---@class (exact) InfluenceSystemDisplay
---@field shares { id: string, share: number }[]
---@field sharesText string
---@field ledgerText string
---@field latelyText string

local INFLUENCE_REFRESH_INTERVAL = 0.25

local influenceCache = {
    valid = false,
    ---@type number|nil
    refreshedAt = nil,
    ---@type table<integer, SystemHold>|nil
    holdRef = nil,
    ---@type integer|nil
    rounds = nil,
    founded = false,
    ---@type InfluenceRow[]
    list = {},
    ---@type table<integer, InfluenceSystemDisplay>
    bySystem = {},
}

local function invalidateInfluenceCache()
    influenceCache.valid = false
end

---@param a InfluenceLedgerEntry
---@param b InfluenceLedgerEntry
---@return boolean
local function compareLedgerEntry(a, b)
    if a.v ~= b.v then return a.v > b.v end
    return a.why < b.why
end

---@param a InfluenceRow
---@param b InfluenceRow
---@return boolean
local function compareInfluenceRow(a, b)
    if a.held ~= b.held then return a.held end
    if a.mine ~= b.mine then return a.mine > b.mine end
    return a.id < b.id
end

---@param systemId integer
---@return string
local function formatLedgerText(systemId)
    local l = Polities.ledger and Polities.ledger[systemId]
    if not l then return "nothing lately: your share fades" end
    ---@type InfluenceLedgerEntry[]
    local list = {}
    for why, v in pairs(l) do
        if v >= 0.001 then list[#list + 1] = { why = why, v = v } end
    end
    if #list == 0 then return "nothing lately: your share fades" end
    table.sort(list, compareLedgerEntry)
    ---@type string[]
    local parts = {}
    local limit = math.min(#list, 3)
    for i = 1, limit do
        local e = list[i]
        parts[i] = string.format("%s +%.1f%%", e.why, e.v * 100)
    end
    return table.concat(parts, "  ·  ")
end

---@param now number
local function ensureInfluenceCache(now)
    if influenceCache.valid
        and influenceCache.refreshedAt ~= nil
        and now >= influenceCache.refreshedAt
        and (now - influenceCache.refreshedAt) < INFLUENCE_REFRESH_INTERVAL
        and influenceCache.holdRef == Polities.hold
        and influenceCache.rounds == Polities.rounds
        and influenceCache.founded == PlayerFaction.founded
    then
        return
    end
    ---@type InfluenceRow[]
    local list = {}
    for id in pairs(Polities.hold) do
        local mine = Polities:shareOf(id, Polities.PLAYER)
        local held = PlayerFaction:ownsSystem(id)
        if mine >= 0.005 or held then
            list[#list + 1] = { id = id, mine = mine, held = held }
        end
    end
    table.sort(list, compareInfluenceRow)
    influenceCache.valid = true
    influenceCache.refreshedAt = now
    influenceCache.holdRef = Polities.hold
    influenceCache.rounds = Polities.rounds
    influenceCache.founded = PlayerFaction.founded
    influenceCache.list = list
    influenceCache.bySystem = {}
end

---@param systemId integer
---@param now number
---@return InfluenceSystemDisplay
local function getSystemDisplay(systemId, now)
    ensureInfluenceCache(now)
    local cached = influenceCache.bySystem[systemId]
    if cached then return cached end
    local ledger = formatLedgerText(systemId)
    ---@type InfluenceSystemDisplay
    local entry = {
        shares = Polities:sharesOf(systemId),
        sharesText = Polities:sharesLine(systemId, 3),
        ledgerText = ledger,
        latelyText = "Lately: " .. ledger,
    }
    influenceCache.bySystem[systemId] = entry
    return entry
end

---@param faction string
---@return Color
local function factionColor(faction)
    local r, g, b = Factions.color(faction)
    return E.rgb({ r, g, b }, 1)
end

---@param rgb number[]
---@return Color
local function rgbColor(rgb)
    return E.rgb(rgb, 1)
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
    Gui:setBackgroundColor(E.alpha(E.color.white, focus and 0.08 or (hover and 0.07 or 0.045)))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(focus and C.ACCENT or (hover and C.ACCENT_HI or C.DASH))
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
    Gui:setBorderColor(met and C.ACCENT or C.DASH)
    if met then
        Gui:beginStackContainer()
        Gui:setFixedSize(px(8), px(8))
        Gui:setBackgroundColor(C.ACCENT)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
    end
    Gui:endContainer()
    txt(text, F.BODY, 14, met and C.TEXT or C.SUB)
    if note then txt(note, F.BODY, 13, C.DIM) end
    Gui:endContainer()
end

--- A faction's standing: how it feels about the player, whether a grudge
--- is cooling, and reparations to pay when it is hostile.
---@param faction string
local function standingLine(faction)
    local value = Reputation:get(faction)
    local hostile = Reputation:isHostile(faction)
    local held = PlayerFaction:heldGrudge(faction)
    local note = ""
    if held and hostile then
        note = "  at war with your Black Flag"
    elseif Reputation:cooling(faction) then
        note = "  cooling"
    elseif value < Reputation:baseline(faction) then
        note = "  still angry"
    end
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
    Gui:setSpacing(px(10))
    local word = Reputation:describe(faction)
    txt(string.format("%s %+.2f", word:sub(1, 1):upper() .. word:sub(2), value), F.BODY, 13,
        hostile and C.WARN or (Reputation:isFriendly(faction) and C.GAIN or C.SUB))
    if note ~= "" then txt(note, F.BODY, 12, C.DIM) end
    local cost = Reputation:reparations(faction)
    if cost and not held then
        if button("REPARATIONS " .. StationFrame.credits(cost), {
                height = 26, size = StationFrame.type.caption, pad = 10 }) then
            if PlayerWallet:remove(cost, "Reparations (" .. Factions.name(faction) .. ")") then
                Reputation:payReparations(faction)
                notify(string.format("Reparations paid: %s is no longer hostile.", Factions.name(faction)), true,
                    "trade_buy")
            else
                notify("Cannot pay: not enough credits.", false)
            end
        end
    end
    Gui:endContainer()
end

--- Bilateral diplomacy controls for an NPC polity row: shows war exhaustion,
--- current stance with the player's founded faction, and Truce / Pact / War buttons.
---@param polityId string
local function diplomacyLine(polityId)
    local exPct = math.floor(Polities:exhaustionOf(polityId) * 100 + 0.5)
    local st = PlayerFaction:diplomacyStatus(polityId)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
    Gui:setSpacing(px(8))
    if st then
        local stLabel = st.stance:upper()
        if st.stance == "truce" and st.truceRemaining > 0 then
            stLabel = string.format("TRUCE (%s)", StationFrame.plural(st.truceRemaining, "round"))
        end
        local stCol = (st.stance == "war" and C.WARN)
            or ((st.stance == "pact" or st.stance == "alliance") and C.GAIN)
            or (st.stance == "truce" and C.ACCENT)
            or C.SUB
        txt(stLabel, F.BODY_SEMI, StationFrame.type.label, stCol)
        txt(string.format("·  Exhaustion %d%%", exPct), F.BODY, StationFrame.type.caption, C.DIM)
        if st.canTruce then
            local afford = PlayerWallet.balance >= st.truceCost
            if button("TRUCE " .. StationFrame.credits(st.truceCost), {
                    height = 26, size = StationFrame.type.caption, pad = 8, enabled = afford }) then
                local ok, err = PlayerFaction:signTruce(polityId)
                if ok then invalidateInfluenceCache() end
                notify(ok and string.format("Signed a timed truce with %s.", Factions.name(polityId))
                    or StationFrame.failureText("Cannot sign truce", err), ok, ok and "trade_buy" or nil)
            end
        end
        if st.canPact then
            local afford = PlayerWallet.balance >= st.pactCost
            if button("PACT " .. StationFrame.credits(st.pactCost), {
                    height = 26, size = StationFrame.type.caption, pad = 8, kind = afford and "primary" or nil, enabled = afford }) then
                local ok, err = PlayerFaction:signPact(polityId)
                if ok then invalidateInfluenceCache() end
                notify(ok and string.format("Signed a trade pact with %s.", Factions.name(polityId))
                    or StationFrame.failureText("Cannot sign pact", err), ok, ok and "trade_buy" or nil)
            end
        end
        if st.canDeclareWar then
            if button("WAR", { height = 26, size = StationFrame.type.caption, pad = 8, kind = "danger", hold = true, popupHold = true }) then
                local ok, err = PlayerFaction:declareWar(polityId)
                if ok then invalidateInfluenceCache() end
                notify(ok and string.format("Declared war on %s!", Factions.name(polityId))
                    or StationFrame.failureText("Cannot declare war", err), ok)
            end
        end
    else
        txt(string.format("War exhaustion %d%%", exPct), F.BODY, StationFrame.type.caption, C.DIM)
    end
    Gui:endContainer()
end

local function modeSwitcher()
    if button("FACTIONS", {
            height = 28, size = 12, pad = 10,
            kind = uiState.mode == "galaxy" and "primary" or nil,
        }) then
        uiState.mode = "galaxy"
    end
    local empireLbl = "YOUR FACTION"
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

--- A system's shares as one bar of segments in each holder's colour.
---@param width number
---@param height number
---@param systemId integer
---@param now number|nil
local function sharesBar(width, height, systemId, now)
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(px(width), px(height))
    Gui:setSpacing(0)
    ---@type number
    local used = 0
    local list = getSystemDisplay(systemId, now or (game().simTime or 0)).shares
    local n = #list
    for i = 1, n do
        local s = list[i]
        local w = i == n and (width - used) or math.floor(width * s.share + 0.5)
        if w > 0 then
            local _, col = Polities:holderName(s.id)
            Gui:beginStackContainer()
            Gui:setFixedSize(px(w), px(height))
            Gui:setBackgroundColor(E.rgb(col, s.id == Polities.PLAYER and 1 or 0.7))
            Gui:endContainer()
            used = used + w
        end
    end
    Gui:endContainer()
end

--- The systems where the player holds a share (held ones first), each with
--- its shares, and CLAIM or COURSE.
---@param width number
---@param height number
---@param here integer
local function influenceList(width, height, here)
    local g = game()
    local galaxy = g.galaxy
    local now = g.simTime or 0
    ensureInfluenceCache(now)
    local list = influenceCache.list
    local rowH = 78
    local vis = math.max(3, math.floor((height - 120) / (rowH + 1)))
    local first, last = StationFrame.list("influence", #list, vis, rowH + 1)
    if #list == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(px(20), px(18))
        Gui:setSpacing(px(8))
        StationFrame.para(width - 40,
            "Contracts, trade, bounties, charting and your outposts all win you a share of a system. "
            .. "Lead its contest and its council will take your charter.", 13, C.SUB)
        Gui:endContainer()
    end
    for i = first, last do
        local e = list[i]
        local sys = galaxy and galaxy.systems[e.id]
        local name = sys and sys.name or ("System " .. e.id)
        local held = e.held
        local display = getSystemDisplay(e.id, now)
        StationFrame.row(rowH, e.id == here, 16, 10)
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(px(width - 160))
        Gui:setSpacing(px(5))
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(8))
        txt(name, F.BODY_SEMI, 14, held and rgbColor(PlayerFaction:color()) or C.TEXT)
        if held then txt("HELD", F.BODY_SEMI, StationFrame.type.label, C.GAIN) end
        if e.id == here then txt("HERE", F.BODY_SEMI, StationFrame.type.label, C.VALUE) end
        Gui:endContainer()
        sharesBar(width - 170, 6, e.id, now)
        txt(display.sharesText, F.BODY, 12, C.SUB)
        txt(display.ledgerText, F.BODY, StationFrame.type.caption, C.DIM)
        Gui:endContainer()
        local can = PlayerFaction:canClaim(e.id)
        if can then
            local cost = PlayerFaction:claimCost(e.id)
            if button("CLAIM " .. StationFrame.credits(cost), { width = 128, height = 30, size = StationFrame.type.caption, pad = 6,
                    kind = "primary", enabled = PlayerWallet.balance >= cost }) then
                game():confirmStandingCost("Claiming " .. name, PlayerFaction:claimStanding(e.id), function()
                    local ok, err = PlayerFaction:claim(e.id)
                    if ok then invalidateInfluenceCache() end
                    notify(ok and (name .. " joins " .. PlayerFaction.name .. "!") or StationFrame.failureText("Cannot claim", err), ok)
                end)
            end
        elseif e.id ~= here and galaxy then
            if button("COURSE", { width = 128, height = 30, size = StationFrame.type.caption }) then
                local route = Gatefire.route(galaxy, here, e.id, g:playerHullClass(), Navigators.licensed())
                if route and #route > 0 then
                    g:setCourse(route)
                    notify("Course plotted to " .. name, true)
                end
            end
        end
        StationFrame.endRow()
    end
    StationFrame.endList()
    StationFrame.more(#list, last, 16)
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
        StationFrame.titleBar("FOUND YOUR FACTION", "a realm or a clan of your own", modeSwitcher)
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setPadding(px(24), px(20))
        Gui:setSpacing(px(16))

        -- The path: a realm's charter or the Black Flag
        local pirate = uiState.draftPath == "pirate"
        Gui:beginHorizontalContainer()
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(10))
        if button("LAWFUL CHARTER", { width = 170, height = 34, size = 12, kind = not pirate and "on" or nil }) then
            uiState.draftPath = "lawful"
        end
        if button("BLACK FLAG", { width = 170, height = 34, size = 12, kind = pirate and "on" or nil }) then
            uiState.draftPath = "pirate"
        end
        StationFrame.gap(14, 1)
        -- The path's own ladder: infamy for the Black Flag, renown for a charter
        local ladder = pirate and require("Modules.NPC.Infamy") or require("Modules.NPC.Renown")
        local rank, nextRank = ladder:rank()
        StationFrame.label(pirate and "Infamy" or "Renown")
        txt(rank.name, F.BODY_SEMI, 14, pirate and C.WARN or C.ACCENT)
        txt(string.format("%s%s", grouped(math.floor(ladder.points)),
            nextRank and string.format(" of %s", grouped(nextRank.at)) or ""), F.BODY, 13, C.DIM)
        Gui:endContainer()
        StationFrame.para(mainW - 2 * StationFrame.BODY_PAD, pirate
            and ("A clan of your own. Systems fall to fear: every ship you shoot down and every cargo you take "
                .. "moves them your way, and claimed ones go lawless under your colors, their raiders yours. "
                .. "Every realm turns hostile the day you raise it; their patrols press your systems and the "
                .. "rival clans raid them. Your stations pay you tribute.")
            or ("A realm of your own. Systems are won by influence (contracts, trade, relief, stakes) or by "
                .. "siege, and pay you tariffs; the clans next door raid them."),
            14, C.SUB)

        rule()

        -- The name: what the galaxy calls the faction, its ships and its holdings
        editField("factionName", "Faction name", uiState.draftName, 420, function(typed)
            uiState.draftName = typed
        end)

        -- Territory color picker
        Gui:beginVerticalContainer()
        Gui:setSpacing(px(8))
        StationFrame.label("Territory color")
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(8))
        for idx, swatch in ipairs(PlayerFaction.COLORS) do
            local sel = (uiState.draftColor == idx)
            if button(swatch.name:upper(), {
                    height = 30, size = StationFrame.type.caption, pad = 12,
                    kind = sel and "primary" or nil,
                }) then
                uiState.draftColor = idx
            end
        end
        Gui:endContainer()
        Gui:endContainer()

        rule()

        -- Requirements
        local canFound = true
        Gui:beginVerticalContainer()
        Gui:setSpacing(px(10))
        StationFrame.label(pirate and "To raise the Black Flag" or "Charter requirements")
        for _, r in ipairs(PlayerFaction:requirements(uiState.draftPath)) do
            checkLine(r.met, r.text, r.note)
            canFound = canFound and r.met
        end
        Gui:endContainer()

        local cost = pirate and PlayerFaction.BLACK_FLAG_COST or PlayerFaction:charterCost()
        if button(string.format("%s  (%s)", pirate and "RAISE THE BLACK FLAG" or "FOUND FACTION",
                StationFrame.credits(cost)), {
                width = 340, height = 40, size = 14,
                kind = canFound and "primary" or nil,
                enabled = canFound,
            }) then
            local path = uiState.draftPath
            game():confirmStandingCost(pirate and "Raising the Black Flag" or "Founding your faction",
                PlayerFaction:foundStanding(path), function()
                    local ok, err = PlayerFaction:found(uiState.draftName, uiState.draftColor, sysId, path)
                    if ok then invalidateInfluenceCache() end
                    notify(ok and string.format(pirate and "%s flies the Black Flag. The realms will hunt you."
                        or "%s founded! Territory claimed on the galaxy map.",
                        PlayerFaction.name) or StationFrame.failureText("Cannot found", err), ok)
                end)
        end

        Gui:endContainer()
        StationFrame.endPanel()

        -- RIGHT PANEL: YOUR GOODWILL (influence before founding)
        StationFrame.panel(sideW, H)
        StationFrame.titleBar("GOODWILL", "Claimable once founded")
        influenceList(sideW, H, sysId)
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
    StationFrame.titleBar(PlayerFaction.name,
        string.format("%d system%s held", #owned, #owned == 1 and "" or "s"), modeSwitcher)

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(24), px(18))
    Gui:setSpacing(px(16))

    -- Empire figures: a grid of tiles, three to a row, in line
    local pirateFaction = PlayerFaction:isPirate()
    ---@type { [1]: string, [2]: string, [3]?: Color|nil }[]
    local figures = {
        { "Systems held", tostring(#owned), fCol },
        { pirateFaction and "Tribute" or "Tariff income", StationFrame.creditsPerHour(PlayerFaction:totalTariffPerHour()),
            C.GAIN },
        { pirateFaction and "Lifetime tribute" or "Lifetime tariffs", StationFrame.credits(PlayerFaction.totalTaxEarned or 0),
            C.TEXT },
    }
    -- A Black Flag's own: hideouts taken, plunder brought home, the price on its head
    if pirateFaction then
        local PirateLord = require("Modules.NPC.PirateLord")
        figures[4] = { "Hideouts held", tostring(#PirateLord:dens()), fCol }
        figures[5] = { "Plunder brought home", StationFrame.credits(math.floor(PirateLord.plunderTotal)), C.ACCENT }
        figures[6] = { "Bounty on your head", StationFrame.credits(PirateLord:bounty()), C.WARN }
    end
    StationFrame.tiles(mainW - 2 * StationFrame.BODY_PAD, figures, 3)

    rule()

    -- Current system: its contest
    StationFrame.label("Current system: " .. sysName)
    local ownerLabel = ownerHere and ownerHere.name or "Unclaimed"
    local ownerCol = ownerHere and rgbColor(ownerHere.color) or C.DIM
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(12))
    txt("Held by", F.BODY, 14, C.SUB)
    txt(string.format("%s (%d%%)", ownerLabel, math.floor(ctrlHere * 100 + 0.5)), F.BODY_SEMI, 14, ownerCol)
    txt(string.format("your share %d%%", math.floor(Polities:shareOf(sysId, Polities.PLAYER) * 100 + 0.5)),
        F.BODY_SEMI, 14, fCol)
    Gui:endContainer()
    local now = g.simTime or 0
    local hereDisplay = getSystemDisplay(sysId, now)
    sharesBar(mainW - 48, 10, sysId, now)
    txt(hereDisplay.sharesText, F.BODY, 13, C.SUB)
    txt(hereDisplay.latelyText, F.BODY, 12, C.DIM)
    txt(string.format("Your presence here: %d outpost%s  ·  %d combat garrison%s",
        outpostsHere, outpostsHere == 1 and "" or "s",
        garrisonHere, garrisonHere == 1 and "" or "s"), F.BODY, 13, C.SUB)
    local SovereignResearch = require("Modules.NPC.SovereignResearch")
    txt(SovereignResearch.hubKey
        and string.format("Research: gear rank %d of 4, and doctrines, refits and patterns, at %s "
            .. "(the Research tab at your stations).", SovereignResearch.rank, SovereignResearch.hubLabel or "your hub")
        or "Research: make one of your stations a research hub (its Research tab).",
        F.BODY, 13, C.ACCENT)
    -- A scanner array here (once researched)
    if SovereignResearch:has("scanner_arrays") and PlayerFaction:ownsSystem(sysId) then
        if SovereignResearch:hasArray(sysId) then
            txt("Scanner array posted here: raids on this system bite half as hard, and you hear of each.",
                F.BODY, 13, C.GAIN)
        else
            local cost = SovereignResearch.arrayCost()
            local key = stationKey()
            local hangar = key and PlayerFactories:hangar(key) or nil
            ---@type string[]
            local parts = {}
            for _, e in ipairs(cost.items) do parts[#parts + 1] = string.format("%d %s", e[2], e[1]) end
            if button(string.format("POST SCANNER ARRAY  (%s)", StationFrame.credits(cost.credits)),
                    { width = 360, height = 34, size = 12 }) then
                local ok, why = SovereignResearch:postArray(sysId, hangar)
                notify(ok and string.format("Scanner array posted in %s.", sysName)
                    or StationFrame.failureText("Cannot post it", why), ok, ok and "trade_buy" or nil)
            end
            txt("Also takes " .. table.concat(parts, ", ") .. " from storage here.", F.BODY, 12, C.DIM)
        end
    end

    if isYoursHere then
        local tariffHr = PlayerFaction:systemTariffPerMin(sysId) * 60
        txt(string.format(PlayerFaction:isPirate() and "Tribute here: %s" or "System tariff yield: %s",
            StationFrame.creditsPerHourSigned(tariffHr)), F.BODY_SEMI, 14, C.GAIN)
        local canFort = ctrlHere < 0.99 and PlayerWallet.balance >= PlayerFaction:fortifyCost()
        local gainPct = math.floor(PlayerFaction:fortifyGain() * 100 + 0.5 + 1e-9)
        if button(string.format("FORTIFY  +%d%% SHARE  (%s)", gainPct, StationFrame.credits(PlayerFaction:fortifyCost())), {
                width = 320, height = 38, size = 13,
                kind = canFort and "primary" or nil,
                enabled = canFort,
            }) then
            local ok, err, appliedGain = PlayerFaction:fortify(sysId)
            if ok then invalidateInfluenceCache() end
            local appliedPct = appliedGain and math.floor(appliedGain * 100 + 0.5 + 1e-9) or gainPct
            notify(ok and string.format("%s fortified (+%d%% share).", sysName, appliedPct)
                or StationFrame.failureText("Cannot fortify", err), ok)
        end
    else
        local canClaim, why = PlayerFaction:canClaim(sysId)
        local claimCost = canClaim and PlayerFaction:claimCost(sysId) or 0
        local siegeScheduled = (PlayerFaction.pendingSiegeSystemId == sysId)
        local siegeActive = (PlayerFaction.activeSiege and PlayerFaction.activeSiege.systemId == sysId)

        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(14))
        local affordable = canClaim and PlayerWallet.balance >= claimCost
        if button(canClaim and string.format("CLAIM SYSTEM  (%s)", StationFrame.credits(claimCost)) or "CLAIM SYSTEM", {
                width = 270, height = 40, size = 13,
                kind = affordable and "primary" or nil,
                enabled = affordable,
            }) then
            game():confirmStandingCost("Claiming " .. sysName, PlayerFaction:claimStanding(sysId), function()
                local ok, err = PlayerFaction:claim(sysId)
                if ok then invalidateInfluenceCache() end
                notify(ok and string.format("%s joins %s!", sysName, PlayerFaction.name)
                    or StationFrame.failureText("Cannot claim", err), ok)
            end)
        end

        local siegeLbl = siegeActive and "SIEGE IN PROGRESS"
            or (siegeScheduled and "SIEGE ARMED (UNDOCK)" or "LAUNCH MILITARY SIEGE")
        if button(siegeLbl, {
                width = 230, height = 40, size = 13,
                enabled = not siegeActive and not siegeScheduled,
            }) then
            game():confirmStandingCost("Laying siege to " .. sysName, PlayerFaction:siegeStanding(sysId), function()
                local ok, err = PlayerFaction:scheduleSiege(sysId)
                notify(ok and ("Military Siege armed for " .. sysName .. " — undock to engage the defense fleet!")
                    or StationFrame.failureText("Cannot siege", err), ok)
            end)
        end
        Gui:endContainer()
        if not canClaim then
            txt("Claim: " .. (why or "not yet") .. (PlayerFaction:isPirate()
                and ". Prey on the system (ships shot down, cargo taken) until your share leads."
                or ". Work the system (contracts, trade, relief) until your share leads."),
                F.BODY, 12, C.DIM)
        end
    end

    Gui:endContainer()
    StationFrame.endPanel()

    -- RIGHT PANEL: INFLUENCE (held systems first, then where you have a share)
    StationFrame.panel(sideW, H)
    StationFrame.titleBar("INFLUENCE", string.format("%d held  ·  %d claimable", #owned, #PlayerFaction:claimable()))
    influenceList(sideW, H, sysId)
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
        string.format("Upkeep %s", StationFrame.creditsPerHour(PlayerArmy:totalUpkeepPerHour())),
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
                height = 30, size = StationFrame.type.caption, pad = 10,
                kind = isSel and "primary" or nil,
            }) then
            PlayerArmy.selectedFleetId = f.id
            fleet = f
        end
    end
    if #PlayerArmy.fleets < PlayerArmy.MAX_FLEETS then
        if button("+ NEW FLEET", { height = 30, size = StationFrame.type.caption, pad = 10 }) then
            local created, err = PlayerArmy:createFleet(nil, sysId)
            if created then
                fleet = created
                notify("Created " .. created.name, true)
            else
                local msg = (err ~= nil and tostring(err) ~= "") and ("Cannot create fleet: " .. tostring(err)) or "Cannot create fleet."
                notify(msg, false)
            end
        end
    end
    Gui:endContainer()

    local mapKey = cycleMapKey()
    if not fleet then
        StationFrame.para(mainW - 40,
            string.format("No fleets assembled yet. Recruit Mercenary Squadrons or Commission crafted ship hulls on the right to form your 1st Strike Fleet, then open the Galaxy Map (%s) and right-click any star system to dispatch them!", mapKey),
            14, C.SUB)
        Gui:endContainer()
        StationFrame.endPanel()
    else
        local locName = galaxy and galaxy.systems[fleet.systemId] and galaxy.systems[fleet.systemId].name
            or ("System " .. tostring(fleet.systemId))
        local inTransit = fleet.route ~= nil and #fleet.route > 0
        ---@type string
        local statusTxt
        local orderLabel = Copy.fleetOrderLabel(fleet.order)
        if inTransit and fleet.route then
            local destId = fleet.targetSystemId or fleet.route[#fleet.route]
            local destName = galaxy and galaxy.systems[destId] and galaxy.systems[destId].name or ("System " .. tostring(destId))
            statusTxt = string.format("In transit → %s (%s)  ·  %s",
                destName, StationFrame.plural(#fleet.route, "jump"), orderLabel)
        else
            statusTxt = string.format("Stationed in %s  ·  Order: %s", locName, orderLabel)
        end

        local power = PlayerArmy.fleetPower(fleet)
        local hpPct = PlayerArmy.fleetHealthPct(fleet)
        local upkeep = PlayerArmy.fleetUpkeep(fleet)

        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(24))
        Gui:beginVerticalContainer()
        txt("COMBAT POWER", F.MONO, StationFrame.type.label, C.DIM)
        txt(tostring(power), F.HEAD, 22, C.VALUE)
        Gui:endContainer()
        Gui:beginVerticalContainer()
        txt("FLEET HULL", F.MONO, StationFrame.type.label, C.DIM)
        txt(string.format("%d%%", hpPct), F.HEAD, 22, hpPct < 50 and C.WARN or C.GAIN)
        Gui:endContainer()
        Gui:beginVerticalContainer()
        txt("SHIPS", F.MONO, StationFrame.type.label, C.DIM)
        txt(string.format("%d / %d", #fleet.ships, PlayerArmy.MAX_SHIPS_PER_FLEET), F.HEAD, 22, C.TEXT)
        Gui:endContainer()
        Gui:beginVerticalContainer()
        txt("UPKEEP", F.MONO, StationFrame.type.label, C.DIM)
        StationFrame.figureTxt(StationFrame.creditsPerHour(upkeep), F.HEAD, 22, C.VALUE)
        Gui:endContainer()
        Gui:endContainer()

        txt(statusTxt, F.MONO, 12, inTransit and C.ACCENT or C.VALUE)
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
                    height = 30, size = StationFrame.type.caption, pad = 12,
                    kind = canRep and "primary" or nil,
                    enabled = canRep,
                }) then
                local ok, err = PlayerArmy:repairFleet(fleet.id)
                local failMsg = (err ~= nil and tostring(err) ~= "") and ("Repair failed: " .. tostring(err)) or "Repair failed."
                notify(ok and (fleet.name .. " repaired to 100% hull.") or failMsg, ok)
            end
        end
        if fleet.order ~= "idle" and not inTransit then
            if button("HOLD / IDLE", { height = 30, size = StationFrame.type.caption, pad = 12 }) then
                fleet.order = "idle"
                fleet.lastReport = "Holding position in " .. locName
            end
        end
        if button("DISBAND FLEET", { height = 30, size = StationFrame.type.caption, pad = 12, kind = "danger", hold = true, popupHold = true }) then
            local name = fleet.name
            PlayerArmy:disbandFleet(fleet.id)
            if g.syncArmyShips then g:syncArmyShips() end
            notify(name .. " disbanded.", true)
        end
        Gui:endContainer()

        txt(string.format("Tip: Open Galaxy Map (%s) and right-click any star system to dispatch %s (Garrison / Patrol / Raid / Invade).",
                mapKey, fleet.name),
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
                s.commissioned and C.VALUE or C.TEXT, F.BODY_SEMI)
            cell(110, tostring(s.power), F.MONO, 13, C.VALUE, RIGHT)
            cell(110, string.format("%d%%", sPct), F.MONO, 13, sPct < 45 and C.WARN or C.GAIN, RIGHT)
            cell(90, StationFrame.creditsPerHour(s.upkeep), F.MONO, StationFrame.type.mono, C.DIM, RIGHT)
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
    StationFrame.label("Recruit mercenary squadrons", C.ACCENT)
    Gui:endContainer()

    for _, cKey in ipairs(PlayerArmy.SQUADRON_ORDER) do
        local spec = PlayerArmy.SQUADRONS[cKey]
        local canHire = PlayerWallet.balance >= spec.cost
        StationFrame.row(58, false, 16, 10)
        StationFrame.twoLine(sideW - 32 - 20 - 72 - 86 - 8, spec.name,
            string.format("Pwr %d  ·  %s upkeep", spec.power, StationFrame.creditsPerHour(spec.upkeep)),
            C.TEXT, F.BODY_SEMI)
        cell(72, StationFrame.credits(spec.cost), F.MONO, 12, canHire and C.VALUE or C.DIM, RIGHT)
        if button("RECRUIT", { width = 86, pad = 8, height = 28, size = StationFrame.type.caption, kind = canHire and "primary" or nil, enabled = canHire }) then
            local ok, err = PlayerArmy:recruitSquadron(fleet and fleet.id or nil, cKey, sysId)
            if ok and g.syncArmyShips then g:syncArmyShips() end
            local failMsg = (err ~= nil and tostring(err) ~= "") and ("Cannot recruit: " .. tostring(err)) or "Cannot recruit squadron."
            notify(ok and (spec.name .. " joined your fleet!") or failMsg, ok, ok and "trade_buy" or nil)
        end
        StationFrame.endRow()
    end

    rule()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(16), px(12))
    Gui:setSpacing(px(4))
    StationFrame.label("Commission hulls from storage (low upkeep)", C.VALUE)
    Gui:endContainer()

    ---@type { hull: HullDefinition, qty: integer }[]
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
        StationFrame.empty(sideW, "No spare hulls here",
            "Build hulls at a Hullworks or buy them on the Market, then commission them as low-upkeep Navy warships.",
            "ship")
    else
        local visH = math.max(2, math.floor((H - 390) / StationFrame.CARD))
        local firstH, lastH = StationFrame.list("armyHulls", #storedHulls, visH, StationFrame.CARD)
        for i = firstH, lastH do
            local entry = storedHulls[i]
            local hull = entry.hull
            local item = hull.itemId and Items:getDefinition(hull.itemId)
            local basePrice = (item and item.startEquilibriumPrice) or 12000
            local crewFee = math.max(1500, math.floor(basePrice * 0.15 + 0.5))
            local canCom = PlayerWallet.balance >= crewFee
            StationFrame.row(StationFrame.CARD, false, 16, 10)
            StationFrame.twoLine(sideW - 216, string.format("%s  (×%d)", hull.name, entry.qty),
                string.format("Class %s  ·  Crew fee %s", hull.class or "S", StationFrame.credits(crewFee)),
                C.VALUE, F.BODY_SEMI)
            if button("COMMISSION", { width = 112, height = 28, size = StationFrame.type.caption, kind = canCom and "primary" or nil, enabled = canCom }) then
                local ok, err = PlayerArmy:commissionHull(fleet and fleet.id or nil, hull, hangar, sysId)
                if ok and g.syncArmyShips then g:syncArmyShips() end
                local failMsg = (err ~= nil and tostring(err) ~= "") and ("Cannot commission: " .. tostring(err)) or "Cannot commission hull."
                notify(ok and (hull.name .. " commissioned into your fleet!") or failMsg, ok)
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
    local lore = Factions.lore(faction)
    StationFrame.titleBar(Factions.name(faction),
        line and (line:sub(1, 1):upper() .. line:sub(2) .. " gear") or nil,
        modeSwitcher)
    -- (top: the gear table follows right under it)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(14))
    Gui:setSpacing(px(12))
    if lore then
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setSpacing(px(6))
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(10))
        Gui:beginStackContainer()
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.EDGE)
        Gui:setBackgroundColor(E.alpha(E.color.white, 0.04))
        Gui:setPaddingEx(px(8), px(3), px(8), px(3))
        txt(lore.title:upper(), F.BODY_SEMI, StationFrame.type.label, factionColor(faction))
        Gui:endContainer()
        txt('"' .. lore.motto .. '"', F.BODY_SEMI, 13, C.TEXT)
        Gui:endContainer()
        StationFrame.para(mainW - 40, lore.ethos .. " " .. lore.origin, 13, C.SUB)
        Gui:endContainer()
        rule(C.ROW_RULE)
    end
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
                cell(140, StationFrame.credits(price), F.MONO, 14, can and C.VALUE or C.DIM, RIGHT)
                if need > given then
                    cell(130, "Owed", F.BODY_SEMI, 13, C.GAIN, RIGHT)
                elseif button("BUY", { width = 130, height = 30, size = 12, enabled = can and hangar ~= nil }) then
                    local ok, reason = FactionRanks:buy(faction, f, hangar)
                    notify(ok and string.format("%s bought: in your storage here.", f.displayName)
                        or StationFrame.failureText("Cannot buy it", reason), ok, ok and "trade_buy" or nil)
                end
            end
            StationFrame.endRow()
            if rank >= need and not can and why then
                txt("  " .. why, F.BODY, 12, C.WARN)
            end
        end
        StationFrame.endPanel()
    end

    -- Every realm and clan
    StationFrame.panel(sideW, H)
    StationFrame.titleBar("RANKS & STANDING")
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(px(20), px(14))
    Gui:setSpacing(px(14))
    for _, polity in ipairs(Factions.polities().list) do
        if not polity.isPlayer then
            local r = FactionRanks:rankOf(polity.id)
            local _, share = progress(polity.id)
            local pLore = Factions.lore(polity.id)
            Gui:beginVerticalContainer()
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
            Gui:setSpacing(px(4))
            Gui:beginHorizontalContainer()
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setSpacing(px(8))
            txt(polity.name, F.BODY_SEMI, 15, factionColor(polity.id))
            if pLore then
                txt("·  " .. pLore.title, F.BODY, 12, C.DIM)
            end
            Gui:endContainer()
            if pLore then
                StationFrame.para(sideW - 40, pLore.ethos, 12, C.DIM)
            end
            rankLine(sideW - 40, polity.id, r, 13, C.SUB)
            StationFrame.bar(sideW - 40, 6, share, factionColor(polity.id))
            standingLine(polity.id)
            diplomacyLine(polity.id)
            Gui:endContainer()
        end
    end
    local gLore = Factions.lore(Factions.Trader)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setSpacing(px(4))
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(px(8))
    txt(Factions.name(Factions.Trader), F.BODY_SEMI, 15, factionColor(Factions.Trader))
    if gLore then
        txt("·  " .. gLore.title, F.BODY, 12, C.DIM)
    end
    Gui:endContainer()
    if gLore then
        StationFrame.para(sideW - 40, gLore.ethos, 12, C.DIM)
    end
    standingLine(Factions.Trader)
    Gui:endContainer()
    Gui:endContainer()
    StationFrame.endPanel()
end

return factions
