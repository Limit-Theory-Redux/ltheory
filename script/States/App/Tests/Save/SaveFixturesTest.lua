-- Loads every game save kept in the repository (res/test/save/game-*.ltrsave, one per generation
-- of the save system and its schemas) through the game's own load path, and checks each still
-- loads: this game accepts it, the world comes back with the player's ship, stations and ships, and
-- it runs on for a while, its warships as strong as new ones. A save from before a game's module designs
-- were saved has the ones every game starts with, whatever the game that ran before had, and its ships their
-- default loadouts. The saves are never rewritten: a change that breaks one of them breaks the promise that
-- every earlier save loads in every later game. Logs what each load reported (migrations, skipped and gone
-- content), which is allowed; refusing or failing is not.
local Registry       = require('Core.ECS.Registry')
local SaveGame       = require('Core.Save.SaveGame')
local SpawnerSystem  = require('Modules.Spawning.Systems.SpawnerSystem')
local Constructs     = require('Modules.Constructs.Components')
local CoreComponents = require('Modules.Core.Components')
local Economy        = require('Modules.Economy.Components')
local Fitting        = require('Modules.Fitting')
local Recipes        = require('Shared.Definitions.RecipeDefs')
local ShipKinds      = require('Shared.Definitions.ShipKindDefs')
local Game           = require('States.App.LTheoryRedux')

---@class SaveFixturesTest: LimitTheoryRedux
local SaveFixturesTest = Subclass("SaveFixturesTest", Game)

local DIR = "./res/test/save/"
local FRAMES = tonumber(os.getenv('LTHEORY_SAVE_FRAMES')) or 300

