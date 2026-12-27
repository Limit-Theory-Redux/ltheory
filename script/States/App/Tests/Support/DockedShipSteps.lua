-- The steps of the docked screens testbed for the screens of the player's ship (`Testbeds/DockedScreens.lua`,
-- whose methods these become): what the Ship overview reads; the Loadout screen's cards for the ship flown (a
-- mount's, an engine's, the reactor's, the free slot's and the mining laser's), each selected only when the
-- screen lists its row, what its tiles read, and crowded pins pushed apart. Then a ship of the player's
-- fleet on the Loadout screen, once it is docked at the yard: the switcher lists it after the ship flown,
-- steps to it and back, and showing it changes nothing about it (looking for a mining laser must not fit
-- one). Step "refit" (`DockedRefitSteps`) comes after it.

local Economy           = require('Modules.Economy.Components')
local FittingComponents = require('Modules.Fitting.Components')
local FittingData       = require('Modules.Fitting.FittingData')
local PlayerShipInfo    = require('Modules.Player.Managers.PlayerShipInfo')
local PlayerTrade       = require('Modules.Player.Managers.PlayerTrade')
local HullClasses       = require('Shared.Economy.HullClasses')
local Cache             = require('UI.HmGui.Views.Gameplay.Docked.DockedCache')
local DockedScreen      = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local Loadout           = require('UI.HmGui.Views.Gameplay.Docked.Loadout')
local LoadoutPins       = require('UI.HmGui.Views.Gameplay.Docked.LoadoutPins')
local LoadoutShips      = require('UI.HmGui.Views.Gameplay.Docked.LoadoutShips')
local LoadoutTiles      = require('UI.HmGui.Views.Gameplay.Docked.LoadoutTiles')
local ShipOverviewHold  = require('UI.HmGui.Views.Gameplay.Docked.ShipOverviewHold')

local SHOTS = os.getenv('LTHEORY_DOCKED_SHOTS')

local DockedShipSteps = {}

---The id of the ship's first slot of a kind and, when given, a type.
---@param ship Entity
---@param kind string
---@param slotType string|nil
---@return string|nil
local function slotId(ship, kind, slotType)
    for _, slot in ipairs(ship:get(FittingComponents.Slots):getSlots()) do
        if slot.kind == kind and (not slotType or slot.type == slotType) then return slot.id end
    end
    return nil
end

---Selects a row, and once it has been drawn for a few frames sees that the screen lists it.
---@param test table
---@param id string|nil
---@param what string
---@param frame integer Frames since it was selected
local function card(test, id, what, frame)
    if frame == 0 then Loadout.select(id or "none") end
    if frame == 4 and SHOTS then test.shotPending = "Loadout " .. what end
    if frame == 5 then test:check(id ~= nil and Loadout.selected() == id, "the loadout lists the " .. what) end
end

---The Loadout screen's cards, in turn; the screen's own shot is of the mining laser's.
---@param frame integer Frames since the screen opened
function DockedShipSteps:loadoutCards(frame)
    local ship = self.playerShip
    card(self, slotId(ship, "mount"), "weapon", frame - 4)
    card(self, slotId(ship, "engine"), "engine", frame - 10)
    card(self, "internal.1", "reactor", frame - 16)
    card(self, slotId(ship, "internal", "free"), "free slot", frame - 22)
    local laser = slotId(ship, "internal", "mining")
    if frame == 28 then Loadout.select(laser or "none") end
    if frame == 34 then
        self:check(laser ~= nil and Loadout.selected() == laser, "the loadout lists the mining laser")
    end
end

---Crowded pins are pushed apart, inside their box, and a pin with room stays where its slot is.
function DockedShipSteps:checkPins()
    local box = { left = 0, top = 0, right = 400, bottom = 400 }
    local pins = { { x = 200, y = 390 }, { x = 214, y = 390 }, { x = 228, y = 390 }, { x = 200, y = 390 },
        { x = 60, y = 60 }, { x = 300, y = 200 }, { x = 300, y = 215 } }
    LoadoutPins.spread(pins, 34, 44, box)
    local least, inside = math.huge, true
    for i, a in ipairs(pins) do
        inside = inside and a.x >= 0 and a.x <= 400 and a.y >= 0 and a.y <= 400
        for j = i + 1, #pins do
            least = math.min(least, math.sqrt((a.x - pins[j].x) ^ 2 + (a.y - pins[j].y) ^ 2))
        end
    end
    self:check(least > 30 and inside, "crowded pins are pushed apart, and stay on the stage")
    self:check(pins[5].x == 60 and pins[5].y == 60, "a pin with room stays at its slot")
    self:check(pins[7].y - pins[6].y > 40, "a pin leaves room for the size pips of the one over it")
end

