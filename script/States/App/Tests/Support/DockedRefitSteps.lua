-- The steps of the docked screens testbed that refit a ship on the Loadout screen (`Testbeds/DockedScreens.lua`,
-- whose methods these become), with the player's fighter docked at the yard: the ship flown with the store
-- narrowed to a slot, a module on offer, a mining laser the player found on offer and about to be taken out, a
-- module that fits nowhere; then, with the card's own buttons, a cargo pod bought for the fighter's free slot,
-- taken out and kept, and taken out and sold. The credits and the slots follow, a button asks once before a
-- module is sold, and each state fits the window. Then a battleship of the player's, with the largest modules on
-- offer, and its free slot, which leaves plates to its armor slot. Last, the ship flown without its engines and
-- without its reactor: the warning beside Undock says which, here and in the station's menu.

local PhysicsComponents = require('Modules.Physics.Components')
local FittingComponents = require('Modules.Fitting.Components')
local FittingData       = require('Modules.Fitting.FittingData')
local LaserDesigns      = require('Modules.Economy.Managers.LaserDesigns')
local PeopleManager     = require('Modules.People.Managers.PeopleManager')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PlayerRefit       = require('Modules.Player.Managers.PlayerRefit')
local PlayerShipSales   = require('Modules.Player.Managers.PlayerShipSales')
local ShipRemoval       = require('Modules.Spawning.Managers.ShipRemoval')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local ShipFit           = require('Modules.Fitting.ShipFit')
local DockedSaleSteps   = require('States.App.Tests.Support.DockedSaleSteps')
local Cache             = require('UI.HmGui.Views.Gameplay.Docked.DockedCache')
local DockedScreen      = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local Loadout           = require('UI.HmGui.Views.Gameplay.Docked.Loadout')
local LoadoutShips      = require('UI.HmGui.Views.Gameplay.Docked.LoadoutShips')
local LoadoutStore      = require('UI.HmGui.Views.Gameplay.Docked.LoadoutStore')
local UndockWarning     = require('UI.HmGui.Views.Gameplay.Docked.UndockWarning')

local SHOTS = os.getenv('LTHEORY_DOCKED_SHOTS')
local POD, LASER = "cargo-sm", "mining-sm-mk2"
-- How far from the yard the battleship waits: it is too large for the yard's ports.
local AWAY_M = 60000
local FOUND = { model = "found:screens", name = "Orrin Dynamics Rockbiter", maker = "Orrin Dynamics",
    archetype = "Rockbiter", revision = 1, year = 60, price = 0, rangeM = 1200, rate = 2, burnS = 14, rechargeS = 5 }

local DockedRefitSteps = {}

---@param ship Entity
---@param slotType string
---@return HullSlot|nil Its first of that type
local function slotOf(ship, slotType)
    for _, slot in ipairs(ship:get(FittingComponents.Slots):getSlots()) do
        if slot.type == slotType then return slot end
    end
    return nil
end

---@param ship Entity
---@param slotType string
---@return string|nil id Of its first slot of that type
local function slotId(ship, slotType)
    local slot = slotOf(ship, slotType)
    return slot and slot.id
end

---The id of the design fitted in the fighter's free slot; nil when it is empty.
local function inFree(test)
    local module = test.fighter:get(FittingComponents.Slots):getModule(slotId(test.fighter, "free"))
    return module and module.blueprint
end

local function offer(test, designId) Loadout.offer(test.yard, FittingData.get().designs[designId]) end

---A battleship of the player's, which the screen takes for docked at the yard.
---@param test table
local function bringBattleship(test)
    local at = test.yard:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    test.big = SpawnerSystem:spawnAgent({ kind = "Battleship", owner = PlayerManager:getPlayer(),
        awaitsOrders = true, lead = false, position = Position(at.x + AWAY_M, at.y, at.z) })
    test.isDockedAt = PlayerShipSales.isDockedAt
    PlayerShipSales.isDockedAt = function(station, ship)
        return ship == test.big and station == test.yard or test.isDockedAt(station, ship)
    end
    Cache.clear()
    LoadoutShips.show(test.big.id)
end