local function fixtures()
    local list = {}
    for file in lfs.dir(DIR) do
        if file:match("^game%-.*%" .. SaveGame.EXTENSION .. "$") then list[#list + 1] = DIR .. file end
    end
    table.sort(list)
    return list
end

function SaveFixturesTest:check(ok, what, ...)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("SaveFixturesTest: FAILED: " .. what, ...)
    end
end

function SaveFixturesTest:next()
    self.index = (self.index or 0) + 1
    local path = self.list[self.index]
    if not path then
        Log.Info("SaveFixturesTest: %d fixtures, %d checks passed, %d failed; %d fabricators checked", #self.list,
            self.passed or 0, self.failed or 0, self.fabricators or 0)
        return self:quit((self.failed or 0) == 0 and #self.list > 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
    self.current, self.loaded, self.framesAfter = path, false, 0
    -- The game that runs until the save is in has a design of its own.
    local design = DeepClone(Fitting.FittingData.get().designs["shield-sm"])
    design.id = "test-shield"
    Fitting.ModuleDesigns.put(design)
    self.loadError = nil
    local ok, err = self:requestLoad(path)
    self:check(ok, "%s is accepted: %s", path, tostring(err))
    if not ok then return self:next() end
end

function SaveFixturesTest:restoreSave(save)
    Game.restoreSave(self, save)
    local entities = 0
    for _ in pairs(Registry.entities) do entities = entities + 1 end
    Log.Info("SaveFixturesTest: %s (made by %s, build %s): %d entities, %d ships, %d stations", self.current,
        tostring(save.info.version), tostring(save.info.build), entities, #SpawnerSystem:getAgents(),
        #SpawnerSystem:getStations())
    for _, line in ipairs(self.lastLoad:reportLines()) do Log.Info("SaveFixturesTest:   %s", line) end
    self:check(self.playerShip ~= nil, "%s has the player's ship", self.current)
    self:check(#SpawnerSystem:getStations() > 0 and #SpawnerSystem:getAgents() > 0, "%s has its stations and ships",
        self.current)
    self:checkShields()
    self:checkPlates()
    self:checkStations()
    self:checkModules(save)
    self.loaded = true
end

---Checks that no module design of the game before is left, and that a save from before module designs and
---ships' modules were saved has the starting ones, and ships with their default loadouts.
function SaveFixturesTest:checkModules(save)
    local data, starting = Fitting.FittingData.get(), Fitting.FittingData.starting()
    self:check(data.designs["test-shield"] == nil, "%s has no design of the game before it", self.current)
    if save.sections[Fitting.ModuleDesigns.SECTION] then return end
    self:check(#data.designOrder == #starting.designOrder, "%s has the starting module designs", self.current)
    local ships, changed = 0, 0
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        local slots = Registry:hasEntity(entry.entity) and entry.entity:get(Fitting.Components.Slots)
        local built = slots and slots:getBuilt()
        if built then
            ships = ships + 1
            if slots:getStats().mass ~= built.mass then changed = changed + 1 end
        end
    end
    self:check(ships > 0 and changed == 0, "%s: %d of %d ships have other modules than their loadout", self.current,
        changed, ships)
end

---Checks that every ship has its kind's hull and the armor its plates give, whole: saves from before they gave any have
---warships with more hull and no armor (combat record v5, Modules/Constructs/Save.lua; `SavedFit`).
function SaveFixturesTest:checkPlates()
    local ships, plated, odd = 0, 0, {}
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        local kind = Registry:hasEntity(ship.entity) and ShipKinds[ship.kind]
        local defense = kind and ship.entity:get(Constructs.Defense)
        local slots = kind and ship.entity:get(Fitting.Components.Slots)
        if defense and slots and slots:getBuilt() then
            local hull, armor = ship.entity:get(CoreComponents.Health):getMaxHealth(), slots:getStats().maxArmor
            ships, plated = ships + 1, plated + (armor > 0 and 1 or 0)
            if hull ~= kind.hullHealth or defense:getMaxArmor() ~= armor or defense:getArmor() ~= armor then
                odd[#odd + 1] = string.format("%s: hull %g, armor %g/%g of %g", ship.kind, hull, defense:getArmor(),
                    defense:getMaxArmor(), armor)
            end
        end
    end
    Log.Info("SaveFixturesTest:   %d of %d ships have armor", plated, ships)
    self:check(#odd == 0, "%s: %d ships have another hull or armor than a new one (%s)", self.current, #odd,
        table.concat(odd, "; "))
end

---Logs the loaded stations by kind, and checks that every station making glassiron or transparent aluminum
---(a fabricator, by its lines) runs the hub lines too, circuitry and structural alloy, which saves from
---before them gain on load (production schema v3, Modules/Economy/Save.lua).
function SaveFixturesTest:checkStations()
    local kinds, names = {}, {}
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local kind = station.kind or "?"
        if not kinds[kind] then names[#names + 1] = kind end
        kinds[kind] = (kinds[kind] or 0) + 1
        local production = Registry:hasEntity(station.entity) and station.entity:get(Economy.Production)
        local recipes = {}
        for _, line in ipairs(production and production:getLines() or {}) do recipes[line.recipe] = true end
        if recipes[Recipes.GlassironWorks] or recipes[Recipes.TransparentAluminumWorks] then
            self:check(recipes[Recipes.CircuitryWorks] and recipes[Recipes.AlloyFoundry], "%s: %s runs the hub lines",
                self.current, station.name)
            self.fabricators = (self.fabricators or 0) + 1
        end
    end
    table.sort(names)
    local parts = {}
    for i, kind in ipairs(names) do parts[i] = string.format("%s %d", kind, kinds[kind]) end
    Log.Info("SaveFixturesTest:   stations: %s", table.concat(parts, ", "))
end

---Checks that every working ship has a shield, full: saves from before they had one gain it on load, from
---the module their hull is built with (combat record v3, Modules/Constructs/Save.lua).
function SaveFixturesTest:checkShields()
    local ships, without = 0, {}
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        local kind = Registry:hasEntity(ship.entity) and ShipKinds[ship.kind]
        if kind and not kind.armed then
            local defense = ship.entity:get(Constructs.Defense)
            ships = ships + 1
            if defense:getMaxShield() <= 0 or defense:getCurrentShield() < defense:getMaxShield() then
                without[#without + 1] = ship.name
            end
        end
    end
    self:check(#without == 0, "%s: %d of %d working ships lack a full shield: %s", self.current, #without, ships,
        table.concat(without, ", "))
    Log.Info("SaveFixturesTest:   %d working ships, %d with a full shield", ships, ships - #without)
end

function SaveFixturesTest:onInput(data)
    if not self.list then
        self.list = fixtures()
        self:next()
    end
    Game.onInput(self, data)
    -- A load that ended without its world (refused, failed): reported, and on to the next.
    if self.current and not self.loaded and not self.loadJob and self.framesAfter == 0 then
        self:check(false, "%s loads: %s", self.current, tostring(self.loadError))
        self.current = nil
        self:next()
    end
end

function SaveFixturesTest:onPostSim(data)
    Game.onPostSim(self, data)
    if not self.loaded then return end
    self.framesAfter = self.framesAfter + 1
    if self.framesAfter >= FRAMES then
        self.loaded = false
        self:next()
    end
end

return SaveFixturesTest
