-- The mission that follows a war's trail (doc/script/missions.md), in a Galaxy new game:
-- - examining a battlefield whose trail goes on in another system offers it, once, with the way there;
-- - the way there leaves out a link known to be closed;
-- - it comes through a save and a load;
-- - in the system it leads to, it goes on to find and survey the place there, and no other mission is offered
--   for that place; leaving first puts the arrival back;
-- - each survey adds the next leg, and the trail's end completes it.
--
--   ./target/release/ltr Discovery/TrailMissionsTest
local Discovery      = require('Modules.Discovery')
local LegendTrail    = require('Modules.Discovery.Managers.LegendTrail')
local Missions       = require('Modules.Missions')
local WorldEvents    = require('Shared.Helpers.WorldEvents')
local Legends        = require('Shared.History').Legends
local Level          = require('Shared.Definitions.DiscoveryDefs').Level
local LegendGame     = require('States.App.Tests.Support.LegendGame')

local MissionManager, MissionHud = Missions.Manager, Missions.Hud

---@class TrailMissionsTest: LegendGame
local TrailMissionsTest = LegendGame.define("TrailMissionsTest")

local KIND = "FollowTrail"
-- The mission system checks its steps each second, and its roles every four.
local CHECK_FRAMES = 60 * 20

local function battle(legend) return legend.kind == Legends.Kind.Battle and legend.notable end

