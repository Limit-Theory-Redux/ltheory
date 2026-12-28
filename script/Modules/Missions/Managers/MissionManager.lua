local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Query = require("Shared.Query.Query")
local QueryKinds = require("Shared.Query.QueryKinds")
local MissionDefs = require("Shared.Definitions.MissionDefs")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local MissionComponent = require("Modules.Missions.Components.MissionComponent")
local MissionSteps = require("Modules.Missions.Managers.MissionSteps")

-- Design: doc/script/missions.md

---Makes missions from their kinds' bound roles, keeps each one's roles as a query context (rebuilt
---from what the mission saved after a load), fills in their text, and ends them. Ended missions are
---kept as the done list, the oldest forgotten past `keepEnded`.
---@class MissionManager
local MissionManager = Class("MissionManager", function(self)
    self.keepEnded = 20
    ---@type table<integer, QueryContext> A mission's roles, by its entity id
    self.contexts = {}
    ---@type Entity[]|nil The active missions, oldest first, until one is made or ends
    self.activeList = nil
end)

---@param mission Entity|nil
---@return MissionComponent|nil
function MissionManager:dataOf(mission)
    return mission and Registry:hasEntity(mission) and mission:get(MissionComponent) or nil
end

-- Making ---------------------------------------------------------------------------------------------

local function isRef(v) return rawtype(v) == "table" and v.role ~= nil end

---Whether every role a step names is bound.
local function hasRoles(spec, ctx)
    if spec.role and ctx.roles[spec.role] == nil then return false end
    for _, name in ipairs(spec.needs or {}) do
        if ctx.roles[name] == nil then return false end
    end
    for _, v in pairs(spec) do
        if isRef(v) and ctx.roles[v.role] == nil then return false end
    end
    return true
end

---A step from its spec: its references read now (and its functions of the roles called), nil when a
---role it names did not bind or its `unless` holds.
---@param spec MissionStepSpec
---@param ctx QueryContext
---@return table|nil
local function makeStep(spec, ctx)
    assert(MissionSteps.get(spec.kind), "MissionManager: no step kind " .. tostring(spec.kind))
    if not hasRoles(spec, ctx) then return nil end
    if spec.unless and spec.unless(ctx) then return nil end
    local step = {}
    for k, v in pairs(spec) do
        if k ~= "needs" and k ~= "unless" then
            if isRef(v) then v = Query.resolve(v, ctx) end
            if rawtype(v) == "function" then v = v(ctx) end
            step[k] = v
        end
    end
    return step
end

