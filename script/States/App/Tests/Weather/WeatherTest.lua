-- Checks the ion storms' queries (WeatherSystem): how strong a storm is through its sphere, what it
-- does to a travel drive inside it (the cap, the push across its way), how much longer a virtual
-- ship's leg through it takes, how far its interference reaches, the premium of a station near it,
-- that it carries a path cost for the planner, and that its lightning flashes and fades. Logs each
-- failed check and ends with a failure exit code.

local Application          = require("States.Application")
local Registry             = require("Core.ECS.Registry")
local NavigationComponents = require("Modules.Navigation.Components")
local WeatherSystem        = require("Modules.Weather.Systems.WeatherSystem")
local StormComponent       = require("Modules.Weather.Components.StormComponent")
local RenderingComponents  = require("Modules.Rendering.Components")

---@class WeatherTest: Application
local WeatherTest = Subclass("WeatherTest", Application)

local RADIUS = 1000

function WeatherTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("WeatherTest: %s failed", what)
    end
end

local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-6) end

function WeatherTest:checkStrength()
    local cfg = Config.game.weather
    local cap = WeatherSystem:driveCapAt(Position(0, 0, 0))
    self:check(near(WeatherSystem:severityAt(Position(0, 0, 0)), 1), "full severity in the middle")
    self:check(near(cap, cfg.driveCap), "a drive in the middle reaches the cap's share of its speed")
    local half = WeatherSystem:severityAt(Position(RADIUS * 0.5, 0, 0))
    self:check(half > 0 and half < 1, "less severe half way out")
    self:check(WeatherSystem:severityAt(Position(RADIUS * 1.01, 0, 0)) == 0, "nothing outside")
    self:check(WeatherSystem:driveCapAt(Position(RADIUS * 2, 0, 0)) == 1, "a drive outside is not capped")
end

function WeatherTest:checkDeflection()
    local fwd = Vec3f(0, 0, 1)
    local x, y, z = WeatherSystem:deflectionAt(Position(RADIUS * 0.5, 0, 0), fwd)
    self:check(x ~= nil, "a push inside")
    if x then
        self:check(near(x * fwd.x + y * fwd.y + z * fwd.z, 0, 1e-9), "the push is across the way it flies")
        self:check(math.sqrt(x * x + y * y + z * z) <= Config.game.weather.deflect + 1e-9, "the push is at most the config's")
    end
    self:check(WeatherSystem:deflectionAt(Position(RADIUS * 3, 0, 0), fwd) == nil, "no push outside")
end

function WeatherTest:checkLegs()
    local through = WeatherSystem:slowdownAlong(Position(-3 * RADIUS, 0, 0), Position(3 * RADIUS, 0, 0))
    local graze = WeatherSystem:slowdownAlong(Position(-3 * RADIUS, RADIUS * 0.9, 0), Position(3 * RADIUS, RADIUS * 0.9, 0))
    local clear = WeatherSystem:slowdownAlong(Position(-3 * RADIUS, 2 * RADIUS, 0), Position(3 * RADIUS, 2 * RADIUS, 0))
    self:check(through > 1, "a leg through the middle takes longer")
    self:check(graze > 1 and graze < through, "a leg that grazes it takes less longer than one through it")
    self:check(clear == 1, "a leg that misses it is as long as ever")
end

function WeatherTest:checkReach()
    local cfg = Config.game.weather
    local inside = WeatherSystem:interferenceAt(Position(0, 0, 0))
    local edge = WeatherSystem:interferenceAt(Position(RADIUS * (1 + cfg.interferenceReach * 0.5), 0, 0))
    local far = WeatherSystem:interferenceAt(Position(RADIUS * (1 + cfg.interferenceReach) * 1.01, 0, 0))
    self:check(near(inside, cfg.interference), "full interference in the middle")
    self:check(edge > 0, "interference reaches out of the edge")
    self:check(far == 0, "no interference beyond its reach")
    self:check(WeatherSystem:premiumAt(Position(RADIUS * 1.2, 0, 0)) > 0, "a station near it bids a premium")
    self:check(WeatherSystem:premiumAt(Position(RADIUS * cfg.premiumReach * 1.01, 0, 0)) == 0, "a station far from it bids none")
