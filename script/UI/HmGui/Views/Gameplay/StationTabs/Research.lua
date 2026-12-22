local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local SovereignResearch = require("Modules.NPC.SovereignResearch")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Items = require("Shared.Registries.Items")
local Copy = require("Shared.Copy")
local PlayerFactories = S.PlayerFactories
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local txt, cell = StationFrame.txt, StationFrame.cell
local button = StationFrame.button
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify = S.game, S.stationKey, S.notify

------------------------------------------------------------------------------
-- RESEARCH: the player's own faction's research (Modules/NPC/SovereignResearch).
-- At one of the player's stations, in three views:
--   Gear line: the faction's own fittings rank by rank, built at the hub; on
--     the right the next rank's research, or (away from the hub) making this
--     station the hub.
--   Projects: doctrines, station upgrades, hull refits and the rest; the one
--     picked is on the right.
--   Mk II patterns: the realms' and clans' gear, reverse-engineered from a
--     captured one and then built at the hub.

local ui = {
    view = "gear", ---@type "gear"|"projects"|"patterns"
    ---@type string|nil the project picked
    project = nil,
    ---@type integer|nil the pattern picked (its item id)
    pattern = nil,
}

local ROW = StationFrame.CARD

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
        PlayerWallet:has(cost.credits) and C.GAIN or C.WARN)
    for _, entry in ipairs(cost.items) do
        local def = Items:getByName(entry[1])
        local have = (def and hangar) and hangar:count(def.id) or 0
        StationFrame.pair(width, entry[1], string.format("%d / %d", math.min(have, entry[2]), entry[2]),
            have >= entry[2] and C.GAIN or C.WARN)
    end
end

--- The three views' buttons, in a panel's title bar.
local function viewSwitcher()
    for _, v in ipairs({ { "gear", "GEAR LINE" }, { "projects", "PROJECTS" }, { "patterns", "MK II PATTERNS" } }) do
        if button(v[2], { height = 28, size = 12, pad = 10, kind = ui.view == v[1] and "primary" or nil }) then
            ui.view = v[1]
        end
    end
end

--- What is being researched, if anything: its name and the time left.
---@param inner number
---@return boolean running
local function runningBlock(inner)
    local a = SovereignResearch.active
    if #SovereignResearch.owed > 0 then
        StationFrame.para(inner, string.format("%d finished fitting%s waiting for room: clear space in storage "
            .. "at the hub and it comes in.", #SovereignResearch.owed, #SovereignResearch.owed == 1 and "" or "s"),
            14, C.ERROR)
    end
    if not a then return false end
    StationFrame.pair(inner, "Researching", SovereignResearch.activeName(a), C.ACCENT)
    StationFrame.pair(inner, "Time left", clock(a.left), C.TEXT)
    StationFrame.para(inner, "It runs on while you fly. You will hear when it is done.", 13, C.DIM)
    return true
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
    StationFrame.titleBar(PlayerFaction.founded and PlayerFaction.name or "Your faction", "Sovereign gear",
        viewSwitcher)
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
        cell(140, StationFrame.credits(price), F.MONO, 14, rank >= need and C.VALUE or C.DIM, RIGHT)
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
                or StationFrame.failureText("Cannot build it", why), ok, ok and "trade_buy" or nil)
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
    local nextRank = SovereignResearch:nextRank()
    -- (one research at a time)
    local running = runningBlock(inner)
    if not running and not nextRank then
        StationFrame.para(inner, "Every rank is researched. Build the line from the table.", 14, C.SUB)
    elseif not running and nextRank then
        local f = SovereignResearch.gearAt(nextRank.rank)
        StationFrame.pair(inner, "Next", string.format("Rank %d: %s", nextRank.rank, f and f.displayName or "?"),
            C.TEXT)
        local held = #PlayerFaction:ownedSystems()
        StationFrame.pair(inner, "Systems held", string.format("%d / %d", math.min(held, nextRank.systems),
            nextRank.systems), held >= nextRank.systems and C.GAIN or C.WARN)
        StationFrame.pair(inner, "Takes", Copy.plural(nextRank.minutes, "minute"), C.TEXT)
        costLines(inner, nextRank, hangar)
        StationFrame.para(inner, "Materials come from this station's storage.", 12, C.DIM)
        local can, why = SovereignResearch:canResearch(dock, hangar)
        if button("START RESEARCH", { kind = "primary", width = 240, height = 38, size = 13, enabled = can }) then
            local ok, reason = SovereignResearch:startResearch(dock, hangar)
            notify(ok and string.format("Research started: %s.", f and f.displayName or "the next rank")
                or StationFrame.failureText("Cannot research", reason), ok)
        end
        if not can and why then txt(why, F.BODY, 13, C.WARN) end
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
            notify(ok and "This station is your research hub."
                or StationFrame.failureText(SovereignResearch.hubLabel and "Cannot move research hub" or "Cannot set research hub", reason), ok)
        end
        if not can and why then txt(why, F.BODY, 13, C.WARN) end
    end
    StationFrame.endBody()
    StationFrame.endPanel()
