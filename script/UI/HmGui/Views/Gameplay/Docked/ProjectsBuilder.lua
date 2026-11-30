-- The Projects builder of the docked station screens: the player's library of operations and tasks,
-- the chosen operation (its steps in order, run once or in a loop, its runs) and the chosen task's
-- editor (its kind and target, when it is done, how, who may work on it, which of the player's ships
-- it takes, the money it puts in and when it gives up). Building and starting happen here; what runs is followed on Running.
--
-- Laid out like the docked layouts' Projects builder: the library on the left, the operation in the
-- middle, the task on the right. The data and the runs are `PlayerOperations`'.

local NameComponent = require("Modules.Core.Components.NameComponent")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Look = require("UI.HmGui.Views.Gameplay.Docked.ProjectsLook")

local C = Style.Color
local F = Style.Font

local Builder = {}

-- What the player chose: the library's list, the operation and the task shown, and whether the
-- list of tasks to add as a step is open.
local state = { library = "operations", opId = nil, taskId = nil, adding = false }

-- How many library entries and runs the lists show.
local LIBRARY_ROWS = 14
local RUN_ROWS = 5
-- The task editor's control column, beside its labels.
local CONTROL_W = 340

---Shows an operation (and one of its tasks) in the builder.
---@param opId integer|nil
---@param taskId integer|nil
function Builder.select(opId, taskId)
    state.opId, state.taskId, state.adding = opId, taskId, false
    Look.closePickers()
end

---@return PlayerOperation|nil
local function chosenOperation()
    for _, op in ipairs(PlayerOperations.operations) do
        if op.id == state.opId then return op end
    end
    local first = PlayerOperations.operations[1]
    state.opId = first and first.id or nil
    return first
end

---@param op PlayerOperation|nil
---@return PlayerTask|nil
local function chosenTask(op)
    local task = state.taskId and PlayerOperations:task(state.taskId)
    if task then return task end
    task = op and op.steps[1] and PlayerOperations:task(op.steps[1]) or PlayerOperations.tasks[1]
    state.taskId = task and task.id or nil
    return task
end

---A task's target in a few words, for lists: its station, role or ship.
---@param task PlayerTask
---@return string
local function taskWhere(task)
    local name = PlayerOperations:taskName(task)
    return name:match(" to (.+)$") or name:match("^Secure (.+)$") or name:match("^Guard (.+)$") or ""
end

------------------------------------------------------------------------------
-- The library

