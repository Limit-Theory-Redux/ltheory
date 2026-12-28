--[=[
FittingSaveTest: checks that ships keep their fitted modules through a save, on real hulls, without drawing.

- A changed fit comes back: a module of a design the game added, a damaged one, one with numbers of its
  own, an emptied slot, one more cargo pod. So does what the modules give (the shield and its charge, the
  hold, the drone bay, the mining lasers, how the ship flies), and the loaded game saves the same bytes.
- A worn plate and the armor left on it stay as they were, and a ship without its plate has none. A ship saved before
  plates gave armor has what its kind's now give, whole, by the health of its plate.
- A second shield or plate in a free slot, from before it left them to the ship's own slots, stays until it is
  taken out.
- A damaged mining laser stays damaged, one of another model stays that model, and a ship whose lasers were
  taken out has none.
- A module that was switched off is off, and gives nothing, until it is switched on.
- A module whose design is gone, or that its slot no longer takes, falls back to what the ship's loadout puts
  there; one whose slot is gone is left out. Each is reported, and the ship's shield, hold and lasers follow.
- A battleship whose hull has an engine more or less than the one it was saved with flies like a new one.
- An old mining laser the player found stays that one, also broken, or from an older save.
- A hauler saved before haulers had a shield gets one, full; one that lost its shield doesn't get it back.
- A save from before ships' modules were saved has them with their default loadouts, and the mining laser
  they had.
- A module costs what it did, also when its design has another price now. In a save from before designs had price
  factors, the game's own have those of the starting ones, and a new one costs what its type and size do.
- A save from before a loadout got other designs: its ships keep the modules and the hold they had, and the
  next ones are built with the new designs.
- A later build with other numbers in a starting design: the ships of an older save have them too, and fly like
  the next one built. One whose plates hold more has the share of its armor that was left.
- Two games one after the other: the second one's ships have none of the first one's designs or modules.

Launch: ltr Save/FittingSaveTest
Logs "FittingSaveTest: N checks passed, M failed"; exits with a failure when any failed.
]=]

local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local SaveFile = require("SaveFile")
local SaveGame = require("Core.Save.SaveGame")
local SaveArchetypes = require("Core.Save.SaveArchetypes")
local Constructs = require("Modules.Constructs.Components")
local Drones = require("Modules.Drones.Components")
local Economy = require("Modules.Economy.Components")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")
local Fitting = require("Modules.Fitting")
local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local ShipPrices = require("Modules.Spawning.Managers.ShipPrices")
local HullClasses = require("Shared.Economy.HullClasses")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")

---@class FittingSaveTest: Application
local FittingSaveTest = Subclass("FittingSaveTest", Application)

local ShipFit, ShipModule = Fitting.ShipFit, Fitting.ShipModule
local SEED = 5791
local HOLD = 100
local SLOTS_SECTION = "ecs.c.SlotsComponent"
local DESIGNS_SECTION = Fitting.ModuleDesigns.SECTION
local DEFENSE_SECTION = "ecs.c.DefenseComponent"

-- The running game's test ships, by kind.
local ships = {}

local function slotsOf(ship) return ship:get(Fitting.Components.Slots) end

local function build(kindName)
    local kind, hull = ShipKinds[kindName], HullClasses:sizeOf(kindName)
    local ship = ShipGenerator:create(SEED, Enums.ShipType.Fighter, {
        generation = HullStyles.generationOf(HullStyles.forFactionType(nil), kind.style or kindName), hull = hull,
        scale = Config.game.shipHulls.scale[hull], position = Position(0, 0, 0), loadout = kindName,
        flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"],
    })
    ship:get(Economy.Inventory):setCapacity(HOLD)
    ships[kindName] = ship
    return ship
end

SaveArchetypes.define("saveTestFitted", {
    version = 1,
    save = function(entity)
        for kindName, ship in pairs(ships) do
            if ship.id == entity.id then return { kind = kindName } end
        end
    end,
    build = function(recipe) return build(recipe.kind) end,
})

---A new ship of the kind, as a game's spawner makes one.
local function make(kindName)
    local ship = build(kindName)
    SaveArchetypes.mark(ship, "saveTestFitted")
    return ship
end

local function begin()
    Registry:clear()
    ships = {}
    SaveGame.begin()
end

