local ffi = require("ffi")
local StarHazard = require("Modules.Exploration.Managers.StarHazard")
local SignalTracker = require("Modules.Sensors.SignalTracker")
local Registry = require("Core.ECS.Registry")
local PhysicalEntity = require("Modules.PhysicalEntity")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderingComponents = require("Modules.Rendering.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Items = require("Shared.Registries.Items")
local ExplorationData = require("Shared.Data.ExplorationData")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local Sfx = require("Shared.Audio.Sfx")
local ShipVoice = require("Shared.Audio.ShipVoice")

--- Non-asteroid Resource Zones:
---   * Gas Fields: luminous nebulous clouds harvested with a Nebula Siphon while
---     flying/orbiting inside the cloud. Moving through the dense core boosts
---     intake speed.
---   * Pulsar / Cosmic Radiation Anomalies: pulsing relativistic vents
---     harvested with a Sunwell Collector. Yield and cycle speed climb
---     sharply closer to the core. The outer band is harmless (anyone can
---     harvest there); only the hot core drains shields (and scorches hull if
---     shields fail), for the better yield.
---@class ResourceZones
local ResourceZones = {
    ---@type table[] zones in the current star system
    zones = {},
    ---@type table<string, table> persisted state keyed by "sysId:zoneId"
    persisted = {},
    ---@type integer|nil
    currentSystemId = nil,
    ---@type number
    scanTimer = 0,
    ---@type number
    clock = 0,
    ---@type number
    radWarnTimer = 0,
    ---@type boolean whether the "outer band is safe" note was given since entering
    radSafeSaid = false,
}

local quadMesh, quadShader, QuadDrawBlock
local beamMesh, beamShader, BeamDrawBlock
local gasSphereMesh
local gasZonesByEntity = setmetatable({}, { __mode = "k" })

--- Seconds a zone takes to fade away once it's harvested dry.
local FADE_TIME = 2.8

--- Harvested dry: nothing left a cycle can take. Gone from the HUD, the
--- overview and the map; its cloud or jets fade out (`zone.fade`, 1 to 0).
---@param zone table
---@return boolean
local function spent(zone)
    return zone.remaining < 1
end

--- Compute quarter-interval depletion stage (0..4) and target radius multiplier
--- for a gas cloud as it is harvested.
---@param remaining number
---@param capacity number
---@return integer stage, number scaleMult
local function gasStageAndScale(remaining, capacity)
    if (remaining or 0) < 1 then
        return 4, 0.22
    end
    local frac = math.max(0, math.min(1, remaining / math.max(1, capacity or 1)))
    local stage
    if frac <= 0.25 then
        stage = 3
    elseif frac <= 0.50 then
        stage = 2
    elseif frac <= 0.75 then
        stage = 1
    else
        stage = 0
    end
    -- Volume-inspired smooth contraction from 1.00x down to ~0.46x right before depletion
    local scaleMult = 0.45 + 0.55 * (frac ^ 0.48)
    return stage, scaleMult
end

--- Per-draw volumetric parameters read by `Materials.GasCloud.perDraw`.
---@param entity Entity
---@return number time, number fill, number fade, number harvestPulse
function ResourceZones.gasVisualParams(entity)
    local zone = entity and gasZonesByEntity[entity]
    if not zone then
        return ResourceZones.clock, 1.0, 1.0, 0.0
    end
    local fill = math.max(0.18, zone.remaining / math.max(1, zone.capacity))
    local fade = spent(zone) and math.max(0, zone.fade or 0) or 1.0
    return ResourceZones.clock, fill, fade, zone.harvestPulse or 0.0
end

local function cfg()
    return ExplorationData.zones()
end

--- The game clock (`simTime`): when a zone ran dry, and when it re-forms.
---@return number
local function now()
    return Meridian and Meridian.simTime or 0
end

--- How long after running dry zone `key`'s `gen`-th cloud re-forms: its own
--- draw from the config's range, the same each time it is asked.
---@param key string
---@param gen integer
---@return number
local function respawnDelay(key, gen)
    local range = cfg().respawnAfter
    local h = 0
    for i = 1, #key do h = (h * 31 + key:byte(i)) % 2147483647 end
    local rng = RNG.Create(h + gen * 7919 + 1)
    return range[1] + rng:getUniform() * (range[2] - range[1])
end

local function zoneKey(systemId, zoneId)
    return string.format("%d:%d", systemId or 1, zoneId or 1)
end

local function itemByName(name)
    if not name then return nil end
    local def = Items:getByName(name)
    if def then return def end
    return Items.byName and Items.byName[name:gsub("[^%w]", "")]
end

local function distance3(a, b)
    local dx = a.x - b.x
    local dy = a.y - b.y
    local dz = a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function ensureShaders()
    if not quadMesh then
        quadMesh = Gen.Primitive.Billboard(-1, -1, 1, 1)
        quadShader = Cache.Shader("billboard/quad_draw", "effect/pulsehead_draw")
        QuadDrawBlock = quadShader:blockType("DrawBlock")
    end
    if not beamMesh then
        beamMesh = Gen.Primitive.Billboard(-1, 0, 1, 1)
        beamShader = Cache.Shader("billboard/axis_draw", "effect/beam_draw")
        BeamDrawBlock = beamShader:blockType("DrawBlock")
    end
end

local function drawBillboard(pass, eye, wx, wy, wz, r, g, b, alpha, size)
    local m = Matrix.Translation(wx - eye.x, wy - eye.y, wz - eye.z)
    local d = pass:alloc(QuadDrawBlock)
    ffi.copy(d.mWorld, m, 64)
    local u = d.drawUser
    u[0], u[1], u[2], u[3] = r, g, b, alpha
    u[4] = size
    pass:drawMesh(quadMesh)
end

local function drawJet(pass, eye, ox, oy, oz, dx, dy, dz, length, width, r, g, b, alpha, seed)
    local startRel = Vec3f(ox - eye.x, oy - eye.y, oz - eye.z)
    local dir = Vec3f(dx, dy, dz):normalize()
    local m = Matrix.LookUp(startRel, -dir, Math.OrthoVector(dir))
    local d = pass:alloc(BeamDrawBlock)
    ffi.copy(d.mWorld, m, 64)
    local u = d.drawUser
    u[0], u[1], u[2], u[3] = r, g, b, alpha
    u[4], u[5], u[6] = width, length, seed
    pass:drawMesh(beamMesh)
end

--- Build the additive render callback for a streamed Pulsar / Radiation Anomaly.
local function makeRadiationRenderer(zone)
    local phase = tonumber(zone.seed % 65536)
    return function(_entity, blendMode)
        if blendMode ~= BlendMode.Additive then return end
        local fade = spent(zone) and (zone.fade or 0) or 1
        if fade <= 0 then return end
        ensureShaders()
        local eye = CameraManager:getEye()
        local pass = Renderer:currentPass()
        local t = ResourceZones.clock
        local c = zone.color
        local fill = math.max(0.25, zone.remaining / math.max(1, zone.capacity))

        -- Pulsar / Radiation Anomaly: bright pulsing core + twin precessing relativistic jets
        local pulse = 0.72 + 0.28 * math.sin(t * 4.8 + phase)
        pass:setPipeline(Pipelines.get(quadShader, Pipelines.Additive))
        drawBillboard(pass, eye, zone.position.x, zone.position.y, zone.position.z,
            c[1], c[2], c[3], 0.35 * fill * pulse * fade, zone.radius * 0.75)
        drawBillboard(pass, eye, zone.position.x, zone.position.y, zone.position.z,
            0.92, 0.88, 1.00, 0.90 * pulse * fade * fade, zone.coreRadius * 0.65 * fade)

        local precess = t * 0.85 + phase
        local tilt = 0.48
        local jx = math.sin(tilt) * math.cos(precess)
        local jy = math.cos(tilt)
        local jz = math.sin(tilt) * math.sin(precess)
        local jetLen = zone.radius * 1.45 * (0.4 + 0.6 * fade)
        local jetWidth = zone.coreRadius * 0.32 * pulse * fade
        pass:setPipeline(Pipelines.get(beamShader, Pipelines.Additive))
        drawJet(pass, eye, zone.position.x, zone.position.y, zone.position.z,
            jx, jy, jz, jetLen, jetWidth, c[1], c[2], c[3], 0.75 * fill * pulse * fade, phase)
        drawJet(pass, eye, zone.position.x, zone.position.y, zone.position.z,
            -jx, -jy, -jz, jetLen, jetWidth, c[1], c[2], c[3], 0.75 * fill * pulse * fade, phase + 13)
    end
end

local function isClear(pos, avoid, existing)
    for _, a in ipairs(avoid) do
        if distance3(pos, a.pos) < a.radius then return false end
    end
    for _, other in ipairs(existing) do
        if distance3(pos, other.position) < 4.0e6 then return false end
    end
    return true
end

local function pickZonePosition(game, rng, existing, isRadiation)
    local avoid = { { pos = { x = 0, y = 0, z = 0 }, radius = 3.5e6 } }
    local docks = game.npcs and game.npcs.places and game.npcs.places.docks or {}
    for _, d in ipairs(docks) do
        if d.position then avoid[#avoid + 1] = { pos = d.position, radius = 3.5e4 } end
    end
    local AU = 1.5e7

    -- Gas clouds gather preferentially at planetary L4/L5 Trojan Lagrange points
    -- (+/- 60 deg ahead or behind a planet along its orbital ring, upstream #788 concept).
    if not isRadiation and game.planets and #game.planets > 0 then
        local candidates = {}
        local cos60, sin60 = 0.5, 0.8660254
        for _, planet in ipairs(game.planets) do
            local t = planet and planet:isValid() and planet:get(PhysicsComponents.Transform)
            local p = t and t:getPos()
            if p then
                local r2 = p.x * p.x + p.z * p.z
                if r2 > (AU * 0.4) * (AU * 0.4) then
                    -- L4 (+60 deg) and L5 (-60 deg) in the XZ orbital plane
                    candidates[#candidates + 1] = {
                        x = p.x * cos60 - p.z * sin60,
                        y = p.y,
                        z = p.x * sin60 + p.z * cos60,
                    }
                    candidates[#candidates + 1] = {
                        x = p.x * cos60 + p.z * sin60,
                        y = p.y,
                        z = -p.x * sin60 + p.z * cos60,
                    }
                end
            end
        end
        -- Shuffle candidate Trojan slots deterministically and pick the first clear one
        for i = #candidates, 2, -1 do
            local j = rng:getInt(1, i)
            candidates[i], candidates[j] = candidates[j], candidates[i]
        end
        for _, c in ipairs(candidates) do
            local jitterR = AU * 0.04
            local ang = rng:getUniform() * math.pi * 2
            local pos = {
                x = c.x + math.cos(ang) * jitterR * rng:getUniform(),
                y = c.y + (rng:getUniform() * 2 - 1) * AU * 0.03,
                z = c.z + math.sin(ang) * jitterR * rng:getUniform(),
            }
            if isClear(pos, avoid, existing) then
                return StarHazard.keepOut(game, pos)
            end
        end
    end

    local minAU = isRadiation and 0.45 or 1.0
    local maxAU = isRadiation and 2.8 or 6.2
    for _ = 1, 24 do
        local r = AU * (minAU + rng:getUniform() * (maxAU - minAU))
        local ang = rng:getUniform() * math.pi * 2
        local y = (rng:getUniform() * 2 - 1) * AU * 0.10
        local pos = { x = math.cos(ang) * r, y = y, z = math.sin(ang) * r }
        if isClear(pos, avoid, existing) then
            return StarHazard.keepOut(game, pos)
        end
    end
    local r = AU * (minAU + rng:getUniform() * 2.0)
    local ang = rng:getUniform() * math.pi * 2
    return StarHazard.keepOut(game, { x = math.cos(ang) * r, y = 0, z = math.sin(ang) * r })
end

function ResourceZones:reset()
    self:clear()
    self.persisted = {}
    self.currentSystemId = nil
end

function ResourceZones:clear()
    for _, z in ipairs(self.zones) do
        self:despawnVisuals(z)
        if z.anchorEntity then
            if z.anchorEntity:isValid() then
                Registry:destroyEntity(z.anchorEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
            end
            z.anchorEntity = nil
            z.anchorBody = nil
        end
    end
    self.zones = {}
end

function ResourceZones:syncPersisted(zone)
    if zone.remaining < 1 and not zone.spentAt then zone.spentAt = now() end
    self.persisted[zone.key] = {
        discovered = zone.discovered,
        remaining = zone.remaining,
        spentAt = zone.spentAt,
        gen = zone.gen,
    }
end

--- Whether a zone that ran dry has been gone long enough to re-form.
---@param key string
---@param gen integer
---@param spentAt number|nil
---@return boolean
local function respawnDue(key, gen, spentAt)
    return spentAt ~= nil and now() - spentAt >= respawnDelay(key, gen)
end

--- Where a zone's `gen`-th cloud lies: the first is the system's own draw
--- (`pos`); each one after re-forms somewhere new.
---@param game table
---@param baseSeed GameSeed
---@param zone table|nil the zone itself, left out of the clearance check
---@param id integer
---@param gen integer
---@param kind string
---@param pos table the first cloud's place
---@return table
function ResourceZones:placeFor(game, baseSeed, zone, id, gen, kind, pos)
    if gen <= 0 then return pos end
    local others = {}
    for _, z in ipairs(self.zones) do
        if z ~= zone then others[#others + 1] = z end
    end
    return pickZonePosition(game, RNG.Create(baseSeed + id * 104729 + gen * 7919), others, kind == "radiation")
end

---@param kind string
---@param typeName string
---@param id integer
---@param gen integer
---@return string
local function zoneName(kind, typeName, id, gen)
    return string.format("%s %s-%d", typeName, kind == "gas" and "G" or "P", id + gen * 10)
end

--- A spent zone re-forms: a fresh cloud of the same kind somewhere else in
--- the system, full and uncharted.
---@param zone table
---@param game Meridian
function ResourceZones:reform(zone, game)
    self:despawnVisuals(zone)
    if zone.anchorEntity and zone.anchorEntity:isValid() then
        Registry:destroyEntity(zone.anchorEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    zone.anchorEntity, zone.anchorBody = nil, nil
    zone.gen = (zone.gen or 0) + 1
    zone.position = self:placeFor(game, zone.baseSeed, zone, zone.id, zone.gen, zone.kind, zone.position)
    zone.name = zoneName(zone.kind, zone.typeName, zone.id, zone.gen)
    zone.seed = zone.baseSeed + zone.id * 43 + zone.gen * 977
    zone.remaining = zone.capacity
    zone.spentAt = nil
    zone.fade = nil
    zone.discovered = false
    zone.gasStage = 0
    zone.radius, zone.currentRadius, zone.targetRadius = zone.baseRadius, zone.baseRadius, zone.baseRadius
    self:ensureAnchor(zone)
    self:syncPersisted(zone)
end

function ResourceZones:ensureAnchor(zone)
    if not (zone.anchorEntity and zone.anchorEntity:isValid()) then
        local entity = PhysicalEntity(
            zone.kind == "gas" and "GasField" or "RadiationAnomaly",
            zone.seed,
            PhysicsComponents.RigidBody()
        )
        local rb = RigidBody.CreateSphere()
        rb:setKinematic(true)
        rb:setCollidable(false)
        rb:setPos(Position(zone.position.x, zone.position.y, zone.position.z))
        rb:setScale(zone.radius * 0.25)
        entity:get(PhysicsComponents.RigidBody):setRigidBody(rb)
        local tr = entity:get(PhysicsComponents.Transform)
        if tr then
            tr:setPos(Position(zone.position.x, zone.position.y, zone.position.z))
            tr:setScale(zone.radius * 0.25)
        end
        zone.anchorEntity = entity
        zone.anchorBody = rb
    end
end

function ResourceZones:spawnVisuals(zone)
    if zone.visualEntity and zone.visualEntity:isValid() then return end
    -- Harvested dry (and done fading): nothing to see
    if spent(zone) and not zone.fade then return end
    local c = zone.color
    local lightColor = Color(c[1], c[2], c[3], 1.0)
    local curRad = zone.currentRadius or zone.radius
    local lightRadius = curRad * 1.45
    local lightIntensity = zone.kind == "gas" and 2.6 or 4.5

    local entity
    if zone.kind == "gas" then
        if not gasSphereMesh then
            local Primitive = require("Shared.Gen.Primitive")
            gasSphereMesh = Primitive.IcoSphere(3, 1.0)
        end
        local Materials = require("Shared.Registries.Materials")
        local PlanetMaterials = require("Shared.Rendering.PlanetMaterials")
        local mat = Materials.GasCloud:instance()
        local p = mat:params()
        local ac = zone.accent or {
            math.min(1.0, c[1] * 0.6 + 0.45),
            math.min(1.0, c[2] * 0.6 + 0.45),
            math.min(1.0, c[3] * 0.6 + 0.45),
        }
        p.primaryColor = Vec3f(c[1], c[2], c[3])
        p.accentColor  = Vec3f(ac[1], ac[2], ac[3])
        p.seed         = tonumber(zone.seed % 65536) + 1.0
        p.density      = 1.10
        PlanetMaterials.bindSceneDepth(mat)

        entity = PhysicalEntity(
            "GasCloudVisual",
            zone.seed + 5000,
            PhysicsComponents.RigidBody(),
            RenderingComponents.PointLight(lightColor, lightRadius, lightIntensity),
            RenderingComponents.Render({ { mesh = gasSphereMesh, material = mat } })
        )
        local vpos = Position(zone.position.x, zone.position.y, zone.position.z)
        local vrb = RigidBody.CreateSphere()
        vrb:setKinematic(true)
        vrb:setCollidable(false)
        vrb:setPos(vpos)
        vrb:setScale(curRad)
        entity:get(PhysicsComponents.RigidBody):setRigidBody(vrb)
        local tr = entity:get(PhysicsComponents.Transform)
        if tr then
            tr:setPos(vpos)
            tr:setScale(curRad)
        end
        zone.visualBody = vrb
        gasZonesByEntity[entity] = zone
    else
        entity = PhysicalEntity(
            "PulsarVisual",
            zone.seed + 5000,
            RenderingComponents.PointLight(lightColor, lightRadius, lightIntensity),
            RenderingComponents.Render(makeRadiationRenderer(zone))
        )
        local tr = entity:get(PhysicsComponents.Transform)
        if tr then
            tr:setPos(Position(zone.position.x, zone.position.y, zone.position.z))
        end
    end

    zone.visualEntity = entity
    zone.lightIntensity = lightIntensity
end

--- A zone just harvested dry: it starts to fade (`update`), and its label
--- goes now.
---@param zone table
---@param game table|nil
function ResourceZones:beginFade(zone, game)
    if zone.fade then return end
    zone.fade = 1
    if zone.kind == "gas" then
        zone.targetRadius = (zone.baseRadius or zone.radius) * 0.22
        zone.harvestPulse = 1.0
    end
    if game then
        game:notify(string.format("%s is spent: the %s disperses.", zone.name,
            zone.kind == "gas" and "cloud" or "anomaly"), { 0.70, 0.78, 0.85 })
    end
end

--- Each frame: smoothly contract gas clouds toward their harvested target
--- radius, decay siphon filament pulses, and fade out spent zones.
---@param dt number
function ResourceZones:updateFades(dt)
    local step = dt > 0 and (1.0 - math.exp(-3.2 * dt)) or 1.0
    for _, z in ipairs(self.zones) do
        local visual = z.visualEntity and z.visualEntity:isValid() and z.visualEntity
        if z.kind == "gas" then
            if (z.harvestPulse or 0) > 0 then
                z.harvestPulse = math.max(0.0, z.harvestPulse - 1.35 * dt)
            end
            local target = z.targetRadius or z.radius
            local cur = z.currentRadius or z.radius
            if math.abs(cur - target) > 0.002 then
                cur = cur + (target - cur) * step
                if math.abs(cur - target) < 0.004 then cur = target end
                z.currentRadius = cur
                z.radius = cur
                if z.visualBody then z.visualBody:setScale(cur) end
                if visual then
                    local tr = visual:get(PhysicsComponents.Transform)
                    if tr then tr:setScale(cur) end
                end
                if z.anchorBody then z.anchorBody:setScale(cur * 0.25) end
                if z.anchorEntity and z.anchorEntity:isValid() then
                    local atr = z.anchorEntity:get(PhysicsComponents.Transform)
                    if atr then atr:setScale(cur * 0.25) end
                end
            end
            if visual and not z.fade then
                local light = visual:get(RenderingComponents.PointLight)
                if light then
                    local fill = math.max(0.25, z.remaining / math.max(1, z.capacity))
                    local pulseBoost = 1.0 + 0.35 * (z.harvestPulse or 0)
                    light:setIntensity((z.lightIntensity or 2.6) * fill * pulseBoost)
                end
            end
        end
        if z.fade then
            z.fade = z.fade - dt / FADE_TIME
            if z.fade <= 0 then
                z.fade = nil
                self:despawnVisuals(z)
            elseif visual then
                local light = visual:get(RenderingComponents.PointLight)
                if light then light:setIntensity((z.lightIntensity or 1) * z.fade * z.fade) end
            end
        end
    end
end

function ResourceZones:despawnVisuals(zone)
    if zone.visualEntity and zone.visualEntity:isValid() then
        gasZonesByEntity[zone.visualEntity] = nil
        Registry:destroyEntity(zone.visualEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    zone.visualEntity = nil
    zone.visualBody = nil
end

function ResourceZones:discoverZone(zone, game, silent)
    if not zone or zone.discovered then return end
    zone.discovered = true
    self:ensureAnchor(zone)
    self:syncPersisted(zone)
    if not silent and game then
        if Sfx and Sfx.play then Sfx.play("ui_confirm", 0.55) end
        require("Modules.Progression.ProfessionTracks"):addXp("explorer", 12, game)
        local kindLabel = zone.kind == "gas" and "Gas field" or "Radiation anomaly"
        game:notify(string.format("%s discovered: %s (%s)", kindLabel, zone.name, zone.primaryItem), zone.color)
    end
end

--- Populate deterministic Gas Fields and Pulsar/Radiation Anomalies for this system.
---@param game table
function ResourceZones:enterSystem(game)
    self:clear()
    if not game or not game:isTravelGame() then return end
    self.currentSystemId = game.currentSystemId or 1

    local sys = game.galaxy and game.galaxy.systems and game.galaxy.systems[self.currentSystemId]
    local baseSeed = (sys and sys.seed or game.seed or 42) + 441299 + self.currentSystemId * 6133
    local rng = RNG.Create(baseSeed)

    local nextId = 1
    local function addZone(kind, typeDef, radius, coreRadius, capacity)
        local id = nextId
        nextId = nextId + 1
        local pos = pickZonePosition(game, rng, self.zones, kind == "radiation")
        local key = zoneKey(self.currentSystemId, id)
        local saved = self.persisted[key]
        local gen = saved and saved.gen or 0
        -- Run dry long enough ago: a new cloud has formed somewhere else
        if saved and respawnDue(key, gen, saved.spentAt) then
            gen = gen + 1
            saved = { discovered = false, remaining = capacity, gen = gen }
            self.persisted[key] = saved
        end
        pos = self:placeFor(game, baseSeed, nil, id, gen, kind, pos)
        local remaining = saved and saved.remaining ~= nil and saved.remaining or capacity

        local stage, scaleMult = 0, 1.0
        if kind == "gas" then
            stage, scaleMult = gasStageAndScale(remaining, capacity)
        end
        local liveRadius = kind == "gas" and (radius * scaleMult) or radius

        local zone = {
            id = id,
            key = key,
            systemId = self.currentSystemId,
            seed = baseSeed + id * 43 + gen * 977,
            kind = kind,
            name = zoneName(kind, typeDef.name, id, gen),
            typeName = typeDef.name,
            baseSeed = baseSeed,
            gen = gen,
            spentAt = saved and saved.spentAt or nil,
            primaryItem = typeDef.item,
            secondaryItem = typeDef.secondary,
            color = typeDef.color,
            accent = typeDef.accent,
            position = pos,
            baseRadius = radius,
            radius = liveRadius,
            currentRadius = liveRadius,
            targetRadius = liveRadius,
            gasStage = stage,
            harvestPulse = 0.0,
            coreRadius = coreRadius,
            capacity = capacity,
            remaining = remaining,
            discovered = saved and saved.discovered == true or false,
            loudness = kind == "radiation" and 0.85 or 0.45,
            anchorEntity = nil,
            anchorBody = nil,
            visualEntity = nil,
        }
        self:ensureAnchor(zone)
        self.zones[#self.zones + 1] = zone
    end

    local _, hostility = 0, 0
    if game.currentHostility then _, hostility = game:currentHostility() end
    hostility = math.floor(tonumber(hostility) or 0)

    -- What is here comes from the system's survey (known from anywhere);
    -- where each lies, from this system's own draw
    for _, z in ipairs(ExplorationData.survey(sys and sys.seed or game.seed or 42, self.currentSystemId, hostility)) do
        addZone(z.kind, z.type, z.radius, z.coreRadius, z.capacity)
    end
end

--- Return the Gas Field the ship is currently inside (plus 0..1 core depth).
function ResourceZones:activeGasZone(shipPos)
    if not shipPos then return nil, 0 end
    for _, z in ipairs(self.zones) do
        if z.kind == "gas" and z.remaining > 0 then
            local liveRad = z.currentRadius or z.radius
            local d = distance3(shipPos, z.position)
            -- Small 8% wispy fringe buffer so shrinking clouds tighten smoothly
            if d <= liveRad * 1.08 then
                local depth = math.max(0, math.min(1, 1 - d / math.max(0.1, liveRad)))
                return z, depth
            end
        end
    end
    return nil, 0
end

--- Return the Radiation Anomaly the ship is currently inside (plus 1..maxYieldMult intensity and 0..1 heat).
function ResourceZones:activeRadiationZone(shipPos)
    if not shipPos then return nil, 1, 0 end
    local rc = cfg().radiation
    for _, z in ipairs(self.zones) do
        if z.kind == "radiation" and z.remaining > 0 then
            local d = distance3(shipPos, z.position)
            if d <= z.radius then
                local span = math.max(0.1, z.radius - z.coreRadius)
                local heat = math.max(0.05, math.min(1, 1 - math.max(0, d - z.coreRadius) / span))
                local intensity = 1.0 + (rc.maxYieldMult - 1.0) * heat
                return z, intensity, heat
            end
        end
    end
    return nil, 1, 0
end

--- Execute one Nebula Siphon harvest cycle.
---@param game Meridian
---@param zone table the gas cloud
---@param units integer|nil units a cycle
---@return boolean ok, integer|nil take units of the cloud's gas taken
function ResourceZones:scoopCycle(game, zone, units)
    if not zone or zone.remaining < 1 then return false end
    local def = itemByName(zone.primaryItem)
    if not def then return false end
    local hold = PlayerCargo:get()
    local room = hold:getRoomFor(def.id)
    if room < 1 then
        game:notify("Nebula Siphon paused: cargo hold is full.", { 1.0, 0.4, 0.3 })
        ShipVoice.play("cargo_full")
        return false
    end
    local take = math.min(units or 2, math.floor(zone.remaining), room)
    if take < 1 then return false end
    PlayerCargo:add(def.id, take)
    local survey = require("Modules.Exploration.Managers.SystemSurveyLog")
    local sysId = game and game.currentSystemId or 1
    survey:recordResource(sysId, def.id, "gas", take, game)
    zone.remaining = math.max(0, zone.remaining - take)

    -- Shrink cloud radius smoothly & pulse luminous filaments on every harvest
    -- cycle (with a stronger surge whenever crossing a 25% depletion interval)
    local prevStage = zone.gasStage or 0
    local newStage, scaleMult = gasStageAndScale(zone.remaining, zone.capacity)
    zone.gasStage = newStage
    zone.targetRadius = (zone.baseRadius or zone.radius) * scaleMult
    if newStage > prevStage and newStage < 4 then
        zone.harvestPulse = 1.0
    else
        zone.harvestPulse = math.max(zone.harvestPulse or 0, 0.42)
    end
    if spent(zone) then self:beginFade(zone, game) end

    -- Occasional secondary gas trace
    local extraMsg = ""
    if zone.secondaryItem and math.random() < 0.35 then
        local sec = itemByName(zone.secondaryItem)
        if sec and hold:getRoomFor(sec.id) >= 1 then
            PlayerCargo:add(sec.id, 1)
            survey:recordResource(sysId, sec.id, "gas", 1, game)
            extraMsg = string.format(", +1 %s", sec.displayName)
        end
    end

    self:syncPersisted(zone)
    require("Modules.Progression.ProfessionTracks"):addXp("prospector", math.max(4, take * 2), game)
    -- The harvest readout shows the take; only a trace of something else is logged
    if extraMsg ~= "" then game:logMessage("Trace caught" .. extraMsg .. ".", zone.color) end
    return true, take
end

--- Execute one Sunwell Collector harvest cycle.
---@param game Meridian
---@param zone table the radiation zone
---@param units integer|nil units a cycle, before intensity
---@param intensity number|nil how deep in the zone (1 = the edge)
---@return boolean ok, integer|nil take units taken
function ResourceZones:collectCycle(game, zone, units, intensity)
    if not zone or zone.remaining < 1 then return false end
    local def = itemByName(zone.primaryItem)
    if not def then return false end
    local hold = PlayerCargo:get()
    local room = hold:getRoomFor(def.id)
    if room < 1 then
        game:notify("Sunwell Collector paused: cargo hold is full.", { 1.0, 0.4, 0.3 })
        ShipVoice.play("cargo_full")
        return false
    end
    local scaled = math.max(1, math.floor((units or 1) * (intensity or 1) + 0.5))
    local take = math.min(scaled, math.floor(zone.remaining), room)
    if take < 1 then return false end
    PlayerCargo:add(def.id, take)
    local survey = require("Modules.Exploration.Managers.SystemSurveyLog")
    local sysId = game and game.currentSystemId or 1
    survey:recordResource(sysId, def.id, "solar", take, game)
    zone.remaining = math.max(0, zone.remaining - take)
    if spent(zone) then self:beginFade(zone, game) end

    local extraMsg = ""
    if zone.secondaryItem and math.random() < (0.25 + 0.25 * math.min(1, (intensity or 1) - 1)) then
        local sec = itemByName(zone.secondaryItem)
        if sec and hold:getRoomFor(sec.id) >= 1 then
            PlayerCargo:add(sec.id, 1)
            survey:recordResource(sysId, sec.id, "solar", 1, game)
            extraMsg = string.format(", +1 %s", sec.displayName)
        end
    end

    self:syncPersisted(zone)
    require("Modules.Progression.ProfessionTracks"):addXp("prospector", math.max(8, take * 4), game)
    -- The harvest readout shows the take; only a trace of something else is logged
    if extraMsg ~= "" then game:logMessage("Trace caught" .. extraMsg .. ".", zone.color) end
    return true, take
end

--- Per-frame update: discovery, visual streaming, and cosmic radiation hazard.
function ResourceZones:update(game, dt)
    if not game or not game:isTravelGame() or #self.zones == 0 then return end
    self.clock = self.clock + (dt or 0)
    self:updateFades(dt or 0)
    local shipPos = game:shipPosition()
    if not shipPos then return end

    -- Radiation hazard when inside a Pulsar / Radiation Anomaly
    if not game.docked and not game.jump and not game.playerDead and not game.debugGod then
        local radZone, _, heat = self:activeRadiationZone(shipPos)
        if radZone then
            local rc = cfg().radiation
            local defense = game.playerShip and game.playerShip:get(ConstructComponents.Defense)
            local health = game.playerShip and game.playerShip:get(CoreComponents.Health)
            -- How far into the burning core: 0 anywhere in the safe outer band
            local burning = math.max(0, (heat - rc.safeHeat) / (1 - rc.safeHeat))
            local shieldLeft = defense and defense:getCurrentShield() or 0
            if burning > 0 then
                local drain = rc.shieldDrain * (burning ^ 1.4) * dt
                if defense and shieldLeft > 0 then
                    defense:setCurrentShield(math.max(0, shieldLeft - drain))
                elseif health then
                    local burn = rc.hullBurn * burning * dt
                    local hp = health:getCurrentHealth()
                    health:setCurrentHealth(math.max(1, hp - burn))
                end
            end
            self.radWarnTimer = self.radWarnTimer - dt
            if burning <= 0 then
                -- Say once on the way in that out here is safe
                if not self.radSafeSaid then
                    self.radSafeSaid = true
                    game:notify("A radiation zone: the outer band is safe, the core burns through shields.",
                        { 0.85, 0.55, 1.00 })
                end
                self.radWarnTimer = 0
            elseif self.radWarnTimer <= 0 then
                self.radWarnTimer = 4.5
                if shieldLeft <= 5 then
                    game:notify("Radiation: the shields are down and the hull is burning. Get out of the core.",
                        { 1.0, 0.28, 0.25 })
                    ShipVoice.play("radiation_critical")
                else
                    game:notify("The radiation core: your shields are soaking it up, for now.", { 0.85, 0.55, 1.00 })
                    ShipVoice.play("radiation_high")
                end
            end
        else
            self.radWarnTimer = 0
            self.radSafeSaid = false
        end
    end

    -- Periodic sensor discovery & visual streaming
    self.scanTimer = self.scanTimer - dt
    if self.scanTimer > 0 then return end
    self.scanTimer = cfg().scanInterval

    local c = cfg()
    -- Listening alone charts only what is close; further out it takes a scan
    local identifyAt = c.identifyRange * game:fitStat("scanRange", 1) * Config.game.sensors.scan.passiveShare
    for _, z in ipairs(self.zones) do
        -- A cloud that ran dry long enough ago forms again elsewhere
        if z.remaining < 1 and not z.fade and respawnDue(z.key, z.gen or 0, z.spentAt) then
            self:reform(z, game)
        end
        local d = distance3(shipPos, z.position)
        if not z.discovered and d <= identifyAt then
            self:discoverZone(z, game, false)
        end
        if d <= c.streamRange then
            self:spawnVisuals(z)
        elseif d > c.streamRange * 1.4 then
            self:despawnVisuals(z)
        end
    end
end

--- The base range it is charted from by a scan's strength 1 (Config:
--- the exploration data's identify_range), before the fit's scanRange.
---@return number
function ResourceZones:identifyRange()
    return cfg().identifyRange
end

--- Where the zones not found yet roughly are, for the system map.
---@return MapArea[]
function ResourceZones:mapAreas()
    local MapAreas = require("Modules.Exploration.MapAreas")
    local out = {}
    for _, z in ipairs(self.zones) do
        if not z.discovered and not spent(z) then
            local label = z.kind == "gas" and "Gas readings" or "Radiation readings"
            out[#out + 1] = MapAreas.around(z.position, z.seed, label, z.color)
        end
    end
    return out
end

--- Sensor signatures & discovered zone entries for SystemMap and HUD markers.
function ResourceZones:mapEntries(game)
    local out = {}
    if not game or #self.zones == 0 then return out end
    local here = game:shipPosition()
    if not here then return out end
    local c = cfg()
    local scan = game:fitStat("scanRange", 1)
    local reach = game:fitStat("signatureRange", 1)
    local accuracy = math.max(0.1, game:fitStat("signatureAccuracy", 1))
    local sCfg = Config.game.sensors

    for _, z in ipairs(self.zones) do
        if z.anchorEntity and z.anchorEntity:isValid() and not spent(z) then
            local d = distance3(here, z.position)
            if z.discovered then
                out[#out + 1] = {
                    entity = z.anchorEntity,
                    position = z.position,
                    label = z.remaining > 0 and z.name or (z.name .. " (Depleted)"),
                    color = z.remaining > 0 and z.color or { 0.45, 0.50, 0.55 },
                    resourceZone = true,
                    zoneKind = z.kind,
                    discovered = true,
                    zone = z,
                }
            else
                local detectAt = c.detectRange * scan * reach * (0.4 + z.loudness)
                if d <= detectAt then
                    local noise = math.min(d * sCfg.noiseShare * 0.8, sCfg.maxNoise) / accuracy
                    local trackKey = "zone:" .. z.key
                    local offset, track = SignalTracker:observe({
                        key = trackKey, kind = "zone", entity = z.anchorEntity, subject = z, pos = z.position,
                        here = here, noise = noise, identifyAt = c.identifyRange * scan, seed = z.seed,
                        label = z.kind == "gas" and "Gas Pocket Signal" or "Radiation Signal",
                        loudness = z.loudness, now = game.simTime or 0,
                    })
                    out[#out + 1] = {
                        entity = z.anchorEntity,
                        position = z.position,
                        signature = true,
                        resourceZone = true,
                        zoneKind = z.kind,
                        loudness = z.loudness,
                        label = z.kind == "gas" and "Gas Pocket Signal" or "Radiation Signal",
                        color = z.color,
                        offset = offset,
                        uncertainty = track.shownSigma or track.sigma,
                        trackKey = trackKey,
                        zone = z,
                    }
                end
            end
        end
    end
    return out
end

--- Overview entries for discovered gas fields & radiation anomalies.
function ResourceZones:overviewEntries(shipPos)
    local out = {}
    if not shipPos then return out end
    for _, z in ipairs(self.zones) do
        if z.discovered and z.anchorEntity and z.anchorEntity:isValid() and not spent(z) then
            local d = distance3(shipPos, z.position)
            out[#out + 1] = {
                entity = z.anchorEntity,
                name = z.remaining > 0
                    and string.format("%s (%s)", z.name, z.primaryItem)
                    or (z.name .. " (Depleted)"),
                kind = z.kind == "gas" and "Gas Field" or "Radiation",
                category = "resource",
                distance = math.max(0, d - z.radius),
                radius = z.radius,
                color = z.remaining > 0 and z.color or { 0.45, 0.50, 0.55 },
                resourceZone = z,
            }
        end
    end
    return out
end

function ResourceZones:save()
    local out = {}
    for k, v in pairs(self.persisted) do
        out[k] = {
            discovered = v.discovered == true,
            remaining = v.remaining,
            spentAt = v.spentAt,
            gen = v.gen,
        }
    end
    return out
end

function ResourceZones:restore(data)
    self.persisted = {}
    for k, v in pairs(data) do
        self.persisted[k] = { discovered = v.discovered, remaining = v.remaining, spentAt = v.spentAt, gen = v.gen }
    end
end

return ResourceZones
