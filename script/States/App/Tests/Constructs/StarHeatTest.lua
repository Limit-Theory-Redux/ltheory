-- A star's heat on the player's ship (`StarHeatSystem`, `Config.game.starHeat`), in the Destruction
-- Showcase's system: the ship is held still at distances from the star, its shield and hull full:
-- - beyond the warning's radius: no heat on the HUD, no damage;
-- - between the warning's and the damage's radius: the HUD's heat feed and its event, no damage;
-- - past the damage's radius, where the heat takes `HOLD_SHARE` of the ship's shield and hull a second:
--   they drop at the configured rate (`StarHeat.damagePerSecond`), the shield first, then the hull (a
--   ship without a shield gets one a quarter of its hull's size);
-- then flown at the star from beyond the warning's radius: the HUD warns before the first damage.
-- And the star has a cost zone of the warning's radius, which navigation plans round.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Constructs/StarHeatTest
--
-- Logs each failed check and ends with a failure exit code. Design: doc/script/stars.md

local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local Constructs = require('Modules.Constructs.Components')
local Physics = require('Modules.Physics.Components')
local Celestial = require('Modules.CelestialObjects.Components')
local SpatialComponents = require('Modules.Spatial.Components')
local NavigationComponents = require('Modules.Navigation.Components')
local ZoneSphere = require('Shared.Helpers.ZoneSphere')
local HudFeeds = require('Modules.UI.HudFeeds')
local StarHeat = require('Modules.CelestialObjects.StarHeat')
local StarHeatSystem = require('Modules.CelestialObjects.Systems.StarHeatSystem')
local Game = require('States.App.LTheoryRedux')

---@class StarHeatTest: LimitTheoryRedux
local StarHeatTest = Subclass("StarHeatTest", Game)

local SETTLE_FRAMES = 60
-- Simulated seconds held at each distance, and over which the hold near the star is measured.
local HOLD_S, MEASURE_S = 3, 6
-- The hold near the star: where the heat takes this share of the ship's shield and hull a second.
local HOLD_SHARE = 0.06
-- The measured damage rate may be this share off the configured one (the checks deal it in steps).
local RATE_SHARE = 0.12
-- The approach: from this multiple of the warning's radius, at this share of it a simulated second.
local APPROACH_FROM, APPROACH_SPEED = 1.3, 0.04
local APPROACH_WITHIN = 60 * 120 -- frames

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'StarHeatTest')

local scenario = {}
for key, value in pairs(Scenarios.find("DestructionShowcase")) do scenario[key] = value end
StarHeatTest.autostartScenario = scenario
StarHeatTest.autostartSeed = 1

function StarHeatTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("StarHeatTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("StarHeatTest: FAILED: " .. what, ...)
    end
    return ok
end

function StarHeatTest:finish()
    self.finished = true
    Log.Info("StarHeatTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The ship's shield and hull, added.
function StarHeatTest:wholeness()
    local ship = self.playerShip
    local defense = ship:get(Constructs.Defense)
    return (defense and defense:getCurrentShield() or 0) + ship:get(CoreComponents.Health):getCurrentHealth()
end

---The ship whole again: hull and shield full.
function StarHeatTest:mend()
    local ship = self.playerShip
    local health = ship:get(CoreComponents.Health)
    health:setCurrentHealth(health:getMaxHealth())
    local defense = ship:get(Constructs.Defense)
    if defense then defense:setCurrentShield(defense:getMaxShield()) end
end

---The ship still, `distance` from the star's centre along the line it started on.
function StarHeatTest:place(distance)
    local body = self.playerShip:get(Physics.RigidBody):getRigidBody()
    local s = self.star:get(Physics.Transform):getPos()
    local d = self.dir
    body:setPos(Position(s.x + d[1] * distance, s.y + d[2] * distance, s.z + d[3] * distance))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---Sets up the star, its radii and the line out from it, and the steps.
function StarHeatTest:begin()
    self.star = self.starEntity
    if not self:check(self.star ~= nil, "the scenario has a star") then return self:finish() end
    local cfg = Config.game.starHeat
    self.luminosity = self.star:get(Celestial.Luminosity):getLuminosity()
    self.warnR = StarHeat.radius(cfg.warn, self.luminosity)
    self.damageR = StarHeat.radius(cfg.damage, self.luminosity)
    self.starR = self.star:get(Physics.Transform):getScale()
    Log.Info("StarHeatTest: luminosity %.3g, star radius %.4g, warning at %.4g, damage at %.4g (game units)",
        self.luminosity, self.starR, self.warnR, self.damageR)
    self:check(self.damageR > self.starR, "the damage starts outside the star (%.4g > %.4g)", self.damageR, self.starR)
    self:check(self.warnR > self.damageR, "the warning starts farther out than the damage")

    local p = self.playerShip:get(Physics.RigidBody):getRigidBody():getPos()
    local s = self.star:get(Physics.Transform):getPos()
    local dx, dy, dz = p.x - s.x, p.y - s.y, p.z - s.z
    local len = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
    self.dir = { dx / len, dy / len, dz / len }

    -- The distance where the flux is HOLD_OVER x the damage's threshold.
    -- A shield a quarter of its hull's size, so the hold near the star drains it and then burns the hull.
    local defense = self.playerShip:get(Constructs.Defense)
    if self:check(defense ~= nil, "the ship has a defense") and defense:getMaxShield() <= 0 then
        defense:setMaxShield(0.25 * self.playerShip:get(CoreComponents.Health):getMaxHealth())
    end
    self:mend()
    local over = 1 + HOLD_SHARE * self:wholeness() / cfg.perSecond
    self.holdR = self.damageR / math.sqrt(over)
    self.expectedRate = StarHeat.damagePerSecond(cfg, self.luminosity, StarHeat.flux(self.luminosity, self.holdR))

    self.steps = {
        { name = "beyond", distance = self.warnR * 1.15 },
        { name = "warning", distance = 0.5 * (self.warnR + self.damageR) },
        { name = "near", distance = self.holdR },
    }
    self.step = 0
    self:nextStep()
end

function StarHeatTest:nextStep()
    self.step = self.step + 1
    local step = self.steps[self.step]
    if not step then return self:startApproach() end
    self:mend()
    self:place(step.distance)
    step.from = HudFeeds.time
    step.whole = nil
    Log.Info("StarHeatTest: held %s, %.4g from the star", step.name, step.distance)
end

---Checks a held step once it is over.
function StarHeatTest:endStep(step)
    local lost = step.whole - self:wholeness()
    local held = HudFeeds.time - step.measureFrom
    if step.name == "beyond" then
        self:check(lost == 0, "beyond the warning's radius: no damage (lost %.2f)", lost)
        self:check(HudFeeds.heat == nil, "beyond the warning's radius: no heat on the HUD")
    elseif step.name == "warning" then
        self:check(lost == 0, "between the radii: no damage (lost %.2f)", lost)
        local heat = HudFeeds.heat
        self:check(heat ~= nil and heat.perSecond == 0 and heat.flux >= heat.warnFlux
            and heat.flux < heat.damageFlux, "between the radii: the HUD's heat feed warns, with no damage")
        self:check(HudFeeds:since("heat") < 0.5, "between the radii: the heat event is new")
    else
        local rate = lost / math.max(held, 1e-6)
        self:check(math.abs(rate - self.expectedRate) <= RATE_SHARE * self.expectedRate,
            "near: damage %.2f a second over %.1f s, configured %.2f", rate, held, self.expectedRate)
        local defense = self.playerShip:get(Constructs.Defense)
        local health = self.playerShip:get(CoreComponents.Health)
        if defense then
            local hullLost = health:getMaxHealth() - health:getCurrentHealth()
            self:check(defense:getCurrentShield() == 0 and hullLost > 0,
                "near: the shield drained, then the hull burnt (shield %.1f / %.1f, hull lost %.1f)",
                defense:getCurrentShield(), defense:getMaxShield(), hullLost)
            self:check(hullLost < lost, "near: the shield took its share first (lost %.1f, the hull %.1f)", lost,
                hullLost)
        end
        self:check(not health:isDestroyed(), "near: the ship survived the hold")
    end
end

function StarHeatTest:holdStep()
    local step = self.steps[self.step]
    self:place(step.distance)
    local t = HudFeeds.time - step.from
    -- The measurement starts after a settling second (the last check's step before the move is over), the
    -- ship whole again.
    if not step.whole and t >= 1 then
        self:mend()
        step.whole, step.measureFrom = self:wholeness(), HudFeeds.time
    end
    local length = step.name == "near" and MEASURE_S + 1 or HOLD_S
    if t >= length then
        self:endStep(step)
        self:nextStep()
    end
end

function StarHeatTest:startApproach()
    self:mend()
    self.approach = { frames = 0, distance = self.warnR * APPROACH_FROM, at = HudFeeds.time }
    self:place(self.approach.distance)
    self.approachWhole = self:wholeness()
end

function StarHeatTest:flyApproach()
    local a = self.approach
    a.frames = a.frames + 1
    local now = HudFeeds.time
    a.distance = self.warnR * APPROACH_FROM - (now - a.at) * APPROACH_SPEED * self.warnR
    self:place(a.distance)
    if not a.warnedAt and HudFeeds.heat ~= nil and HudFeeds:since("heat") < 0.5 then
        a.warnedAt, a.warnedDistance = now, a.distance
    end
    if not a.burntAt and self:wholeness() < self.approachWhole then
        a.burntAt, a.burntDistance = now, a.distance
    end
    if a.burntAt or a.frames > APPROACH_WITHIN or a.distance <= self.damageR * 0.5 then
        self:check(a.warnedAt ~= nil, "the approach: the HUD warned")
        self:check(a.burntAt ~= nil, "the approach: the heat burnt the ship")
        if a.warnedAt and a.burntAt then
            self:check(a.warnedAt < a.burntAt,
                "the approach: the warning came %.1f s before the damage (%.4g out, %.4g)",
                a.burntAt - a.warnedAt, a.warnedDistance, a.burntDistance)
        end
        self:checkZone()
        self:finish()
    end
end

---The star's heat zone: a zone child with a path cost and the warning's radius.
function StarHeatTest:checkZone()
    local found
    for zone in Registry:view(NavigationComponents.PathCost) do
        if zone:get(SpatialComponents.Zone) and ZoneSphere.carrier(zone) == self.star then found = zone end
    end
    self:check(found ~= nil, "the star has a cost zone for navigation")
    if found then
        local r = ZoneSphere.radius(found)
        self:check(r and math.abs(r - self.warnR) <= 1e-6 * self.warnR, "its zone has the warning's radius")
        self:check(found:get(NavigationComponents.PathCost):getCost() == Config.game.starHeat.pathCost,
            "its zone has the configured path cost")
    end
    self:check(StarHeatSystem:statusOf(self.playerShip) ~= nil, "the system reports the ship's heat")
end

function StarHeatTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob or self.finished then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    if not self.star then return self:begin() end
    if self.approach then return self:flyApproach() end
    self:holdStep()
end

return StarHeatTest
