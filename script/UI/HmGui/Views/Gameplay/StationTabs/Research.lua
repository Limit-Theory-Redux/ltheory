local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local SovereignResearch = require("Modules.NPC.SovereignResearch")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Items = require("Shared.Registries.Items")
local PlayerFactories = S.PlayerFactories
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local txt, cell = StationFrame.txt, StationFrame.cell
local button = StationFrame.button
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify = S.game, S.stationKey, S.notify

------------------------------------------------------------------------------
-- RESEARCH: the player's own faction's gear line (Modules/NPC/SovereignResearch).
-- At one of the player's stations. On the left the line, rank by rank: what
-- is researched, and building more of it at the hub. On the right, at the
-- hub, the next rank's research (its cost, the systems it needs, the time
-- left); anywhere else, making this station the hub.

---@param seconds number
---@return string
local function clock(seconds)
    seconds = math.max(0, seconds)
    return string.format("%d:%02d", math.floor(seconds / 60), math.floor(seconds % 60))
end

--- A cost's lines: the credits and each material, green when it is there.
---@param width number
---@param cost SovereignCost
---@param hangar StockComponent|nil
local function costLines(width, cost, hangar)
    StationFrame.pair(width, "Credits", StationFrame.credits(cost.credits),
        PlayerWallet:has(cost.credits) and C.GREEN or C.RED)
    for _, entry in ipairs(cost.items) do
        local def = Items:getByName(entry[1])
        local have = (def and hangar) and hangar:count(def.id) or 0
        StationFrame.pair(width, entry[1], string.format("%d / %d", math.min(have, entry[2]), entry[2]),
            have >= entry[2] and C.GREEN or C.RED)
    end
end

--- The line, rank by rank.
---@param width number
---@param height number
---@param atHub boolean
---@param hangar StockComponent|nil
local function gearPanel(width, height, atHub, hangar)
    local dock = game().docked
    local rank = SovereignResearch.rank
    StationFrame.panel(width, height)
    StationFrame.titleBar(PlayerFaction.founded and PlayerFaction.name or "Your faction", "Sovereign gear")
    StationFrame.body(10)
    StationFrame.para(width - 2 * StationFrame.BODY_PAD,
        "Your own line, researched at your hub one rank at a time. A finished rank leaves one in the "
        .. "hub's storage; the hub builds more for credits.", 13, C.DIM)
    StationFrame.endBody()
    local fitW = width - 40 - 70 - 140 - 130 - 48
    StationFrame.columns({ { 70, "RANK" }, { fitW, "FITTING" }, { 140, "BUILD", RIGHT }, { 130, "" } })
    for _, f in ipairs(SovereignResearch.gear()) do
        local need = f.rank or 1
        local price = SovereignResearch.buildPrice(f)
        StationFrame.row(64, false, 20, 16)
        cell(70, tostring(need), F.MONO, 16, rank >= need and C.TEXT or C.DIM)
        StationFrame.itemTwoLine(fitW, f.itemId, f.description or "", 40)
        cell(140, StationFrame.credits(price), F.MONO, 14, rank >= need and C.AMBER or C.DIM, RIGHT)
        if rank < need then
            local a = SovereignResearch.active
            cell(130, (a and a.rank == need) and ("Researching " .. clock(a.left)) or "Not researched",
                F.BODY_SEMI, 13, C.DIM, RIGHT)
        elseif not atHub then
            cell(130, "At the hub", F.BODY_SEMI, 13, C.DIM, RIGHT)
        elseif button("BUILD", { width = 130, height = 30, size = 12,
                enabled = hangar ~= nil and PlayerWallet:has(price) }) then
            local ok, why = SovereignResearch:build(dock, f, hangar)
            notify(ok and string.format("%s built: in your storage here.", f.displayName)
                or ("Cannot build it: " .. (why or "no")), ok, ok and "trade_buy" or nil)
        end
        StationFrame.endRow()
    end
    StationFrame.endPanel()
end

