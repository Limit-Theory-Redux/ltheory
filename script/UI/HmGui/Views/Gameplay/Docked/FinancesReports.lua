-- The Finances screen's Project reports (the station market mock's): on the left the player's projects
-- (operations and projects outside one) or contracts, each with its ships, what it works on and its
-- result today, sorted by name, result or ships. In the middle the picked report: its state, a day
-- picker and Add funds; tiles for its funds, its progress, the day's result against the day before
-- and its fleet; the daily result over the kept days (a click opens a day); and its log, filtered by
-- money in, money out or hostilities, with the factions it met (a click follows one across every
-- report). On the right its income statement (`FinancesReportParts`).
-- Data: `PlayerReportsSystem` (doc/script/player.md), through the docked screens' cache.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local Look = require("UI.HmGui.Views.Gameplay.Docked.ProjectsLook")
local Text = require("UI.HmGui.Views.Gameplay.Docked.FinancesText")
local Parts = require("UI.HmGui.Views.Gameplay.Docked.FinancesReportParts")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
local Reports = require("Modules.Player.Systems.PlayerReportsSystem")

local C = Style.Color
local F = Style.Font

local FinancesReports = {}

-- What the view shows: the list ("projects" or "contracts"), the picked report (its id; nil: the
-- list's first), the day (nil: today), the log's filter and page, the faction followed, the sort,
-- and the amount being added (nil: Add funds is closed).
local state = { tab = "projects", id = nil, day = nil, filter = "all", page = 0, faction = nil, sort = "name",
    funding = nil }

-- The columns and gaps, the panels' inner padding, and the middle panel's parts' heights.
local LIST_W, STATEMENT_W, GAP, PAD = 300, 490, 16, 20
local HEAD_H, TILE_H, CHART_H, ROW_H = 72, 116, 230, 30
-- How many reports the list shows, and log rows a page.
local LIST_ROWS, LOG_ROWS = 12, 12

local SORTS = { { "name", "Name" }, { "result", "Result today" }, { "ships", "Ships" } }
local FILTERS = { { "all", "All" }, { "in", "Money in" }, { "out", "Money out" }, { "hostile", "Hostilities" } }
local KIND_ICON = { operation = Style.Icon.Cubes, project = Style.Icon.Cube, contract = Style.Icon.Truck }

---Shows a report: its list, it picked, today, the whole log.
---@param id integer
function FinancesReports.select(id)
    local report = Reports:report(id)
    state.tab = report and report.kind == "contract" and "contracts" or "projects"
    state.id, state.day, state.page, state.faction, state.funding = id, nil, 0, nil, nil
end

---The label of the choice whose value is `value`.
---@param choices { [1]: any, [2]: string }[]
---@param value any
---@return string
local function labelOf(choices, value)
    for _, choice in ipairs(choices) do
        if choice[1] == value then return choice[2] end
    end
    return tostring(value)
end

------------------------------------------------------------------------------
-- The list

---@class FinancesReportRow
---@field report PlayerReport
---@field result number Today's
---@field ships integer
---@field threat boolean
---@field live boolean

---The list's rows, sorted.
---@param tab string
---@param sort string
---@return FinancesReportRow[]
local function readList(tab, sort)
    local today, rows = Reports.dayOf(MarketplaceSystem:now()), {}
    for _, report in ipairs(Reports:list(tab)) do
        local _, _, result = Reports:totals(report, today)
        rows[#rows + 1] = { report = report, result = result, ships = #Reports:fleetOf(report),
            threat = Reports:underThreat(report), live = Reports:isLive(report) }
    end
    table.sort(rows, function(a, b)
        if sort == "result" and a.result ~= b.result then return a.result > b.result end
        if sort == "ships" and a.ships ~= b.ships then return a.ships > b.ships end
        if a.report.name ~= b.report.name then return a.report.name < b.report.name end
        return a.report.id < b.report.id
    end)
    return rows
end

---A list row's middle: the report's name (a red dot when under threat), and its ships or, for a
---contract, who it is for.
---@param row FinancesReportRow
local function rowText(row)
    local report = row.report
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
    Gui:setSpacing(4)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(6)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(report.name, 13, row.live and C.Ink or C.Ink2, F.Regular)
    if row.threat then Style.rect(6, 6, C.Down) end
    Gui:endContainer()
    local ships = string.format("%d %s", row.ships, row.ships == 1 and "ship" or "ships")
    local about = report.kind == "contract" and report.where or (ships .. (row.live and " · running" or " · ended"))
    Style.text(about, 11, C.Ink3, F.Regular)
    Gui:endContainer()
end

---A report's row: its icon, name and what it is about, and its result today.
---@param row FinancesReportRow
---@param picked boolean
local function listRow(row, picked)
    local report = row.report
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(58)
    Gui:setPadding(14, 0)
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local hover = Style.hover()
    Gui:setBackgroundColor(picked and C.HoloDim or (hover and C.PanelHi or C.Clear))
    Style.icon(KIND_ICON[report.kind], 14, row.live and C.Holo or C.Ink3)
    rowText(row)
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Style.text(Style.signed(math.floor(row.result + 0.5)), 12, Parts.resultInk(row.result), F.Number)
    Style.text("TODAY", 9, C.Ink3, F.Medium)
    Gui:endContainer()
    Gui:endContainer()
    Style.rule()
    if hover and Style.pressed() and not picked then FinancesReports.select(report.id) end
end

---The list panel: Projects or Contracts, the sort, and the rows.
---@param rows FinancesReportRow[]
---@param picked PlayerReport|nil
local function drawList(rows, picked)
    Style.beginPanel(LIST_W, nil)
    Gui:beginHorizontalContainer()
    Gui:setPadding(16, 12)
    local tab = Style.segmented({ { "projects", "Projects" }, { "contracts", "Contracts" } }, state.tab, 112, 28)
    if tab and tab ~= state.tab then
        state.tab, state.id, state.day, state.page, state.faction, state.funding = tab, nil, nil, 0, nil, nil
    end
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(40)
    Gui:setPadding(16, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("Sort by", 12, C.Ink3, F.Regular)
    Style.fill()
    local sort = Look.picker("reportsSort", labelOf(SORTS, state.sort), SORTS, 140)
    if sort then state.sort = sort end
    Gui:endContainer()
    Style.rule()
    if #rows == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(16, 14)
        Style.placeholder(state.tab == "projects"
            and "No projects yet. Start an operation on the Projects screen: its money shows here."
            or "No contracts yet. A contract you take, or one that pays you, shows here.", LIST_W - 34, 12)
        Gui:endContainer()
    end
    for i = 1, math.min(#rows, LIST_ROWS) do listRow(rows[i], rows[i].report == picked) end
    if #rows > LIST_ROWS then
        Gui:beginVerticalContainer()
        Gui:setPadding(16, 10)
        Style.placeholder(string.format("%d more, sorted below these", #rows - LIST_ROWS), nil, 12)
        Gui:endContainer()
    end
    Style.fill()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- The report's head and Add funds

---The line under the report's name: what it works on now, or who posted it.
---@param report PlayerReport
---@return string
local function aboutLine(report)
    if report.kind == "contract" then return "Posted by " .. report.where end
    local open = Reports:openProject(report)
    local data = open and ProjectManager:dataOf(open)
    local now = data and PlayerOperations:projectName(data) or "nothing runs now"
    if report.kind == "operation" then return string.format("Operation %s · %s", report.where, now) end
    return now
end

---The report's state as a chip: under threat, running (active), or ended.
---@param report PlayerReport
local function stateChip(report)
    local live = Reports:isLive(report)
    if live and Reports:underThreat(report) then
        Style.chip("UNDER THREAT", C.DownInk, C.DownDim, Style.Icon.Warning, 11)
    elseif live then
        Style.chip(report.kind == "contract" and "ACTIVE" or "RUNNING", C.UpInk, C.UpDim, nil, 11)
    else
        Style.chip("ENDED", C.Ink3, nil, nil, 11)
    end
end

---The days a report can show, today first.
---@param report PlayerReport
---@return { [1]: integer, [2]: string }[]
local function dayChoices(report)
    local today = Reports.dayOf(MarketplaceSystem:now())
    local first = math.max(today - Reports.keepDays + 1, Reports.dayOf(report.started))
    local choices = {}
    for day = today, first, -1 do
        choices[#choices + 1] = { day, day == today and string.format("D%d · today", day + 1) or Parts.dayName(day) }
    end
    return choices
end

---Whether money can be put into a report's project now.
---@param report PlayerReport
---@return boolean
local function fundable(report)
    if report.kind == "operation" then return report.operation ~= nil end
    return report.kind == "project" and Reports:openProject(report) ~= nil
end

---@param report PlayerReport
---@param day integer
local function drawHead(report, day)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(HEAD_H)
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.icon(KIND_ICON[report.kind], 20, C.Holo)
    Gui:beginVerticalContainer()
    Gui:setSpacing(5)
    Style.text(report.name, 19, C.Ink, F.Medium)
    Style.text(aboutLine(report), 12, C.Ink2, F.Regular)
    Gui:endContainer()
    Style.fill()
    stateChip(report)
    Style.text("Report", 12, C.Ink2, F.Regular)
    local choices = dayChoices(report)
    local picked = Look.picker("reportsDay", labelOf(choices, day), choices, 130)
    if picked then
        local today = Reports.dayOf(MarketplaceSystem:now())
        state.day, state.page, state.faction = picked ~= today and picked or nil, 0, nil
    end
    if report.kind ~= "contract" then
        local can = fundable(report)
        if Style.button("Add funds", nil, 28, can and (state.funding and Style.Button.Selected or Style.Button.Plain)
                or Style.Button.Off, 12) and can then
            state.funding = not state.funding and { amount = 10000 } or nil
        end
    end
    Gui:endContainer()
end

---The Add funds row: an amount out of the player's free credits, added to the report's project.
---@param ctx DockedContext
---@param report PlayerReport
local function drawFunding(ctx, report)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(46)
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setBackgroundColor(C.PanelHi)
    Style.text("ADD FUNDS", 11, C.Ink3, F.Medium)
    local amount = Look.stepper(state.funding.amount, { 1000, 10000 }, 0, 90)
    if amount then state.funding.amount = amount end
    Style.text(string.format("of %s free", Style.thousands(math.floor(PlayerOperations:freeCredits()))), 12, C.Ink3,
        F.Regular)
    Style.fill()
    if Style.button("Add", 76, 28, Style.Button.Primary, 12) then
        local moved = Reports:addFunds(report, state.funding.amount)
        if moved > 0 then
            ctx.notify(string.format("Added %s to %s", Style.thousands(moved), report.name))
            state.funding = nil
        else
            ctx.notify("Nothing added: your free credits are less than that")
        end
    end
    if Style.button("Cancel", 76, 28, Style.Button.Plain, 12) then state.funding = nil end
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The tiles

---Begins a tile `width` pixels wide with its label; end it with `Gui:endContainer()`.
---@param label string
---@param width number
local function beginTile(label, width)
    Gui:beginVerticalContainer()
    Gui:setFixedSize(width, TILE_H - 28)
    Gui:setSpacing(6)
    Style.text(label:upper(), 11, C.Ink3, F.Medium)
end

---A bar `width` pixels wide, filled for `fraction`.
---@param fraction number
---@param width number
---@param color Color
local function bar(fraction, width, color)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, 4)
    Style.rect(nil, nil, C.Line3)
    Style.rect(math.max(0, math.min(1, fraction)) * width, nil, color)
    Gui:setHorizontalAlignment(AlignHorizontal.Left)
    Gui:endContainer()
end

---The funds tile: what the project holds and how long it lasts at the rate of its last three days
---(fewer when it is younger); for a contract, what it paid.
---@param report PlayerReport
---@param width number
local function fundsTile(report, width)
    if report.kind == "contract" then
        local paid = 0
        for _, entry in ipairs(report.entries) do
            if entry.type == "money" and entry.amount > 0 then paid = paid + entry.amount end
        end
        beginTile("Paid to you", width)
        Style.money(paid, 22)
        Style.text(string.format("in the last %d days", Reports.keepDays), 12, C.Ink3, F.Regular)
        Gui:endContainer()
        return
    end
    local funds = Reports:fundsOf(report)
    local today, result = Reports.dayOf(MarketplaceSystem:now()), 0
    local first = math.max(today - 2, Reports.dayOf(report.started), 0)
    for day = first, today do result = result + select(3, Reports:totals(report, day)) end
    beginTile("Project funds", width)
    if funds then Style.money(funds, 22) else Style.text("–", 22, C.Ink3, F.Number) end
    local fraction, note = 1, "income covers spending"
    if result < 0 and funds then
        local days = funds / (-result / (today - first + 1))
        fraction, note = days / 60, string.format("lasts ~%d days at this rate", math.floor(days + 0.5))
    end
    bar(fraction, width - 24, fraction < 0.15 and C.Down or (fraction < 0.35 and C.Warn or C.Holo))
    Style.text(funds and note or "its operation was not kept over the load", 12, C.Ink3, F.Regular)
    Gui:endContainer()
end

---The progress tile: how far the work going on is, as a ring and its words.
---@param report PlayerReport
---@param width number
local function progressTile(report, width)
    local open = Reports:openProject(report)
    local data = open and ProjectManager:dataOf(open)
    local text, fraction = "ended", nil
    if data then text, fraction = PlayerOperations:progress(data, open) end
    beginTile("Progress", width)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Parts.ring(fraction, 50)
    Gui:beginVerticalContainer()
    Gui:setSpacing(3)
    Style.text(fraction and string.format("%d%%", math.floor(fraction * 100 + 0.5)) or "–", 20, C.Ink, F.Number)
    Style.wrapped(text ~= "" and text or "under way", 11, C.Ink3, F.Regular, width - 70)
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()
end

---The result tile: the day's result, its income and spending, and the day before's.
---@param report PlayerReport
---@param day integer
---@param width number
local function resultTile(report, day, width)
    local income, expenses, result = Reports:totals(report, day)
    local _, _, before = Reports:totals(report, day - 1)
    beginTile("Result · " .. Parts.dayName(day), width)
    Style.text(Style.signed(math.floor(result + 0.5)), 22, Parts.resultInk(result, C.Ink), F.Number)
    Style.text(string.format("in +%s · out −%s", Style.thousands(income), Style.thousands(expenses)), 12, C.Ink3,
        F.Regular)
    if day > 0 then
        Style.text(string.format("%s: %s", Parts.dayName(day - 1), Style.signed(math.floor(before + 0.5))), 12,
            C.Ink3, F.Regular)
    end
    Gui:endContainer()
end

-- A hull below this share is damaged.
local SOUND = 0.995

---The fleet tile: a square a ship working for it, green when sound, amber when damaged.
---@param report PlayerReport
---@param width number
local function fleetTile(report, width)
    local ships = Reports:fleetOf(report)
    local damaged = 0
    for _, row in ipairs(ships) do
        if row.hull < SOUND then damaged = damaged + 1 end
    end
    beginTile(string.format("Fleet · %d %s", #ships, #ships == 1 and "ship" or "ships"), width)
    if #ships == 0 then
        Style.text("no ships on it now", 12, C.Ink3, F.Regular)
    else
        local perRow = math.max(1, math.floor((width - 10) / 14))
        for first = 1, math.min(#ships, perRow * 2), perRow do
            Gui:beginHorizontalContainer()
            Gui:setSpacing(4)
            for i = first, math.min(#ships, first + perRow - 1) do
                Style.rect(10, 10, ships[i].hull < SOUND and C.Warn or C.Up)
            end
            Gui:endContainer()
        end
        Style.text(string.format("%d ready · %d damaged", #ships - damaged, damaged), 12, C.Ink3, F.Regular)
    end
    Gui:endContainer()
end

---@param report PlayerReport
---@param day integer
---@param width number
local function drawTiles(report, day, width)
    local tileW = math.floor((width - 2 * PAD - 3 * 24) / 4)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(TILE_H)
    Gui:setPadding(PAD, 16)
    Gui:setSpacing(24)
    fundsTile(report, tileW)
    progressTile(report, tileW)
    resultTile(report, day, tileW)
    fleetTile(report, tileW)
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The log

local FILTER_OF = {
    all = function() return true end,
    ["in"] = function(e) return e.type == "money" and e.amount > 0 end,
    out = function(e) return e.type == "money" and e.amount < 0 end,
    hostile = function(e) return e.type == "attacked" or e.type == "lost" end,
}

---The log's entries, the newest first: the report's on the day (a contract's, all of them), or every
---report's with the faction followed.
---@param id integer
---@param day integer
---@param filter string
---@param faction integer|nil
---@return { entry: PlayerReportEntry, report: PlayerReport }[]
local function readLog(id, day, filter, faction)
    local keep, out = FILTER_OF[filter] or FILTER_OF.all, {}
    if faction then
        for _, report in ipairs(Reports.reports) do
            for _, entry in ipairs(report.entries) do
                if entry.faction == faction and keep(entry) then out[#out + 1] = { entry = entry, report = report } end
            end
        end
        table.sort(out, function(a, b) return a.entry.at > b.entry.at end)
        return out
    end
    local report = Reports:report(id)
    if not report then return out end
    local allDays = report.kind == "contract"
    for i = #report.entries, 1, -1 do
        local entry = report.entries[i]
        if (allDays or Reports.dayOf(entry.at) == day) and keep(entry) then
            out[#out + 1] = { entry = entry, report = report }
        end
    end
    return out
end

---The factions in a report's log, the most often first.
---@param report PlayerReport
---@return { id: integer, name: string, count: integer }[]
local function readFactions(report)
    local counts = {}
    for _, entry in ipairs(report.entries) do
        if entry.faction then counts[entry.faction] = (counts[entry.faction] or 0) + 1 end
    end
    local list = {}
    for id, count in pairs(counts) do
        local name = Text.factionName(id)
        if name then list[#list + 1] = { id = id, name = name, count = count } end
    end
    table.sort(list, function(a, b) return a.count > b.count or (a.count == b.count and a.name < b.name) end)
    return list
end

---The filters, and the factions met (or the one followed).
---@param report PlayerReport
local function drawFilters(report)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(48)
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local filter = Style.segmented(FILTERS, state.filter, nil, 28)
    if filter then state.filter, state.page = filter, 0 end
    Style.gap(6, 0)
    Style.text(state.faction and "FOLLOWING" or "FACTIONS", 11, C.Ink3, F.Medium)
    local factions = Cache.get("reports.factions:" .. report.id, readFactions, report)
    local shown = 0
    for _, f in ipairs(factions) do
        local following = state.faction == f.id
        if (not state.faction or following) and shown < 4 then
            shown = shown + 1
            local label = following and (f.name .. "  ×") or string.format("%s  %d", f.name, f.count)
            if Style.button(label, nil, 26, following and Style.Button.Selected or Style.Button.Plain, 12) then
                state.faction, state.page = not following and f.id or nil, 0
            end
        end
    end
    if #factions == 0 then Style.text("none met", 12, C.Ink3, F.Regular) end
    if state.faction then Style.text("every report, every day", 12, C.Ink3, F.Regular) end
    Gui:endContainer()
end

---An entry's icon and its colour.
---@param entry PlayerReportEntry
---@return string icon, Color color
local function iconOf(entry)
    if entry.type == "attacked" or entry.type == "lost" then return Style.Icon.Warning, C.DownInk end
    if entry.type == "note" then return Style.Icon.Info, C.Ink2 end
    if entry.type == "funds" then return Style.Icon.Bolt, C.Cyan end
    if entry.amount >= 0 then return Style.Icon.ArrowUp, C.UpInk end
    return Style.Icon.ArrowDown, C.DownInk
end

---A log row: when, an icon, the report (when following a faction), what happened and the money.
---@param item { entry: PlayerReportEntry, report: PlayerReport }
---@param showReport boolean
local function logRow(item, showReport)
    local entry = item.entry
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if entry.type == "attacked" or entry.type == "lost" then Gui:setBackgroundColor(C.DownDim) end
    Style.cell(Style.when(entry.at), 104, 12, C.Ink3, F.Number)
    local icon, color = iconOf(entry)
    Gui:beginStackContainer()
    Gui:setFixedWidth(16)
    Style.icon(icon, 11, color)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    if showReport then Style.cell(item.report.name, 150, 12, C.Holo, F.Medium) end
    Style.cell(Text.describeEntry(entry), nil, 13, C.Ink, F.Regular)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    local money = entry.type == "money" or entry.type == "funds"
    local amountColor = entry.type == "funds" and C.Cyan or (entry.amount > 0 and C.UpInk or C.DownInk)
    Style.cell(money and Style.signed(math.floor(entry.amount + 0.5)) or "", 110, 13, amountColor, F.Number,
        AlignHorizontal.Right)
    Gui:endContainer()
    Style.rule()
end

---The log: a page of entries, and the pages.
---@param report PlayerReport
---@param day integer
local function drawLog(report, day)
    local log = Cache.get(string.format("reports.log:%d:%d:%s:%s", report.id, day, state.filter,
        tostring(state.faction)), readLog, report.id, day, state.filter, state.faction)
    local pages = math.max(1, math.ceil(#log / LOG_ROWS))
    state.page = math.max(0, math.min(state.page, pages - 1))
    if #log == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(PAD, 16)
        Style.placeholder(report.kind == "contract" and "Nothing logged for this contract and filter."
            or "Nothing logged for this day and filter.")
        Gui:endContainer()
    end
    for i = state.page * LOG_ROWS + 1, math.min(#log, (state.page + 1) * LOG_ROWS) do
        logRow(log[i], state.faction ~= nil)
    end
    Style.fill()
    if pages > 1 then
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(40)
        Gui:setPadding(PAD, 0)
        Gui:setSpacing(10)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        local first, last = state.page * LOG_ROWS + 1, math.min(#log, (state.page + 1) * LOG_ROWS)
        Style.text(string.format("%d–%d of %d", first, last, #log), 12, C.Ink3, F.Number)
        Style.fill()
        local newer, older = state.page > 0, state.page < pages - 1
        if Style.button("Newer", 80, 26, newer and Style.Button.Plain or Style.Button.Off, 12) and newer then
            state.page = state.page - 1
        end
        if Style.button("Older", 80, 26, older and Style.Button.Plain or Style.Button.Off, 12) and older then
            state.page = state.page + 1
        end
        Gui:endContainer()
    end
end

------------------------------------------------------------------------------

---The picked report: the one asked for when it is on the list, else the list's first.
---@param rows FinancesReportRow[]
---@return PlayerReport|nil
local function pickedOf(rows)
    for _, row in ipairs(rows) do
        if row.report.id == state.id then return row.report end
    end
    return rows[1] and rows[1].report or nil
end

---Draws the project reports, `width` pixels wide, under the Finances tabs.
---@param ctx DockedContext
---@param width number
function FinancesReports.draw(ctx, width)
    local rows = Cache.get("reports.list:" .. state.tab .. ":" .. state.sort, readList, state.tab, state.sort)
    local report = pickedOf(rows)
    local today = Reports.dayOf(MarketplaceSystem:now())
    local day = state.day or today
    local middleW = width - LIST_W - STATEMENT_W - 2 * GAP
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    drawList(rows, report)
    if not report then
        Style.beginPanel(nil, nil)
        Gui:beginVerticalContainer()
        Gui:setPadding(PAD, 20)
        Style.placeholder("Pick a report on the left: its money, day by day, shows here.")
        Gui:endContainer()
        Style.endPanel()
        Gui:endContainer()
        return
    end
    Style.beginPanel(middleW, nil)
    drawHead(report, day)
    if state.funding then
        if fundable(report) then drawFunding(ctx, report) else state.funding = nil end
    end
    Style.rule(C.Line)
    drawTiles(report, day, middleW)
    Style.rule()
    Gui:beginStackContainer()
    Gui:setFixedHeight(CHART_H)
    Gui:setPadding(PAD, 12)
    local clicked = Parts.dayChart(report, day, middleW - 2 - 2 * PAD, CHART_H - 24)
    if clicked then state.day, state.page, state.faction = clicked ~= today and clicked or nil, 0, nil end
    Gui:endContainer()
    Style.rule()
    drawFilters(report)
    Style.rule()
    drawLog(report, day)
    Style.endPanel()
    Parts.statement(report, day, STATEMENT_W)
    Gui:endContainer()
end

return FinancesReports
