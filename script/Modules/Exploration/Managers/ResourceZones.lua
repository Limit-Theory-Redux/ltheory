local ffi = require("ffi")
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
--- Seconds a zone takes to fade away once it's harvested dry.
local FADE_TIME = 2.5

--- Harvested dry: nothing left a cycle can take. Gone from the HUD, the
--- overview and the map; its cloud or jets fade out (`zone.fade`, 1 to 0).
---@param zone table
---@return boolean
local function spent(zone)
    return zone.remaining < 1
end
local beamMesh, beamShader, BeamDrawBlock

local function cfg()
    return ExplorationData.zones()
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

local function pickWeighted(rng, list)
    local total = 0
    for _, t in ipairs(list) do total = total + (t.weight or 1) end
    local roll = rng:getUniform() * total
    local acc = 0
    for _, t in ipairs(list) do
        acc = acc + (t.weight or 1)
        if roll <= acc then return t end
    end
    return list[1]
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

--- Build the additive render callback for a streamed zone.
local function makeZoneRenderer(zone)
    -- The seed as a plain number for float maths: it may be uint64 cdata
    -- (game seeds come from rng:get64), which math.sin and float arithmetic reject
    local phase = tonumber(zone.seed % 65536)
    return function(_entity, blendMode)
        if blendMode ~= BlendMode.Additive then return end
        -- Harvested dry: it fades out (and a gas cloud spreads as it thins)
        local fade = spent(zone) and (zone.fade or 0) or 1
        if fade <= 0 then return end
        local spread = 1 + (1 - fade) * 0.6
        ensureShaders()
        local eye = CameraManager:getEye()
        local pass = Renderer:currentPass()
        local t = ResourceZones.clock
        local c = zone.color
        local fill = math.max(0.25, zone.remaining / math.max(1, zone.capacity))

        if zone.kind == "gas" then
            pass:setPipeline(Pipelines.get(quadShader, Pipelines.Additive))
            for _, w in ipairs(zone.wisps) do
                local ang = w.angle + t * w.speed
                local wx = zone.position.x + math.cos(ang) * w.r
                local wy = zone.position.y + w.y + math.sin(t * 0.25 + w.phase) * 0.12
                local wz = zone.position.z + math.sin(ang) * w.r
                local pulse = 0.85 + 0.15 * math.sin(t * 0.6 + w.phase)
                drawBillboard(pass, eye, wx, wy, wz,
                    c[1], c[2], c[3], w.alpha * fill * pulse * fade, w.size * spread)
            end
        else
            -- Pulsar / Radiation Anomaly: bright pulsing core + twin precessing relativistic jets
            local pulse = 0.72 + 0.28 * math.sin(t * 4.8 + phase)
            pass:setPipeline(Pipelines.get(quadShader, Pipelines.Additive))
            -- Outer halo
            drawBillboard(pass, eye, zone.position.x, zone.position.y, zone.position.z,
                c[1], c[2], c[3], 0.35 * fill * pulse * fade, zone.radius * 0.75)
            -- Hot inner core
            drawBillboard(pass, eye, zone.position.x, zone.position.y, zone.position.z,
                0.92, 0.88, 1.00, 0.90 * pulse * fade * fade, zone.coreRadius * 0.65 * fade)

            -- Twin precessing relativistic jets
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
end

local function addLabel(game, entity, text, color, kind)
    if not game or not game.labeledEntities or not entity then return end
    game.labeledEntities[entity.id] = {
        entity = entity,
        name = text,
        color = color,
        kind = kind or "resource",
    }
end

local function removeLabel(game, entity)
    if not game or not game.labeledEntities or not entity then return end
    game.labeledEntities[entity.id] = nil
end

