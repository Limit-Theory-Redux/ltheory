-- The player's deeds as legends (doc/script/history.md, The player's deeds): in a Galaxy new game the player
-- destroys ships of a faction, and checks that:
-- - fewer than the ruleset's `playerShips` (a lower number here) make no legend, and enough of them, in one tick
--   or in several that follow each other, make one, named after the player, that tells of the chronicle's own
--   deed; more of them while the fight goes on add to it;
-- - when the system is entered again its battlefield is a signal where the fight was, by that name, after all
--   the signals that were there, which keep theirs, and the nearest ore field is named for it;
-- - all of it comes through a save and a load.
--
--   ./target/release/ltr Strategy/PlayerLegendTest
local Registry       = require('Core.ECS.Registry')
local History        = require('Shared.History')
local LiveHistory    = require('Modules.Strategy.Systems.LiveHistorySystem')
local CrewSystem     = require('Modules.People.Systems.CrewSystem')
local Health         = require('Modules.Core.Components').Health
local Spawner        = require('Modules.Spawning.Systems.SpawnerSystem')
local NamedPlaces    = require('Modules.Discovery.Managers.NamedPlaces')
local LegendLore     = require('Modules.Discovery.Managers.LegendLore')
local DiscoveryDefs  = require('Shared.Definitions.DiscoveryDefs')
local Signal         = require('Modules.Discovery.Components').Signal
local Cards          = require('Modules.UI.Systems.DiscoveryRenderSystem')
local LegendGame     = require('States.App.Tests.Support.LegendGame')

local Legends = History.Legends

---@class PlayerLegendTest: LegendGame
local PlayerLegendTest = LegendGame.define("PlayerLegendTest", { shots = "LTHEORY_DEEDS_SHOTS" })

