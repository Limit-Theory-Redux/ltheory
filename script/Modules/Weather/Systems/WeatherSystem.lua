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

-- Design: Config/General/WeatherConfig.lua

---Space weather (Config.game.weather): ion storms form in the open space between pairs of the
---system's stations, rage for a while and die down, and the sky stays clear of them for a time
---before the next forms elsewhere. A storm is a sphere zone with a path cost, so navigation plans
---round it, and a `Storm` component; its lightning is a point light that jumps to each strike and
---flashes. Each frame the storms are also handed to the renderer (`RenderCoreSystem.fogVolumes`)
---and the interference at the eye to the post filters.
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
    ---@type { entity: Entity, storm: StormComponent, x: number, y: number, z: number, light: Entity|nil }[]
    self.storms = {}
    -- The stations the storms were placed for: a new scene starts over.
    self.sceneKey = nil
    self.rng = nil
    -- Simulated seconds until the next storm may form, per free slot.
    self.calm = {}
    self.enabled = os.getenv("LTHEORY_NO_WEATHER") == nil
end

function WeatherSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---Hands the storms to the space fog (RenderCoreSystem.fogVolumes), nearest the eye first.
function WeatherSystem:onPreRender()
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    local volumes = RenderCoreSystem.fogVolumes
    local n = 0
    if self.enabled then
        local cfg = Config.game.weather
        for _, s in ipairs(self.storms) do
            local storm = s.storm
            if storm.strength > 0 and Registry:hasEntity(s.entity) then
                n = n + 1
                local v = volumes[n] or {}
                volumes[n] = v
                v.x, v.y, v.z, v.radius = s.x, s.y, s.z, storm.radius
                v.depth = cfg.density * storm.strength * math.sqrt(storm.severity)
                v.seed = storm.seed % 64
                v.flash = self:flashOf(storm)
                local k = storm.strike
                v.sx, v.sy, v.sz, v.reach = s.x + k.x, s.y + k.y, s.z + k.z, storm.radius * 0.4
            end
        end
        local t, l = cfg.tint, cfg.lightning
        RenderCoreSystem.fogVolumeTint[1], RenderCoreSystem.fogVolumeTint[2], RenderCoreSystem.fogVolumeTint[3] = t[1], t[2], t[3]
        RenderCoreSystem.fogVolumeFlash[1], RenderCoreSystem.fogVolumeFlash[2], RenderCoreSystem.fogVolumeFlash[3] = l[1], l[2], l[3]
    end
    for i = #volumes, n + 1, -1 do volumes[i] = nil end
    -- Sensors and the HUD at the eye. No camera (a start still behind its loading view): no eye.
    local fx = RenderCoreSystem.motionFx
    local CameraManager = require("Modules.Cameras.Managers.CameraManager")
    local hasEye = CameraManager:getActiveCameraEntity() ~= nil
    if self.enabled and n > 0 and hasEye then
        local eye = CameraManager:getEye()
        fx.interference, fx.interferenceFlash = self:interferenceAt(eye)
    else
        fx.interference, fx.interferenceFlash = 0, 0
    end
    if n > 4 and hasEye then
        local eye = CameraManager:getEye()
        local function d2(v) return (v.x - eye.x) ^ 2 + (v.y - eye.y) ^ 2 + (v.z - eye.z) ^ 2 end
        table.sort(volumes, function(a, b) return d2(a) < d2(b) end)
    end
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

---A place for a new storm: between two stations, clear of every station and of the other storms.
---@param stations table[]
---@return number|nil x, number y, number z, number radius
function WeatherSystem:placeStorm(stations)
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
    local l = cfg.lightning
    local light = Entity.Create("StormLightning", Physics.Transform(),
        Rendering.PointLight(Color(l[1], l[2], l[3], 1), radius * 0.9, 0))
    light:get(Physics.Transform):setPos(Position(x, y, z))
    self.storms[#self.storms + 1] = { entity = entity, storm = storm, x = x, y = y, z = z, light = light }
    Log.Info("[Weather] an ion storm forms: radius %.0f, severity %.2f, life %.0f s", radius, severity, storm.life)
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
    for i = #self.storms, 1, -1 do self:endStorm(i) end
    self.calm = {}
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
            -- The first storms are already there, part way through their lives.
            local cfg = Config.game.weather
            for _ = 1, cfg.storms do
                local x, y, z, r = self:placeStorm(stations)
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

---Strikes at random inside the storm, at a rate by its strength; the light flashes twice and fades.
---@param s table
---@param dt number
function WeatherSystem:advanceLightning(s, dt)
    local cfg = Config.game.weather
    local storm, rng = s.storm, self.rng
    local strike = storm.strike
    strike.age = strike.age + dt
    storm.nextStrike = storm.nextStrike - dt
    if storm.nextStrike <= 0 then
        local rate = cfg.strikesPerS * storm.severity * storm.strength
        -- Exponential waits: strikes come in clusters and lulls.
        storm.nextStrike = rate > 0 and -math.log(1 - rng:getUniform() * 0.999) / rate or 5
        if rate > 0 then
            local r = storm.radius * 0.7 * rng:getUniform() ^ 0.5
            local u, v = rng:getUniformRange(-1, 1), rng:getUniformRange(0, 2 * math.pi)
            local w = math.sqrt(1 - u * u)
            strike.x, strike.y, strike.z = r * w * math.cos(v), r * u, r * w * math.sin(v)
            strike.age = 0
            if s.light and Registry:hasEntity(s.light) then
                s.light:get(Physics.Transform):setPos(Position(s.x + strike.x, s.y + strike.y, s.z + strike.z))
            end
        end
    end
    if s.light and Registry:hasEntity(s.light) then
        s.light:get(Rendering.PointLight):setIntensity(self:flashOf(storm) * 6)
    end
end

---The lightning's flash now (0..1+): a bright stroke, a second one just after, fading.
---@param storm StormComponent
---@return number
function WeatherSystem:flashOf(storm)
    local t = storm.strike.age
    local len = Config.game.weather.flashS
    if t >= len then return 0 end
    local k = t / len
    local second = t > 0.08 * len and t < 0.22 * len and 0.8 or 0
    return math.max((1 - k) ^ 2, second * (1 - k))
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