--- At the hub: the next rank's research, or the one running.
---@param width number
---@param height number
---@param hangar StockComponent|nil
local function hubPanel(width, height, hangar)
    local dock = game().docked
    local inner = width - 2 * StationFrame.BODY_PAD
    StationFrame.panel(width, height)
    StationFrame.titleBar("Research hub", SovereignResearch.hubLabel)
    StationFrame.body(10)
    if #SovereignResearch.owed > 0 then
        StationFrame.para(inner, string.format("%d finished fitting%s waiting for room: clear space in storage "
            .. "here and it comes in.", #SovereignResearch.owed, #SovereignResearch.owed == 1 and "" or "s"),
            14, C.ERROR)
    end
    local a = SovereignResearch.active
    local nextRank = SovereignResearch:nextRank()
    if a then
        local f = SovereignResearch.gearAt(a.rank)
        StationFrame.pair(inner, "Researching", f and f.displayName or ("Rank " .. a.rank), C.AMBER)
        StationFrame.pair(inner, "Time left", clock(a.left), C.TEXT)
        StationFrame.para(inner, "It runs on while you fly. You will hear when it is done.", 13, C.DIM)
    elseif not nextRank then
        StationFrame.para(inner, "Every rank is researched. Build the line from the table.", 14, C.SUB)
    else
        local f = SovereignResearch.gearAt(nextRank.rank)
        StationFrame.pair(inner, "Next", string.format("Rank %d: %s", nextRank.rank, f and f.displayName or "?"),
            C.TEXT)
        local held = #PlayerFaction:ownedSystems()
        StationFrame.pair(inner, "Systems held", string.format("%d / %d", math.min(held, nextRank.systems),
            nextRank.systems), held >= nextRank.systems and C.GREEN or C.RED)
        StationFrame.pair(inner, "Takes", string.format("%d minutes", nextRank.minutes), C.TEXT)
        costLines(inner, nextRank, hangar)
        StationFrame.para(inner, "Materials come from this station's storage.", 12, C.DIM)
        local can, why = SovereignResearch:canResearch(dock, hangar)
        if button("START RESEARCH", { kind = "primary", width = 240, height = 38, size = 13, enabled = can }) then
            local ok, reason = SovereignResearch:startResearch(dock, hangar)
            notify(ok and string.format("Research started: %s.", f and f.displayName or "the next rank")
                or ("Cannot research: " .. (reason or "no")), ok)
        end
        if not can and why then txt(why, F.BODY, 13, C.RED) end
    end
    StationFrame.endBody()
    StationFrame.endPanel()
end

--- Anywhere else of the player's: make it the hub.
---@param width number
---@param height number
---@param hangar StockComponent|nil
local function designatePanel(width, height, hangar)
    local dock = game().docked
    local inner = width - 2 * StationFrame.BODY_PAD
    StationFrame.panel(width, height)
    StationFrame.titleBar("Research hub", SovereignResearch.hubLabel and ("now " .. SovereignResearch.hubLabel) or nil)
    StationFrame.body(10)
    if not PlayerFaction.founded then
        StationFrame.para(inner, "Found your faction (the Factions tab at a realm's or clan's station) to "
            .. "research a gear line of your own.", 14, C.SUB)
    else
        StationFrame.para(inner, SovereignResearch.hubLabel
            and "Move the hub here: what is researched stays researched."
            or "Make this station your faction's research hub.", 14, C.SUB)
        costLines(inner, SovereignResearch.hubCost(), hangar)
        StationFrame.para(inner, "Materials come from this station's storage.", 12, C.DIM)
        local can, why = SovereignResearch:canDesignate(dock, hangar)
        if button(SovereignResearch.hubLabel and "MOVE THE HUB HERE" or "MAKE THIS THE HUB",
                { kind = "primary", width = 240, height = 38, size = 13, enabled = can }) then
            local ok, reason = SovereignResearch:designate(dock, hangar)
            notify(ok and "This station is your research hub." or ("Cannot: " .. (reason or "no")), ok)
        end
        if not can and why then txt(why, F.BODY, 13, C.RED) end
    end
    StationFrame.endBody()
    StationFrame.endPanel()
end

return function(_station, W, H)
    local dock = game().docked
    local key = stationKey()
    local hangar = key and PlayerFactories:hangar(key) or nil
    local atHub = SovereignResearch:isHub(dock)
    local sideW = 520
    gearPanel(W - sideW - 24, H, atHub, hangar)
    if atHub then
        hubPanel(sideW, H, hangar)
    else
        designatePanel(sideW, H, hangar)
    end
end
