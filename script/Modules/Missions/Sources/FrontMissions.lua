local QueryKinds = require("Shared.Query.QueryKinds")
local MissionDefs = require("Shared.Definitions.MissionDefs")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Registry = require("Core.ECS.Registry")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local Fronts = require("Modules.Factions.Managers.Fronts")
local MissionSources = require("Modules.Missions.Managers.MissionSources")
local MissionSteps = require("Modules.Missions.Managers.MissionSteps")
local GuideMissions = require("Modules.Missions.Sources.GuideMissions")
local EntityName = require("Shared.Helpers.EntityName")

-- Design: doc/script/missions.md

---Leads the player to a war front once (the `Front` source): after the guided start's fight is done, when the
---history has a front in the system or at most `JUMPS` gates away with an open way there. The mission is done by
---watching the battle for a while, or by shooting down a ship of either side; it says what each of these means for
---the player before they choose. No battle is made for it: without a war near by there is no such mission, and the
---ships are the war's own (`WarFrontSystem`).
---@class FrontMissions
local FrontMissions = {}

local SOURCE, KIND, KEY = "Front", "WatchFront", "front"
local JUMPS = 2
-- Metres from the battle that count as watching it, and the seconds of it to be seen.
local WATCH_M, WATCH_S = 25e3, 60
-- After so many seconds at a front where nobody fights it has been seen as well.
local QUIET_S = 600

local function historyModel()
    local last = require("Modules.History").Genesis.last
    return last and last.model
end

QueryKinds.register("front", {
    list = function() return Atlas.here and Fronts.of(Atlas.here) or {} end,
    key = Fronts.keyOf,
    exists = function(front) return Fronts.find(Fronts.keyOf(front)) ~= nil end,
    find = Fronts.find,
    props = {
        -- Where they fight now, else what the attacker is after; nil in another system.
        position = { type = "position", get = function(front)
            local battle = Fronts.battleOf(front)
            if battle then return Position(battle.x, battle.y, battle.z) end
            local post = Fronts.postOf(front)
            return post and QueryKinds.positionOf(post) or nil
        end },
        name = { type = "string", get = function(front)
            return "the front in " .. require("Shared.History.Narrator").systemName(historyModel(), front.system)
        end },
        system = { type = "number", get = function(front) return front.system end },
        systemName = { type = "string", get = function(front)
            return require("Shared.History.Narrator").systemName(historyModel(), front.system)
        end },
        post = { type = "string", get = function(front) return EntityName.of(Fronts.postOf(front), "the front") end },
        attacker = { type = "string", get = function(front) return Fronts.nameOf(front.attacker) end },
        defender = { type = "string", get = function(front) return Fronts.nameOf(front.defender) end },
        choices = { type = "string", cost = 2, get = Fronts.choices },
    },
})

---Whether a ship was one of those who fight at a front: its realm's, or one sworn to it.
---@param front Front
---@param faction Entity|nil
---@return boolean
local function isOfFront(front, faction)
    local live = Fronts.live(front)
    if not live or not faction then return false end
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    if FactionManager:sameRealm(faction, live.enemyEntry.entity) then return true end
    for _, defender in ipairs(live.defenders) do
        if FactionManager:sameRealm(faction, defender.entity) then return true end
    end
    return false
end

-- The player saw a front (`role`) fought over: they were within `within` metres of its battle for `seconds` in all,
-- shot down a ship of either side, or waited there through `quiet` seconds without a battle. Out of its system it
-- goes back to the way there.
MissionSteps.register("Witness", {
    events = { "ShipLost" },
    heard = function(step, view, _, e)
        local front, killer = MissionSteps.thing(view, step.role), e.record and e.record.killer
        local isPlayers = killer and view.ctx.player and killer.id == view.ctx.player.id
        return isPlayers and front and isOfFront(front, Registry:alive(e.record.faction)) and "done" or nil
    end,
    check = function(step, view, dt)
        local front = MissionSteps.thing(view, step.role)
        if not front then return nil end
        if Atlas.here ~= front.system then return "back" end
        local at = MissionSteps.positionOf(view, step.role)
        local here = view.ctx.player and QueryKinds.positionOf(view.ctx.player)
        step.near = at ~= nil and here ~= nil
            and here:distance(at) <= ScaleConfig:toGameUnits(step.within, "starSystem")
        if not step.near then return nil end
        if not step.told then
            step.told = true
            local Dockmasters = require("Modules.Comms.Managers.Dockmasters")
            local station = Dockmasters.nearest()
            if station then Dockmasters.call(station, "frontChoice", {}, 1) end
        end
        step.fought = Fronts.battleOf(front) ~= nil
        if step.fought then step.seen = (step.seen or 0) + dt else step.waited = (step.waited or 0) + dt end
        return ((step.seen or 0) >= step.seconds or (step.waited or 0) >= step.quiet) and "done" or nil
    end,
    mark = function(step, view)
        local position = MissionSteps.positionOf(view, step.role)
        return position and { position = position } or nil
    end,
    progress = function(step) return math.min(1, (step.seen or 0) / step.seconds) end,
    line = function(step)
        if not step.near then return nil end
        return step.fought and "Watch from here, or pick a side: the other will hunt you"
            or "Quiet for now: wait here for the next attack"
    end,
    text = "Fly to {front.post} and watch from a distance",
})

MissionDefs.register({
    id = KIND, source = "lead", title = "The war in {front.systemName}",
    text = "{front.attacker} attacks {front.defender}. {front.choices}",
    roles = { { name = "front", select = { kind = "front" } } },
    -- Peace, or the place taken: there is nothing to see any more.
    needs = { "front" }, lost = "closed",
    steps = {
        { kind = "Arrive", system = { role = "front", prop = "system" },
            name = { role = "front", prop = "systemName" } },
        { kind = "Witness", role = "front", within = WATCH_M, seconds = WATCH_S, quiet = QUIET_S },
    },
})

---@param system integer
---@return boolean
local function isOpen(system)
    return system == Atlas.here or require("Modules.Player.Managers.FarAssets"):journeyToward(system) ~= nil
end

---Offers the nearest front the player can get to, and has a dockmaster tell of it. Nil without one.
---@return Entity|nil mission
function FrontMissions.offerNearest()
    if not Atlas.here or MissionSources:hasOffered(SOURCE, KEY) then return nil end
    local front = Fronts.nearest(Atlas.here, JUMPS, isOpen)
    -- Without its gate the front here isn't fought.
    if not front or front.system == Atlas.here and not Fronts.live(front) then return nil end
    if front.system ~= Atlas.here then
        Knowledge:learn("system", front.system, DiscoveryDefs.Level.Located, "told", "system")
    end
    local mission = MissionSources:offer(SOURCE, { kind = KIND, key = KEY, given = { front = front } })
    local Dockmasters = require("Modules.Comms.Managers.Dockmasters")
    local station = mission and Dockmasters.nearest()
    if station then
        local props, here = QueryKinds.get("front").props, front.system == Atlas.here
        Dockmasters.call(station, here and "frontHere" or "frontFar", {
            attacker = props.attacker.get(front), defender = props.defender.get(front),
            place = here and props.post.get(front) or nil, system = props.systemName.get(front),
        }, 2)
    end
    return mission
end

MissionSources:register(SOURCE, {
    events = { "BattleBegun", "Docked", "MissionEnded", "PlayerUsed" },
    heard = function()
        if GuideMissions.isDone("GuideFight") then FrontMissions.offerNearest() end
    end,
})

return FrontMissions
