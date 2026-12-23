-- Renaming the player's ships (doc/script/player.md, "The fleet"): starts the game into the default
-- scenario with its economy, buys a hauler, and names it and the ship the player flies. Checks that a
-- name is tidied and cut to length, that an empty one and one for a ship that isn't the player's are
-- refused, that the fleet, the assets, the ship's summary, the world labels and what a loss is recorded
-- under all have the new names, that they are there again after a save and a load, and that the hulls look
-- as worn as before they were named. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/ShipRenameTest

local Scenarios        = require('Config.Scenarios')
local Economy          = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local Items            = require('Shared.Registries.Items')
local EntityName       = require('Shared.Helpers.EntityName')
local HullMaterials    = require('Shared.Helpers.HullMaterials')
local SpawnerSystem    = require('Modules.Spawning.Systems.SpawnerSystem')
local DiscoveryThings  = require('Modules.Discovery.Managers.DiscoveryThings')
local PlayerManager    = require('Modules.Player.Managers.PlayerManager')
local PlayerAssets     = require('Modules.Player.Managers.PlayerAssets')
local PlayerFleet      = require('Modules.Player.Managers.PlayerFleet')
local PlayerShipInfo   = require('Modules.Player.Managers.PlayerShipInfo')
local GameSave         = require('States.GameSave')
local Game             = require('States.App.LTheoryRedux')

---@class ShipRenameTest: LimitTheoryRedux
local ShipRenameTest = Subclass("ShipRenameTest", Game)

local SLOT = "test-ship-rename"
-- Frames any one step may wait for something (a crew, a save, a load) before it counts as failed.
local STEP_LIMIT = 3600
-- What the two ships are named; the hauler's has a letter of more than one byte.
local HAULER, FLOWN = "Zo\195\171's Long Haul", "Old Faithful"

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
ShipRenameTest.autostartScenario = scenario
ShipRenameTest.autostartSeed = 1

function ShipRenameTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("ShipRenameTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ShipRenameTest: FAILED: " .. what, ...)
    end
    return ok
end

function ShipRenameTest:finish()
    os.remove(GameSave.path(SLOT))
    Log.Info("ShipRenameTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The spawner's entry of a ship: its name there is what its loss and its wreck are called.
---@param ship Entity
---@return table|nil
local function spawned(ship)
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        if entry.entity == ship then return entry end
    end
    return nil
end

---A hull's age and where its wear lies (`HullMaterials.wearOf`), as a text to compare.
---@param ship Entity
---@return string
local function wearOf(ship)
    local age, _, seed = HullMaterials.wearOf(ship)
    return string.format("age %.4f, wear %.4f", age, seed)
end

---Everything that names the two ships has their new names.
---@param when string
function ShipRenameTest:checkNames(when)
    local row = PlayerFleet:ships()[1]
    if not self:check(row ~= nil, "%s: the hauler is in the fleet", when) then return end
    self:check(row.name == HAULER, "%s: the fleet lists %s (%s)", when, HAULER, row.name)
    self:check(EntityName.of(row.ship, "?") == HAULER, "%s: reports and the ledger name it so", when)
    local entry = spawned(row.ship)
    self:check(entry ~= nil and entry.name == HAULER, "%s: its loss would be recorded under it", when)
    local asset = PlayerAssets:rowOf(row.ship)
    self:check(asset ~= nil and asset.name == HAULER, "%s: the assets list it", when)
    local label = nil
    for _, labelled in ipairs(self.labeledEntities) do
        if labelled.entity == row.ship then
            label = labelled.ownName and DiscoveryThings.ownName(labelled.entity) or labelled.label
        end
    end
    self:check(label == HAULER, "%s: its label in the world says so (%s)", when, tostring(label))
    self:check(PlayerShipInfo:summary().name == FLOWN, "%s: the ship flown is %s (%s)", when, FLOWN,
        PlayerShipInfo:summary().name)
end

-- The steps, one a call; a step returns true when done (nil: call it again next frame).
local steps = {}

-- Buys a hauler at the shipyard, with a hull stocked for it.
steps[#steps + 1] = function(self)
    local yard
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.kind == "Shipyard" then yard = station.entity end
    end
    if not yard then return end
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
    InventoryManager:add(yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
    self.hauler = PlayerFleet:buy(yard, "Hauler")
    if not self:check(self.hauler ~= nil, "a hauler is bought") then self:finish() end
    return true
end

-- Names both ships once the hauler's captain is aboard; what can't be a name leaves the old one.
steps[#steps + 1] = function(self)
    if not PlayerFleet:owns(self.hauler) then return end
    local before = EntityName.of(self.hauler, "?")
    self.worn = { hauler = wearOf(self.hauler), flown = wearOf(self.playerShip) }
    self:check(PlayerFleet:rename(self.hauler, " \t ") == nil and EntityName.of(self.hauler, "?") == before,
        "an empty name is refused")
    local long = PlayerFleet:rename(self.hauler, ("x"):rep(PlayerFleet.NAME_LENGTH + 10))
    self:check(long == ("x"):rep(PlayerFleet.NAME_LENGTH), "a long name is cut (%s)", tostring(long))
    local other = nil
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        if entry.entity ~= self.hauler and entry.entity ~= self.playerShip then other = entry.entity end
    end
    if self:check(other ~= nil, "a ship that isn't the player's to try") then
        local theirs = EntityName.of(other, "?")
        self:check(PlayerFleet:rename(other, "Mine") == nil and EntityName.of(other, "?") == theirs,
            "a ship that isn't the player's keeps its name")
    end
    self:check(PlayerFleet:rename(self.hauler, "  " .. HAULER:gsub(" ", "  ") .. " ") == HAULER, "a name is tidied")
    self:check(PlayerFleet:rename(self.playerShip, FLOWN) == FLOWN, "the ship flown is named")
    self:checkNames("renamed")
    self:check(self:saveGame(SLOT, { name = "ShipRenameTest" }), "the game starts saving")
    return true
end

steps[#steps + 1] = function(self)
    if self.saveJob then return end
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    return true
end

steps[#steps + 1] = function(self)
    if self.loadJob or not self.playerShip or #PlayerFleet:ownShips() < 1 then return end
    self:check(self.lastLoad ~= nil and not self.loadError, "the save loaded (%s)", tostring(self.loadError))
    self:checkNames("loaded")
    -- Their hulls are built anew by the load, and their wear worked out again.
    local worn = { hauler = wearOf(PlayerFleet:ownShips()[1]), flown = wearOf(self.playerShip) }
    for _, which in ipairs({ "hauler", "flown" }) do
        self:check(worn[which] == self.worn[which],
            "loaded: the ship (%s) looks as worn as before its new name (%s, %s)", which, worn[which], self.worn[which])
    end
    self:finish()
    return true
end

function ShipRenameTest:onInput(data)
    Game.onInput(self, data)
    if self.done or not self.playerShip or self.historyTimelapse then return end
    self.frames = (self.frames or 0) + 1
    self.stepFrames = (self.stepFrames or 0) + 1
    if self.frames < 60 then return end
    self.step = self.step or 1
    local step = steps[self.step]
    if not step then return end
    if step(self) then
        self.step, self.stepFrames = self.step + 1, 0
    elseif self.stepFrames > STEP_LIMIT then
        self:check(false, "step %d in time", self.step)
        self:finish()
    end
end

return ShipRenameTest
