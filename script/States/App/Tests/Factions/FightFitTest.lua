-- What the fighting styles come to for the ships that fly them (`FightFit`, doc/script/battle-ai.md), from the flight
-- profiles the game has, without a scene:
-- - every measure is a finite number above zero, for every style and every armed kind's profile;
-- - no ship fights faster than it flies, and none is given longer runs than it can fly in reasonable time;
-- - a jink, a break turn and the time between two runs leave a ship time to turn as far as they need;
-- - a gunship holds within its guns' reach, a heavier one gives each maneuver more time;
-- - a ship with next to no engines or thrusters left still gets numbers.
-- Logs the measures, "FightFitTest: N checks passed, M failed", and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/FightFitTest

local Application = require("States.Application")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FightFit = require("Shared.Combat.FightFit")
local Doctrines = require("Shared.Definitions.CombatDoctrineDefs")
local Maneuvers = require("Shared.Definitions.ManeuverDefs")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
require("Shared.Definitions.FlightProfileDefs")

---@class FightFitTest: Application
local FightFitTest = Subclass("FightFitTest", Application)

local REACH_M = 30e3
-- A flight profile, the hull's radius in metres and the styles it is flown by, from the lightest up.
local SHIPS = {
    { "Solo", 15, { "Dogfighter", "Wingman", "Bomber" } },
    { "Corvette", 50, { "Dogfighter", "Wingman" } },
    { "Warship", 100, { "Gunship" } },
    { "Destroyer", 175, { "Gunship" } },
    { "Cruiser", 375, { "Gunship" } },
    { "Capital", 950, { "Gunship" } },
    { "Dreadnought", 2000, { "Gunship" } },
}
-- The longest a fighting ship may be on one leg of a run, in seconds.
local LONGEST_RUN_S = 40

function FightFitTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("FightFitTest: FAILED: " .. what, ...)
    end
end

---@return FlightFigures
local function figuresOf(profile, radiusM)
    return { topMS = ScaleConfig:toRealMeters(profile.maxSpeed, "starSystem"), turnRate = profile.pilotTurnRate,
        turnBuildS = profile.turnBuildS, turnEaseS = profile.turnEaseS, radiusM = radiusM, reachM = REACH_M }
end

function FightFitTest:checkSound(name, fit)
    for field, value in pairs(fit) do
        self:check(value > 0 and value < math.huge, "%s: %s is %s", name, field, tostring(value))
    end
end

function FightFitTest:checkRuns(name, fit)
    self:check(fit.speedMS <= fit.topMS, "%s fights at %.0f m/s and flies %.0f", name, fit.speedMS, fit.topMS)
    if fit.runM then
        self:check(fit.breakM < fit.runM and fit.runM < fit.extendM, "%s: run %.0f m, ends at %.0f, extends %.0f",
            name, fit.runM, fit.breakM, fit.extendM)
        self:check(fit.runM / fit.speedMS < LONGEST_RUN_S, "%s: a run takes %.0f s", name, fit.runM / fit.speedMS)
        self:check(fit.evadeS < fit.evadeCooldownS, "%s: jinks %.1f s, every %.1f", name, fit.evadeS,
            fit.evadeCooldownS)
    end
    if fit.standoffM then
        local out = (fit.standoffM - fit.releaseM) / fit.speedMS
        self:check(fit.releaseM < fit.standoffM and out < LONGEST_RUN_S, "%s: %.0f s out between two runs", name, out)
    end
    if fit.holdM then
        self:check(fit.holdMinM < fit.holdM and fit.holdM < fit.holdMaxM and fit.holdMaxM < REACH_M
            and fit.holdMaxM < fit.approachM, "%s holds %.0f m, from %.0f to %.0f, and starts at %.0f", name,
            fit.holdM, fit.holdMinM, fit.holdMaxM, fit.approachM)
    end
end

function FightFitTest:onInit()
    self.passed, self.failed = 0, 0
    local before
    for _, ship in ipairs(SHIPS) do
        local profile = FlightProfileRegistry:get(Enums.FlightProfile[ship[1]])
        for _, style in ipairs(ship[3]) do
            local name = ship[1] .. " as a " .. style
            local figures = figuresOf(profile, ship[2])
            local fit = FightFit.fit({}, Doctrines[style], figures)
            Log.Info("FightFitTest: %s: %.0f m/s, turns in %.0f m, comes about in %.1f s, keeps a maneuver %.1f s",
                name, fit.speedMS, fit.turnRadiusM, fit.halfTurnS, fit.minManeuverS)
            self:checkSound(name, fit)
            self:checkRuns(name, fit)
            if style == "Gunship" then
                self:check(not before or fit.minManeuverS > before, "%s keeps a maneuver %.1f s, a lighter one %.1f",
                    name, fit.minManeuverS, before or 0)
                before = fit.minManeuverS
            end
            figures.topMS, figures.turnRate, figures.reachM = 0, 0, 1
            self:checkSound(name .. ", wrecked", FightFit.fit({}, Doctrines[style], figures))
        end
    end
    -- A break turn and a Split-S have to bring a ship about.
    for _, name in ipairs({ "breakTurn", "splitS", "immelmann" }) do
        local turns = 0
        for _, leg in ipairs(Maneuvers.all[name].legs) do turns = turns + leg.turns end
        self:check(turns >= 1, "%s takes %.2f half turns", name, turns)
    end
    Log.Info("FightFitTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function FightFitTest:onRender(_) end

return FightFitTest
