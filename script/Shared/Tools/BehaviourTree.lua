-- A behaviour tree built from data, evaluated from its root on every tick, without state of its own:
-- one tree serves every agent that uses it, and what an agent remembers (a maneuver's point, its
-- timers) is the caller's, in the context it passes. Nodes:
--   { "selector", child, ... }   the first child that succeeds, else failure
--   { "sequence", child, ... }   every child in turn while they succeed
--   { "when", name }             a condition: `conditions[name](context)`
--   { "do", name }               an action: `actions[name](context)`, true for success
-- Design: doc/script/battle-ai.md

---@class BehaviourTree
---@field root table The definition, checked
---@field conditions table<string, fun(context: table): boolean>
---@field actions table<string, fun(context: table): boolean>
---@overload fun(self: BehaviourTree, definition: table, conditions: table, actions: table): BehaviourTree class internal
---@overload fun(definition: table, conditions: table, actions: table): BehaviourTree class external
local BehaviourTree = Class("BehaviourTree", function(self, definition, conditions, actions)
    self.conditions, self.actions = conditions, actions
    self:check(definition)
    self.root = definition
end)

local KINDS = { selector = true, sequence = true, when = true, ["do"] = true }

---Fails at once on a node of an unknown kind or a name without a handler, rather than at a tick.
---@param node table
function BehaviourTree:check(node)
    local kind = node[1]
    assert(KINDS[kind], "BehaviourTree: unknown node kind " .. tostring(kind))
    if kind == "when" then
        assert(self.conditions[node[2]], "BehaviourTree: no condition " .. tostring(node[2]))
    elseif kind == "do" then
        assert(self.actions[node[2]], "BehaviourTree: no action " .. tostring(node[2]))
    else
        assert(#node >= 2, "BehaviourTree: a " .. kind .. " without children")
        for i = 2, #node do self:check(node[i]) end
    end
end

---@param node table
---@param context table
---@return boolean success
function BehaviourTree:run(node, context)
    local kind = node[1]
    if kind == "selector" then
        for i = 2, #node do
            if self:run(node[i], context) then return true end
        end
        return false
    elseif kind == "sequence" then
        for i = 2, #node do
            if not self:run(node[i], context) then return false end
        end
        return true
    elseif kind == "when" then
        return self.conditions[node[2]](context) == true
    end
    return self.actions[node[2]](context) == true
end

---Evaluates the tree for one agent.
---@param context table
---@return boolean success
function BehaviourTree:tick(context)
    return self:run(self.root, context)
end

return BehaviourTree
