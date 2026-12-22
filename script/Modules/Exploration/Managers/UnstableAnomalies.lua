local ffi = require("ffi")
local StarHazard = require("Modules.Exploration.Managers.StarHazard")
local Registry = require("Core.ECS.Registry")
local PhysicalEntity = require("Modules.PhysicalEntity")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderingComponents = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Sfx = require("Shared.Audio.Sfx")
local FeedbackCue = require("Shared.Audio.FeedbackCue")
local SignalTracker = require("Modules.Sensors.SignalTracker")
local ShipVoice = require("Shared.Audio.ShipVoice")
local Primitive = require("Shared.Gen.Primitive")
local Copy = require("Shared.Copy")

--- Unstable Anomalies (Wormholes): temporary deep-space shortcuts linking
--- distant star systems (often bridging Secure/Guarded <-> Contested/Lawless).
---
--- Heard from far off as a signal that swells and fades (Config.game.
--- anomalies); charted by scanning it (Modules/Sensors/SignalTracker), or by
--- coming right up to it, or from reverse-engineered data leads. Analysed
--- (scanned again from close), it reads its stability, the risk of going
--- through, and what is on the far side. Rendered as a black hole with a
--- swirling accretion disk (shader/fragment/effect/blackhole_draw.glsl), and traversable by approaching within `transitRange` and pressing
--- Jump (or "Enter Anomaly" in Overview).
--- A wormhole to another system that collapses after a while.
---@class UnstableAnomaly
---@field id integer its index in the system
---@field key string "sysId:id", the persisted state's key
---@field seed GameSeed
---@field position { x: number, y: number, z: number }
---@field destId integer the system it leads to
---@field destName string
---@field destHostilityName string
---@field remaining number seconds until it collapses
---@field discovered boolean
---@field analysed boolean|nil scanned for its stability and far side
---@field collapsed boolean
---@field anchorEntity Entity
---@field anchorBody RigidBody
---@field visualEntity Entity|nil

---@class UnstableAnomalyPersisted
---@field discovered boolean
---@field analysed boolean
---@field remaining number
---@field collapsed boolean

---@class UnstableAnomalyMapEntry
---@field entity Entity
---@field position { x: number, y: number, z: number }
---@field label string
---@field color number[]
---@field anomaly boolean
---@field discovered boolean|nil
---@field signature boolean|nil
---@field resourceZone boolean|nil
---@field loudness number|nil
---@field offset { x: number, y: number, z: number }|nil
---@field uncertainty number|nil
---@field trackKey string|nil

---@class UnstableAnomalies
local UnstableAnomalies = {
    ---@type UnstableAnomaly[] anomalies in the current star system
    anomalies = {},
    ---@type table<string, UnstableAnomalyPersisted> persisted discovery/stability state keyed by "sysId:id"
    persisted = {},
    ---@type integer|nil
    currentSystemId = nil,
    ---@type number
    clock = 0,
    ---@type number
    scanTimer = 0,
}

local Units = require("Shared.Units")
local DETECT_RANGE   = Units.au(2.5) -- passive signature range
local IDENTIFY_RANGE = 2.8e5   -- ~2.8M km auto-discovery range
local STREAM_RANGE   = 2.0e5   -- drawn (the black hole) within this distance
local TRANSIT_RANGE  = 1.2     -- 12 km approach range to enter wormhole
local BASE_LIFETIME  = 1800    -- 30 min game time before collapse

UnstableAnomalies.IDENTIFY_RANGE = IDENTIFY_RANGE

---@type Mesh
local quadMesh
---@type Shader
local quadShader
---@type ShaderBlockType
local QuadDrawBlock
---@type Mesh
local beamMesh

---@param sysId integer|nil
---@param id integer|nil
---@return string
local function anomKey(sysId, id)
    return string.format("%d:%d", sysId or 1, id or 1)
end