---The slot of that type, the `n`th.
local function slotOf(ship, slotType, n)
    for _, slot in ipairs(slotsOf(ship):getSlots()) do
        if slot.type == slotType then
            n = (n or 1) - 1
            if n == 0 then return slot.id end
        end
    end
    error("no " .. slotType .. " slot")
end

local function moduleIn(ship, slotType, n) return slotsOf(ship):getModule(slotOf(ship, slotType, n)) end

local function designOf(id) return Fitting.FittingData.get().designs[id] end

---A design the running game adds: a copy of `from` under an id of its own, with some stats changed.
local function addDesign(from, id, stats)
    local design = DeepClone(designOf(from))
    design.id = id
    for stat, value in pairs(stats) do design.stats[stat] = value end
    assert(Fitting.ModuleDesigns.put(design) == nil)
    return design
end

---What a ship is and has through its modules, as text to compare.
local function stateOf(ship)
    local defense, inventory = ship:get(Constructs.Defense), ship:get(Economy.Inventory)
    local laser, bay = ship:get(Economy.MiningLaser), ship:get(Drones.DroneBay)
    local flight = Constructs.FlightProfile.ProfileOf(ship)
    return string.format(
        "shield %.17g/%.17g +%.17g, armor %.17g/%.17g, hold %.17g, lasers %s, drones %s, speed %.17g, turn %.17g, "
        .. "%.17g kg",
        defense:getCurrentShield(), defense:getMaxShield(), defense:getShieldRegen(), defense:getArmor(),
        defense:getMaxArmor(), inventory:getCapacity(),
        laser and laser:getCount() .. " " .. laser:getModel() or "none", bay and bay.capacity or "none",
        flight.maxSpeed, flight.pilotTurnRate, flight.mass)
end

local function bytesOf(id)
    for _, section in ipairs((SaveGame.collect())) do
        if section.id == id then return SaveFile.encode(section.data) end
    end
    return nil
end

function FittingSaveTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("FittingSaveTest: FAILED: " .. what, ...)
    end
end

function FittingSaveTest:save(name)
    SaveGame.save(self.dir .. name .. SaveGame.EXTENSION, {})
end

---Loads a save as the next game; `edit` changes what was read first.
---@return SaveContext
function FittingSaveTest:load(name, edit)
    begin()
    local save = assert(SaveGame.read(self.dir .. name .. SaveGame.EXTENSION))
    if edit then edit(save.sections) end
    return SaveGame.restore(save)
end