---@param test table
local function takeBattleshipAway(test)
    PlayerShipSales.isDockedAt = test.isDockedAt
    PeopleManager:disembark(test.big)
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        if entry.entity == test.big then
            ShipRemoval.takeOut(SpawnerSystem, entry)
            break
        end
    end
    Cache.clear()
end

---What the module on offer would change of the number so labelled.
---@param label string
---@return LoadoutChange|nil
local function changeOf(label)
    for _, change in ipairs(Loadout.plan() and Loadout.plan().changes or {}) do
        if change.label == label then return change end
    end
    return nil
end

---The state's shot, and that it fits the window.
local function show(test, name)
    if SHOTS then test.shotPending = name end
    test:checkFits(name)
end

---Takes the modules out of the flown ship's slots of a type, with its other slots as they are.
local function strip(test, slotType)
    test.stripped = {}
    for _, slot in ipairs(test.playerShip:get(FittingComponents.Slots):getSlots()) do
        if slot.type == slotType then
            table.insert(test.stripped, { id = slot.id, module = ShipFit.unfit(test.playerShip, slot.id) })
        end
    end
    Cache.clear()
    Loadout.select(slotId(test.playerShip, slotType))
end

---Puts back what `strip` took.
local function restore(test)
    for _, taken in ipairs(test.stripped) do ShipFit.fit(test.playerShip, taken.id, taken.module) end
    Cache.clear()
end