end

function WeatherTest:checkZone(entity)
    local cost = entity:get(NavigationComponents.PathCost)
    self:check(cost ~= nil and cost:getCost() > 0, "the storm carries a path cost")
end

function WeatherTest:checkLightning(s)
    local storm = s.storm
    -- Strikes come at once when one is due.
    storm.nextStrike = 0
    WeatherSystem:advanceLightning(s, 0.01)
    self:check(WeatherSystem:flashOf(storm) > 0.5, "a strike flashes")
    local inside = storm.strike.x ^ 2 + storm.strike.y ^ 2 + storm.strike.z ^ 2 <= storm.radius ^ 2
    self:check(inside, "a strike is inside the storm")
    self:check(storm.nextStrike >= Config.game.weather.strikeEveryS[1], "the next strike is a good while off")
    local d = s.discharge
    self:check(d ~= nil and #d.path == 18 and #d.light == 6, "a strike has a channel that lights the gas")
    local light = s.light:get(RenderingComponents.PointLight)
    self:check(light:isLimited() and light:getDim() > 0.5, "a strike lights what is near it, up to a limit")
    storm.strike.age = Config.game.weather.flashS
    self:check(WeatherSystem:flashOf(storm) == 0, "the flash is over after its time")
end

---A scene's first storms keep clear of where the player is, their interference too.
function WeatherTest:checkAway()
    local cfg = Config.game.weather
    local rng, storms = WeatherSystem.rng, WeatherSystem.storms
    WeatherSystem.rng, WeatherSystem.storms = RNG.Create(5), {}
    local pair = { { x = -RADIUS, y = 0, z = 0, id = 1 }, { x = RADIUS, y = 0, z = 0, id = 2 } }
    self:check(WeatherSystem:placeStorm(pair) ~= nil, "a storm forms between two stations")
    self:check(WeatherSystem:placeStorm(pair, Position(0, 0, 0)) == nil, "none where the player is between them")
    local four = { pair[1], pair[2], { x = 0, y = 0, z = 3 * RADIUS, id = 3 }, { x = 0, y = 4 * RADIUS, z = 0, id = 4 } }
    local placed, reached = 0, 0
    for _ = 1, 200 do
        local x, y, z, r = WeatherSystem:placeStorm(four, Position(0, 0, 0))
        if x then
            placed = placed + 1
            if math.sqrt(x * x + y * y + z * z) <= r * (1 + cfg.interferenceReach) then reached = reached + 1 end
        end
    end
    self:check(placed > 0 and reached == 0, "elsewhere they form, and none reaches the player")
    WeatherSystem.rng, WeatherSystem.storms = rng, storms
end

---How often a storm strikes does not move the storms that form after it.
function WeatherTest:checkOrder()
    local function second(strikes)
        WeatherSystem.rng = RNG.Create(11)
        WeatherSystem:formStorm(0, 0, 0, RADIUS)
        local first = WeatherSystem:getStorms()[#WeatherSystem:getStorms()]
        for _ = 1, strikes do
            first.storm.nextStrike = 0
            WeatherSystem:advanceLightning(first, 0.01)
        end
        return WeatherSystem:formStorm(0, 0, 0, RADIUS):get(StormComponent)
    end
    local a, b = second(0), second(3)
    self:check(a.seed == b.seed and near(a.severity, b.severity) and near(a.life, b.life),
        "the next storm is the same however often the first struck")
end

---A storm's look comes from its seed alone, and storms differ.
function WeatherTest:checkShapes()
    local StormShape = require("Modules.Weather.Managers.StormShape")
    local a, b = StormShape.roll(12), StormShape.roll(12)
    self:check(a.form == b.form and a.wind == b.wind and a.palette == b.palette and near(a.z.x, b.z.x),
        "the same seed gives the same storm")
    local forms, palettes = {}, {}
    for seed = 1, 60 do
        local s = StormShape.roll(seed)
        forms[s.form], palettes[s.palette] = true, true
        local x, y, z = s:axes(100)
        if not near(x:dot(y), 0, 1e-5) or not near(x:dot(z), 0, 1e-5) or not near(x:dot(x), 1, 1e-5) then
            self:check(false, "a turned storm keeps its axes square")
        end
        local tx, ty, tz = s:along(0.4, 0.2, 0.1)
        if not near(tx * tx + ty * ty + tz * tz, 1, 1e-6) then self:check(false, "a way along the gas is a unit") end
    end
    self:check(forms.arms and forms.rope and forms.eye, "every form comes up")
    local n = 0
    for _ in pairs(palettes) do n = n + 1 end
    self:check(n == 3, "every colour comes up")
end

---A station near a storm pays the premium on its inputs wherever the line it feeds can afford it.
function WeatherTest:checkBidPremium()
    local MarketMakerSystem = require("Modules.Economy.Systems.MarketMakerSystem")
    local referencePrice = MarketMakerSystem.referencePrice
    local outputWorth = 1000
    MarketMakerSystem.referencePrice = function() return outputWorth end
    local production = { getLines = function() return { { recipe = {
        inputs = { { item = { id = 1 }, count = 1 } }, outputs = { { item = { id = 2 }, count = 1 } } } } } end }
    local needed, bids = { [1] = true }, { [1] = 100 }
    local calm = MarketMakerSystem:inputPrices(nil, production, needed, bids, 1)[1]
    local stormy = MarketMakerSystem:inputPrices(nil, production, needed, bids, 1.25)[1]
    self:check(calm == 100 and stormy == 125, "a storm raises a bid the line can afford")
    outputWorth = 50
    local poor = MarketMakerSystem:inputPrices(nil, production, needed, bids, 1.25)[1]
    self:check(poor <= 50, "the premium never bids past what the line's cycle is worth")
    MarketMakerSystem.referencePrice = referencePrice
end

---A virtual ship's leg is a jump when a flown ship would take its drive on it.
function WeatherTest:checkVirtualJumps()
    local DormantShipSystem = require("Modules.Presence.Systems.DormantShipSystem")
    local Constructs = require("Modules.Constructs.Components")
    local PlanFlight = require("Shared.Helpers.PlanFlight")
    local profile = { maxSpeed = 2 }
    local profileComponent = { getProfile = function() return profile end }
    local function shipWith(drive)
        return { get = function(_, kind)
            if kind == Constructs.TravelDrive then return drive end
            if kind == Constructs.FlightProfile then return profileComponent end
        end }
    end
    local shortest = PlanFlight.driveMinLength(profile)
    self:check(DormantShipSystem:legJumps(shipWith({}), shortest * 1.01), "a leg past the drive's shortest jumps")
    self:check(not DormantShipSystem:legJumps(shipWith({}), shortest * 0.99), "a shorter leg does not")
    self:check(not DormantShipSystem:legJumps(shipWith(nil), shortest * 10), "a ship with no drive never jumps")
end

function WeatherTest:onInit()
    self.passed, self.failed = 0, 0
    WeatherSystem.rng = RNG.Create(7)
    local entity = WeatherSystem:formStorm(0, 0, 0, RADIUS, 1, 1000)
    local storm = entity:get(StormComponent)
    storm.strength = 1
    local s = WeatherSystem:getStorms()[#WeatherSystem:getStorms()]
    self:checkStrength()
    self:checkDeflection()
    self:checkLegs()
    self:checkReach()
    self:checkBidPremium()
    self:checkVirtualJumps()
    self:checkZone(entity)
    self:checkLightning(s)
    self:checkAway()
    self:checkOrder()
    self:checkShapes()
    WeatherSystem:clear()
    self:check(not Registry:hasEntity(entity), "a storm that ends leaves no zone")
    Log.Info("WeatherTest: %d passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return WeatherTest