---@param a Position|{ x: number, y: number, z: number }
---@param b Position|{ x: number, y: number, z: number }
---@return number
local function distance3(a, b)
    local dx = a.x - b.x
    local dy = a.y - b.y
    local dz = a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function ensureShaders()
    if not quadMesh then
        quadMesh = Primitive.Billboard(-1, -1, 1, 1)
        quadShader = Cache.Shader("billboard/quad_draw", "effect/pulsehead_draw")
        QuadDrawBlock = quadShader:blockType("DrawBlock")
    end
    if not beamMesh then
        beamMesh = Primitive.Billboard(-1, 0, 1, 1)
    end
end

---@param pass RenderPass
---@param eye Position
---@param wx number
---@param wy number
---@param wz number
---@param r number
---@param g number
---@param b number
---@param alpha number
---@param size number
local function drawBillboard(pass, eye, wx, wy, wz, r, g, b, alpha, size)
    local m = Matrix.Translation(wx - eye.x, wy - eye.y, wz - eye.z)
    local d = pass:alloc(QuadDrawBlock) --[[@as DrawBlockData]]
    ffi.copy(d.mWorld, m, 64)
    local u = d.drawUser
    u[0], u[1], u[2], u[3] = r, g, b, alpha
    u[4] = size
    pass:drawMesh(quadMesh)
end

--- The black hole: one ray-traced billboard in the alpha pass (its shadow
--- hides what is behind it), and a soft glow in the additive pass that keeps
--- it a point of light from far off.
---@type Shader
local holeShader
---@type ShaderBlockType
local HoleDrawBlock
local HOLE_SIZE = 1.6   -- the disk's outer radius (game units); the shadow is about a ninth of it

local function ensureHoleShader()
    if not holeShader then
        holeShader = Cache.Shader("billboard/explosion_draw", "effect/blackhole_draw")
        HoleDrawBlock = holeShader:blockType("DrawBlock")
    end
end

--- The disk's tilt, from the seed: mostly edge-on to the system's plane, so
--- the far side arches over the shadow as ships come in.
---@param seed GameSeed|ffi.cdata* (a uint64 cdata seed: tonumber before float maths)
---@return number, number, number
local function diskNormal(seed)
    local a = tonumber(seed % 360) * math.pi / 180
    local tilt = 0.15 + tonumber((seed / 7) % 30) / 100
    local x, y, z = math.sin(tilt) * math.cos(a), math.cos(tilt), math.sin(tilt) * math.sin(a)
    return x, y, z
end

---@param anom UnstableAnomaly
---@return fun(_entity: Entity, blendMode: integer)
local function makeHoleRenderer(anom)
    return function(_entity, blendMode)
        if anom.collapsed then return end
        if blendMode ~= BlendMode.Alpha and blendMode ~= BlendMode.Additive then return end
        ensureShaders()
        local eye = CameraManager:getEye()
        local pass = Renderer:currentPass()
        local t = UnstableAnomalies.clock
        local stab = math.max(0.25, anom.remaining / BASE_LIFETIME)
        local x, y, z = anom.position.x, anom.position.y, anom.position.z

        if blendMode == BlendMode.Alpha then
            ensureHoleShader()
            local camUp = Vec3f(0, 1, 0)
            local cam = CameraManager:getActiveCameraEntity()
            local ct = cam and cam:get(PhysicsComponents.Transform)
            if ct then camUp = ct:getRot():getUp() end
            pass:setPipeline(Pipelines.get(holeShader, Pipelines.Alpha))
            local d = pass:alloc(HoleDrawBlock) --[[@as DrawBlockData]]
            local m = d.mWorld
            m[0], m[5], m[10], m[15] = 1, 1, 1, 1
            local u = d.drawUser
            u[0], u[1], u[2] = t, tonumber(anom.seed % 997), stab        -- time, seed, strength
            u[4], u[5], u[6], u[7] = x - eye.x, y - eye.y, z - eye.z, HOLE_SIZE -- origin, size
            u[8], u[9], u[10] = camUp.x, camUp.y, camUp.z                  -- camera up
            u[12], u[13], u[14] = diskNormal(anom.seed)                    -- disk normal
            pass:drawMesh(quadMesh)
        elseif blendMode == BlendMode.Additive then
            -- A faint warm glow round it, seen from far off
            pass:setPipeline(Pipelines.get(quadShader, Pipelines.Additive))
            drawBillboard(pass, eye, x, y, z, 1.0, 0.86, 0.68, 0.22 * stab, HOLE_SIZE * 0.9)
        end
    end
