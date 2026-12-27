-- Player assets testbed: starts the game into the default scenario with its economy, gives the player
-- credits and buys a hauler, a miner and a fighter at the shipyard (the test stocks the yard's hulls),
-- lets them go to work, gives the miner mining and the fighter patrol orders, and checks what the player sees of them away from any station: the flight
-- HUD's assets panel, the map's Assets panel, the own ships on the map wherever they are, their
-- right-click orders, the ore fields as marks with what they hold, and the layer toggles; and, with a
-- record of ships and stations left in another system (`FarAssets`) and a ship lost there, the HUD's
-- line and alert for them and the map panel's row of that system. Saves a
-- screenshot of each view to LTHEORY_ASSETS_SHOTS (default: the working folder), logs each failed
-- check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 ./target/release/ltr Testbeds/PlayerAssets
--
-- Design: doc/script/player.md, doc/script/map.md

local Scenarios     = require('Config.Scenarios')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local Economy       = require('Modules.Economy.Components')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet   = require('Modules.Player.Managers.PlayerFleet')
local PlayerAssets  = require('Modules.Player.Managers.PlayerAssets')
local MapAssets     = require('Modules.Map.MapAssets')
local MapMissions   = require('Modules.Map.MapMissions')
local GameMenu      = require('Modules.Map.GameMenu')
local FarAssets     = require('Modules.Player.Managers.FarAssets')
local Game          = require('States.App.LTheoryRedux')

---@class PlayerAssetsTestbed: LimitTheoryRedux
local PlayerAssetsTest = Subclass("PlayerAssetsTestbed", Game)

local SHOTS = os.getenv('LTHEORY_ASSETS_SHOTS') or '.'
-- Simulated seconds the fleet works before the views are looked at.
local WORK_S = 40
local TIME_SCALE = 4

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
PlayerAssetsTest.autostartScenario = scenario
PlayerAssetsTest.autostartSeed = 1

function PlayerAssetsTest:check(ok, what)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
        Log.Info("PlayerAssets: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Warn("PlayerAssets: %s failed", what)
    end
end

function PlayerAssetsTest:finishTest()
    Log.Info("PlayerAssets: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.testDone = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function stockHull(yard)
    require("Modules.Economy.Managers.InventoryManager"):add(yard:get(Economy.Inventory),
        require("Shared.Registries.Items").Constructs["ShipHull,Solo"].id, 1)
end

local function now()
    return require('Modules.Economy.Systems.MarketplaceSystem'):now()
end

---The map's entry of the first own ship of `kind` ("ship" kinds by their class), or of the first
---entry of `kind`.
local function entryOf(map, kind, class)
    for _, e in ipairs(map.entries) do
        if e.kind == kind and (not class or (e.own and PlayerAssets:rowOf(e.entity)
            and PlayerAssets:rowOf(e.entity).class == class)) then
            return e
        end
    end
    return nil
end

---@param data EventData
function PlayerAssetsTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.testDone or not self.playerShip or self.step then return end
    local yard
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.kind == "Shipyard" then yard = station.entity end
    end
    if not yard then return end
    EventBus:setTimeScale(TIME_SCALE)
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(200000)
    self.ships = {}
    for _, kind in ipairs({ "Hauler", "Miner", "Fighter" }) do
        stockHull(yard)
        self.ships[kind] = PlayerFleet:buy(yard, kind)
        self:check(self.ships[kind] ~= nil, "a " .. kind:lower() .. " is bought")
    end
    self.step, self.stepStart, self.frame = "work", now(), 0
end

-- The views, by wall-clock seconds after the work (the map's camera flights take a second or two
-- whatever the frame rate): what each does, and the shot it saves.
local VIEWS = {
    { at = 0.5, run = function(self)
        EventBus:setTimeScale(1)
        self:check(PlayerAssets:count() == 3, "the assets list holds the three ships")
        self:check(PlayerAssets:setOrders(self.ships.Miner, "mine"), "the miner takes mining orders")
        self:check(PlayerAssets:setOrders(self.ships.Fighter, "security"), "the fighter takes patrol orders")
        -- What the player left in another system, as a jump leaves it (its entities are not needed here),
        -- and a ship lost there.
        local other = (self.galaxySystem or 0) + 1
        FarAssets.bySystem[other] = { { sections = {}, ships = 3, stations = 1, names = { "Hauler 98" }, work = {},
            rate = 0.75, earned = 1234, paidTo = require('Modules.Economy.Systems.MarketplaceSystem'):now(), lost = 1 } }
        FarAssets.losses[#FarAssets.losses + 1] = { name = "Hauler 99", system = other, at = 0 }
        local ships, stations, systems = FarAssets:counts()
        self:check(ships == 2 and stations == 1 and systems == 1, string.format("the far record counts (%d, %d, %d)",
            ships, stations, systems))
        self.farSystem = other
    end },
    { at = 1.5, name = "hud" },
    { at = 1.6, run = function(self)
        local told = false
        for _, alert in ipairs(require('Modules.UI.Systems.AssetsRenderSystem').alerts) do
            if alert.text:find("HAULER 99", 1, true) then told = true end
        end
        self:check(told, "the HUD tells of the ship lost in another system")
    end },
    { at = 2.0, run = function(self) self:toggleAssets() end },
    { at = 3.5, name = "map-panel" },
    { at = 3.6, run = function(self)
        local far = FarAssets:summary()
        self:check(#far == 1 and far[1].system == self.farSystem and far[1].lost == 1,
            "the map panel lists the other system with its loss")
    end },
    { at = 3.7, run = function(self)
        local map = self:map()
        map:scanBodies()
        local own = 0
        for _, e in ipairs(map.entries) do if e.own then own = own + 1 end end
        self:check(own == 3, string.format("the map shows the three own ships (%d)", own))
        local miner = entryOf(map, "ship", "Miner")
        self:check(miner ~= nil, "the miner is on the map")
        if miner then
            map:select({ entry = miner })
            map:flyTo(map.selected)
        end
    end },
    { at = 6.5, name = "map-own-ship" },
    { at = 6.7, run = function(self)
        local map = self:map()
        local fighter = entryOf(map, "ship", "Fighter")
        if not fighter then return end
        map:select({ entry = fighter })
        local found = false
        for _, item in ipairs(map:menuItems()) do
            if item[1]:find("^Orders:") then found = true end
        end
        self:check(found, "the menu of an own ship gives it orders")
        map:openMenu(map.selected, Window:width() * 0.5, Window:height() * 0.4)
    end },
    { at = 7.2, name = "map-menu" },
    { at = 7.3, run = function(self)
        self:map().menu = nil
        GameMenu.show("map")
    end },
    { at = 7.8, run = function(self)
        -- On the Map tab, once its panels have slid in (leaving Command gives back the Map's own panels as they were).
        local map = self:map()
        MapAssets.setOpen(map.overlay, true)
        MapMissions.setOpen(map.overlay, true)
    end },
    { at = 8.3, name = "map-panels-open" },
    { at = 8.5, run = function(self)
        -- Their keys open the game menu's tabs, so on the map each panel closes with its cross.
        local map = self:map()
        for _, which in ipairs({ "assets", "missions" }) do
            local cross
            for _, b in ipairs(map.overlay.ui.buttons) do
                if b.close == which then cross = b end
            end
            self:check(cross ~= nil, "the map's " .. which .. " panel has a close cross")
            if cross then
                self:check(map:overControls(cross.x + cross.w * 0.5, cross.y + cross.h * 0.5) == cross,
                    "the " .. which .. " panel's cross is on top under the pointer")
                cross.action()
            end
        end
        self:check(not map.overlay.assetsOpen and not map.overlay.missionsOpen, "the crosses close both panels")
        local field = entryOf(map, "field")
        self:check(field ~= nil, "the ore fields are on the map")
        if field then
            map:select({ entry = field })
            map:flyTo(map.selected)
            self:check(field.rocks > 0, string.format("an ore field counts its rocks (%d)", field.rocks))
            self:check(map:pilotPoint() ~= nil, "the autopilot can fly to an ore field")
        end
    end },
    { at = 10.5, name = "map-field" },
    { at = 10.7, run = function(self)
        local map = self:map()
        map:toggleLayer("asteroids")
        self:check(entryOf(map, "field") == nil, "the asteroids layer hides the ore fields")
        map:toggleLayer("traffic")
        local others = 0
        for _, e in ipairs(map.entries) do if e.kind == "ship" and not e.own then others = others + 1 end end
        self:check(others == 0, "the traffic layer hides the other ships")
        map:toggleLayer("asteroids")
        map:select(nil)
        local x, y, z = map:systemCenter()
        map.follow = nil
        map.camera:flyTo(x, y, z, map:systemDistance(), 1.6)
    end },
    { at = 13.5, name = "map-layers" },
    { at = 14, run = function(self) self:finishTest() end },
}

---@param data EventData
function PlayerAssetsTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.testDone then return end
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        Log.Info("PlayerAssets: saved %s", self.pendingShot)
        self.pendingShot = nil
    end
    if self.step ~= "work" or now() - self.stepStart < WORK_S then return end
    local t = Engine:getTime()
    self.viewStart = self.viewStart or t
    self.nextView = self.nextView or 1
    local view = VIEWS[self.nextView]
    if view and t - self.viewStart >= view.at then
        self.nextView = self.nextView + 1
        if view.run then view.run(self) end
        if view.name then self.pendingShot = string.format("%s/assets-%s.png", SHOTS, view.name) end
    end
end

return PlayerAssetsTest
