-- Parts of the Finances screen's project reports (`FinancesReports`): the daily result chart, the
-- income statement and a progress ring.
-- Data: `PlayerReportsSystem` (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Text = require("UI.HmGui.Views.Gameplay.Docked.FinancesText")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Reports = require("Modules.Player.Systems.PlayerReportsSystem")

local C = Style.Color
local F = Style.Font

local Parts = {}

---Adds a small widget at a place in the stack container being built, `x` and `y` in its pixels.
---@param add function adds the widget
---@param width number
---@param height number
---@param x number
---@param y number
local function placed(add, width, height, x, y)
    add()
    Gui:setFixedSize(math.max(0, width), math.max(0, height))
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setMarginEx(math.max(0, x), math.max(0, y), 0, 0)
end

---@param width number
---@param height number
---@param x number
---@param y number
---@param color Color
local function box(width, height, x, y, color)
    placed(function() Gui:rect() Gui:setBackgroundColor(color) end, width, height, x, y)
end

---The ink of a result: green above nothing, red below, `zero` (dim by default) at nothing.
---@param value number
---@param zero Color|nil
---@return Color
function Parts.resultInk(value, zero)
    if value > 0 then return C.UpInk end
    return value < 0 and C.DownInk or zero or C.Ink3
end

---A day as the reports name it: "Today", or "D5"; a dash before the game's first.
---@param day integer
---@return string
function Parts.dayName(day)
    if day < 0 then return "–" end
    if day == Reports.dayOf(MarketplaceSystem:now()) then return "Today" end
    return string.format("D%d", day + 1)
end

---Credits in short: 950, 12.5k, 340k.
---@param v number
---@return string
local function short(v)
    local x = math.abs(v)
    local text = x >= 10000 and string.format("%dk", math.floor(x / 1000 + 0.5))
        or x >= 1000 and string.format("%.1fk", x / 1000) or string.format("%d", math.floor(x + 0.5))
    return (v < 0 and "−" or "") .. text
end

---A round step for a scale reaching `span`: 1, 2 or 5 times a power of ten.
---@param span number
---@return number
local function niceStep(span)
    local power = 10 ^ math.floor(math.log10(math.max(span, 1)))
    for _, m in ipairs({ 1, 2, 5, 10 }) do
        if m * power >= span then return m * power end
    end
    return 10 * power
end

------------------------------------------------------------------------------
-- The ring

---Adds a ring `size` pixels across, filled clockwise from the top for `fraction` (nil: just the track).
---@param fraction number|nil
---@param size number
function Parts.ring(fraction, size)
    local r, thickness = 0.42, math.max(3, size * 0.09)
    Gui:beginStackContainer()
    Gui:setFixedSize(size, size)
    Gui:strokeBetween(C.Line, 0.5, 0.5 - r, 0.5, 0.5 + r, 180, thickness)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:strokeBetween(C.Line, 0.5, 0.5 + r, 0.5, 0.5 - r, 180, thickness)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    if fraction and fraction > 0 then
        -- An arc turns as much as the angle it spans; a whole turn is drawn as all but a degree.
        local angle = math.min(359, fraction * 360)
        local a = math.rad(angle)
        Gui:strokeBetween(C.Holo, 0.5, 0.5 - r, 0.5 + r * math.sin(a), 0.5 - r * math.cos(a), angle, thickness)
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    end
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The daily result chart

-- The chart's scale on the left, and the day names under it.
local AXIS_W, DAYS_H = 52, 22

-- The day the mouse was over last frame, for its highlight and the head's numbers.
local hovered = nil

---@class FinancesChartDay
---@field day integer
---@field income number
---@field expenses number
---@field result number

---The last `keepDays` days of a report: each day's income, expenses and result.
---@param report PlayerReport
---@return FinancesChartDay[]
local function daysOf(report)
    local today, days = Reports.dayOf(MarketplaceSystem:now()), {}
    for day = today - Reports.keepDays + 1, today do
        local income, expenses, result = Reports:totals(report, day)
        days[#days + 1] = { day = day, income = income, expenses = expenses, result = result }
    end
    return days
end

---The chart's head: what it shows, and the numbers of the day under the mouse.
---@param days FinancesChartDay[]
local function chartHead(days)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(24)
    Gui:setSpacing(14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("Daily result · click a day to open it", 12, C.Ink3, F.Regular)
    Style.fill()
    local over = nil
    for _, d in ipairs(days) do
        if d.day == hovered then over = d end
    end
    if over then
        Style.text(string.format("%s: in +%s · out −%s · result %s", Parts.dayName(over.day),
            Style.thousands(over.income), Style.thousands(over.expenses), Style.signed(over.result)), 12, C.Ink2,
            F.Number)
    else
        for _, key in ipairs({ { C.Up, "Income" }, { C.Down, "Expenses" }, { C.Ink, "Result" } }) do
            Gui:beginHorizontalContainer()
            Gui:setSpacing(6)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.rect(10, key[2] == "Result" and 2 or 10, key[1])
            Style.text(key[2], 12, C.Ink2, F.Regular)
            Gui:endContainer()
        end
    end
    Gui:endContainer()
end

---@class FinancesChartScale
---@field days FinancesChartDay[]
---@field step number Between the axis' labels
---@field top number The highest income the plot reaches
---@field bottom number The highest expenses the plot reaches, down
---@field plotW number
---@field plotH number
---@field colW number A day's column
---@field barW number
---@field y fun(v: number): number Where a value is, from the plot's top

---The chart's scale for its days: a round step, how far up and down it reaches, and the plot's
---measures.
---@param days FinancesChartDay[]
---@param width number
---@param height number
---@return FinancesChartScale
local function chartScale(days, width, height)
    local top, bottom = 0, 0
    for _, d in ipairs(days) do top, bottom = math.max(top, d.income), math.max(bottom, d.expenses) end
    local step = niceStep(math.max(top, bottom, 1) / 2)
    local g = { days = days, step = step, plotW = width - AXIS_W, plotH = height - 24 - DAYS_H }
    g.top, g.bottom = math.max(step, math.ceil(top / step) * step), math.ceil(bottom / step) * step
    g.colW = g.plotW / #days
    g.barW = math.floor(math.max(6, math.min(24, g.colW * 0.36)))
    function g.y(v) return (g.top - v) / (g.top + g.bottom) * g.plotH end
    return g
end

---The value axis: a label at each step.
---@param g FinancesChartScale
local function chartAxis(g)
    Gui:beginStackContainer()
    Gui:setFixedSize(AXIS_W, g.plotH)
    for v = -g.bottom, g.top, g.step do
        placed(function()
            Gui:beginStackContainer()
            Style.text(short(v), 11, C.Ink3, F.Number)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
        end, AXIS_W - 8, 14, 0, g.y(v) - 7)
    end
    Gui:endContainer()
end

---A day's bars: its income up and expenses down from zero, and its result as a tick.
---@param g FinancesChartScale
---@param i integer The day's column
---@param d FinancesChartDay
local function dayBars(g, i, d)
    local x, y = (i - 0.5) * g.colW - g.barW / 2, g.y
    if d.income > 0 then box(g.barW, y(0) - y(d.income), x, y(d.income), C.Up) end
    if d.expenses > 0 then box(g.barW, y(-d.expenses) - y(0), x, y(0), C.Down) end
    if d.income > 0 or d.expenses > 0 then box(g.barW + 8, 2, x - 4, y(d.result) - 1, C.Ink) end
end

---The plot: the chosen and hovered days lit, a line at each step, each day's bars, and over them a
---clear column a day that takes the mouse. Returns the day clicked and the day under the mouse.
---@param g FinancesChartScale
---@param chosen integer
---@return integer|nil clicked, integer|nil over
local function chartPlot(g, chosen)
    local clicked, over = nil, nil
    Gui:beginStackContainer()
    Gui:setFixedSize(g.plotW, g.plotH)
    for i, d in ipairs(g.days) do
        if d.day == chosen or d.day == hovered then
            box(g.colW - 4, g.plotH, (i - 1) * g.colW + 2, 0, d.day == chosen and C.HoloDim or C.Line3)
        end
    end
    for v = -g.bottom, g.top, g.step do box(g.plotW, 1, 0, g.y(v), v == 0 and C.Line or C.Line3) end
    for i, d in ipairs(g.days) do dayBars(g, i, d) end
    for i, d in ipairs(g.days) do
        placed(function()
            Gui:beginStackContainer()
            if Style.hover() then
                over = d.day
                if Style.pressed() then clicked = d.day end
            end
            Gui:endContainer()
        end, g.colW, g.plotH, (i - 1) * g.colW, 0)
    end
    Gui:endContainer()
    return clicked, over
end

---The days' names under the plot, the chosen one lit; none before the game's first day.
---@param g FinancesChartScale
---@param chosen integer
---@param width number
local function chartDays(g, chosen, width)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, DAYS_H)
    for i, d in ipairs(g.days) do
        placed(function()
            Gui:beginStackContainer()
            Style.text(d.day >= 0 and Parts.dayName(d.day) or "", 11, d.day == chosen and C.Cyan or C.Ink3, F.Number)
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Bottom)
            Gui:endContainer()
        end, g.colW, DAYS_H, AXIS_W + (i - 1) * g.colW, 0)
    end
    Gui:endContainer()
end

---Adds the daily result chart, `width` x `height` pixels: each day's income up and expenses down from
---zero, its result as a tick, the chosen day lit. Returns the day clicked, or nil.
---@param report PlayerReport
---@param chosen integer
---@param width number
---@param height number
---@return integer|nil clicked
function Parts.dayChart(report, chosen, width, height)
    local g = chartScale(daysOf(report), width, height)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(width)
    chartHead(g.days)
    Gui:beginHorizontalContainer()
    chartAxis(g)
    local clicked, over = chartPlot(g, chosen)
    Gui:endContainer()
    chartDays(g, chosen, width)
    Gui:endContainer()
    hovered = over
    return clicked
end

------------------------------------------------------------------------------
-- The income statement

-- The statement's number columns: the day, the day before, the change and the kept days.
local NUM_W, CHANGE_W, ALL_W, ROW_H = 76, 70, 84, 30

---@class FinancesStatementRow
---@field name string
---@field now number The day's, positive
---@field before number The day before's, positive
---@field all number The kept days', positive

---A report's lines for the statement: income and expenses (each by its kept days' sign), the largest
---first, as positive amounts.
---@param report PlayerReport
---@param day integer
---@return FinancesStatementRow[] income, FinancesStatementRow[] expenses
local function statementRows(report, day)
    local all = {}
    for _, lines in pairs(report.days) do
        for category, amount in pairs(lines) do all[category] = (all[category] or 0) + amount end
    end
    local now, before = report.days[day] or {}, report.days[day - 1] or {}
    local income, expenses = {}, {}
    for category, total in pairs(all) do
        if total ~= 0 then
            local row = { name = Text.nameOf(category), now = math.abs(now[category] or 0),
                before = math.abs(before[category] or 0), all = math.abs(total) }
            local side = total > 0 and income or expenses
            side[#side + 1] = row
        end
    end
    for _, side in ipairs({ income, expenses }) do
        table.sort(side, function(a, b) return a.all > b.all end)
    end
    return income, expenses
end

---A change as a chip: a caret its way, green when it is good, red when bad; plain when about none.
---@param ratio number The change over what it was
---@param good boolean
local function ratioChip(ratio, good)
    local color, back = C.Ink2, C.Line3
    local flat = math.abs(ratio) < 0.005
    if not flat then color, back = good and C.UpInk or C.DownInk, good and C.UpDim or C.DownDim end
    Gui:beginHorizontalContainer()
    Gui:setPadding(5, 2)
    Gui:setSpacing(3)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setBackgroundColor(back)
    if not flat then Style.icon(ratio > 0 and Style.Icon.CaretUp or Style.Icon.CaretDown, 9, color) end
    Style.text(string.format("%d%%", math.floor(math.abs(ratio) * 100 + 0.5)), 11, color, F.Number)
    Gui:endContainer()
end

---A change from the day before as a chip, good when income goes up or spending down; a dash with
---nothing to compare.
---@param now number
---@param before number
---@param spending boolean
local function changeChip(now, before, spending)
    Gui:beginStackContainer()
    Gui:setFixedSize(CHANGE_W, ROW_H)
    if now == 0 or before == 0 then
        Style.text("–", 12, C.Ink3, F.Number)
    else
        local ratio = (now - before) / before
        ratioChip(ratio, (ratio < 0) == spending)
    end
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
end

---A number cell: thousands, dim when nothing.
---@param value number
---@param width number
---@param color Color|nil
local function amount(value, width, color)
    if value == 0 then
        Style.cell("–", width, 13, C.Ink3, F.Number, AlignHorizontal.Right)
    else
        Style.cell(Style.thousands(math.floor(value + 0.5)), width, 13, color or C.Ink, F.Number, AlignHorizontal.Right)
    end
end

---A statement row: its name, the day's, the day before's, the change and the kept days'.
---@param name string
---@param row { now: number, before: number, all: number }
---@param spending boolean
---@param face string
local function statementRow(name, row, spending, face)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setPadding(20, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell(name, nil, 13, C.Ink, face)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    amount(row.now, NUM_W)
    amount(row.before, NUM_W)
    changeChip(row.now, row.before, spending)
    amount(row.all, ALL_W)
    Gui:endContainer()
end

---A side's rows and its total.
---@param title string
---@param rows FinancesStatementRow[]
---@param spending boolean
---@return { now: number, before: number, all: number } total
local function statementSide(title, rows, spending)
    Gui:beginStackContainer()
    Gui:setFixedHeight(26)
    Gui:setPadding(20, 0)
    Style.text(title, 11, C.Ink3, F.Medium)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
    Gui:endContainer()
    local total = { now = 0, before = 0, all = 0 }
    for _, row in ipairs(rows) do
        statementRow(row.name, row, spending, F.Regular)
        total.now, total.before, total.all = total.now + row.now, total.before + row.before, total.all + row.all
    end
    if #rows == 0 then
        Gui:beginStackContainer()
        Gui:setFixedHeight(ROW_H)
        Gui:setPadding(20, 0)
        Style.placeholder("None", nil, 12)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    end
    Style.rule()
    statementRow(spending and "Total expenses" or "Total income", total, spending, F.Medium)
    return total
end

---Adds the income statement panel, `width` pixels wide: a line a category, for the day, the day before,
---the change and the kept days, the totals and the result.
---@param report PlayerReport
---@param day integer
---@param width number
function Parts.statement(report, day, width)
    local income, expenses = statementRows(report, day)
    Style.beginPanel(width, nil)
    Style.panelHead("Income statement", report.name)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(30)
    Gui:setPadding(20, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell("LINE", nil, 11, C.Ink3, F.Medium)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Style.cell(Parts.dayName(day):upper(), NUM_W, 11, C.Ink3, F.Medium, AlignHorizontal.Right)
    Style.cell(Parts.dayName(day - 1):upper(), NUM_W, 11, C.Ink3, F.Medium, AlignHorizontal.Right)
    Style.cell("CHANGE", CHANGE_W, 11, C.Ink3, F.Medium, AlignHorizontal.Right)
    Style.cell(string.format("%d DAYS", Reports.keepDays), ALL_W, 11, C.Ink3, F.Medium, AlignHorizontal.Right)
    Gui:endContainer()
    Style.rule()
    local totalIn = statementSide("INCOME", income, false)
    local totalOut = statementSide("EXPENSES", expenses, true)
    Style.rule(C.Line)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(36)
    Gui:setPadding(20, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell("Result", nil, 14, C.Ink, F.Medium)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    for i, key in ipairs({ "now", "before", "all" }) do
        local result = totalIn[key] - totalOut[key]
        if i == 3 then Style.gap(CHANGE_W, 0) end
        Style.cell(Style.signed(math.floor(result + 0.5)), i == 3 and ALL_W or NUM_W, 13, Parts.resultInk(result),
            F.Number, AlignHorizontal.Right)
    end
    Gui:endContainer()
    Style.fill()
    Style.endPanel()
end

return Parts
