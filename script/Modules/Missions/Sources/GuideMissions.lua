local WorldEvents = require("Shared.Helpers.WorldEvents")
local MissionDefs = require("Shared.Definitions.MissionDefs")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local MissionManager = require("Modules.Missions.Managers.MissionManager")
local MissionSources = require("Modules.Missions.Managers.MissionSources")

-- Design: doc/script/missions.md

---The guided start (the `Guide` source): the first missions of a new game, one at a time, in the
---order they are added (`add`). Each is an ordinary mission kind, bound in the live system like any
---other, so one whose things the system lacks is passed over, and is tried again when the next one is
---due.
---
---A mission counts as done once it was completed or skipped, or once the player did what it teaches
---on their own (its `did`), whichever comes first; a done one is not given. One that lost its things
---(its pirate shot by another, its system left) is given again with others. When the system lacks the
---things for all that is left, the guide hands the player on to other work (`after`) and leads no more. A
---mission that can `wait` is still given later, once its things turn up: it is offered beside the player's
---other missions then. The guide ends when no mission is left to give, when the player ends it (`stop`),
---and it rests while Settings > Interface > Tutorials is off.
---
---What it remembers are keys among those its source has offered (`MissionSources.offered`), which
---the game saves: `begun`, `handedOn`, `ended`, `done:<mission kind>` and `told:<mission kind>`.
---@class GuideMissions
local GuideMissions = {}

local SOURCE = "Guide"

---@class GuideEntry
---@field kind string A `MissionDefs` id
---@field did table<WorldEventKind, fun(e: table, ship: Entity): boolean> The events that show it was done already
---@field when (fun(): boolean)|nil Whether it can be given in this game
---@field waits boolean|nil Whether it is still given after the guide handed the player on

---What follows the guide once its missions are through (not when the player ends it): offers the player
---something to go on with, a mission or nil. Unset, nothing follows.
---@type (fun(): Entity|nil)|nil
GuideMissions.after = nil

---Told of each of the guide's missions the first time it is given.
---@type (fun(view: MissionView))|nil
GuideMissions.onGiven = nil

---@type GuideEntry[]
local entries = {}
-- An offer is being made: what it tells the player may be an event the guide hears.
local offering = false

