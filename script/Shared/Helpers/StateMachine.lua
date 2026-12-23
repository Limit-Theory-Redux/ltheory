--- Lightweight, validated finite state machine helper matching Meridian's
--- `MarketSystem` / `GameFlow` idiom: explicit state enum + adjacency table,
--- logged refusal on illegal transitions, and optional transition hooks.
---
--- Usage:
---   local fsm = StateMachine.new("TravelDrive", "idle", {
---       idle         = { charging = true, active = true },
---       charging     = { active = true, idle = true },
---       active       = { decelerating = true, idle = true },
---       decelerating = { idle = true, active = true },
---   })
---   fsm:to("charging", "player engaged")
---@class (exact) StateMachine
---@field __index StateMachine
---@field name string
---@field state string
---@field transitions table<string, table<string, boolean>>
---@field onTransition (fun(from: string, to: string, why: string|nil))|nil
---@field new fun(name: string, initial: string, transitions: table<string, table<string, boolean>>, onTransition?: (fun(from: string, to: string, why: string|nil))|nil): StateMachine
local StateMachine = {}
StateMachine.__index = StateMachine

---@param name string label used in Log.Error on illegal transitions
---@param initial string starting state
---@param transitions table<string, table<string, boolean>> allowed `from -> { [to] = true }`
---@param onTransition (fun(from: string, to: string, why: string|nil))|nil
---@return StateMachine
function StateMachine.new(name, initial, transitions, onTransition)
    return setmetatable({
        name = name,
        state = initial,
        transitions = transitions,
        onTransition = onTransition,
    }, StateMachine)
end

---@return string
function StateMachine:get()
    return self.state
end

---@param state string
---@return boolean
function StateMachine:is(state)
    return self.state == state
end

---@param to string
---@return boolean
function StateMachine:can(to)
    local allowed = self.transitions[self.state]
    return allowed ~= nil and allowed[to] == true
end

--- Transition to `to` if allowed by `transitions`. No-op (returns true) when
--- already in `to`. Logs an error and returns false on an illegal move.
---@param to string
---@param why string|nil
---@return boolean moved
function StateMachine:to(to, why)
    local from = self.state
    if from == to then return true end
    local allowed = self.transitions[from]
    if not (allowed and allowed[to]) then
        Log.Error("%s: illegal transition %s -> %s%s",
            self.name, tostring(from), tostring(to), why and (" (" .. why .. ")") or "")
        return false
    end
    self.state = to
    if self.onTransition then
        self.onTransition(from, to, why)
    end
    return true
end

--- Force-set the state without transition validation (for reset / save restore).
---@param to string
function StateMachine:reset(to)
    self.state = to
end

return StateMachine
