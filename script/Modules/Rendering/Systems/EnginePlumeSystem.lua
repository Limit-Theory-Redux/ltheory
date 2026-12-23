--- Engine plumes: the jets out of a ship's stern while it accelerates.
---
--- The nozzles are where the hull's generator put its engines (ShipData's
--- generated engines: CapitalHullGenerator's stern cap and stern pods), put
--- into the world as the turrets are, and sized by each nozzle. A hull
--- without them gets an estimate: nozzles at its stern, more for bigger
--- hulls (by its Targetable size class), one for a small ship up to four
--- for a capital, side by side across it. Each nozzle draws:
---   * a glow at the nozzle (the projectile's pulse head shader), and
---   * the jet (effect/thrusterplume_draw): a white-hot core going over to
---     the engine's colour, narrowing to its tip, flickering, with shock
---     diamonds near the nozzle at full throttle.
---
--- The throttle is how hard the ship is pushing forward: for the player,
--- the thrust key (and boost) as it is pressed; for everyone (the
--- autopilot, NPCs), how fast their speed along their heading is growing.
--- It eases up and down rather than snapping. A ship at rest or coasting
--- shows a faint idle glow; under the travel drive the jet is long and
--- bright. A hidden ship (docked, lost) shows none.
---
--- One render entity draws every ship's plumes (`ensureRenderEntity`), like
--- WeaponCombatSystem's projectiles; `clear` removes it with the scene.
local Pipelines = require("Render.Pipelines")
local SceneDepth = require("Render.SceneDepth")
local Primitive = require("Shared.Gen.Primitive")
local Entity = require("Core.ECS.Entity")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderingComponents = require("Modules.Rendering.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local LightManager = require("Modules.Rendering.Managers.LightManager")

---@class (exact) EnginePlumeState
---@field throttle number
---@field aperture number
---@field heat number
---@field lx number
---@field ly number
---@field lz number
---@field lastSpeed number
---@field lastTick integer

---@class (exact) EnginePlumeSystem
---@field ships { entity: Entity, team?: string }[]
---@field state table<EntityId, EnginePlumeState>
---@field stateKeys EntityId[]
---@field tick integer
---@field plumes EnginePlume[]
---@field lights PointLightData[]
---@field renderEntity Entity|nil
---@field time number
local EnginePlumeSystem = {
    ships = {},       -- the ships drawn this frame: { entity, team }
    state = {},       -- entity id -> throttle, actuator travel, heat and motion history
    stateKeys = {},   -- dense list of active entity ids in `state`
    tick = 0,         -- monotonic update counter for stale-state pruning
    plumes = {},      -- this frame's nozzles to draw
    lights = {},      -- this frame's ship lights (engines, lamps, headlamps), for LightManager
    renderEntity = nil,
    time = 0,
}

-- The look, in the ship's radius (its bounding sphere)
local CFG = {
    stern = 0.92,         -- the nozzles this far back from the centre
    spread = 0.20,        -- side by side, this far apart
    headSize = 0.16,      -- the nozzle glow, at full throttle
    width = 0.10,         -- the jet's half-width at the nozzle
    idleLength = 0.0,     -- absent when stationary / not thrusting
    fullLength = 2.4,     -- at full throttle (boost goes past it)
    travelLength = 7.0,   -- under the travel drive
    idleAlpha = 0.0,
    minThrottle = 0.02,   -- below this, draw no plume
    minSpeed = 0.004,     -- below this speed with no thrust input, target is 0
    -- With the hull's own engine positions (ShipData), in nozzle radii:
    nozzleHead = 1.6,     -- the nozzle glow
    nozzleLength = 8.0,   -- the jet, times the length share above
    refAccel = 0.08,      -- game units/s^2 along the heading that reads as full throttle
    ease = 7.0,           -- how fast the throttle follows (per second)
}

local NOZZLES = { small = 1, medium = 2, large = 3, capital = 4 }

-- The engine's colour, by team
local COLORS = {
    player   = { 0.45, 0.75, 1.00 },
    pirate   = { 1.00, 0.48, 0.20 },
    security = { 0.40, 0.60, 1.00 },
    trader   = { 0.75, 0.90, 1.00 },
    miner    = { 0.95, 0.80, 0.45 },
}
local DEFAULT_COLOR = { 0.55, 0.78, 1.00 }

-- Plume type ids matching thrusterplume_draw.glsl
local PLUME_TYPES = {
    fusion = 2, ion = 1, chemical = 0, pulse = 5, afterburner = 4,
    player   = 2, -- Fusion
    pirate   = 4, -- Afterburner
    security = 1, -- Ion
    trader   = 0, -- Chemical
    miner    = 0, -- Chemical
}
local MIN_STEPS, MAX_STEPS = 8, 16

---@type Mesh
local meshHead
---@type Mesh
local meshCube
---@type Shader
local shaderHead
---@type Shader
local shaderPlume
---@type ShaderBlockType<DrawBlockData>
local DrawBlock
local function ensureResources()
    if meshHead then return end
    meshHead = Primitive.Billboard(-1, -1, 1, 1)
    meshCube = Primitive.Cube()
    shaderHead = Cache.Shader("billboard/quad_draw", "effect/pulsehead_draw")
    shaderPlume = Cache.Shader("wvp", "effect/thrusterplume_draw")
    DrawBlock = shaderHead:blockType("DrawBlock")
end

---@param x number
---@param a number
---@param b number
---@return number
local function clamp(x, a, b) return math.max(a, math.min(b, x)) end

---@class (exact) HullLampPoint
---@field x number
---@field y number
---@field z number
---@field r number
---@field g number
---@field b number
---@field size number

---@class (exact) HullEnginePoint
---@field x number
---@field y number
---@field z number
---@field radius number
---@field skirt? number
---@field jetLength? number
---@field plume? string

---@class (exact) HullPointsEntry
---@field lamps HullLampPoint[]|nil the hull's lamps it was listed from
---@field engines HullEnginePoint[]|nil the hull's engines it was listed from
---@field points ShipPoints the lamps, then the engines

-- Each hull's lamps and nozzles, listed once (ShipPoints, Rust), placed into
-- the world each frame in one call
---@type table<ShipDataComponent, HullPointsEntry>
local hullPoints = setmetatable({}, { __mode = "k" })

--- The hull's lamps and engines, placed for where the ship is now: the
--- lamps are points 0..#lamps-1, the engines the ones after.
---@param shipData ShipDataComponent
---@param lamps HullLampPoint[]|nil
---@param engines HullEnginePoint[]|nil
---@param pos Position the ship's
---@param rot Quat
---@param scale number
---@return ShipPoints
local function placeHullPoints(shipData, lamps, engines, pos, rot, scale)
    local entry = hullPoints[shipData]
    if not entry or entry.lamps ~= lamps or entry.engines ~= engines then
        local points = entry and entry.points or ShipPoints.Create()
        points:clear()
        for _, lamp in ipairs(lamps or {}) do points:add(lamp.x, lamp.y, lamp.z) end
        for _, e in ipairs(engines or {}) do points:add(e.x, e.y, e.z) end
        entry = { lamps = lamps, engines = engines, points = points }
        hullPoints[shipData] = entry
    end
    entry.points:place(pos, rot, scale)
    return entry.points
end

--- The next light of this frame's list, reused from the last (and its
--- position with it)
---@param self EnginePlumeSystem
---@param n integer
---@param x number
---@param y number
---@param z number
---@param r number
---@param g number
---@param b number
---@param radius number
---@param intensity number
---@return PointLightData
local function pushLight(self, n, x, y, z, r, g, b, radius, intensity)
    local light = self.lights[n]
    if not light then
        light = { color = Vec3f(0, 0, 0), pos = Position(0, 0, 0), radius = 0, intensity = 0 }
        self.lights[n] = light
    end
    light.pos.x, light.pos.y, light.pos.z = x, y, z
    light.color.x, light.color.y, light.color.z = r, g, b
    light.radius, light.intensity = radius, intensity
    light.dir, light.cone = nil, nil
    return light
end

--- Populate the next plume entry of this frame's list, reusing any existing table.
---@param plumes EnginePlume[]
---@param count integer
---@param x number
---@param y number
---@param z number
---@param fx number
---@param fy number
---@param fz number
---@param r number
---@param g number
---@param b number
---@param alpha number
---@param throttle number
---@param head number
---@param width number
---@param length number
---@param plumeType integer
---@param seed number
---@return EnginePlume
local function pushPlume(plumes, count, x, y, z, fx, fy, fz, r, g, b, alpha, throttle, head, width, length, plumeType, seed)
    local p = plumes[count]
    if not p then
        p = {
            x = x, y = y, z = z,
            fx = fx, fy = fy, fz = fz,
            r = r, g = g, b = b,
            alpha = alpha, throttle = throttle,
            head = head, width = width, length = length,
            plumeType = plumeType, seed = seed,
        }
        plumes[count] = p
        return p
    end
    p.x, p.y, p.z = x, y, z
    p.fx, p.fy, p.fz = fx, fy, fz
    p.r, p.g, p.b = r, g, b
    p.alpha = alpha
    p.throttle = throttle
    p.head, p.width, p.length = head, width, length
    p.plumeType = plumeType
    p.seed = seed
    return p
end

--- Set the ships to draw plumes for, and how hard each pushes. Once a
--- simulation step.
---@param dt number
---@param ships { entity: Entity, team?: string }[]
function EnginePlumeSystem:update(dt, ships)
    self.time = (self.time + dt) % 1000
    local tick = self.tick + 1
    self.tick = tick
    local state = self.state
    local stateKeys = self.stateKeys
    local stateCount = #stateKeys
    local plumes = self.plumes
    local count = 0
    local ease = 1.0 - math.exp(-CFG.ease * math.max(dt, 0))
    local LCFG = Config.render.shipLights
    local nLights = 0

    for _, s in ipairs(ships) do
        local entity = s.entity
        if entity and entity:isValid() then
            local render = entity:get(RenderingComponents.Render)
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            local rb = rbCmp and rbCmp:getRigidBody()
            if rb and not (render and render.isVisible and not render:isVisible()) then
                local key = entity.id
                local st = state[key]
                local pos = rb:getPos()
                local rot = rb:getRot()
                local fwd = rot:getForward()
                if not st then
                    st = { throttle = 0, aperture = 0, heat = 0,
                        lx = pos.x, ly = pos.y, lz = pos.z, lastSpeed = 0, lastTick = tick }
                    state[key] = st
                    stateCount = stateCount + 1
                    stateKeys[stateCount] = key
                else
                    st.lastTick = tick
                end

                -- How fast it moves along its heading, from where it went
                -- (kinematic NPCs report no velocity of their own)
                local speed = 0
                if dt > 0 then
                    local dx, dy, dz = pos.x - st.lx, pos.y - st.ly, pos.z - st.lz
                    speed = (dx * fwd.x + dy * fwd.y + dz * fwd.z) / dt
                end
                local accel = dt > 0 and (speed - st.lastSpeed) / dt or 0
                st.lx, st.ly, st.lz = pos.x, pos.y, pos.z
                st.lastSpeed = speed
                ---@type number
                local target = clamp(accel / CFG.refAccel, 0, 1)

                -- The player's own thrust key, as pressed
                local ctrl = entity:get(ConstructComponents.ShipFlightControl)
                local pushed = 0
                if ctrl and ctrl.thrustInput then
                    local b = ctrl.boostInput
                    local boost = type(b) == "number" and b or (b and 1 or 0)
                    pushed = math.max(0, ctrl.thrustInput) * (1 + boost * 0.6)
                    if pushed > target then
                        target = pushed
                    end
                    ctrl.thrustInput, ctrl.boostInput = nil, nil
                end
                local drive = entity:get(ConstructComponents.TravelDrive)
                local travel = drive and drive:isActive()
                if travel then
                    target = 1.0
                elseif pushed <= 0 and speed < CFG.minSpeed then
                    target = 0
                end
                st.throttle = st.throttle + (target - st.throttle) * ease
                -- Separate actuator and thermal response. The metal stays
                -- hot briefly after cutoff while the iris settles shut.
                local pressure = clamp(st.throttle, 0, 1)
                local opening = pressure * pressure * (3 - 2 * pressure)
                local step = math.max(dt, 0)
                local servo = opening > st.aperture and 9 or 5
                st.aperture = st.aperture + (opening - st.aperture) * (1 - math.exp(-servo * step))
                local thermal = pressure > st.heat and 12 or 2.6
                st.heat = st.heat + (pressure - st.heat) * (1 - math.exp(-thermal * step))

                -- The lamps at its glowing parts, and its headlamp
                local shipRadius = math.max(rb:getBoundingRadius(), 1e-4)
                local shipData = entity:get(ConstructComponents.ShipData)
                local lamps = shipData and shipData:getGeneratedLamps()
                local engines = shipData and shipData:getGeneratedEngines()
                if lamps and #lamps == 0 then lamps = nil end
                if engines and #engines == 0 then engines = nil end
                ---@cast rbCmp RigidBodyComponent
                local scale = rbCmp:getScale()
                -- Every lamp and nozzle into the world at once (the hull's own
                -- space, as the turrets go: RigidBodyComponent:toWorldScaled)
                local points = (lamps or engines) and placeHullPoints(shipData --[[@as ShipDataComponent]], lamps, engines, pos, rot, scale)
                if lamps and points then
                    for li, lamp in ipairs(lamps) do
                        nLights = nLights + 1
                        local k = li - 1
                        pushLight(self, nLights, points:getX(k), points:getY(k), points:getZ(k),
                            lamp.r, lamp.g, lamp.b,
                            math.max(LCFG.lamp.radius * shipRadius, lamp.size * scale * 2.5),
                            LCFG.lamp.intensity * shipRadius)
                    end
                end
                if LCFG.headlamp.enabled then
                    nLights = nLights + 1
                    local light = pushLight(self, nLights,
                        pos.x + fwd.x * shipRadius * 0.95,
                        pos.y + fwd.y * shipRadius * 0.95,
                        pos.z + fwd.z * shipRadius * 0.95, 1.0, 0.96, 0.88,
                        LCFG.headlamp.radius * shipRadius, LCFG.headlamp.intensity * shipRadius)
                    light.dir0 = light.dir0 or Vec3f(0, 0, 0)
                    light.dir = light.dir0
                    light.dir.x, light.dir.y, light.dir.z = fwd.x, fwd.y, fwd.z
                    light.cone = LCFG.headlamp.cone
                end

                -- Only the recessed slots shimmer at idle. The jet and
                -- additive light come on as pressure rises.
                local th = st.throttle
                if th >= CFG.minThrottle then
                    -- The nozzles: where the hull's generator put its engines
                    -- (ShipData), else estimated from the ship's size, at its stern
                    local radius = shipRadius
                    local color = COLORS[s.team or ""] or DEFAULT_COLOR
                    local plumeType = travel and 1 or (PLUME_TYPES[s.team or ""] or 0)
                    local thClamped = math.min(1, th)
                    local lengthShare = travel and CFG.travelLength * thClamped
                        or (CFG.idleLength + (CFG.fullLength - CFG.idleLength) * th)
                    local alpha = CFG.idleAlpha + (1 - CFG.idleAlpha) * thClamped * (0.38 + 0.62 * st.heat)
                    local headShare = thClamped
                    local widthShare = 0.35 + (travel and 0.95 or 0.65) * thClamped

                    -- Each ship's exhaust leans a little off its team's
                    -- colour (each channel up to ~10% either way, kept by
                    -- the ship's id), so a fleet is not one flat colour.
                    local idNum = type(key) == "number" and (key --[[@as number]]) or (tonumber(key) or 0)
                    local r = clamp(color[1] * (0.9 + 0.2 * ((idNum * 0.618) % 1)), 0, 1)
                    local g = clamp(color[2] * (0.9 + 0.2 * ((idNum * 0.414) % 1)), 0, 1)
                    local b = clamp(color[3] * (0.9 + 0.2 * ((idNum * 0.732) % 1)), 0, 1)
                    local plumeThrottle = travel and 1.5 * thClamped or th
                    local seedBase = idNum % 97

                    if engines and points then
                        local first = lamps and #lamps or 0
                        for i, e in ipairs(engines) do
                            local k = first + i - 1
                            local nozzle = e.radius * scale
                            -- The moving petals extend past the fixed rim.
                            local back = nozzle * (e.skirt or 0)
                            local jetType = (not travel and e.plume) and (PLUME_TYPES[e.plume] or plumeType) or plumeType
                            count = count + 1
                            pushPlume(plumes, count,
                                points:getX(k) - fwd.x * back,
                                points:getY(k) - fwd.y * back,
                                points:getZ(k) - fwd.z * back,
                                fwd.x, fwd.y, fwd.z,
                                r, g, b, alpha, plumeThrottle,
                                nozzle * CFG.nozzleHead * headShare,
                                nozzle * widthShare * 1.8,
                                nozzle * CFG.nozzleLength * lengthShare * (e.jetLength or 1),
                                jetType,
                                (i * 7.31 + seedBase) % 31)
                        end
                    else
                        local targetable = entity:get(ConstructComponents.Targetable)
                        local n = NOZZLES[targetable and targetable:getSizeClass() or "small"] or 1
                        local right = rot:getRight()
                        for i = 1, n do
                            local side = (i - (n + 1) / 2) * CFG.spread * radius
                            count = count + 1
                            pushPlume(plumes, count,
                                pos.x - fwd.x * CFG.stern * radius + right.x * side,
                                pos.y - fwd.y * CFG.stern * radius + right.y * side,
                                pos.z - fwd.z * CFG.stern * radius + right.z * side,
                                fwd.x, fwd.y, fwd.z,
                                r, g, b, alpha, plumeThrottle,
                                CFG.headSize * radius * headShare,
                                CFG.width * radius * widthShare * 1.8,
                                lengthShare * radius,
                                plumeType,
                                (i * 7.31 + seedBase) % 31)
                        end
                    end

                    -- The engine light: behind the stern, in the engine's
                    -- colour, as strong as the throttle
                    local last = plumes[count]
                    if last then
                        nLights = nLights + 1
                        local back = radius * 0.25
                        pushLight(self, nLights,
                            pos.x - fwd.x * (radius + back), pos.y - fwd.y * (radius + back),
                            pos.z - fwd.z * (radius + back),
                            last.r, last.g, last.b,
                            LCFG.engine.radius * radius,
                            LCFG.engine.intensity * radius * last.throttle)
                    end
                end
            end
        end
    end
    for index = #plumes, count + 1, -1 do plumes[index] = nil end
    for index = #self.lights, nLights + 1, -1 do self.lights[index] = nil end
    LightManager:setSourceLights("ships", self.lights)
    -- Ships that went
    local ki = 1
    while ki <= stateCount do
        local k = stateKeys[ki]
        local st = state[k]
        if not st or st.lastTick ~= tick then
            state[k] = nil
            stateKeys[ki] = stateKeys[stateCount]
            stateKeys[stateCount] = nil
            stateCount = stateCount - 1
        else
            ki = ki + 1
        end
    end
    if count > 0 then self:ensureRenderEntity() end
end

--- Writes the plume's world matrix (camera-relative) straight into the draw
--- block: `Matrix.LookUp(p - eye, -f, OrthoVector(f))` without allocating a
--- native matrix (and its finalizer) per plume per pass every frame.
---@param m table<integer, number> float[16], column-major
---@param p { x: number, y: number, z: number, fx: number, fy: number, fz: number } plume
---@param eye Position
local function writeWorld(m, p, eye)
    local ilen = 1 / math.sqrt(p.fx * p.fx + p.fy * p.fy + p.fz * p.fz)
    local fx, fy, fz = -p.fx * ilen, -p.fy * ilen, -p.fz * ilen
    -- Math.OrthoVector of the plume direction (-f)
    ---@type number, number, number
    local ux, uy, uz
    if math.abs(fy) < 0.5 then
        ux, uy, uz = -fz, 0, fx
    else
        ux, uy, uz = -fy, fx, 0
    end
    -- s = normalize(f x up), u = s x f
    local sx, sy, sz = fy * uz - fz * uy, fz * ux - fx * uz, fx * uy - fy * ux
    local slen = 1 / math.sqrt(sx * sx + sy * sy + sz * sz)
    sx, sy, sz = sx * slen, sy * slen, sz * slen
    m[0], m[1], m[2], m[3] = sx, sy, sz, 0
    m[4], m[5], m[6], m[7] = sy * fz - sz * fy, sz * fx - sx * fz, sx * fy - sy * fx, 0
    m[8], m[9], m[10], m[11] = -fx, -fy, -fz, 0
    m[12], m[13], m[14], m[15] = p.x - eye.x, p.y - eye.y, p.z - eye.z, 1
end

-- (premultiplied: the jet adds its light and hides what is behind it, by how dense it is)
---@type PipelineState
local PLUME_PIPELINE = { blend = BlendMode.PreMultAlpha, cull = CullFace.Front, depthTest = false, depthWrite = false }

---@class (exact) EnginePlume
---@field x number
---@field y number
---@field z number
---@field fx number
---@field fy number
---@field fz number
---@field length number
---@field width number
---@field r number
---@field g number
---@field b number
---@field throttle number
---@field alpha number
---@field head number
---@field seed number
---@field plumeType integer|nil

--- Draw ray-marched volumetric plume boxes (`Primitive.Cube` + `wvp/thrusterplume_draw`).
---@param pass RenderPass
---@param shader Shader
---@param mesh Mesh
---@param plumes EnginePlume[]
---@param eye Position
---@param time number
local function drawVolumetricPlumes(pass, shader, mesh, plumes, eye, time)
    pass:setPipeline(Pipelines.get(shader, PLUME_PIPELINE))
    SceneDepth.bind(pass, 0)
    for i = 1, #plumes do
        local p = plumes[i]
        local f2 = p.fx * p.fx + p.fy * p.fy + p.fz * p.fz
        if not (f2 > 1e-12 and f2 < math.huge and p.x == p.x and p.y == p.y and p.z == p.z
                and math.abs(p.x + p.y + p.z) < math.huge) then
            goto next_vol
        end
        local invLen = 1.0 / math.sqrt(f2)
        -- Tail direction (backwards from ship forward)
        local bx, by, bz = -p.fx * invLen, -p.fy * invLen, -p.fz * invLen
        local ax, ay, az = 0, 1, 0
        if math.abs(by) > 0.9 then ax, ay, az = 1, 0, 0 end
        local rx, ry, rz = ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
        local rl = math.sqrt(rx * rx + ry * ry + rz * rz)
        rx, ry, rz = rx / rl, ry / rl, rz / rl
        local ux, uy, uz = by * rz - bz * ry, bz * rx - bx * rz, bx * ry - by * rx

        local half = p.length * 0.5
        local width = p.width
        local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
        local dist = math.sqrt(dx * dx + dy * dy + dz * dz)

        local d = pass:alloc(DrawBlock)
        local m = d.mWorld
        m[0], m[1], m[2], m[3] = rx * width, ry * width, rz * width, 0
        m[4], m[5], m[6], m[7] = ux * width, uy * width, uz * width, 0
        m[8], m[9], m[10], m[11] = bx * half, by * half, bz * half, 0
        m[12], m[13], m[14], m[15] = dx + bx * half, dy + by * half, dz + bz * half, 1

        local user = d.drawUser
        user[0], user[1], user[2], user[3] = p.r, p.g, p.b, p.throttle
        user[4], user[5], user[6], user[7] = width, half, time, 0
        local span = math.max(p.length, width * 2) / math.max(dist, 1e-9)
        user[8], user[9], user[10], user[11] =
            p.plumeType or 0, p.seed, math.min(MAX_STEPS, math.ceil(MIN_STEPS + span * 30)), 0
        pass:drawMesh(mesh)
        ::next_vol::
    end
end

--- Draw one billboard sprite per nozzle glow
---@param pass RenderPass
---@param shader Shader
---@param mesh Mesh
---@param plumes EnginePlume[]
---@param eye Position
local function drawHeads(pass, shader, mesh, plumes, eye)
    pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
    for i = 1, #plumes do
        local p = plumes[i]
        local f2 = p.fx * p.fx + p.fy * p.fy + p.fz * p.fz
        if not (f2 > 1e-12 and f2 < math.huge and p.x == p.x and p.y == p.y and p.z == p.z
                and math.abs(p.x + p.y + p.z) < math.huge) then
            goto next_head
        end
        local d = pass:alloc(DrawBlock)
        writeWorld(d.mWorld, p, eye)
        local user = d.drawUser
        user[0], user[1], user[2], user[3] = p.r, p.g, p.b, p.alpha
        user[4] = p.head
        pass:drawMesh(mesh)
        ::next_head::
    end
end

-- Drawn in the Alpha pass after its meshes (`drawLast`: after translucent rings and atmospheres,
-- which neither test nor write depth), so plumes always paint cleanly
-- over rings and atmospheres (#719). Drawn before them, a ring behind the ship covered its plume.
function EnginePlumeSystem:ensureRenderEntity()
    if self.renderEntity and self.renderEntity:isValid() then return end
    local render = RenderingComponents.Render(function(_, blendMode)
        if blendMode ~= BlendMode.Alpha or #self.plumes == 0 then return end
        local eye = CameraManager:findEye()
        if not eye then return end
        ensureResources()
        local pass = Renderer:currentPass()
        local time = self.time
        Profiler.Begin("EnginePlumes")
        drawVolumetricPlumes(pass, shaderPlume, meshCube, self.plumes, eye, time)
        drawHeads(pass, shaderHead, meshHead, self.plumes, eye)
        Profiler.End()
    end)
    render:drawLast()
    self.renderEntity = Entity.Create("EnginePlumes", render)
end

--- Forget every ship and remove the render entity (with the scene).
function EnginePlumeSystem:clear()
    self.state = {}
    self.stateKeys = {}
    self.tick = 0
    self.lights = {}
    LightManager:setSourceLights("ships", self.lights)
    for i = #self.plumes, 1, -1 do self.plumes[i] = nil end
    if self.renderEntity and self.renderEntity:isValid() then
        local Registry = require("Core.ECS.Registry")
        Registry:destroyEntity(self.renderEntity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
    self.renderEntity = nil
end

return EnginePlumeSystem
