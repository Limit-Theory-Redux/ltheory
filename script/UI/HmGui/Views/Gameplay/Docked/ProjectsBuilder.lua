-- The Projects builder of the docked station screens, in BFett's layout, left to right:
--   Templates      the player's library, tabbed: Tasks and Projects (operations). ACTIVE marks one in
--                  use (a step of an operation that runs; an operation that runs) and stays while it
--                  is: the builder is a book of what is on or off, the live movement is on Running.
--   Combine        the chosen chain of tasks (slots 1 to 8 and more), its Then, + Add task, − Remove
--                  task and Form project, which turns the chain into a project of the library.
--   Task details   the chosen task: its kind and target, when it is done, how, who may take its
--                  contracts, which of the player's ships it takes, the money in and when it gives up.
--   Ships / Fleets the player's ships: what each works for (its project as a header, the project's
--                  steps under it on Show tasks), Assign project, edit and remove.
-- The data and the runs are `PlayerOperations`'; the ships `PlayerFleet`'s. Lists that walk the economy
-- and the checks built on them are read through `DockedCache`, not every frame.

local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
local PlayerStations = require("Modules.Player.Managers.PlayerStations")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local Registry = require("Core.ECS.Registry")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local Look = require("UI.HmGui.Views.Gameplay.Docked.ProjectsLook")
local EntityName = require("Shared.Helpers.EntityName")

-- Slow reads, through the cache (see `DockedCache`).
local function stations() return Cache.get("stations", PlayerOperations.stations, PlayerOperations) end
local function itemsWanted(stationId)
    return Cache.get("wanted:" .. tostring(stationId), PlayerOperations.itemsWanted, PlayerOperations, stationId)
end
local function hostileShips() return Cache.get("hostile", PlayerOperations.hostileShips, PlayerOperations) end
local function places() return Cache.get("places", PlayerOperations.places, PlayerOperations) end
local function quoteOf(task) return Cache.get("quote:" .. task.id, PlayerOperations.quoteOf, PlayerOperations, task) end
local function ownStations() return Cache.get("ownStations", PlayerStations.here) end
---@param id integer|nil
---@return { recipe: string, name: string, size: integer }[]
local function extensionsOf(id)
    local station = Registry:alive(id)
    return station and Cache.get("extensions:" .. id, ConstructionSites.extensions, station) or {}
end
local function fleetShips() return Cache.get("fleet", PlayerFleet.ships, PlayerFleet) end
local function taskProblem(task) return Cache.get("problem:" .. task.id, PlayerOperations.problem, PlayerOperations, task) end
local function operationProblem(op)
    return Cache.get("opProblem:" .. op.id, PlayerOperations.operationProblem, PlayerOperations, op)
end

local C = Style.Color
local F = Style.Font

local Builder = {}

-- What the player chose: the Templates tab, its Show and Sort, the operation in Combine (its chosen
-- slot and ticked slots), the task shown, the ships whose tasks are open, and a remove waiting for
-- its second click.
local state = {
    tab = "tasks", show = "all", sort = "library", opId = nil, slot = nil, ticked = {}, taskId = nil,
    openShips = {}, confirm = nil,
}

-- How many template rows show, the slots Combine shows at least, and the panels' widths.
local TEMPLATE_ROWS = 13
local MIN_SLOTS = 8
local TEMPLATES_W = 310
local COMBINE_W = 370
local SHIPS_W = 350
local GAP = 14
-- Task details takes the rest of the content area (1920 design pixels less the rail and padding): a
-- fixed width, as a stretching panel would take room the Ships column after it needs.
local DETAILS_W = 1920 - 236 - 40 - TEMPLATES_W - COMBINE_W - SHIPS_W - 3 * GAP - 8
-- The task editor's control column, beside its labels.
local CONTROL_W = 330

---Shows an operation (and one of its tasks) in the builder.
---@param opId integer|nil
---@param taskId integer|nil
function Builder.select(opId, taskId)
    state.opId, state.taskId, state.slot, state.ticked = opId, taskId, nil, {}
    if opId then
        local op = PlayerOperations:operation(opId)
        for i, id in ipairs(op and op.steps or {}) do
            if id == taskId then state.slot = i end
        end
    end
    Look.closePickers()
end

---@return PlayerOperation|nil
local function chosenOperation()
    local chosen = PlayerOperations:operation(state.opId)
    if chosen then return chosen end
    for _, op in ipairs(PlayerOperations.operations) do
        if not op.draft then
            state.opId = op.id
            return op
        end
    end
    return nil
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
    return name:match("^Build .- at (.+)$") or name:match("^Extend (.+): ") or name:match(" to (.+)$") or name:match("^Secure (.+)$") or name:match("^Guard (.+)$") or ""
