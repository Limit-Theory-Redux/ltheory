--[=[
RefitTest: checks refitting a docked ship from the station's store (`PlayerRefit`), on real hulls, without
drawing.

- The store sells a module of every design but the drone's, a bigger one for more, and one that gives less than
  another of its type and size for less.
- A module bought goes into its slot: the player pays its price to the station, and the ship has what it
  gives (more hold, and more mass to move).
- One bought for a slot that holds another takes its place, and the station buys the old one in the same
  payment: for less than it costs there, and for less again when it is damaged; a broken one brings nothing.
  A weak design brings the same share of its price as a strong one.
- A module taken out is sold, and the ship is without what it gave; a mining laser sold stays gone, and a
  ship built without one is still lent one.
- Nothing changes, no credits move and a reason is told when the module is of another kind or too big for the
  slot, the slot has one already, the player can't pay, the station can't, the ship is docked elsewhere or
  not at all, isn't the player's, is mining, or carries more than its hold would take.
- A battleship takes modules of size XL: each moves the number of the ship it is for and weighs what it says,
  one of a type that does nothing yet only weighs, and the most demanding of them ask for its large reactor.
- What a change would come to is worked out first without touching the ship, and is what it comes to.
- A shot-up plate sells for what is left of its armor, so a new one is no cheap mend, and the ship has the armor of
  the plate it gets. One taken out leaves it none, and a hull as it was.
- A free slot refuses a shield or a plate on a ship with a slot of its own for it, and says where it goes; on a
  fighter it takes either, on a bomber or a hauler a plate.
- The player's other ships docked there are refitted too, asleep or awake.
- The warning beside Undock comes when the reactor or the last engine that works goes out of the ship flown, with
  what that leaves of its speed, and goes when one is fitted again. Another ship of the player's gives none.
- A mining laser the player found is listed with the modules for sale and fitted for nothing, to one ship at a
  time and as its only laser; replaced or taken out it is the player's again, never sold, also after a load.
- It stays as worn as it comes out: on the next ship, off a ship that is sold and after a load. Mended on a
  ship, it is whole again.
- The Loadout screen's pick: a module on offer lights the slots it fits and goes to an empty one first; its
  plan has the bill and the ship after it. A module dragged from the store onto a lit slot is dropped there.
- A refitted ship comes back from a save as it was.

Launch: ltr Fitting/RefitTest
Logs "RefitTest: N checks passed, M failed"; exits with a failure when any failed.
]=]

local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local SaveGame = require("Core.Save.SaveGame")
local SaveArchetypes = require("Core.Save.SaveArchetypes")
local CoreComponents = require("Modules.Core.Components")
local Constructs = require("Modules.Constructs.Components")
local Docking = require("Modules.Docking.Components")
local Drones = require("Modules.Drones.Components")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")
local Fitting = require("Modules.Fitting")
local Physics = require("Modules.Physics.Components")
local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerMining = require("Modules.Player.Managers.PlayerMining")
local PlayerRefit = require("Modules.Player.Managers.PlayerRefit")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")
local HullClasses = require("Shared.Economy.HullClasses")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local Items = require("Shared.Registries.Items")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local LoadoutDrag = require("UI.HmGui.Views.Gameplay.Docked.LoadoutDrag")
local LoadoutPick = require("UI.HmGui.Views.Gameplay.Docked.LoadoutPick")
local LoadoutPlan = require("UI.HmGui.Views.Gameplay.Docked.LoadoutPlan")
local UndockWarning = require("UI.HmGui.Views.Gameplay.Docked.UndockWarning")

---@class RefitTest: Application
local RefitTest = Subclass("RefitTest", Application)

local ShipFit = Fitting.ShipFit
local SEED, HOLD, CREDITS, FUNDS = 5791, 100, 50000, 200000
local FOUND = { model = "found:test", name = "Orrin Dynamics Rockbiter", maker = "Orrin Dynamics",
    archetype = "Rockbiter", revision = 1, year = 60, price = 0, rangeM = 1200, rate = 2, burnS = 14, rechargeS = 5 }

-- What a battleship's owner can pick in place of what it is built with: the slot's type, the design, the number
-- of the ship it is for (`numbersOf`) and which way that goes; no number for a type that does nothing yet.
local BIG = {
    { "engine", "engine-xl-sprint", "boost", 1 }, { "maneuvering", "thrusters-xl-turn", "turning", 1 },
    { "shield", "shield-xl", "shield", 1 }, { "shield", "shield-xl-quick", "regen", 1 },
    { "capacitor", "capacitor-xl", "charge", 1 }, { "capacitor", "capacitor-xl-quick", "recharge", 1 },
    { "sensor", "sensor-xl", "sensitivity", 1 }, { "sensor", "sensor-xl-keen", "sensitivity", 1 },
    { "computer", "computer-xl", "scanTime", -1 }, { "computer", "computer-xl-quick", "scanTime", -1 },
    { "cargo", "cargo-xl-light", "hold", 1 }, { "cargo", "cargo-xl", "hold", 1 },
    { "dronebay", "dronebay-xl", "drones", 1 }, { "dronebay", "dronebay-xl-quick", "rebuildS", -1 },
    { "free", "mining-m", "ore", 1 }, { "free", "mining-l", "ore", 1 },
    { "heatsink", "heatsink-xl", "cooling", 1 }, { "heatsink", "heatsink-xl-quick", "recharge", 1 },
    { "armor", "armor-xl", "armor", 1 }, { "repair", "repair-xl" }, { "comms", "comms-xl", "comms", 1 },
}

-- The running game's test ships, by kind.
local ships = {}

local function slotsOf(ship) return ship:get(Fitting.Components.Slots) end

