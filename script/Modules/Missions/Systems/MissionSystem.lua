local Query = require("Shared.Query.Query")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local MissionDefs = require("Shared.Definitions.MissionDefs")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local MissionManager = require("Modules.Missions.Managers.MissionManager")
local MissionSources = require("Modules.Missions.Managers.MissionSources")
local MissionSteps = require("Modules.Missions.Managers.MissionSteps")

-- Design: doc/script/missions.md

---Runs the player's active missions. Each mission's current step is checked every `checkS` and at
---once on the world events its kind listens to; a done step moves the mission on (with the steps its
---kind adds then), and the last one done completes it. Every `recheckS` the roles the steps still
---need are checked again: one gone or no longer matching is bound again when its role may be, and
---otherwise ends the mission as its kind says (`lost`: cold or failed). One mission is tracked (the
---player picks it; when it ends, the oldest still running takes over). Notices of a new mission, a
---step done and an end are queued for the HUD, and held back while the player's ship is in a fight
---(hit or hitting in the last `fightHoldS`). Runs at PreSim while the player has a ship.
---@class MissionSystem
local MissionSystem = Class("MissionSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

---@class MissionNotice
---@field kind "new"|"step"|"end"
---@field mission Entity
---@field title string
---@field text string The step done, or the outcome
---@field outcome string|nil

function MissionSystem:registerVars()
    self.profiler = QuickProfiler("MissionSystem", false, false)
    self.checkS = 1
    self.untilCheck = 0
    self.recheckS = 4
    self.untilRecheck = 0
    self.fightHoldS = 10
    self.lastFightAt = -math.huge
    ---@type integer|nil The tracked mission's entity id
    self.trackedId = nil
    ---@type MissionNotice[]
    self.notices = {}
    ---@type table<string, fun()> The world event kinds listened to, each with its unsubscribe
    self.listening = {}
end

function MissionSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker)
        local ship = PlayerManager:getShip()
        if ship and (victim == ship or attacker == ship) then self.lastFightAt = MarketplaceSystem:now() end
    end)
    MissionSources.onOffered = function(mission) self:offered(mission) end
end

---Listens to the world event kinds the active missions' current steps do, and those that end them (their
---kind's `ends`), and to no others: a kind no mission waits on (a trade, while nothing is to be delivered)
---costs its reporter nothing.
function MissionSystem:listen()
    local wanted = {}
    for _, mission in ipairs(MissionManager:active()) do
        local data = MissionManager:dataOf(mission)
        local step = data and data:currentStep()
        local stepKind = step and MissionSteps.get(step.kind)
        for _, kind in ipairs(stepKind and stepKind.events or {}) do wanted[kind] = true end
        local def = data and MissionDefs.get(data.kind)
        for kind in pairs(def and def.ends or {}) do wanted[kind] = true end
    end
    for kind, unsubscribe in pairs(self.listening) do
        if not wanted[kind] then
            unsubscribe()
            self.listening[kind] = nil
        end
    end
    for kind in pairs(wanted) do
        if not self.listening[kind] then
            self.listening[kind] = WorldEvents:subscribe(kind, function(payload) self:heard(kind, payload) end)
        end
    end
end

---@param e EventData
function MissionSystem:onPreSim(e)
    if not PlayerManager:getShip() then return end
    local dt = e:deltaTime()
    self.untilCheck = self.untilCheck - dt
    self.untilRecheck = self.untilRecheck - dt
    if self.untilCheck > 0 then return end
    local elapsed = self.checkS - self.untilCheck
    self.untilCheck = self.checkS
    self.profiler:start()
    local recheck = self.untilRecheck <= 0
    -- The time since the last re-check: a long frame (a fast clock) may hold more than `recheckS`.
    local sinceRecheck = self.recheckS - self.untilRecheck
    if recheck then self.untilRecheck = self.recheckS end
    for _, mission in ipairs(MissionManager:active()) do
        local view = MissionManager:viewOf(mission)
        if view then
            local step = view.data:currentStep()
            if step then self:result(view, MissionSteps.get(step.kind).check(step, view, elapsed)) end
            if recheck and view.data:isActive() then self:recheckRoles(view) end
            if recheck and view.data:isActive() and view.def.upkeep then view.def.upkeep(view) end
            if recheck and view.data:isActive() and view.def.range then self:checkRange(view, sinceRecheck) end
        end
    end
    self:listen()
    self.profiler:stop()
