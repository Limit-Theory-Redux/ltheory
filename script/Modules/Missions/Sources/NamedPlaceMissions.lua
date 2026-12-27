local LocalHistory = require("Shared.History.LocalHistory")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local MissionDefs = require("Shared.Definitions.MissionDefs")
local Query = require("Shared.Query.Query")
local QueryKinds = require("Shared.Query.QueryKinds")
local MissionManager = require("Modules.Missions.Managers.MissionManager")
local MissionSources = require("Modules.Missions.Managers.MissionSources")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")

-- Design: doc/script/missions.md, doc/script/history.md (The end screen)

---Leads the player to the place the screen they entered the game from named (`LocalStory.place`), once (the
---`NamedPlace` source): through the gates to its system, to the place's signal there, and to survey it. It is
---offered once the guided start leads no more and there is an open way, and only for a place there is
---something to find at. The game saves the place until then.
---@class NamedPlaceMissions
local NamedPlaceMissions = {}

local SOURCE = "NamedPlace"
local KIND = "FindNamedPlace"

---@type integer|nil The history's remnant the place is of, until it is offered
local kept = nil

local ARRIVE = { kind = "Arrive", system = { role = "remnant", prop = "system" },
    name = { role = "remnant", prop = "systemName" } }
local FIND = {
    { kind = "Survey", role = "place", level = "located", text = "Find {remnant} in the marked area" },
    { kind = "Survey", role = "place", level = "mapped", text = "Survey {remnant} up close" },
}

MissionDefs.register({
    id = KIND, source = "discovery", title = "Find {remnant}", text = "{remnant.story}",
    roles = {
        { name = "remnant", select = { kind = "remnant" } },
        { name = "place", optional = true, select = { kind = "signal",
            where = { { "key", is = { role = "remnant", prop = "signalKey" } } } } },
    },
    -- Ruins someone settled in again are nothing to find any more.
    needs = { "remnant" },
    steps = { ARRIVE },
    stepDone = function(view, index)
        if view.data.steps[index].kind ~= "Arrive" then return nil end
        local ctx = view.ctx
        ctx.roles.place = nil
        Query.bind(view.def.roles, ctx)
        MissionManager:rememberRoles(view.entity)
        local place = ctx.roles.place
        if not place then return nil end
        if Knowledge:entityLevel(place) < DiscoveryDefs.Level.Detected then
            require("Modules.Discovery.Systems.SignalSystem"):tell(place)
        end
        return FIND
    end,
    -- The place stays behind when the player leaves its system.
    roleLost = function(view, role)
        if role ~= "place" or view.ctx.roles.remnant.system == Atlas.here then return false end
        MissionManager:replaceSteps(view, { ARRIVE })
        return true
    end,
})

---Keeps the place a story named, to be offered. One that is no remnant (a system two factions contend for) has
---nothing to find, and with discovery off nothing is hidden.
---@param place LocalPlace|nil
function NamedPlaceMissions.keep(place)
    kept = place and place.remnant and Knowledge:enabled() and place.remnant.id or nil
end

---The remnant kept (`CivRemnant.id`), for a save.
---@return integer|nil
function NamedPlaceMissions.kept() return kept end

---@param id integer|nil
function NamedPlaceMissions.restore(id) kept = id end

---Whether the mission under way leads to the signal `key` (`SignalComponent.key`).
---@param key any
---@return boolean
function NamedPlaceMissions.leadsTo(key)
    if key == nil then return false end
    for _, mission in ipairs(MissionManager:active()) do
        if MissionManager:dataOf(mission).kind == KIND then
            local remnant = MissionManager:viewOf(mission).ctx.roles.remnant
            if remnant and QueryKinds.get("remnant").props.signalKey.get(remnant) == key then return true end
        end
    end
    return false
end

---Whether a trail the player follows leads to the remnant's battle already.
---@param remnant CivRemnant
---@return boolean
local function isOnTrail(remnant)
    local model = require("Modules.History").Genesis.last.model
    local legend = require("Modules.Discovery.Managers.LegendSignals").battleOf(model, remnant)
    return legend ~= nil and require("Modules.Missions.Sources.TrailMissions").leadsTo(legend.id)
end

---Whether the player has an open way to the system, or is in it.
---@param system integer
---@return boolean
local function isReachable(system)
    return system == Atlas.here or require("Modules.Player.Managers.FarAssets"):journeyToward(system) ~= nil
end

MissionSources:register(SOURCE, {
    events = { "MissionEnded", "PlayerUsed" },
    heard = function(sources)
        if not kept or require("Modules.Missions.Sources.GuideMissions").isLeading() then return end
        local remnants = QueryKinds.get("remnant")
        local remnant = remnants.find(kept)
        if not remnant or not remnants.exists(remnant)
            or Atlas:wasExamined(remnant.system, remnants.props.signalKey.get(remnant)) then
            kept = nil
            return
        end
        if isOnTrail(remnant) or not isReachable(remnant.system) then return end
        -- The screen told of its system.
        Knowledge:learn("system", remnant.system, DiscoveryDefs.Level.Located, "told", "system")
        if sources:offer(SOURCE, { kind = KIND, key = "remnant " .. kept, given = { remnant = remnant } }) then
            kept = nil
        end
    end,
})

return NamedPlaceMissions
