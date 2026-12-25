-- Famous ships (doc/script/history.md, Famous ships): the flagships a history remembers and the names they
-- hand on, then a Galaxy new game's lead warships:
-- - a flagship's numeral counts its faction's ships of the name ("X IV" follows three earlier X), and its deed
--   is a real event its admiral took part in;
-- - a faction has at most one lead warship in the live system, with the next numeral of one of its names; its
--   other warships bear their kind's name;
-- - when it is lost, the next warship takes its place and another numeral;
-- - the name, what it is named for and the count come through a save and a load, and a visit elsewhere.
--
--   ./target/release/ltr History/ShipLegendsTest
local Registry       = require('Core.ECS.Registry')
local History        = require('Shared.History')
local HistoryModule  = require('Modules.History')
local Spawner        = require('Modules.Spawning.Systems.SpawnerSystem')
local ShipKinds      = require('Shared.Definitions.ShipKindDefs')
local Economy        = require('Modules.Economy.Components')
local NameComponent  = require('Modules.Core.Components.NameComponent')
local Health         = require('Modules.Core.Components').Health
local LegendLore     = require('Modules.Discovery.Managers.LegendLore')
local LegendGame     = require('States.App.Tests.Support.LegendGame')

local Legends, ShipLegends = History.Legends, History.ShipLegends
local NamedFor = HistoryModule.Components.NamedFor

---@class ShipLegendsTest: LegendGame
local ShipLegendsTest = LegendGame.define("ShipLegendsTest")

function ShipLegendsTest:checkHistory()
    local model = self:model()
    local count, numbered, wrong, unreal = 0, 0, 0, 0
    for _, faction in ipairs(model.factions) do
        local seen = {}
        for _, ship in ipairs(ShipLegends.of(model, faction.id)) do
            count = count + 1
            seen[ship.ship] = (seen[ship.ship] or 0) + 1
            if ship.numeral ~= seen[ship.ship] then wrong = wrong + 1 end
            local name = ship.numeral > 1 and ship.ship .. " " .. ShipLegends.roman(ship.numeral) or ship.ship
            if ship.name ~= name then wrong = wrong + 1 end
            if ship.numeral > 1 then numbered = numbered + 1 end
            local took = false
            for _, id in ipairs(model.events[ship.event].figures) do took = took or id == ship.figures[1] end
            if not took then unreal = unreal + 1 end
        end
    end
    Log.Info("ShipLegendsTest: %d flagships, %d with a numeral", count, numbered)
    self:check(count > 0 and numbered > 0, "the history's admirals had flagships, some of a famous name (%d, %d)",
        count, numbered)
    self:check(wrong == 0, "each numeral counts its faction's ships of the name (%d not)", wrong)
    self:check(unreal == 0, "each deed is its admiral's (%d not)", unreal)
    for n, roman in pairs({ [2] = "II", [4] = "IV", [9] = "IX", [14] = "XIV", [49] = "XLIX" }) do
        self:check(ShipLegends.roman(n) == roman, "%d is %s (%s)", n, roman, ShipLegends.roman(n))
    end
end

---A model of nothing but three flagships of one name: a fourth is "X IV".
function ShipLegendsTest:checkFourth()
    local model = { year = 200, streamSeed = 5, legends = {}, events = {}, figures = {}, factions = { { id = 1 } } }
    for i = 1, 3 do
        model.figures[i] = { id = i, given = "A", family = "B", faction = 1, role = "admiral", fame = 5, deeds = { i } }
        model.legends[i] = { id = i, kind = Legends.Kind.Flagship, ship = "Vigilant", numeral = i, sides = { 1 },
            figures = { i }, year = 100 + i, event = i, name = "Vigilant", notable = true }
    end
    local fourth = ShipLegends.lead(model, 1, 7)
    self:check(fourth ~= nil and fourth.name == "Vigilant IV", "a fourth of a name is the IV (%s)",
        tostring(fourth and fourth.name))
    self:check(fourth.event == 3 and fourth.figures[1] == 3, "it is named for the last who flew one")
    self:check(ShipLegends.lead(model, 1, 7) == fourth, "a system has one of a faction's")
    local fifth = ShipLegends.lead(model, 1, 8)
    self:check(fifth.name == "Vigilant V", "another system's is the next (%s)", fifth.name)
    ShipLegends.lose(fourth)
    local sixth = ShipLegends.lead(model, 1, 7)
    self:check(sixth.name == "Vigilant VI", "a lost one's place goes to the next (%s)", sixth.name)
    self:check(ShipLegends.lead(model, 2, 7) == nil, "a faction no flagship is told of names none")
end

---The live lead warships, by the history's faction: { ship, legend }.
function ShipLegendsTest:leads()
    local model, out, twice = self:model(), {}, 0
    for entity, named in Registry:view(NamedFor) do
        local legend = model.legends[named.legend]
        if legend.kind == Legends.Kind.Flagship then
            if out[legend.sides[1]] then twice = twice + 1 end
            out[legend.sides[1]] = { ship = entity, legend = legend }
        end
    end
    self:check(twice == 0, "a faction has one lead warship here (%d more)", twice)
    return out