-- What the step does at each of its frames.
local ACTS = {
    [2] = function(self)
        LoadoutShips.show(self.playerShip.id)
        self.freeWas = inFree(self)
    end,
    [4] = function(self) Loadout.select(slotId(self.playerShip, "capacitor")) end,
    [10] = function(self)
        show(self, "Loadout store of a slot")
        DockedSaleSteps.click("Show all")
    end,
    [12] = function(self)
        LoadoutStore.showGroup("utility")
        offer(self, LASER)
    end,
    [18] = function(self)
        local plan = Loadout.plan()
        self:check(Loadout.selected() == slotId(self.playerShip, "mining") and plan ~= nil and plan.after ~= nil
            and plan.quote.old ~= nil, "a mining laser on offer goes into the laser's slot, in place of the old one")
        show(self, "Loadout offer")
    end,
    [20] = function(self)
        LaserDesigns.add(FOUND)
        Cache.clear()
        Loadout.offer(self.yard, PlayerRefit.designOf(FOUND.model))
    end,
    [26] = function(self)
        local plan = Loadout.plan()
        self:check(plan ~= nil and plan.yours and plan.why == nil and plan.quote.net < 0,
            "a laser the player found is on offer for nothing, and the old one is paid for")
        show(self, "Loadout offer found laser")
    end,
    [28] = function(self)
        self.laserWas = select(2, ShipFit.lasersOf(self.playerShip))
        ShipFit.swapLasers(self.playerShip, FOUND.model)
        LaserDesigns.swapped(self.laserWas, FOUND.model)
        Cache.clear()
        -- A slot the laser doesn't fit drops the offer.
        Loadout.select(slotId(self.playerShip, "capacitor"))
        Loadout.select(slotId(self.playerShip, "mining"))
    end,
    [30] = function() DockedSaleSteps.click("TAKE OUT") end,
    [36] = function(self)
        local plan = Loadout.plan()
        self:check(plan ~= nil and plan.after ~= nil and plan.quote.keeps and plan.quote.net == 0,
            "about to be taken out, it stays the player's")
        show(self, "Loadout take out found laser")
        DockedSaleSteps.click("KEEP IT")
    end,
    [40] = function(self)
        LaserDesigns.takeOff(self.playerShip)
        LaserDesigns.clear()
        Cache.clear()
    end,
    [44] = function(self)
        LoadoutStore.showGroup("defense")
        offer(self, "shield-xl")
    end,
    [50] = function(self)
        self:check(Loadout.plan() ~= nil and Loadout.plan().why ~= nil, "a module too big for the ship says so")
        show(self, "Loadout offer refused")
    end,
    [52] = function(self) LoadoutShips.show(self.fighter.id) end,
    [56] = function(self)
        LoadoutStore.showGroup("cargo")
        offer(self, POD)
    end,
    [62] = function(self)
        show(self, "Loadout offer docked ship")
        self.credits, self.net = PlayerManager:credits(), Loadout.plan().quote.net
        DockedSaleSteps.click("BUY AND FIT")
    end,
    [66] = function(self)
        self:check(inFree(self) == POD and PlayerManager:credits() == self.credits - self.net,
            "Buy and fit buys the module for the fighter's free slot")
        Loadout.select(slotId(self.fighter, "free"))
    end,
    [68] = function() DockedSaleSteps.click("TAKE OUT") end,
    [74] = function(self)
        self:check(inFree(self) == POD and Loadout.plan().after ~= nil, "Take out first shows the ship without it")
        show(self, "Loadout take out")
        DockedSaleSteps.click("KEEP IT")
    end,
    [78] = function(self)
        self:check(inFree(self) == POD and Loadout.plan().after == nil, "Keep it leaves it where it is")
        DockedSaleSteps.click("TAKE OUT")
    end,
    [82] = function(self)
        self.credits, self.net = PlayerManager:credits(), Loadout.plan().quote.net
        DockedSaleSteps.click("SELL IT")
    end,
    [86] = function(self)
        self:check(inFree(self) == nil and self.net < 0 and PlayerManager:credits() == self.credits - self.net,
            "Sell it takes it out and pays for it")
        show(self, "Loadout refitted")
    end,
    [88] = function(self)
        LoadoutStore.showGroup(nil)
        bringBattleship(self)
    end,
    [92] = function(self) Loadout.select(slotId(self.big, "sensor")) end,
    [98] = function(self) show(self, "Loadout battleship sensors") end,
    [100] = function(self) offer(self, "sensor-xl-keen") end,
    [104] = function(self)
        local hears = changeOf("Sensitivity")
        self:check(hears ~= nil and hears.better, "a battleship's larger sensor hears farther")
        show(self, "Loadout battleship offer")
    end,
    [106] = function(self) Loadout.select(slotId(self.big, "dronebay")) end,
    [108] = function(self) offer(self, "dronebay-xl-quick") end,
    [114] = function(self)
        local builds, plan = changeOf("Drone rebuild"), Loadout.plan()
        self:check(builds ~= nil and builds.better and plan.why == nil, "a quicker drone bay says so")
        show(self, "Loadout battleship drones")
    end,
    [116] = function(self) Loadout.select(slotId(self.big, "armor")) end,
    [118] = function(self) offer(self, "armor-xl") end,
    [124] = function(self) show(self, "Loadout battleship armor") end,
    [126] = function(self) Loadout.select(slotId(self.big, "free")) end,
    [132] = function(self)
        self:check(LoadoutStore.leftOut(slotOf(self.big, "free")) ~= nil
            and LoadoutStore.leftOut(slotOf(self.fighter, "free")) == nil,
            "a battleship's free slot leaves plates and shields to their own, a fighter's doesn't")
        show(self, "Loadout battleship free slot")
    end,
    [134] = function(self) offer(self, "armor-xl") end,
    [138] = function(self)
        self:check(Loadout.selected() == slotId(self.big, "armor"), "so a plate picked there goes in the armor slot")
    end,
    [140] = function(self)
        takeBattleshipAway(self)
        LoadoutShips.show(self.playerShip.id)
        self:check(UndockWarning.words() == nil, "the ship flown gives no warning beside Undock")
    end,
    [142] = function(self) strip(self, "engine") end,
    [148] = function(self)
        self:check(UndockWarning.words() == "No engines", "without engines the warning says so")
        show(self, "Loadout without engines")
    end,
    [150] = function(self)
        restore(self)
        strip(self, "reactor")
    end,
    [156] = function(self)
        self:check(UndockWarning.words() == "No reactor", "without a reactor the warning says that")
        show(self, "Loadout without a reactor")
    end,
    [158] = function() DockedScreen.close() end,
    -- By now the station's menu has come up.
    [242] = function(self) if SHOTS then self.shotPending = "Station menu without a reactor" end end,
    [244] = function(self)
        restore(self)
        self:check(UndockWarning.words() == nil, "with its reactor back the warning goes")
        self:leaveLoadout()
    end,
}

---Step "refit": from the Loadout screen (step "loadout"), and back to the sale (step "ask").
function DockedRefitSteps:refitOnScreen()
    local act = ACTS[self.stepFrames]
    if act then act(self) end
end

return DockedRefitSteps
