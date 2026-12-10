-- The components of a view or a page, for an editor: its `contents`, and the
-- components inside each (the `contents` field of their state, as Container and
-- ScrollArea have), parents before their children.
--
-- Components with an id (see ComponentState) can be found, and their overrides
-- kept and set again by id. A component without an id can be edited but its
-- overrides are not kept. A dynamic component (a function in `contents`) makes
-- its component while it renders, so it has none to edit and is skipped.

local ComponentState = require('UI.HmGui.UICore.ComponentState')

local ComponentTree = {}

--- Calls `fn(component, depth)` for every component in `contents` whose state
--- is a component state, depth 0 for `contents` itself.
---@param contents table
---@param fn fun(component: table, depth: integer)
function ComponentTree.each(contents, fn)
    local function walk(list, depth)
        for _, component in ipairs(list) do
            local state = type(component) == "table" and component.state
            if state and ComponentState.isState(state) then
                fn(component, depth)
                local children = state.contents and state.contents()
                if type(children) == "table" then
                    walk(children, depth + 1)
                end
            end
        end
    end
    walk(contents, 0)
end

-- Every component with an id, by id, and the ids that more than one has.
local function index(contents)
    local byId, repeated = {}, {}
    ComponentTree.each(contents, function(component)
        local id = ComponentState.id(component.state)
        if id and byId[id] then
            repeated[#repeated + 1] = id
        elseif id then
            byId[id] = component
        end
    end)
    return byId, repeated
end

--- The first component in `contents` with id `id`, or nil.
---@param contents table
---@param id string
---@return table|nil
function ComponentTree.find(contents, id)
    local found
    ComponentTree.each(contents, function(component)
        if not found and ComponentState.id(component.state) == id then
            found = component
        end
    end)
    return found
end

-- A sentence per id that more than one component has.
local function repeatedProblems(repeated)
    local problems = {}
    for _, id in ipairs(repeated) do
        problems[#problems + 1] = "more than one component has the id " .. id
    end
    return problems
end

--- The overrides of the components with an id, by id: { [id] = { [key] = value } },
--- leaving out components without overrides. Also returns, as sentences, the
--- ids more than one component has: only the first of those is kept.
---@param contents table
---@return table<string, table<string, any>> kept
---@return string[] problems
function ComponentTree.overrides(contents)
    local byId, repeated = index(contents)
    local kept = {}
    for id, component in pairs(byId) do
        local overrides = ComponentState.overrides(component.state)
        if next(overrides) then
            kept[id] = overrides
        end
    end
    return kept, repeatedProblems(repeated)
end

--- Makes `kept` (as `overrides` returns it) the overrides of the components
--- with an id: each loses the overrides it had and takes those under its id.
--- Returns what it could not do, as sentences: an id no component has or more
--- than one has, a value a field doesn't take.
---@param contents table
---@param kept table<string, table<string, any>>
---@return string[] problems
function ComponentTree.apply(contents, kept)
    local byId, repeated = index(contents)
    local problems = repeatedProblems(repeated)
    for _, component in pairs(byId) do
        ComponentState.reset(component.state)
    end
    local ids = {}
    for id in pairs(kept) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local component = byId[id]
        if not component then
            problems[#problems + 1] = "no component has the id " .. id
        else
            local keys = {}
            for key in pairs(kept[id]) do keys[#keys + 1] = key end
            table.sort(keys)
            for _, key in ipairs(keys) do
                local ok, reason = ComponentState.set(component.state, key, kept[id][key])
                if not ok then
                    problems[#problems + 1] = id .. ": " .. reason
                end
            end
        end
    end
    return problems
end

-- Add to global UICore table
UICore.ComponentTree = ComponentTree

return ComponentTree
