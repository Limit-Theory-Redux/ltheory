-- The mission to the place New Game's last screen names (doc/script/missions.md), in a Galaxy new game, for
-- ruins and for a broken pirate haven of its history:
-- - a contested system is not kept, a place is;
-- - it comes through a save and a load before it is offered;
-- - nothing is offered while the guided start leads; after it the place is, once, with the way there, and what
--   the player follows stays;
-- - the mission comes through a save and a load;
-- - in the place's system it goes on to find and survey the very signal of that remnant, and no other mission is
--   offered for it; leaving first puts the arrival back;
-- - the survey completes it; a place examined already is not offered.
--
--   LTHEORY_PLACE_KIND    "ruins" or "haven": only that place, and without the saves on its way
--   LTHEORY_PLACE_SHOTS   a folder for pictures
--
--   ./target/release/ltr Missions/NamedPlaceTest
local Registry       = require('Core.ECS.Registry')
local Discovery      = require('Modules.Discovery')
local Missions       = require('Modules.Missions')
local WorldEvents    = require('Shared.Helpers.WorldEvents')
local History        = require('Shared.History')
local Level          = require('Shared.Definitions.DiscoveryDefs').Level
local GuideMissions  = require('Modules.Missions.Sources.GuideMissions')
local FarAssets      = require('Modules.Player.Managers.FarAssets')
local SiteGenerators = require('Modules.Sites.Managers.SiteGenerators')
local LegendGame     = require('States.App.Tests.Support.LegendGame')

local MissionManager, MissionHud, NamedPlace = Missions.Manager, Missions.Hud, Missions.NamedPlace
local Remnant = require('Shared.History.CivModel').Remnant

---@class NamedPlaceTest: LegendGame
local NamedPlaceTest = LegendGame.define("NamedPlaceTest", { shots = "LTHEORY_PLACE_SHOTS" })
-- The guided start begins.
NamedPlaceTest.autostartNewGame = true

local KIND = "FindNamedPlace"
local ONLY = os.getenv('LTHEORY_PLACE_KIND')
-- The mission system checks its steps each second, and its roles every four.
local CHECK_FRAMES = 60 * 20
-- Frames for the cards to come in before a picture.
local CARD_FRAMES = 60

---The mission to a remnant, or nil, and its data.
local function missionTo(remnant)
    for _, mission in ipairs(MissionManager:all()) do
        local data = MissionManager:dataOf(mission)
        if data.kind == KIND and data.keyName == "remnant " .. remnant.id then return mission, data end
    end
    return nil, nil
end

---The kind of the step the mission to a remnant is at, nil once it is over.
local function stepOf(remnant)
    local _, data = missionTo(remnant)
    return data and data:isActive() and data:currentStep().kind or nil
end

local function signalOf(remnant)
    for entity, signal in Registry:view(Discovery.Components.Signal) do
        if signal.key == "remnant:" .. remnant.id then return entity, signal end
    end
    return nil, nil
end

---Something the player does, which the sources hear of.
local function hear() WorldEvents:report("PlayerUsed", { action = "map" }) end

