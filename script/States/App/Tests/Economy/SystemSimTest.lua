-- The fast simulation of a star system's economy (`Shared/Sim/SystemSim`, no game): a planned system runs for hours,
-- its money and goods add up, it comes out alike from the same seed, and it lasts for days.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/SystemSimTest
--
-- Environment (optional): LTHEORY_SIM_HOURS  the long run's hours (24)
-- Design: doc/script/system-sim.md

local Application = require("States.Application")
local SystemSim = require("Shared.Sim.SystemSim")
local Items = require("Shared.Registries.Items")

---@class SystemSimTest: Application
local SystemSimTest = Subclass("SystemSimTest", Application)

local HOUR = 3600
local LONG_H = tonumber(os.getenv("LTHEORY_SIM_HOURS")) or 24
local KINDS = { "PowerPlant", "Refinery", "Foundry", "Colony", "Shipyard", "PartsFactory", "Fabricator", "OreWorks" }

---@param ok any
---@param what string
---@return boolean
function SystemSimTest:check(ok, what)
    if ok then self.passed = self.passed + 1 else self.failed = self.failed + 1 end
    Log.Info("SystemSimTest: %s - %s", ok and "ok" or "FAILED", what)
    return ok and true or false
end

---A plan as `EconomyPlanner` makes one: a faction with the whole chain round a planet.
---@param haulers integer
---@param miners integer
---@return EconomyLayout
local function layout(haulers, miners)
    local stations, fields = {}, {}
    for i, kind in ipairs(KINDS) do
        stations[i] = { kind = kind, planet = 1, angleDeg = (i - 1) * 137.5, radii = 3, heightRadii = 1.2 }
    end
    for i, ore in ipairs({ Items.RawMaterials.IronOre, Items.Consumables.WaterIce, Items.RawMaterials.SilicateOre,
        Items.RawMaterials.AluminumOre }) do
        fields[i] = { item = ore, planet = 1, angleDeg = i * 80, radii = 3.8, heightRadii = 1.2, count = 8 }
    end
    return { oreFields = fields, independents = { { kind = "Hauler" } },
        factions = { { stations = stations, haulers = haulers, miners = miners, fighters = 1 } } }
end

---@param seed integer
---@param haulers integer|nil
---@param miners integer|nil
---@param config table|nil
---@return SystemSim
local function system(seed, haulers, miners, config)
    return SystemSim(SystemSim.specOf(layout(haulers or 3, miners or 2), seed), config)
end

---Every credit there is, on accounts and set aside.
---@param sim SystemSim
---@return number
local function money(sim)
    local sum = 0
    for _, station in ipairs(sim.stations) do sum = sum + station.credits end
    for _, account in ipairs(sim.accounts) do
        sum = sum + account.credits + (account.order and account.order.escrow or 0)
    end
    return sum
end

function SystemSimTest:hour()
    local sim = system(1)
    local before = money(sim)
    sim:run(HOUR)
    local s = sim:summary()
    self:check(s.trips > 10 and s.mined > 100, 
        string.format("ships haul and mine (%d hauls, %d units)", s.trips, s.mined))
    self:check(s.running > 0.02 and s.running < 1, string.format("the lines run %.0f%% of the time", 100 * s.running))
    local due = before + sim.stats.income - sim.stats.spentOutside
    self:check(math.abs(money(sim) - due) < 1,
        string.format("every credit is accounted for (%.2f off)", money(sim) - due))
    local sound = true
    for _, station in ipairs(sim.stations) do
        sound = sound and station.credits >= 0
        for _, count in pairs(station.stock) do sound = sound and count >= 0 end
        for _, count in pairs(station.inbound) do sound = sound and count >= 0 end
    end
    for _, account in ipairs(sim.accounts) do sound = sound and account.credits >= -1e-6 end
    self:check(sound, "no stock and no account below nothing")
    self:check(#sim.ships == s.ships.Hauler + s.ships.Miner, "every ship has its place")
end

function SystemSimTest:repeats()
    local function told(sim)
        local s = sim:summary()
        return string.format("%d %d %.6f %.6f", s.trips, s.mined, s.stationCredits, s.treasury)
    end
    local whole, parts = told(system(4):run(2 * HOUR)), system(4)
    for _ = 1, 8 do parts:run(HOUR / 4) end
    self:check(told(system(4):run(2 * HOUR)) == whole, "a seed comes out the same again")
    self:check(told(parts) ~= told(system(5):run(2 * HOUR)), "another differently")
    local a, b = system(4):run(2 * HOUR):summary(), parts:summary()
    self:check(math.abs(a.trips - b.trips) <= 0.2 * a.trips,
        string.format("in parts much as in one go (%d hauls, %d)", b.trips, a.trips))
end

---What a system runs short of shows, for the history.
function SystemSimTest:shortage()
    local mined = system(2, 4, 3, { maxPerKind = 0 }):run(3 * HOUR):fills()
    local spec = SystemSim.specOf(layout(4, 0), 2)
    spec.fields = {}
    local bare = SystemSim(spec, { maxPerKind = 0 }):run(3 * HOUR):fills()
    self:check(bare[1] < mined[1],
        string.format("without ore fields it runs short of ore (%.2f, %.2f with)", bare[1], mined[1]))
    self:check(bare[2] < mined[2], string.format("and of metals (%.2f, %.2f)", bare[2], mined[2]))
end

function SystemSimTest:losses()
    local calm = system(3):run(3 * HOUR):summary()
    local hard = system(3, nil, nil, { lossPerHour = { Hauler = 1, Miner = 1 } }):run(3 * HOUR):summary()
    self:check(calm.lost == 0 and hard.lost > 0, string.format("ships are lost only where it says so (%d)", hard.lost))
    self:check(hard.trips < calm.trips, string.format("and trade suffers (%d hauls, %d)", hard.trips, calm.trips))
end

function SystemSimTest:days()
    local clock = os.clock()
    local sim = system(1):run(LONG_H * HOUR)
    local ms = (os.clock() - clock) * 1000
    local s = sim:summary()
    local broke = 0
    for _, station in ipairs(sim.stations) do if station.credits < 1000 then broke = broke + 1 end end
    self:check(broke == 0, string.format("%d hours on, no station is broke", LONG_H))
    self:check(s.trips > LONG_H * 10, string.format("and trade goes on (%.0f hauls an hour)", s.trips / LONG_H))
    Log.Info("SystemSimTest: %d hours in %.0f ms; %d haulers, %d miners, %d fighters; stations %.0f, treasury %.0f",
        LONG_H, ms, s.ships.Hauler or 0, s.ships.Miner or 0, s.fighters, s.stationCredits, s.treasury)
end

function SystemSimTest:onInit()
    Application.onInit(self)
    self.passed, self.failed = 0, 0
    self:hour()
    self:repeats()
    self:shortage()
    self:losses()
    self:days()
    Log.Info("SystemSimTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return SystemSimTest
