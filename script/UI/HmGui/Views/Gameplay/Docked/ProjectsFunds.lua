-- The Funds view of the Projects screen (BFett, on the economy mock: "a money pool net profit viewer",
-- shares of income to the player or another project, lump sums moved between them). Left: what is set
-- aside, and each running project's pool (what was put in, sent by other projects, earned by its ships,
-- spent by its steps, the net, what went back to the player, the latest round and what it holds now);
-- projects that aren't running but were sent money. Right: the chosen project's money (funds put in at
-- its start, the float it keeps, its income rules) and a transfer between the player and the pools.
-- The data are `PlayerOperations`' (doc/script/player.md#money).

local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Look = require("UI.HmGui.Views.Gameplay.Docked.ProjectsLook")

local C = Style.Color
local F = Style.Font

local Funds = {}

-- The chosen project, and the transfer being set up.
local state = { opId = nil, from = "me", to = nil, amount = 1000 }

local SIDE_W = 520
local GAP = 14
-- The pools' panel takes the rest of the content area (as the builder's columns, a fixed width).
local POOLS_W = 1920 - 236 - 40 - SIDE_W - GAP - 8
local ENDED_ROWS = 4

local COLUMNS = {
    { "Project", nil }, { "Put in", 96, AlignHorizontal.Right },
    { "From projects", 110, AlignHorizontal.Right }, { "Earned", 96, AlignHorizontal.Right },
    { "Costs", 90, AlignHorizontal.Right }, { "Net", 96, AlignHorizontal.Right }, { "Paid to you", 104, AlignHorizontal.Right },
    { "Last round", 96, AlignHorizontal.Right }, { "Holds", 110, AlignHorizontal.Right },
}

---Shows a project's money in the view.
---@param opId integer|nil
function Funds.select(opId)
    state.opId = opId
    Look.closePickers()
end

---@param id integer|nil
---@return PlayerOperation|nil
local function operation(id)
    for _, op in ipairs(PlayerOperations.operations) do
        if op.id == id then return op end
    end
    return nil
end

---A number as a table cell: thousands, a sign for the net, dim when nothing.
---@param value number|nil
---@param width number
---@param color Color|nil
local function amountCell(value, width, color)
    if value == nil or math.abs(value) < 0.5 then
        Style.cell("–", width, 13, C.Ink3, F.Number, AlignHorizontal.Right)
    else
        Style.cell(Style.thousands(math.floor(value + 0.5)), width, 13, color or C.Ink, F.Number, AlignHorizontal.Right)
    end
end

local function drawTiles()
    local runs, net, paid = 0, 0, 0
    for _, run in ipairs(PlayerOperations:runs()) do
        if run.pool then
            if run.status == "running" then
                runs = runs + 1
                net = net + run.pool.earned - run.pool.costs
            end
            paid = paid + run.pool.paid
        end
    end
    local tiles = {
        { "Set aside in pools", PlayerOperations:setAside(), string.format("%d project%s running", runs, runs == 1 and "" or "s") },
        { "Free credits", PlayerOperations:freeCredits(), "your account less what is set aside" },
        { "Net profit, running", net, "its ships' earnings less its steps' costs" },
        { "Paid back to you", paid, "income rules, transfers, pools of ended runs" },
    }
    Gui:beginHorizontalContainer()
    Gui:setSpacing(GAP)
    for _, tile in ipairs(tiles) do
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(math.floor((1920 - 236 - 40 - 3 * GAP - 8) / 4))
        Gui:setPadding(16, 10)
        Gui:setSpacing(4)
        Gui:setBackgroundColor(C.Panel)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.Line)
        Style.text(tile[1]:upper(), 11, C.Ink3, F.Medium)
        Style.money(tile[2], 20, tile[1]:find("Net") and (tile[2] >= 0 and C.UpInk or C.DownInk) or C.Ink)
        Style.text(tile[3], 11, C.Ink2, F.Regular)
        Gui:endContainer()
    end
    Gui:endContainer()
end

