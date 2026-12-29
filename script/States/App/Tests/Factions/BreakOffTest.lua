-- When captains break off and give up (`CombatTacticsSystem:isSpent`, `SurrenderSystem`): by what is left of a ship's
-- hull and armor together (`ShipFit.leftOf`), in the Battle testbed's scene:
-- - a whole warship of each kind takes damage until its captain, in the middle of every trait, would break off: the
--   same share of hull and armor for each doctrine, also as its plates wear and break on the way;
-- - its fear and what is asked of it go by the same share;
-- - a plate that breaks leaves a ship no better off, one taken out leaves the hull alone to count, and so does a
--   ship without plates;
-- - a corvette out of armor with a whole hull fights on; it breaks off, returns once its hull is patched well past
--   that, and doesn't break off again at once: for a plain captain and for the most timid there is.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/BreakOffTest

local BattleTestbed = require("States.App.Tests.Testbeds.Battle")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local CombatTacticsSystem = require("Modules.Factions.Systems.CombatTacticsSystem")
local SurrenderSystem = require("Modules.Factions.Systems.SurrenderSystem")
local FittingComponents = require("Modules.Fitting.Components")
local ShipFit = require("Modules.Fitting.ShipFit")
local People = require("Modules.People.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local DamageChain = require("Shared.Helpers.DamageChain")
local Items = require("Shared.Registries.Items")

---@class BreakOffTest: BattleTestbed
local BreakOffTest = Subclass("BreakOffTest", BattleTestbed)

local SEED = 20261229
-- Metres between two ships that have nothing to do with each other, and from a corvette to its target.
local APART_M, TARGET_M = 200000, 3000
-- The share of hull and armor a captain in the middle of every trait takes before breaking off, by ship.
local TAKES = { Corvette = 0.72, Frigate = 0.88, Destroyer = 0.88, Cruiser = 0.88, Battleship = 0.88,
    Dreadnought = 0.88 }
local KINDS = { "Corvette", "Frigate", "Destroyer", "Cruiser", "Battleship", "Dreadnought" }
-- One hit, as a share of what a ship's hull and armor take.
local HIT = 0.01
-- The captains that fly, and the shares of its hull at which each breaks off, is still out, and is back.
local CAPTAINS = {
    { name = "a plain captain", caution = 0.5, aggression = 0.5, morale = 0.6, spent = 0.36, out = 0.65, back = 0.69 },
    { name = "a timid captain", caution = 1, aggression = 0, morale = 0, spent = 0.58, out = 0.78, back = 0.81 },
}
-- What a captain's corvette is held at, for so many seconds, and whether it is out of the fight at the end of them.
local STAGES = {
    { hull = function() return 1 end, forS = 3, out = false, what = "fights on without armor, its hull whole" },
    { hull = function(like) return like.spent end, forS = 3, out = true, what = "breaks off" },
    { hull = function(like) return like.out end, forS = 3, out = true, what = "stays out while patched a little" },
    { hull = function(like) return like.back end, forS = 5, out = false, what = "is back once patched, and stays" },
}

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

local function near(a, b, slack) return math.abs(a - b) <= (slack or 1e-6) end

function BreakOffTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("BreakOffTest: ok - " .. what, ...)
    else
        self.failed = self.failed + 1
        Log.Warn("BreakOffTest: FAILED: " .. what, ...)
    end
end

---A ship `row` places from the middle, for one of the two sides.
---@param kind string
---@param side integer
---@param row integer
---@param asideM number|nil
---@return Entity
function BreakOffTest:spawn(kind, side, row, asideM)
    return SpawnerSystem:spawnAgent({ kind = kind, owner = self.leaders[side], economy = false, lead = false,
        position = Position(metres(asideM or 0), 0, metres(APART_M) * row) })
end

---Makes a ship's captain what `like` says, if it has one.
local function temper(ship, like)
    local commander = PeopleManager:commanderOf(ship)
    local person = commander and commander:get(People.Person)
    if not person then return end
    person:setTrait("caution", like.caution)
    person:setTrait("aggression", like.aggression)
    person:setMorale(like.morale)
end

---Sets what is left of a ship's hull (0 to 1) and armor, its shield down.
local function leave(ship, hull, armor)
    local health, defense = ship:get(CoreComponents.Health), ship:get(ConstructComponents.Defense)
    health:setCurrentHealth(health:getMaxHealth() * hull)
    defense:setCurrentShield(0)
    defense:setCurrentArmor(armor)
end

---The slots of a ship that have a plate.
---@return string[]
local function plateSlots(ship)
    local slots, ids = ship:get(FittingComponents.Slots), {}
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == "armor-plating" then ids[#ids + 1] = slot.id end
    end
    return ids
end

---Hits a ship until its captain would break off; the share of its hull and armor that took.
function BreakOffTest:wearDown(kind, ship)
    local health, defense = ship:get(CoreComponents.Health), ship:get(ConstructComponents.Defense)
    local all, taken = health:getMaxHealth() + defense:getMaxArmor(), 0
    local whole, hullPart = ShipFit.leftOf(ship)
    self:check(whole == 1 and near(hullPart, 0.75), "%s: whole at first, its hull %.2f of it", kind, hullPart)
    local fear = SurrenderSystem:fearOf(ship, self.victor)
    InventoryManager:add(ship:get(Economy.Inventory), Items.RawMaterials.IronOre.id, 1)
    while not CombatTacticsSystem:isSpent(ship) and taken < 1 do
        defense:setCurrentShield(0)
        DamageChain.deal(ship, all * HIT)
        -- At once, not a moment later: a plate worn by the hit holds less.
        ShipFit.refresh(ship)
        taken = taken + HIT
        if near(taken, 0.4) then
            local more = SurrenderSystem:fearOf(ship, self.victor) - fear
            self:check(near(more, 40, 0.01), "%s: 40%% down, its captain is %.1f points more afraid", kind, more)
            self:check(SurrenderSystem:termsFor(ship) == "cargo", "and is asked for its cargo")
        elseif near(taken, 0.71) then
            self:check(SurrenderSystem:termsFor(ship) == "ship", "%s: 71%% down, it is asked for itself", kind)
        end
    end
    self:check(near(taken, TAKES[kind], HIT + 1e-6), "%s: its captain breaks off %.0f%% down (%.0f%%)", kind,
        100 * taken, 100 * TAKES[kind])
end

---What a plate that breaks or comes out does to what is left of a ship.
function BreakOffTest:testPlates()
    local ship, bare = self:spawn("Dreadnought", 1, 20), self:spawn("Fighter", 1, 21)
    local ids = plateSlots(ship)
    leave(ship, 1, 0)
    local left = ShipFit.leftOf(ship)
    for _, id in ipairs(ids) do ShipFit.setHealth(ship, id, 0) end
    self:check(#ids == 2 and near(left, 0.75) and near(ShipFit.leftOf(ship), left),
        "its %d plates broken, a ship is no better off (%.2f, %.2f)", #ids, left, (ShipFit.leftOf(ship)))
    for _, id in ipairs(ids) do ShipFit.unfit(ship, id) end
    local without, hullPart = ShipFit.leftOf(ship)
    self:check(without == 1 and hullPart == 1, "with them out its hull is all there is (%.2f)", without)
    leave(bare, 0.4, 0)
    left, hullPart = ShipFit.leftOf(bare)
    self:check(near(left, 0.4) and hullPart == 1, "a ship without plates has what its hull has (%.2f)", left)
    leave(bare, 0, 0)
    self:check(ShipFit.leftOf(bare) == 0, "and a wreck nothing")
end

function BreakOffTest:onInit()
    self.passed, self.failed = 0, 0
    self:createScene()
    local teams = {}
    self.leaders = {}
    for i = 1, 2 do
        teams[i], self.leaders[i] = SpawnerSystem:spawnFaction({ type = Enums.FactionType.TradingGuild,
            seed = SEED + i, credits = 0 })
    end
    FactionManager:setBaseline(teams[1], teams[2], -1)
    FactionManager:setRelation(teams[1], teams[2], -1)

    -- Out of everyone's way, so that no odds count.
    self.victor = self:spawn("Fighter", 2, 30)
    for i, kind in ipairs(KINDS) do
        local ship = self:spawn(kind, 1, 10 + i)
        temper(ship, CAPTAINS[1])
        self:wearDown(kind, ship)
    end
    self:testPlates()

    self.flights = {}
    for i, captain in ipairs(CAPTAINS) do
        local ship, target = self:spawn("Corvette", 1, i), self:spawn("Hauler", 2, i, TARGET_M)
        temper(ship, captain)
        target:get(CoreComponents.Health):setMaxHealth(1e9)
        target:get(CoreComponents.Health):setCurrentHealth(1e9)
        ship:add(Factions.CombatAgent(Enums.CombatTask.Patrol, { Position(0, 0, metres(APART_M) * i) }))
        ship:get(Factions.CombatAgent).forcedTarget = target.id
        self.flights[i] = { ship = ship, captain = captain, changes = 0 }
    end
    self.stage, self.stageAt = 1, 0

    -- What the Battle testbed's own fleets would be: none.
    self.sides, self.twinSides, self.hits, self.damage = {}, {}, 0, 0
    self.simTime, self.logClock, self.frames = 0, 0, 0
    self.realClock, self.lastLogReal = TimeStamp.Now(), 0
    self:createCamera()
    self.followed = self.flights[1].ship
    self.camera:setTarget(self.followed)
end

---Holds each corvette at the stage's hull, and counts how often it broke off or returned.
---@param stage table
function BreakOffTest:hold(stage)
    for _, flight in ipairs(self.flights) do
        leave(flight.ship, stage.hull(flight.captain), 0)
        local tactics = flight.ship:get(Factions.CombatTactics)
        local out = tactics ~= nil and tactics.brokeOff == true
        if out ~= (flight.out == true) then flight.changes = flight.changes + 1 end
        flight.out, flight.maneuver = out, tactics and tactics:getManeuver()
    end
end

function BreakOffTest:finish()
    self.done = true
    for _, flight in ipairs(self.flights) do
        self:check(flight.changes == 2, "%s broke off once and returned once (%d changes)", flight.captain.name,
            flight.changes)
    end
    Log.Info("BreakOffTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---@param data EventData
function BreakOffTest:onPostSim(data)
    BattleTestbed.onPostSim(self, data)
    if self.done then return end
    local stage = STAGES[self.stage]
    self:hold(stage)
    if self.simTime - self.stageAt < stage.forS then return end
    for _, flight in ipairs(self.flights) do
        self:check(flight.maneuver ~= nil and flight.out == stage.out and (flight.maneuver == "retreat") == stage.out,
            "%s %s (%s)", flight.captain.name, stage.what, tostring(flight.maneuver))
    end
    self.stage, self.stageAt = self.stage + 1, self.simTime
    if not STAGES[self.stage] then self:finish() end
end

return BreakOffTest