end

---Tells the active missions of an event of `kind`: the current step, if it listens to it, and then what of
---the mission's kind ends with it (`ends`).
---@param kind string
---@param payload table
function MissionSystem:heard(kind, payload)
    if not PlayerManager:getShip() then return end
    for _, mission in ipairs(MissionManager:active()) do
        local view = MissionManager:viewOf(mission)
        local step = view and view.data:currentStep()
        local stepKind = step and MissionSteps.get(step.kind)
        if stepKind then
            for _, k in ipairs(stepKind.events) do
                if k == kind then
                    self:result(view, stepKind.heard(step, view, kind, payload))
                    break
                end
            end
        end
        local ends = view and view.def.ends and view.def.ends[kind]
        local outcome = ends and view.data:isActive() and ends(view, payload)
        if outcome then self:finish(view, outcome) end
    end
end

-- Steps ----------------------------------------------------------------------------------------------

---Acts on a step's check: moves the mission on when it is done, or a step back, or ends it with any other
---outcome.
---@param view MissionView
---@param result string|nil
function MissionSystem:result(view, result)
    if result == "done" then
        self:advance(view)
    elseif result == "back" then
        local data = view.data
        if data.current == 1 then return end
        data.current = data.current - 1
        data.steps[data.current].done = false
        self:listen()
    elseif result then
        self:finish(view, result)
    end
end

---The current step is done: the kind's added steps go after it, and the next step is checked at once
---(it may be done already); past the last step the mission is complete.
---@param view MissionView
function MissionSystem:advance(view)
    local data = view.data
    -- A mission whose steps keep being done at once moves through them all in one go.
    for _ = 1, 64 do
        local step = data.steps[data.current]
        step.done = true
        self:notify("step", view, MissionManager:stepText(view, step))
        local added = view.def.stepDone and view.def.stepDone(view, data.current)
        if added and #added > 0 then MissionManager:insertSteps(view, added) end
        data.current = data.current + 1
        local nextStep = data.steps[data.current]
        if not nextStep then return self:finish(view, "complete") end
        local result = MissionSteps.get(nextStep.kind).check(nextStep, view, 0)
        if result ~= "done" then
            self:listen()
            return self:result(view, result)
        end
    end
end

---The roles the steps still to do need, and those the mission needs to its end (its kind's `needs`).
---@param view MissionView
---@return table<string, boolean>
local function rolesNeeded(view)
    local needed, data = {}, view.data
    for _, name in ipairs(view.def.needs or {}) do needed[name] = true end
    for i = data.current, #data.steps do
        local step = data.steps[i]
        for _, name in ipairs(MissionSteps.get(step.kind).roles(step)) do needed[name] = true end
    end
    return needed
end

---Checks the roles the steps still need: one bound again is kept, one lost ends the mission.
---@param view MissionView
function MissionSystem:recheckRoles(view)
    local needed = rolesNeeded(view)
    if not next(needed) then return end
    local changes = Query.recheck(view.def.roles, view.ctx, needed)
    if #changes == 0 then return end
    for _, change in ipairs(changes) do
        local lost = not change.rebound and not (view.def.roleLost and view.def.roleLost(view, change.role))
        if lost then return self:finish(view, view.def.lost) end
    end
    MissionManager:rememberRoles(view.entity)
    self:listen()
end

---Whether the player took a mission: tracks it, or did a step of it.
---@param view MissionView
---@return boolean
function MissionSystem:taken(view)
    return self.trackedId == view.entity.id or view.data.current > 1
end

---An untaken mission whose range role has stayed too far from the player's ship lapses (its kind's
---`range`): quietly, no card.
---@param view MissionView
---@param dt number Seconds since the last check
function MissionSystem:checkRange(view, dt)
    if self:taken(view) then
        view.data.farS = nil
        return
    end
    local range = view.def.range
    local at = MissionSteps.positionOf(view, range.role)
    local ship = PlayerManager:getShip()
    local here = ship and require("Shared.Query.QueryKinds").positionOf(ship)
    if not (at and here) then return end
    local reach = require("Modules.Discovery.Systems.DiscoverySystem").reach
    if here:distance(at) <= range.offer * reach then
        view.data.farS = nil
        return
    end
    view.data.farS = (view.data.farS or 0) + dt
    if view.data.farS >= (range.graceS or 60) then self:finish(view, "lapsed") end
