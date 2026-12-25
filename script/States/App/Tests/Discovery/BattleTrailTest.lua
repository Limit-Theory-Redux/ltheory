-- The trail from a remembered battle to what its war left (doc/script/discovery.md, Battle sites of the
-- past), in a Galaxy new game:
-- - an examined battlefield whose trail goes on in another system leaves a lead there and teaches where that
--   system lies; the map's History mode shows what the past left there, and what else it left only where the
--   player knows;
-- - the lead comes through a save and a load;
-- - in the system it leads to, the place is a signal the player was told of, and a mission is to find it;
-- - a place in the same system is told at once;
-- - the trail ends at an old capital, a lost fleet or a cache, told in the losers' voice, with a site;
-- - its signals come after the system's others, whose placement is the same without them.
--
--   LTHEORY_TRAIL_SHOTS   a folder: screenshots of the map's History mode with a lead, and of a trail's end
--
--   ./target/release/ltr Discovery/BattleTrailTest
local Registry       = require('Core.ECS.Registry')
local History        = require('Shared.History')
local Level          = require('Shared.Definitions.DiscoveryDefs').Level
local Discovery      = require('Modules.Discovery')
local LegendTrail    = require('Modules.Discovery.Managers.LegendTrail')
local Sites          = require('Modules.Sites')
local MapData        = require('Modules.Map.MapData')
local MapLeads       = require('Modules.Map.MapLeads')
local MissionManager = require('Modules.Missions.Managers.MissionManager')
local LegendGame     = require('States.App.Tests.Support.LegendGame')

local Knowledge, Atlas = Discovery.Knowledge, Discovery.Atlas
local Legends, Narrator = History.Legends, History.Narrator

---@class BattleTrailTest: LegendGame
local BattleTrailTest = LegendGame.define("BattleTrailTest", { shots = 'LTHEORY_TRAIL_SHOTS' })

local MAKE_FRAMES = 60 * 30
local HISTORY_MODE = "History"

local function battle(legend) return legend.kind == Legends.Kind.Battle and legend.notable end

---Whether a mission of `kind` came from `entity`.
local function offered(kind, entity)
    for _, mission in ipairs(MissionManager:all()) do
        local data = MissionManager:dataOf(mission)
        if data.kind == kind and data.keyId == entity.id then return true end
    end
    return false
end

---Whether a mission follows the trail to `legend`.
local function followed(legend)
    return require('Modules.Missions').Trails.leadsTo(legend.id)
end

---Ends the missions under way: at most a few run at once, and a place told of is to be offered.
local function endMissions()
    for _, mission in ipairs(MissionManager:all(true)) do MissionManager:finish(mission, "closed") end
end

---The signals the system has without its history's trails, by their place, and then the trails' ends.
function BattleTrailTest:checkPlacement()
    local others, ends = 0, nil
    for _, signal in Registry:view(Discovery.Components.Signal) do
        if signal.place then
            local legend = signal.legend and self:model().legends[signal.legend]
            if legend and legend.kind ~= Legends.Kind.Battle then
                ends = math.min(ends or math.huge, signal.place)
            else
                others = math.max(others, signal.place)
            end
        end
    end
    self:check(not ends or ends > others, "a trail's end is placed after the system's other signals (%s, %d)",
        tostring(ends), others)
end

---What the map's History mode knows of a system.
function BattleTrailTest:mapOf()
    return MapData(self.galaxy, self:model(), self.galaxySystem)
end

function BattleTrailTest:checkLead(when, from, onto)
    local leads = Atlas:leadsOf(onto.system)
    self:check(leads and leads[onto.id] == from.system, "%s: a lead to %s is noted", when, Legends.title(onto))
    self:check(Knowledge:levelOf("system", onto.system) >= Level.Located, "%s: the player knows where its system lies",
        when)
    local data = self:mapOf()
    self:check(data:pastKnown(onto.system), "%s: the map shows what the past left there", when)
    local titles = table.concat(MapLeads.titles(data, onto.system), "; ")
    self:check(titles:find(Legends.title(onto), 1, true) ~= nil, "%s: and names it (%s)", when, titles)
    local hidden = 0
    for id in ipairs(self.galaxy.systems) do
        if id ~= self.galaxySystem and not Atlas:leadsOf(id) and Knowledge:levelOf("system", id) < Level.Surveyed
            and data:remnantsOf(id) then
            hidden = hidden + 1
        end
    end
    self:check(hidden == 0, "%s: nothing is shown of systems the player knows nothing of (%d)", when, hidden)
end

