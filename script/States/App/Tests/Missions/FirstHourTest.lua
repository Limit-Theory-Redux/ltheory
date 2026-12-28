--[[
FirstHourTest: checks what a new game's first hour says of the world, on a small history without a scene
(doc/script/missions.md, "The guided start"; doc/script/spawning.md, "Names").

- Names: stations and civilian ships are named in a people's tongue with their kind, each once, the same each
  time, and keep their number as first name; without a history the number is the name.
- Dockmasters: one name per station, always the same; a station says what it is short of and why, else whom it is
  at war with, else what it buys; a wait for metal is found by what an ore becomes.
- The lines read as sentences, with every name filled in.

Logs "FirstHourTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local Entity = require('Core.ECS.Entity')
local Items = require('Shared.Registries.Items')
local History = require('Shared.History')
local Galaxy = require('Shared.Galaxy')
local Rulesets = require('Config.Gen.Rulesets')
local GalaxySettings = require('Config.Gen.Rulesets.Galaxy.GalaxySettings')
local StationEconomies = require('Shared.Definitions.StationEconomyDefs')
local EconomySetup = require('Modules.Economy.Managers.EconomySetup')
local Economy = require('Modules.Economy.Components')
local NameComponent = require('Modules.Core.Components.NameComponent')
local Genesis = require('Modules.History').Genesis
local SpawnNames = require('Modules.Spawning.Managers.SpawnNames')
local Dockmasters = require('Modules.Comms.Managers.Dockmasters')
local RadioLines = require('Config.Gen.Radio.RadioLines')
local RadioVoice = require('Modules.Comms.Managers.RadioVoice')

---@class FirstHourTest: Application
local FirstHourTest = Subclass("FirstHourTest", Application)

function FirstHourTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("FirstHourTest: FAILED: " .. what, ...)
    end
end

---A stand-in for the spawner: only what `SpawnNames` reads.
local function spawner()
    return { stations = {}, sites = {}, agents = {}, factionEntryOf = function() return nil end }
end

local function station(name, kind)
    local entity = Entity.Create(name, NameComponent(name), Economy.Inventory())
    EconomySetup.equipStation(entity, StationEconomies[kind], name)
    return entity
end

function FirstHourTest:checkNames(system)
    Genesis.last = nil
    self:check(SpawnNames.station(spawner(), "Refinery 1", "Refinery") == "Refinery 1", "no history, no tongue")
    Genesis.last = { model = self.model, taken = { system = system } }
    local first, again, seen = spawner(), spawner(), {}
    for i = 1, 300 do
        local numbered = "Hauler " .. i
        local name = SpawnNames.ship(first, numbered, "Hauler")
        self:check(name:match("^Hauler %u[%a' ]+$") ~= nil and not seen[name],
            "a hauler says it is one, once: %s", name)
        self:check(name == SpawnNames.ship(again, numbered, "Hauler"), "and is called so each time: %s", name)
        seen[name] = true
    end
    local entity = Entity.Create("Station", NameComponent("Station"))
    local name = SpawnNames.station(first, "Power Plant 1", "Power Plant")
    SpawnNames.give(entity, "Power Plant 1", name)
    local cmp = entity:get(NameComponent)
    self:check(name:match("^%u[%a' ]+ Power Plant$") ~= nil and cmp:getName() == name,
        "a station has its kind: %s", name)
    self:check(cmp:getFirstName() == "Power Plant 1", "and its number as its first: %s", cmp:getFirstName())
end

function FirstHourTest:checkDockmasters()
    local refinery, foundry = station("Refinery 1", "Refinery"), station("Foundry 1", "Foundry")
    local name = Dockmasters.nameOf(refinery)
    self:check(name:match("^%u%a+ %u%a+$") ~= nil and name == Dockmasters.nameOf(refinery), "a dockmaster: %s", name)
    self:check(name ~= Dockmasters.nameOf(foundry), "each station has its own")
    self:check(Dockmasters.reason(refinery):match("^We buy .+ and .+%.$") ~= nil, "what it buys: %s",
        Dockmasters.reason(refinery))
    local iron, ore = Items.RefinedMaterials.Iron.id, Items.RawMaterials.IronOre.id
    local shortage = foundry:add(Economy.Shortage())
    shortage.watch[iron] = { usual = 1, seen = 1, at = 5, since = 5, short = true }
    self:check(Dockmasters.reason(foundry) == "We're short of Iron.", "a lack: %s", Dockmasters.reason(foundry))
    shortage.watch[iron].cause = { kind = "ship", name = "Hauler Veshka" }
    self:check(Dockmasters.reason(foundry) == "We're short of Iron: Hauler Veshka was lost on its way here.",
        "and why: %s", Dockmasters.reason(foundry))
    local made = Dockmasters.madeFrom(ore)
    self:check(made[iron] and made[Items.RefinedMaterials.Steel.id] and not made[ore]
        and not made[Items.RefinedMaterials.Silicon.id], "iron ore becomes iron and steel, no silicon")
    local Spawner = require('Modules.Spawning.Systems.SpawnerSystem')
    Spawner.stations = { { entity = refinery }, { entity = foundry } }
    local place, metal = Dockmasters.waitingFor(ore, refinery)
    self:check(place == foundry and metal == iron, "the foundry waits for iron")
    self:check(Dockmasters.waitingFor(ore, foundry) == nil, "the seller's own lack isn't named")
    Spawner.stations = {}
    return refinery
end

function FirstHourTest:checkLines(sender)
    local names = { who = "Orsa Venn", why = "We buy Iron Ore.", ore = "Iron Ore", pirate = "Fighter 3",
        attacker = "The Vel Empire", defender = "The Shodau Union", place = "Shodau Refinery", system = "Tarn" }
    for kind, line in pairs(require('Config.Gen.Radio.DockmasterLines')) do
        for i = 1, 6 do
            local text = RadioVoice.line(kind, sender, nil, RNG.Create(i), {}, names)
            self:check(RadioLines[kind] == line and not text:find("[{}]") and text:find("Orsa Venn", 1, true)
                and text:match("%.$"), "%s: %s", kind, text)
        end
    end
    names.victim = "Hauler Veshka"
    local text = RadioVoice.line("guideFight", sender, nil, RNG.Create(1), {}, names)
    self:check(text:find("It robbed Hauler Veshka.", 1, true) ~= nil, "whom the pirate robbed: %s", text)
end

function FirstHourTest:onInit()
    self.passed, self.failed = 0, 0
    local settings = DeepClone(Config.gen.galaxy)
    settings.size = "Tiny"
    local graph = Galaxy.Generator.generate(GalaxySettings.apply(Rulesets.Galaxies.StandardGalaxy, settings), 7)
    self.model = History.runOnGalaxy(graph, 7, 300, { legends = false })
    self:checkNames(self.model.systems[1])
    self:checkLines(self:checkDockmasters())
    Genesis.last = nil
    Log.Info("FirstHourTest: %d checks passed, %d failed", self.passed, self.failed)
    if self.failed > 0 then error("FirstHourTest failed") end
    self:quit(0)
end

return FirstHourTest
