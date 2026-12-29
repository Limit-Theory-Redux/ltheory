--[=[
FittingTest: checks the fitting data and the slots on generated hulls, without drawing.

- The module catalogue and the slot rules (`ModuleTypeDefs`, `ModuleDesignDefs`, `SlotDefs`) check, and a
  module copies its design's numbers.
- The first design of a type at a size is its plain one, which slots and ships as built get. From size m up there
  are two or more of each size there is, of different makers, and none beats another in every number. A cargo
  pod that holds more than another of its size weighs more.
- A type's plain design gives at least as much as its plain one a size smaller, in every number.
- Every design costs something: the plain one what its type and size do, one that gives more than another of its
  type and size more than that one, and none more than the plain one a size up.
- Every module type and weapon mount says what it does and what a ship can't do without it, for the
  Loadout screen's card.
- Broken data is refused, each problem named.
- A game's designs are its own: one added or changed is there until another game begins, and moves no
  slot's default; one that doesn't check, or is of another type or size than the one of its id, is refused.
  One changed without a price factor keeps the one it starts with, and a module the one it was built with.
- The fit rules: a module fits a slot whose type takes its type and whose size is its own or larger; a
  weapon fits a mount whose type takes its family.
- A free slot takes a shield or a plate only on a hull without a slot of its own for it.
- Size classes from a hull's length, and internal slots: the ones reserved on its kind of hull (a ship's
  reactor and thrusters, a station's reactor), then its blueprint's, each for one kind of module but the
  free one; without a blueprint, two per size class, three at least.
- Every style's ships, its drone and a station get their slots: the reserved ones first, its
  blueprint's, an engine slot per nozzle (one without a nozzle when the hull marks none), a mount per
  socket typed by its role; a station has no engine or thruster slots.
- Default loadouts (`LoadoutDefs`) check, broken ones are refused, and every ship kind and the player
  have one, and every ship kind internal slots of its own. A ship is built with its kind's loadout: a
  reactor, thrusters and an engine in every slot for them, and its internal modules each in a slot of its
  own type, the free slot left free.

Launch: ltr Fitting/FittingTest
Logs "FittingTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]=]

local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local SaveGame = require("Core.Save.SaveGame")
local FittingData = require("Modules.Fitting.FittingData")
local FitRules = require("Modules.Fitting.FitRules")
local Loadouts = require("Modules.Fitting.Loadouts")
local ModuleDesigns = require("Modules.Fitting.ModuleDesigns")
local ShipModule = require("Modules.Fitting.ShipModule")
local SlotLayout = require("Modules.Fitting.SlotLayout")
local Fitting = require("Modules.Fitting.Components")
local ShipComponents = require("Modules.Constructs.Components")
local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local StationGenerator = require("Modules.Constructs.Managers.Generators.StationGenerator")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local HullClasses = require("Shared.Economy.HullClasses")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")
local ShipPrices = require("Modules.Spawning.Managers.ShipPrices")
local DroneKinds = require("Shared.Definitions.DroneKindDefs")
local ModuleTypeDefs = require("Shared.Definitions.ModuleTypeDefs")
local ModuleDesignDefs = require("Shared.Definitions.ModuleDesignDefs")
local SlotDefs = require("Shared.Definitions.SlotDefs")

---@class FittingTest: Application
local FittingTest = Subclass("FittingTest", Application)

local SEED = 5791
-- The slots' own size class of a ship kind at its middle size, by its size tier (`HullClasses:tierOf`): a T1 ship 30 m
-- long is 1, a T3 one of 180 m 3, a T6 one of 2 km 7. A dreadnought's shape makes it 7 or 8 (not checked). A Strike
-- drone (scale 0.0018) is 36 m: 1.
local SLOT_CLASS_BY_TIER = { [1] = 1, [3] = 3, [4] = 4, [5] = 5, [6] = 7 }

-- The largest size of a module type without an XL one: no cloak hides a hull of 1 km, and four lasers of size l
-- are plenty for an industry ship.
local LARGEST = { cloak = "m", ["mining-laser"] = "l" }
-- The numbers of a module that are better lower, besides what it draws, gives off and weighs.
local LOWER = { scanTime = true, resolution = true, launchS = true, quietS = true, rebuildS = true, rechargeS = true,
    price = true }
-- More of something for so many times its share of the power is a trade, not more for more: a relay that reaches
-- half as far again on twice the power and more.
local TRADED_POWER = 1.3

function FittingTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failures[#self.failures + 1] = what
    end
end

local function anyMatch(problems, pattern)
    for _, problem in ipairs(problems or {}) do
        if problem:find(pattern, 1, true) then return true end
    end
    return false
end

-- Copies of the game's module types, designs and slot rules, to break without touching the game's own.
local function freshTables()
    return DeepClone(ModuleTypeDefs), DeepClone(ModuleDesignDefs), DeepClone(SlotDefs)
end

local function designOf(designs, id)
    for _, design in ipairs(designs) do
        if design.id == id then return design end
    end
end

function FittingTest:checkData(data)
    self:check(#data.typeOrder == 15, "the catalogue has the fifteen module types: " .. #data.typeOrder)
    for _, typeId in ipairs(data.typeOrder) do
        local designs = 0
        for _, id in ipairs(data.designOrder) do
            if data.designs[id].type == typeId then designs = designs + 1 end
        end
        self:check(designs > 0, "a design of every type: " .. typeId)
    end
    local shield = data.designs["shield-m"]
    local module = ShipModule.create(shield)
    self:check(module.blueprint == "shield-m" and module.type == "shield-generator" and module.size == "m"
        and module.stats.maxShield == shield.stats.maxShield and module.stats.regen == shield.stats.regen
        and module.health.current == shield.health and module.health.max == shield.health
        and module.power.idle == shield.power.idle and module.mass == shield.mass and module.year == shield.year,
        "a module copies its design's numbers")
    module.stats.maxShield = 1
    self:check(shield.stats.maxShield ~= 1, "a module's numbers are its own")
    self:check(ShipModule.name(module) == "Orrin Dynamics Rampart shield v1.0",
        "a module's name: " .. ShipModule.name(module))
    self:check(ShipModule.condition(ShipModule.create(shield, { health = shield.health / 4 })) == 0.25,
        "a module's condition follows its health")
end

---Whether two designs do the same work, so that one can be better at it: drones of one kind, or a cloak for one part
---of the spectrum. A cloak's `center` says which part, and isn't better for being higher.
---@param design ModuleDesign
---@param other ModuleDesign
---@return boolean
local function sameWork(design, other)
    return design.stats.drones == other.stats.drones and design.stats.center == other.stats.center
end

---What a design gives, each number turned so that more is better; a mining laser's are its model's. What only says
---which work it does (`sameWork`) is left out.
---@param design ModuleDesign
---@return table<string, number>
local function givenBy(design)
    local given = {}
    local laser = design.type == "mining-laser" and LaserDesigns.get(design.stats.model)
    for name, value in pairs(laser or design.stats) do
        if type(value) == "number" and name ~= "center" then given[name] = LOWER[name] and -value or value end
    end
    return given
end

---A design's numbers, each turned so that more is better: what it gives, and what it asks for it.
---@param design ModuleDesign
---@return table<string, number>
local function figuresOf(design)
    local figures = givenBy(design)
    figures.health, figures.heat, figures.mass, figures.volume = design.health, -design.heat, -design.mass,
        -design.volume
    figures.idle, figures.full = -design.power.idle, -design.power.full
    return figures
end

---Whether a design gives more than `other`, of its type and size, at the same work: nothing less and something more,
---for no more power than goes with it (`TRADED_POWER`).
---@param design ModuleDesign
---@param other ModuleDesign
---@return boolean
local function givesMore(design, other)
    if not sameWork(design, other) then return false end
    local most, theirs = 1, givenBy(other)
    for name, value in pairs(givenBy(design)) do
        local was = theirs[name]
        if value < was then return false end
        if value > was then most = math.max(most, value > 0 and value / was or was / value) end
    end
    return most > 1 and design.power.full <= other.power.full * most * TRADED_POWER
end

---Whether nobody would pick `other` over `design`: it does the same, and is no better in any number.
---@param design ModuleDesign
---@param other ModuleDesign
---@return boolean
local function beats(design, other)
    if not sameWork(design, other) then return false end
    local figures = figuresOf(design)
    for name, value in pairs(figuresOf(other)) do
        if value > figures[name] then return false end
    end
    return true
end

---The designs of a type and size, in the catalogue's order, and how many makers they have.
---@return ModuleDesign[] designs
---@return integer makers
local function designsOf(data, typeId, size)
    local list, seen, makers = {}, {}, 0
    for _, id in ipairs(data.designOrder) do
        local design = data.designs[id]
        if design.type == typeId and design.size == size then
            list[#list + 1] = design
            if not seen[design.maker] then seen[design.maker], makers = true, makers + 1 end
        end
    end
    return list, makers
end

---@param designs ModuleDesign[]
---@return string[] Each design another one beats, and which
local function beatenOf(designs)
    local beaten = {}
    for _, design in ipairs(designs) do
        for _, other in ipairs(designs) do
            if other ~= design and beats(design, other) then
                beaten[#beaten + 1] = other.id .. " by " .. design.id
            end
        end
    end
    return beaten
end

---What there is to choose from of a type at a size.
---@param data FittingTables
---@param typeId string
---@param size string
function FittingTest:checkChoice(data, typeId, size)
    local designs, makers = designsOf(data, typeId, size)
    local rank, largest = FitRules.sizeRank(size), FitRules.sizeRank(LARGEST[typeId] or "xl")
    local name, first = typeId .. " " .. size, designs[1] and designs[1].id or "none"
    self:check(#designs == 0 or first:match("^%a+%-(%a+)$") == size, name .. ": its plain design first: " .. first)
    if rank > largest then self:check(#designs == 0, name .. ": none that large") end
    if rank == 1 or rank > largest then return end
    self:check(#designs >= 2 and makers >= 2,
        string.format("%s: a choice, of more than one maker: %d of %d", name, #designs, makers))
    local beaten = beatenOf(designs)
    self:check(#beaten == 0, name .. ": each is better at something: " .. table.concat(beaten, ", "))
end

---Of a type's plain designs, each gives at least as much as the one a size smaller. A slot takes a smaller module
---as well, which is lighter and cheaper, so nobody would fit a larger one that gives less. A larger laser may cost
---more.
---@param data FittingTables
---@param typeId string
function FittingTest:checkSteps(data, typeId)
    local smaller = nil
    for _, size in ipairs(FittingData.SIZES) do
        local plain = designsOf(data, typeId, size)[1]
        if plain and smaller then
            local gives, least = givenBy(plain), givenBy(smaller)
            least.price = nil
            for name, value in pairs(least) do
                self:check(gives[name] >= value, string.format("%s gives no less than %s: %s %g against %g", plain.id,
                    smaller.id, name, math.abs(gives[name]), math.abs(value)))
            end
        end
        smaller = plain or smaller
    end
end

---What the designs of a type and size cost where no market moves it.
---@param data FittingTables
---@param typeId string
---@param size string
function FittingTest:checkPrices(data, typeId, size)
    local designs, name = designsOf(data, typeId, size), typeId .. " " .. size
    for _, design in ipairs(designs) do
        self:check(ShipPrices.modulePrice(design) > 0, design.id .. " costs something")
    end
    -- A mining laser costs what its model does.
    if #designs == 0 or typeId == "mining-laser" then return end
    self:check(ShipPrices.modulePrice(designs[1]) == ShipPrices.partPrice(typeId, size),
        name .. ": the plain design costs what its type and size do")
    local larger = designsOf(data, typeId, FittingData.SIZES[FitRules.sizeRank(size) + 1])[1]
    for _, design in ipairs(designs) do
        local price = ShipPrices.modulePrice(design)
        self:check(not larger or price < ShipPrices.modulePrice(larger),
            string.format("%s (%d) costs less than a size up", design.id, price))
        for _, other in ipairs(designs) do
            self:check(not givesMore(design, other) or price > ShipPrices.modulePrice(other),
                string.format("%s (%d) gives more than %s, and costs more (%d)", design.id, price, other.id,
                    ShipPrices.modulePrice(other)))
        end
    end
end

---Of two cargo pods of a size, the one that holds more weighs more.
function FittingTest:checkPods(data, size)
    local pods = designsOf(data, "cargo-pod", size)
    table.sort(pods, function(a, b) return a.mass < b.mass end)
    for i = 2, #pods do
        local less, more = pods[i - 1], pods[i]
        self:check(less.mass < more.mass and less.stats.capacity < more.stats.capacity,
            string.format("%s (%g at %g kg) holds and weighs less than %s (%g at %g kg)", less.id, less.stats.capacity,
                less.mass, more.id, more.stats.capacity, more.mass))
    end
end

---What a player reads of a kind of module or mount: a sentence, and the end of "Without one: ...".
function FittingTest:checkTexts()
    local missing = {}
    local function read(where, entry)
        local ok = type(entry.about) == "string" and entry.about:find("%.$")
            and type(entry.without) == "string" and entry.without:find("^%l") and entry.without:find("%.$")
        if not ok then missing[#missing + 1] = where end
    end
    for id, entry in pairs(ModuleTypeDefs) do read(id, entry) end
    for _, id in ipairs({ "energy", "ballistic", "missile" }) do read(id, SlotDefs.slotTypes[id]) end
    self:check(#missing == 0, "every kind of module and mount says what it does and what a ship lacks without it "
        .. table.concat(missing, ", "))
end

function FittingTest:checkBrokenData()
    local types, designs, slots = freshTables()
    designOf(designs, "shield-sm").type = "shield"
    designOf(designs, "reactor-sm").size = "huge"
    designOf(designs, "engine-sm").stats.boost = nil
    designOf(designs, "engine-m").stats.warp = 3
    designOf(designs, "capacitor-sm").stats.recharge = -1
    designOf(designs, "cargo-sm").power = { idle = 2, full = 1 }
    designOf(designs, "armor-sm").priceFactor = 0
    designs[#designs + 1] = designOf(designs, "computer-sm")
    slots.slotTypes.missile.takes = { "torpedo" }
    slots.slotTypes.cargo.takes = {}
    slots.slotTypes.free.takes = { "shield-generator" }
    slots.slotTypes.shield.takes = { "shield-generator", "capacitor" }
    slots.slotTypes.shield.standard = true
    slots.slotTypes.sensor.unlessOwn = { "computer" }
    slots.mountTypes.default = nil
    slots.internal.reserved = { ship = { "reactor", "warp" }, moon = {} }
    slots.internal.byBlueprint.Fighter = { "capacitor", "warp" }
    slots.internal.further.station = {}
    local data, problems = FittingData.build(types, designs, slots)
    self:check(data == nil, "broken data is refused")
    for _, expected in ipairs({
        "design shield-sm: type: unknown type 'shield'",
        "design reactor-sm: size: sm, m, l or xl",
        "design engine-sm: stats.boost: missing",
        "design engine-m: stats.warp: no stat of type engine",
        "design capacitor-sm.stats.recharge: a number, at least 0",
        "design cargo-sm: power: idle at least 0, full at least idle",
        "design armor-sm: priceFactor: above 0, or none",
        "id 'computer-sm' twice",
        "slotTypes.missile.takes: 'torpedo' is no module type or weapon family",
        "slotTypes: no slot type takes 'cargo-pod'",
        "slotTypes.shield: a standard slot type takes one module type",
        "slotTypes.sensor.unlessOwn: 'computer' is no module type it takes",
        "internal.byBlueprint.Fighter: unknown slot type 'warp'",
        "internal.further.station: one slot type or more",
        "mountTypes: a default slot type",
        "internal.reserved.ship: unknown slot type 'warp'",
        "internal.reserved.station: a list of slot types",
        "internal.reserved: unknown hull kind 'moon'",
    }) do
        self:check(anyMatch(problems, expected), "a problem named: " .. expected)
    end
    self:check(designOf(ModuleDesignDefs, "shield-sm").type == "shield-generator"
        and SlotDefs.mountTypes.default == "energy", "the game's own data is left as it was")
end

function FittingTest:checkLoadoutData(data)
    local loadouts = Loadouts.get()
    for _, kind in pairs(ShipKinds) do
        self:check(loadouts[kind.name] ~= nil, "a loadout for the ship kind " .. kind.name)
        self:check(data.byBlueprint[kind.name] ~= nil, "internal slots for the ship kind " .. kind.name)
    end
    self:check(loadouts.Player ~= nil, "a loadout for the player's ship")
    local function default(slotType, size)
        local design = Loadouts.defaultDesign(data, slotType, size)
        return design and design.id
    end
    self:check(default("reactor", "sm") == "reactor-sm" and default("reactor", "l") == "reactor-l"
        and default("maneuvering", "xl") == "thrusters-xl" and default("engine", "m") == "engine-m",
        "a standard slot's default design is of its type and size")
    self:check(default("free", "m") == nil and default("shield", "m") == nil and default("energy", "m") == nil,
        "free slots, the other typed slots and mounts have no default design")
    local broken, problems = Loadouts.build({
        Wrong = { reactor = "engine-sm", internal = { "warp-core", "shield-sm", "engine-sm" }, hull = "x" },
        Fighter = { internal = { "sensor-sm", "sensor-sm", "sensor-sm" } },
    }, data)
    self:check(broken == nil, "a broken loadout is refused")
    for _, expected in ipairs({
        "loadouts.Wrong.reactor: reactor slots take no engine",
        "loadouts.Wrong.internal[1]: unknown design 'warp-core'",
        "loadouts.Wrong.internal[3]: no slot for engine-sm",
        "loadouts.Wrong.hull: not a slot type, or internal",
        "loadouts.Fighter.internal[3]: no slot for sensor-sm",
    }) do
        self:check(anyMatch(problems, expected), "a loadout problem named: " .. expected)
    end
end

---A ship built with the loadout `loadoutName`: its standard slots filled, its internal modules placed and no
---other (the free slot is empty unless one of them is there), every module in a slot it fits, its mounts empty.
function FittingTest:checkLoadout(name, slots, loadoutName, data)
    local loadout = Loadouts.get()[loadoutName]
    local filled, fitting, left, internal, free = true, true, true, 0, 0
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        free = free + (slot.type == "free" and 1 or 0)
        if slot.kind == "mount" then
            left = left and module == nil
        elseif Loadouts.defaultDesign(data, slot.type, slot.size) then
            filled = filled and module ~= nil
        elseif module then
            internal = internal + 1
        end
        fitting = fitting and (module == nil or FitRules.fits(data, slot, module))
    end
    self:check(filled, name .. ": a reactor, thrusters and an engine in every slot for them")
    self:check(internal == #loadout.internal,
        string.format("%s: its %d internal modules placed: %d", name, #loadout.internal, internal))
    self:check(fitting and left and free == 1, name .. ": every module in a slot it fits, one free slot, bare mounts")
end

function FittingTest:checkRules(data)
    local function slot(slotType, size) return { id = "s", kind = "internal", type = slotType, size = size } end
    local function module(id) return ShipModule.create(data.designs[id]) end
    self:check(FitRules.fits(data, slot("reactor", "sm"), module("reactor-sm")), "a reactor fits the reactor slot")
    self:check(not FitRules.fits(data, slot("free", "l"), module("reactor-sm")), "a reactor fits no free slot")
    self:check(not FitRules.fits(data, slot("reactor", "l"), module("shield-sm")),
        "a shield doesn't fit the reactor slot")
    self:check(FitRules.fits(data, slot("maneuvering", "m"), module("thrusters-sm")), "thrusters fit their slot")
    self:check(FitRules.fits(data, slot("shield", "sm"), module("shield-sm")), "a module fits a slot of its size")
    self:check(FitRules.fits(data, slot("cargo", "xl"), module("cargo-sm")), "a module fits a larger slot")
    self:check(FitRules.fits(data, slot("free", "sm"), module("cargo-sm"))
        and FitRules.fits(data, slot("free", "sm"), module("shield-sm")), "a free slot takes modules of several types")
    self:check(not FitRules.fits(data, slot("cargo", "sm"), module("shield-sm")), "a shield fits no cargo slot")
    local ok, why = FitRules.fits(data, slot("shield", "sm"), module("shield-m"))
    self:check(not ok and why:find("too big"), "a module doesn't fit a smaller slot: " .. tostring(why))
    self:check(not FitRules.fits(data, slot("engine", "xl"), module("cargo-sm")), "a cargo pod fits no engine slot")
    self:check(FitRules.fits(data, slot("engine", "sm"), module("engine-sm")), "an engine fits an engine slot")

    local laser = { capacitorGroup = Enums.Weapon.CapacitorGroup.Laser, mountSizeClass = "m" }
    local launcher = { capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
        launcherFamilyId = Enums.Weapon.LauncherFamily.Missile, mountSizeClass = "m" }
    self:check(FitRules.weaponFamily(laser) == "laser" and FitRules.weaponFamily(launcher) == "missile",
        "a weapon's family: by its launcher, else by its capacitor group")
    self:check(FitRules.fitsWeapon(data, slot("energy", "m"), laser), "a laser fits an energy mount")
    self:check(not FitRules.fitsWeapon(data, slot("energy", "l"), launcher), "a launcher fits no energy mount")
    self:check(FitRules.fitsWeapon(data, slot("missile", "m"), launcher), "a launcher fits a missile mount")
    self:check(not FitRules.fitsWeapon(data, slot("energy", "sm"), laser), "a weapon doesn't fit a smaller mount")
    self:check(FitRules.mountType(data, Enums.Weapon.MountRole.Missile) == "missile"
        and FitRules.mountType(data, Enums.Weapon.MountRole.Line) == "energy"
        and FitRules.mountType(data, nil) == "energy", "a mount's type by its role")

    local lengths = {
        { 10, 0 }, { 18, 0 }, { 28, 0 }, { 30, 1 }, { 50, 1 }, { 90, 2 }, { 180, 3 }, { 800, 5 }, { 2000, 7 },
    }
    for _, case in ipairs(lengths) do
        self:check(FitRules.sizeClassOf(data, case[1]) == case[2],
            string.format("a %d m hull is size %d: %d", case[1], case[2], FitRules.sizeClassOf(data, case[1])))
    end
    local counts = {
        ship = { { 0, 3 }, { 1, 4 }, { 2, 6 }, { 3, 8 }, { 5, 12 }, { 7, 16 } },
        station = { { 0, 3 }, { 1, 3 }, { 2, 5 }, { 3, 7 }, { 5, 11 } },
    }
    for hullKind, cases in pairs(counts) do
        for _, case in ipairs(cases) do
            local count = #FitRules.internalSlotTypes(data, case[1], hullKind)
            self:check(count == case[2], string.format("a size %d %s without a blueprint has %d internal slots: %d",
                case[1], hullKind, case[2], count))
        end
    end
    self:check(table.concat(FitRules.internalSlotTypes(data, 1, "ship", "Fighter"), " ")
        == "reactor maneuvering " .. table.concat(data.byBlueprint.Fighter, " "),
        "a fighter's internal slots are the reserved ones and its blueprint's")
    local typed, own = { slot("free", "l"), slot("sensor", "sm"), slot("sensor", "m") }, module("sensor-sm")
    local function all() return true end
    self:check(FitRules.slotFor(data, typed, own, all) == typed[2], "a module goes in a slot of its own type first")
    self:check(FitRules.slotFor(data, typed, module("cargo-sm"), all) == typed[1], "else in a free slot")
    self:check(FitRules.slotFor(data, typed, module("engine-sm"), all) == nil, "an engine finds no slot among them")
    self:check(FitRules.slotSize(data, 0) == "sm" and FitRules.slotSize(data, 3) == "m"
        and FitRules.slotSize(data, 5) == "l" and FitRules.slotSize(data, 9) == "xl", "slot sizes by size class")
end

---What a free slot leaves to the slots its hull has for it, by blueprint: a second shield or plate goes in none.
function FittingTest:checkFreeSlots(data)
    for name, expected in pairs({ Player = "", Fighter = "", Bomber = "shield", Hauler = "shield",
        Corvette = "armor shield", Battleship = "armor shield", Dreadnought = "armor shield" }) do
        local types = FitRules.internalSlotTypes(data, 1, "ship", name)
        local free = { id = "s", kind = "internal", type = "free", size = "xl",
            refuses = FitRules.refusedOn(data, "free", types) }
        local own = {}
        for _, id in ipairs({ "armor-xl", "shield-xl" }) do
            local fits, why = FitRules.fits(data, free, data.designs[id])
            if not fits then own[#own + 1] = FitRules.leftTo(free, data.designs[id].type) end
            self:check(fits == (why == nil) and FitRules.accepts(data, free, data.designs[id]),
                name .. ": a free slot could take a " .. id)
        end
        self:check(table.concat(own, " ") == expected, string.format("%s: the free slot leaves '%s' to their own: %s",
            name, expected, table.concat(own, " ")))
        self:check(FitRules.fits(data, free, data.designs["capacitor-xl"]), name .. ": a second capacitor fits")
    end
    self:check(FitRules.refusedOn(data, "free", FitRules.internalSlotTypes(data, 5, "station")) == nil,
        "a station has no slot of its own for a shield")
    local loadouts, problems = Loadouts.build({ Frigate = { internal = { "shield-m", "shield-m" } } }, data)
    self:check(loadouts == nil and anyMatch(problems, "loadouts.Frigate.internal[2]: no slot for shield-m"),
        "a loadout has no second shield")
end

---The slots every hull of `hullKind` has, and its mounts by its sockets.
function FittingTest:checkCommonSlots(name, slots, sockets, data, hullKind, blueprint)
    local sizeClass = slots:getSizeClass()
    self:check(sizeClass == FitRules.sizeClassOf(data, slots:getLengthM()), name .. ": its size class from its length")
    local all = slots:getSlots()
    local types, inOrder = FitRules.internalSlotTypes(data, sizeClass, hullKind, blueprint), true
    local internalCount = SlotLayout.count(all, "internal")
    self:check(internalCount == #types,
        string.format("%s: %d internal slots at size %d: %d", name, #types, sizeClass, internalCount))
    for i, slotType in ipairs(types) do
        local slot = slots:getSlot("internal." .. i)
        inOrder = inOrder and slot ~= nil and slot.type == slotType
    end
    self:check(inOrder, string.format("%s: its internal slots are %s", name, table.concat(types, ", ")))
    for _, slotType in ipairs(data.reserved[hullKind]) do
        self:check(SlotLayout.count(all, "internal", slotType) == 1, name .. ": one slot for " .. slotType)
    end
    local first = slots:getSlot("internal.1")
    self:check(SlotLayout.count(all, "mount") == #sockets,
        string.format("%s: a mount per socket (%d): %d", name, #sockets, SlotLayout.count(all, "mount")))
    local last = slots:getSlot("internal." .. internalCount)
    self:check(first and last and first.position.z ~= last.position.z, name .. ": internal slots spread along the hull")
    local typed, sized, ids = true, true, {}
    for i, socket in ipairs(sockets) do
        local mount = slots:getSlot("mount." .. tostring(socket.socketId or i))
        typed = typed and mount ~= nil and mount.type == FitRules.mountType(data, socket.mountRole)
    end
    for _, slot in ipairs(all) do
        sized = sized and FitRules.sizeRank(slot.size) ~= nil and slot.position and slot.position.x ~= nil
        ids[slot.id] = (ids[slot.id] or 0) + 1
    end
    local unique = true
    for _, n in pairs(ids) do unique = unique and n == 1 end
    self:check(typed, name .. ": each mount typed by its role")
    self:check(sized, name .. ": every slot has a size and a place")
    self:check(unique, name .. ": slot ids are unique")
end

function FittingTest:checkShip(name, generation, hull, scale, expectedSizeClass, data, loadoutName)
    local entity = ShipGenerator:create(SEED, Enums.ShipType.Fighter, {
        generation = generation, hull = hull, scale = scale, position = Position(0, 0, 0), loadout = loadoutName })
    local slots = entity:get(Fitting.Slots)
    self:check(slots ~= nil, name .. ": a ship has its slots")
    if slots then
        local shipData = entity:get(ShipComponents.ShipData)
        local exhausts = (shipData:getGenerationMetadata() or {}).exhausts or {}
        self:checkCommonSlots(name, slots, shipData:getGeneratedMountSockets(), data, "ship", loadoutName)
        if expectedSizeClass then
            self:check(slots:getSizeClass() == expectedSizeClass,
                string.format("%s: size %d (%.0f m): %d", name, expectedSizeClass, slots:getLengthM(),
                    slots:getSizeClass()))
        end
        local engines = SlotLayout.count(slots:getSlots(), "engine")
        self:check(engines == math.max(1, #exhausts),
            string.format("%s: an engine slot per nozzle (%d): %d", name, #exhausts, engines))
        local atNozzles = true
        for i, exhaust in ipairs(exhausts) do
            local slot = slots:getSlot("engine." .. i)
            atNozzles = atNozzles and slot ~= nil and slot.nozzle == i and slot.position.x == exhaust.x
                and slot.position.z == exhaust.z
        end
        self:check(atNozzles, name .. ": each engine slot at its nozzle")
        if loadoutName then self:checkLoadout(name, slots, loadoutName, data) end
        if #exhausts == 0 then
            self:check(slots:getSlot("engine.1").nozzle == nil,
                name .. ": a hull without nozzles gets one engine slot without")
        end
    end
    Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

function FittingTest:checkHulls(data)
    local styleNames = {}
    for styleName in pairs(HullStyles.styles) do
        if styleName ~= "Legacy" then styleNames[#styleNames + 1] = styleName end
    end
    table.sort(styleNames)
    local drone = DroneKinds.Strike
    for _, styleName in ipairs(styleNames) do
        local style = HullStyles.styles[styleName]
        for kindName, kind in pairs(ShipKinds) do
            local generation = HullStyles.generationOf(style, kind.style or kindName)
            if generation then
                local scale = ScaleConfig:toGameUnits(HullClasses:lengthOf(kindName) / 2, "starSystem")
                self:checkShip(styleName .. " " .. kindName, generation, HullClasses:sizeOf(kindName), scale,
                    SLOT_CLASS_BY_TIER[HullClasses:tierOf(kindName)], data, kind.name)
            end
        end
        local droneGeneration = HullStyles.generationOf(style, "Drone")
        if droneGeneration then
            self:checkShip(styleName .. " drone", droneGeneration, Enums.ShipHulls.Solo, drone.scale, 1, data)
        end
        local stationGeneration = HullStyles.stationGenerationOf(style, "Outpost")
        if stationGeneration then
            local name = styleName .. " outpost"
            local entity = StationGenerator:createStation(SEED, { generation = stationGeneration,
                position = Position(0, 0, 0), scale = Config.game.shipHulls.scale[Enums.ShipHulls.Large] })
            local _, hull = StationGenerator:hull(SEED, stationGeneration)
            local slots = entity:get(Fitting.Slots)
            self:check(slots ~= nil, name .. ": a station has its slots")
            if slots then
                self:checkCommonSlots(name, slots, hull and hull.sockets or {}, data, "station")
                self:check(SlotLayout.count(slots:getSlots(), "engine") == 0, name .. ": a station has no engine slots")
                self:check(SlotLayout.count(slots:getSlots(), "internal", "maneuvering") == 0,
                    name .. ": a station has no thruster slot")
            end
            Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
    end
    -- The legacy fighter's hull marks no nozzles; its mesh has a size of its own.
    local soloScale = Config.game.shipHulls.scale[Enums.ShipHulls.Solo]
    self:checkShip("legacy fighter", nil, Enums.ShipHulls.Solo, soloScale, nil, data)
end

---What a module costs when its game changes its design.
function FittingTest:checkGamePrices(data)
    local light, full = "shield-m-light", ShipPrices.partPrice("shield-generator", "m")
    local factor = FittingData.starting().designs[light].priceFactor
    local function priceOf(module) return ShipPrices.modulePrice(module or data.designs[light]) end
    local module, changed = ShipModule.create(data.designs[light]), DeepClone(data.designs[light])
    self:check(priceOf() < full and priceOf(module) == priceOf(), "a module costs what its design does")
    changed.revision, changed.priceFactor = 2, nil
    self:check(ModuleDesigns.put(changed) == nil and data.designs[light].priceFactor == factor,
        "a design changed without a price factor keeps the one it starts with")
    changed.priceFactor = 1
    self:check(ModuleDesigns.put(changed) == nil and priceOf() == full, "one with a price factor has that")
    self:check(priceOf(module) == ShipPrices.modulePrice(FittingData.starting().designs[light]),
        "a module built before costs what it did")
    changed.id, changed.priceFactor = "test-shield", nil
    self:check(ModuleDesigns.put(changed) == nil and priceOf(data.designs["test-shield"]) == full,
        "a new design without one costs what its type and size do")
end

---The designs of one game, and of the next.
function FittingTest:checkGameDesigns(data)
    local starting = FittingData.starting()
    local count, regen = #data.designOrder, starting.designs["shield-sm"].stats.regen
    local function defaultReactor() return Loadouts.defaultDesign(data, "reactor", "sm").id end
    self:check(data.designs["shield-sm"] ~= starting.designs["shield-sm"], "a game's designs are its own copies")

    local added = DeepClone(data.designs["reactor-sm"])
    added.id = "test-reactor"
    self:check(ModuleDesigns.put(added) == nil and #data.designOrder == count + 1, "a game adds a design")
    self:check(defaultReactor() == "reactor-sm", "which is no slot's default: " .. defaultReactor())
    added.stats.output = 1
    self:check(data.designs["test-reactor"].stats.output ~= 1, "the game keeps a copy of it")

    local changed = DeepClone(data.designs["shield-sm"])
    local module = ShipModule.create(data.designs["shield-sm"])
    changed.revision, changed.stats.regen = 2, regen * 2
    self:check(ModuleDesigns.put(changed) == nil and data.designs["shield-sm"].stats.regen == regen * 2
        and #data.designOrder == count + 1, "a game changes a design")
    self:check(module.stats.regen == regen and module.revision == 1, "a module built before keeps its numbers")

    changed.stats.regen = -1
    self:check(anyMatch(ModuleDesigns.put(changed), "design shield-sm.stats.regen: a number, at least 0")
        and data.designs["shield-sm"].stats.regen == regen * 2, "a design that doesn't check is refused")
    changed.stats.regen, changed.size = regen, "m"
    self:check(anyMatch(ModuleDesigns.put(changed), "another type or size"), "a design's size is its own for good")
    self:check(anyMatch(ModuleDesigns.put({}), "a table with an id"), "a design has an id")
    self:checkGamePrices(data)

    SaveGame.begin()
    self:check(FittingData.get() == data and #data.designOrder == count and data.designs["test-reactor"] == nil,
        "the next game doesn't have the design the last one added")
    self:check(data.designs["shield-sm"].stats.regen == regen and data.designs["shield-sm"].revision == 1,
        "nor the one it changed")
    self:check(starting.designs["shield-sm"].stats.regen == regen and #starting.designOrder == count,
        "the starting designs stay as they are")
end

function FittingTest:onInit()
    self.passed, self.failures = 0, {}
    local data = FittingData.get()
    self:checkData(data)
    for _, typeId in ipairs(data.typeOrder) do
        for _, size in ipairs(FittingData.SIZES) do
            self:checkChoice(data, typeId, size)
            self:checkPrices(data, typeId, size)
        end
        self:checkSteps(data, typeId)
    end
    for _, size in ipairs(FittingData.SIZES) do self:checkPods(data, size) end
    self:checkTexts()
    self:checkGameDesigns(data)
    self:checkBrokenData()
    self:checkRules(data)
    self:checkFreeSlots(data)
    self:checkLoadoutData(data)
    self:checkHulls(data)

    Log.Info("FittingTest: %d checks passed, %d failed", self.passed, #self.failures)
    if #self.failures > 0 then
        error("FittingTest: " .. #self.failures .. " failed\n" .. table.concat(self.failures, "\n"))
    end
    self:quit()
end

return FittingTest