local function pickZonePosition(game, rng, existing, isRadiation)
    local avoid = { { pos = { x = 0, y = 0, z = 0 }, radius = 3.5e6 } }
    local docks = game.npcs and game.npcs.places and game.npcs.places.docks or {}
    for _, d in ipairs(docks) do
        if d.position then avoid[#avoid + 1] = { pos = d.position, radius = 3.5e4 } end
    end
    local AU = 1.5e7
    local minAU = isRadiation and 0.45 or 1.0
    local maxAU = isRadiation and 2.8 or 6.2
    for _ = 1, 24 do
        local r = AU * (minAU + rng:getUniform() * (maxAU - minAU))
        local ang = rng:getUniform() * math.pi * 2
        local y = (rng:getUniform() * 2 - 1) * AU * 0.10
        local pos = { x = math.cos(ang) * r, y = y, z = math.sin(ang) * r }
        local ok = true
        for _, a in ipairs(avoid) do
            if distance3(pos, a.pos) < a.radius then ok = false break end
        end
        if ok then
            for _, other in ipairs(existing) do
                if distance3(pos, other.position) < 4.0e6 then ok = false break end
            end
        end
        if ok then return pos end
    end
    local r = AU * (minAU + rng:getUniform() * 2.0)
    local ang = rng:getUniform() * math.pi * 2
    return { x = math.cos(ang) * r, y = 0, z = math.sin(ang) * r }
end

function ResourceZones:reset()
    self:clear()
    self.persisted = {}
    self.currentSystemId = nil
end

function ResourceZones:clear(game)
    for _, z in ipairs(self.zones) do
        self:despawnVisuals(z)
        if z.anchorEntity then
            removeLabel(game, z.anchorEntity)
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
    self.persisted[zone.key] = {
        discovered = zone.discovered,
        remaining = zone.remaining,
    }
end

function ResourceZones:updateZoneLabel(zone, game)
    if not zone.discovered or not zone.anchorEntity then return end
    if spent(zone) then
        removeLabel(game, zone.anchorEntity)
        return
    end
    local text
    if zone.remaining <= 0 then
        text = zone.name .. " (Depleted)"
    else
        text = string.format("%s [%s · %d]", zone.name, zone.primaryItem, math.floor(zone.remaining))
    end
    local col = zone.remaining <= 0 and { 0.45, 0.50, 0.55 } or zone.color
    addLabel(game, zone.anchorEntity, text, col, zone.kind == "gas" and "gas_field" or "radiation_zone")
end

function ResourceZones:ensureAnchor(zone, game)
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
    self:updateZoneLabel(zone, game)
end

function ResourceZones:spawnVisuals(zone)
    if zone.visualEntity and zone.visualEntity:isValid() then return end
    -- Harvested dry (and done fading): nothing to see
    if spent(zone) and not zone.fade then return end
    local c = zone.color
    local lightColor = Color(c[1], c[2], c[3], 1.0)
    local lightRadius = zone.radius * 1.4
    local lightIntensity = zone.kind == "gas" and 2.2 or 4.5
    local entity = PhysicalEntity(
        zone.kind == "gas" and "GasCloudVisual" or "PulsarVisual",
        zone.seed + 5000,
        RenderingComponents.PointLight(lightColor, lightRadius, lightIntensity),
        RenderingComponents.Render(makeZoneRenderer(zone))
    )
    local tr = entity:get(PhysicsComponents.Transform)
    if tr then
        tr:setPos(Position(zone.position.x, zone.position.y, zone.position.z))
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
    removeLabel(game, zone.anchorEntity)
    if game then
        game:notify(string.format("%s is spent: the %s disperses.", zone.name,
            zone.kind == "gas" and "cloud" or "anomaly"), { 0.70, 0.78, 0.85 })
    end
end

--- Each frame: the spent zones fade, their lights with them; faded out,
--- their visuals go.
---@param dt number
function ResourceZones:updateFades(dt)
    for _, z in ipairs(self.zones) do
        if z.fade then
            z.fade = z.fade - dt / FADE_TIME
            local visual = z.visualEntity and z.visualEntity:isValid() and z.visualEntity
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
        Registry:destroyEntity(zone.visualEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    zone.visualEntity = nil
end

function ResourceZones:discoverZone(zone, game, silent)
    if not zone or zone.discovered then return end
    zone.discovered = true
    self:ensureAnchor(zone, game)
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
    self:clear(game)
    if not game or not game:isTravelGame() then return end
    self.currentSystemId = game.currentSystemId or 1

    local sys = game.galaxy and game.galaxy.systems and game.galaxy.systems[self.currentSystemId]
    local baseSeed = (sys and sys.seed or game.seed or 42) + 441299 + self.currentSystemId * 6133
    local rng = RNG.Create(baseSeed)
    local c = cfg()

    local nextId = 1
    local function addZone(kind, typeDef, radius, coreRadius, capacity)
        local id = nextId
        nextId = nextId + 1
        local pos = pickZonePosition(game, rng, self.zones, kind == "radiation")
        local key = zoneKey(self.currentSystemId, id)
        local saved = self.persisted[key]

        local wisps = {}
        if kind == "gas" then
            for w = 1, 16 do
                wisps[w] = {
                    angle = rng:getUniform() * math.pi * 2,
                    r = rng:getUniform() * radius * 0.72,
                    y = (rng:getUniform() * 2 - 1) * radius * 0.35,
                    speed = (rng:getUniform() * 2 - 1) * 0.08,
                    phase = rng:getUniform() * math.pi * 2,
                    size = radius * (0.45 + rng:getUniform() * 0.55),
                    alpha = 0.16 + rng:getUniform() * 0.14,
                }
            end
        end

        local zone = {
            id = id,
            key = key,
            systemId = self.currentSystemId,
            seed = baseSeed + id * 43,
            kind = kind,
            name = string.format("%s %s-%d", typeDef.name, kind == "gas" and "G" or "P", id),
            primaryItem = typeDef.item,
            secondaryItem = typeDef.secondary,
            color = typeDef.color,
            position = pos,
            radius = radius,
            coreRadius = coreRadius,
            capacity = capacity,
            remaining = saved and saved.remaining ~= nil and saved.remaining or capacity,
            discovered = saved and saved.discovered == true or false,
            loudness = kind == "radiation" and 0.85 or 0.45,
            wisps = wisps,
            anchorEntity = nil,
            anchorBody = nil,
            visualEntity = nil,
        }
        self:ensureAnchor(zone, game)
        self.zones[#self.zones + 1] = zone
    end

    local _, hostility = 0, 0
    if game.currentHostility then _, hostility = game:currentHostility() end
    hostility = math.floor(tonumber(hostility) or 0)

    local gasTypes = ExplorationData.filterByHostility(c.gas.types, hostility)
    if #gasTypes > 0 then
        local gasCount = rng:getInt(c.gas.perSystem[1], c.gas.perSystem[2])
        for _ = 1, gasCount do
            local td = pickWeighted(rng, gasTypes)
            local rad = c.gas.radius[1] + rng:getUniform() * (c.gas.radius[2] - c.gas.radius[1])
            local cap = rng:getInt(c.gas.capacity[1], c.gas.capacity[2])
            addZone("gas", td, rad, rad * 0.35, cap)
        end
    end

    local radTypes = ExplorationData.filterByHostility(c.radiation.types, hostility)
    if #radTypes > 0 then
        local radCount = rng:getInt(c.radiation.perSystem[1], c.radiation.perSystem[2])
        for _ = 1, radCount do
            local td = pickWeighted(rng, radTypes)
            local rad = c.radiation.radius[1] + rng:getUniform() * (c.radiation.radius[2] - c.radiation.radius[1])
            local cap = rng:getInt(c.radiation.capacity[1], c.radiation.capacity[2])
            addZone("radiation", td, rad, c.radiation.coreRadius, cap)
        end
    end
end

--- Return the Gas Field the ship is currently inside (plus 0..1 core depth).
function ResourceZones:activeGasZone(shipPos)
    if not shipPos then return nil, 0 end
    for _, z in ipairs(self.zones) do
        if z.kind == "gas" and z.remaining > 0 then
            local d = distance3(shipPos, z.position)
            if d <= z.radius then
                local depth = math.max(0, math.min(1, 1 - d / z.radius))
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
    self:updateZoneLabel(zone, game)
    require("Modules.Progression.ProfessionTracks"):addXp("prospector", math.max(4, take * 2), game)
    game:notify(string.format("Scooped +%d %s%s  ·  %d left in cloud",
        take, def.displayName, extraMsg, math.floor(zone.remaining)), zone.color)
    return true
end

--- Execute one Sunwell Collector harvest cycle.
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
    self:updateZoneLabel(zone, game)
    require("Modules.Progression.ProfessionTracks"):addXp("prospector", math.max(8, take * 4), game)
    game:notify(string.format("Collected +%d %s%s (%.1fx flux)  ·  %d left",
        take, def.displayName, extraMsg, intensity or 1, math.floor(zone.remaining)), zone.color)
    return true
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
        local radZone, intensity, heat = self:activeRadiationZone(shipPos)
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
                    game:notify(string.format("Radiation zone (%.1fx flux): the outer band is safe; the core burns shields.",
                        intensity), { 0.85, 0.55, 1.00 })
                end
                self.radWarnTimer = 0
            elseif self.radWarnTimer <= 0 then
                self.radWarnTimer = 4.5
                if shieldLeft <= 5 then
                    game:notify(string.format("Radiation %.1fx: shields down, the hull is taking damage.", intensity),
                        { 1.0, 0.28, 0.25 })
                    ShipVoice.play("radiation_critical")
                else
                    game:notify(string.format("Radiation core (%.1fx flux): shields absorbing cosmic discharge.", intensity),
                        { 0.85, 0.55, 1.00 })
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
                        uncertainty = track.sigma,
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
        }
    end
    return out
end

function ResourceZones:restore(data)
    self.persisted = {}
    for k, v in pairs(data) do
        self.persisted[k] = { discovered = v.discovered, remaining = v.remaining }
    end
end

return ResourceZones
