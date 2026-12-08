local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local QueryKinds = require("Shared.Query.QueryKinds")
local QueryPredicates = require("Shared.Query.QueryPredicates")

-- Design: doc/script/missions.md

---The step kinds of missions: the verbs a mission's steps are made of. Each says how it is checked
---(on the mission system's clock, `check`, and at once on the world events it listens to, `heard`),
---which roles it needs, what it marks on the HUD and the map, and its line. A check gives nil while
---the step is not done, "done" when it is, or the outcome its mission ends with ("cold", "failed",
---"dropped", "closed").
---
---Distances are metres (`within`, `area`), measured in the star system's scale.
---@class MissionSteps
local MissionSteps = {}

---@class MissionView The mission a step belongs to, as the steps see it
---@field entity Entity
---@field data MissionComponent
---@field def MissionKindDefinition
---@field ctx QueryContext Its bound roles (`player` is the player's ship)

---@class MissionMark
---@field entity any|nil The thing to mark
---@field position Position|nil Where
---@field radius number|nil A dashed area round `position` (game units), not the thing itself

---@class MissionStepKind
---@field name string
---@field events WorldEventKind[] The world events that check it at once
---@field heard fun(step: table, view: MissionView, kind: string, payload: table): string|nil
---@field check fun(step: table, view: MissionView, dt: number): string|nil
---@field prepare fun(step: table, view: MissionView, rng: RNG)|nil Sets its state when the mission is made
---@field roles fun(step: table): string[] The roles it needs while it is to be done
---@field mark fun(step: table, view: MissionView): MissionMark|nil
---@field progress fun(step: table, view: MissionView): number|nil 0 to 1, for a step done bit by bit
---@field text string Its line by default

---@type table<string, MissionStepKind>
local kinds = {}

---@type fun(kind: MissionStepKind)|nil Told of each step kind added (the mission system listens to its events)
MissionSteps.onRegistered = nil

local function noop() return nil end

local function roleOnly(step) return step.role and { step.role } or {} end

---Adds a step kind.
---@param name string
---@param def table A `MissionStepKind` without its name; `check`, `heard`, `roles` and `mark` are optional
---@return MissionStepKind
function MissionSteps.register(name, def)
    assert(not kinds[name], "MissionSteps: " .. name .. " is registered already")
    assert(def.text, "MissionSteps: " .. name .. " needs a line")
    local kind = {
        name = name, events = def.events or {}, heard = def.heard or noop, check = def.check or noop,
        prepare = def.prepare, roles = def.roles or roleOnly, mark = def.mark, progress = def.progress, text = def.text,
    }
    kinds[name] = kind
    if MissionSteps.onRegistered then MissionSteps.onRegistered(kind) end
    return kind
end

---@param name string
---@return MissionStepKind|nil
function MissionSteps.get(name)
    return kinds[name]
end

---Every world event kind some step kind listens to.
---@return string[] Sorted
function MissionSteps.events()
    local set, out = {}, {}
    for _, kind in pairs(kinds) do
        for _, event in ipairs(kind.events) do set[event] = true end
    end
    for event in pairs(set) do out[#out + 1] = event end
    table.sort(out)
    return out
end

-- Helpers for the step kinds ----------------------------------------------------------------------

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

---The thing a role is bound to.
---@param view MissionView
---@param name string|nil
---@return any|nil
function MissionSteps.thing(view, name)
    return name and view.ctx.roles[name] or nil
end

---Where a role's thing is, when its kind has a position.
---@param view MissionView
---@param name string|nil
---@return Position|nil
function MissionSteps.positionOf(view, name)
    local thing, kind = MissionSteps.thing(view, name), name and view.ctx.kinds[name]
    local prop = kind and kind.props.position
    if thing == nil or not prop or not kind.exists(thing) then return nil end
    return prop.get(thing, view.ctx)
end

local function player(view) return view.ctx.player end

local function playerPosition(view)
    local ship = player(view)
    return ship and QueryKinds.positionOf(ship) or nil
end

---Whether the player's ship is within `m` metres of `position`.
local function near(view, position, m)
    local here = playerPosition(view)
    return here ~= nil and position ~= nil and here:distance(position) <= metres(m)
end

local function isPlayer(view, entity)
    local ship = player(view)
    return ship ~= nil and entity ~= nil and QueryPredicates.same(entity, ship)
end

local function isRole(view, name, entity)
    local thing = MissionSteps.thing(view, name)
    return thing ~= nil and entity ~= nil and QueryPredicates.same(entity, thing)
end

local function heldByPlayer(view, item)
    local ship = player(view)
    local Economy = require("Modules.Economy.Components")
    local inventory = ship and ship:get(Economy.Inventory)
    return inventory and require("Modules.Economy.Managers.InventoryManager"):count(inventory, item) or 0
end

local function dockedAt(view, name)
    local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
    return PlayerDockingSystem:isDocked() and isRole(view, name, PlayerDockingSystem:station())
end

local function markRole(step, view)
    local position = MissionSteps.positionOf(view, step.role)
    return position and { entity = MissionSteps.thing(view, step.role), position = position } or nil
end

-- The built-in step kinds ---------------------------------------------------------------------------

-- The player within `within` metres (10 km by default) of a role, or `withinUnits` game units (a
-- contract's region).
MissionSteps.register("Reach", {
    check = function(step, view)
        local at, here = MissionSteps.positionOf(view, step.role), playerPosition(view)
        if step.withinUnits then return at and here and here:distance(at) <= step.withinUnits and "done" or nil end
        return near(view, at, step.within or 10e3) and "done" or nil
    end,
    mark = markRole,
    text = "Go to {role}",
})

-- The player examined a role (a wreck reached and looked at).
MissionSteps.register("Examine", {
    events = { "Examined" },
    heard = function(step, view, _, e)
        return isPlayer(view, e.by) and isRole(view, step.role, e.entity) and "done" or nil
    end,
    mark = markRole,
    text = "Examine {role}",
})

-- The player's ship docked at a role.
MissionSteps.register("Dock", {
    events = { "Docked" },
    heard = function(step, view, _, e)
        return isPlayer(view, e.ship) and isRole(view, step.role, e.station) and "done" or nil
    end,
    check = function(step, view) return dockedAt(view, step.role) and "done" or nil end,
    mark = markRole,
    text = "Dock at {role}",
})

-- The player's hold has `units` (1 by default) of `item`; `role`, when given, is where it is to be had.
MissionSteps.register("Collect", {
    events = { "Salvaged", "Traded" },
    heard = function(step, view) return heldByPlayer(view, step.item) >= (step.units or 1) and "done" or nil end,
    check = function(step, view) return heldByPlayer(view, step.item) >= (step.units or 1) and "done" or nil end,
    -- The source is a place to get it, not a thing it needs: it may be emptied by the taking.
    roles = function() return {} end,
    mark = markRole,
    progress = function(step, view) return math.min(1, heldByPlayer(view, step.item) / (step.units or 1)) end,
    text = "Collect {units} {item}",
})

-- `units` (1 by default) of `item` sold by the player while docked at a role.
MissionSteps.register("Deliver", {
    events = { "Traded" },
    heard = function(step, view, _, e)
        if e.item ~= step.item or not isPlayer(view, e.seller) or not dockedAt(view, step.role) then return nil end
        step.delivered = (step.delivered or 0) + e.units
        return step.delivered >= (step.units or 1) and "done" or nil
    end,
    mark = markRole,
    progress = function(step) return math.min(1, (step.delivered or 0) / (step.units or 1)) end,
    text = "Deliver {units} {item} to {role}",
})

-- A role lost: done when the player's ship hit it last (a station: when it is lost), cold when someone
-- else got it.
MissionSteps.register("Destroy", {
    events = { "ShipLost", "StationLost" },
    heard = function(step, view, kind, e)
        if kind == "ShipLost" and isRole(view, step.role, e.ship) then
            return e.record and isPlayer(view, e.record.killer) and "done" or "cold"
        elseif kind == "StationLost" and isRole(view, step.role, e.station) then
            return "done"
        end
        return nil
    end,
    -- Its role goes when it is done: the step's own event decides, not the role's re-check.
    roles = function() return {} end,
    mark = markRole,
    text = "Destroy {role}",
})

-- The player within `within` metres (10 km by default) of a role for `seconds` (120 by default) in
-- all; failed when the role is lost.
MissionSteps.register("Escort", {
    events = { "ShipLost" },
    heard = function(step, view, _, e) return isRole(view, step.role, e.ship) and "failed" or nil end,
    check = function(step, view, dt)
        if near(view, MissionSteps.positionOf(view, step.role), step.within or 10e3) then
            step.onPost = (step.onPost or 0) + dt
        end
        return (step.onPost or 0) >= (step.seconds or 120) and "done" or nil
    end,
    mark = markRole,
    progress = function(step) return math.min(1, (step.onPost or 0) / (step.seconds or 120)) end,
    text = "Escort {role}",
})

-- A role found inside an area (`area` metres across, 20 km by default, centred off the thing; or the
-- region of the role `at`, `areaUnits` game units in radius): done when the player comes within
-- `within` metres (3 km by default) of it. The area is marked, the thing is not.
MissionSteps.register("Search", {
    prepare = function(step, view, rng)
        if step.at then
            local c = MissionSteps.positionOf(view, step.at)
            if c then step.centre = { c.x, c.y, c.z } end
            return
        end
        local at = MissionSteps.positionOf(view, step.role)
        if not at then return end
        local area = metres(step.area or 20e3)
        local r = area * 0.6 * rng:getUniformRange(0, 1)
        local theta, z = rng:getUniformRange(0, 2 * math.pi), rng:getUniformRange(-0.2, 0.2)
        step.centre = { at.x + r * math.cos(theta), at.y + r * z, at.z + r * math.sin(theta) }
    end,
    check = function(step, view)
        return near(view, MissionSteps.positionOf(view, step.role), step.within or 3e3) and "done" or nil
    end,
    mark = function(step)
        local c = step.centre
        return c and { position = Position(c[1], c[2], c[3]), radius = step.areaUnits or metres(step.area or 20e3) } or nil
    end,
    text = "Search the area for {role}",
})

-- A contract (a role of the `contract` kind) the player took ends: served is done, given up dropped,
-- lapsed failed; a contract never taken whose project ends is closed.
MissionSteps.register("Contract", {
    events = { "ContractTaken", "ContractEnded", "ProjectEnded" },
    heard = function(step, view, kind, e)
        if not isRole(view, step.role, e.project) then return nil end
        if kind == "ContractTaken" then
            step.taken = true
        elseif kind == "ContractEnded" and isPlayer(view, e.ship) then
            return e.why == "served" and "done" or e.why == "given up" and "dropped" or "failed"
        elseif kind == "ProjectEnded" and not step.taken then
            return "closed"
        end
        return nil
    end,
    -- The project ends with the contract: its events decide.
    roles = function() return {} end,
    mark = function(step, view)
        local position = MissionSteps.positionOf(view, step.role)
        return position and { position = position } or nil
    end,
    text = "Complete the contract",
})

-- The player used `action` (a key's action or a screen, reported as `PlayerUsed`).
MissionSteps.register("Use", {
    events = { "PlayerUsed" },
    heard = function(step, _, _, e) return e.action == step.action and "done" or nil end,
    text = "Use {action}",
})

return MissionSteps
