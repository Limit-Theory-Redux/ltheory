-- Checks that a planned station size reaches the spawned station: a galaxy's densest system (density 0.7 or
-- more, where the default industry rules plan stations at twice their templates' size) is generated as a
-- star system, its planned economy is built into a scene (`SpawnerSystem:populate`), and every station that
-- was planned with a size has its modules, credits and stock at that size on the spawned entity, before any
-- simulation step. Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/StationSizesSceneTest
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Nav = require("Modules.Navigation")
local ConstructManager = require("Modules.Constructs.Managers.ConstructManager")
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local SpawningComponents = require("Modules.Spawning.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local UniverseManager = require("Modules.CelestialObjects.Managers.UniverseManager")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")

---@class EconomyStationSizesSceneTest: Application
local StationSizesSceneTest = Subclass("EconomyStationSizesSceneTest", Application)

local GALAXY_SEED = 1

function StationSizesSceneTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("EconomyStationSizesSceneTest: " .. what .. " failed", ...)
    end
end

---Whether a spawned station shows its template at `size`: its modules' sizes, its credits and its stock.
---@param entity Entity
---@param definition StationEconomyDefinition
---@param size integer
---@return boolean modulesOk, boolean creditsOk, boolean stockOk
local function showsSize(entity, definition, size)
    local lines = entity:get(Economy.Production):getLines()
    local modulesOk = #lines == #definition.modules
    for i, m in ipairs(definition.modules) do
        local line = lines[i]
        if not line or line.recipe ~= m.recipe or line.size ~= ProductionModules.sizeAt(m, size) then modulesOk = false end
    end
    local creditsOk = AccountManager:balanceOf(entity) == definition.credits * size
    local stockOk = true
    local inventory = entity:get(Economy.Inventory)
    for _, stack in ipairs(definition.stock) do
        if InventoryManager:count(inventory, stack.item.id) ~= stack.count * size then stockOk = false end
    end
    return modulesOk, creditsOk, stockOk
end

function StationSizesSceneTest:onInit()
    self.passed, self.failed = 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)
    self.constructs = ConstructManager(Registry, self.world)
    SpawnerSystem:attach(self.world, self.constructs, { weaponCombat = WeaponCombatSystem(self.world) })

    -- The galaxy's densest system.
    local graph = UniverseManager:createGalaxy(require("Config.Gen.Rulesets.Galaxy.StandardGalaxy"), GALAXY_SEED)
    local densest
    for _, system in ipairs(graph.systems) do
        if not densest or system.density > densest.density then densest = system end
    end
    self:check(densest and densest.density >= 0.7, "the galaxy has a system of density 0.7 or more (%s)",
        tostring(densest and densest.density))
    UniverseManager:createGalaxySystem(graph, densest.id)

    local layout
    for _, cmp in Registry:view(SpawningComponents.EconomyLayout) do layout = cmp:getLayout() break end
    self:check(layout ~= nil, "the system has a planned economy")
    local planets = {}
    for entity in Registry:view(CelestialComponents.Planet) do planets[#planets + 1] = entity end
    self:check(SpawnerSystem:populate(planets, 1), "the planned economy is built (%d planets)", #planets)

    -- The spawner builds the factions' stations in plan order; a den may follow them.
    local planned = {}
    for _, faction in ipairs(layout.factions) do
        for _, station in ipairs(faction.stations) do planned[#planned + 1] = station end
    end
    local spawned = SpawnerSystem:getStations()
    self:check(#spawned >= #planned, "every planned station is spawned (%d of %d)", #spawned, #planned)
    local sized, plain, modulesOk, creditsOk, stockOk = 0, 0, 0, 0, 0
    local kinds = {}
    for i, place in ipairs(planned) do
        local station = spawned[i]
        self:check(station and station.kind == place.kind, "station %d is the planned kind (%s, %s)", i,
            tostring(place.kind), tostring(station and station.kind))
        local size = place.size or 1
        if size > 1 then sized = sized + 1 else plain = plain + 1 end
        local m, c, s = showsSize(station.entity, StationEconomies[place.kind], size)
        if m then modulesOk = modulesOk + 1 end
        if c then creditsOk = creditsOk + 1 end
        if s then stockOk = stockOk + 1 end
        self:check(m and c and s, "station %d (%s, size %d) shows its size: modules %s, credits %s, stock %s", i,
            place.kind, size, tostring(m), tostring(c), tostring(s))
        kinds[#kinds + 1] = string.format("%s x%d", place.kind, size)
    end
    self:check(sized > 0, "the dense system has stations planned at a size above 1 (%d)", sized)
    Log.Info("EconomyStationSizesSceneTest: galaxy seed %d, system %d (density %.2f): %d stations, %d at size 2+, "
        .. "%d at 1; modules %d, credits %d, stock %d of %d at their size; %s", GALAXY_SEED, densest.id,
        densest.density, #planned, sized, plain, modulesOk, creditsOk, stockOk, #planned, table.concat(kinds, ", "))

    Log.Info("EconomyStationSizesSceneTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return StationSizesSceneTest
