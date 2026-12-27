local MissionDefs = require("Shared.Definitions.MissionDefs")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local MissionSources = require("Modules.Missions.Managers.MissionSources")
local TrailMissions = require("Modules.Missions.Sources.TrailMissions")
local NamedPlaceMissions = require("Modules.Missions.Sources.NamedPlaceMissions")

-- Design: doc/script/discovery.md, doc/script/missions.md

---Missions from discovery (the `Discoveries` source): what the player finds becomes something to do.
--- - The first find of a game offers to chart the system: scan it, then locate two signals.
--- - A signal heard (detected) offers to investigate it: pinpoint it, then survey it up close, which
---   examines it.
--- - A body located offers to map it up close and sell the data at a friendly station.
--- - A place told (a ruin's records, a beacon) offers to find it in the area named.
--- - A distress call offers to reach it before it fades; it goes cold when the call ends.
---Every role binds only what the player knows (`known`), and an offer the player does not take
---lapses once its thing has stayed out of range a while (`range`). While the guided start leads the
---player (`GuideMissions`) nothing is offered.
---@class DiscoveryMissions
local DiscoveryMissions = {}

local SOURCE = "Discoveries"
local Level = DiscoveryDefs.Level

MissionDefs.register({
    id = "ChartSystem", source = "discovery", title = "Chart the system",
    text = "Sweep the system with a scan, then pinpoint what it heard.",
    roles = {},
    steps = {
        { kind = "Scan", text = "Scan the system (H)" },
        { kind = "Resolve", count = 2, text = "Locate {count} signals: point at one and hold" },
    },
})

MissionDefs.register({
    id = "InvestigateSignal", source = "discovery", title = "Investigate {signal}",
    text = "Something is out there. Pinpoint it, then fly close and survey it.",
    roles = {
        { name = "signal", keep = true, select = { kind = "signal", known = "detected",
            where = { { "examined", is = false }, { "transient", is = false } } } },
    },
    steps = {
        { kind = "Survey", role = "signal", level = "located", text = "Pinpoint {signal}: point at it and hold" },
        { kind = "Survey", role = "signal", level = "mapped", text = "Survey {signal} up close" },
    },
    range = { role = "signal", offer = 0.5, graceS = 90 },
})

MissionDefs.register({
    id = "SurveyBody", source = "discovery", title = "Survey {body}",
    text = "Map it up close; a cartographic agency pays for the data.",
    roles = {
        { name = "body", keep = true, select = { kind = "body", known = "located" } },
        { name = "agency", optional = true, rebind = true, select = { kind = "station", known = "surveyed",
            where = { { "hostileToPlayer", is = false } }, near = { role = "body" }, order = "nearest" } },
    },
    steps = {
        { kind = "Survey", role = "body", level = "mapped", text = "Map {body} up close" },
        { kind = "SellData", role = "agency", hidden = true, text = "Sell the data to the cartographic agency at {agency}" },
    },
    range = { role = "body", offer = 0.35, graceS = 120 },
})

MissionDefs.register({
    id = "FindTold", source = "discovery", title = "Find {signal}",
    text = "Its place was told to you: search the area it names.",
    roles = {
        { name = "signal", keep = true, select = { kind = "signal", known = "detected", where = { { "examined", is = false } } } },
    },
    steps = {
        { kind = "Survey", role = "signal", level = "located", text = "Find {signal} in the marked area" },
        { kind = "Survey", role = "signal", level = "mapped", text = "Survey {signal} up close" },
    },
    range = { role = "signal", offer = 0.6, graceS = 120 },
})

MissionDefs.register({
    id = "AnswerDistress", source = "discovery", title = "Answer {signal}",
    text = "A ship called for help before it was lost. Reach it before the call fades.",
    roles = {
        { name = "signal", keep = true, select = { kind = "signal", known = "detected", where = { { "type", is = "distress" } } } },
    },
    steps = {
        { kind = "Survey", role = "signal", level = "surveyed", text = "Reach {signal} before it fades" },
        { kind = "Survey", role = "signal", level = "mapped", text = "Search what is left" },
    },
    range = { role = "signal", offer = 0.4, graceS = 60 },
})

-- A body's knowledge that offers a survey: located by the player's own flying or scanning.
local FOUND = { passive = true, scan = true, resolve = true }
-- At most this many discovery missions run at once: a scan that hears many things offers a few. A trail
-- being followed lasts until its end, and the way to a named place takes jumps: they take none of these places.
local MAX_ACTIVE = 3
local LONG = { FollowTrail = true, FindNamedPlace = true }

---Whether another discovery mission may be offered.
---@return boolean
function DiscoveryMissions.room()
    local MissionManager = require("Modules.Missions.Managers.MissionManager")
    local n = 0
    for _, mission in ipairs(MissionManager:active()) do
        local data = MissionManager:dataOf(mission)
        if data and data.source == "discovery" and not LONG[data.kind] then n = n + 1 end
    end
    return n < MAX_ACTIVE
end

---Offers to investigate the nearest signal the player has heard and not examined.
---@return Entity|nil mission
function DiscoveryMissions.offerNearest()
    local Query = require("Shared.Query.Query")
    local ctx = Query.context({ player = require("Modules.Player.Managers.PlayerManager"):getShip() })
    local role = MissionDefs.get("InvestigateSignal").roles[1].select
    local signal = Query.select({ kind = role.kind, known = role.known, where = role.where,
        near = "player", order = "nearest" }, ctx)[1]
    return signal and MissionSources:offer(SOURCE,
        { kind = "InvestigateSignal", key = signal, given = { signal = signal } }) or nil
end

MissionSources:register(SOURCE, {
    events = { "Discovered" },
    heard = function(sources, _, e)
        -- A story heard is nothing to go to.
        if e.how == "start" or e.space == "legend" then return end
        if require("Modules.Missions.Sources.GuideMissions").isLeading() then return end
        if not DiscoveryMissions.room() then return end
        sources:offer(SOURCE, { kind = "ChartSystem", key = "chart" })
        local entity = e.entity
        if not entity or not DiscoveryMissions.room() then return end
        if e.what == "signal" then
            local signal = entity:get(require("Modules.Discovery.Components").Signal)
            -- A place another mission leads to is that one's (`TrailMissions`, `NamedPlaceMissions`).
            if not signal or TrailMissions.leadsTo(signal.legend) or NamedPlaceMissions.leadsTo(signal.key) then
                return
            end
            if signal.kind == "distress" then
                sources:offer(SOURCE, { kind = "AnswerDistress", key = entity, given = { signal = entity } })
            elseif e.how == "told" then
                sources:offer(SOURCE, { kind = "FindTold", key = entity, given = { signal = entity } })
            elseif e.level <= Level.Located then
                sources:offer(SOURCE, { kind = "InvestigateSignal", key = entity, given = { signal = entity } })
            end
        elseif (e.what == "planet" or e.what == "moon") and e.level == Level.Located and FOUND[e.how] then
            sources:offer(SOURCE, { kind = "SurveyBody", key = entity, given = { body = entity } })
        end
    end,
})

return DiscoveryMissions
