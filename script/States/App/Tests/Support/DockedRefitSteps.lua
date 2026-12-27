-- The steps of the docked screens testbed that refit a ship on the Loadout screen (`Testbeds/DockedScreens.lua`,
-- whose methods these become), with the player's fighter docked at the yard: the ship flown with the store
-- narrowed to a slot, a module on offer, one that fits nowhere; then, with the card's own buttons, a cargo pod
-- bought for the fighter's free slot, taken out and kept, and taken out and sold. The credits and the slots
-- follow, a button asks once before a module is sold, and each state fits the window.

local FittingComponents = require('Modules.Fitting.Components')
local FittingData       = require('Modules.Fitting.FittingData')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local DockedSaleSteps   = require('States.App.Tests.Support.DockedSaleSteps')
local Loadout           = require('UI.HmGui.Views.Gameplay.Docked.Loadout')
local LoadoutShips      = require('UI.HmGui.Views.Gameplay.Docked.LoadoutShips')
local LoadoutStore      = require('UI.HmGui.Views.Gameplay.Docked.LoadoutStore')

local SHOTS = os.getenv('LTHEORY_DOCKED_SHOTS')
local POD, LASER = "cargo-sm", "mining-sm-mk2"

local DockedRefitSteps = {}

---@param ship Entity
---@param slotType string
---@return string|nil id Of its first internal slot of that type
local function slotId(ship, slotType)
    for _, slot in ipairs(ship:get(FittingComponents.Slots):getSlots()) do
        if slot.type == slotType then return slot.id end
    end
    return nil
end

---The id of the design fitted in the fighter's free slot; nil when it is empty.
local function inFree(test)
    local module = test.fighter:get(FittingComponents.Slots):getModule(slotId(test.fighter, "free"))
    return module and module.blueprint
end

local function offer(test, designId) Loadout.offer(test.yard, FittingData.get().designs[designId]) end

---The state's shot, and that it fits the window.
local function show(test, name)
    if SHOTS then test.shotPending = name end
    test:checkFits(name)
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
        LoadoutStore.showGroup("defense")
        offer(self, "shield-xl")
    end,
    [26] = function(self)
        self:check(Loadout.plan() ~= nil and Loadout.plan().why ~= nil, "a module too big for the ship says so")
        show(self, "Loadout offer refused")
    end,
    [28] = function(self) LoadoutShips.show(self.fighter.id) end,
    [32] = function(self)
        LoadoutStore.showGroup("cargo")
        offer(self, POD)
    end,
    [38] = function(self)
        show(self, "Loadout offer docked ship")
        self.credits, self.net = PlayerManager:credits(), Loadout.plan().quote.net
        DockedSaleSteps.click("BUY AND FIT")
    end,
    [42] = function(self)
        self:check(inFree(self) == POD and PlayerManager:credits() == self.credits - self.net,
            "Buy and fit buys the module for the fighter's free slot")
        Loadout.select(slotId(self.fighter, "free"))
    end,
    [44] = function() DockedSaleSteps.click("TAKE OUT") end,
    [50] = function(self)
        self:check(inFree(self) == POD and Loadout.plan().after ~= nil, "Take out first shows the ship without it")
        show(self, "Loadout take out")
        DockedSaleSteps.click("KEEP IT")
    end,
    [54] = function(self)
        self:check(inFree(self) == POD and Loadout.plan().after == nil, "Keep it leaves it where it is")
        DockedSaleSteps.click("TAKE OUT")
    end,
    [58] = function(self)
        self.credits, self.net = PlayerManager:credits(), Loadout.plan().quote.net
        DockedSaleSteps.click("SELL IT")
    end,
    [62] = function(self)
        self:check(inFree(self) == nil and self.net < 0 and PlayerManager:credits() == self.credits - self.net,
            "Sell it takes it out and pays for it")
        show(self, "Loadout refitted")
    end,
    [64] = function(self)
        LoadoutStore.showGroup(nil)
        self:leaveLoadout()
    end,
}

---Step "refit": from the Loadout screen (step "loadout"), and back to the sale (step "ask").
function DockedRefitSteps:refitOnScreen()
    local act = ACTS[self.stepFrames]
    if act then act(self) end
end

return DockedRefitSteps
