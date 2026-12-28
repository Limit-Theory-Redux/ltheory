local ffi                 = require("ffi")
local Registry            = require("Core.ECS.Registry")
local Entity              = require("Core.ECS.Entity")
local QuickProfiler       = require("Shared.Tools.QuickProfiler")
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local Rendering           = require("Modules.Rendering.Components")
local Constructs          = require("Modules.Constructs.Components")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local AsteroidMeshPool    = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local AsteroidSpinSystem  = require("Modules.CelestialObjects.Systems.AsteroidSpinSystem")
local AsteroidPockets     = require("Modules.CelestialObjects.Systems.AsteroidPockets")
local DenseFields         = require("Modules.CelestialObjects.Managers.DenseFields")
local UserSettings        = require("Shared.UserSettings")
local Pipelines           = require("Render.Pipelines")
local GroundNoise         = require("Modules.CelestialObjects.GroundNoise")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local StreakStrips        = require("Shared.Helpers.StreakStrips")

---Asteroid debris: the small rocks, gravel and motes round the camera inside an
---asteroid belt or ring, so a field reads as a field at ship scale and not as
---mountains 100 km apart (doc/script/asteroid-debris.md).
---
---Everything is drawn from the GPU: each rock tier is a cube of slots that
---wraps round the camera (include/asteroid_debris.glsl), each slot's copy
---near the camera hashed into a rock of its own. Where a field has rocks, in
---clusters, and in rubble round the big rocks nearby, is decided per rock in
---the vertex shader; nothing is stored or simulated per rock, and nothing has
---a physics body. Per frame the CPU only finds the field round the camera and
---the big rocks near it, and culls each tier's cube in boxes (its buckets)
---against the view, splitting them into a near list (finer mesh) and a far
---one. Shapes and surfaces are the field's own small rocks (its palette).
---
---The game enables it for every game (LTheoryRedux:setupScenario) and disables
---it when the game ends; Settings > Graphics > Asteroid Detail picks the
---quality (Config.render.asteroidDebris.qualities), Off draws nothing.
---@class AsteroidDebrisSystem
---@overload fun(self: AsteroidDebrisSystem): AsteroidDebrisSystem class internal
---@overload fun(): AsteroidDebrisSystem class external
local AsteroidDebrisSystem = Class("AsteroidDebrisSystem", function(self)
    self:registerVars()
end)

local MOTE_SEGMENTS = 6
-- What decides where the rocks are (setDebugMode; 0 normal)
local debugMode = 0

---Debug view of what decides where the rocks are, drawn with the placement's
---debug shader: 1 every slot is there wherever the field is, 2 only the band
---decides, 3 only the clusters, 4 only the rubble round the big rocks
---(include/asteroid_debris DB_DEBUG); 0 the normal placement.
---@param mode integer
function AsteroidDebrisSystem.setDebugMode(mode)
    debugMode = mode
end

