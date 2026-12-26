---The kinds of mission (doc/script/missions.md): what a mission needs from the world, as roles found
---by the world query (`Query`), the steps it makes from them, and its text. Mission kinds are data:
---a new kind is a `register` call, and the mission system runs every kind the same way.
---
---A step names a step kind (`MissionSteps`) and its arguments. An argument `{ role = name, prop = p }`
---is read from the bound roles when the mission is made (the item a wreck carried), so it stays what
---it was when the thing changes later; so is an argument that is a function, called with the roles'
---context. `role = name` alone names the role the step is about, followed as it is while the mission
---runs. A step about a role that did not bind (an optional one) is left out, as is a step whose
---`needs` roles did not.

---@class MissionStepSpec
---@field kind string A `MissionSteps` kind
---@field role string|nil The role it is about
---@field needs string[]|nil Other roles it is left out without
---@field unless (fun(ctx: QueryContext): boolean)|nil Left out when this holds as the mission is made
---@field hidden boolean|nil Not shown until it is the step being done
---@field text string|nil Its line, with `{role}` names, `{item}` and `{units}` filled in (the kind's own by default)
---@field [string] any The step kind's arguments (`item`, `units`, `within`, `seconds`, `action`...)

---@class MissionKindDefinition
---@field id string
---@field source "tutorial"|"lead"|"contract"|"discovery" What offers it
---@field title string Its name, with `{role}` names and `{role.prop}` properties filled in
---@field text string|nil What it is about, the same way
---@field roles QueryRole[] What it needs from the world; a role the source gives (the wreck it heard of) is bound already
---@field steps MissionStepSpec[]
---@field stepDone fun(view: MissionView, index: integer): MissionStepSpec[]|nil Steps to add after step `index` once it is done
---@field lost string|nil Its outcome when a role a step still needs is gone: "cold" (a lead, a tutorial) or "failed" (a contract)
---@field roleLost nil|fun(view: MissionView, role: string): boolean Whether it goes on without a role that is gone
---@field needs string[]|nil Roles it can't go on without to its end, whether or not a step to do needs them
---@field ends table<WorldEventKind, fun(view: MissionView, e: table): string|nil>|nil What ends it whatever its step
---@field upkeep nil|fun(view: MissionView) Keeps in place what it promises
---@field range MissionRange|nil How far its role may be before an untaken mission lapses

---`roleLost` puts other steps in place of those that need the role (`MissionManager:replaceSteps`); without it,
---or when it returns false, the mission ends as `lost`.
---
---`ends` has a function for each world event it listens to, which gives the outcome it ends with, or nil to go on.
---`upkeep` is called as the mission is offered and whenever its roles are checked.

---@class MissionRange
---@field role string The role whose distance from the player's ship counts
---@field offer number How far (a fraction of the system's reach) it may be from the player's ship
---@field graceS number|nil Seconds it may be farther before the mission lapses (60 by default)
---A mission is taken once the player tracks it or does a step of it: a taken one never lapses. An
---untaken one whose role is farther than `offer` for `graceS` ends as "lapsed", quietly.

---@class MissionDefs
local MissionDefs = {}

---@type table<string, MissionKindDefinition>
local kinds = {}

local SOURCES = { tutorial = true, lead = true, contract = true, discovery = true }

---Adds a mission kind.
---@param def MissionKindDefinition
---@return MissionKindDefinition
function MissionDefs.register(def)
    assert(def.id and not kinds[def.id], "MissionDefs: a kind needs an id not registered already")
    assert(SOURCES[def.source], "MissionDefs: " .. def.id .. " has no source (tutorial, lead, contract or discovery)")
    assert(not def.range or (def.range.role and def.range.offer), "MissionDefs: " .. def.id .. ": a range needs a role and an offer")
    assert(def.title and def.roles and def.steps and #def.steps > 0, "MissionDefs: " .. def.id .. " needs a title, roles and steps")
    local problem = require("Shared.Query.Query").check(def.roles)
    assert(not problem, "MissionDefs: " .. def.id .. ": " .. tostring(problem))
    def.lost = def.lost or (def.source == "contract" and "failed" or "cold")
    kinds[def.id] = def
    return def
end

---@param id string
---@return MissionKindDefinition|nil
function MissionDefs.get(id)
    return kinds[id]
end

---@return string[] Sorted
function MissionDefs.ids()
    local out = {}
    for id in pairs(kinds) do out[#out + 1] = id end
    table.sort(out)
    return out
end

return MissionDefs
