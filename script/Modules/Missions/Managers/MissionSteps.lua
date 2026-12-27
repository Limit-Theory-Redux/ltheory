local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local QueryKinds = require("Shared.Query.QueryKinds")
local QueryPredicates = require("Shared.Query.QueryPredicates")

-- Design: doc/script/missions.md

---The step kinds of missions: the verbs a mission's steps are made of. Each says how it is checked
---(on the mission system's clock, `check`, and at once on the world events it listens to, `heard`),
---which roles it needs, what it marks on the HUD and the map, and its line. A check gives nil while
---the step is not done, "done" when it is, "back" when the step before it is to be done again, or the
---outcome its mission ends with ("cold", "failed", "dropped", "closed").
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
---@field line fun(step: table, view: MissionView): string|nil A line in place of its text, while it has one
---@field text string Its line by default

---@type table<string, MissionStepKind>
local kinds = {}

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
        prepare = def.prepare, roles = def.roles or roleOnly, mark = def.mark, progress = def.progress,
        line = def.line, text = def.text,
    }
    kinds[name] = kind
    return kind
end

---@param name string
---@return MissionStepKind|nil
function MissionSteps.get(name)
    return kinds[name]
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

---Whether an entity is the player, the ship they fly, or one of their fleet's.
local function isPlayers(entity)
    return entity ~= nil and require("Modules.Factions.Managers.Reputation"):isPlayers(entity)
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

---Whether the player sold something at a role: out of their ship while docked there, or out of their
---warehouse there (`PlayerWarehouse`).
local function soldAt(view, name, seller)
    if isPlayer(view, seller) then return dockedAt(view, name) end
    local warehouse = require("Modules.Player.Managers.PlayerWarehouse"):at(MissionSteps.thing(view, name))
    return warehouse ~= nil and seller ~= nil and QueryPredicates.same(seller, warehouse)
end

---What the capture of a role's ship ends a mission with: complete when the player's fleet took it over, cold
---when another ship did; nil for any other ship's.
---@param view MissionView
---@param name string The role
---@param e table A `Captured` event
---@return string|nil outcome
function MissionSteps.capturedAs(view, name, e)
    if not isRole(view, name, e.ship) then return nil end
    return isPlayers(e.by) and "complete" or "cold"
end

---Whether the player sold something, at any station: out of their ship, or out of a warehouse of theirs.
---@param view MissionView
---@param e table A `Traded` event
---@return boolean
function MissionSteps.soldByPlayer(view, e)
    return isPlayer(view, e.seller)
        or e.seller ~= nil and require("Modules.Player.Managers.PlayerWarehouse"):isWarehouse(e.seller)
end

local function markRole(step, view)
    local position = MissionSteps.positionOf(view, step.role)
    return position and { entity = MissionSteps.thing(view, step.role), position = position } or nil
end

-- The built-in step kinds ---------------------------------------------------------------------------