---The missions of a kind, or those that came from `entity`.
local function missions(kind, entity)
    local out = {}
    for _, mission in ipairs(MissionManager:all()) do
        local data = MissionManager:dataOf(mission)
        if (not kind or data.kind == kind) and (not entity or data.keyId == entity.id) then out[#out + 1] = mission end
    end
    return out
end

---The mission's current step's kind, and the legend it leads to.
function TrailMissionsTest:now()
    local mission = missions(KIND)[1]
    local data = MissionManager:dataOf(mission)
    if not data or not data:isActive() then return nil, nil, data end
    return data:currentStep().kind, MissionManager:viewOf(mission).ctx.roles.legend, data
end

function TrailMissionsTest:checkArrive(when, onto)
    local kind, legend = self:now()
    self:check(kind == "Arrive", "%s: the mission is to arrive (%s)", when, tostring(kind))
    self:check(legend ~= nil and legend.id == onto.id, "%s: at %s", when, Legends.title(onto))
    local line = MissionHud.lineOf(missions(KIND)[1])
    local name = self:model().systems[onto.system].name
    self:check(line.step:find(name, 1, true) ~= nil, "%s: its step names the system (%s)", when, tostring(line.step))
    self:check(line.title:find(Legends.title(onto), 1, true) ~= nil, "%s: its title the place (%s)", when, line.title)
end

---With the first link of the way closed, the way there leads by another gate, or there is none.
function TrailMissionsTest:checkClosedWay(onto)
    local FarAssets = require('Modules.Player.Managers.FarAssets')
    local GalaxyRoute = require('Modules.Travel.Managers.GalaxyRoute')
    local open = FarAssets:journeyToward(onto.system)
    if not self:check(open ~= nil, "there is a way there") then return end
    local here = self.galaxySystem
    local first = GalaxyRoute.journey(self.galaxy, here, onto.system)[2]
    -- The player knows the state of the gates of the system they are in.
    local gate = require('Modules.Travel.Managers.GateManager').gates:between(here, first)
    local state = gate.state
    gate.state = "ruined"
    local round, cut = FarAssets:journeyToward(onto.system)
    gate.state = state
    self:check(cut and round == nil or round ~= nil and round:distance(open) > 1,
        "a closed link is not taken (%s)", cut and "no other way" or "another gate")
end

---In the next place's system: the mission finds and surveys the place.
---@return Entity|nil
function TrailMissionsTest:checkPlace(onto)
    self:waitUntil("the mission goes on at the arrival", CHECK_FRAMES, function() return self:now() == "Survey" end)
    local kind, legend, data = self:now()
    local there = kind == "Survey" and legend.id == onto.id
    if not self:check(there, "it is to find %s", Legends.title(onto)) then return nil end
    self:check(#data.steps == data.current + 1, "and then to survey it (%d of %d)", data.current, #data.steps)
    local place = LegendTrail.signalOf(onto.id)
    local role = MissionManager:viewOf(missions(KIND)[1]).ctx.roles.place
    self:check(place ~= nil and role ~= nil and role.id == place.id, "its place is the signal there")
    self:waitUntil("the place is told", CHECK_FRAMES, function()
        return Discovery.Knowledge:entityLevel(place) >= Level.Detected
    end)
    self:check(MissionHud.lineOf(missions(KIND)[1]).mark ~= nil, "it is marked")
    self:check(#missions(nil, place) == 0, "no other mission is offered for it (%d)", #missions(nil, place))
    return place
end

---Three trails under way leave room for other discovery missions.
function TrailMissionsTest:checkRoom()
    local DiscoveryMissions = require('Modules.Missions.Sources.DiscoveryMissions')
    for _, mission in ipairs(MissionManager:all(true)) do MissionManager:finish(mission, "closed") end
    local offered = 0
    for _, legend in ipairs(self:model().legends) do
        if offered < 3 and legend.notable and Missions.Sources:offer("Trails",
            { kind = KIND, key = "room " .. legend.id, given = { legend = legend } }) then
            offered = offered + 1
        end
    end
    self:check(offered == 3 and DiscoveryMissions.room(), "with %d trails open, a find still offers a mission", offered)
end

function TrailMissionsTest:playScript()
    WorldEvents.checking = true
    local legends = self:model().legends
    local first = self:nearestLegend(function(l) return battle(l) and legends[l.next].system ~= l.system end)
    if not self:check(first ~= nil, "a trail crosses systems") or not self:jumpTo(first.system) then return end
    local entity = LegendTrail.signalOf(first.id)
    if not self:check(entity ~= nil, "%s is a signal", Legends.title(first)) then return end
    self:check(#missions(KIND) == 0, "no trail is offered before the battlefield is examined")
    self:examine(entity)
    self:check(#missions(KIND) == 1, "examining it offers to follow its trail (%d)", #missions(KIND))
    if #missions(KIND) == 0 then return end
    local onto = legends[first.next]
    self:checkArrive("offered", onto)
    self:checkClosedWay(onto)

    if not self:saveAndLoad() then return end
    legends = self:model().legends
    onto = legends[onto.id]
    self:checkArrive("after the load", onto)

    -- There, away again, and back.
    if not self:jumpTo(onto.system) then return end
    if not self:checkPlace(onto) then return end
    if not self:jumpTo(first.system) then return end
    self:waitUntil("leaving puts the arrival back", CHECK_FRAMES, function() return self:now() == "Arrive" end)
    self:checkArrive("away again", onto)

    local legs = 0
    while onto do
        if onto.system ~= self.galaxySystem and not self:jumpTo(onto.system) then return end
        local place = self:checkPlace(onto)
        if not place then return end
        if legs == 0 then
            -- Mid-survey through a save: the place is the same signal, loaded again.
            if not self:saveAndLoad() then return end
            legends = self:model().legends
            place = self:checkPlace(legends[onto.id])
            if not place then return end
        end
        legs = legs + 1
        self:examine(place)
        onto = onto.next and legends[onto.next]
        if onto and onto.system ~= self.galaxySystem then self:checkArrive("the next leg", onto) end
    end
    self:waitUntil("the trail's end ends the mission", CHECK_FRAMES, function() return not self:now() end)
    local _, _, data = self:now()
    self:check(data.status == "complete", "the trail's end completes it (%s)", data.status)
    self:check(LegendTrail.onward(legends[first.id]) == nil,
        "with every place on examined, the player is sent to none again")
    -- Counted before `checkRoom`, which opens trails of its own.
    self:check(#missions(KIND) == 1, "one mission followed the whole trail, of %d legs (%d)", legs, #missions(KIND))
    self:checkRoom()
end

return TrailMissionsTest
