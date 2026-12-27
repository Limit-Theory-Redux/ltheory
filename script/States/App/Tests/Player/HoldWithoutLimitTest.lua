-- The assets list with a fleet ship whose hold has no limit (its inventory has no capacity, so
-- `cargoCapacity` is nil): building the list must not fail, the row has no hold gauge. Starts the game
-- into the default scenario, puts one such ship in the fleet's rows, and checks the list built from them.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/HoldWithoutLimitTest

local Scenarios     = require('Config.Scenarios')
local PlayerAssets  = require('Modules.Player.Managers.PlayerAssets')
local PlayerFleet   = require('Modules.Player.Managers.PlayerFleet')
local Game          = require('States.App.LTheoryRedux')

---@class HoldWithoutLimitTest: LimitTheoryRedux
local HoldWithoutLimitTest = Subclass("HoldWithoutLimitTest", Game)

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
HoldWithoutLimitTest.autostartScenario = scenario
HoldWithoutLimitTest.autostartSeed = 1

function HoldWithoutLimitTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("HoldWithoutLimitTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("HoldWithoutLimitTest: FAILED: " .. what, ...)
    end
    return ok
end

function HoldWithoutLimitTest:finish()
    Log.Info("HoldWithoutLimitTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function HoldWithoutLimitTest:onInput(data)
    Game.onInput(self, data)
    if self.done or not self.playerShip or self.historyTimelapse then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < 60 then return end

    -- One fleet ship whose hold has no capacity, as an inventory without a limit gives it.
    local realShips = PlayerFleet.ships
    PlayerFleet.ships = function()
        return { {
            ship = self.playerShip, kind = "Hauler", name = "Limitless", activity = "Idle", orders = "any",
            earned = 0, cargo = 0, cargoMass = 5, cargoCapacity = nil, payouts = {}, mines = false, armed = false,
        } }
    end
    local rows = PlayerAssets:list(true)
    PlayerFleet.ships = realShips

    local found
    for _, row in ipairs(rows) do
        if row.kind == "ship" and row.name == "Limitless" then found = row end
    end
    self:check(found ~= nil, "the assets list has the ship with no limit")
    self:check(found ~= nil and found.hold == nil, "its hold has no gauge (%s)", tostring(found and found.hold))
    self:finish()
end

return HoldWithoutLimitTest