---What the Loadout screen's tiles and switcher read of the ship flown, alone at the yard.
function DockedShipSteps:checkLoadout()
    local s = PlayerShipInfo:summary()
    self:check(s.power ~= nil and s.power.output > 0 and s.power.idle > 0 and s.power.full > s.power.idle,
        "the loadout's power tile reads what the modules draw, idle and at full work")
    self:check(s.acceleration > 0 and s.turnRate > 0, string.format(
        "the loadout's mass tile reads how the ship flies (%.0f m/s2, %.0f deg/s)", s.acceleration, s.turnRate))
    local thrust, turn = LoadoutTiles.fullMeasures()
    self:check(s.acceleration > thrust / 2 and s.acceleration < thrust and s.turnRate > turn / 2 and s.turnRate < turn,
        string.format("a fighter fills most of the mass tile's bars, not all (%.0f m/s2, %.0f deg/s)", thrust, turn))
    self:checkPins()
end

---The Ship overview's data: the ship, the power its modules supply and draw, the capacitor's charge,
---each gun's weapon group, and the hold's goods with what they sell for here
---and at the best bids known.
function DockedShipSteps:checkShipOverview()
    local summary = PlayerShipInfo:summary()
    self:check(summary ~= nil and summary.maxSpeed > 0 and summary.cargoCapacity > 0,
        "the ship overview reads the ship")
    if not summary then return end
    self:check(summary.power ~= nil and summary.power.output > 0 and #summary.power.draws > 0,
        "the ship overview reads the reactor's output and what the modules draw")
    local pool = summary.capacitor
    self:check(pool ~= nil and pool.maxCharge > 0 and pool.rate > 0, "the ship overview reads the capacitor's charge")
    local grouped = 0
    for _, mount in ipairs(summary.mounts) do
        if mount.weapon and summary.groups[mount.group or 0] and summary.groups[mount.group].kind == "guns" then
            grouped = grouped + 1
        end
    end
    self:check(grouped > 0, "the ship overview puts each gun in the guns' weapon group")
    local goods = ShipOverviewHold.goods(PlayerTrade:rows(self.yard))
    local here, best = ShipOverviewHold.worth(goods)
    self:check(#goods > 0 and best >= here and best > 0,
        "the ship overview's hold sells for at least as much at the best bids known as here")
end

---Step "loadout": the player's fighter is docked at the yard too, and is shown; then step "refit".
function DockedShipSteps:showDockedShip()
    local frame, yard, fighter = self.stepFrames, self.yard, self.fighter
    if frame == 1 then
        Cache.clear()
        local shown, _, list = LoadoutShips.shown(yard)
        self:check(#list == 2 and shown.flown and shown.ship == self.playerShip and list[2].ship == fighter
            and list[2].kind == "Fighter", "the loadout lists the ship flown, then the fighter docked here")
        self:check(list[2].sizeTier == HullClasses:tierOf("Fighter"), "the list shows the fighter's size tier")
        DockedScreen.show("Loadout")
        LoadoutShips.setOpen(true)
    elseif frame == 12 then
        self:checkFits("Loadout with its list of ships")
        if SHOTS then self.shotPending = "Loadout ships" end
    elseif frame == 14 then
        LoadoutShips.step(yard, 1)
        self:check(LoadoutShips.shown(yard).ship == fighter, "the switcher steps to the fighter")
    elseif frame == 30 then
        self:checkFits("Loadout of a ship docked here")
        if SHOTS then self.shotPending = "Loadout docked ship" end
        local s = PlayerShipInfo:summary(fighter)
        self:check(s.class == "Fighter" and s.name == LoadoutShips.shown(yard).name and s.power ~= nil
            and s.acceleration > 0, "the loadout reads the fighter, not the ship flown")
        local lists, armed = false, false
        for _, row in ipairs(Loadout.rows(fighter, s, FittingData.get())) do
            lists, armed = lists or row.id == Loadout.selected(), armed or row.weapon ~= nil
        end
        self:check(lists and armed, "the fighter's slots are listed, its guns on their mounts")
        self:check(fighter:get(Economy.MiningLaser) == nil, "showing a ship fits no mining laser to it")
    elseif frame == 32 then
        LoadoutShips.step(yard, 1)
        self:check(LoadoutShips.shown(yard).flown, "the switcher steps around, back to the ship flown")
        self:go("refit")
    end
end

---Back to the Shipyard's Sell tab (step "ask"), with the fighter shown for when it is sold (`checkShownSold`).
function DockedShipSteps:leaveLoadout()
    LoadoutShips.show(self.fighter.id)
    DockedScreen.show("Shipyard")
    self:go("ask")
end

---Once the ship shown is sold, the Loadout screen goes back to the ship flown.
function DockedShipSteps:checkShownSold()
    Cache.clear()
    local shown, _, list = LoadoutShips.shown(self.yard)
    self:check(#list == 1 and shown.flown, "with the ship shown sold, the loadout shows the ship flown")
end

return DockedShipSteps