---@param nav table
local function drawLibrary(nav)
    Style.beginPanel(300, nil)
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 12)
    Gui:setSpacing(8)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    local pick = Style.segmented({ { "operations", "Operations" }, { "tasks", "Tasks" } }, state.library, 134, 30)
    if pick then state.library = pick end
    local count = state.library == "operations" and #PlayerOperations.operations or #PlayerOperations.tasks
    Style.text(string.format("%d %s", count, state.library), 11, C.Ink3, F.Regular)
    Gui:endContainer()
    Style.rule(C.Line)

    local function row(selected, title, add, active)
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(48)
        Gui:setPadding(16, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        local hover = Style.hover()
        Gui:setBackgroundColor(selected and C.HoloDim or (hover and C.PanelHi or C.Clear))
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(196)
        Gui:setSpacing(3)
        Style.text(title, 13, selected and C.Cyan or C.Ink, F.Medium)
        add()
        Gui:endContainer()
        Style.fill()
        if active then Style.chip("ACTIVE", C.Cyan, nil, nil, 10) end
        Gui:endContainer()
        Style.rule()
        return hover and Style.pressed()
    end

    if state.library == "operations" then
        for i, op in ipairs(PlayerOperations.operations) do
            if i > LIBRARY_ROWS then break end
            local clicked = row(op.id == state.opId, PlayerOperations:operationName(op), function()
                Style.text(string.format("%s · %d step%s · %s", op.code, #op.steps, #op.steps == 1 and "" or "s",
                    op.loop and "loop" or "once"), 11, C.Ink3, F.Regular)
            end, op.run ~= nil)
            if clicked then Builder.select(op.id, op.steps[1]) end
        end
    else
        for i, task in ipairs(PlayerOperations.tasks) do
            if i > LIBRARY_ROWS then break end
            local clicked = row(task.id == state.taskId, PlayerOperations:taskName(task), function()
                Gui:beginHorizontalContainer()
                Gui:setSpacing(6)
                Look.kindLabel(task.kind, 10)
                local where = taskWhere(task)
                if where ~= "" then Style.text("· " .. where, 11, C.Ink3, F.Regular) end
                Gui:endContainer()
            end, PlayerOperations:taskActive(task))
            if clicked then state.taskId = task.id end
        end
    end
    if count > LIBRARY_ROWS then
        Gui:beginStackContainer()
        Gui:setFixedHeight(30)
        Gui:setPadding(16, 0)
        Style.text(string.format("and %d more", count - LIBRARY_ROWS), 11, C.Ink3, F.Regular)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    end
    Style.fill()
    Gui:beginStackContainer()
    Gui:setPadding(16, 14)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    if state.library == "operations" then
        if Style.button("+ New operation", nil, 34, Style.Button.Plain, 13) then
            local op = PlayerOperations:newOperation()
            Builder.select(op.id, nil)
        end
    else
        if Style.button("+ New task", nil, 34, Style.Button.Plain, 13) then
            state.taskId = PlayerOperations:newTask("Supply").id
        end
    end
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:endContainer()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- The operation

---@param ctx DockedContext
---@param nav table
---@param op PlayerOperation
local function drawOperationHead(ctx, nav, op)
    Gui:beginHorizontalContainer()
    Gui:setPadding(20, 14)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:beginVerticalContainer()
    Gui:setSpacing(4)
    Style.text("OPERATION " .. op.code, 11, C.Ink3, F.Semibold)
    Style.text(PlayerOperations:operationName(op), 18, C.Ink, F.Regular)
    Gui:endContainer()
    Style.fill()
    if op.run then
        Style.chip("RUNNING", C.Cyan, nil, nil, 11)
        if Style.button("Stop", 70, 30, Style.Button.Plain, 13) then
            PlayerOperations:stop(op.run)
            ctx.notify(string.format("%s stopped: its step's money in came back", op.code))
        end
    else
        local problem = PlayerOperations:operationProblem(op)
        if Style.button("Start", 80, 30, problem and Style.Button.Off or Style.Button.Primary, 13) and not problem then
            local run = PlayerOperations:start(op)
            if run and run.status == "running" then
                ctx.notify(string.format("%s started: step 1 is running", op.code))
            else
                ctx.notify(string.format("%s couldn't start: see its runs", op.code))
            end
        end
    end
    if Style.button("Copy", 64, 30, Style.Button.Plain, 13) then
        local copy = PlayerOperations:copyOperation(op)
        Builder.select(copy.id, copy.steps[1])
    end
    if Style.button("Delete", 70, 30, op.run and Style.Button.Off or Style.Button.Plain, 13) and not op.run then
        PlayerOperations:deleteOperation(op)
        Builder.select(nil, nil)
    end
    Gui:endContainer()
    local problem = not op.run and PlayerOperations:operationProblem(op)
    if problem then
        Gui:beginStackContainer()
        Gui:setPadding(20, 0)
        Gui:setFixedHeight(22)
        Style.text(problem, 12, C.Warn, F.Regular)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:endContainer()
    end
    Style.rule(C.Line)
end

---@param nav table
---@param op PlayerOperation
local function drawSettings(nav, op)
    Look.section("Settings")
    Gui:beginHorizontalContainer()
    Gui:setPadding(20, 10)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local loop = Style.segmented({ { false, "Once" }, { true, "Loop" } }, op.loop, 64, 28)
    if loop ~= nil then op.loop = loop end
    if op.loop then
        Style.text("from step", 13, C.Ink2, F.Regular)
        local from = Look.stepper(op.loopFrom, { 1 }, 1, 40)
        if from then op.loopFrom = math.min(math.max(1, #op.steps), from) end
    end
    Style.text("· each step's next is the one below it", 12, C.Ink3, F.Regular)
    Gui:endContainer()
    if op.run then
        local run = op.run
        Gui:beginHorizontalContainer()
        Gui:setPadding(20, 4)
        Gui:setSpacing(10)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.text(string.format("Running: step %d of %d, round %d, since %s. The run keeps the steps as they were when it started.",
            run.step, #run.steps, run.round, Look.clock(run.startedAt)), 12, C.Ink2, F.Regular)
        Style.fill()
        if run.project and Style.button("See it running", nil, 26, Style.Button.Plain, 12) then
            nav.openRunning(run.project)
        end
        Gui:endContainer()
    end
end

---@param op PlayerOperation
local function drawSteps(op)
    Look.section("Steps", function() Style.text(tostring(#op.steps), 11, C.Ink3, F.Number) end)
    if #op.steps == 0 then
        Gui:beginStackContainer()
        Gui:setFixedHeight(44)
        Gui:setPadding(20, 0)
        Style.text("No steps yet: add a task from the library, or a new one.", 13, C.Ink3, F.Regular)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    end
    local move = nil
    for i, id in ipairs(op.steps) do
        local task = PlayerOperations:task(id)
        if task then
            local selected = task.id == state.taskId
            local running = op.run and op.run.step == i
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(52)
            Gui:setPadding(20, 0)
            Gui:setSpacing(12)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            local hover = Style.hover()
            Gui:setBackgroundColor(selected and C.HoloDim or (hover and C.PanelHi or C.Clear))
            Style.icon(Style.Icon.Bars, 11, C.Ink3)
            Style.cell(tostring(i), 16, 13, running and C.Cyan or C.Ink3, F.Number)
            Gui:beginVerticalContainer()
            Gui:setSpacing(3)
            Gui:beginHorizontalContainer()
            Gui:setSpacing(8)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Look.kindLabel(task.kind)
            Style.text(PlayerOperations:taskName(task), 14, C.Ink, F.Medium)
            if running then Style.chip("NOW", C.Cyan, nil, nil, 10) end
            Gui:endContainer()
            Style.text(PlayerOperations:doneText(task), 11, C.Ink3, F.Regular)
            Gui:endContainer()
            Style.fill()
            if Style.iconButton(Style.Icon.ArrowUp, 26, i > 1 and Style.Button.Plain or Style.Button.Off) and i > 1 then
                move = { i, i - 1 }
            end
            if Style.iconButton(Style.Icon.ArrowDown, 26, i < #op.steps and Style.Button.Plain or Style.Button.Off)
                and i < #op.steps then
                move = { i, i + 1 }
            end
            if Style.iconButton(Style.Icon.XMark, 26, Style.Button.Plain) then move = { i } end
            Gui:endContainer()
            Style.rule()
            if hover and Style.pressed() then state.taskId = task.id end
        end
    end
    if move then
        if move[2] then
            op.steps[move[1]], op.steps[move[2]] = op.steps[move[2]], op.steps[move[1]]
        else
            table.remove(op.steps, move[1])
        end
        op.loopFrom = math.min(op.loopFrom, math.max(1, #op.steps))
    end

    -- Adding a step: a task from the library, or a new one.
    Gui:beginHorizontalContainer()
    Gui:setPadding(20, 10)
    Gui:setSpacing(8)
    if Style.button("Add step", 110, 30, state.adding and Style.Button.Selected or Style.Button.Plain, 13) then
        state.adding = not state.adding
    end
    if Style.button("+ New task", 110, 30, Style.Button.Plain, 13) then
        local task = PlayerOperations:newTask("Supply")
        op.steps[#op.steps + 1] = task.id
        state.taskId, state.adding = task.id, false
    end
    Gui:endContainer()
    if state.adding then
        Gui:beginVerticalContainer()
        Gui:setPaddingEx(20, 0, 20, 10)
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
        Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
        for i, task in ipairs(PlayerOperations.tasks) do
            if i > 8 then break end
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(28)
            Gui:setPadding(10, 0)
            Gui:setSpacing(8)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            local hover = Style.hover()
            Gui:setBackgroundColor(hover and C.HoloDim or C.PanelHi)
            Look.kindLabel(task.kind, 10)
            Style.text(PlayerOperations:taskName(task), 13, C.Ink, F.Regular)
            Gui:endContainer()
            if hover and Style.pressed() then
                op.steps[#op.steps + 1] = task.id
                state.taskId, state.adding = task.id, false
            end
        end
        Gui:endContainer()
    end
end

---@param nav table
---@param op PlayerOperation
local function drawRuns(nav, op)
    Look.section("Runs")
    local runs = {}
    for _, run in ipairs(PlayerOperations:runs()) do
        if run.operation == op then table.insert(runs, 1, run) end
    end
    if #runs == 0 then
        Gui:beginStackContainer()
        Gui:setPadding(20, 10)
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
        Style.wrapped("Not run yet. Start runs step 1 now, under your name: each step is a project of yours, its money in held in escrow out of your account, and a step that's done starts the next.",
            12, C.Ink3, F.Regular, 640)
        Gui:endContainer()
        return
    end
    Style.columnHeads({ { "Started", 90 }, { "Step", 70 }, { "Round", 70 }, { "Status", 110 }, { "Last", nil } }, 20)
    for i, run in ipairs(runs) do
        if i > RUN_ROWS then break end
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(30)
        Gui:setPadding(20, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        local hover = Style.hover()
        Gui:setBackgroundColor(hover and C.PanelHi or C.Clear)
        Style.cell(Look.clock(run.startedAt), 90, 12, C.Ink2, F.Number)
        Style.cell(string.format("%d/%d", run.step, #run.steps), 70, 12, C.Ink, F.Number)
        Style.cell(tostring(run.round), 70, 12, C.Ink, F.Number)
        Gui:beginStackContainer()
        Gui:setFixedWidth(110)
        Look.statusDot(run.status)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
        local last = run.log[#run.log]
        Style.text(last and last.text or "", 12, C.Ink2, F.Regular)
        Gui:endContainer()
        if hover and Style.pressed() and run.project then nav.openRunning(run.project) end
    end
end

---@param ctx DockedContext
---@param nav table
local function drawOperation(ctx, nav)
    local op = chosenOperation()
    Style.beginPanel(nil, nil)
    if not op then
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:setSpacing(12)
        Style.text("No operations yet.", 14, C.Ink3, F.Regular)
        if Style.button("+ New operation", 160, 34, Style.Button.Plain, 13) then
            Builder.select(PlayerOperations:newOperation().id, nil)
        end
        Gui:endContainer()
        Style.endPanel()
        return
    end
    drawOperationHead(ctx, nav, op)
    drawSettings(nav, op)
    drawSteps(op)
    drawRuns(nav, op)
    Style.fill()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- The task

---@param task PlayerTask
local function drawTarget(task)
    local kind = task.kind
    if kind == "Supply" or kind == "Secure" or kind == "Guard" then
        Look.field("Station", function()
            local choices = {}
            for _, station in ipairs(PlayerOperations:stations()) do
                local why = nil
                if kind == "Supply" and #PlayerOperations:itemsWanted(station.id) == 0 then why = "buys nothing now" end
                local name = station:get(NameComponent)
                choices[#choices + 1] = { station.id, name and name:getName() or "?", why }
            end
            local current = "Choose a station"
            for _, c in ipairs(choices) do if c[1] == task.station then current = c[2] end end
            local picked = Look.picker("station", current, choices, CONTROL_W)
            if picked then
                task.station = picked
                PlayerOperations:fillTarget(task)
            end
        end)
    end
    if kind == "Supply" then
        Look.field("Item", function()
            local choices = {}
            for _, itemId in ipairs(PlayerOperations:itemsWanted(task.station)) do
                choices[#choices + 1] = { itemId, PlayerTrade:itemName(itemId) }
            end
            local current = task.item and PlayerTrade:itemName(task.item) or "Choose an item"
            local picked = Look.picker("item", current, choices, CONTROL_W)
            if picked then task.item = picked end
        end)
        Look.field("Amount", function()
            local amount = Look.stepper(task.amount, { 1, 10, 100 }, 1, 64)
            if amount then task.amount = amount end
            Style.text("more than the station holds when the step starts", 11, C.Ink3, F.Regular)
        end)
    elseif kind == "Destroy" then
        Look.field("Target", function()
            local choices = {}
            for _, ship in ipairs(PlayerOperations:hostileShips()) do
                local name = ship:get(NameComponent)
                choices[#choices + 1] = { ship.id, name and name:getName() or "?" }
            end
            local current = "Choose a target"
            if task.entity then current = (PlayerOperations:taskName(task):gsub("^Bounty on ", "")) end
            local picked = Look.picker("target", current, choices, CONTROL_W)
            if picked then task.entity = picked end
            Style.text("ships hostile to you (marauders) in the system", 11, C.Ink3, F.Regular)
        end)
    elseif kind == "BuildShip" or kind == "Fleet" then
        Look.field("Ship", function()
            local choices = {}
            for _, role in ipairs(PlayerOperations:roles()) do choices[#choices + 1] = { role, role } end
            local picked = Look.picker("role", task.role or "Choose a ship", choices, CONTROL_W)
            if picked then task.role = picked end
        end)
        if kind == "Fleet" then
            Look.field("Keep", function()
                local count = Look.stepper(task.amount, { 1 }, 1, 50)
                if count then task.amount = count end
            end)
        end
    elseif kind == "Escort" then
        Look.field("For", function()
            local minutes = Look.stepper(task.amount, { 1, 10 }, 1, 64)
            if minutes then task.amount = math.min(minutes, 120) end
            Style.text("minutes: escorts fly with the ship you fly", 11, C.Ink3, F.Regular)
        end)
    end
end

---The player's ships as toggles: those on assigned to the task's project while it runs.
---@param task PlayerTask
local function drawShips(task)
    Look.field("Your ships", function()
        local ships = PlayerFleet:ships()
        if #ships == 0 then
            Style.text("none beside the one you fly", 12, C.Ink3, F.Regular)
            return
        end
        Gui:beginVerticalContainer()
        Gui:setSpacing(6)
        for _, row in ipairs(ships) do
            local on = PlayerOperations:hasShip(task, row.ship)
            if Style.button(row.name, CONTROL_W, 26, on and Style.Button.Selected or Style.Button.Plain, 12) then
                PlayerOperations:toggleShip(task, row.ship)
            end
        end
        Gui:endContainer()
        Style.wrapped("A ship chosen works this step's project only while it runs, whatever its orders.",
            11, C.Ink3, F.Regular, CONTROL_W)
    end)
end

-- What the takers choices mean for the player, who owns only the ship they fly and has no faction.
local TAKERS = {
    { ProjectDefs.Takers.Own, "Own ships", "Only ships you own: the one you fly and your fleet." },
    { ProjectDefs.Takers.Allied, "Allied", "Your faction's captains: you have no faction, so nobody." },
    { ProjectDefs.Takers.Anyone, "Anyone", "Any captain not hostile to you." },
}

---@param ctx DockedContext
local function drawTaskEditor(ctx)
    local op = chosenOperation()
    local task = chosenTask(op)
    Style.beginPanel(490, nil)
    if not task then
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Style.text("Choose a step or a task.", 14, C.Ink3, F.Regular)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        Style.endPanel()
        return
    end
    local info = PlayerOperations:kindInfo(task.kind)

    -- Head: the kind, whether it runs for the player in the code, and the task's name.
    Gui:beginVerticalContainer()
    Gui:setPadding(20, 14)
    Gui:setSpacing(4)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(10)
    Look.kindLabel(task.kind)
    if info and info.unavailable then
        Style.text("NOT FOR YOU YET", 11, C.Warn, F.Semibold)
    else
        Style.text("IN THE CODE", 11, C.Cyan, F.Semibold)
    end
    Gui:endContainer()
    Style.text(PlayerOperations:taskName(task), 16, C.Ink, F.Medium)
    Gui:endContainer()
    Style.rule(C.Line)

    local users = PlayerOperations:usersOf(task)
    if #users > 0 then
        Gui:beginStackContainer()
        Gui:setPadding(12, 8)
        Gui:setMargin(16, 10)
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
        Gui:setBackgroundColor(C.WarnDim)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(Color(C.Warn.r, C.Warn.g, C.Warn.b, 0.5))
        local active = PlayerOperations:taskActive(task)
        Style.wrapped(string.format("%sUsed by %d operation%s. A running operation keeps the step as it was when it started; changes apply to its next run.",
            active and "ACTIVE. " or "", #users, #users == 1 and "" or "s"), 12, C.Ink, F.Regular, 400)
        Gui:endContainer()
    end

    Gui:beginVerticalContainer()
    Gui:setPadding(20, 12)
    Gui:setSpacing(10)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Look.field("Kind", function()
        local choices = {}
        for _, kind in ipairs(PlayerOperations.Kinds) do
            choices[#choices + 1] = { kind.id, kind.name, kind.unavailable and "not for you yet" or nil }
        end
        local picked = Look.picker("kind", info and info.name or task.kind, choices, CONTROL_W)
        if picked and picked ~= task.kind then
            task.kind = picked
            PlayerOperations:fillTarget(task)
        end
        if info and info.unavailable then Style.wrapped(info.unavailable, 11, C.Warn, F.Regular, CONTROL_W) end
    end)
    drawTarget(task)
    Look.field("Done when", function()
        Style.wrapped(PlayerOperations:doneText(task), 13, C.Ink, F.Regular, CONTROL_W)
        Style.wrapped(PlayerOperations:conditionText(task), 11, C.Ink3, F.Number, CONTROL_W)
    end)
    Look.field("How", function()
        local def = ProjectDefs.get(task.kind)
        for i, method in ipairs(def and def.methods or {}) do
            Gui:beginHorizontalContainer()
            Gui:setSpacing(8)
            Gui:setChildrenVerticalAlignment(AlignVertical.Top)
            Style.text(tostring(i), 12, C.Holo, F.Number)
            Style.wrapped(PlayerOperations.MethodText[method] or method, 12, C.Ink2, F.Regular, CONTROL_W - 24)
            Gui:endContainer()
        end
    end)
    Look.field("Public", function()
        local picked = Style.segmented({ { TAKERS[1][1], TAKERS[1][2] }, { TAKERS[2][1], TAKERS[2][2] },
            { TAKERS[3][1], TAKERS[3][2] } }, task.takers, 106, 28)
        if picked then task.takers = picked end
        for _, t in ipairs(TAKERS) do
            if t[1] == task.takers then Style.wrapped(t[3], 11, C.Ink3, F.Regular, CONTROL_W) end
        end
    end)
    drawShips(task)
    Look.field("Money in", function()
        local budget = Look.stepper(task.budget, { 100, 1000 }, 0, 76)
        if budget then task.budget = budget end
        local text = "from your account each run, held in escrow; what's left comes back"
        if task.kind == "Supply" then
            text = string.format("pays up to %d a unit delivered (the fee's cap is a fifth of the start price); what's left comes back",
                PlayerOperations:haulFeeFor(task))
        elseif task.kind == "Destroy" then
            text = "the bounty, paid to whoever hit the target last"
        elseif task.kind == "Guard" then
            text = "a start; guards top it up from your account as it runs low"
        end
        Style.wrapped(text, 11, C.Ink3, F.Regular, CONTROL_W)
    end)
    Look.field("Give up", function()
        local options = {}
        for i, g in ipairs(PlayerOperations.GiveUp) do options[i] = { g[1] or false, g[2] } end
        local picked = Style.segmented(options, task.giveUpS or false, nil, 28)
        if picked ~= nil then task.giveUpS = picked or nil end
    end)
    local problem = PlayerOperations:problem(task)
    if problem then Style.wrapped(problem, 12, C.Warn, F.Regular, 420) end
    Gui:endContainer()
    Style.fill()

    Style.rule(C.Line)
    Gui:beginHorizontalContainer()
    Gui:setPadding(20, 12)
    Gui:setSpacing(8)
    if Style.button("Copy task", 100, 30, Style.Button.Plain, 13) then
        state.taskId = PlayerOperations:copyTask(task).id
    end
    Style.fill()
    local used = #users > 0
    if Style.button(used and "In use" or "Delete task", 110, 30, used and Style.Button.Off or Style.Button.Plain, 13)
        and not used then
        PlayerOperations:deleteTask(task)
        state.taskId = nil
        ctx.notify("Task deleted")
    end
    Gui:endContainer()
    Style.endPanel()
end

------------------------------------------------------------------------------

---Draws the builder into the Projects screen's area.
---@param ctx DockedContext
---@param nav table `openRunning(project)`
function Builder.draw(ctx, nav)
    if not PlayerManager:getPlayer() then return end
    PlayerOperations:seed()
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    drawLibrary(nav)
    drawOperation(ctx, nav)
    drawTaskEditor(ctx)
    Gui:endContainer()
end

return Builder