end

------------------------------------------------------------------------------
-- Projects

--- A project's state, in a word, and its colour.
---@param p SovereignProject
---@return string, Color
local function projectState(p)
    local a = SovereignResearch.active
    if a and a.project == p.id then return "Researching " .. clock(a.left), C.ACCENT end
    if SovereignResearch:has(p.id) then return "Researched", C.GAIN end
    local open, why = SovereignResearch:projectOpen(p)
    if not open then
        return (why and why:find("^you specialized")) and "Shut" or "Locked", C.DIM
    end
    return StationFrame.credits(p.credits), C.TEXT
end

--- Every project, a row each; picking one shows it on the right.
---@param width number
---@param height number
local function projectsPanel(width, height)
    local list = SovereignResearch.projects()
    local doneCount = 0
    for _, p in ipairs(list) do if SovereignResearch:has(p.id) then doneCount = doneCount + 1 end end
    StationFrame.panel(width, height)
    StationFrame.titleBar("Projects", string.format("%d of %d researched", doneCount, #list), viewSwitcher)
    StationFrame.columns({ { width - 40 - 200 - 32, "PROJECT" }, { 200, "", RIGHT } })
    local visible = math.max(3, math.floor((height - 130) / ROW))
    local first, last = StationFrame.list("research_projects", #list, visible, ROW)
    for i = first, last do
        local p = list[i]
        if ui.project == nil then ui.project = p.id end
        local _, click = StationFrame.row(ROW, ui.project == p.id)
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(StationFrame.px(width - 40 - 200 - 32))
        Gui:setSpacing(StationFrame.px(1))
        txt(p.name, F.BODY_SEMI, 15, C.TEXT)
        txt(p.group and (p.category .. "  ·  one of three") or p.category, F.BODY, 12, C.DIM)
        Gui:endContainer()
        local word, color = projectState(p)
        cell(200, word, F.BODY_SEMI, 13, color, RIGHT)
        StationFrame.endRow()
        if click then ui.project = p.id end
    end
    StationFrame.endList()
    StationFrame.more(#list, last)
    StationFrame.endPanel()
end

--- The picked project: what it does, what it costs, and researching it.
---@param width number
---@param height number
---@param hangar StockComponent|nil
local function projectDetail(width, height, hangar)
    local dock = game().docked
    local inner = width - 2 * StationFrame.BODY_PAD
    local p = ui.project and SovereignResearch.project(ui.project) or nil
    StationFrame.panel(width, height)
    StationFrame.titleBar(p and p.name or "Project", p and p.category or nil)
    StationFrame.body(10)
    local running = runningBlock(inner)
    if p then
        if running then StationFrame.rule() end
        StationFrame.para(inner, p.text, 14, C.SUB)
        if p.group then
            StationFrame.para(inner, "One of three to specialize in: researching it shuts the other two.", 13, C.ACCENT)
        end
        if SovereignResearch:has(p.id) then
            StationFrame.para(inner, "Researched: in force across your faction.", 14, C.GAIN)
        else
            local held = #PlayerFaction:ownedSystems()
            StationFrame.pair(inner, "Systems held", string.format("%d / %d", math.min(held, p.systems), p.systems),
                held >= p.systems and C.GAIN or C.WARN)
            StationFrame.pair(inner, "Takes", Copy.plural(p.minutes, "minute"), C.TEXT)
            costLines(inner, p, hangar)
            StationFrame.para(inner, "Materials come from the hub's storage.", 12, C.DIM)
            local can, why = SovereignResearch:canProject(dock, hangar, p)
            if button("RESEARCH", { kind = "primary", width = 240, height = 38, size = 13, enabled = can }) then
                local ok, reason = SovereignResearch:startProject(dock, hangar, p)
                notify(ok and string.format("Research started: %s.", p.name)
                    or StationFrame.failureText("Cannot research", reason), ok)
            end
            if not can and why then txt(why, F.BODY, 13, C.WARN) end
        end
    end
    StationFrame.endBody()
    StationFrame.endPanel()
end

------------------------------------------------------------------------------
-- Mk II patterns

--- Every pattern, a row each: the Mk II, what it is made from, and how
--- many of those are captured here.
---@param width number
---@param height number
---@param hangar StockComponent|nil
local function patternsPanel(width, height, hangar)
    local list = SovereignResearch.allPatterns()
    local known = 0
    for _, e in ipairs(list) do if SovereignResearch:knows(e.pattern) then known = known + 1 end end
    StationFrame.panel(width, height)
    StationFrame.titleBar("Mk II patterns", string.format("%d of %d researched", known, #list), viewSwitcher)
    local nameW = width - 40 - 170 - 32
    StationFrame.columns({ { nameW, "PATTERN" }, { 170, "", RIGHT } })
    local visible = math.max(3, math.floor((height - 130) / ROW))
    local first, last = StationFrame.list("research_patterns", #list, visible, ROW)
    local a = SovereignResearch.active
    for i = first, last do
        local e = list[i]
        local id = e.pattern.itemId
        if ui.pattern == nil then ui.pattern = id end
        local _, click = StationFrame.row(ROW, ui.pattern == id)
        local captured = hangar and e.from.itemId and hangar:count(e.from.itemId) or 0
        StationFrame.itemTwoLine(nameW, id, string.format("from the %s%s", e.from.displayName,
            captured > 0 and string.format("  ·  %d captured here", captured) or ""), 40)
        ---@type string, Color
        local word, color
        if a and a.pattern == id then
            word, color = "Researching " .. clock(a.left), C.ACCENT
        elseif SovereignResearch:knows(e.pattern) then
            word, color = "Researched", C.GAIN
        elseif captured > 0 then
            word, color = "Can research", C.TEXT
        else
            word, color = "Capture one", C.DIM
        end
        cell(170, word, F.BODY_SEMI, 13, color, RIGHT)
        StationFrame.endRow()
        if click then ui.pattern = id end
    end
    StationFrame.endList()
    StationFrame.more(#list, last)
    StationFrame.endPanel()
end

--- The picked pattern: reverse-engineering it, or building it once known.
---@param width number
---@param height number
---@param hangar StockComponent|nil
local function patternDetail(width, height, hangar)
    local dock = game().docked
    local inner = width - 2 * StationFrame.BODY_PAD
    ---@type { pattern: FittingDefinition, from: FittingDefinition }|nil
    local entry = nil
    for _, e in ipairs(SovereignResearch.allPatterns()) do
        if e.pattern.itemId == ui.pattern then entry = e end
    end
    StationFrame.panel(width, height)
    StationFrame.titleBar(entry and entry.pattern.displayName or "Mk II pattern", "Reverse-engineering")
    StationFrame.body(10)
    local running = runningBlock(inner)
    if entry then
        local f, from = entry.pattern, entry.from
        if running then StationFrame.rule() end
        StationFrame.para(inner, f.description or "", 14, C.SUB)
        StationFrame.pair(inner, "Made from", from.displayName, C.TEXT)
        if SovereignResearch:knows(f) then
            local price = SovereignResearch.buildPrice(f)
            local atHub = SovereignResearch:isHub(dock)
            local hasCredits = PlayerWallet:has(price)
            StationFrame.pair(inner, "Build", StationFrame.credits(price), hasCredits and C.GAIN or C.WARN)
            local can = atHub and hangar ~= nil and hasCredits
            if button("BUILD ONE", { kind = "primary", width = 240, height = 38, size = 13, enabled = can }) then
                local ok, why = SovereignResearch:build(dock, f, hangar)
                notify(ok and string.format("%s built: in your storage here.", f.displayName)
                    or StationFrame.failureText("Cannot build it", why), ok, ok and "trade_buy" or nil)
            end
            if not can then
                local reason = not atHub and "Built at the hub."
                    or (not hasCredits and "Not enough credits." or "No storage here.")
                txt(reason, F.BODY, 13, C.WARN)
            end
        else
            local cost, minutes = SovereignResearch.patternCost(from)
            local captured = hangar and from.itemId and hangar:count(from.itemId) or 0
            StationFrame.pair(inner, "Captured here", tostring(captured), captured > 0 and C.GAIN or C.WARN)
            StationFrame.pair(inner, "Takes", Copy.plural(minutes, "minute"), C.TEXT)
            costLines(inner, cost, hangar)
            StationFrame.para(inner, "The captured fitting is taken apart: it comes from the hub's storage. "
                .. "Realm and clan ships drop their gear now and then; hunting stronger ones drops better.",
                12, C.DIM)
            local can, why = SovereignResearch:canPattern(dock, hangar, from)
            if button("REVERSE-ENGINEER", { kind = "primary", width = 240, height = 38, size = 13, enabled = can }) then
                local ok, reason = SovereignResearch:startPattern(dock, hangar, from)
                notify(ok and string.format("Reverse-engineering the %s.", from.displayName)
                    or StationFrame.failureText("Cannot reverse-engineer", reason), ok)
            end
            if not can and why then txt(why, F.BODY, 13, C.WARN) end
        end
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
    if ui.view == "projects" then
        projectsPanel(W - sideW - 24, H)
        projectDetail(sideW, H, hangar)
    elseif ui.view == "patterns" then
        patternsPanel(W - sideW - 24, H, hangar)
        patternDetail(sideW, H, hangar)
    else
        gearPanel(W - sideW - 24, H, atHub, hangar)
        if atHub then
            hubPanel(sideW, H, hangar)
        else
            designatePanel(sideW, H, hangar)
        end
    end
end