local function drawPools()
    Style.beginPanel(POOLS_W, nil)
    Style.panelHead("Project pools", "one for each running project: set aside out of your account")
    Style.columnHeads(COLUMNS, 20)
    local running, ended = {}, {}
    for _, run in ipairs(PlayerOperations:runs()) do
        if run.pool then
            if run.status == "running" then running[#running + 1] = run else table.insert(ended, 1, run) end
        end
    end
    local function row(run)
        local pool, op = run.pool, run.operation
        local selected = op.id == state.opId
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(40)
        Gui:setPadding(20, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        local hover = Style.hover()
        Gui:setBackgroundColor(selected and C.HoloDim or (hover and C.PanelHi or C.Clear))
        Gui:beginVerticalContainer()
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
        Gui:setSpacing(2)
        Style.text(op.code, 13, run.status == "running" and C.Ink or C.Ink3, F.Medium)
        local ships = #PlayerOperations:shipsOf(op)
        Style.text(run.status == "running" and string.format("task %d of %d, round %d · %d ship%s", run.step, #run.steps, run.round,
            ships, ships == 1 and "" or "s") or run.status, 11, C.Ink3, F.Regular)
        Gui:endContainer()
        amountCell(pool.put, 96)
        amountCell(pool.got, 110)
        amountCell(pool.earned, 96, C.UpInk)
        amountCell(pool.costs, 90, C.DownInk)
        local net = pool.earned - pool.costs
        amountCell(net, 96, net >= 0 and C.UpInk or C.DownInk)
        amountCell(pool.paid, 104)
        amountCell(pool.lastNet, 96, pool.lastNet and (pool.lastNet >= 0 and C.UpInk or C.DownInk) or nil)
        Gui:beginStackContainer()
        Gui:setFixedWidth(110)
        if run.status == "running" then Style.money(pool.balance, 13, C.Ink) else Style.text("–", 13, C.Ink3, F.Number) end
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
        Gui:endContainer()
        Style.rule()
        if hover and Style.pressed() then Funds.select(op.id) end
    end
    for _, run in ipairs(running) do row(run) end
    if #running == 0 then
        Gui:beginStackContainer()
        Gui:setPadding(20, 14)
        Style.text("Nothing runs. A project's pool opens when it starts (Start, or Assign project on a ship).", 13, C.Ink3, F.Regular)
        Gui:endContainer()
    end
    -- Projects that were sent money while they weren't running.
    local waiting = {}
    for _, op in ipairs(PlayerOperations.operations) do
        if op.econ and op.econ.reserve > 0 then waiting[#waiting + 1] = op end
    end
    if #waiting > 0 then
        Look.section("Waiting in projects that aren't running")
        for _, op in ipairs(waiting) do
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(32)
            Gui:setPadding(20, 0)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            local hover = Style.hover()
            Gui:setBackgroundColor(op.id == state.opId and C.HoloDim or (hover and C.PanelHi or C.Clear))
            Style.text(string.format("%s  %s", op.code, PlayerOperations:operationName(op)), 13, C.Ink, F.Regular)
            Style.fill()
            Style.text("its next run starts with", 11, C.Ink3, F.Regular)
            Style.gap(10, 0)
            Style.money(op.econ.reserve, 13, C.UpInk)
            Gui:endContainer()
            if hover and Style.pressed() then Funds.select(op.id) end
        end
    end
    if #ended > 0 then
        Look.section("Ended runs")
        for i, run in ipairs(ended) do
            if i > ENDED_ROWS then break end
            row(run)
        end
    end
    Style.fill()
    Style.endPanel()
end

---The choices for where money comes from or goes to: the player, and the operations.
---@param includeIdle boolean operations that aren't running too (money waits there)
---@return { [1]: any, [2]: string }[]
local function places(includeIdle)
    local list = { { "me", "You (free credits)" } }
    for _, op in ipairs(PlayerOperations.operations) do
        if not op.draft and (op.run or includeIdle) then
            list[#list + 1] = { op.id, string.format("%s%s", op.code, op.run and " (pool)" or " (waits for its next run)") }
        end
    end
    return list
end

---@param choices { [1]: any, [2]: string }[]
---@param value any
---@return string
local function labelOf(choices, value)
    for _, c in ipairs(choices) do if c[1] == value then return c[2] end end
    return "Choose"
end

---@param ctx DockedContext
---@param op PlayerOperation
local function drawMoney(ctx, op)
    local econ = PlayerOperations:econOf(op)
    Look.section(string.format("Money · %s", op.code))
    Gui:beginVerticalContainer()
    Gui:setPadding(20, 10)
    Gui:setSpacing(10)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Look.field("Funds", function()
        local funds = Look.stepper(econ.funds, { 1000, 10000 }, 0, 90)
        if funds then econ.funds = funds end
        Style.wrapped("Set aside from your account into its pool when it starts; what's left is yours again when the run ends.",
            11, C.Ink3, F.Regular, SIDE_W - 170)
    end)
    Look.field("Keep", function()
        local float = Look.stepper(econ.float, { 1000, 10000 }, 0, 90)
        if float then econ.float = float end
        Style.wrapped("in the pool before a round's net profit is shared out.", 11, C.Ink3, F.Regular, SIDE_W - 170)
    end)
    Look.field("Income", function()
        local remove, total = nil, 0
        local destinations = { { "me", "You (payment to self)" } }
        for _, other in ipairs(PlayerOperations.operations) do
            if other ~= op and not other.draft then destinations[#destinations + 1] = { other.id, other.code } end
        end
        for i, rule in ipairs(econ.rules) do
            total = total + rule.pct
            Gui:beginHorizontalContainer()
            Gui:setSpacing(6)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            local pct = Look.stepper(rule.pct, { 5 }, 5, 44)
            if pct then rule.pct = math.min(100, pct) end
            Style.text("% →", 12, C.Ink2, F.Regular)
            local picked = Look.picker("ruleTo" .. i, labelOf(destinations, rule.to), destinations, 150)
            if picked then rule.to = picked end
            if Style.iconButton(Style.Icon.XMark, 24, Style.Button.Plain) then remove = i end
            Gui:endContainer()
        end
        if remove then table.remove(econ.rules, remove) end
        Gui:beginHorizontalContainer()
        Gui:setSpacing(10)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        if Style.button("+ Add rule", nil, 26, Style.Button.Plain, 12) then econ.rules[#econ.rules + 1] = { to = "me", pct = 25 } end
        Style.text(string.format("%d%% shared%s", total, total < 100 and string.format(", %d%% stays", 100 - total) or ""), 11,
            total > 100 and C.Warn or C.Ink3, F.Regular)
        Gui:endContainer()
        Style.wrapped("Each round (and at the end), the net profit, its ships' earnings less its steps' costs, is shared out above what it keeps: so a share never eats into the project itself.",
            11, C.Ink3, F.Regular, SIDE_W - 170)
    end)
    if econ.reserve > 0 then
        Look.field("Waiting", function()
            Style.money(econ.reserve, 13, C.UpInk)
            Style.text("sent by other projects: its next run's pool starts with it", 11, C.Ink3, F.Regular)
        end)
    end
    Gui:endContainer()
end

---@param ctx DockedContext
local function drawTransfer(ctx)
    Look.section("Transfer")
    Gui:beginVerticalContainer()
    Gui:setPadding(20, 10)
    Gui:setSpacing(10)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    local from, to = places(false), places(true)
    Look.field("From", function()
        local picked = Look.picker("transferFrom", labelOf(from, state.from), from, SIDE_W - 170)
        if picked then state.from = picked end
    end)
    Look.field("To", function()
        local picked = Look.picker("transferTo", labelOf(to, state.to), to, SIDE_W - 170)
        if picked then state.to = picked end
    end)
    Look.field("Amount", function()
        local amount = Look.stepper(state.amount, { 1000, 10000 }, 0, 90)
        if amount then state.amount = amount end
    end)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local ready = state.to ~= nil and state.to ~= state.from and state.amount > 0
    if Style.button("Transfer", 120, 32, ready and Style.Button.Primary or Style.Button.Off, 13) and ready then
        local source = state.from == "me" and "me" or operation(state.from)
        local target = state.to == "me" and "me" or operation(state.to)
        local moved = source and target and PlayerOperations:transfer(source, target, state.amount) or 0
        if moved > 0 then
            ctx.notify(string.format("Moved %s from %s to %s", Style.thousands(moved), labelOf(from, state.from), labelOf(to, state.to)))
        else
            ctx.notify("Nothing moved: the source holds less than that")
        end
    end
    Style.wrapped("A lump sum, for an urgent need: repairs, a ship to buy, a project that ran dry.", 11, C.Ink3, F.Regular, SIDE_W - 180)
    Gui:endContainer()
    Gui:endContainer()
end

---@param ctx DockedContext
local function drawSide(ctx)
    Style.beginPanel(SIDE_W, nil)
    Style.panelHead("Project money", nil)
    local op = operation(state.opId)
    if not op then
        for _, o in ipairs(PlayerOperations.operations) do
            if not o.draft then op = o break end
        end
        state.opId = op and op.id or nil
    end
    if op then drawMoney(ctx, op) end
    drawTransfer(ctx)
    Style.fill()
    Gui:beginStackContainer()
    Gui:setPadding(20, 12)
    Style.wrapped("A pool is money set aside: the credits stay in your account, and the pools say what they are for.",
        11, C.Ink3, F.Regular, SIDE_W - 40)
    Gui:endContainer()
    Style.endPanel()
end

---Draws the Funds view into the Projects screen's area.
---@param ctx DockedContext
function Funds.draw(ctx)
    if not PlayerManager:getPlayer() then return end
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    drawTiles()
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    drawPools()
    drawSide(ctx)
    Gui:endContainer()
    Gui:endContainer()
end

return Funds