local function smoothstep(a, b, x)
    local t = math.min(1, math.max(0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
end
-- The noise lattice's period in lattice cells (include/asteroid_debris dbNoise)
local NOISE_PERIOD = 1024

---@private
function AsteroidDebrisSystem:registerVars()
    self.profiler = QuickProfiler("AsteroidDebrisSystem", false, false, true)
    self.cpuMs = 0         -- measured CPU time (ms) since the last report, while measuring
    self.entity = nil      ---@type Entity|nil
    self.game = nil
    self.subscription = nil
    self.qualityOverride = nil ---@type string|nil a quality name for a test, over the setting
    self.skip = {}         -- for measuring: parts not drawn (`rocks`, `motes`, `shadows` = true)
end

---Start drawing debris round the camera in `game` (its `playerShip` is kept clear).
---@param game table
function AsteroidDebrisSystem:enable(game)
    self.game = game
    if not self.subscription then
        -- Subscribed once: a regenerate disables and enables within one frame
        self.subscription = EventBus:subscribe(Event.PreRender, self, self.onPreRender)
    end
    if not self.entity then
        local debris = CelestialComponents.AsteroidDebris()
        local render = Rendering.Render(function(_, blendMode) self:render(debris, blendMode) end,
            { BlendMode.Disabled, BlendMode.Additive })
        render:setShadowFn(function(_, pass, cascade) self:drawShadows(debris, pass, cascade) end)
        self.entity = Entity.Create("AsteroidDebris", debris, render)
    end
end

---Stop and drop everything.
function AsteroidDebrisSystem:disable()
    if self.entity and self.entity:isValid() then Registry:destroyEntity(self.entity) end
    self.entity = nil
    self.game = nil
end

---Draw at quality `name` (a key of Config.render.asteroidDebris.qualities, or
---"Off") whatever the setting, or follow the setting again (nil). For
---measuring, parts can be left out: `skip` = { rocks = true, motes = true,
---shadows = true }, any of them.
---@param name string|nil
---@param skip table|nil
function AsteroidDebrisSystem:setQualityOverride(name, skip)
    self.skip = skip or {}
    self.qualityOverride = name
end

---The sphere round the player's ship that the rubble (AsteroidRubbleSystem)
---draws its rocks in, `radius` units (0: none): the tiers of its size leave it
---to the rubble.
---@param radius number
function AsteroidDebrisSystem:setRubbleSphere(radius)
    local debris = self.entity and self.entity:isValid() and self.entity:get(CelestialComponents.AsteroidDebris)
    if debris then debris.rubbleRadius = radius end
end

---Measure the CPU time each frame takes (QuickProfiler), for `report`.
---@param on boolean
function AsteroidDebrisSystem:measure(on)
    self.profiler = QuickProfiler("AsteroidDebrisSystem", on, false, true)
    self.cpuMs = 0
end

---The quality in effect: its name, or nil when off.
---@return string|nil
function AsteroidDebrisSystem:currentQuality()
    local name = self.qualityOverride
    if not name then
        local entry = UserSettings.asteroidDetails[GameState.render.asteroidDetail or 1]
        name = entry and entry.quality
    end
    if not name or not Config.render.asteroidDebris.qualities[name] then return nil end
    return name
end

-- Shaders and their parameter block, made on first use
local rockShader, moteShader, shadowShader, placeShader, placeDebugShader, ParamsType, PlaceType, rockMatGroup
---@type PipelineState
local PlaceState = { vertex = VertexLayout.Fullscreen }
-- The star's shadow casters: depth along the light, both faces (RenderCoreSystem:starShadows)
---@type PipelineState
local ShadowCasterState = { blend = BlendMode.Disabled, cull = CullFace.None, depthTest = true, depthWrite = true }

local function ensureShaders()
    if rockShader then return end
    rockShader = Cache.Shader("wvp_asteroid_debris", "material/asteroid_debris")
    moteShader = Cache.Shader("asteroid_debris_mote", "effect/asteroid_debris_mote")
    shadowShader = Cache.Shader("shadow_asteroid_debris", "light/shadow_depth")
    placeShader = Cache.Shader("fullscreen_ndc", "gen/asteroid_debris_place")
    placeDebugShader = Cache.Shader("fullscreen_ndc", "gen/asteroid_debris_place_debug")
    ParamsType = rockShader:blockType("DebrisParams")
    PlaceType = placeShader:blockType("DebrisParams")
    local g = BindGroupDesc.Create(rockShader, 1)
    g:texture('texNoise', GroundNoise.volume():view(), Samplers.LinearMipRepeat)
    rockMatGroup = Renderer:createBindGroup(g)
end

-- 0..n-1, copied in runs into the tiers' draw lists
local iota, iotaN = nil, 0
local function ensureIota(n)
    if n <= iotaN then return end
    iota = ffi.new('uint32_t[?]', n)
    for i = 0, n - 1 do iota[i] = i end
    iotaN = n
end

-- A tier's cell numbers wrap where the cluster noise repeats, so they stay
-- small enough for floats and the clusters do not jump at the wrap
local function wrapOf(cell)
    local lattice = Config.render.asteroidDebris.cluster.lattice
    local most = 0
    for _, L in ipairs(lattice) do most = math.max(most, L / cell) end
    return (math.max(1, math.floor(most * NOISE_PERIOD + 0.5)))
end

---The small rock shapes of the field round the camera, as this frame draws them
---(each { spec, lodMesh, meshes }), or nil when none are drawn.
---@return AsteroidDebrisVariant[]|nil
function AsteroidDebrisSystem:shapes()
    local debris = self.entity and self.entity:isValid() and self.entity:get(CelestialComponents.AsteroidDebris)
    if not debris or not debris.quality or #debris.variants == 0 then return nil end
    return debris.variants
end

---Build the tiers and the motes for quality `name`.
---@private
---@param debris AsteroidDebrisComponent
---@param name string|nil
function AsteroidDebrisSystem:build(debris, name)
    debris.quality = name
    debris.tiers = {}
    debris.motes = nil
    debris.paletteOf = nil -- the shapes depend on the quality's variant count
    if not name then return end
    local cfg = Config.render.asteroidDebris
    local q = cfg.qualities[name]
    for _, t in ipairs(cfg.tiers) do
        local tq = q[t.name]
        local B = t.buckets
        local perBucket = math.max(1, math.ceil(tq.slots / q.variants / (B * B * B)))
        local slots = perBucket * B * B * B
        ensureIota(slots)
        debris.tiers[#debris.tiers + 1] = {
            name = t.name, cell = t.cell, buckets = B, perBucket = perBucket, slots = slots,
            near = t.near, lods = tq.lods, baseDensity = t.density, density = t.density,
            radius = t.radius, power = t.power, pocket = t.pocket or false, rubbleSized = t.rubbleSized or false,
            wrap = wrapOf(t.cell),
            camFrac = { 0, 0, 0 }, camCell = { 0, 0, 0 },
            nearList = ffi.new('uint32_t[?]', slots), nearN = 0,
            farList = ffi.new('uint32_t[?]', slots), farN = 0,
            shadowList = q.shadows and not t.noShadows and ffi.new('uint32_t[?]', slots) or nil, take = 0,
            visible = 0,
        }
    end

    -- The motes (StreakStrips): its rank and its own 0..1 ride in the normal
    debris.motes = StreakStrips.build(q.motes, MOTE_SEGMENTS, 4021, function(i, rng)
        return (i + 0.5) / q.motes, rng:getUniform(), 0
    end)
    debris.moteWrap = wrapOf(cfg.motes.cell)
end

---The small shapes of the field `beltEntity` (its palette's small rocks,
---then medium ones), with each tier's meshes.
---@private
---@param debris AsteroidDebrisComponent
---@param beltEntity Entity
function AsteroidDebrisSystem:pickShapes(debris, beltEntity)
    local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
    local set = beltCmp and beltCmp:getLodMesh()
    if not (set and set.variants) or set.style ~= "procedural" then
        set = AsteroidMeshPool:variantSet(nil, "procedural")
    end
    if debris.paletteOf == set then return end
    debris.paletteOf = set
    debris.variants = {}
    local want = Config.render.asteroidDebris.qualities[debris.quality].variants
    local lodRanges = AsteroidMeshPool.getLodRanges()
    local function meshAt(lodMesh, lod)
        local r = lodRanges[math.min(lod, #lodRanges)]
        local mid = (r[1] + r[2]) * 0.5
        return lodMesh:get(mid * mid)
    end
    for _, cls in ipairs({ "small", "medium", "large" }) do
        for _, v in ipairs(set.variants) do
            if #debris.variants >= want then break end
            if v.spec and v.sizeClass == cls then
                local meshes = {}
                for ti, t in ipairs(debris.tiers) do
                    meshes[ti] = { meshAt(v.lodMesh, t.lods[1]), meshAt(v.lodMesh, t.lods[2]) }
                end
                debris.variants[#debris.variants + 1] = { spec = v.spec, meshes = meshes, lodMesh = v.lodMesh }
            end
        end
    end
    -- The motes take the colour of the field's rock
    local r, g, b, n = 0, 0, 0, 0
    for _, v in ipairs(debris.variants) do
        local s = v.spec.surface
        r, g, b, n = r + s.regolithTint[1], g + s.regolithTint[2], b + s.regolithTint[3], n + 1
    end
    if n > 0 then debris.moteColor = { r / n, g / n, b / n } end
end

-- The most of a field's band within `reach` of a point (as dbBand has it):
-- what a tier near the point may need at most
local function bandWithin(f, reach)
    local d = AsteroidFieldSystem.bandDensity(f.plane, f.r, f.radius, f.halfWidth, f.sigma, reach)
    return (smoothstep(0, Config.render.asteroidDebris.bandFull, d))
end

---Each frame: the quality, the field round the camera, the big rocks near it,
---and each tier's cull.
---@param e table the PreRender event
function AsteroidDebrisSystem:onPreRender(e)
    if not (self.game and self.entity and self.entity:isValid()) then return end
    self.profiler:start()
    local debris = self.entity:get(CelestialComponents.AsteroidDebris)
    debris.active = false
    local name = self:currentQuality()
    if name ~= debris.quality then self:build(debris, name) end
    if not name then self:stopProfiler() return end
    local cfg = Config.render.asteroidDebris
    local dt = math.max(1e-4, e:deltaTime())

    local eye = CameraManager:getEye()
    local ex, ey, ez = eye.x, eye.y, eye.z

    -- The camera's speed and the motes' streak (it moves; they hold still)
    local last = debris.lastEye
    local vx, vy, vz = 0, 0, 0
    if last[4] then vx, vy, vz = (ex - last[1]) / dt, (ey - last[2]) / dt, (ez - last[3]) / dt end
    last[1], last[2], last[3], last[4] = ex, ey, ez, true
    local speed = math.sqrt(vx * vx + vy * vy + vz * vz)
    debris.speed = debris.speed + (speed - debris.speed) * math.min(1, dt * 8)
    local st = cfg.motes.streakTime
    local sx, sy, sz = vx * st, vy * st, vz * st
    local sl = math.sqrt(sx * sx + sy * sy + sz * sz)
    if sl > cfg.motes.maxStreak then
        local k = cfg.motes.maxStreak / sl
        sx, sy, sz = sx * k, sy * k, sz * k
    end
    debris.streak[1], debris.streak[2], debris.streak[3] = sx, sy, sz

    -- The fields whose band reaches the biggest tier's cube
    local reach = 0
    for _, t in ipairs(debris.tiers) do reach = math.max(reach, 0.5 * t.cell) end
    debris.fields = AsteroidFieldSystem:dustFieldsNear(eye, 2, reach)
    -- A dense field has no band: its debris lies round its rocks, in its knots and along its lane
    local dense, dx, dy, dz = DenseFields.near(ex, ey, ez, reach)
    if #debris.fields == 0 and not dense then self:stopProfiler() return end
    local lane = dense and dense:get(CelestialComponents.DenseField):getSpec().lane
    debris.lane = lane or nil
    if dense and lane then
        debris.laneFrom[1], debris.laneFrom[2], debris.laneFrom[3] = dx, dy, dz
        debris.laneLength = dense:get(CelestialComponents.AsteroidBeltData):getOrbitRadius()
        local t = math.max(0, -(dx * lane.x + dy * lane.y + dz * lane.z))
        local qx, qy, qz = dx + lane.x * t, dy + lane.y * t, dz + lane.z * t
        debris.laneGap = math.sqrt(qx * qx + qy * qy + qz * qz) - ScaleConfig:toGameUnits(lane.radiusM, "starSystem")
    end
    self:pickShapes(debris, dense or debris.fields[1].entity)
    if #debris.variants == 0 then self:stopProfiler() return end

    -- The rubble pockets near enough to matter to the biggest cube
    debris.pocketCount = AsteroidPockets.near(ex, ey, ez, reach, 8, debris.pockets)

    -- The big rocks near the camera, picked a few times a second
    debris.haloAge = debris.haloAge + dt
    if debris.haloAge >= cfg.halo.refresh then
        debris.haloAge = 0
        debris.haloCount = AsteroidFieldSystem:nearestRocks(ex, ey, ez, cfg.halo.count, debris.halos)
    end

    -- The player's ship, kept clear, and the motes shown by its speed (all of them without a ship)
    debris.clear[4] = 0
    debris.moteShare = 1
    local ship = self.game.playerShip
    if ship and ship:isValid() then
        local tr = ship:get(PhysicsComponents.Transform)
        local rbCmp = ship:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if tr and body then
            local p = tr:getPos()
            debris.clear[1], debris.clear[2], debris.clear[3] = p.x - ex, p.y - ey, p.z - ez
            debris.clear[4] = cfg.clear * rbCmp:getRadius()
        end
        local profile = ship:get(Constructs.FlightProfile)
        if body and profile then
            local fadeIn, most = cfg.motes.fadeIn, profile:getProfile().maxSpeed
            local rest = cfg.motes.rest
            debris.moteShare = rest
                + (1 - rest) * smoothstep(fadeIn[1] * most, fadeIn[2] * most, ShipFlightSystem:getSpeed(ship))
        end
    end

    -- Cull each tier's boxes against the view
    local fwd = CameraManager:getForward()
    local fx, fy, fz = fwd.x, fwd.y, fwd.z
    local tanV = math.tan(math.rad(CameraManager:getFov()) * 0.5)
    local aspect = Window:width() / math.max(1, Window:height())
    local halfDiag = math.atan(tanV * math.sqrt(1 + aspect * aspect))
    local cosA, sinA = math.cos(halfDiag), math.sin(halfDiag)
    local haloOn = debris.haloCount > 0 and cfg.halo.strength or 0
    -- How crowded the field round the camera is (its rules' density, the one whose band is strongest
    -- here): a field of `densityReference` has the tiers' own density, a denser one more.
    local fieldDensity, strongest = cfg.densityReference, -1
    for _, f in ipairs(debris.fields) do
        local band = bandWithin(f, 0)
        local density = f.entity:get(CelestialComponents.Density)
        if band > strongest and density then fieldDensity, strongest = density:getDensity(), band end
    end
    local crowd = fieldDensity / cfg.densityReference
    for ti, t in ipairs(debris.tiers) do
        local cell = t.cell
        -- Fewer rocks the faster the camera goes past them (a cube flown
        -- through in a blink is a new set of rocks every frame)
        local cellsPerSec = debris.speed / cell
        local speedFade = 1 - smoothstep(2, 8, cellsPerSec)
        local env, pocketEnv = 0, 0
        for i = 1, debris.pocketCount do
            local pk = debris.pockets[i]
            if pk.dist < 0.5 * cell then pocketEnv = 1 end
        end
        if t.pocket then
            env = pocketEnv
        else
            for _, f in ipairs(debris.fields) do env = math.max(env, bandWithin(f, 0.5 * cell)) end
            env = env + haloOn + pocketEnv * cfg.pockets.boost
            if debris.lane and math.abs(debris.laneGap) < 0.5 * cell then env = env + cfg.lane.swept end
        end
        t.density = math.min(1, t.baseDensity * (t.pocket and 1 or crowd)) * speedFade
        env = math.min(1, env * speedFade)
        self:cullTier(t, ex, ey, ez, fx, fy, fz, cosA, sinA, env)
        if t.farN > 0 or t.nearN > 0 then debris.active = true end
        -- Placed once this frame for the draws (and the shadows, which may want rocks
        -- out of view)
        if t.take > 0 and not self.skip.rocks then self:placeTier(debris, t, ti) end
    end
    -- The motes' cube
    local mc = cfg.motes.cell
    for i, c in ipairs({ ex, ey, ez }) do
        local q = c / mc
        local whole = math.floor(q)
        debris.moteFrac[i] = q - whole
        debris.moteCell[i] = whole % debris.moteWrap
    end
    debris.active = true
    self:stopProfiler()
end

---@private
function AsteroidDebrisSystem:stopProfiler()
    local ms = self.profiler:stop()
    if ms then self.cpuMs = self.cpuMs + ms end
end

---What the testbed logs: the shapes' vertices, the field round the camera and
---each tier's cull this frame, and the CPU time measured since the last report
---(`measure`) over `frames` frames.
---@param frames integer
---@return string|nil
function AsteroidDebrisSystem:report(frames)
    local debris = self.entity and self.entity:isValid() and self.entity:get(CelestialComponents.AsteroidDebris)
    if not (debris and debris.active and debris.variants[1]) then return nil end
    local verts, parts = {}, {}
    for ti, t in ipairs(debris.tiers) do
        local m = debris.variants[1].meshes[ti]
        verts[#verts + 1] = string.format("%s %d/%d", t.name, m[1]:getVertexCount(), m[2]:getVertexCount())
        parts[#parts + 1] = string.format("%s take %d near %d far %d", t.name, t.take, t.nearN, t.farN)
    end
    local f = debris.fields[1]
    local ms = self.cpuMs
    self.cpuMs = 0
    return string.format("cpu %.3f ms a frame; band (shaped) %.3f (plane %.2f, hw %.1f), halos %d, speed %.4f | %s"
        .. " | %d shapes, vertices near/far: %s",
        ms / math.max(1, frames), f and bandWithin(f, 0) or 0, f and f.plane or 0, f and f.halfWidth or 0,
        debris.haloCount, debris.speed, table.concat(parts, ", "), #debris.variants, table.concat(verts, ", "))
end

---Split a tier's boxes into the near and far draw lists: boxes outside the
---view or past the rim are dropped, and of each kept box only the slots whose
---rank the field's most here can reach (`env`).
---@private
function AsteroidDebrisSystem:cullTier(t, ex, ey, ez, fx, fy, fz, cosA, sinA, env)
    local cell, B, per = t.cell, t.buckets, t.perBucket
    local frac, whole = t.camFrac, t.camCell
    for i, c in ipairs({ ex, ey, ez }) do
        local q = c / cell
        local w = math.floor(q)
        frac[i] = q - w
        whole[i] = w % t.wrap
    end
    t.nearN, t.farN = 0, 0
    local take = math.min(per, math.ceil(per * env))
    t.take = take
    if take <= 0 then return end
    -- Each box's centre relative to the camera, per axis (wrapped into -cell/2..cell/2)
    local ox, oy, oz = t.ox or {}, t.oy or {}, t.oz or {}
    t.ox, t.oy, t.oz = ox, oy, oz
    for b = 0, B - 1 do
        local u = (b + 0.5) / B
        local a = u - frac[1] + 0.5; ox[b] = (a - math.floor(a) - 0.5) * cell
        a = u - frac[2] + 0.5; oy[b] = (a - math.floor(a) - 0.5) * cell
        a = u - frac[3] + 0.5; oz[b] = (a - math.floor(a) - 0.5) * cell
    end
    -- A box's reach: half its diagonal and its biggest rock
    local rb = cell / B * 0.866 + t.radius[2] * 1.3
    local rim = 0.5 * cell + rb
    local nearR = t.near + rb
    local nearL, farL, iotaP = t.nearList, t.farList, iota
    local nearN, farN = 0, 0
    local bytes = take * 4
    local b = 0
    for iz = 0, B - 1 do
        local cz = oz[iz]
        for iy = 0, B - 1 do
            local cy = oy[iy]
            for ix = 0, B - 1 do
                local cx = ox[ix]
                local d2 = cx * cx + cy * cy + cz * cz
                local d = math.sqrt(d2)
                if d < rim then
                    local along = cx * fx + cy * fy + cz * fz
                    local perp = math.sqrt(math.max(0, d2 - along * along))
                    if d < rb or perp * cosA - along * sinA < rb then
                        local first = b * per
                        ffi.copy(farL + farN, iotaP + first, bytes)
                        farN = farN + take
                        if d < nearR then
                            ffi.copy(nearL + nearN, iotaP + first, bytes)
                            nearN = nearN + take
                        end
                    end
                end
                b = b + 1
            end
        end
    end
    t.nearN, t.farN = nearN, farN
end

-- Fill the parameters every debris draw shares
local function writeCommon(p, debris)
    local cfg = Config.render.asteroidDebris
    local cl = cfg.cluster
    local fields, halos = debris.fields, debris.halos
    local nf = math.min(#fields, 2)
    for i = 1, nf do
        local f, k = fields[i], (i - 1) * 4
        local o, a = p.fieldOrigin, p.fieldAxis
        o[k], o[k + 1], o[k + 2], o[k + 3] = f.x, f.y, f.z, f.radius
        a[k], a[k + 1], a[k + 2], a[k + 3] = f.nx, f.ny, f.nz, f.halfWidth
        if i == 1 then p.fieldSigma.x = f.sigma else p.fieldSigma.y = f.sigma end
    end
    local eye = CameraManager:getEye()
    local nh = debris.haloCount
    for i = 1, nh do
        local h = halos[i]
        local ox, oy, oz = AsteroidFieldSystem.originOf(h.belt)
        local r, k, v = h.rock, (i - 1) * 4, p.halos
        v[k], v[k + 1], v[k + 2], v[k + 3] = ox + r.px - eye.x, oy + r.py - eye.y, oz + r.pz - eye.z, r.scale
    end
    p.haloParams.x, p.haloParams.y, p.haloParams.z, p.haloParams.w = nh, cfg.halo.strength, cfg.halo.reach, nf
    p.fieldParams.x, p.fieldParams.y, p.fieldParams.z = cfg.bandFull, cfg.halo.beyond, debugMode
    local np = debris.pocketCount
    for i = 1, np do
        local pk, k, v = debris.pockets[i], (i - 1) * 4, p.pockets
        -- Camera-relative: `near` measured from the eye at PreRender
        v[k], v[k + 1], v[k + 2], v[k + 3] = pk.x, pk.y, pk.z, pk.pocket.radius
    end
    p.pocketParams.x, p.pocketParams.y = 0, np
    p.pocketParams.z, p.pocketParams.w = cfg.pockets.boost, cfg.pockets.core
    local lane, from = debris.lane, debris.laneFrom
    if lane then
        p.laneFrom.x, p.laneFrom.y, p.laneFrom.z = from[1], from[2], from[3]
        p.laneFrom.w = ScaleConfig:toGameUnits(lane.radiusM, "starSystem")
        p.laneAxis.x, p.laneAxis.y, p.laneAxis.z, p.laneAxis.w = lane.x, lane.y, lane.z, debris.laneLength
    else
        p.laneFrom.w = 0
    end
    p.fieldParams.w = cfg.lane.swept
    p.clusterB.x, p.clusterB.y, p.clusterB.z, p.clusterB.w = cl.floor, cl.edge[1], cl.edge[2], NOISE_PERIOD
    local c = debris.clear
    p.clearSphere.x, p.clearSphere.y, p.clearSphere.z, p.clearSphere.w = c[1], c[2], c[3], c[4]
    p.fadeParams.x = 1 - cfg.fade
    local spin = cfg.spin
    p.spinParams.x = AsteroidSpinSystem.clock()
    p.spinParams.y = 2 * math.pi / spin[1]
    p.spinParams.z = 2 * math.pi / spin[2]
    p.spinParams.w = Config.gen.asteroids.spin.cycleSeconds
end

-- A cube's place round the camera and its cluster lattices (in its cells)
local function writeCube(p, cell, frac, whole, wrap, seed)
    local cl = Config.render.asteroidDebris.cluster
    p.camFrac.x, p.camFrac.y, p.camFrac.z, p.camFrac.w = frac[1], frac[2], frac[3], wrap
    p.camCell.x, p.camCell.y, p.camCell.z, p.camCell.w = whole[1], whole[2], whole[3], seed
    p.clusterA.x, p.clusterA.y = cl.lattice[1] / cell, cl.lattice[2] / cell
    p.clusterA.z, p.clusterA.w = cl.weights[1], cl.weights[2]
end

-- The whole block of rock tier `t` (the `ti`th): the common values, its cube and
-- its slots, sizes and density (the placement, the rocks and their shadows)
local function writeTier(p, debris, t, ti)
    writeCommon(p, debris)
    writeCube(p, t.cell, t.camFrac, t.camCell, t.wrap, 7919 * ti)
    p.pocketParams.x = t.pocket and 1 or 0
    p.tier.x, p.tier.y, p.tier.z, p.tier.w = t.cell, t.buckets, t.perBucket, t.slots
    p.sizes.x, p.sizes.y, p.sizes.z, p.sizes.w = t.radius[1], t.radius[2], t.power, t.density
    -- The rubble's sphere is its own (setRubbleSphere)
    if t.rubbleSized and debris.rubbleRadius > 0 then
        p.clearSphere.w = math.max(p.clearSphere.w, 0.5 * debris.rubbleRadius)
    end
end

---Place tier `t`'s rocks for this frame (gen/asteroid_debris_place): two pixels
---per slot and a row per shape in its two placement textures, which its rock and
---shadow draws fetch instead of placing each rock at every vertex. Before the
---scene's passes (PreRender).
---@private
function AsteroidDebrisSystem:placeTier(debris, t, ti)
    ensureShaders()
    local w, h = 2 * t.slots, #debris.variants
    if t.placeW ~= w or t.placeH ~= h then
        local usage = bit.bor(TexUsage.Data, TexUsage.Attachment)
        t.placeA = Tex2D.Create(w, h, TexFormat.RGBA32F, { usage = usage })
        t.placeB = Tex2D.Create(w, h, TexFormat.RGBA32F, { usage = usage })
        local desc = RenderPassDesc.Create('Debris.place')
        desc:color(0, t.placeA:view(), LoadOp.Clear, 0, 0, 0, 0)
        desc:color(1, t.placeB:view(), LoadOp.Clear, 0, 0, 0, 1)
        t.placeDesc = desc
        for _, which in ipairs({ { "rockGroup", rockShader }, { "shadowGroup", shadowShader } }) do
            local g = BindGroupDesc.Create(which[2], 2)
            g:texture('placeA', t.placeA:view(), Samplers.Point)
            g:texture('placeB', t.placeB:view(), Samplers.Point)
            t[which[1]] = Renderer:createBindGroup(g)
        end
        t.placeW, t.placeH = w, h
    end
    local pass = Renderer:beginPass(t.placeDesc)
    pass:setPipeline(Pipelines.get(debugMode > 0 and placeDebugShader or placeShader, PlaceState))
    local p = pass:alloc(PlaceType)
    writeTier(p, debris, t, ti)
    pass:drawFullscreen()
    pass:finish()
end

---Shadow callback (RenderCoreSystem:starShadows): at the qualities that cast, into
---the cascades no wider than `shadowCascadeMax` (round the ship), each tier's rocks
---that are more than two texels of the cascade across, in its boxes that overlap
---it (in view or not), with the coarser mesh.
---@private
---@param debris AsteroidDebrisComponent
---@param pass RenderPass the open shadow pass
---@param cascade table
function AsteroidDebrisSystem:drawShadows(debris, pass, cascade)
    if not debris.active or not debris.quality or self.skip.shadows then return end
    ensureShaders()
    local rx, ry, rz = cascade.rx, cascade.ry, cascade.rz
    local ux, uy, uz = cascade.ux, cascade.uy, cascade.uz
    if cascade.half > Config.render.asteroidDebris.shadowCascadeMax then return end
    for ti, t in ipairs(debris.tiers) do
        local list = t.shadowList
        if list and t.take > 0 and t.ox and t.radius[2] > 2 * cascade.texel then
            local cell, B, per, take = t.cell, t.buckets, t.perBucket, t.take
            local rb = cell / B * 0.866 + t.radius[2] * 1.3
            local reach = cascade.half + rb
            local rim = 0.5 * cell + rb
            local ox, oy, oz = t.ox, t.oy, t.oz
            local n, b, bytes = 0, 0, take * 4
            for iz = 0, B - 1 do
                local cz = oz[iz]
                for iy = 0, B - 1 do
                    local cy = oy[iy]
                    for ix = 0, B - 1 do
                        local cx = ox[ix]
                        if cx * cx + cy * cy + cz * cz < rim * rim
                            and math.abs(cx * rx + cy * ry + cz * rz - cascade.x) <= reach
                            and math.abs(cx * ux + cy * uy + cz * uz - cascade.y) <= reach then
                            ffi.copy(list + n, iota + b * per, bytes)
                            n = n + take
                        end
                        b = b + 1
                    end
                end
            end
            if n > 0 and t.shadowGroup then
                for vi, v in ipairs(debris.variants) do
                    local mesh = v.meshes[ti][2]
                    mesh:resourceId(Renderer)
                    pass:setPipeline(Pipelines.get(shadowShader, ShadowCasterState))
                    pass:setBindGroup(2, t.shadowGroup)
                    local p = pass:alloc(ParamsType)
                    writeTier(p, debris, t, ti)
                    p.fadeParams.y, p.fadeParams.z, p.fadeParams.w = t.near, 0, vi
                    p.shadowR.x, p.shadowR.y, p.shadowR.z, p.shadowR.w = rx, ry, rz, cascade.x
                    p.shadowU.x, p.shadowU.y, p.shadowU.z, p.shadowU.w = ux, uy, uz, cascade.y
                    p.shadowF.x, p.shadowF.y, p.shadowF.z, p.shadowF.w = cascade.fx, cascade.fy, cascade.fz, cascade.range
                    p.shadowExtent.x = cascade.half
                    pass:drawInstancedIndices(mesh, list, n)
                end
            end
        end
    end
end

---Render callback: the rock tiers in the opaque pass, the motes in the additive one.
---@private
---@param debris AsteroidDebrisComponent
---@param blendMode BlendMode
function AsteroidDebrisSystem:render(debris, blendMode)
    if not debris.active or not debris.quality then return end
    if blendMode == BlendMode.Disabled then
        if not self.skip.rocks then self:drawRocks(debris) end
    elseif blendMode == BlendMode.Additive then
        if not self.skip.motes then self:drawMotes(debris) end
    end
end

---@private
function AsteroidDebrisSystem:drawRocks(debris)
    ensureShaders()
    local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(rockShader, Pipelines.Opaque))
    pass:setBindGroup(1, rockMatGroup)
    for ti, t in ipairs(debris.tiers) do
        if t.farN > 0 and t.rockGroup then
            pass:setBindGroup(2, t.rockGroup)
            local single = t.lods[1] == t.lods[2]
            for vi, v in ipairs(debris.variants) do
                local meshes = v.meshes[ti]
                for band = 1, single and 1 or 2 do
                    local list, n = t.farList, t.farN
                    if band == 1 and not single then list, n = t.nearList, t.nearN end
                    if n > 0 then
                        local mesh = meshes[single and 2 or band]
                        -- Upload first: an upload between `alloc` and the draw would flush the block early
                        mesh:resourceId(Renderer)
                        local p = pass:alloc(ParamsType)
                        writeTier(p, debris, t, ti)
                        p.fadeParams.y = t.near
                        p.fadeParams.z = single and 0 or band
                        p.fadeParams.w = vi
                        AsteroidProcMesh.writeSurface(p, v.spec)
                        pass:drawInstancedIndices(mesh, list, n)
                    end
                end
            end
        end
    end
end

---@private
function AsteroidDebrisSystem:drawMotes(debris)
    if not debris.motes or debris.moteShare <= 0 then return end
    ensureShaders()
    local cfg = Config.render.asteroidDebris.motes
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(moteShader, Pipelines.Additive))
    debris.motes:resourceId(Renderer)
    local p = pass:alloc(ParamsType)
    writeCommon(p, debris)
    writeCube(p, cfg.cell, debris.moteFrac, debris.moteCell, debris.moteWrap, 104729)
    p.tier.x = cfg.cell
    p.sizes.w = 1 - smoothstep(2, 8, debris.speed / cfg.cell)
    local s = debris.streak
    p.moteA.x, p.moteA.y, p.moteA.z, p.moteA.w = s[1], s[2], s[3], cfg.widthPx
    local c = debris.moteColor
    p.moteB.x, p.moteB.y, p.moteB.z, p.moteB.w = c[1], c[2], c[3], cfg.brightness
    p.moteC.x, p.moteC.y, p.moteC.z, p.moteC.w = cfg.g, cfg.ambient, MOTE_SEGMENTS, debris.moteShare
    pass:drawMesh(debris.motes)
end

return AsteroidDebrisSystem()