---The steps of `specs` that can be made, prepared.
local function makeSteps(specs, view, rng)
    local out = {}
    for _, spec in ipairs(specs) do
        local step = makeStep(spec, view.ctx)
        if step then
            local kind = MissionSteps.get(step.kind)
            if kind.prepare then kind.prepare(step, view, rng) end
            out[#out + 1] = step
        end
    end
    return out
end

---What a mission keeps of its bound roles: an entity's id, or another thing's key.
local function boundOf(ctx)
    local bound = {}
    for name, thing in pairs(ctx.roles) do
        local kind = ctx.kinds[name]
        if name ~= "player" and kind then
            bound[name] = kind.entities and { kind = kind.name, id = thing.id } or { kind = kind.name, key = kind.key(thing) }
        end
    end
    return bound
end

---@class MissionSpec
---@field kind string A `MissionDefs` id
---@field ctx QueryContext Its roles, bound (`Query.bind`)
---@field keyId integer|nil The entity it came from
---@field keyName string|nil Or what else
---@field causes table[]|nil

---Makes a mission from a kind whose roles `spec.ctx` holds bound. Nil when none of its steps can be
---made (each needs a role that did not bind).
---@param spec MissionSpec
---@return Entity|nil
function MissionManager:create(spec)
    local def = assert(MissionDefs.get(spec.kind), "MissionManager: no mission kind " .. tostring(spec.kind))
    local ctx = spec.ctx
    local data = MissionComponent({
        kind = def.id, source = def.source, keyId = spec.keyId, keyName = spec.keyName, seed = ctx.seed,
        bound = boundOf(ctx), causes = spec.causes, now = MarketplaceSystem:now(),
    })
    local view = { data = data, def = def, ctx = ctx }
    data.steps = makeSteps(def.steps, view, RNG.Create(ctx.seed + 7919))
    if #data.steps == 0 then return nil end
    local mission = Entity.Create("mission " .. def.id, data)
    data = mission:get(MissionComponent)
    view.data = data
    self:title(view)
    self.contexts[mission.id] = ctx
    self.activeList = nil
    Log.Debug("[Missions] %s offered (%d steps)", def.id, #data.steps)
    return mission
end

---Steps to put after the current one (a kind's `stepDone`), made from their specs.
---@param view MissionView
---@param specs MissionStepSpec[]
function MissionManager:insertSteps(view, specs)
    local steps = makeSteps(specs, view, RNG.Create(view.data.seed + 104729 + #view.data.steps))
    for i, step in ipairs(steps) do table.insert(view.data.steps, view.data.current + i, step) end
end

---Puts steps in place of those still to do, the current one first.
---@param view MissionView
---@param specs MissionStepSpec[]
function MissionManager:replaceSteps(view, specs)
    local data = view.data
    for i = #data.steps, data.current, -1 do data.steps[i] = nil end
    for _, step in ipairs(makeSteps(specs, view, RNG.Create(data.seed + 104729 + #data.steps))) do
        data.steps[#data.steps + 1] = step
    end
end

-- Roles ----------------------------------------------------------------------------------------------

---A mission's roles as a query context: the one it was made with, or, after a load, one found again
---from what it saved (a thing that is gone stays unbound).
---@param mission Entity
---@return QueryContext|nil
function MissionManager:contextOf(mission)
    local ctx = self.contexts[mission.id]
    local data = self:dataOf(mission)
    if not data then return nil end
    local ship = PlayerManager:getShip()
    if ctx then
        if ship and ctx.player ~= ship then ctx.player, ctx.roles.player = ship, ship end
        return ctx
    end
    ctx = Query.context({ seed = data.seed, player = ship })
    for name, b in pairs(data.bound) do
        local kind = QueryKinds.get(b.kind)
        local thing = kind and kind.find(b.id or b.key)
        if thing ~= nil then ctx.roles[name], ctx.kinds[name] = thing, kind end
    end
    self.contexts[mission.id] = ctx
    return ctx
end

---Keeps what a mission saves of its roles in step with its context (after a role was bound again).
---@param mission Entity
function MissionManager:rememberRoles(mission)
    local data, ctx = self:dataOf(mission), self.contexts[mission.id]
    if data and ctx then data.bound = boundOf(ctx) end
end

---Whether this build can run a mission: its kind and every step kind it names are registered.
---@param data MissionComponent
---@return boolean
function MissionManager.runnable(data)
    if not MissionDefs.get(data.kind) then return false end
    for _, step in ipairs(data.steps or {}) do
        if not MissionSteps.get(step.kind) then return false end
    end
    return true
end

---@param mission Entity
---@return MissionView|nil
function MissionManager:viewOf(mission)
    local data = self:dataOf(mission)
    local def = data and MissionDefs.get(data.kind)
    local ctx = def and self:contextOf(mission)
    return ctx and { entity = mission, data = data, def = def, ctx = ctx } or nil
end

-- Text -----------------------------------------------------------------------------------------------

local function nameOfThing(ctx, name)
    local thing, kind = ctx.roles[name], ctx.kinds[name]
    local prop = kind and kind.props.name
    local value = thing ~= nil and prop and kind.exists(thing) and prop.get(thing, ctx)
    return value or name
end

local function itemName(id)
    return require("Modules.Player.Managers.PlayerTrade"):itemName(id)
end

---The player's keys for an action of the ship's or the general bindings, by its name there, or of photo
---mode's, by its name with "Photo" before it ("PhotoToggle").
---@param action string
---@return string
local function keysOf(action)
    local binding = require("Input.ActionBindings.ShipActions")[action]
        or require("Input.ActionBindings.GeneralActions")[action]
        or require("Input.ActionBindings.PhotoActions")[action:match("^Photo(.+)$") or ""]
    return binding and require("Input.ControlsHelp").keysOf(binding) or action
end

-- What `fill` fills a line from while it runs, for `fillWord`: a function made for each line would keep the
-- code around it from being compiled.
local ctx, step

---What a `{word}` of a line reads as.
---@param word string
---@return string
local function fillWord(word)
    local name, prop = word:match("^(%w+)%.(%w+)$")
    if name == "key" then return keysOf(prop) end
    if name then
        local thing, kind = ctx.roles[name], ctx.kinds[name]
        local p = kind and kind.props[prop]
        local value = thing ~= nil and p and kind.exists(thing) and p.get(thing, ctx)
        return value ~= nil and value ~= false and tostring(value) or nameOfThing(ctx, name)
    end
    if step and word == "role" and step.role then return nameOfThing(ctx, step.role) end
    if step and word == "item" then return itemName(step.item) end
    if step and word == "units" then return tostring(step.units or 1) end
    if step and word == "action" then return tostring(step.action) end
    -- Any other plain argument of the step (`{count}`).
    local arg = step and step[word]
    if type(arg) == "number" or (type(arg) == "string" and word ~= "kind") then return tostring(arg) end
    return nameOfThing(ctx, word)
end

---A line with its `{role}` names filled in from the mission's roles, `{role.prop}` with a property of
---a role (its kind's), `{key.Action}` with the player's keys for an action, and `{role}`, `{item}`,
---`{units}` and `{action}` from `stepOf`. A role whose thing is gone reads as the role's own word ("body").
---@param view MissionView
---@param template string
---@param stepOf table|nil
---@return string
function MissionManager:fill(view, template, stepOf)
    local outerCtx, outerStep = ctx, step
    ctx, step = view.ctx, stepOf
    local text = template:gsub("{([%w%.]+)}", fillWord)
    ctx, step = outerCtx, outerStep
    return text
end

---Whether every thing a line names is still there.
local function namesAll(ctx, template)
    for name in template:gmatch("{(%w+)") do
        local thing, kind = ctx.roles[name], ctx.kinds[name]
        if thing == nil or not kind or not kind.exists(thing) then return false end
    end
    return true
end

---A mission's title. It is kept as it read while the things it names were there, and reads so once one is gone.
---@param view MissionView
---@return string
function MissionManager:title(view)
    local data, template = view.data, view.def.title
    if namesAll(view.ctx, template) then data.title = self:fill(view, template) end
    return data.title or self:fill(view, template)
end

---A step's line: its kind's `line` where that has something to say now, else its text.
---@param view MissionView
---@param step table
---@return string
function MissionManager:stepText(view, step)
    local kind = MissionSteps.get(step.kind)
    return self:fill(view, kind.line and kind.line(step, view) or step.text or kind.text, step)
end

-- Listing and ending ---------------------------------------------------------------------------------

---Every mission, oldest first.
---@param active boolean|nil Only those still running (true) or only ended ones (false)
---@return Entity[]
function MissionManager:all(active)
    local out = {}
    for mission, data in Registry:view(MissionComponent) do
        if active == nil or data:isActive() == active then out[#out + 1] = mission end
    end
    table.sort(out, function(a, b)
        local da, db = a:get(MissionComponent), b:get(MissionComponent)
        if da.startedAt ~= db.startedAt then return da.startedAt < db.startedAt end
        return a.id < b.id
    end)
    return out
end

---The active missions, oldest first (kept until one is made or ends: events ask for it often).
---@return Entity[]
function MissionManager:active()
    if not self.activeList then self.activeList = self:all(true) end
    return self.activeList
end

---Missions came in that `create` did not make (a load): the active list is read again.
function MissionManager:changed()
    self.activeList = nil
end

---The mission that came from a thing (an entity, or a name), the newest if several did.
---@param key Entity|string
---@param active boolean|nil Only a running one
---@return Entity|nil
function MissionManager:find(key, active)
    local found
    for _, mission in ipairs(self:all(active)) do
        local data = mission:get(MissionComponent)
        if (rawtype(key) == "string" and data.keyName == key) or (rawtype(key) ~= "string" and data.keyId == key.id) then
            found = mission
        end
    end
    return found
end

---Ends a mission with an outcome ("complete", "closed", "cold", "skipped", "dropped", "failed") and
---forgets the oldest ended missions past `keepEnded`.
---@param mission Entity
---@param outcome string
function MissionManager:finish(mission, outcome)
    local data = self:dataOf(mission)
    if not data or not data:isActive() then return end
    local view = self:viewOf(mission)
    if view then self:title(view) end
    data.status, data.endedAt = outcome, MarketplaceSystem:now()
    self.contexts[mission.id] = nil
    self.activeList = nil
    Log.Debug("[Missions] %s %s", data.kind, outcome)
    local ended = self:all(false)
    table.sort(ended, function(a, b) return a:get(MissionComponent).endedAt < b:get(MissionComponent).endedAt end)
    for i = 1, #ended - self.keepEnded do Registry:destroyEntity(ended[i]) end
end

---Forgets every mission (the game ended).
function MissionManager:clear()
    for _, mission in ipairs(self:all()) do Registry:destroyEntity(mission) end
    self.contexts = {}
    self.activeList = nil
end

return MissionManager()