function FittingSaveTest:keepsAChangedFit()
    begin()
    local frigate, hauler = make("Frigate"), make("Hauler")
    addDesign("shield-m", "test-shield", { maxShield = 4321 })
    self:check(ShipFit.fit(frigate, slotOf(frigate, "shield"), ShipModule.create(designOf("test-shield"))),
        "a design of the game's own is fitted")
    local engine = moduleIn(frigate, "engine")
    ShipFit.setHealth(frigate, slotOf(frigate, "engine"), engine.health.max / 3)
    ShipFit.unfit(frigate, slotOf(frigate, "dronebay"))
    local capacitor = moduleIn(frigate, "capacitor")
    capacitor.stats.capacity, capacitor.year, capacitor.traits = 777, 150, { "worn" }
    ShipFit.refresh(frigate)
    frigate:get(Constructs.Defense):setCurrentShield(12)
    self:check(ShipFit.fit(hauler, slotOf(hauler, "free"), ShipModule.create(designOf("cargo-sm")))
        and hauler:get(Economy.Inventory):getCapacity() > HOLD, "one more cargo pod holds more")

    local before = { stateOf(frigate), stateOf(hauler), bytesOf(SLOTS_SECTION), bytesOf(DESIGNS_SECTION) }
    self:save("fit")
    local ctx = self:load("fit")
    self:check(#ctx:reportLines() == 0, "nothing to report (%s)", table.concat(ctx:reportLines(), "; "))
    frigate, hauler = ships.Frigate, ships.Hauler
    self:check(stateOf(frigate) == before[1], "the frigate is as it was: %s, not %s", stateOf(frigate), before[1])
    self:check(stateOf(hauler) == before[2], "the hauler is as it was: %s, not %s", stateOf(hauler), before[2])
    self:check(bytesOf(SLOTS_SECTION) == before[3], "the fits save the same bytes")
    self:check(bytesOf(DESIGNS_SECTION) == before[4], "the designs save the same bytes")
    self:check(moduleIn(frigate, "shield").blueprint == "test-shield", "the shield is the game's own")
    self:check(moduleIn(frigate, "engine").health.current == engine.health.max / 3, "the engine is as damaged")
    self:check(moduleIn(frigate, "dronebay") == nil, "the drone bay is still out")
    capacitor = moduleIn(frigate, "capacitor")
    self:check(capacitor.stats.capacity == 777 and capacitor.year == 150 and capacitor.traits[1] == "worn"
        and capacitor.stats.recharge == designOf("capacitor-m").stats.recharge,
        "the capacitor has its own numbers, and its design's for the rest")
    self:check(moduleIn(hauler, "free").type == "cargo-pod", "the free slot has the pod")
end

function FittingSaveTest:keepsLasers()
    begin()
    local miner, barge, industry = make("Miner"), make("MiningBarge"), make("IndustryShip")
    ShipFit.swapLasers(miner, "MkII")
    ShipFit.setHealth(miner, slotOf(miner, "mining"), 1)
    ShipFit.unfit(barge, slotOf(barge, "mining"))
    ShipFit.setHealth(industry, slotOf(industry, "mining", 2), 0)
    local before = { Miner = stateOf(miner), MiningBarge = stateOf(barge), IndustryShip = stateOf(industry) }
    self:check(industry:get(Economy.MiningLaser):getCount() == 3 and not barge:get(Economy.MiningLaser),
        "a broken laser and a missing one")
    self:save("lasers")
    self:load("lasers")
    for kindName, state in pairs(before) do
        self:check(stateOf(ships[kindName]) == state, "the %s is as it was: %s, not %s", kindName,
            stateOf(ships[kindName]), state)
    end
    local laser = moduleIn(ships.Miner, "mining")
    self:check(laser.stats.model == "MkII" and laser.health.current == 1, "a damaged laser is not made new")
end

function FittingSaveTest:keepsSwitches()
    begin()
    local frigate = make("Frigate")
    local shield, built = slotOf(frigate, "shield"), stateOf(frigate)
    self:check(ShipFit.switch(frigate, shield, false), "a shield generator is switched off")
    local off = stateOf(frigate)
    self:save("switches")
    self:load("switches")
    frigate = ships.Frigate
    local power = slotsOf(frigate):getPower()
    self:check(power:isOff(shield) and power:stateOf(slotOf(frigate, "engine")) == "idle",
        "it is off still, and the engines on")
    self:check(off ~= built and stateOf(frigate) == off, "so the frigate has no shield: %s, not %s", stateOf(frigate),
        off)
    ShipFit.switch(frigate, shield, true)
    local defense = frigate:get(Constructs.Defense)
    defense:setCurrentShield(defense:getMaxShield())
    self:check(stateOf(frigate) == built, "switched on, it is as built: %s, not %s", stateOf(frigate), built)
end

---Plates worn, shot up and taken out, through a save.
function FittingSaveTest:keepsPlates()
    begin()
    local frigate, corvette = make("Frigate"), make("Corvette")
    ShipFit.setHealth(frigate, slotOf(frigate, "armor"), moduleIn(frigate, "armor").health.max / 2)
    frigate:get(Constructs.Defense):setCurrentArmor(300)
    ShipFit.unfit(corvette, slotOf(corvette, "armor"))
    local before = { Frigate = stateOf(frigate), Corvette = stateOf(corvette) }
    self:save("plates")
    self:load("plates")
    for kindName, state in pairs(before) do
        self:check(stateOf(ships[kindName]) == state, "the %s's armor is as it was: %s, not %s", kindName,
            stateOf(ships[kindName]), state)
    end
    self:check(ships.Frigate:get(Constructs.Defense):getArmor() == 300
        and ships.Corvette:get(Constructs.Defense):getMaxArmor() == 0, "300 left of the one, none for the other")
end

---A second shield and a second plate, fitted before a free slot left them to the ship's own slots.
function FittingSaveTest:keepsDoubles()
    begin()
    local before = {}
    for kindName, designId in pairs({ Battleship = "shield-xl", Cruiser = "armor-l" }) do
        local ship = make(kindName)
        slotsOf(ship):setModule(slotOf(ship, "free"), ShipModule.create(designOf(designId)))
        ShipFit.refresh(ship)
        local defense = ship:get(Constructs.Defense)
        defense:setCurrentShield(defense:getMaxShield())
        defense:setCurrentArmor(defense:getMaxArmor())
        before[kindName] = stateOf(ship)
    end
    self:save("doubles")
    local ctx = self:load("doubles")
    self:check(#ctx:reportLines() == 0, "they load without a word (%s)", table.concat(ctx:reportLines(), "; "))
    for kindName, state in pairs(before) do
        self:check(stateOf(ships[kindName]) == state, "the %s keeps both: %s, not %s", kindName,
            stateOf(ships[kindName]), state)
    end
    local cruiser = ships.Cruiser
    local free = slotOf(cruiser, "free")
    local plate = ShipFit.unfit(cruiser, free)
    self:check(plate ~= nil and plate.blueprint == "armor-l", "it can be taken out")
    self:check(plate ~= nil and not ShipFit.fit(cruiser, free, plate) and moduleIn(cruiser, "free") == nil,
        "but not put back")
end

---Turns a save into one from before plates gave armor: every hull of a size had the size's one plate then. Each is
---worn as much as the one it stands for.
---@param sections table<string, table>
local function unplate(sections)
    local defense, fits = sections[DEFENSE_SECTION], sections[SLOTS_SECTION].data.columns
    defense.version = 4
    for i in pairs(defense.data.columns._maxArmor) do
        defense.data.columns._maxArmor[i], defense.data.columns._currentArmor[i] = 0, 0
    end
    for _, gave in pairs(fits.gave) do gave.maxArmor = nil end
    for _, modules in pairs(fits.modules) do
        for _, saved in pairs(modules) do
            local size = saved and tostring(saved.design):match("^armor%-(%a+)")
            if size then
                local before = size == "xl" and "armor-l" or "armor-" .. size
                saved.health = saved.health / designOf(saved.design).health * designOf(before).health
                saved.design = before
            end
        end
    end
end

---Warships of a save from before plates gave armor.
function FittingSaveTest:platesOlderShips()
    begin()
    local built, plates = {}, {}
    for _, kindName in ipairs({ "Corvette", "Frigate", "Destroyer", "Cruiser", "Battleship", "Dreadnought",
        "Hauler" }) do
        built[kindName] = stateOf(make(kindName))
        plates[kindName] = kindName ~= "Hauler" and moduleIn(ships[kindName], "armor").blueprint or nil
    end
    self:save("unplated")
    local ctx = self:load("unplated", unplate)
    self:check(#ctx:reportLines() == 1 and ctx.report.migrated.DefenseComponent ~= nil,
        "a save from before plates gave armor loads, with its defenses migrated (%s)",
        table.concat(ctx:reportLines(), "; "))
    for kindName, state in pairs(built) do
        self:check(stateOf(ships[kindName]) == state, "its %s has its kind's armor, whole: %s, not %s", kindName,
            stateOf(ships[kindName]), state)
    end
    for kindName, plate in pairs(plates) do
        local module = moduleIn(ships[kindName], "armor")
        self:check(module.blueprint == plate, "its %s has its kind's plate (%s)", kindName, module.blueprint)
    end

    begin()
    local destroyer, cruiser = make("Destroyer"), make("Cruiser")
    ShipFit.setHealth(destroyer, slotOf(destroyer, "armor"), moduleIn(destroyer, "armor").health.max / 2)
    ShipFit.unfit(cruiser, slotOf(cruiser, "armor"))
    local worn, without = stateOf(destroyer), stateOf(cruiser)
    self:save("unplated-worn")
    self:load("unplated-worn", unplate)
    self:check(stateOf(ships.Destroyer) == worn, "one with half a plate has half its armor: %s, not %s",
        stateOf(ships.Destroyer), worn)
    self:check(stateOf(ships.Cruiser) == without, "one without its plate has none: %s, not %s",
        stateOf(ships.Cruiser), without)
end

---The saved module in a slot of the first ship that has it.
local function savedModule(sections, slotId)
    for _, modules in pairs(sections[SLOTS_SECTION].data.columns.modules) do
        if modules[slotId] then return modules[slotId], modules end
    end
    error("no saved module in " .. slotId)
end

function FittingSaveTest:fallsBack()
    begin()
    local built = { Frigate = stateOf(make("Frigate")), Hauler = stateOf(make("Hauler")) }
    begin()
    local frigate = make("Frigate")
    addDesign("shield-m", "test-shield", { maxShield = 9000 })
    local shieldSlot, armorSlot = slotOf(frigate, "shield"), slotOf(frigate, "armor")
    ShipFit.fit(frigate, shieldSlot, ShipModule.create(designOf("test-shield")))
    frigate:get(Constructs.Defense):setCurrentShield(9000)
    self:save("frigate")
    local ctx = self:load("frigate", function(sections)
        -- The design is gone, the armor is of a kind its slot doesn't take, and there is a slot too many.
        local designs = sections[DESIGNS_SECTION].data.designs
        for i = #designs, 1, -1 do
            if designs[i].id == "test-shield" then table.remove(designs, i) end
        end
        savedModule(sections, armorSlot).design = "engine-sm"
        local _, modules = savedModule(sections, shieldSlot)
        modules["internal.99"] = { design = "cargo-sm", health = 1 }
    end)
    local lines = table.concat(ctx:reportLines(), "; ")
    self:check(#ctx:reportLines() == 3 and lines:find("test-shield", 1, true) ~= nil
        and lines:find("engine-sm in armor", 1, true) ~= nil and lines:find("internal.99", 1, true) ~= nil,
        "each module that can't come back is reported (%s)", lines)
    self:check(stateOf(ships.Frigate) == built.Frigate, "the frigate has its default loadout: %s, not %s",
        stateOf(ships.Frigate), built.Frigate)
    self:check(moduleIn(ships.Frigate, "shield").blueprint == "shield-m"
        and moduleIn(ships.Frigate, "armor").blueprint == "armor-m", "its shield and armor are its loadout's")

    begin()
    local hauler = make("Hauler")
    addDesign("cargo-sm", "test-pod", { capacity = 5000 })
    ShipFit.fit(hauler, slotOf(hauler, "cargo"), ShipModule.create(designOf("test-pod")))
    self:check(hauler:get(Economy.Inventory):getCapacity() > HOLD + 1000, "a big pod")
    self:save("hauler")
    self:load("hauler", function(sections)
        for i, design in ipairs(sections[DESIGNS_SECTION].data.designs) do
            if design.id == "test-pod" then table.remove(sections[DESIGNS_SECTION].data.designs, i) break end
        end
    end)
    self:check(stateOf(ships.Hauler) == built.Hauler, "without it the hold is its size again: %s, not %s",
        stateOf(ships.Hauler), built.Hauler)
end

---A battleship saved with an engine more, or one less, than the hull its design has now.
function FittingSaveTest:fitsAnotherHull()
    begin()
    local battleship = make("Battleship")
    local built, engines = stateOf(battleship), 0
    for _, slot in ipairs(slotsOf(battleship):getSlots()) do
        if slot.type == "engine" then engines = engines + 1 end
    end
    self:save("battleship")
    for change = -1, 1, 2 do
        local ctx = self:load("battleship", function(sections)
            local engine, modules = savedModule(sections, "engine.1")
            local gone = change < 0 and "engine." .. engines or nil
            if gone then modules[gone] = nil else modules["engine." .. engines + 1] = DeepClone(engine) end
        end)
        local lines = table.concat(ctx:reportLines(), "; ")
        self:check(#ctx:reportLines() == math.max(0, change), "%d engines saved for %d: a spare one is reported (%s)",
            engines + change, engines, lines)
        self:check(stateOf(ships.Battleship) == built, "and it is as a new one: %s, not %s",
            stateOf(ships.Battleship), built)
        local last = moduleIn(ships.Battleship, "engine", engines)
        self:check(last ~= nil and last.blueprint == moduleIn(ships.Battleship, "engine").blueprint,
            "with an engine in every slot")
    end
end

---An old laser the player found: a module of the catalogue's first laser with a name, a year and a model of its own.
function FittingSaveTest:keepsAFoundLaser()
    begin()
    local model = "found:test"
    LaserDesigns.clear()
    LaserDesigns.add({ model = model, name = "Orrin Dynamics Rockbiter", maker = "Orrin Dynamics",
        archetype = "Rockbiter", revision = 1, year = 60, price = 0, rangeM = 1200, rate = 2, burnS = 14,
        rechargeS = 5 })
    local miner = make("Miner")
    ShipFit.swapLasers(miner, model)
    LaserDesigns.swapped("MkI", model)
    local working = stateOf(miner)
    self:save("found")
    ShipFit.setHealth(miner, slotOf(miner, "mining"), 0)
    self:save("found-broken")

    local function isFound(what)
        local module = moduleIn(ships.Miner, "mining")
        self:check(module.stats.model == model and module.maker == "Orrin Dynamics"
            and module.archetype == "Rockbiter" and module.year == 60, "%s, the miner has the laser found (%s, %d)",
            what, ShipModule.name(module), module.year)
        self:check(LaserDesigns.get(model).state == "fitted" and not LaserDesigns.waitsFor(ships.Miner),
            "%s, it doesn't wait to be fitted", what)
    end
    LaserDesigns.clear()
    self:load("found-broken")
    isFound("saved broken")
    self:check(not ships.Miner:get(Economy.MiningLaser), "and can't mine")
    ShipFit.setHealth(ships.Miner, slotOf(ships.Miner, "mining"), moduleIn(ships.Miner, "mining").health.max)
    self:check(stateOf(ships.Miner) == working, "repaired, it mines with it again: %s, not %s", stateOf(ships.Miner),
        working)
    self:load("found", function(sections)
        sections[SLOTS_SECTION], sections[DESIGNS_SECTION] = nil, nil
    end)
    isFound("from an older save")
    self:check(stateOf(ships.Miner) == working, "and mines with it: %s, not %s", stateOf(ships.Miner), working)
    LaserDesigns.clear()
end

---A hauler's shield, which haulers got with version 3 of the combat record.
function FittingSaveTest:shieldsWorkingShips()
    begin()
    local built = stateOf(make("Hauler"))
    self:save("hauler-new")
    local ctx = self:load("hauler-new", function(sections)
        sections[SLOTS_SECTION], sections[DESIGNS_SECTION] = nil, nil
        local defense = sections[DEFENSE_SECTION]
        defense.version = 2
        for _, field in ipairs({ "_maxShield", "_currentShield", "_shieldRegen" }) do
            defense.data.columns[field][1] = 0
        end
    end)
    self:check(ctx.report.migrated.DefenseComponent ~= nil and stateOf(ships.Hauler) == built,
        "a hauler from before haulers had a shield has one, full: %s, not %s", stateOf(ships.Hauler), built)

    for _, health in ipairs({ 0.5, 0 }) do
        begin()
        local hauler = make("Hauler")
        local slot = slotOf(hauler, "shield")
        ShipFit.setHealth(hauler, slot, moduleIn(hauler, "shield").health.max * health)
        hauler:get(Constructs.Defense):setCurrentShield(10)
        local damaged = stateOf(hauler)
        self:save("hauler-damaged")
        self:load("hauler-damaged")
        self:check(damaged ~= built and stateOf(ships.Hauler) == damaged,
            "a hauler with its shield generator at %g is as it was: %s, not %s", health, stateOf(ships.Hauler),
            damaged)
    end

    begin()
    ShipFit.unfit(make("Hauler"), slotOf(ships.Hauler, "shield"))
    local without = stateOf(ships.Hauler)
    self:save("hauler-without")
    for version = 2, 3 do
        self:load("hauler-without", function(sections) sections[DEFENSE_SECTION].version = version end)
        self:check(moduleIn(ships.Hauler, "shield") == nil and stateOf(ships.Hauler) == without,
            "one whose shield was taken out has none (combat record %d): %s, not %s", version,
            stateOf(ships.Hauler), without)
    end
end

function FittingSaveTest:loadsOlderSaves()
    begin()
    local built = { Frigate = stateOf(make("Frigate")), Miner = "" }
    ShipFit.swapLasers(make("Miner"), "MkII")
    built.Miner = stateOf(ships.Miner)
    self:save("older")
    begin()
    addDesign("engine-m", "test-engine", { thrust = 1 })
    local ctx = self:load("older", function(sections)
        sections[SLOTS_SECTION], sections[DESIGNS_SECTION] = nil, nil
    end)
    self:check(#ctx:reportLines() == 0, "an older save has nothing to report (%s)",
        table.concat(ctx:reportLines(), "; "))
    for kindName, state in pairs(built) do
        self:check(stateOf(ships[kindName]) == state, "its %s has its default loadout: %s, not %s", kindName,
            stateOf(ships[kindName]), state)
    end
    self:check(moduleIn(ships.Miner, "mining").stats.model == "MkII", "with the mining laser it had")
    self:check(designOf("test-engine") == nil, "and the starting designs")
end

---A freighter from before its loadout got larger pods: two of the smaller ones, in the same hold.
function FittingSaveTest:keepsOlderLoadouts()
    begin()
    local freighter, hold = make("Freighter"), ShipKinds.Freighter.capacity
    for n = 1, 2 do
        ShipFit.fit(freighter, slotOf(freighter, "cargo", n), ShipModule.create(designOf("cargo-l")))
    end
    freighter:get(Economy.Inventory):setCapacity(hold)
    local before = stateOf(freighter)
    self:save("pods")
    local ctx = self:load("pods")
    freighter = ships.Freighter
    self:check(#ctx:reportLines() == 0, "older pods have nothing to report (%s)",
        table.concat(ctx:reportLines(), "; "))
    self:check(stateOf(freighter) == before and freighter:get(Economy.Inventory):getCapacity() == hold,
        "the freighter is as it was: %s, not %s", stateOf(freighter), before)
    self:check(moduleIn(freighter, "cargo", 1).blueprint == "cargo-l"
        and moduleIn(freighter, "cargo", 2).blueprint == "cargo-l", "with its own pods")
    local pods = slotsOf(make("Freighter")):getStats().hold
    self:check(pods == hold, "the game's next freighter has the pods of now (%g of %g)", pods, hold)
end

---What modules cost, in a save of now and in one from before designs had price factors (`older`).
function FittingSaveTest:keepsPrices()
    begin()
    local corvette, full = make("Corvette"), ShipPrices.partPrice("shield-generator", "m")
    local built, shieldSlot = ShipPrices.modulePrice(moduleIn(corvette, "shield")), slotOf(corvette, "shield")
    self:check(built < full, "a corvette's light shield costs less than a full one (%d of %d)", built, full)
    local dearer = DeepClone(designOf("shield-m-light"))
    dearer.revision, dearer.priceFactor = 2, 1
    self:check(Fitting.ModuleDesigns.put(dearer) == nil, "a game changes a design and its price")
    addDesign("shield-m", "test-shield", { maxShield = 4321 })
    self:save("prices")
    for _, older in ipairs({ false, true }) do
        local ctx = self:load("prices", function(sections)
            for _, design in ipairs(older and sections[DESIGNS_SECTION].data.designs or {}) do
                design.priceFactor = nil
            end
            if older then savedModule(sections, shieldSlot).own.priceFactor = nil end
        end)
        local light = designOf("shield-m-light")
        self:check(#ctx:reportLines() == 0, "nothing to report (%s)", table.concat(ctx:reportLines(), "; "))
        self:check(ShipPrices.modulePrice(moduleIn(ships.Corvette, "shield")) == built,
            "the shield costs what it did (%d)", ShipPrices.modulePrice(moduleIn(ships.Corvette, "shield")))
        self:check(light.revision == 2 and ShipPrices.modulePrice(light) == (older and built or full),
            "and a new one %d", ShipPrices.modulePrice(light))
        self:check(ShipPrices.modulePrice(designOf("test-shield")) == full,
            "the game's own design costs what its type and size do")
    end
end

function FittingSaveTest:keepsGamesApart()
    begin()
    local built = stateOf(make("Frigate"))
    begin()
    -- A game that improved the shield its frigates are built with.
    local better = DeepClone(designOf("shield-m"))
    better.revision, better.stats.maxShield = 2, better.stats.maxShield * 2
    self:check(Fitting.ModuleDesigns.put(better) == nil, "a game changes a design")
    local first = stateOf(make("Frigate"))
    self:check(first ~= built and ships.Frigate:get(Constructs.Defense):getMaxShield() == better.stats.maxShield,
        "its next frigate has the better shield")
    self:save("first")

    begin()
    self:check(stateOf(make("Frigate")) == built, "the next game's frigates are built as ever")
    self:save("second")
    self:load("first")
    self:check(stateOf(ships.Frigate) == first, "the first game's frigate is back: %s, not %s",
        stateOf(ships.Frigate), first)
    self:check(stateOf(make("Frigate")) == first, "and its next one is built like it")
    self:load("second")
    self:check(stateOf(ships.Frigate) == built and designOf("shield-m").revision == 1, "the second game has none of it")
end

---A design that changes after a ship was built of it, in its game or by a migration of its save.
function FittingSaveTest:followsDesigns()
    begin()
    local before = stateOf(make("Frigate"))
    local design = DeepClone(designOf("shield-m"))
    design.stats.maxShield = design.stats.maxShield * 2
    Fitting.ModuleDesigns.put(design)
    self:save("changed")
    self:load("changed")
    self:check(stateOf(ships.Frigate) == before,
        "a ship built before its shield's design changed keeps its own: %s, not %s", stateOf(ships.Frigate), before)

    begin()
    Fitting.ModuleDesigns.put(design)
    make("Frigate")
    self:save("migrated")
    self:load("migrated", function(sections)
        for _, saved in ipairs(sections[DESIGNS_SECTION].data.designs) do
            if saved.id == "shield-m" then saved.stats.maxShield = saved.stats.maxShield * 2 end
        end
    end)
    self:check(ships.Frigate:get(Constructs.Defense):getMaxShield() == design.stats.maxShield * 2,
        "a design a migration changed changes the ships of it (%g of %g)",
        ships.Frigate:get(Constructs.Defense):getMaxShield(), design.stats.maxShield * 2)
end

---Ships of a save from before the build changed the engine and the cargo pod that every game starts with.
function FittingSaveTest:followsTheBuild()
    begin()
    local frigate, hauler, corvette = make("Frigate"), make("Hauler"), make("Corvette")
    local pods, armor = slotsOf(hauler):getStats().hold, corvette:get(Constructs.Defense)
    armor:setCurrentArmor(0.4 * armor:getMaxArmor())
    self:save("last-build")
    local starting = Fitting.FittingData.starting().designs
    local engine = starting[moduleIn(frigate, "engine").blueprint]
    local pod, plate = starting[moduleIn(hauler, "cargo").blueprint], starting[moduleIn(corvette, "armor").blueprint]
    local engineWas, podWas, plateWas = engine.stats, pod.stats, plate.stats
    engine.stats, pod.stats, plate.stats = DeepClone(engineWas), DeepClone(podWas), { armor = plateWas.armor * 2 }
    engine.stats.thrust, pod.stats.capacity = engineWas.thrust * 1.5, podWas.capacity + 100

    local ctx = self:load("last-build")
    self:check(#ctx:reportLines() == 0
        and moduleIn(ships.Frigate, "engine").stats.thrust == engine.stats.thrust,
        "a later build's engine is in the ships of an older save (%s)", table.concat(ctx:reportLines(), "; "))
    local more = slotsOf(ships.Hauler):getStats().hold - pods
    self:check(more > 0 and ships.Hauler:get(Economy.Inventory):getCapacity() == HOLD + more,
        "an older hauler's hold grows by what its pods hold more (%g)", more)
    armor = ships.Corvette:get(Constructs.Defense)
    self:check(armor:getMaxArmor() == plate.stats.armor and math.abs(armor:getArmor() - 0.4 * plate.stats.armor) < 1e-6,
        "an older corvette has the share of its armor that was left (%g of %g)", armor:getArmor(), armor:getMaxArmor())
    local loaded = stateOf(ships.Frigate)
    begin()
    local built = stateOf(make("Frigate"))
    self:check(loaded == built, "an older frigate flies like the next one built: %s, not %s", loaded, built)
    engine.stats, pod.stats, plate.stats = engineWas, podWas, plateWas
end

function FittingSaveTest:onInit()
    self.passed, self.failed = 0, 0
    self.dir = Config.paths.files .. "saves/test/fitting/"
    SaveGame.loadSchemas()
    self:keepsAChangedFit()
    self:keepsPlates()
    self:keepsDoubles()
    self:platesOlderShips()
    self:keepsLasers()
    self:keepsSwitches()
    self:fallsBack()
    self:fitsAnotherHull()
    self:keepsAFoundLaser()
    self:shieldsWorkingShips()
    self:loadsOlderSaves()
    self:keepsOlderLoadouts()
    self:keepsPrices()
    self:keepsGamesApart()
    self:followsDesigns()
    self:followsTheBuild()
    begin()
    Log.Info("FittingSaveTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return FittingSaveTest