---The nearest place of a kind in another system the player has an open way to.
---@return LocalPlace|nil
function NamedPlaceTest:placeOf(kind)
    local model = self:model()
    local hops, ids = History.LocalHistory.within(model, self.galaxySystem, #model.systems)
    for _, place in ipairs(History.LocalHistory.places(model, hops, ids)) do
        if place.kind == kind and place.hops > 0 and FarAssets:journeyToward(place.system) then return place end
    end
    return nil
end

function NamedPlaceTest:checkArrive(when, remnant)
    local mission = missionTo(remnant)
    self:check(stepOf(remnant) == "Arrive", "%s: the mission is to arrive (%s)", when, tostring(stepOf(remnant)))
    local line = mission and MissionHud.lineOf(mission)
    if not self:check(line ~= nil, "%s: it has its line", when) then return end
    local name = self:model().systems[remnant.system].name
    self:check(line.step:find(name, 1, true) ~= nil, "%s: its step names the system (%s)", when, tostring(line.step))
    self:check(line.title:find(History.LocalHistory.remnantName(self:model(), remnant), 1, true) ~= nil,
        "%s: its title the place (%s)", when, line.title)
end

---In the place's system: the mission finds the very place.
---@return Entity|nil
function NamedPlaceTest:checkThere(remnant)
    self:waitUntil("the mission goes on at the arrival", CHECK_FRAMES, function()
        return stepOf(remnant) == "Survey"
    end)
    local place = signalOf(remnant)
    if not self:check(place ~= nil, "the place has a signal") then return nil end
    local mission, data = missionTo(remnant)
    local role = MissionManager:viewOf(mission).ctx.roles.place
    self:check(role ~= nil and role.id == place.id, "its place is that signal")
    -- One the ship came out near is located by the way: it is only to be surveyed.
    local located = Discovery.Knowledge:entityLevel(place) >= Level.Located
    self:check(#data.steps == data.current + (located and 0 or 1), "it is to find and to survey it (%d of %d)",
        data.current, #data.steps)
    self:check(Discovery.Knowledge:entityLevel(place) >= Level.Detected, "the player is told of it")
    self:check(MissionHud.lineOf(mission).mark ~= nil, "it is marked")
    local others = 0
    for _, other in ipairs(MissionManager:all()) do
        if MissionManager:dataOf(other).keyId == place.id then others = others + 1 end
    end
    self:check(others == 0, "no other mission is offered for it (%d)", others)
    return place
end

---The whole way to a place, from the screen that names it to its survey.
---@param place LocalPlace
---@param saves boolean Whether to save and load on the way
---@return boolean
function NamedPlaceTest:follow(place, saves)
    local id = place.remnant.id
    local function remnant() return self:model().remnants[id] end
    Log.Info("NamedPlaceTest: %s", History.LocalHistory.placeText(self:model(), place))
    NamedPlace.keep(place)
    self:check(NamedPlace.kept() == id, "the place is kept")
    if saves then
        if not self:saveAndLoad() then return false end
        self:check(NamedPlace.kept() == id, "a load brings it back (%s)", tostring(NamedPlace.kept()))
        hear()
        self:check(missionTo(remnant()) == nil, "nothing is offered while the guide leads")
        self:check(GuideMissions.isLeading(), "the guide leads")
        GuideMissions.stop()
    end
    local followed = Missions.System.trackedId
    hear()
    hear()
    if not self:check(missionTo(remnant()) ~= nil, "the place is offered") then return false end
    self:check(NamedPlace.kept() == nil, "and no longer kept")
    self:check(followed == nil or Missions.System.trackedId == followed, "what the player follows stays")
    self:checkArrive("offered", remnant())
    self:shoot("place-" .. place.kind .. "-offered")
    if saves then
        if not self:saveAndLoad() then return false end
        self:checkArrive("after the load", remnant())
    end

    local home, there = self.galaxySystem, remnant().system
    if not self:jumpTo(there) or not self:checkThere(remnant()) then return false end
    if saves then
        if not self:jumpTo(home) then return false end
        self:waitUntil("leaving puts the arrival back", CHECK_FRAMES, function()
            return stepOf(remnant()) == "Arrive"
        end)
        if not self:jumpTo(there) or not self:checkThere(remnant()) then return false end
    end
    local entity, signal = signalOf(remnant())
    if SiteGenerators.has(signal.kind) then
        self:visit(entity)
    else
        -- Nothing stands at a kind of place without a site: there is none to wait for.
        self:putShip(signal.x, signal.y, signal.z, 3000)
        self:wait(CARD_FRAMES)
    end
    self:shoot("place-" .. place.kind .. "-found")
    self:examine(entity)
    self:waitUntil("the survey ends the mission", CHECK_FRAMES, function() return not stepOf(remnant()) end)
    local _, data = missionTo(remnant())
    self:check(data ~= nil and data.status == "complete", "and completes it (%s)", tostring(data and data.status))
    self:check(signal.examined == true, "the place is examined")

    -- Named again, it is nothing to find any more.
    NamedPlace.keep(place)
    hear()
    self:check(NamedPlace.kept() == nil, "a place examined already is not offered")
    return true
end

function NamedPlaceTest:playScript()
    WorldEvents.checking = true
    NamedPlace.keep({ kind = "contested", system = self.galaxySystem, hops = 0, weight = 1 })
    self:check(NamedPlace.kept() == nil, "a contested system has no place to find")
    local saves = not ONLY
    if ONLY then GuideMissions.stop() end
    for _, kind in ipairs(ONLY and { ONLY } or { Remnant.Ruins, Remnant.Haven }) do
        local place = self:placeOf(kind)
        if self:check(place ~= nil, "the history left %s in reach", kind) then
            if not self:follow(place, saves) then return end
            saves = false
        end
    end
end

return NamedPlaceTest
