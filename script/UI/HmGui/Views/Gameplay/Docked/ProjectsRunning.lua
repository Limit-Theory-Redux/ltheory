-- The Projects running view of the docked station screens: every project in the system as one table,
-- the player's and everyone else's, compact enough for many. Presets pick what it lists (the
-- player's open projects, everyone's, what needs attention, industry, security, ended), kind chips
-- filter it, it groups by operation, owner or kind, sorts by a column, scrolls with the wheel, and
-- opens a project's sub-projects under it. The chosen project's drawer shows its money, its contract,
-- its breakdown and its operation's log, with Stop and Add funds for the player's own.
--
-- The data is the projects themselves (`ProjectManager`), named and measured by `PlayerOperations`.

local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerContracts = require("Modules.Player.Managers.PlayerContracts")
local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local Look = require("UI.HmGui.Views.Gameplay.Docked.ProjectsLook")

local C = Style.Color
local F = Style.Font

local Running = {}

-- The presets: what each lists. `mine`: the player's projects only.
local PRESETS = {
    { id = "mine", name = "Mine" },
    { id = "everyone", name = "Everyone" },
    { id = "attention", name = "Needs attention" },
    { id = "industry", name = "Industry" },
    { id = "security", name = "Security" },
    { id = "ended", name = "Ended" },
}
local GROUPS = { { "operation", "Operation" }, { "owner", "Owner" }, { "kind", "Kind" }, { "none", "None" } }

-- What the player chose. `kindsOff`: kinds filtered out; `expanded`: projects showing their
-- sub-projects, by id; `scroll`: the first line shown.
local state = { preset = nil, groupBy = nil, kindsOff = {}, sortKey = nil, sortDesc = false, expanded = {},
    selected = nil, scroll = 0 }

-- Lines the table shows at once, and lines a wheel notch scrolls.
local VISIBLE_LINES = 25
local WHEEL_LINES = 3
-- What Add funds moves into a project's escrow.
local ADD_FUNDS = 500

---@param id integer|nil
---@return Entity|nil
local function alive(id)
    if not id then return nil end
    local entity = Entity(id)
    return Registry:hasEntity(entity) and entity or nil
end

---Shows a project in the drawer, its preset switched to the player's when it is theirs.
---@param project Entity
function Running.select(project)
    state.selected = project.id
    local data = ProjectManager:dataOf(project)
    local player = PlayerManager:getPlayer()
    if data and player and data.ownerId == player.id then
        state.preset = data:isOpen() and "mine" or "ended"
    end
end

---@param data ProjectComponent
---@return boolean
local function isMine(data)
    local player = PlayerManager:getPlayer()
    return player ~= nil and data.ownerId == player.id
end

---@param data ProjectComponent
---@return string
local function groupOf(data)
    local info = PlayerOperations:kindInfo(data.kind)
    return info and info.group or "industry"
end

---Whether a top-level project belongs in the preset and the kind filter.
---@param data ProjectComponent
---@return boolean
local function wanted(data)
    if state.kindsOff[data.kind] then return false end
    local p = state.preset
    if p == "mine" then return isMine(data) and data:isOpen() end
    if p == "everyone" then return data:isOpen() end
    if p == "attention" then return isMine(data) and PlayerOperations:needsAttention(data) end
    if p == "industry" then return data:isOpen() and groupOf(data) == "industry" end
    if p == "security" then return data:isOpen() and groupOf(data) == "security" end
    if p == "ended" then return isMine(data) and not data:isOpen() end
    return false
end