---Adds a mission to the guide, after those added before it.
---@param def MissionKindDefinition Its source is `tutorial`
---@param entry table A `GuideEntry` without its kind
function GuideMissions.add(def, entry)
    MissionDefs.register(def)
    entries[#entries + 1] = { kind = def.id, did = entry.did, when = entry.when, waits = entry.waits }
end

---The guide's mission kinds, in order.
---@return string[]
function GuideMissions.kinds()
    local out = {}
    for i, entry in ipairs(entries) do out[i] = entry.kind end
    return out
end

local function has(key) return MissionSources:hasOffered(SOURCE, key) end

local function remember(key)
    MissionSources.offered[SOURCE] = MissionSources.offered[SOURCE] or {}
    MissionSources.offered[SOURCE][key] = true
end

---Whether a mission of the guide counts as done.
---@param kind string
---@return boolean
function GuideMissions.isDone(kind) return has("done:" .. kind) end

---Whether the guide has begun in this game and not ended.
---@return boolean
function GuideMissions.isRunning() return has("begun") and not has("ended") end

---Whether a mission kind is one of the guide's.
---@param kind string
---@return boolean
function GuideMissions.owns(kind)
    for _, entry in ipairs(entries) do
        if entry.kind == kind then return true end
    end
    return false
end

---The guide's mission the player has now, or nil.
---@return Entity|nil
function GuideMissions.current()
    for _, mission in ipairs(MissionManager:active()) do
        if GuideMissions.owns(MissionManager:dataOf(mission).kind) then return mission end
    end
    return nil
end

local function enabled() return GameState.ui.tutorials ~= false end

---Whether the guide leads the player now: it runs, the Tutorials setting is on, and it hasn't handed them
---on. The sources that offer on their own what it teaches keep quiet meanwhile.
---@return boolean
function GuideMissions.isLeading()
    return GuideMissions.isRunning() and enabled() and not has("handedOn")
end

---Whether the guide leads the player and one of its missions is still to come: neither given nor done.
---@param kind string
---@return boolean
function GuideMissions.isAhead(kind)
    if not GuideMissions.isLeading() or GuideMissions.isDone(kind) then return false end
    local mission = GuideMissions.current()
    return not (mission and MissionManager:dataOf(mission).kind == kind)
end

---Gives the first mission not done that this system has the things for, when the player has none of
---the guide's. With none to give, it hands the player on, and ends unless one can wait. In a place
---without stations (between systems) it does nothing.
---@param follow boolean|nil Whether the player is to follow the mission given though the guide leads no more
function GuideMissions.advance(follow)
    if offering or not GuideMissions.isRunning() or not enabled() or GuideMissions.current() then return end
    if not PlayerManager:getShip() then return end
    if #require("Modules.Spawning.Systems.SpawnerSystem"):getStations() == 0 then return end
    local MissionSystem = require("Modules.Missions.Systems.MissionSystem")
    local leading, waiting = GuideMissions.isLeading(), false
    for _, entry in ipairs(entries) do
        local open = not GuideMissions.isDone(entry.kind) and (leading or entry.waits)
        waiting = waiting or open and entry.waits == true
        if open and not (entry.when and not entry.when()) then
            offering = true
            local mission = MissionSources:offer(SOURCE, { kind = entry.kind, key = entry.kind, again = true })
            offering = false
            local view = mission and MissionManager:viewOf(mission)
            if view and view.data:isActive() then
                -- It is what the player follows, whatever else was offered meanwhile; one given later leaves
                -- them at what they do, unless it takes the place of one they followed. An offer whose steps
                -- were all done already has completed by now, and its end gave the next.
                if leading or follow then MissionSystem:track(mission) end
                if GuideMissions.onGiven and not has("told:" .. entry.kind) then
                    remember("told:" .. entry.kind)
                    GuideMissions.onGiven(view)
                end
                return
            end
            -- An offer that completed at once may have gone through the rest of the guide.
            if not GuideMissions.isRunning() or GuideMissions.current() then return end
        end
    end
    if not waiting then remember("ended") end
    if not leading then return end
    remember("handedOn")
    Log.Debug("[Missions] the guide hands the player on")
    local next = GuideMissions.after and GuideMissions.after()
    if next then MissionSystem:track(next) end
end

---Begins the guide (a new game). Does nothing in a game where it has begun before.
function GuideMissions.begin()
    if has("begun") or not enabled() then return end
    remember("begun")
    GuideMissions.advance()
end

---Whether something the guide does only once is still to do, which it is not from now on.
---@param key string
---@return boolean
function GuideMissions.once(key)
    if not has("begun") or has(key) then return false end
    remember(key)
    return true
end

---Ends the guide for this game, with the mission it is at.
function GuideMissions.stop()
    if not GuideMissions.isRunning() then return end
    remember("ended")
    local mission = GuideMissions.current()
    if mission then require("Modules.Missions.Systems.MissionSystem"):drop(mission, "skipped") end
end

---Follows the Tutorials setting: off, the guide's mission is taken back without a word; on, it goes on.
function GuideMissions.refresh()
    if not GuideMissions.isRunning() then return end
    local mission = GuideMissions.current()
    if enabled() then
        GuideMissions.advance()
    elseif mission then
        require("Modules.Missions.Systems.MissionSystem"):drop(mission, "lapsed")
    end
end

MissionSources:register(SOURCE, {
    events = { "Docked", "Examined", "MissionEnded", "PlayerUsed", "ShipLost", "SystemScanned" },
    heard = function(_, kind, e)
        if not GuideMissions.isRunning() then return end
        local ship = PlayerManager:getShip()
        local did = false
        for _, entry in ipairs(entries) do
            if entry.did[kind] and entry.did[kind](e, ship) then
                remember("done:" .. entry.kind)
                did = true
            end
        end
        -- Ships are lost by the dozen in a battle: only the player's own kill is worth another look.
        if kind == "ShipLost" and not did then return end
        if kind == "MissionEnded" and GuideMissions.owns(e.missionKind)
            and (e.outcome == "complete" or e.outcome == "skipped") then
            remember("done:" .. e.missionKind)
        end
        GuideMissions.advance(kind == "MissionEnded" and GuideMissions.owns(e.missionKind) and e.tracked)
    end,
})

return GuideMissions