---The signal of a legend the player was told of, in the live system.
---@return Entity|nil
function BattleTrailTest:checkTold(when, legend)
    local entity, signal = LegendTrail.signalOf(legend.id)
    if not self:check(entity ~= nil, "%s: %s is a signal", when, Legends.title(legend)) then return nil end
    self:waitUntil("the place told of is marked", 300, function()
        return Knowledge:entityLevel(entity) >= Level.Detected
    end)
    self:check(signal.kind == legend.kind or signal.kind == "battlefield", "%s: of its kind (%s)", when, signal.kind)
    self:check(offered("FindTold", entity) or offered("InvestigateSignal", entity) or followed(legend),
        "%s: a mission offers to find it", when)
    return entity
end

---A trail's end: what it tells, and what is there.
function BattleTrailTest:checkEnd(legend, entity)
    local signal = entity:get(Discovery.Components.Signal)
    local log, model = signal.holds.log, self:model()
    Log.Info("BattleTrailTest: %s\n%s", Legends.title(legend), log)
    self:check(legend.next == nil, "the trail ends there")
    self:check(log:find(Narrator.factionName(model, legend.sides[1]), 1, true) ~= nil
        or log:lower():find("our ", 1, true) ~= nil, "it tells whose it was")
    self:check((signal.holds.credits or 0) > 0, "it holds credits (%s)", tostring(signal.holds.credits))
    self:putShip(signal.x, signal.y, signal.z, 3000)
    self:waitUntil("its site is made", MAKE_FRAMES, function() return Sites.System:isMade(entity) end)
    local pieces = 0
    for _ in pairs(Sites.System:piecesOf(entity) or {}) do pieces = pieces + 1 end
    self:check(pieces > 0, "its site has pieces (%d)", pieces)
    self:shoot("trail-" .. legend.kind)
    self:examine(entity)
    self:check(signal.examined, "it is examined")
    self:check(not (Atlas:leadsOf(legend.system) or {})[legend.id], "its lead is followed")
end

---Opens the map's History mode over the systems round the lead, for a screenshot.
function BattleTrailTest:shootMap(onto)
    if not self.shots then return end
    self:setMapMode(2)
    local map = self:map()
    for i, mode in ipairs(map.modes) do
        if mode.name == HISTORY_MODE then map:setMode(i) end
    end
    local d = map.data
    map.camera:set(d.px[onto.system], d.planeY or 0, d.pz[onto.system], (d.medianLink or 1) * 6)
    map.follow = nil
    self:wait(90)
    self:shoot("trail-map")
    self:setMapMode(0)
    self:wait(10)
end

function BattleTrailTest:playScript()
    self:checkPlacement()
    local legends = self:model().legends
    -- A battle whose trail goes on in another system.
    local first = self:nearestLegend(function(l) return battle(l) and legends[l.next].system ~= l.system end)
    if not self:check(first ~= nil, "a trail crosses systems") then return end
    if not self:jumpTo(first.system) then return end
    self:checkPlacement()
    local onto = legends[first.next]
    local entity = LegendTrail.signalOf(first.id)
    if not self:check(entity ~= nil, "%s is a signal", Legends.title(first)) then return end
    self:check(not Atlas:leadsOf(onto.system), "no lead before the battlefield is examined")
    self:examine(entity)
    self:checkLead("examined", first, onto)
    if not self:saveAndLoad() then return end
    legends = self:model().legends
    onto = legends[onto.id]
    self:checkLead("after the load", first, onto)
    self:shootMap(onto)
    -- On to its end, from battle to battle.
    while onto do
        endMissions()
        if onto.system ~= self.galaxySystem and not self:jumpTo(onto.system) then return end
        local place = self:checkTold("on the trail", onto)
        if not place then return end
        if onto.next then
            self:examine(place)
            self:check(not (Atlas:leadsOf(onto.system) or {})[onto.id], "a lead is gone once its place is examined")
        else
            self:checkEnd(onto, place)
        end
        onto = onto.next and legends[onto.next]
    end
    -- A trail that ends where its battle was fought.
    local near = self:nearestLegend(function(l) return battle(l) and legends[l.next].system == l.system end)
    if not near then return Log.Info("BattleTrailTest: no trail stays in one system here") end
    if not self:jumpTo(near.system) then return end
    self:checkPlacement()
    entity = LegendTrail.signalOf(near.id)
    if not self:check(entity ~= nil, "%s is a signal", Legends.title(near)) then return end
    onto = legends[near.next]
    endMissions()
    self:examine(entity)
    local place = self:checkTold("in the same system", onto)
    self:check(not Atlas:leadsOf(near.system), "a place in the same system needs no lead")
    if place and not onto.next then self:checkEnd(onto, place) end
end

return BattleTrailTest