end

-- Missions -------------------------------------------------------------------------------------------

---A mission was offered: it is told, and tracked when nothing is.
---@param mission Entity
function MissionSystem:offered(mission)
    local view = MissionManager:viewOf(mission)
    if not view then return end
    if not self:tracked() then self.trackedId = mission.id end
    self:listen()
    self:notify("new", view, view.def.text and MissionManager:fill(view, view.def.text) or "")
    if view.def.upkeep then view.def.upkeep(view) end
    -- Its first step may be done already.
    local step = view.data:currentStep()
    if step then self:result(view, MissionSteps.get(step.kind).check(step, view, 0)) end
end

---@param view MissionView
---@param outcome string
function MissionSystem:finish(view, outcome)
    MissionManager:finish(view.entity, outcome)
    self:listen()
    -- A lapsed offer goes without a card.
    if outcome ~= "lapsed" then self:notify("end", view, outcome, outcome) end
    local tracked = self.trackedId == view.entity.id
    if tracked then
        local next = MissionManager:active()[1]
        self.trackedId = next and next.id or nil
    end
    WorldEvents:report("MissionEnded", { mission = view.entity, missionKind = view.data.kind, outcome = outcome,
        tracked = tracked })
end

---Gives up a mission (the player dropped it, or skipped a tutorial).
---@param mission Entity
---@param outcome string|nil "dropped" by default
function MissionSystem:drop(mission, outcome)
    local view = MissionManager:viewOf(mission)
    if view and view.data:isActive() then self:finish(view, outcome or "dropped") end
end

---The tracked mission, if it is still running.
---@return Entity|nil
function MissionSystem:tracked()
    local mission = self.trackedId and require("Core.ECS.Entity")(self.trackedId)
    local data = mission and MissionManager:dataOf(mission)
    return data and data:isActive() and mission or nil
end

---Tracks an active mission.
---@param mission Entity
---@return boolean
function MissionSystem:track(mission)
    local data = MissionManager:dataOf(mission)
    if not data or not data:isActive() then return false end
    self.trackedId = mission.id
    return true
end

-- Notices --------------------------------------------------------------------------------------------

---@param kind "new"|"step"|"end"
---@param view MissionView
---@param text string
---@param outcome string|nil
function MissionSystem:notify(kind, view, text, outcome)
    self.notices[#self.notices + 1] = {
        kind = kind, mission = view.entity, title = MissionManager:title(view), text = text, outcome = outcome,
    }
end

---Whether the player's ship is in a fight: notices wait.
---@return boolean
function MissionSystem:inFight()
    return MarketplaceSystem:now() - self.lastFightAt < self.fightHoldS
end

---The oldest notice not shown yet, taken off the queue; nil while there is none or in a fight. The
---new missions that wait with it are told in one notice.
---@return MissionNotice|nil
function MissionSystem:nextNotice()
    if #self.notices == 0 or self:inFight() then return nil end
    local notice = table.remove(self.notices, 1)
    if notice.kind ~= "new" then return notice end
    local count = 1
    for i = #self.notices, 1, -1 do
        if self.notices[i].kind == "new" then
            table.remove(self.notices, i)
            count = count + 1
        end
    end
    if count == 1 then return notice end
    return { kind = "new", mission = notice.mission, title = string.format("%d new missions", count), text = "" }
end

---Forgets the missions, the keys offered, the tracked mission and the notices (the game ended).
function MissionSystem:clear()
    MissionManager:clear()
    MissionSources:clear()
    require("Modules.Missions.Sources.NamedPlaceMissions").restore(nil)
    self:listen()
    self.trackedId = nil
    self.notices = {}
    self.lastFightAt = -math.huge
end

return MissionSystem()