-- The player within `within` metres (10 km by default) of a role, or `withinUnits` game units (a
-- contract's region); with `undocked`, in flight there. A step with `endsOnCapture` (a bounty's target)
-- ends its mission instead when the role is taken over on the way: complete when the player's fleet took
-- it, cold when another ship did. Other Reach steps (a wreck lead's raider) keep looking for another ship
-- of the faction.
MissionSteps.register("Reach", {
    events = { "Captured" },
    heard = function(step, view, _, e)
        return step.endsOnCapture and MissionSteps.capturedAs(view, step.role, e) or nil
    end,
    check = function(step, view)
        if step.undocked and require("Modules.Player.Systems.PlayerDockingSystem"):isDocked() then return nil end
        local at, here = MissionSteps.positionOf(view, step.role), playerPosition(view)
        if step.withinUnits then return at and here and here:distance(at) <= step.withinUnits and "done" or nil end
        return near(view, at, step.within or 10e3) and "done" or nil
    end,
    mark = markRole,
    text = "Go to {role}",
})

-- The player flew `by` metres (1 km by default) nearer to a role than where the step began, or is within
-- `within` metres (10 km by default) of it.
MissionSteps.register("Approach", {
    check = function(step, view)
        local at, here = MissionSteps.positionOf(view, step.role), playerPosition(view)
        if not at or not here then return nil end
        local distance = here:distance(at)
        step.from = step.from or distance
        local nearer = step.from - distance >= metres(step.by or 1e3)
        return (nearer or distance <= metres(step.within or 10e3)) and "done" or nil
    end,
    mark = markRole,
    text = "Fly toward {role}",
})

-- The player's travel drive runs (or charges), or the player is within `within` metres (10 km by default)
-- of a role already. No drive starts near a station: there its line says to fly away from it first, and how far.
MissionSteps.register("Drive", {
    check = function(step, view)
        local ship = player(view)
        local drive = ship and ship:get(require("Modules.Constructs.Components").TravelDrive)
        if drive and (drive:getState() == "charging" or drive:getState() == "active") then return "done" end
        return near(view, MissionSteps.positionOf(view, step.role), step.within or 10e3) and "done" or nil
    end,
    mark = markRole,
    line = function(_, view)
        local ship = player(view)
        if not (ship and ship:get(require("Modules.Constructs.Components").TravelDrive)) then return nil end
        local left = require("Modules.Constructs.Systems.TravelDriveSystem"):wayFromStations(ship)
        return left > 0 and "Fly away from the station first (" .. ScaleConfig:formatDistance(left) .. " to go)" or nil
    end,
    text = "Engage the travel drive",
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
    heard = function(step, view, _, e)
        if not isPlayer(view, e.by or e.buyer) then return nil end
        return heldByPlayer(view, step.item) >= (step.units or 1) and "done" or nil
    end,
    check = function(step, view) return heldByPlayer(view, step.item) >= (step.units or 1) and "done" or nil end,
    -- The source is a place to get it, not a thing it needs: it may be emptied by the taking.
    roles = function() return {} end,
    mark = markRole,
    progress = function(step, view) return math.min(1, heldByPlayer(view, step.item) / (step.units or 1)) end,
    text = "Collect {units} {item}",
})

-- `units` (1 by default) of `item` sold by the player at a role: out of their ship while docked there, or
-- out of their warehouse there.
MissionSteps.register("Deliver", {
    events = { "Traded" },
    heard = function(step, view, _, e)
        if e.item ~= step.item or not soldAt(view, step.role, e.seller) then return nil end
        step.delivered = (step.delivered or 0) + e.units
        return step.delivered >= (step.units or 1) and "done" or nil
    end,
    mark = markRole,
    progress = function(step) return math.min(1, (step.delivered or 0) / (step.units or 1)) end,
    text = "Deliver {units} {item} to {role}",
})

-- A role lost or taken over: done when the player's ship hit it last, or their fleet took it over
-- (a station: when it is lost), cold when someone else got it. With `within` (metres), back to the step
-- before once it is farther than that.
MissionSteps.register("Destroy", {
    events = { "ShipLost", "StationLost", "Captured" },
    check = function(step, view)
        local at = step.within and MissionSteps.positionOf(view, step.role)
        return at and not near(view, at, step.within) and "back" or nil
    end,
    heard = function(step, view, kind, e)
        if kind == "ShipLost" and isRole(view, step.role, e.ship) then
            return e.record and isPlayer(view, e.record.killer) and "done" or "cold"
        elseif kind == "Captured" and isRole(view, step.role, e.ship) then
            return isPlayers(e.by) and "done" or "cold"
        elseif kind == "StationLost" and isRole(view, step.role, e.station) then
            return "done"
        end
        return nil
    end,
    -- Its role goes when it is done: the step's own event decides, not the role's re-check. A role that can go
    -- without one (the player leaves its system) is the mission kind's to need (`needs`).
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

-- The player within `within` metres (10 km by default) of a role for `seconds` (120 by default) in all; back to
-- the step before once they are farther than `leave` metres. When the role is lost or taken over it is `lost`:
-- "done" for a target, "failed" (the default) for what is to be guarded.
MissionSteps.register("Stand", {
    events = { "ShipLost", "StationLost", "Captured" },
    heard = function(step, view, kind, e)
        local gone = isRole(view, step.role, kind == "StationLost" and e.station or e.ship)
        return gone and (step.lost or "failed") or nil
    end,
    check = function(step, view, dt)
        local at = MissionSteps.positionOf(view, step.role)
        if step.leave and at and not near(view, at, step.leave) then return "back" end
        if near(view, at, step.within or 10e3) then step.onPost = (step.onPost or 0) + dt end
        return (step.onPost or 0) >= (step.seconds or 120) and "done" or nil
    end,
    -- Its role going is what its events tell of.
    roles = function() return {} end,
    mark = markRole,
    progress = function(step) return math.min(1, (step.onPost or 0) / (step.seconds or 120)) end,
    text = "Stay at {role}",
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

-- Whether the player's ship holds the contract of `project` (it outlasts its project).
local function holdsContract(view, project)
    local ship = player(view)
    local contract = ship and ship:get(require("Modules.Player.Components").Contract)
    return contract ~= nil and contract.projectId == project.id
end

-- A contract (a role of the `contract` kind) the player took ends: served is done, given up dropped,
-- lapsed failed; a contract never taken whose project ends is closed.
MissionSteps.register("Contract", {
    events = { "ContractEnded", "ProjectEnded" },
    heard = function(step, view, kind, e)
        if not isRole(view, step.role, e.project) then return nil end
        if kind == "ContractEnded" and isPlayer(view, e.ship) then
            return e.why == "served" and "done" or e.why == "given up" and "dropped" or "failed"
        elseif kind == "ProjectEnded" and not holdsContract(view, e.project) then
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

-- A rescue (a role of the `contract` kind, `RescueProjectSystem`): done when the player (or a ship of
-- theirs) saved it, closed when someone else did or it got away, failed when it was robbed or lost. With
-- `within` metres, the step is also done once the player is that near the ship. The next step sees how it
-- ended.
local function rescueResult(step, view)
    local project = MissionSteps.thing(view, step.role)
    local data = project and project:get(require("Modules.Projects.Components").Project)
    if not data then return "closed" end
    if data:isOpen() then
        return step.within and near(view, MissionSteps.positionOf(view, step.role), step.within) and "done" or nil
    end
    if data.status == "failed" then return "failed" end
    local saver = require("Core.ECS.Registry"):alive(data.target.savedBy)
    local players = saver and require("Modules.Factions.Managers.Reputation"):isPlayers(saver)
    return data.status == "done" and players and "done" or "closed"
end
MissionSteps.register("Rescue", {
    events = { "ProjectEnded" },
    heard = function(step, view, _, e)
        return isRole(view, step.role, e.project) and rescueResult(step, view) or nil
    end,
    check = function(step, view) return rescueResult(step, view) end,
    -- Its project says how it ended, not the role's re-check.
    roles = function() return {} end,
    mark = markRole,
    text = "Save the ship under attack",
})

-- Discovery (doc/script/discovery.md) ------------------------------------------------------------------

local function knowledge() return require("Modules.Discovery.Managers.Knowledge") end
local function discoveryLevel(name) return require("Shared.Definitions.DiscoveryDefs").levelOf(name) end
local function now() return require("Modules.Economy.Systems.MarketplaceSystem"):now() end

-- What the player knows of a role reached `level` ("surveyed" by default): the player stayed near it
-- (or mapped it, which examines a signal). Done at once with discovery off.
MissionSteps.register("Survey", {
    events = { "Discovered" },
    heard = function(step, view, _, e)
        return isRole(view, step.role, e.entity) and e.level >= discoveryLevel(step.level or "surveyed") and "done" or nil
    end,
    check = function(step, view)
        local thing, kind = MissionSteps.thing(view, step.role), view.ctx.kinds[step.role]
        if thing == nil or not kind then return nil end
        return QueryKinds.knownLevel(kind.name, thing) >= discoveryLevel(step.level or "surveyed") and "done" or nil
    end,
    progress = function(step, view)
        local thing, f = require("Modules.Discovery.Systems.DiscoverySystem"):surveyState()
        local mine = MissionSteps.thing(view, step.role)
        return thing and mine and thing.entity and thing.entity.id == mine.id and f or nil
    end,
    -- A thing only detected is marked as the area it may be in, not where it is.
    mark = function(step, view)
        local thing = MissionSteps.thing(view, step.role)
        local id = thing ~= nil and thing.id or nil
        local record = id and knowledge():recordOf("entity", id)
        local fuzz = record and record.level == discoveryLevel("detected") and record.fuzz
        local at = fuzz and MissionSteps.positionOf(view, step.role)
        if at then return { position = Position(at.x + fuzz.x, at.y + fuzz.y, at.z + fuzz.z), radius = fuzz.r } end
        return markRole(step, view)
    end,
    text = "Survey {role}",
})

-- The player swept the system with a scan since the step began.
MissionSteps.register("Scan", {
    events = { "SystemScanned" },
    prepare = function(step) step.since = now() end,
    heard = function() return "done" end,
    check = function(step)
        local scan = knowledge().scan
        return scan and scan.at >= (step.since or 0) and "done" or nil
    end,
    roles = function() return {} end,
    text = "Scan the system",
})

-- The player located `count` signals (1 by default) since the step began.
local function signalsLocatedSince(since)
    local n, located = 0, discoveryLevel("located")
    for _, record in pairs(knowledge():all("entity")) do
        if record.what == "signal" and record.level >= located and record.at >= since and record.how ~= "start" then n = n + 1 end
    end
    return n
end
MissionSteps.register("Resolve", {
    events = { "Discovered" },
    prepare = function(step) step.since = now() end,
    heard = function(step) return signalsLocatedSince(step.since or 0) >= (step.count or 1) and "done" or nil end,
    check = function(step) return signalsLocatedSince(step.since or 0) >= (step.count or 1) and "done" or nil end,
    progress = function(step) return math.min(1, signalsLocatedSince(step.since or 0) / (step.count or 1)) end,
    roles = function() return {} end,
    text = "Locate {count} signals",
})

-- The player sold exploration data at a role's cartographic agency (at any station without a role).
MissionSteps.register("SellData", {
    events = { "DataSold" },
    heard = function(step, view, _, e)
        return (not step.role or isRole(view, step.role, e.station)) and "done" or nil
    end,
    mark = markRole,
    text = "Sell the data at {role}",
})

-- Travel (ai/inter-system-travel.md) ----------------------------------------------------------------------

-- Where each step's way out of the system the player is in begins, looked up once a second.
local ways = setmetatable({}, { __mode = "k" })

---The way to the system of `step`, as the player's journey there would start (`FarAssets:journeyToward`).
---@return { at: number, position: Position|nil, cut: boolean }
local function wayOf(step)
    local way, at = ways[step], now()
    if not way or at < way.at or at - way.at > 1 then
        way = { at = at }
        way.position, way.cut = require("Modules.Player.Managers.FarAssets"):journeyToward(step.system)
        ways[step] = way
    end
    return way
end

-- The player is in the galaxy's system `system` (its `name` for the line). Marks the gate the way there
-- begins at; where the ways the player knows are all closed, nothing is marked and the line says so.
MissionSteps.register("Arrive", {
    check = function(step)
        return require("Modules.Discovery.Managers.Atlas").here == step.system and "done" or nil
    end,
    roles = function() return {} end,
    mark = function(step)
        local way = wayOf(step)
        return way.position and way or nil
    end,
    line = function(step) return wayOf(step).cut and "No open way to the {name} system" or nil end,
    text = "Travel to the {name} system",
})

-- The player used `action` (a key's action or a screen, reported as `PlayerUsed`).
MissionSteps.register("Use", {
    events = { "PlayerUsed" },
    heard = function(step, _, _, e) return e.action == step.action and "done" or nil end,
    text = "Use {action}",
})

return MissionSteps