end

function UnstableAnomalies:reset()
    self:clear()
    self.persisted = {}
    self.currentSystemId = nil
end

function UnstableAnomalies:clear()
    for _, a in ipairs(self.anomalies) do
        if a.visualEntity and a.visualEntity:isValid() then
            Registry:destroyEntity(a.visualEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
        if a.anchorEntity then
            if a.anchorEntity:isValid() then
                Registry:destroyEntity(a.anchorEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
            end
        end
        a.visualEntity, a.anchorEntity = nil, nil
    end
    self.anomalies = {}
end

---@param anom UnstableAnomaly
function UnstableAnomalies:syncPersisted(anom)
    self.persisted[anom.key] = {
        discovered = anom.discovered,
        analysed = anom.analysed == true,
        remaining = anom.remaining,
        collapsed = anom.collapsed,
    }
end

--- How loud its signal is now, 0..1: it swells and fades on a cycle of its
--- own (Config.game.anomalies), loud for a share of it.
---@param anom UnstableAnomaly
---@return number
function UnstableAnomalies:loudnessOf(anom)
    local c = Config.game.anomalies
    -- tonumber: the seed may be uint64 cdata, whose % and / stay integer cdata
    local seed = anom.seed or 0
    local period = c.period + tonumber(seed % 997) / 997 * c.periodSpread
    local phase = tonumber(seed % 101) / 101
    local x = math.sin(2 * math.pi * (self.clock / period + phase))
    -- x is above this for `loudShare` of the cycle
    local edge = math.cos(math.pi * c.loudShare)
    local swell = math.max(0, math.min(1, (x - edge) / math.max(1e-3, 1 - edge) * 2))
    return c.quietLoudness + (1 - c.quietLoudness) * swell
end

--- The risk, 0..1, of a rough transit through it now.
---@param anom UnstableAnomaly
---@return number
function UnstableAnomalies.transitRisk(anom)
    local c = Config.game.anomalies
    return c.maxRisk * math.max(0, math.min(1, 1 - anom.remaining / c.riskBelow))
end

--- Analysed: its stability, the risk of going through, and the far side.
---@param anom UnstableAnomaly
---@param game Meridian
---@return string[]
function UnstableAnomalies:analyse(anom, game)
    anom.analysed = true
    self:syncPersisted(anom)
    local lines = {
        "leads to: " .. anom.destName,
        "far side: " .. anom.destHostilityName .. " space",
        string.format("stable for: %d:%02d", math.floor(anom.remaining / 60), math.floor(anom.remaining % 60)),
        string.format("transit risk: %d%%", math.floor(UnstableAnomalies.transitRisk(anom) * 100 + 0.5)),
    }
    local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
    local jumps = game and game.galaxy and BountyBoard.jumpsBetween(game.galaxy, game.currentSystemId, anom.destId)
    if jumps and jumps > 1 then
        lines[#lines + 1] = "shortcut: saves " .. Copy.plural(jumps - 1, "jump")
    elseif jumps then
        lines[#lines + 1] = "shortcut: next door (1 jump by gate)"
    end
    return lines
end

---@param anom UnstableAnomaly|nil
---@param game Meridian|nil
---@param silent boolean|nil
function UnstableAnomalies:discover(anom, game, silent)
    if not anom or anom.discovered or anom.collapsed then return end
    anom.discovered = true
    require("Modules.Progression.Academy"):note("anomaly")
    if game and game.currentSystemId then
        require("Modules.Exploration.Managers.SystemSurveyLog"):recordAnomaly(game.currentSystemId, anom, game)
    end
    self:syncPersisted(anom)
    if not silent and game then
        if Sfx and Sfx.cue then Sfx.cue("discovery_anomaly") end
        ShipVoice.play("anomaly_detected", { skipCue = true })
        require("Modules.Progression.ProfessionTracks"):addXp("explorer", 25, game)
        game:notify(string.format("An unstable anomaly: it leads to %s (%s space), until it collapses.",
            anom.destName, anom.destHostilityName), { 0.68, 0.50, 1.00 })
    end
end

--- Reveal the first undiscovered anomaly in this system (e.g. from Reverse Engineering data).
function UnstableAnomalies:revealOne(game)
    for _, a in ipairs(self.anomalies) do
        if not a.discovered and not a.collapsed then
            self:discover(a, game, true)
            return a
        end
    end
    return nil
end

--- Populate 1 (or 2 in Contested/Lawless) Unstable Anomaly in the current system,
--- preferring a shortcut linking opposite security tiers across the galaxy.
---@param game Meridian
function UnstableAnomalies:enterSystem(game)
    self:clear()
    if not game or not game:isTravelGame() or not game.galaxy then return end
    local systems = game.galaxy.systems or {}
    if #systems < 2 then return end

    self.currentSystemId = game.currentSystemId or 1
    local curSys = systems[self.currentSystemId]
    local curH = curSys and curSys.hostility or 1
    local baseSeed = (curSys and curSys.seed or game.seed or 42) + 773191 + self.currentSystemId * 4993
    local rng = RNG.Create(baseSeed)

    -- Prefer linking Secure/Guarded (0..2) <-> Contested/Lawless (3..4)
    ---@type integer[]
    local preferred = {}
    ---@type integer[]
    local fallback = {}
    for id, sys in ipairs(systems) do
        if id ~= self.currentSystemId then
            local h = sys.hostility or 1
            local opposite = (curH <= 2 and h >= 3) or (curH >= 3 and h <= 2)
            if opposite then preferred[#preferred + 1] = id else fallback[#fallback + 1] = id end
        end
    end
    local pool = #preferred > 0 and preferred or fallback
    if #pool == 0 then return end

    ---@type table<integer, { name: string }>
    local levels = Config.game.hostility.levels
    local count = curH >= 3 and 2 or 1
    local AU = 1.5e7

    for i = 1, math.min(count, #pool) do
        local destId = pool[rng:getInt(1, #pool)]
        local destSys = systems[destId]
        local destLevel = levels[destSys.hostility or 1] or levels[1]
        local r = AU * (1.4 + rng:getUniform() * 3.8)
        local ang = rng:getUniform() * math.pi * 2
        local y = (rng:getUniform() * 2 - 1) * AU * 0.14
        local pos = StarHazard.keepOut(game, { x = math.cos(ang) * r, y = y, z = math.sin(ang) * r })
        local key = anomKey(self.currentSystemId, i)
        local saved = self.persisted[key]

        local entity = PhysicalEntity("UnstableAnomaly", baseSeed + i * 31, PhysicsComponents.RigidBody())
        local rb = RigidBody.CreateSphere()
        rb:setKinematic(true)
        rb:setCollidable(false)
        rb:setPos(Position(pos.x, pos.y, pos.z))
        rb:setScale(0.35)
        entity:get(PhysicsComponents.RigidBody):setRigidBody(rb)
        local tr = entity:get(PhysicsComponents.Transform)
        if tr then
            tr:setPos(Position(pos.x, pos.y, pos.z))
            tr:setScale(0.35)
        end

        ---@type UnstableAnomaly
        local anom = {
            id = i,
            key = key,
            seed = baseSeed + i * 31,
            position = pos,
            destId = destId,
            destName = destSys.name or ("System " .. destId),
            destHostilityName = destLevel.name or "Unknown",
            remaining = saved and saved.remaining or BASE_LIFETIME,
            discovered = saved and saved.discovered == true or false,
            analysed = saved and saved.analysed == true or false,
            collapsed = saved and saved.collapsed == true or false,
            anchorEntity = entity,
            anchorBody = rb,
            visualEntity = nil,
        }
        self.anomalies[#self.anomalies + 1] = anom
    end
end

--- Return the discovered Unstable Anomaly within transitRange, or nil.
---@param shipPos Position|nil
---@return UnstableAnomaly|nil
function UnstableAnomalies:inRange(shipPos)
    if not shipPos then return nil end
    for _, a in ipairs(self.anomalies) do
        if a.discovered and not a.collapsed and distance3(shipPos, a.position) <= TRANSIT_RANGE then
            return a
        end
    end
    return nil
end

--- Enter an Unstable Anomaly: jumps directly to its linked destination system!
---@param game Meridian|nil
---@param anom UnstableAnomaly|nil
---@return boolean
function UnstableAnomalies:enter(game, anom)
    if not game or not anom or anom.collapsed then return false end
    local dest = game.galaxy and game.galaxy.systems and game.galaxy.systems[anom.destId]
    if not dest then return false end
    require("Modules.Progression.ProfessionTracks"):addXp("explorer", 30, game)
    FeedbackCue.emit("anomaly_enter")
    -- Late in its life the way through is rough
    local risk = UnstableAnomalies.transitRisk(anom)
    if risk > 0 and math.random() < risk and not game.debugGod then
        local CoreComponents = require("Modules.Core.Components")
        local health = game.playerShip and game.playerShip:get(CoreComponents.Health)
        local hit = 0
        if health then
            hit = health:getMaxHealth() * Config.game.anomalies.damage
            health:setCurrentHealth(math.max(1, health:getCurrentHealth() - hit))
        end
        FeedbackCue.emit("anomaly_rough_transit", hit > 0 and hit or nil)
        game:notify("Rough transit: the anomaly's collapse tore at the hull.", { 1.0, 0.4, 0.35 })
    end
    local syntheticGate = {
        destination = { id = anom.destId, name = dest.name },
        position = anom.position,
        entity = anom.anchorEntity,
    }
    game:startJump(syntheticGate, true)
    return true
end

---@param game Meridian|nil
---@param dt number
function UnstableAnomalies:update(game, dt)
    if not game or not game:isTravelGame() or #self.anomalies == 0 then return end
    self.clock = self.clock + (dt or 0)
    local shipPos = game:shipPosition()
    if not shipPos then return end

    for _, a in ipairs(self.anomalies) do
        if not a.collapsed then
            a.remaining = a.remaining - dt
            if a.remaining <= 0 then
                a.collapsed = true
                if a.visualEntity and a.visualEntity:isValid() then
                    Registry:destroyEntity(a.visualEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
                    a.visualEntity = nil
                end
                self:syncPersisted(a)
                if a.discovered then
                    game:alert("ANOMALY", "Unstable Anomaly to " .. a.destName .. " has collapsed.", { 0.75, 0.55, 0.95 })
                    ShipVoice.play("anomaly_collapsed")
                end
            end
        end
    end

    self.scanTimer = self.scanTimer - dt
    if self.scanTimer > 0 then return end
    self.scanTimer = 0.35

    -- Listening alone charts only what is close; further out it takes a scan
    local identifyAt = IDENTIFY_RANGE * game:fitStat("scanRange", 1) * Config.game.sensors.scan.passiveShare
    for _, a in ipairs(self.anomalies) do
        if not a.collapsed then
            local d = distance3(shipPos, a.position)
            if not a.discovered and d <= identifyAt then
                self:discover(a, game, false)
            end
            if d <= STREAM_RANGE and not (a.visualEntity and a.visualEntity:isValid()) then
                local ve = PhysicalEntity("UnstableAnomalyVisual", a.seed + 9000,
                    RenderingComponents.PointLight(Color(1.0, 0.85, 0.65, 1.0), 3.0, 4.0),
                    RenderingComponents.Render(makeHoleRenderer(a)))
                local tr = ve:get(PhysicsComponents.Transform)
                if tr then tr:setPos(Position(a.position.x, a.position.y, a.position.z)) end
                a.visualEntity = ve
            elseif d > STREAM_RANGE * 1.4 and a.visualEntity and a.visualEntity:isValid() then
                Registry:destroyEntity(a.visualEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
                a.visualEntity = nil
            end
        end
    end
end

--- Where the anomalies not found yet roughly are, for the system map.
---@return MapArea[]
function UnstableAnomalies:mapAreas()
    local MapAreas = require("Modules.Exploration.MapAreas")
    ---@type MapArea[]
    local out = {}
    for _, a in ipairs(self.anomalies) do
        if not a.discovered and not a.collapsed then
            out[#out + 1] = MapAreas.around(a.position, a.seed, "Anomalous readings", { 0.65, 0.48, 1.00 })
        end
    end
    return out
end

---@param game Meridian|nil
---@return UnstableAnomalyMapEntry[]
function UnstableAnomalies:mapEntries(game)
    ---@type UnstableAnomalyMapEntry[]
    local out = {}
    if not game or #self.anomalies == 0 then return out end
    local here = game:shipPosition()
    if not here then return out end
    local scan = game:fitStat("scanRange", 1)
    local reach = game:fitStat("signatureRange", 1)
    local accuracy = math.max(0.1, game:fitStat("signatureAccuracy", 1))
    local sCfg = Config.game.sensors

    for _, a in ipairs(self.anomalies) do
        if not a.collapsed and a.anchorEntity and a.anchorEntity:isValid() then
            local d = distance3(here, a.position)
            if a.discovered then
                out[#out + 1] = {
                    entity = a.anchorEntity,
                    position = a.position,
                    label = "Unstable wormhole to " .. a.destName,
                    color = { 0.65, 0.48, 1.00 },
                    anomaly = true,
                    discovered = true,
                }
            else
                -- Heard further while it swells; once heard, followed through
                -- its quiet spells
                local loud = self:loudnessOf(a)
                local key = "anomaly:" .. a.key
                local heard = SignalTracker:get(key) ~= nil
                local detectAt = DETECT_RANGE * scan * reach * (heard and 1 or (0.35 + 0.65 * loud))
                if d <= detectAt then
                    local noise = math.min(d * sCfg.noiseShare * 0.7, sCfg.maxNoise) / accuracy
                    local offset, track = SignalTracker:observe({
                        key = key, kind = "anomaly", entity = a.anchorEntity, subject = a, pos = a.position,
                        here = here, noise = noise, identifyAt = IDENTIFY_RANGE * scan, seed = a.seed,
                        label = "Unstable Anomaly Signal", loudness = loud, now = game.simTime or 0,
                    })
                    out[#out + 1] = {
                        entity = a.anchorEntity,
                        position = a.position,
                        signature = true,
                        anomaly = true,
                        resourceZone = true,
                        loudness = loud,
                        label = loud >= 0.5 and "Unstable Anomaly Signal (Swelling)" or "Unstable Anomaly Signal (Faint)",
                        color = { 0.65, 0.48, 1.00 },
                        offset = offset,
                        uncertainty = track.shownSigma or track.sigma,
                        trackKey = key,
                    }
                end
            end
        end
    end
    return out
end

---@param shipPos Position|nil
---@return OverviewEntry[]
function UnstableAnomalies:overviewEntries(shipPos)
    ---@type OverviewEntry[]
    local out = {}
    if not shipPos then return out end
    for _, a in ipairs(self.anomalies) do
        if a.discovered and not a.collapsed and a.anchorEntity and a.anchorEntity:isValid() then
            local d = distance3(shipPos, a.position)
            out[#out + 1] = {
                entity = a.anchorEntity,
                name = string.format("Unstable wormhole to %s", a.destName),
                kind = "Wormhole",
                category = "gate",
                distance = math.max(0, d - 0.35),
                radius = 0.35,
                color = { 0.65, 0.48, 1.00 },
                anomaly = a,
            }
        end
    end
    return out
end

---@return table<string, UnstableAnomalyPersisted>
function UnstableAnomalies:save()
    ---@type table<string, UnstableAnomalyPersisted>
    local out = {}
    for k, v in pairs(self.persisted) do
        out[k] = { discovered = v.discovered == true, analysed = v.analysed == true, remaining = v.remaining,
            collapsed = v.collapsed == true }
    end
    return out
end

---@param data table<string, { discovered: boolean, analysed: boolean, remaining: number|nil, collapsed: boolean }>
function UnstableAnomalies:restore(data)
    self.persisted = {}
    for k, v in pairs(data) do
        self.persisted[k] = { discovered = v.discovered, analysed = v.analysed,
            remaining = v.remaining, collapsed = v.collapsed }
    end
end

return UnstableAnomalies
