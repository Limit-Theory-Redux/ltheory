local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Constructs = require("Modules.Constructs.Components")
local Rendering = require("Modules.Rendering.Components")
local CoreComponents = require("Modules.Core.Components")
local SpatialComponents = require("Modules.Spatial.Components")
local SpatialEntities = require("Modules.Spatial.Entities")
local NavigationComponents = require("Modules.Navigation.Components")
local StormComponent = require("Modules.Weather.Components.StormComponent")
local StormShape = require("Modules.Weather.Managers.StormShape")
local StormLightningSystem = require("Modules.Weather.Systems.StormLightningSystem")

-- Design: Config/General/WeatherConfig.lua

-- How far a strike lights the ships round it, as a share of the storm's radius.
local STRIKE_LIGHT = 0.25
-- ... and how brightly at a strike's peak.
local STRIKE_INTENSITY = 6

---Space weather (Config.game.weather): ion storms form in the open space between pairs of the
---system's stations, rage for a while and die down, and the sky stays clear of them for a time
---before the next forms elsewhere. A storm is a sphere zone with a path cost, so navigation plans
---round it, and a `Storm` component. What it looks like comes from its seed (`StormShape`). Now and
---then a discharge runs through it (`StormLightningSystem`), and round an eye inside it small ones do.
---Each frame the storms are also handed to the renderer (`RenderCoreSystem:setStorms`) and the
---interference at the eye to the post filters.
---
---The queries answer for a point or a straight leg, each a loop over the handful of storms:
---`severityAt`, `driveCapAt` and `deflectionAt` (a travel drive inside one), `slowdownAlong` (how much
---longer a straight leg through them takes), `interferenceAt` (sensors), `premiumAt` (what a station
---near one bids on top).
---@class WeatherSystem
---@overload fun(self: WeatherSystem): WeatherSystem class internal
---@overload fun(): WeatherSystem class external
local WeatherSystem = Class("WeatherSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function WeatherSystem:registerVars()
    ---@type { entity: Entity, storm: StormComponent, shape: StormShape,
    ---        x: number, y: number, z: number, light: Entity|nil, rng: RNG }[]
    self.storms = {}
    -- The stations the storms were placed for: a new scene starts over.
    self.sceneKey = nil
    self.rng = nil
    -- The sparks' own: they depend on where the eye is, which must not shift the storms to come
    self.sparkRng = nil
    -- Simulated seconds until the next storm may form, per free slot.
    self.calm = {}
    -- Simulated seconds until the next small discharge near an eye inside a storm.
    self.nextSpark = 0
    self.enabled = os.getenv("LTHEORY_NO_WEATHER") == nil
end

function WeatherSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---Hands the storms to the space fog (`RenderCoreSystem:setStorms`) and the interference at the eye to
---the post filters.
function WeatherSystem:onPreRender()
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    local CameraManager = require("Modules.Cameras.Managers.CameraManager")
    -- No camera (a start still behind its loading view): no eye.
    local eye = CameraManager:getActiveCameraEntity() ~= nil and CameraManager:getEye() or nil
    local shown = {}
    if self.enabled and eye then
        for _, s in ipairs(self.storms) do
            local storm = s.storm
            if storm.strength > 0 and Registry:hasEntity(s.entity) then
                local d2 = (s.x - eye.x) ^ 2 + (s.y - eye.y) ^ 2 + (s.z - eye.z) ^ 2
                shown[#shown + 1] = {
                    shape = s.shape, x = s.x, y = s.y, z = s.z, radius = storm.radius, age = storm.age,
                    -- A milder storm is thinner
                    strength = storm.strength * (0.6 + 0.4 * storm.severity),
                    strike = StormLightningSystem:lightOf(s, self:flashOf(storm), d2 < storm.radius ^ 2),
                }
            end
        end
    end
    if eye then RenderCoreSystem:setStorms(shown, eye) end
    local fx = RenderCoreSystem.motionFx
    fx.interference, fx.interferenceFlash = 0, 0
    if #shown > 0 then fx.interference, fx.interferenceFlash = self:interferenceAt(eye) end
end

---The stations and where they are.
---@return { x: number, y: number, z: number, id: integer }[]
local function stationPoints()
    local points = {}
    for entity in Registry:view(Constructs.SpaceStation) do
        local rbc = entity:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        if body then
            local p = body:getPos()
            points[#points + 1] = { x = p.x, y = p.y, z = p.z, id = entity.id }
        end
    end
    table.sort(points, function(a, b) return a.id < b.id end)
    return points
end

---Where the player's ship is; nil while there is none.
---@return Position|nil
local function playerAt()
    local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    local rbc = ship and Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    return body and body:getPos() or nil
end

---A place for a new storm: between two stations, clear of every station and of the other storms.
---@param stations table[]
---@param away Position|nil A point its interference doesn't reach either
---@return number|nil x, number y, number z, number radius
function WeatherSystem:placeStorm(stations, away)
    local cfg = Config.game.weather
    local rng = self.rng
    for _ = 1, 24 do
        local a = stations[rng:getInt(1, #stations)]
        local b = stations[rng:getInt(1, #stations)]
        if a ~= b then
            local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            local radius = d * rng:getUniformRange(cfg.radiusShare[1], cfg.radiusShare[2])
            -- Somewhere along the middle of the way, a little off the straight line.
            local t = rng:getUniformRange(0.4, 0.6)
            local off = radius * 0.5
            local x = a.x + dx * t + rng:getUniformRange(-off, off)
            local y = a.y + dy * t + rng:getUniformRange(-off, off)
            local z = a.z + dz * t + rng:getUniformRange(-off, off)
            local clear = true
            local gap = d * cfg.stationGap
            for _, s in ipairs(stations) do
                local sx, sy, sz = s.x - x, s.y - y, s.z - z
                if math.sqrt(sx * sx + sy * sy + sz * sz) < radius + gap then clear = false break end
            end
            for _, other in ipairs(self.storms) do
                local ox, oy, oz = other.x - x, other.y - y, other.z - z
                if math.sqrt(ox * ox + oy * oy + oz * oz) < radius + other.storm.radius then clear = false break end
            end
            if clear and away then
                local px, py, pz = away.x - x, away.y - y, away.z - z
                clear = math.sqrt(px * px + py * py + pz * pz) > radius * (1 + cfg.interferenceReach)
            end
            if clear and radius > 0 then return x, y, z, radius end
        end
    end
    return nil
end

---Forms a storm: its zone (with the path cost) and its lightning's light.
---@param x number
---@param y number
---@param z number
---@param radius number
---@param severity number|nil 0..1 (random within the config's range when nil)
---@param life number|nil Simulated seconds (random within the config's range when nil)
---@return Entity
function WeatherSystem:formStorm(x, y, z, radius, severity, life)
    local cfg = Config.game.weather
    local rng = self.rng or RNG.Create(1)
    severity = severity or rng:getUniformRange(cfg.severity[1], cfg.severity[2])
    local entity = SpatialEntities.Zone()
    local shape = entity:get(SpatialComponents.Shape)
    shape:setShape(Enums.ZoneShape.Sphere)
    shape:setRadius(radius)
    entity:get(Physics.Transform):setPos(Position(x, y, z))
    -- The full cost from the start: a cost that changed with the storm's strength would make every
    -- ship plan again each time.
    entity:add(NavigationComponents.PathCost(cfg.pathCost * severity))
    entity:add(CoreComponents.Tag("storm"))
    local storm = StormComponent({
        radius = radius, severity = severity, seed = rng:get31() % 4096,
        life = life or rng:getUniformRange(cfg.lifeS[1], cfg.lifeS[2]),
    })
    entity:add(storm)
    -- Its strikes' own generator: drawn from the storms' one, they would move the storms after it
    local strikes = RNG.Create(storm.seed + 1)
    storm.nextStrike = strikes:getUniform() * cfg.strikeEveryS[2]
    local look = StormShape.roll(storm.seed)
    local l = look.palette.bolt
    local light = Entity.Create("StormStrikeLight", Physics.Transform(),
        Rendering.PointLight(Color(l[1], l[2], l[3], 1), radius * STRIKE_LIGHT, STRIKE_INTENSITY))
    -- A strike may pass right by a hull
    light:get(Rendering.PointLight):setLimited(true)
    light:get(Rendering.PointLight):setDim(0)
    light:get(Physics.Transform):setPos(Position(x, y, z))
    local record = { entity = entity, storm = storm, shape = look, x = x, y = y, z = z, light = light, rng = strikes }
    self.storms[#self.storms + 1] = record
    StormLightningSystem:plan(record)
    Log.Info("[Weather] an ion storm forms: %s, radius %.0f, severity %.2f, life %.0f s", look.form, radius, severity,
        storm.life)
    return entity
end

---@param index integer
function WeatherSystem:endStorm(index)
    local s = table.remove(self.storms, index)
    if Registry:hasEntity(s.entity) then Registry:destroyEntity(s.entity) end
    if s.light and Registry:hasEntity(s.light) then Registry:destroyEntity(s.light) end
end

---Clears the storms, for a new scene or a test.
function WeatherSystem:clear()
    StormLightningSystem:clear()
    for i = #self.storms, 1, -1 do self:endStorm(i) end
    self.calm = {}
    -- The renderer's too: it draws on through a jump, which holds the frames that would tell it
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    RenderCoreSystem:setStorms({}, Position())
    RenderCoreSystem.motionFx.interference, RenderCoreSystem.motionFx.interferenceFlash = 0, 0
end

---Starts over when the scene's stations changed (a new game, a regenerated system).
---@return table[]|nil stations
function WeatherSystem:checkScene()
    local stations = stationPoints()
    local key = #stations > 0 and (stations[1].id .. ":" .. #stations) or nil
    if key ~= self.sceneKey then
        -- The old scene's storms end: their zones and lights go (those already gone with their
        -- registry are passed over).
        self:clear()
        self.sceneKey = key
        if key then
            local seed = 0
            for _, s in ipairs(stations) do seed = (seed * 31 + math.floor(math.abs(s.x) + math.abs(s.z))) % 2147483647 end
            self.rng = RNG.Create(seed + 1)
            self.sparkRng = RNG.Create(seed + 2)
            -- The first storms are already there, part way through their lives; none where the player
            -- comes into the scene.
            local cfg = Config.game.weather
            local away = playerAt()
            for _ = 1, cfg.storms do
                local x, y, z, r = self:placeStorm(stations, away)
                if x then
                    local e = self:formStorm(x, y, z, r)
                    local storm = e:get(StormComponent)
                    storm.age = self.rng:getUniformRange(cfg.rampS, storm.life * 0.5)
                end
            end
        end
    end
    return key and stations or nil
end

---@param e EventData
function WeatherSystem:onPreSim(e)
    if not self.enabled then return end
    local dt = e:deltaTime()
    if dt <= 0 then return end
    local stations = self:checkScene()
    if not stations or #stations < 2 then return end
    local cfg = Config.game.weather

    for i = #self.storms, 1, -1 do
        local s = self.storms[i]
        local storm = s.storm
        if not Registry:hasEntity(s.entity) then
            table.remove(self.storms, i)
        else
            storm.age = storm.age + dt
            local ramp = cfg.rampS
            storm.strength = math.max(0, math.min(1, storm.age / ramp, (storm.life - storm.age) / ramp))
            if storm.age >= storm.life then
                Log.Info("[Weather] an ion storm dies down")
                self:endStorm(i)
                self.calm[#self.calm + 1] = self.rng:getUniformRange(cfg.clearS[1], cfg.clearS[2])
            else
                self:advanceLightning(s, dt)
            end
        end
    end

    self:advanceSparks(dt)

    -- New storms after the calm.
    for i = #self.calm, 1, -1 do
        self.calm[i] = self.calm[i] - dt
        if self.calm[i] <= 0 then
            local x, y, z, r = self:placeStorm(stations)
            if x then
                table.remove(self.calm, i)
                self:formStorm(x, y, z, r)
            else
                self.calm[i] = 60
            end
        end
    end
end

---Sets a strike off now and then (`strikeEveryS`, less often in a milder storm); its light flashes with
---it.
---@param s table
---@param dt number
function WeatherSystem:advanceLightning(s, dt)
    local cfg = Config.game.weather
    local storm, rng = s.storm, s.rng
    local strike = storm.strike
    strike.age = strike.age + dt
    storm.nextStrike = storm.nextStrike - dt
    if storm.nextStrike <= 0 then
        local force = storm.severity * storm.strength
        storm.nextStrike = rng:getUniformRange(cfg.strikeEveryS[1], cfg.strikeEveryS[2]) / math.max(force, 0.5)
        if force > 0.1 then
            strike.x, strike.y, strike.z = StormLightningSystem:strike(s)
            strike.age = 0
            if s.light and Registry:hasEntity(s.light) then
                s.light:get(Physics.Transform):setPos(Position(s.x + strike.x, s.y + strike.y, s.z + strike.z))
            end
        end
    end
    if s.light and Registry:hasEntity(s.light) then
        s.light:get(Rendering.PointLight):setDim(self:flashOf(storm))
    end
end

---Small discharges round an eye inside a storm, the more often the stronger the storm is there.
---@param dt number
function WeatherSystem:advanceSparks(dt)
    StormLightningSystem:advance(dt, function(age) return self:flashAt(age) end)
    local CameraManager = require("Modules.Cameras.Managers.CameraManager")
    if #self.storms == 0 or CameraManager:getActiveCameraEntity() == nil then return end
    local eye = CameraManager:getEye()
    local severity, s = self:severityAt(eye)
    if not s or severity < 0.05 then return end
    self.nextSpark = self.nextSpark - dt * (0.4 + 0.6 * severity)
    if self.nextSpark > 0 then return end
    local every = Config.game.weather.sparkEveryS
    local rng = self.sparkRng or RNG.Create(1)
    self.sparkRng = rng
    self.nextSpark = rng:getUniformRange(every[1], every[2])
    StormLightningSystem:spark(s, eye, rng)
end

---How bright a discharge is `age` seconds after it began (0..1): a bright stroke, a second one just
---after, fading.
---@param age number
---@return number
function WeatherSystem:flashAt(age)
    local len = Config.game.weather.flashS
    if age >= len then return 0 end
    local k = age / len
    local second = k > 0.08 and k < 0.22 and 0.8 or 0
    return math.max((1 - k) ^ 2, second * (1 - k))
end

---A storm's lightning now (0..1): its last strike's flash.
---@param storm StormComponent
---@return number
function WeatherSystem:flashOf(storm)
    return self:flashAt(storm.strike.age)
end

---The storms now, for drawing and for tests.
---@return table[]
function WeatherSystem:getStorms()
    return self.storms
end

---How strong the weather is at a point (0..1): the worst storm there.
---@param pos Position|Vec3d
---@return number severity
---@return table|nil storm The storm it is in
function WeatherSystem:severityAt(pos)
    local worst, at = 0, nil
    for _, s in ipairs(self.storms) do
        local dx, dy, dz = pos.x - s.x, pos.y - s.y, pos.z - s.z
        local d2 = dx * dx + dy * dy + dz * dz
        if d2 < s.storm.radius * s.storm.radius then
            local sev = s.storm:severityAt(math.sqrt(d2))
            if sev > worst then worst, at = sev, s end
        end
    end
    return worst, at
end

---The share of its speed a travel drive reaches at a point (1 outside the storms).
---@param pos Position
---@return number
function WeatherSystem:driveCapAt(pos)
    local sev = self:severityAt(pos)
    if sev <= 0 then return 1 end
    return 1 - (1 - Config.game.weather.driveCap) * sev
end

---The sideways push on a travel drive at a point, as a share of its thrust, along a direction that
---swirls round the storm's centre (across `fwd` and the way to the centre); nil outside the storms.
---@param pos Position
---@param fwd Vec3f The way the ship flies
---@return number|nil x, number y, number z
function WeatherSystem:deflectionAt(pos, fwd)
    local sev, s = self:severityAt(pos)
    if not s then return nil end
    local cx, cy, cz = s.x - pos.x, s.y - pos.y, s.z - pos.z
    -- Across the way it flies and the way to the centre: round the storm.
    local x, y, z = fwd.y * cz - fwd.z * cy, fwd.z * cx - fwd.x * cz, fwd.x * cy - fwd.y * cx
    local l = math.sqrt(x * x + y * y + z * z)
    if l < 1e-9 then return nil end
    local k = Config.game.weather.deflect * sev / l
    return x * k, y * k, z * k
end

---How much longer a straight leg from a to b takes through the storms (1 for none): the share of
---the leg inside each storm is slowed by its severity, as a flown ship's drive would be.
---@param a Position
---@param b Position
---@return number factor >= 1
function WeatherSystem:slowdownAlong(a, b)
    local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if len < 1e-9 or #self.storms == 0 then return 1 end
    local slow = Config.game.weather.virtualSlow
    local factor = 1
    for _, s in ipairs(self.storms) do
        -- The chord of the leg through the storm's sphere.
        local t = ((s.x - a.x) * dx + (s.y - a.y) * dy + (s.z - a.z) * dz) / (len * len)
        local px, py, pz = a.x + dx * t - s.x, a.y + dy * t - s.y, a.z + dz * t - s.z
        local miss2 = px * px + py * py + pz * pz
        local r = s.storm.radius
        if miss2 < r * r then
            local half = math.sqrt(r * r - miss2) / len
            local inside = math.max(0, math.min(1, t + half) - math.max(0, t - half))
            local sev = s.storm:severityAt(math.sqrt(miss2))
            factor = factor + inside * sev * (1 / slow - 1)
        end
    end
    return factor
end

---Sensors and the HUD at a point (0..1): the storms' interference, which reaches a little out of
---their edge, with the lightning's flashes on top.
---@param pos Position
---@return number interference
---@return number flash The nearest storm's lightning, as seen from here (0..1)
function WeatherSystem:interferenceAt(pos)
    local cfg = Config.game.weather
    local best, flash = 0, 0
    for _, s in ipairs(self.storms) do
        local dx, dy, dz = pos.x - s.x, pos.y - s.y, pos.z - s.z
        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
        local reach = s.storm.radius * (1 + cfg.interferenceReach)
        if d < reach then
            local k = 1 - d / reach
            local i = cfg.interference * s.storm.strength * s.storm.severity * math.min(1, k * 1.6)
            if i > best then best, flash = i, self:flashOf(s.storm) * math.min(1, k * 2) end
        end
    end
    return best, flash
end

---How much more a station at a point bids for what it needs, the storms near it being what they
---are (0 for none): up to the config's `premium` within `premiumReach` storm radii of a storm.
---@param pos Position
---@return number
function WeatherSystem:premiumAt(pos)
    local cfg = Config.game.weather
    local best = 0
    for _, s in ipairs(self.storms) do
        local dx, dy, dz = pos.x - s.x, pos.y - s.y, pos.z - s.z
        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
        local reach = s.storm.radius * cfg.premiumReach
        if d < reach then
            best = math.max(best, cfg.premium * s.storm.strength * s.storm.severity * (1 - d / reach))
        end
    end
    return best
end

return WeatherSystem()