end

---How many warships of an owner are here.
function ShipLegendsTest:warshipsOf(owner)
    local count = 0
    for _, ship in ipairs(Spawner:getAgents()) do
        local own = Registry:hasEntity(ship.entity) and ship.entity:get(Economy.Ownership)
        if own and own:getOwner() == owner.id and ShipKinds[ship.kind] and ShipKinds[ship.kind].armed then
            count = count + 1
        end
    end
    return count
end

---The live faction that has a lead warship, the first of the spawner's.
function ShipLegendsTest:ledFaction()
    local leads = self:leads()
    for _, entry in ipairs(Spawner.factions) do
        local lead = entry.history and leads[entry.history]
        if lead then return entry, lead end
    end
    return nil, nil
end

local function nameOf(ship) return ship:get(NameComponent):getOwnName() end

function ShipLegendsTest:playScript()
    self:checkFourth()
    self:checkHistory()
    -- A system where a faction with famous ships has its stations.
    local model = self:model()
    local function hasLead(legend)
        if legend.kind ~= Legends.Kind.Cradle or #ShipLegends.of(model, legend.sides[1]) == 0 then return false end
        for _, h in ipairs(model.systems[legend.system].holdings) do
            if h.faction == legend.sides[1] and h.stations >= 2 and h.fleet > 0 then return true end
        end
        return false
    end
    local entry, lead = self:ledFaction()
    if not entry then
        local place = self:nearestLegend(hasLead)
        if not self:check(place ~= nil, "a faction with famous ships has a home") then return end
        if not self:jumpTo(place.system) then return end
        entry, lead = self:ledFaction()
    end
    if not self:check(entry ~= nil, "a faction has a lead warship") then return end
    local home, history = self.galaxySystem, entry.history
    local first = lead.legend
    Log.Info("ShipLegendsTest: %s leads for %s", first.name, model.factions[history].name)
    self:check(nameOf(lead.ship) == first.name, "it bears its name (%s)", tostring(nameOf(lead.ship)))
    local story = LegendLore.story(first.id)
    self:check(story ~= nil and story:find(first.name, 1, true) == 1, "its story is told by it (%s)", tostring(story))

    -- Another warship is one of many; after a loss the next takes the lead.
    local at = LegendGame.bodyOf(lead.ship):getPos()
    local other = Spawner:spawnAgent({ kind = "Fighter", owner = entry.leader,
        position = Position(at.x + 20, at.y + 20, at.z) })
    self:check(not other:get(NamedFor) and nameOf(other):find("^Fighter") ~= nil, "the rest bear their kind's (%s)",
        tostring(nameOf(other)))
    local beside = Position(at.x + 20, at.y - 20, at.z)
    lead.ship:get(Health):setCurrentHealth(0)
    self:waitUntil("its loss is known to the history", 60 * 20, function() return first.gone == true end)
    local heir = Spawner:spawnAgent({ kind = "Fighter", owner = entry.leader, position = beside })
    local second = heir:get(NamedFor) and model.legends[heir:get(NamedFor).legend]
    if not self:check(second ~= nil, "the next warship takes the lead (%s)", tostring(nameOf(heir))) then return end
    local before = 0
    for _, ship in ipairs(ShipLegends.of(model, history)) do
        if ship.ship == second.ship and ship.id < second.id then before = before + 1 end
    end
    self:check(second.numeral == before + 1 and nameOf(heir) == second.name, "with the next numeral of its name (%s)",
        second.name)
    self:leads()

    if not self:saveAndLoad() then return end
    model = self:model()
    entry, lead = self:ledFaction()
    self:check(lead ~= nil and lead.legend.id == second.id and nameOf(lead.ship) == second.name,
        "it keeps its name through a save (%s)", tostring(lead and nameOf(lead.ship)))
    local told = #ShipLegends.of(model, history)
    -- Away and back: the system's lead is the same one.
    if not self:jumpTo(model.systems[home].links[1]) or not self:jumpTo(home) then return end
    lead = self:leads()[history]
    if not lead then
        -- The history may have sent its warships elsewhere: the next to come is the lead again.
        local back
        for _, own in ipairs(Spawner.factions) do
            if own.history == history then back = own end
        end
        if not self:check(back ~= nil and #back.stations > 0, "the faction is still there") then return end
        self:check(self:warshipsOf(back.leader) == 0, "it has no warship here without one leading")
        local p = LegendGame.bodyOf(back.stations[1]):getPos()
        Spawner:spawnAgent({ kind = "Fighter", owner = back.leader, position = Position(p.x + 40, p.y + 40, p.z) })
        lead = self:leads()[history]
    end
    self:check(lead ~= nil and lead.legend.id == second.id, "and is there again on another visit (%s)",
        tostring(lead and lead.legend.name))
    local here = 0
    for _, ship in ipairs(ShipLegends.of(model, history)) do
        if ship.live and ship.system == home then here = here + 1 end
    end
    self:check(here == 2, "which names no more ships there (%d, %d told of before)", here, told)
end

return ShipLegendsTest