local function designOf(id) return Fitting.FittingData.get().designs[id] end

---A ship of a kind as it is built, but with its free slot empty: a small working ship has its relay there.
local function build(kindName)
    local kind, hull = ShipKinds[kindName], HullClasses:sizeOf(kindName)
    local ship = ShipGenerator:create(SEED, Enums.ShipType.Fighter, {
        generation = HullStyles.generationOf(HullStyles.forFactionType(nil), kind.style or kindName), hull = hull,
        scale = Config.game.shipHulls.scale[hull], position = Position(0, 0, 0), loadout = kindName,
        flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"],
    })
    for _, slot in ipairs(slotsOf(ship):getSlots()) do
        if slot.type == "free" then ShipFit.unfit(ship, slot.id) end
    end
    ship:get(Economy.Inventory):setCapacity(HOLD)
    ships[kindName] = ship
    return ship
end

SaveArchetypes.define("refitTestShip", {
    version = 1,
    save = function(entity)
        for kindName, ship in pairs(ships) do
            if ship.id == entity.id then return { kind = kindName } end
        end
    end,
    build = function(recipe) return build(recipe.kind) end,
})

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

---What a ship is and has through its modules, as text to compare.
local function stateOf(ship)
    local defense, inventory = ship:get(Constructs.Defense), ship:get(Economy.Inventory)
    local laser, flight = ship:get(Economy.MiningLaser), Constructs.FlightProfile.ProfileOf(ship)
    local modules = {}
    for _, slot in ipairs(slotsOf(ship):getSlots()) do
        local module = slotsOf(ship):getModule(slot.id)
        modules[#modules + 1] = module and string.format("%s %g", module.blueprint, module.health.current) or "-"
    end
    return string.format("shield %.17g/%.17g, armor %.17g/%.17g, hold %.17g, lasers %s, speed %.17g, turn %.17g, "
        .. "%.17g kg, %s",
        defense:getCurrentShield(), defense:getMaxShield(), defense:getArmor(), defense:getMaxArmor(),
        inventory:getCapacity(),
        laser and laser:getCount() .. " " .. laser:getModel() or "none", flight.maxSpeed, flight.pilotTurnRate,
        flight.mass, table.concat(modules, ", "))
end

---The numbers of an armed ship its modules move.
---@param ship Entity
---@return table<string, number>
local function numbersOf(ship)
    local flight, defense = Constructs.FlightProfile.ProfileOf(ship), ship:get(Constructs.Defense)
    local stats, dials = slotsOf(ship):getStats(), ShipFit.sensorDials(ship)
    local bay, laser = ship:get(Drones.DroneBay), ship:get(Economy.MiningLaser)
    return {
        mass = flight.mass, boost = flight.boostGain, turning = flight.torqueYaw, speed = flight.maxSpeed,
        shield = defense:getMaxShield(), regen = defense:getShieldRegen(), armor = defense:getMaxArmor(),
        charge = stats.charge, recharge = stats.recharge, sensitivity = dials.sensitivity, scanTime = dials.scanTime,
        cooling = stats.cooling,
        hold = ship:get(Economy.Inventory):getCapacity(), drones = bay.capacity, rebuildS = bay.rebuildS,
        comms = stats.comms,
        ore = laser and laser:getRate() * laser:getCount() or 0,
    }
end

---Puts the ship in a port of the station, as `DockingSystem` leaves it there.
local function dock(ship, station)
    ship:add(Docking.Docking(station.id, 1))
    ship:get(Docking.Docking):setPhase(Enums.DockingPhase.Docked)
end

local function makeStation(name)
    local station = Entity.Create(name, CoreComponents.Seed(1), CoreComponents.Health(100))
    station:add(Constructs.SpaceStation())
    station:add(Economy.Marketplace())
    station:add(Economy.Inventory(1e6))
    station:add(Economy.PlayerBankAccount())
    station:get(Economy.PlayerBankAccount):setAccountBalance(FUNDS)
    return station
end

function RefitTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("RefitTest: FAILED: " .. what, ...)
    end
    return ok
end

---A new game: the player in a ship of a kind, docked at a station with an empty market.
---@return Entity ship
function RefitTest:beginWorld(kindName)
    Registry:clear()
    LaserDesigns.clear()
    ships = {}
    SaveGame.begin()
    Cache.clear()
    local ship = build(kindName)
    SaveArchetypes.mark(ship, "refitTestShip")
    PlayerManager:begin(ship, { credits = CREDITS, holdCapacity = HOLD })
    self.station = makeStation("Outfitter")
    dock(ship, self.station)
    return ship
end

function RefitTest:refit(ship, id, designId)
    return PlayerRefit.refit(self.station, ship, id, designId and designOf(designId))
end

---The player's credits and the station's.
function RefitTest:money() return PlayerManager:credits(), AccountManager:balanceOf(self.station) end

---Both sides moved by `net`, from the player to the station.
function RefitTest:paid(mine, theirs, net)
    local credits, funds = self:money()
    return credits == mine - net and funds == theirs + net
end

---A change that isn't made: a reason is told, and the ship and the credits are as they were.
function RefitTest:refused(ship, id, designId, reason, what)
    local before, mine, theirs = stateOf(ship), self:money()
    local ok, why = self:refit(ship, id, designId)
    self:check(not ok and why ~= nil and why:find(reason, 1, true) ~= nil, "%s: refused ('%s')", what, tostring(why))
    self:check(stateOf(ship) == before and self:paid(mine, theirs, 0), "%s: nothing changes", what)
end

function RefitTest:checkStore()
    self:beginWorld("Hauler")
    local price, count = {}, 0
    for _, offer in ipairs(PlayerRefit.offers(self.station)) do
        price[offer.design.id], count = offer.price, count + 1
    end
    self:check(count == #Fitting.ModuleDesigns.list() - 1 and price["capacitor-sm-drone"] == nil,
        "the store sells every design but the drone's (%d)", count)
    local priced = true
    for _, amount in pairs(price) do priced = priced and amount > 0 end
    self:check(priced, "each at a price")
    self:check(price["shield-sm"] < price["shield-m"] and price["shield-m"] < price["shield-l"],
        "a bigger shield costs more (%d, %d, %d)", price["shield-sm"], price["shield-m"], price["shield-l"])
    local factor = designOf("shield-l-light").priceFactor
    self:check(factor < 1 and math.abs(price["shield-l-light"] - price["shield-l"] * factor) <= 1,
        "one that holds less costs less (%d of %d)", price["shield-l-light"], price["shield-l"])
end

function RefitTest:checkBuy()
    local ship = self:beginWorld("Hauler")
    local free, mine, theirs = slotOf(ship, "free"), self:money()
    local mass, was = Constructs.FlightProfile.ProfileOf(ship).mass, slotsOf(ship):getStats().hold
    local quote = PlayerRefit.quote(self.station, ship, free, designOf("cargo-sm"))
    self:check(quote.old == nil and quote.refund == 0 and quote.net == quote.price and quote.price > 0,
        "an empty slot's module costs its price")
    local ok, why = self:refit(ship, free, "cargo-sm")
    self:check(ok, "a cargo pod is bought for the free slot (%s)", tostring(why))
    self:check(self:paid(mine, theirs, quote.price), "its price is paid to the station")
    local module = moduleIn(ship, "free")
    self:check(module ~= nil and module.blueprint == "cargo-sm", "it is in the slot")
    local more = slotsOf(ship):getStats().hold - was
    self:check(more > 0 and ship:get(Economy.Inventory):getCapacity() == HOLD + more, "the hold is bigger by %g", more)
    self:check(Constructs.FlightProfile.ProfileOf(ship).mass > mass, "and the ship heavier")
end

function RefitTest:checkReplace()
    local ship = self:beginWorld("Frigate")
    local id, mine, theirs = slotOf(ship, "shield"), self:money()
    local new = PlayerRefit.quote(self.station, ship, id, designOf("shield-sm"))
    self:check(new.old ~= nil and new.old.blueprint == "shield-m" and new.refund > 0
        and new.net == new.price - new.refund, "a replacement's bill has the old module's worth in it")
    local cost
    for _, offer in ipairs(PlayerRefit.offers(self.station)) do
        if offer.design.id == "shield-m" then cost = offer.price end
    end
    self:check(new.refund == math.floor(cost * PlayerRefit.WORTH),
        "a whole one sells for its share of its price (%d of %d)", new.refund, cost)
    ShipFit.setHealth(ship, id, moduleIn(ship, "shield").health.max / 2)
    local worn = PlayerRefit.quote(self.station, ship, id, designOf("shield-sm"))
    self:check(math.abs(worn.refund - new.refund / 2) <= 1, "one at half its health for half that (%d)", worn.refund)
    self:check(self:refit(ship, id, "shield-m") and moduleIn(ship, "shield").health.current
        == moduleIn(ship, "shield").health.max, "a damaged module makes way for a new one of its own design")
    self:check(self:paid(mine, theirs, cost - worn.refund), "for its price less the old one's worth")
    mine, theirs = self:money()
    self:check(self:refit(ship, id, "shield-sm"), "a smaller shield goes into the slot")
    self:check(self:paid(mine, theirs, new.net), "and the difference is paid back (%d)", new.net)
    self:check(ship:get(Constructs.Defense):getMaxShield() == designOf("shield-sm").stats.maxShield,
        "the ship has the smaller one's shield (%g)", ship:get(Constructs.Defense):getMaxShield())
    ShipFit.setHealth(ship, slotOf(ship, "sensor"), 0)
    mine, theirs = self:money()
    self:check(self:refit(ship, slotOf(ship, "sensor"), nil) and self:paid(mine, theirs, 0),
        "a broken module brings nothing")
end

function RefitTest:checkTakeOut()
    local ship = self:beginWorld("Frigate")
    local id, mine, theirs = slotOf(ship, "shield"), self:money()
    local worth = PlayerRefit.worthOf(self.station, moduleIn(ship, "shield"))
    self:check(self:refit(ship, id, nil) and moduleIn(ship, "shield") == nil, "the shield is taken out")
    self:check(worth > 0 and self:paid(mine, theirs, -worth), "and sold to the station (%d)", worth)
    self:check(ship:get(Constructs.Defense):getMaxShield() == 0, "the ship has no shield without it")
    self:check(PlayerRefit.quote(self.station, ship, id, nil) == nil and not self:refit(ship, id, nil),
        "an empty slot has nothing to take out")

    local miner = self:beginWorld("Miner")
    local laser = PlayerRefit.worthOf(self.station, moduleIn(miner, "mining"))
    local best = PlayerRefit.bestSlot(miner, designOf("mining-sm-mk2"))
    self:check(best ~= nil and best.id == slotOf(miner, "mining"), "a better laser goes in place of the old one")
    self:check(self:refit(miner, slotOf(miner, "mining"), "mining-sm-mk2")
        and miner:get(Economy.MiningLaser):getModel() == "MkII", "a mining laser is an ordinary module of the store")
    local credits = PlayerManager:credits()
    local mk2 = Economy.MiningLaser.modelOf("MkII").price
    self:check(credits == CREDITS - mk2 + laser, "at its own price, less the old one's worth (%d)", CREDITS - credits)
    self:check(self:refit(miner, slotOf(miner, "mining"), nil) and miner:get(Economy.MiningLaser) == nil,
        "the mining laser is sold")
    self:check(PlayerMining:laserOf(miner) == nil, "and none is lent in its place")
    local hauler = self:beginWorld("Hauler")
    self:check(PlayerMining:laserOf(hauler) ~= nil, "a ship built without a laser is still lent one")
end

function RefitTest:checkRefusals()
    local ship = self:beginWorld("Hauler")
    local free, cargo = slotOf(ship, "free"), slotOf(ship, "cargo")
    self:refused(ship, cargo, "shield-sm", "fit", "a shield in a cargo slot")
    self:refused(ship, cargo, "cargo-l", "fit", "a pod too big for its slot")
    self:refused(ship, cargo, moduleIn(ship, "cargo").blueprint, "already", "the module the slot has")
    self:refused(ship, "internal.99", "cargo-sm", "nothing", "a slot the ship lacks")
    local mine, theirs = AccountManager:accountOf(PlayerManager:getPlayer()), AccountManager:accountOf(self.station)
    mine:setAccountBalance(10)
    self:refused(ship, free, "cargo-sm", "credits", "a player who can't pay")
    mine:setAccountBalance(CREDITS)
    theirs:setAccountBalance(10)
    self:refused(ship, cargo, nil, "station", "a station that can't pay")
    theirs:setAccountBalance(FUNDS)
    local hold, steel = ship:get(Economy.Inventory), Items.RefinedMaterials.Steel.id
    InventoryManager:add(hold, steel, InventoryManager:getRoomFor(hold, steel))
    self:refused(ship, cargo, nil, "cargo", "a hold too small for what it carries")
    self:check(self:refit(ship, free, "cargo-sm"), "a full hold still takes one more pod")

    ship:get(Docking.Docking):setPhase(Enums.DockingPhase.Approaching)
    self:refused(ship, free, "sensor-sm", "Dock", "a ship on its way in")
    ship:remove(Docking.Docking)
    self:refused(ship, free, "sensor-sm", "Dock", "a ship that isn't docked")
    dock(ship, makeStation("Elsewhere"))
    self:refused(ship, free, "sensor-sm", "Dock", "a ship docked at another station")
    local other = build("Miner")
    dock(other, self.station)
    self:refused(other, slotOf(other, "free"), "cargo-sm", "yours", "a ship of nobody's")
end

---The change worked out before it is made is what it comes to, and working it out changes nothing.
function RefitTest:checkTrial()
    local ship = self:beginWorld("Frigate")
    self:check(ShipFit.switch(ship, slotOf(ship, "dronebay"), false), "the drone bay is switched off")
    local before = stateOf(ship)
    -- The last two leave the ship short of power, and without any.
    for _, change in ipairs({ { "shield", "shield-sm" }, { "armor", "armor-m-light" }, { "free", "cargo-m" },
        { "engine", "engine-sm" }, { "sensor", nil }, { "capacitor", "capacitor-sm" },
        { "reactor", "reactor-sm" }, { "reactor", nil } }) do
        local id, design = slotOf(ship, change[1]), change[2] and designOf(change[2])
        local module = design and Fitting.ShipModule.create(design) or nil
        local trial = ShipFit.try(ship, id, module)
        local tried = PlayerShipInfo:tried(PlayerShipInfo:summary(ship), trial)
        self:check(stateOf(ship) == before, "trying a change of the %s leaves the ship as it is", change[1])
        self:check(self:refit(ship, id, change[2]), "the change of the %s is made", change[1])
        local stats, profile = slotsOf(ship):getStats(), Constructs.FlightProfile.ProfileOf(ship)
        self:check(stats.maxShield == trial.stats.maxShield and stats.maxArmor == trial.stats.maxArmor
            and stats.hold == trial.stats.hold
            and stats.charge == trial.stats.charge and profile.mass == trial.profile.mass
            and profile.maxSpeed == trial.profile.maxSpeed, "and comes to what was worked out")
        self:check(not stats.droneBay.on and not trial.stats.droneBay.on, "with the drone bay still off")
        local s = PlayerShipInfo:summary(ship)
        self:check(math.abs(s.mass - tried.mass) < 1e-6 and s.maxSpeed == tried.maxSpeed
            and math.abs(s.acceleration - tried.acceleration) < 1e-6 and s.power.output == tried.power.output
            and s.power.full == tried.power.full, "as the screen reads it (%g kg, %g)", tried.mass, s.mass)
        before = stateOf(ship)
    end
end

---A frigate's plate: sold whole and shot up, swapped and taken out.
function RefitTest:checkPlates()
    local ship = self:beginWorld("Frigate")
    local id, defense, health = slotOf(ship, "armor"), ship:get(Constructs.Defense), ship:get(CoreComponents.Health)
    local most, hull = defense:getMaxArmor(), health and health:getCurrentHealth()
    local function refund() return PlayerRefit.quote(self.station, ship, id, designOf("armor-m-light")).refund end
    local whole = refund()
    self:check(most == designOf("armor-m").stats.armor and defense:getArmor() == most,
        "a frigate has its plate's armor")
    self:check(whole == PlayerRefit.worthOf(self.station, moduleIn(ship, "armor")), "whole, it sells as any module")
    defense:setCurrentArmor(0.4 * most)
    self:check(math.abs(refund() - 0.4 * whole) <= 1, "shot up, for what is left of it (%d of %d)", refund(), whole)
    local mine, theirs = self:money()
    local net = PlayerRefit.quote(self.station, ship, id, designOf("armor-m-light")).net
    local light = designOf("armor-m-light").stats.armor
    self:check(self:refit(ship, id, "armor-m-light") and self:paid(mine, theirs, net), "a lighter one goes in")
    self:check(defense:getArmor() == light and defense:getMaxArmor() == light, "the ship has its armor (%g of %g)",
        defense:getArmor(), defense:getMaxArmor())
    defense:setCurrentArmor(0)
    self:check(refund() == 0, "with none left it brings nothing")
    self:check(self:refit(ship, id, nil) and defense:getMaxArmor() == 0 and defense:getArmor() == 0,
        "taken out, the ship has none")
    self:check((health and health:getCurrentHealth()) == hull, "and its hull is as it was")
    self:check(self:refit(ship, id, "armor-m") and defense:getArmor() == most,
        "a plate bought for the empty slot is whole")
end

---A free slot takes a plate or a shield only on a ship without a slot of its own for it.
function RefitTest:checkFreeSlot()
    local function answers(kindName, designId)
        local ship = self:beginWorld(kindName)
        for _, owner in ipairs({ PlayerManager:getPlayer(), self.station }) do
            AccountManager:accountOf(owner):setAccountBalance(1e7)
        end
        local free = slotOf(ship, "free")
        local ok, why = self:refit(ship, free, designId)
        return ship, ok, why, slotsOf(ship):getModule(free)
    end
    for _, case in ipairs({ { "Battleship", "armor-xl", "armor" }, { "Battleship", "shield-xl", "shield" },
        { "Bomber", "shield-sm", "shield" }, { "Hauler", "shield-sm", "shield" } }) do
        local kindName, designId, own = case[1], case[2], case[3]
        local ship, ok, why, module = answers(kindName, designId)
        self:check(not ok and module == nil and why == "It goes in the ship's own " .. own .. " slot",
            "a %s's free slot refuses a %s (%s)", kindName, designId, tostring(why))
        local slots = PlayerRefit.slotsFor(ship, designOf(designId))
        self:check(#slots == 1 and slots[1].type == own, "which fits its own slot only (%d)", #slots)
        self:check(not ShipFit.fit(ship, slotOf(ship, "free"), PlayerRefit.moduleOf(designOf(designId))),
            "nor is it fitted without paying")
    end
    for _, case in ipairs({ { "Fighter", "armor-sm" }, { "Fighter", "shield-sm" }, { "Bomber", "armor-sm" },
        { "Hauler", "armor-sm" } }) do
        local ship, ok, why, module = answers(case[1], case[2])
        local defense = ship:get(Constructs.Defense)
        self:check(ok and module ~= nil and module.blueprint == case[2], "a %s's free slot takes a %s (%s)", case[1],
            case[2], tostring(why))
        self:check(case[2] ~= "armor-sm" or defense:getArmor() == designOf("armor-sm").stats.armor,
            "and it has its armor (%g)", defense:getArmor())
    end
end

---Each of the medium shields in turn, bought and then taken out again: every one brings the same share of what it
---cost, by what its own design does.
function RefitTest:checkSellBack()
    local ship = self:beginWorld("Frigate")
    local id, paid = slotOf(ship, "shield"), {}
    self:check(self:refit(ship, id, nil), "the shield is taken out")
    for _, designId in ipairs({ "shield-m", "shield-m-light", "shield-m-freight" }) do
        local mine, theirs = self:money()
        self:check(self:refit(ship, id, designId), "%s is bought", designId)
        local cost = mine - PlayerManager:credits()
        self:check(cost > 0 and self:paid(mine, theirs, cost), "for its price (%d)", cost)
        self:check(self:refit(ship, id, nil), "and sold again")
        local worth = math.floor(cost * PlayerRefit.WORTH)
        self:check(self:paid(mine, theirs, cost - worth), "for its share of that (%d)", worth)
        paid[designId] = cost
    end
    self:check(paid["shield-m-light"] < paid["shield-m-freight"] and paid["shield-m-freight"] < paid["shield-m"],
        "the weaker, the cheaper (%d, %d, %d)", paid["shield-m-light"], paid["shield-m-freight"], paid["shield-m"])
end

---The largest modules, on a battleship.
function RefitTest:checkBigShip()
    local ship = self:beginWorld("Battleship")
    for _, owner in ipairs({ PlayerManager:getPlayer(), self.station }) do
        AccountManager:accountOf(owner):setAccountBalance(1e7)
    end
    for _, change in ipairs(BIG) do
        local slotType, designId, number, way = change[1], change[2], change[3], change[4]
        local id, design = slotOf(ship, slotType), designOf(designId)
        local old, was = slotsOf(ship):getModule(id), numbersOf(ship)
        local ok, why = self:refit(ship, id, designId)
        local now = numbersOf(ship)
        self:check(ok, "a battleship is refitted with %s (%s)", designId, tostring(why))
        self:check(math.abs(now.mass - was.mass - design.mass + (old and old.mass or 0)) < 1e-6 * now.mass,
            "%s weighs %g kg: %g, then %g", designId, design.mass, was.mass, now.mass)
        if number then
            self:check((now[number] - was[number]) * way > 0, "%s moves its %s from %g to %g", designId, number,
                was[number], now[number])
        else
            now.mass = was.mass
            self:check(DeepEquals(now, was), "%s changes nothing but its mass yet", designId)
        end
    end
    local power = PlayerShipInfo:summary(ship).power
    self:check(power.full <= power.output, "its reactor feeds them all (%g of %g MW)", power.full, power.output)
    self:check(self:refit(ship, slotOf(ship, "reactor"), "reactor-xl-light"), "a lighter reactor goes in")
    power = PlayerShipInfo:summary(ship).power
    self:check(power.full > power.output, "which doesn't (%g of %g MW)", power.full, power.output)
end

---Another ship of the player's, with its captain, docked at the station too.
---@param kindName string
---@return Entity ship
function RefitTest:addShip(kindName)
    local ship = build(kindName)
    ship:add(Economy.Ownership(PlayerManager:getPlayer().id))
    local captain = PeopleManager:man(ship, { roles = { "Captain" }, rng = RNG.Create(SEED) })
    captain:add(Economy.EconomyAgent(kindName))
    dock(ship, self.station)
    return ship
end

---A ship of the player's fleet, asleep in its port: it lacks its controls and its gravity well there.
function RefitTest:checkFleetShip()
    self:beginWorld("Hauler")
    local ship = self:addShip("Frigate")
    local mine, theirs = self:money()
    local quote = PlayerRefit.quote(self.station, ship, slotOf(ship, "engine"), designOf("engine-sm"))
    local speed = Constructs.FlightProfile.ProfileOf(ship).maxSpeed
    for _, kind in ipairs({ Constructs.ControlInput, Physics.GravityWell }) do
        if ship:get(kind) then ship:remove(kind) end
    end
    local ok, why = self:refit(ship, slotOf(ship, "engine"), "engine-sm")
    self:check(ok, "the player's other ship docked here is refitted (%s)", tostring(why))
    self:check(self:paid(mine, theirs, quote.net), "and the player pays")
    self:check(Constructs.FlightProfile.ProfileOf(ship).maxSpeed ~= speed
        and moduleIn(PlayerManager:getShip(), "engine").blueprint ~= "engine-sm", "that ship alone flies otherwise")
end

---The warning beside Undock says what is missing (nil: there is none), and the ship's real share of its speed.
function RefitTest:warns(ship, title, what)
    local shown, rest = UndockWarning.words()
    local flight = ship:get(Constructs.FlightProfile)
    local left = string.format("%.0f%%", 100 * flight:getProfile().maxSpeed / flight:getClass().maxSpeed)
    self:check(shown == title and (not title or rest:find(left, 1, true) ~= nil), "%s: '%s, %s'", what, tostring(shown),
        tostring(rest))
end

---Takes the modules out of the slots of a type, one by one.
---@param each fun(left: integer)|nil Called after each, with how many are left
function RefitTest:takeOutAll(ship, slotType, each)
    local filled = {}
    for _, slot in ipairs(slotsOf(ship):getSlots()) do
        if slot.type == slotType and slotsOf(ship):getModule(slot.id) then filled[#filled + 1] = slot.id end
    end
    for n, id in ipairs(filled) do
        self:check(self:refit(ship, id, nil), "%s is taken out", id)
        if each then each(#filled - n) end
    end
end

function RefitTest:checkUndockWarning()
    local ship = self:beginWorld("Frigate")
    local engine, reactor = moduleIn(ship, "engine").blueprint, moduleIn(ship, "reactor").blueprint
    self:warns(ship, nil, "a ship as built has no warning beside Undock")
    self:takeOutAll(ship, "engine", function(left)
        self:warns(ship, left == 0 and "No engines" or nil, "with " .. left .. " engines left")
    end)
    self:check(self:refit(ship, slotOf(ship, "engine"), engine), "an engine is fitted again")
    self:warns(ship, nil, "one engine is enough")
    ShipFit.setHealth(ship, slotOf(ship, "engine"), 0)
    self:warns(ship, "No engines", "the only one broken")
    ShipFit.setHealth(ship, slotOf(ship, "engine"), 1)
    self:warns(ship, nil, "and working again")

    self:takeOutAll(ship, "reactor")
    self:warns(ship, "No reactor", "without a reactor")
    local stats, profile = slotsOf(ship):getStats(), Constructs.FlightProfile.ProfileOf(ship)
    self:check(stats.maxShield == 0 and stats.charge == 0 and stats.thrust == 0 and profile.maxSpeed > 0,
        "nothing has power then, and the ship still moves")
    self:takeOutAll(ship, "engine")
    self:warns(ship, "No reactor", "with neither, the reactor comes first")
    self:check(self:refit(ship, slotOf(ship, "reactor"), reactor), "a reactor is fitted again")
    self:warns(ship, "No engines", "then the engines")
    self:check(self:refit(ship, slotOf(ship, "engine"), engine), "and an engine")
    self:warns(ship, nil, "the warning goes")

    local other = build("Miner")
    ShipFit.unfit(other, slotOf(other, "reactor"))
    self:check(ShipFit.lacksToFly(other) == "reactor", "another ship here has no reactor")
    self:warns(ship, nil, "the ship flown gives no warning for it")
end

---Fits a ship of the player's with the laser found, as its offer in the store does.
function RefitTest:fitFound(ship, id)
    return PlayerRefit.refit(self.station, ship, id, PlayerRefit.designOf(FOUND.model))
end

---A laser the player found: free, theirs all along, and on one ship at a time.
function RefitTest:checkFoundLaser()
    local ship = self:beginWorld("Miner")
    local other, large = self:addShip("Hauler"), self:addShip("IndustryShip")
    LaserDesigns.add(FOUND)
    local laser, id, spare = LaserDesigns.get(FOUND.model), slotOf(ship, "mining"), slotOf(other, "free")
    local offer = PlayerRefit.offers(self.station)[1]
    self:check(offer.found == laser and offer.price == 0 and offer.design.year == 60
        and PlayerRefit.keyOf(offer.design) == FOUND.model, "the store lists the laser found, as the player's")
    self:check(PlayerRefit.bestSlot(ship, offer.design).id == id, "it would go in place of the ship's laser")

    local first, mine, theirs = PlayerRefit.worthOf(self.station, moduleIn(ship, "mining")), self:money()
    self:check(self:fitFound(ship, id) and laser.state == "fitted" and self:paid(mine, theirs, -first),
        "it is fitted for nothing, and the old laser sold (%d)", first)
    self:check(moduleIn(ship, "mining").archetype == "Rockbiter" and ship:get(Economy.MiningLaser):getStats() == laser,
        "and the ship mines with it")
    local ok, why = self:fitFound(other, spare)
    self:check(not ok and why:find("in use", 1, true) ~= nil and moduleIn(other, "free") == nil,
        "it can't be on another ship too (%s)", tostring(why))
    self:refused(ship, slotOf(ship, "free"), "mining-sm-mk2", "only one", "a second laser beside the one found")

    mine, theirs = self:money()
    local quote = PlayerRefit.quote(self.station, ship, id, designOf("mining-sm"))
    self:check(quote.keeps and quote.refund == 0 and quote.net == quote.price, "nothing is paid for it")
    self:check(self:refit(ship, id, "mining-sm") and laser.state == "stored" and self:paid(mine, theirs, quote.price),
        "replaced, it is the player's again")
    mine, theirs = self:money()
    self:check(self:fitFound(other, spare) and laser.state == "fitted" and self:refit(other, spare, nil)
        and laser.state == "stored" and self:paid(mine, theirs, 0), "as when it is taken out of another ship")
    ok, why = self:fitFound(large, slotOf(large, "mining"))
    self:check(not ok and why:find("only one", 1, true) ~= nil and laser.state == "stored",
        "a ship with several lasers doesn't take it (%s)", tostring(why))
end

---The laser found on a ship comes back from a save, and is still the player's when it is taken out.
function RefitTest:checkFoundSave()
    local ship = self:beginWorld("Miner")
    LaserDesigns.add(FOUND)
    self:check(self:fitFound(ship, slotOf(ship, "mining")), "a miner gets the laser found")
    if not self:reload("found") then return end
    local laser = LaserDesigns.get(FOUND.model)
    self:check(laser ~= nil and laser.state == "fitted" and moduleIn(ships.Miner, "mining").year == 60
        and ships.Miner:get(Economy.MiningLaser):getModel() == FOUND.model, "it is on the ship after a load")
    ShipFit.setHealth(ships.Miner, slotOf(ships.Miner, "mining"), 1)
    local quote = PlayerRefit.quote(self.station, ships.Miner, slotOf(ships.Miner, "mining"), nil)
    self:check(quote.keeps and quote.net == 0, "damaged too, it isn't for sale")
end

---The laser found keeps its wear off the ship too: neither another ship, a sale nor a load makes it whole.
function RefitTest:checkFoundWear()
    local ship = self:beginWorld("Miner")
    local other = self:addShip("Hauler")
    local id, spare = slotOf(ship, "mining"), slotOf(other, "free")
    LaserDesigns.add(FOUND)
    local laser = LaserDesigns.get(FOUND.model)
    local function condition(on, slotType) return Fitting.ShipModule.condition(moduleIn(on, slotType)) end
    self:check(self:fitFound(ship, id) and condition(ship, "mining") == 1, "a laser just found is whole")
    ShipFit.setHealth(ship, id, moduleIn(ship, "mining").health.max * 0.4)
    self:check(self:refit(ship, id, nil) and laser.state == "stored" and math.abs(laser.condition - 0.4) < 1e-6,
        "damaged and taken out, it has the health it had (%s)", tostring(laser.condition))
    self:check(self:fitFound(other, spare) and math.abs(condition(other, "free") - 0.4) < 1e-6
        and laser.condition == nil, "and on another ship too (%g)", condition(other, "free"))
    ShipFit.setHealth(other, spare, 0)
    -- As when the ship is sold.
    LaserDesigns.takeOff(other)
    self:check(laser.state == "stored" and laser.condition == 0, "broken, it comes off a ship that is sold broken")
    if not self:reload("foundWear") then return end
    ship, laser = ships.Miner, LaserDesigns.get(FOUND.model)
    self:check(laser.state == "stored" and laser.condition == 0, "and is so after a load")
    -- A ship loads undocked, and the station isn't in the save.
    self.station = makeStation("Outfitter")
    dock(ship, self.station)
    local ok, why = self:fitFound(ship, id)
    self:check(ok and condition(ship, "mining") == 0 and ship:get(Economy.MiningLaser) == nil,
        "fitted again, it doesn't mine (%s)", tostring(why))
    ShipFit.repairModules(ship, 1)
    ok, why = self:refit(ship, id, nil)
    self:check(ok and laser.state == "stored" and laser.condition == nil,
        "mended on the ship, it comes out whole (%s)", tostring(why))
end

---The Loadout screen's pick and what it would come to, without the screen.
function RefitTest:checkPick()
    local ship = self:beginWorld("Hauler")
    local state, free, pod = {}, slotOf(ship, "free"), slotOf(ship, "cargo")
    local function plan()
        Cache.clear()
        return LoadoutPlan.of(self.station, ship, PlayerShipInfo:summary(ship), state)
    end
    LoadoutPick.slot(state, slotOf(ship, "sensor"))
    self:check(state.fitsOf == state.selected and plan().after == nil and plan().quote.refund > 0,
        "a slot picked: the store lists what fits it, and its module has a worth")
    LoadoutPick.offer(state, ship, designOf("cargo-sm"))
    self:check(state.selected == free and state.lit[free] and state.lit[pod] and not state.lit[slotOf(ship, "sensor")],
        "a pod on offer lights the slots it fits, and goes to the empty one")
    local p = plan()
    self:check(p.quote.net == p.price and p.why == nil and p.after.mass > PlayerShipInfo:summary(ship).mass,
        "its plan has the bill and the heavier ship")
    local grows = false
    for _, change in ipairs(p.changes) do grows = grows or change.label == "Hold" and change.better end
    self:check(grows, "and the bigger hold among the changes")
    LoadoutPick.slot(state, pod)
    self:check(state.offer == "cargo-sm" and plan().why ~= nil, "another lit slot keeps the offer")
    LoadoutPick.slot(state, slotOf(ship, "engine"))
    self:check(state.offer == nil and state.lit == nil, "a slot it doesn't fit drops it")
    LoadoutPick.offer(state, ship, designOf("dronebay-l"))
    p = plan()
    self:check(next(state.lit) == nil and p.quote == nil and p.why ~= nil and p.price > 0,
        "a module that fits no slot has a price and a reason")
    LoadoutPick.clear(state)
    state.selected, state.takeOut = pod, true
    p = plan()
    self:check(p.design == nil and p.quote.net < 0 and p.after.mass < PlayerShipInfo:summary(ship).mass,
        "taking a module out shows the lighter ship and what is paid")
    LaserDesigns.add(FOUND)
    LoadoutPick.offer(state, ship, PlayerRefit.designOf(FOUND.model))
    p = plan()
    self:check(state.selected == free and p.yours and p.quote.net == 0 and p.why == nil
        and p.design.archetype == "Rockbiter", "a laser found is offered as itself, for nothing")
end

---A module dragged from the store, with a mouse of the test's own.
function RefitTest:checkDrag()
    local ship = self:beginWorld("Hauler")
    local design, pod, engine = designOf("cargo-sm"), slotOf(ship, "cargo"), slotOf(ship, "engine")
    local mouse, real = { x = 100, y = 100, down = true, up = false }, Input
    function mouse:position() return { x = self.x, y = self.y } end
    function mouse:isDown() return self.down end
    function mouse:isReleased() return self.up end
    Input = { mouse = function() return mouse end } ---@diagnostic disable-line: assign-type-mismatch
    ---Presses the module's row, moves the mouse over a slot (nil: none) and lets go there.
    local function drag(over, by)
        local state = {}
        mouse.x, mouse.down, mouse.up = 100, true, false
        LoadoutPick.offer(state, ship, design)
        LoadoutDrag.press({ design = design, price = 1 })
        LoadoutDrag.follow(state)
        mouse.x, state.hot = 100 + by, over
        LoadoutDrag.follow(state)
        local early = LoadoutDrag.drop(state)
        mouse.down, mouse.up = false, true
        LoadoutDrag.follow(state)
        return not early and LoadoutDrag.drop(state), state, LoadoutDrag.drop(state)
    end
    local ok, err = pcall(function()
        local dropped, state, again = drag(pod, 200)
        self:check(dropped and state.selected == pod, "a module dropped on a lit slot goes into that one")
        self:check(not again, "once")
        dropped, state = drag(engine, 200)
        self:check(not dropped and state.selected ~= engine, "dropped on a slot it doesn't fit, nothing is bought")
        self:check(not drag(nil, 200), "nor beside the ship")
        self:check(not drag(pod, 2), "a click doesn't drag")
    end)
    Input = real
    if not ok then error(err, 0) end
end

---Saves the game and loads it again.
---@return boolean back Whether the player's miner is there
function RefitTest:reload(name)
    local path = Config.paths.files .. "saves/test/" .. name .. SaveGame.EXTENSION
    SaveGame.save(path, { info = { name = name } })
    local save, err = SaveGame.read(path)
    if not self:check(save ~= nil, "the save reads: %s", tostring(err)) then return false end
    Registry:clear()
    LaserDesigns.clear()
    ships = {}
    SaveGame.begin()
    SaveGame.markGenerated()
    local ctx = SaveGame.restore(save)
    self:check(#ctx:reportLines() == 0, "the load has nothing to report (%s)", table.concat(ctx:reportLines(), "; "))
    return self:check(ships.Miner ~= nil, "the ship is back")
end

function RefitTest:checkSave()
    local ship = self:beginWorld("Miner")
    self:check(self:refit(ship, slotOf(ship, "free"), "cargo-sm") and self:refit(ship, slotOf(ship, "mining"), nil)
        and self:refit(ship, slotOf(ship, "sensor"), nil), "a miner is refitted")
    local before, credits = stateOf(ship), PlayerManager:credits()
    if not self:reload("refit") then return end
    self:check(stateOf(ships.Miner) == before, "with its modules: %s, not %s", stateOf(ships.Miner), before)
    self:check(PlayerManager:credits() == credits, "and the player's credits")
    self:check(PlayerMining:laserOf(ships.Miner) == nil, "the laser sold is still gone")
end

function RefitTest:onInit()
    self.passed, self.failed = 0, 0
    SaveGame.loadSchemas()
    for _, name in ipairs({ "checkStore", "checkBuy", "checkReplace", "checkTakeOut", "checkSellBack",
        "checkRefusals", "checkTrial", "checkPlates", "checkFreeSlot", "checkBigShip", "checkFleetShip",
        "checkUndockWarning", "checkFoundLaser", "checkPick", "checkDrag", "checkSave", "checkFoundSave",
        "checkFoundWear" }) do
        local ok, err = xpcall(function() self[name](self) end, debug.traceback)
        if not ok then self:check(false, "%s ran: %s", name, tostring(err)) end
    end
    PlayerManager:clear()
    Registry:clear()
    LaserDesigns.clear()
    SaveGame.begin()
    Log.Info("RefitTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return RefitTest