end

------------------------------------------------------------------------------
-- Templates

-- Whether a template is in use: a task that is a step of a running operation, an operation running.
local function taskInUse(task) return PlayerOperations:taskActive(task) end
local function opInUse(op) return op.run ~= nil end

---The templates of the chosen tab, filtered by Show and ordered by Sort.
---@return table[] list, fun(entry: table): boolean inUse, fun(entry: table): string name
local function templates()
    local list, inUse, name = {}, taskInUse, function(t) return PlayerOperations:taskName(t) end
    if state.tab == "ops" then
        inUse, name = opInUse, function(o) return PlayerOperations:operationName(o) end
        for _, op in ipairs(PlayerOperations.operations) do
            if not op.draft then list[#list + 1] = op end
        end
    else
        for _, task in ipairs(PlayerOperations.tasks) do list[#list + 1] = task end
    end
    local shown = {}
    for i, entry in ipairs(list) do
        local on = inUse(entry)
        if state.show == "all" or (state.show == "on") == on then shown[#shown + 1] = { entry = entry, at = i, on = on } end
    end
    table.sort(shown, function(a, b)
        if state.sort == "on" and a.on ~= b.on then return a.on end
        if state.sort == "off" and a.on ~= b.on then return b.on end
        if state.sort == "az" then
            local na, nb = name(a.entry), name(b.entry)
            if na ~= nb then return na < nb end
        end
        return a.at < b.at
    end)
    local result = {}
    for i, s in ipairs(shown) do result[i] = s.entry end
    return result, inUse, name
end

local SORTS = { { "library", "Library order" }, { "on", "In use first" }, { "off", "Not in use first" }, { "az", "A to Z" } }

---@param ctx DockedContext
local function drawTemplates(ctx)
    Style.beginPanel(TEMPLATES_W, nil)
    Style.panelHead("Templates", nil)
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 10)
    Gui:setSpacing(8)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    local tab = Style.segmented({ { "tasks", "Tasks" }, { "ops", "Projects" } }, state.tab, 139, 32)
    if tab then
        state.tab = tab
        Look.closePickers()
    end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(6)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local show = Style.segmented({ { "all", "All" }, { "on", "In use" }, { "off", "Not in use" } }, state.show, nil, 26)
    if show then state.show = show end
    Gui:endContainer()
    local sortName = SORTS[1][2]
    for _, s in ipairs(SORTS) do if s[1] == state.sort then sortName = s[2] end end
    local sort = Look.picker("templateSort", "Sort: " .. sortName, SORTS, TEMPLATES_W - 32)
    if sort then state.sort = sort end
    -- The tab's tools.
    Gui:beginHorizontalContainer()
    Gui:setSpacing(6)
    if state.tab == "tasks" then
        if Style.button("+ Create task", nil, 28, Style.Button.Selected, 12) then
            state.taskId = PlayerOperations:newTask("Supply").id
        end
        local task = state.taskId and PlayerOperations:task(state.taskId)
        if Style.button("Copy", nil, 28, task and Style.Button.Plain or Style.Button.Off, 12) and task then
            state.taskId = PlayerOperations:copyTask(task).id
        end
        local used = task and #PlayerOperations:usersOf(task) > 0
        if Style.button("Delete", nil, 28, (task and not used) and Style.Button.Plain or Style.Button.Off, 12) and task and not used then
            PlayerOperations:deleteTask(task)
            state.taskId = nil
            ctx.notify("Task deleted")
        end
    else
        if Style.button("+ New project", nil, 28, Style.Button.Selected, 12) then
            local draft = PlayerOperations:newDraft()
            Builder.select(draft.id, nil)
            state.tab = "tasks"
            ctx.notify("A new chain: add tasks in Combine, then Form project")
        end
        local op = chosenOperation()
        local real = op and not op.draft
        if Style.button("Copy", nil, 28, real and Style.Button.Plain or Style.Button.Off, 12) and real then
            local copy = PlayerOperations:copyOperation(op)
            Builder.select(copy.id, copy.steps[1])
        end
        if Style.button("Delete", nil, 28, (real and not op.run) and Style.Button.Plain or Style.Button.Off, 12)
            and real and not op.run then
            PlayerOperations:deleteOperation(op)
            Builder.select(nil, nil)
            ctx.notify("Project deleted")
        end
    end
    Gui:endContainer()
    Gui:endContainer()
    Style.rule(C.Line)

    local list, inUse, name = templates()
    for i, entry in ipairs(list) do
        if i > TEMPLATE_ROWS then break end
        local selected = state.tab == "ops" and entry.id == state.opId or state.tab == "tasks" and entry.id == state.taskId
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(46)
        Gui:setPadding(16, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        local hover = Style.hover()
        Gui:setBackgroundColor(selected and C.HoloDim or (hover and C.PanelHi or C.Clear))
        -- The chosen row's bar, in every row (clear when not chosen) so the text never shifts.
        Style.rect(3, nil, selected and C.Holo or C.Clear)
        Style.gap(8, 0)
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(TEMPLATES_W - 32 - 76 - 11)
        Gui:setSpacing(3)
        Style.text(name(entry), 13, selected and C.Cyan or C.Ink, F.Medium)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(6)
        if state.tab == "ops" then
            Style.text(string.format("%s · %d task%s · %s", entry.code, #entry.steps, #entry.steps == 1 and "" or "s",
                entry.loop and "repeats" or "once"), 11, C.Ink3, F.Regular)
        else
            Look.kindLabel(entry.kind, 10)
            local where = taskWhere(entry)
            if where ~= "" then Style.text("· " .. where, 11, C.Ink3, F.Regular) end
        end
        Gui:endContainer()
        Gui:endContainer()
        -- ACTIVE in a column of its own, so a row keeps its size whether it shows or not.
        Gui:beginStackContainer()
        Gui:setFixedWidth(76)
        if inUse(entry) then
            Style.chip("ACTIVE", C.Cyan, nil, nil, 10)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        end
        Gui:endContainer()
        Gui:endContainer()
        Style.rule()
        if hover and Style.pressed() then
            if state.tab == "ops" then Builder.select(entry.id, entry.steps[1]) else state.taskId = entry.id end
        end
    end
    if #list > TEMPLATE_ROWS then
        Gui:beginStackContainer()
        Gui:setFixedHeight(30)
        Gui:setPadding(16, 0)
        Style.text(string.format("and %d more", #list - TEMPLATE_ROWS), 11, C.Ink3, F.Regular)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    elseif #list == 0 then
        Gui:beginStackContainer()
        Gui:setFixedHeight(40)
        Gui:setPadding(16, 0)
        Style.placeholder("Nothing here.", nil, 12)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    end
    Style.fill()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- Combine

---@param ctx DockedContext
---@param nav table
---@param op PlayerOperation
local function drawChainHead(ctx, nav, op)
    Gui:beginHorizontalContainer()
    Gui:setPadding(18, 10)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:beginVerticalContainer()
    Gui:setSpacing(3)
    if op.draft then
        Style.text("NEW CHAIN", 11, C.Warn, F.Semibold)
        Style.text("Not a project yet: Form project", 14, C.Ink2, F.Regular)
    else
        Style.text("PROJECT " .. op.code, 11, C.Ink3, F.Semibold)
        Style.wrapped(PlayerOperations:operationName(op), 15, C.Ink, F.Regular, COMBINE_W - 40)
    end
    Gui:endContainer()
    Gui:endContainer()
    -- Its state and Start / Stop, on a row of their own (a long name takes the row above).
    Gui:beginHorizontalContainer()
    Gui:setPaddingEx(18, 0, 18, 10)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if op.run then
        Style.chip("ACTIVE", C.Cyan, nil, nil, 10)
        if Style.button("Stop", 56, 28, Style.Button.Plain, 12) then
            PlayerOperations:stop(op.run)
            ctx.notify(string.format("%s stopped: its step's money in came back", op.code))
        end
    elseif not op.draft then
        local problem = operationProblem(op)
        if Style.button("Start", 60, 28, problem and Style.Button.Off or Style.Button.Primary, 12) and not problem then
            local run = PlayerOperations:start(op)
            ctx.notify(run and run.status == "running" and string.format("%s started: task 1 is running", op.code)
                or string.format("%s couldn't start: see its runs on Running", op.code))
        end
    end
    Gui:endContainer()
    local problem = not op.run and not op.draft and operationProblem(op)
    if problem then
        Gui:beginStackContainer()
        Gui:setPadding(18, 0)
        Gui:setFixedHeight(20)
        Style.text(problem, 12, C.Warn, F.Regular)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:endContainer()
    end
    Style.rule(C.Line)
end

---The chain's slots: a tick, the number (lit where the run is now), the task and, on the chosen slot,
---the arrows that move it.
---@param op PlayerOperation
local function drawSlots(op)
    local count = math.max(MIN_SLOTS, #op.steps + 1)
    local move = nil
    Gui:beginVerticalContainer()
    Gui:setPadding(12, 8)
    Gui:setSpacing(4)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    for i = 1, count do
        local task = op.steps[i] and PlayerOperations:task(op.steps[i])
        local now = op.run and op.run.step == i
        local selected = task and state.slot == i
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(task and 34 or 26)
        Gui:setSpacing(8)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        if task then
            -- A tick box: ticked tasks are what − Remove task takes out.
            local ticked = state.ticked[i]
            local clicked
            if ticked then clicked = Style.iconButton(Style.Icon.Check, 18, Style.Button.Selected)
            else clicked = Style.button("", 18, 18, Style.Button.Plain, 10) end
            if clicked then state.ticked[i] = not ticked or nil end
        else
            Style.gap(18, 0)
        end
        Style.cell(tostring(i), 18, 13, now and C.Cyan or C.Ink3, now and F.Semibold or F.Number, AlignHorizontal.Right)
        if task then
            Gui:beginHorizontalContainer()
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
            Gui:setPadding(8, 0)
            Gui:setSpacing(8)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            local hover = Style.hover()
            Gui:setBackgroundColor(selected and C.HoloDim or (hover and C.Raise or C.Clear))
            Gui:setBorderWidth(1)
            Gui:setBorderColor(selected and C.Holo or C.Line)
            if now then Style.rect(3, nil, C.Cyan) end
            Look.kindLabel(task.kind, 10)
            Style.text(PlayerOperations:taskName(task), 13, C.Ink, F.Regular)
            Style.fill()
            -- Where the chain comes round to, and a step whose next isn't the one below it.
            local roundTo = op.loop and op.loopFrom == i
            for k, f in pairs(op.flow or {}) do
                if type(f.next) == "number" and f.next <= k and f.next == i then roundTo = true end
            end
            if roundTo then Style.text("↺", 14, C.Cyan, F.Medium) end
            local own = PlayerOperations:flowOf(op, i)
            if own then
                Style.text(own.next == "stop" and "■" or string.format("→%d", own.next), 11, C.Warn, F.Number)
            end
            Gui:endContainer()
            if hover and Style.pressed() then state.slot, state.taskId = i, task.id end
            if selected then
                if Style.iconButton(Style.Icon.ArrowUp, 24, i > 1 and Style.Button.Plain or Style.Button.Off) and i > 1 then move = { i, i - 1 } end
                if Style.iconButton(Style.Icon.ArrowDown, 24, i < #op.steps and Style.Button.Plain or Style.Button.Off)
                    and i < #op.steps then move = { i, i + 1 } end
            end
        else
            Style.text("—", 12, C.Ink3, F.Regular)
        end
        Gui:endContainer()
    end
    Gui:endContainer()
    if move then
        PlayerOperations:swapSteps(op, move[1], move[2])
        state.slot, state.ticked = move[2], {}
    end
end

---@param ctx DockedContext
---@param nav table
local function drawCombine(ctx, nav)
    local op = chosenOperation()
    Style.beginPanel(COMBINE_W, nil)
    Style.panelHead("Combine", "tasks and projects")
    Gui:beginHorizontalContainer()
    Gui:setPadding(16, 10)
    Gui:setSpacing(6)
    local task = state.taskId and PlayerOperations:task(state.taskId)
    if Style.button("+ Add task", nil, 30, (op and task) and Style.Button.Plain or Style.Button.Off, 12) and op and task then
        -- After the chosen slot, or at the end.
        local at = PlayerOperations:insertStep(op, task.id, state.slot and state.slot + 1 or nil)
        state.slot, state.ticked = at, {}
    end
    local ticks = 0
    for _ in pairs(state.ticked) do ticks = ticks + 1 end
    local canRemove = op and (ticks > 0 or state.slot and op.steps[state.slot])
    if Style.button("− Remove task", nil, 30, canRemove and Style.Button.Plain or Style.Button.Off, 12) and canRemove then
        local remove = {}
        if ticks > 0 then for i in pairs(state.ticked) do remove[#remove + 1] = i end else remove[1] = state.slot end
        PlayerOperations:removeSteps(op, remove)
        state.slot, state.ticked = nil, {}
    end
    local formable = op and #op.steps > 0
    if Style.button(op and not op.draft and "Form new project" or "Form project", nil, 30,
        formable and Style.Button.Primary or Style.Button.Off, 12) and formable then
        local formed = PlayerOperations:form(op)
        if formed then
            Builder.select(formed.id, formed.steps[1])
            state.tab = "ops"
            ctx.notify(string.format("Project %s formed: assign it to a ship under Ships / Fleets, or Start it", formed.code))
        end
    end
    Gui:endContainer()
    Style.rule()
    if not op then
        Gui:beginStackContainer()
        Gui:setPadding(18, 18)
        Style.placeholder("No project chosen. Pick one under Templates › Projects, or start a new chain with + New project.",
            COMBINE_W - 40)
        Gui:endContainer()
        Style.fill()
        Style.endPanel()
        return
    end
    drawChainHead(ctx, nav, op)
    drawSlots(op)
    -- Then: once, or again from a task.
    if #op.steps > 0 then
        Gui:beginHorizontalContainer()
        Gui:setPadding(18, 6)
        Gui:setSpacing(10)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.text("THEN", 11, C.Ink3, F.Medium)
        -- After the last task: stop, or come round from a task for ever or a set number of rounds.
        local choices, current = { { "0:0", "Don't repeat" } }, "Don't repeat"
        for i = 1, #op.steps do
            for _, c in ipairs({ { 0, "" }, { 3, " (3 rounds)" }, { 5, " (5 rounds)" } }) do
                local label = string.format("Repeat from task %d%s", i, c[2])
                choices[#choices + 1] = { string.format("%d:%d", i, c[1]), label }
                if op.loop and op.loopFrom == i and (op.loopCycles or 0) == c[1] then current = label end
            end
        end
        local picked = Look.picker("then", current, choices, COMBINE_W - 90)
        if picked then
            local from, cycles = picked:match("(%d+):(%d+)")
            from, cycles = tonumber(from), tonumber(cycles)
            op.loop = from > 0
            if from > 0 then op.loopFrom, op.loopCycles = from, cycles > 0 and cycles or nil end
        end
        Gui:endContainer()
    end
    if not op.draft then
        -- Its money, in a line; set on Funds.
        local econ = PlayerOperations:econOf(op)
        Gui:beginHorizontalContainer()
        Gui:setPadding(18, 6)
        Gui:setSpacing(8)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.text("MONEY", 11, C.Ink3, F.Medium)
        local pool = op.run and op.run.pool
        Style.text(string.format("funds %s · keeps %s · %d rule%s%s", Style.thousands(econ.funds), Style.thousands(econ.float),
            #econ.rules, #econ.rules == 1 and "" or "s", pool and string.format(" · pool %s", Style.thousands(math.floor(pool.balance))) or ""),
            12, C.Ink2, F.Regular)
        Gui:endContainer()
        Gui:beginHorizontalContainer()
        Gui:setPaddingEx(18, 0, 18, 4)
        if Style.button("Money on Funds", nil, 24, Style.Button.Plain, 11) then nav.openFunds(op.id) end
        Gui:endContainer()
    end
    if op.run then
        local run = op.run
        Gui:beginHorizontalContainer()
        Gui:setPadding(18, 6)
        Gui:setSpacing(8)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.text(string.format("Running: task %d of %d, round %d", run.step, #run.steps, run.round), 12, C.Ink2, F.Regular)
        Style.fill()
        if run.project and Style.button("See it running", nil, 26, Style.Button.Plain, 12) then nav.openRunning(run.project) end
        Gui:endContainer()
    end
    Gui:beginStackContainer()
    Gui:setPadding(18, 8)
    Style.wrapped("Pick a task under Templates and press + Add task; tick tasks to remove several. A lit number is the task running now. Each task's next is the one below it. A running project keeps the tasks as they were when it started.",
        11, C.Ink3, F.Regular, COMBINE_W - 36)
    Gui:endContainer()
    Style.fill()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- Ships / Fleets

---@param ctx DockedContext
---@param nav table
local function drawShipsColumn(ctx, nav)
    Style.beginPanel(SHIPS_W, nil)
    Style.panelHead("Ships / Fleets", "your ships")
    local rows = fleetShips()
    Gui:beginHorizontalContainer()
    Gui:setPadding(16, 10)
    local filter = Style.segmented({ { "all", "All" }, { "on", "Assigned" }, { "off", "Unassigned" } }, state.shipFilter or "all", nil, 26)
    if filter then state.shipFilter = filter end
    Gui:endContainer()
    Style.rule()
    local op = chosenOperation()
    local canAssign = op and not op.draft and #op.steps > 0
    if #rows == 0 then
        Gui:beginStackContainer()
        Gui:setPadding(16, 16)
        Style.placeholder("No ships besides the one you fly. Buy one at a Shipyard, then assign projects to it here.",
            SHIPS_W - 32)
        Gui:endContainer()
    end
    Gui:beginVerticalContainer()
    Gui:setPadding(10, 8)
    Gui:setSpacing(8)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    for _, row in ipairs(rows) do
        local ship = row.ship
        local run = PlayerOperations:runOfShip(ship)
        local busy = run ~= nil or row.projectId ~= nil
        local filter = state.shipFilter or "all"
        if filter == "all" or (filter == "on") == busy then
            Gui:beginVerticalContainer()
            Gui:setPadding(10, 8)
            Gui:setSpacing(6)
            Gui:setBackgroundColor(run and Color(0.27, 0.64, 0.41, 0.07) or C.Clear)
            Gui:setBorderWidth(1)
            Gui:setBorderColor(run and Color(0.27, 0.64, 0.41, 0.6) or C.Line)
            Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
            Gui:beginHorizontalContainer()
            Gui:setSpacing(8)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.text(row.name, 14, C.Ink, F.Medium)
            Style.text(row.kind, 11, C.Ink3, F.Regular)
            Style.fill()
            Style.chip(busy and "ACTIVE" or "IDLE", busy and C.UpInk or C.Warn, nil, nil, 10)
            Gui:endContainer()
            if run then
                -- The project as a header; its tasks fold under it.
                local open = state.openShips[ship.id]
                Gui:beginHorizontalContainer()
                Gui:setPadding(8, 5)
                Gui:setSpacing(8)
                Gui:setBackgroundColor(C.HoloDim)
                Gui:setChildrenVerticalAlignment(AlignVertical.Center)
                Gui:beginVerticalContainer()
                Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
                Gui:setSpacing(4)
                Style.wrapped(run.name, 13, C.Ink, F.Medium, SHIPS_W - 60)
                Gui:beginHorizontalContainer()
                Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
                Gui:setChildrenVerticalAlignment(AlignVertical.Center)
                Style.text(string.format("task %d of %d%s", run.step, #run.steps, run.loop and " · repeats" or ""), 11, C.Ink3, F.Regular)
                Style.fill()
                if Style.button(open and "Hide tasks" or "Show tasks", nil, 24, Style.Button.Plain, 11) then
                    state.openShips[ship.id] = not open or nil
                end
                Gui:endContainer()
                Gui:endContainer()
                Gui:endContainer()
                if open then
                    Gui:beginVerticalContainer()
                    Gui:setPaddingEx(14, 0, 0, 0)
                    Gui:setSpacing(3)
                    for i, task in ipairs(run.steps) do
                        local now = i == run.step
                        Gui:beginHorizontalContainer()
                        Gui:setSpacing(8)
                        Style.cell(tostring(i), 16, 11, now and C.Cyan or C.Ink3, F.Number, AlignHorizontal.Right)
                        Style.text(PlayerOperations:taskName(task), 12, now and C.Cyan or C.Ink2, now and F.Medium or F.Regular)
                        Gui:endContainer()
                    end
                    Gui:endContainer()
                end
                Gui:beginHorizontalContainer()
                Gui:setSpacing(6)
                if Style.button("Edit", nil, 24, Style.Button.Plain, 11) then
                    Builder.select(run.operation.id, run.operation.steps[run.step])
                    state.tab = "ops"
                end
                if run.project and Style.button("See it running", nil, 24, Style.Button.Plain, 11) then nav.openRunning(run.project) end
                Style.fill()
                -- Removing takes a second click: the warning is the button itself.
                local sure = state.confirm == ship.id
                if Style.button(sure and "Sure? It stops working on it" or "Remove", nil, 24, sure and Style.Button.Selected or Style.Button.Plain, 11) then
                    if sure then
                        PlayerOperations:unassignShip(run.operation, ship)
                        state.confirm = nil
                        ctx.notify(string.format("%s left %s; the project goes on without it", row.name, run.operation.code))
                    else
                        state.confirm = ship.id
                    end
                end
                Gui:endContainer()
            elseif row.projectId then
                Style.text("Works for a project's contracts", 12, C.Ink2, F.Regular)
            else
                Gui:beginHorizontalContainer()
                Gui:setChildrenVerticalAlignment(AlignVertical.Center)
                Style.text(string.format("Idle · %s", row.activity), 12, C.Ink3, F.Regular)
                Style.fill()
                if Style.button("Assign project", nil, 26, canAssign and Style.Button.Plain or Style.Button.Off, 11) and canAssign then
                    local started = PlayerOperations:assignOperation(op, ship)
                    if started then
                        ctx.notify(string.format("%s assigned to %s", row.name, op.code))
                    else
                        ctx.notify(string.format("%s couldn't start: %s", op.code, PlayerOperations:operationProblem(op) or "see Running"))
                    end
                end
                Gui:endContainer()
            end
            Gui:endContainer()
        end
    end
    Gui:endContainer()
    Style.fill()
    Gui:beginStackContainer()
    Gui:setPadding(16, 10)
    Style.wrapped(canAssign and string.format("Assign project gives the ship %s: each of its tasks takes it, and the project starts if it isn't running.", op.code)
        or "Pick a formed project to assign it to a ship.", 11, C.Ink3, F.Regular, SHIPS_W - 32)
    Gui:endContainer()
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
            for _, station in ipairs(stations()) do
                local why = nil
                if kind == "Supply" and #itemsWanted(station.id) == 0 then why = "buys nothing now" end
                choices[#choices + 1] = { station.id, EntityName.of(station, "?"), why }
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
            for _, itemId in ipairs(itemsWanted(task.station)) do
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
            for _, ship in ipairs(hostileShips()) do
                choices[#choices + 1] = { ship.id, EntityName.of(ship, "?") }
            end
            local current = "Choose a target"
            if task.entity then current = (PlayerOperations:taskName(task):gsub("^Bounty on ", "")) end
            local picked = Look.picker("target", current, choices, CONTROL_W)
            if picked then task.entity = picked end
            Style.text("ships hostile to you (marauders) in the system", 11, C.Ink3, F.Regular)
        end)
    elseif kind == "BuildStation" then
        Look.field("Station", function()
            local choices = {}
            for _, id in ipairs(ConstructionSites.kinds()) do choices[#choices + 1] = { id, StationEconomies[id].name } end
            local chosen = StationEconomies[task.stationKind]
            local picked = Look.picker("stationKind", chosen and chosen.name or "Choose a kind", choices, CONTROL_W)
            if picked then task.stationKind = picked end
        end)
        Look.field("Beside", function()
            local choices, current = PlayerOperations:placesFor(task, places()), "Choose a place"
            for _, c in ipairs(choices) do if c[1] == task.place then current = c[2] end end
            local picked = Look.picker("place", current, choices, CONTROL_W)
            if picked then task.place = picked end
        end)
    elseif kind == "ExpandStation" then
        Look.field("Station", function()
            local choices = {}
            for _, station in ipairs(ownStations()) do choices[#choices + 1] = { station.id, EntityName.of(station, "?") } end
            local picked = Look.picker("station", EntityName.of(task.station, "Choose a station"), choices, CONTROL_W)
            if picked then
                task.station = picked
                PlayerOperations:fillTarget(task)
            end
        end)
        Look.field("Module", function()
            local choices, current = {}, "Choose a module"
            for _, option in ipairs(extensionsOf(task.station)) do
                local label = option.size > 1 and string.format("%s, to size %d", option.name, option.size) or option.name
                choices[#choices + 1] = { option.recipe, label }
                if option.recipe == task.recipe then current = label end
            end
            local picked = Look.picker("recipe", current, choices, CONTROL_W)
            if picked then task.recipe = picked end
        end)
    elseif kind == "BuildShip" or kind == "Fleet" then
        Look.field("Ship", function()
            local choices = {}
            for _, role in ipairs(PlayerOperations:roles()) do
                local _, level = PlayerOperations:roleBarred(role)
                choices[#choices + 1] = { role, level and string.format("%s (needs %s standing)", role, level) or role }
            end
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

---What a building task costs, all told and for what.
---@param task PlayerTask
local function drawCost(task)
    Look.field("Cost", function()
        local quote = quoteOf(task)
        if not quote then
            Style.text("–", 13, C.Ink3, F.Regular)
            return
        end
        Style.money(quote.total, 15, C.Ink)
        local parts = { string.format("goods %s", Style.thousands(quote.purchases)),
            string.format("haulage %s", Style.thousands(quote.fees)) }
        if quote.crew > 0 then parts[#parts + 1] = string.format("a construction ship %s", Style.thousands(quote.crew)) end
        if quote.depot > 0 then parts[#parts + 1] = string.format("a building depot %s", Style.thousands(quote.depot)) end
        if quote.permit > 0 then
            parts[#parts + 1] = string.format("a permit from %s %s", EntityName.of(quote.holder, "the realm"),
                Style.thousands(quote.permit))
        end
        if quote.capital > 0 then
            parts[#parts + 1] = string.format("%s to open with, which stays the station's", Style.thousands(quote.capital))
        end
        local text = table.concat(parts, ", ") .. ". What is left over comes back."
        if quote.ownDrones then
            text = text .. " Your own drones will build this. If they leave, you pay for a construction ship."
        end
        Style.wrapped(text, 11, C.Ink3, F.Regular, CONTROL_W)
    end)
end

---The player's ships as toggles: those on assigned to the task's project while it runs.
---@param task PlayerTask
local function drawShips(task)
    Look.field("Your ships", function()
        local ships = fleetShips()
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
    Style.beginPanel(DETAILS_W, nil)
    Style.panelHead("Task details", nil)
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
    if op and state.slot and op.steps[state.slot] == task.id then
        Style.text(string.format("TASK %d OF %s", state.slot, op.code), 11, C.Ink3, F.Semibold)
    end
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
    Look.field("Run", function()
        -- BFett's IF: a step that runs only when its done condition doesn't hold yet as its turn comes.
        local picked = Style.segmented({ { "always", "Always" }, { "notDone", "Only if not done yet" } },
            task.runIf or "always", nil, 28)
        if picked then task.runIf = picked ~= "always" and picked or nil end
        if task.runIf then
            local now = PlayerOperations:alreadyDone(task)
            Style.wrapped(now and "Done as things stand: its turn would be skipped now." or
                "Not done as things stand: it would run now.", 11, now and C.Warn or C.Ink3, F.Regular, CONTROL_W)
        end
    end)
    -- A step's THEN and its loop, when the task is shown as a step of the chosen project.
    if op and state.slot and op.steps[state.slot] == task.id then
        local i, n = state.slot, #op.steps
        local own = PlayerOperations:flowOf(op, i)
        Look.field("Then", function()
            local choices = { { "next", i < n and "Next task (below it)" or (op.loop and "The project's Then" or "Stop (last task)") } }
            for k = 1, n do
                if k ~= i + 1 then choices[#choices + 1] = { k, string.format("Execute task %d", k) } end
            end
            choices[#choices + 1] = { "stop", "Stop the project" }
            local current = choices[1][2]
            if own then current = own.next == "stop" and "Stop the project" or string.format("Execute task %d", own.next) end
            local picked = Look.picker("stepThen", current, choices, CONTROL_W)
            if picked then
                if picked == "next" then PlayerOperations:setNext(op, i, nil)
                else PlayerOperations:setNext(op, i, picked, own and own.cycles or nil) end
            end
        end)
        if own and type(own.next) == "number" and own.next <= i then
            Look.field("Loop", function()
                local picked = Style.segmented({ { 0, "Forever" }, { 3, "3 times" }, { 5, "5 times" } }, own.cycles or 0, nil, 28)
                if picked then own.cycles = picked > 0 and picked or nil end
                Style.wrapped(own.cycles and string.format("Back to task %d until this task has run %d times, then on to the next task.", own.next, own.cycles)
                    or string.format("Back to task %d every time: it keeps coming round.", own.next), 11, C.Ink3, F.Regular, CONTROL_W)
            end)
        end
    end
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
    -- A building asks anyone to bring its goods, costs what it costs, and gives up by itself.
    if info and info.built then
        drawCost(task)
        local problem = taskProblem(task)
        if problem then Style.wrapped(problem, 12, C.Warn, F.Regular, 420) end
        Gui:endContainer()
        Style.fill()
        Style.endPanel()
        return
    end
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
            text = string.format("pays up to %d a unit delivered (the fee's cap is a fifth of the start price, more "
                .. "where it is lawless); what's left comes back", PlayerOperations:haulFeeFor(task))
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
    local problem = taskProblem(task)
    if problem then Style.wrapped(problem, 12, C.Warn, F.Regular, 420) end
    Gui:endContainer()
    Style.fill()

    Style.endPanel()
end

------------------------------------------------------------------------------

---Draws the builder into the Projects screen's area.
---@param ctx DockedContext
---@param nav table `openRunning(project)`
function Builder.draw(ctx, nav)
    if not PlayerManager:getPlayer() then return end
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    drawTemplates(ctx)
    drawCombine(ctx, nav)
    drawTaskEditor(ctx)
    drawShipsColumn(ctx, nav)
    Gui:endContainer()
end

return Builder