---What a project's operation column says: its run's operation and step for the player's, else its
---owner.
---@param project Entity
---@param data ProjectComponent
---@return string
local function operationText(project, data)
    local run, step = PlayerOperations:runOf(project)
    if run then return string.format("%s · %d/%d", run.name, step, #run.steps) end
    return PlayerOperations:ownerName(data)
end

---The group a project is listed under.
---@param project Entity
---@param data ProjectComponent
---@return string
local function groupName(project, data)
    if state.groupBy == "operation" then
        local run = PlayerOperations:runOf(project)
        return run and run.name or (isMine(data) and "Not in an operation" or PlayerOperations:ownerName(data))
    elseif state.groupBy == "owner" then
        return PlayerOperations:ownerName(data)
    elseif state.groupBy == "kind" then
        local info = PlayerOperations:kindInfo(data.kind)
        return info and info.name or data.kind
    end
    return ""
end

-- Sort keys: the value a column sorts by.
local SORT = {
    project = function(p, d) return PlayerOperations:projectName(d) end,
    kind = function(p, d) return d.kind end,
    status = function(p, d) return d.status end,
    held = function(p, d) return d.escrow end,
    spent = function(p, d) return d.spent end,
}

---The table's lines: group heads, projects, and the sub-projects of the expanded ones.
---@return table[] lines `{ head = name, count }` or `{ project, data, depth }`; and how many projects
local function readLines()
    local groups, order = {}, {}
    local total = 0
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        local parent = data and data.parentId and alive(data.parentId)
        if data and not parent and wanted(data) then
            local name = groupName(project, data)
            if not groups[name] then
                groups[name] = {}
                order[#order + 1] = name
            end
            table.insert(groups[name], { project = project, data = data })
            total = total + 1
        end
    end
    table.sort(order)
    local key = state.sortKey and SORT[state.sortKey]
    local out = {}
    local function add(entry, depth)
        out[#out + 1] = { project = entry.project, data = entry.data, depth = depth }
        if state.expanded[entry.project.id] then
            for _, childId in ipairs(entry.data.children) do
                local child = alive(childId)
                local childData = child and ProjectManager:dataOf(child)
                if childData then add({ project = child, data = childData }, depth + 1) end
            end
        end
    end
    for _, name in ipairs(order) do
        local list = groups[name]
        if key then
            table.sort(list, function(a, b)
                local x, y = key(a.project, a.data), key(b.project, b.data)
                if x == y then return a.project.id < b.project.id end
                if state.sortDesc then return x > y end
                return x < y
            end)
        end
        if state.groupBy ~= "none" then out[#out + 1] = { head = name, count = #list } end
        for _, entry in ipairs(list) do add(entry, 0) end
    end
    return out, total
end

------------------------------------------------------------------------------
-- The table

local COLUMNS = {
    { key = nil, title = "", width = 24 },
    { key = "project", title = "Project", width = nil },
    { key = "kind", title = "Kind", width = 92 },
    { key = nil, title = "Operation / owner", width = 230 },
    { key = "status", title = "Status", width = 104 },
    { key = nil, title = "Progress", width = 220 },
    { key = "held", title = "Held", width = 76, align = AlignHorizontal.Right },
    { key = "spent", title = "Spent", width = 76, align = AlignHorizontal.Right },
}

local function drawColumnHeads()
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(30)
    Gui:setPadding(12, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    for _, column in ipairs(COLUMNS) do
        Gui:beginStackContainer()
        Style.sizeOrStretch(column.width, 30)
        local hover = column.key ~= nil and Style.hover()
        local sorted = column.key ~= nil and state.sortKey == column.key
        local title = column.title:upper()
        if sorted then title = title .. (state.sortDesc and " ↓" or " ↑") end
        Style.text(title, 11, sorted and C.Cyan or (hover and C.Ink or C.Ink3), F.Medium)
        Gui:setAlignment(column.align or AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
        if hover and Style.pressed() then
            if state.sortKey == column.key then
                if state.sortDesc then state.sortKey, state.sortDesc = nil, false else state.sortDesc = true end
            else
                state.sortKey, state.sortDesc = column.key, false
            end
        end
    end
    Gui:endContainer()
    Style.rule()
end

---@param line table
local function drawGroupHead(line)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(28)
    Gui:setPadding(12, 0)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setBackgroundColor(C.Line3)
    Style.icon(Style.Icon.CaretDown, 10, C.Ink3)
    Style.text(line.head, 13, C.Ink, F.Medium)
    Style.text(tostring(line.count), 11, C.Ink3, F.Number)
    Gui:endContainer()
end

---@param line table
local function drawProjectLine(line)
    local project, data = line.project, line.data
    local selected = state.selected == project.id
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(30)
    Gui:setPadding(12, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local hover = Style.hover()
    local attention = PlayerOperations:needsAttention(data) and isMine(data)
    Gui:setBackgroundColor(selected and C.HoloDim or (hover and C.PanelHi or C.Clear))

    -- Open or close the sub-projects.
    Gui:beginStackContainer()
    Gui:setFixedWidth(24)
    if #data.children > 0 then
        local open = state.expanded[project.id]
        if Style.iconButton(open and Style.Icon.CaretDown or Style.Icon.CaretRight, 20, Style.Button.Plain) then
            state.expanded[project.id] = not open or nil
        end
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    end
    Gui:endContainer()

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.gap(line.depth * 18, 0)
    if attention then Style.icon(Style.Icon.Warning, 10, C.Warn) end
    Style.text(PlayerOperations:projectName(data), 13, C.Ink, F.Regular)
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedWidth(92)
    Look.kindLabel(data.kind, 10)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    Style.cell(operationText(project, data), 230, 12, C.Ink2, F.Regular)
    Gui:beginStackContainer()
    Gui:setFixedWidth(104)
    Look.statusDot(data.status)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    -- Progress: a bar where there is a fraction, and the text.
    local text, fraction = PlayerOperations:progress(data, project)
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(220)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if fraction then
        Gui:beginStackContainer()
        Gui:setFixedSize(54, 4)
        Style.rect(nil, nil, C.Line3)
        Style.rect(54 * fraction, nil, C.Holo)
        Gui:setHorizontalAlignment(AlignHorizontal.Left)
        Gui:endContainer()
    end
    Style.text(text, 12, C.Ink2, F.Regular)
    Gui:endContainer()
    Style.cell(Style.thousands(data.escrow), 76, 12, C.Ink, F.Number, AlignHorizontal.Right)
    Style.cell(Style.thousands(data.spent), 76, 12, C.Ink2, F.Number, AlignHorizontal.Right)
    Gui:endContainer()
    if hover and Style.pressed() then state.selected = project.id end
end

---@param out table[]
---@param total integer
local function drawTable(out, total)
    Style.beginPanel(nil, nil)
    -- Presets.
    Gui:beginHorizontalContainer()
    Gui:setPadding(16, 10)
    Gui:setSpacing(4)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local attention = Cache.get("attention", function()
        local count = 0
        for _, project in ipairs(ProjectManager:all()) do
            local data = ProjectManager:dataOf(project)
            if data and isMine(data) and PlayerOperations:needsAttention(data) then count = count + 1 end
        end
        return count
    end)
    for _, preset in ipairs(PRESETS) do
        local title = preset.name
        if preset.id == "attention" and attention > 0 then title = string.format("%s  %d", title, attention) end
        if Style.button(title, nil, 30, state.preset == preset.id and Style.Button.Selected or Style.Button.Plain, 13) then
            state.preset, state.scroll = preset.id, 0
            state.groupBy = (preset.id == "mine" or preset.id == "attention" or preset.id == "ended") and "operation" or "owner"
        end
    end
    Gui:endContainer()
    -- Kind chips and grouping.
    Gui:beginHorizontalContainer()
    Gui:setPaddingEx(16, 0, 16, 10)
    Gui:setSpacing(4)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    for _, kind in ipairs(PlayerOperations.Kinds) do
        local on = not state.kindsOff[kind.id]
        if Style.button(kind.name, nil, 26, on and Style.Button.Selected or Style.Button.Plain, 11) then
            state.kindsOff[kind.id] = on or nil
            state.scroll = 0
        end
    end
    Style.fill()
    Style.text("Group", 12, C.Ink3, F.Regular)
    local group = Style.segmented(GROUPS, state.groupBy, nil, 26)
    if group then state.groupBy, state.scroll = group, 0 end
    Style.gap(8, 0)
    Style.text(string.format("%d projects", total), 11, C.Ink3, F.Number)
    Gui:endContainer()
    Style.rule(C.Line)
    drawColumnHeads()

    -- The lines in view; the wheel scrolls them while the mouse is over the table.
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    local over = Gui:isMouseOver(FocusType.Scroll)
    local maxScroll = math.max(0, #out - VISIBLE_LINES)
    if over then
        local wheel = Input:mouse():scroll().y
        if wheel > 0 then state.scroll = state.scroll - WHEEL_LINES elseif wheel < 0 then state.scroll = state.scroll + WHEEL_LINES end
    end
    state.scroll = math.max(0, math.min(maxScroll, state.scroll))
    if #out == 0 then
        Gui:beginStackContainer()
        Gui:setFixedHeight(80)
        local empty = "Nothing here."
        if state.preset == "mine" then empty = "None of yours running: start an operation on Builder." end
        Style.text(empty, 13, C.Ink3, F.Regular)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
    end
    for i = state.scroll + 1, math.min(#out, state.scroll + VISIBLE_LINES) do
        local line = out[i]
        if line.head then drawGroupHead(line) else drawProjectLine(line) end
    end
    Gui:endContainer()
    if #out > VISIBLE_LINES then
        Style.rule()
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(30)
        Gui:setPadding(16, 0)
        Gui:setSpacing(8)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.text(string.format("lines %d–%d of %d · the wheel scrolls", state.scroll + 1,
            math.min(#out, state.scroll + VISIBLE_LINES), #out), 11, C.Ink3, F.Regular)
        Style.fill()
        if Style.iconButton(Style.Icon.ArrowUp, 24, state.scroll > 0 and Style.Button.Plain or Style.Button.Off) then
            state.scroll = math.max(0, state.scroll - VISIBLE_LINES)
        end
        if Style.iconButton(Style.Icon.ArrowDown, 24, state.scroll < maxScroll and Style.Button.Plain or Style.Button.Off) then
            state.scroll = math.min(maxScroll, state.scroll + VISIBLE_LINES)
        end
        Gui:endContainer()
    end
    Style.endPanel()
end

------------------------------------------------------------------------------
-- The drawer

---A tile with a small title over an amount, or over a text.
---@param title string
---@param amount number|string|nil a text shows as it is; nil shows a dash
local function tile(title, amount)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(118)
    Gui:setPadding(10, 8)
    Gui:setSpacing(4)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line3)
    Style.text(title:upper(), 10, C.Ink3, F.Medium)
    if type(amount) == "number" then
        Style.money(amount, 15, C.Ink)
    else
        Style.text(amount or "–", 15, amount and C.Ink or C.Ink3, F.Number)
    end
    Gui:endContainer()
end

---@param title string
---@param text string
local function drawerLine(title, text)
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    Style.text(title:upper(), 10, C.Ink3, F.Medium)
    Style.wrapped(text, 12, C.Ink, F.Regular, 370)
    Gui:endContainer()
end

---@param ctx DockedContext
---@param nav table
local function drawDrawer(ctx, nav)
    Style.beginPanel(420, nil)
    local project = alive(state.selected)
    local data = project and ProjectManager:dataOf(project)
    if not data then
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Style.text("Choose a project to see it here.", 14, C.Ink3, F.Regular)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        Style.endPanel()
        return
    end
    local mine = isMine(data)
    local run, step = PlayerOperations:runOf(project)
    Gui:beginVerticalContainer()
    Gui:setPadding(20, 14)
    Gui:setSpacing(10)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)

    Style.text(run and string.format("%s · step %d of %d", run.name, step, #run.steps) or PlayerOperations:ownerName(data),
        11, C.Ink3, F.Regular)
    Gui:setHorizontalAlignment(AlignHorizontal.Left)
    Style.wrapped(PlayerOperations:projectName(data), 17, C.Ink, F.Medium, 380)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Look.statusChip(data.status)
    Look.kindLabel(data.kind, 11)
    if data.method then Style.text("· " .. data.method, 12, C.Ink2, F.Regular) end
    Gui:endContainer()

    if mine and (data:isOpen() or run) then
        Gui:beginHorizontalContainer()
        Gui:setSpacing(8)
        if data:isOpen() then
            if Style.button("Stop", 70, 30, Style.Button.Plain, 13) then
                if run and run.project == project then PlayerOperations:stop(run) else PlayerContracts:cancel(project) end
                ctx.notify("Stopped: what its escrow held came back")
            end
            if Style.button(string.format("+%s funds", Style.thousands(ADD_FUNDS)), nil, 30, Style.Button.Plain, 13) then
                local moved = ProjectManager:fund(project, ADD_FUNDS)
                ctx.notify(moved > 0 and string.format("Added %s to its escrow", Style.thousands(moved))
                    or "You have nothing to add")
            end
        end
        if run and Style.button("Open in builder", nil, 30, Style.Button.Plain, 13) then
            nav.openBuilder(run.operation.id, run.operation.steps[step])
        end
        -- The run has moved on to another step's project.
        if run and run.status == "running" and run.project and run.project ~= project
            and Style.button(string.format("Step %d now", run.step), nil, 30, Style.Button.Selected, 13) then
            state.selected = run.project.id
        end
        Gui:endContainer()
    end

    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    tile("Held", data.escrow)
    tile("Paid out", data.spent)
    if data:isOpen() then
        tile("Back at end", data.escrow)
    else
        tile("Ended at", data.endedAt and Look.clock(data.endedAt) or nil)
    end
    Gui:endContainer()

    local text, fraction = PlayerOperations:progress(data, project)
    Gui:beginVerticalContainer()
    Gui:setSpacing(4)
    Style.text("PROGRESS", 10, C.Ink3, F.Medium)
    Style.text(text ~= "" and text or "–", 13, C.Ink, F.Regular)
    if fraction then
        Gui:beginStackContainer()
        Gui:setFixedSize(370, 5)
        Style.rect(nil, nil, C.Line3)
        Style.rect(370 * fraction, nil, C.Holo)
        Gui:setHorizontalAlignment(AlignHorizontal.Left)
        Gui:endContainer()
    end
    Gui:endContainer()
    if data.note and data.note ~= text then drawerLine(data:isOpen() and "Now" or "Last", data.note) end
    local contract = data:isOpen() and PlayerOperations:contractText(data)
    if contract then drawerLine("Contract on the job board", contract) end
    drawerLine("Done when", PlayerOperations:describeCondition(data.condition))
    if data.failIf and data.failIf[1] == "After" and data:isOpen() then
        drawerLine("Gives up", string.format("in %s", Look.clock(data.failIf.time - MarketplaceSystem:now())))
    end

    -- Breakdown: its sub-projects.
    if #data.children > 0 then
        Gui:beginVerticalContainer()
        Gui:setSpacing(4)
        Style.text(string.format("BREAKDOWN · %d", #data.children), 10, C.Ink3, F.Medium)
        for i, childId in ipairs(data.children) do
            if i > 8 then break end
            local child = alive(childId)
            local childData = child and ProjectManager:dataOf(child)
            if childData then
                Gui:beginHorizontalContainer()
                Gui:setFixedHeight(26)
                Gui:setSpacing(8)
                Gui:setChildrenVerticalAlignment(AlignVertical.Center)
                Look.kindLabel(childData.kind, 10)
                Style.text(PlayerOperations:projectName(childData), 12, C.Ink, F.Regular)
                Style.fill()
                Look.statusChip(childData.status)
                Gui:endContainer()
            end
        end
        Gui:endContainer()
    end

    -- Its operation's log, the latest first.
    if run then
        Gui:beginVerticalContainer()
        Gui:setSpacing(4)
        Style.text("LOG", 10, C.Ink3, F.Medium)
        for i = #run.log, math.max(1, #run.log - 9), -1 do
            local entry = run.log[i]
            Gui:beginHorizontalContainer()
            Gui:setSpacing(10)
            Gui:setChildrenVerticalAlignment(AlignVertical.Top)
            Style.cell(Look.clock(entry.time), 56, 11, C.Ink3, F.Number)
            Style.wrapped(entry.text, 12, C.Ink2, F.Regular, 310)
            Gui:endContainer()
        end
        Gui:endContainer()
    elseif not mine then
        Style.wrapped("Someone else's project: its contracts are on the job board for the captains it allows.", 12,
            C.Ink3, F.Regular, 370)
    end
    Gui:endContainer()
    Style.fill()
    Style.endPanel()
end

------------------------------------------------------------------------------

---Draws the running view into the Projects screen's area.
---@param ctx DockedContext
---@param nav table `openBuilder(operationId, taskId)`
function Running.draw(ctx, nav)
    if not state.preset then
        local mineOpen = false
        for _, project in ipairs(ProjectManager:all()) do
            local data = ProjectManager:dataOf(project)
            mineOpen = mineOpen or (data ~= nil and isMine(data) and data:isOpen())
        end
        state.preset = mineOpen and "mine" or "everyone"
    end
    state.groupBy = state.groupBy or ((state.preset == "mine" or state.preset == "attention" or state.preset == "ended")
        and "operation" or "owner")
    local out, total = Cache.get("runningLines", readLines)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    drawTable(out, total)
    drawDrawer(ctx, nav)
    Gui:endContainer()
end

return Running