---The player's battles the history remembers.
function PlayerLegendTest:deeds()
    local out = {}
    for _, legend in ipairs(self:model().legends) do
        if legend.who then out[#out + 1] = legend end
    end
    return out
end

---The kinds of the live system's lasting signals, by placement index; without the first find, which comes after the
---legends' and so moves on with each.
local function places()
    local out = {}
    for _, signal in Registry:view(Signal) do
        if signal.place and signal.key ~= DiscoveryDefs.FirstFind then out[signal.place] = signal.kind end
    end
    return out
end

---The player destroys `count` ships of a live faction, near its first station (one may have flown off).
---@return Position where They were
function PlayerLegendTest:destroy(entry, count)
    local p = LegendGame.bodyOf(entry.stations[1]):getPos()
    local ships = {}
    for i = 1, count do
        ships[i] = Spawner:spawnAgent({ kind = "Fighter", owner = entry.leader,
            position = Position(p.x + 30 + 4 * i, p.y + 30, p.z) })
    end
    self:wait(5)
    for _, ship in ipairs(ships) do
        CrewSystem.lastAttacker[ship.id] = self.playerShip.id
        ship:get(Health):setCurrentHealth(0)
    end
    self:waitUntil("the ships are lost", 60 * 30, function()
        for _, ship in ipairs(ships) do
            if Registry:hasEntity(ship) then return false end
        end
        return true
    end)
    return Position(p.x + 30, p.y + 30, p.z)
end

---Writes the facts so far into the history, as a tick does.
function PlayerLegendTest:tick()
    self:waitUntil("the history is at rest", 60 * 20, function() return not LiveHistory:yearUnderWay() end)
    LiveHistory:tick(0)
end

function PlayerLegendTest:playScript()
    local home, entry = self.galaxySystem, nil
    for _, own in ipairs(Spawner.factions) do
        if not entry and own.history and #own.stations > 0 then entry = own end
    end
    if not self:check(entry ~= nil, "a faction of the history has a station here") then return end
    -- Its own ticks only: what falls in one is the test's to say.
    local cfg = {}
    for k, v in pairs(LiveHistory.config) do cfg[k] = v end
    cfg.tickS, cfg.urgentTickS = math.huge, math.huge
    LiveHistory.config = cfg
    -- As many ships as this plays out in a short time; the history's own legends are made by now.
    local least, before = 12, places()
    Legends.rules().playerShips = { type = Enums.Gen.Rule.Fixed, value = least }
    self:tick()

    self:destroy(entry, 2)
    self:tick()
    self:check(#self:deeds() == 0, "a skirmish makes no legend (%d)", #self:deeds())
    -- The rest in two ticks: with the skirmish, enough.
    self:destroy(entry, 4)
    self:tick()
    self:check(#self:deeds() == 0, "six in two ticks make none either (%d)", #self:deeds())
    local where = self:destroy(entry, least - 6)
    self:tick()
    local deed = self:deeds()[1]
    if not self:check(deed ~= nil, "%d ships in a fight of three ticks make one", least) then return end
    local model = self:model()
    local story = LegendLore.story(deed.id)
    self:check(story:find(string.format("destroys %d ships", least), 1, true) ~= nil,
        "its story counts the ships of the whole fight (%s)", story)
    self:check(deed.name:find("Lone Captain", 1, true) ~= nil, "it is named after the player (%s)", deed.name)
    self:check(deed.system == home and deed.sides[1] == entry.history, "in this system, over that faction")
    local event = model.events[deed.event]
    self:check(event.kind == "deed" and event.place == home and event.magnitude >= least - 6,
        "of the chronicle's deed (%s)", event.kind)
    self:destroy(entry, 2)
    self:tick()
    self:check(#self:deeds() == 1 and deed.lost[1] >= least + 2, "more of them add to it (%d, %d lost)",
        #self:deeds(), deed.lost[1])

    if not self:jumpTo(model.systems[home].links[1]) or not self:jumpTo(home) then return end
    self:checkSite(deed.id, where, before)
    if not self:saveAndLoad() then return end
    local loaded = self:deeds()
    self:check(#loaded == 1 and loaded[1].name == deed.name and loaded[1].lost[1] == deed.lost[1],
        "the legend comes through a save (%d)", #loaded)
    self:checkSite(deed.id, where, before)
end

---Its battlefield is a signal where the fight was, after the others, and an ore field has its name.
function PlayerLegendTest:checkSite(id, where, before)
    local legend = self:model().legends[id]
    local found = self:legendSignals()[id]
    if not self:check(found ~= nil, "its battlefield is a signal") then return end
    local signal = found.signal
    local told = signal.holds.log:lower():find("the lone captain destroys", 1, true) ~= nil
    self:check(signal.kind == "battlefield" and told,
        "that tells of it (%s)", signal.holds.log)
    local d = math.sqrt((signal.x - where.x) ^ 2 + (signal.y - where.y) ^ 2 + (signal.z - where.z) ^ 2)
    self:check(d < 200, "where the fight was (%.1f from it)", d)
    local moved, now = 0, places()
    for place, what in pairs(before) do
        if now[place] ~= what then moved = moved + 1 end
    end
    self:check(moved == 0 and signal.place > #before,
        "after the signals that were there, which keep their places (%d moved)", moved)
    local fields, named = #(Spawner.fields or {}), 0
    for index = 1, fields do
        if NamedPlaces.legendOf(nil, index) == id then
            named = named + 1
            self:check(NamedPlaces.fieldName(index) == Legends.fieldName(self:model(), legend),
                "a field has its name (%s)", NamedPlaces.fieldName(index))
        end
    end
    -- The system's older battles name theirs first.
    local battles = 0
    for _, other in pairs(self:legendSignals()) do
        if self:model().legends[other.signal.legend].kind == Legends.Kind.Battle then battles = battles + 1 end
    end
    self:check(named == 1 or fields < battles, "one ore field here is named for it (%d of %d)", named, fields)
    if not self.shots or signal.examined then return end
    self:visit(found.entity)
    self:shoot("deed-site")
    Cards.cards, Cards.card = {}, nil
    self:examine(found.entity)
    self:waitUntil("its log's card", 600, function()
        return Cards.card and Cards.card.eyebrow == "SIGNAL EXAMINED"
    end)
    self:wait(40)
    self:shoot("deed-log")
end

return PlayerLegendTest
