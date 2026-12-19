--- Capital Docking Berths & Autonomous Cargo Transfer Drones (inspired by upstream #873/#886).
--- Places an exterior hologram-marked docking berth outside each major station / outpost so
--- large industrial & capital hulls (Titan, Behemoth, Minotaur, Bakunawa, Jormungandr, etc.)
--- can dock without squeezing into small fighter bays, with animated autonomous cargo transfer
--- drones shuttling along curved arcs between the berth and station airlock.
local ffi            = require("ffi")
local Registry       = require("Core.ECS.Registry")
local Entity         = require("Core.ECS.Entity")
local Core           = require("Modules.Core.Components")
local Physics        = require("Modules.Physics.Components")
local Rendering      = require("Modules.Rendering.Components")
local CameraManager  = require("Modules.Cameras.Managers.CameraManager")
local Pipelines      = require("Render.Pipelines")
local PlayerFleet    = require("Modules.Constructs.Managers.PlayerFleet")

local CapitalBerths = {
    berths = {},       -- array of berth records for the current system
    byDock = {},       -- [dock] = berth
    visualEntity = nil,
}

local quadMesh, quadShader, quadBlock
local beamMesh, beamShader, beamBlock

local CAPITAL_HULLS = {
    Titan = true,
    Behemoth = true,
    Minotaur = true,
    Bakunawa = true,
    Jormungandr = true,
    Leviathan = true,
    Colossus = true,
}

local DRONE_COUNT = 5

local function ensureAssets()
    if not quadMesh then
        quadMesh = Gen.Primitive.Billboard(-1, -1, 1, 1)
        quadShader = Cache.Shader("billboard/quad_draw", "effect/pulsehead_draw")
        quadBlock = quadShader:blockType("DrawBlock")
    end
    if not beamMesh then
        beamMesh = Gen.Primitive.Billboard(-1, 0, 1, 1)
        beamShader = Cache.Shader("billboard/axis_draw", "effect/beam_draw")
        beamBlock = beamShader:blockType("DrawBlock")
    end
end

local function drawQuad(pass, eye, wx, wy, wz, r, g, b, a, size)
    local d = pass:alloc(quadBlock)
    local m = d.mWorld
    m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    m[12], m[13], m[14] = wx - eye.x, wy - eye.y, wz - eye.z
    local u = d.drawUser
    u[0], u[1], u[2], u[3] = r, g, b, a
    u[4] = size
    pass:drawMesh(quadMesh)
end

local function drawLineBeam(pass, eye, ax, ay, az, bx, by, bz, width, r, g, b, a, seed)
    local dx, dy, dz = bx - ax, by - ay, bz - az
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if len < 1e-6 then return end
    local startRel = Vec3f(ax - eye.x, ay - eye.y, az - eye.z)
    local dir = Vec3f(dx / len, dy / len, dz / len)
    local m = Matrix.LookUp(startRel, -dir, Math.OrthoVector(dir))
    local d = pass:alloc(beamBlock)
    ffi.copy(d.mWorld, m, 64)
    local u = d.drawUser
    u[0], u[1], u[2], u[3] = r, g, b, a
    u[4], u[5], u[6] = width, len, seed or 0
    pass:drawMesh(beamMesh)
end

--- Whether the player is currently flying a large / capital hull suited for exterior berths.
---@return boolean
function CapitalBerths.isCapitalHull()
    local ship = PlayerFleet and PlayerFleet.active and PlayerFleet:active()
    if not ship then return false end
    local hull = PlayerFleet.hullOf and PlayerFleet.hullOf(ship) or nil
    local name = (hull and hull.displayName) or ship.name
    if name and CAPITAL_HULLS[name] then return true end
    if hull and (hull.scale or 0) >= 0.045 then return true end
    return false
end

--- Return the exterior Capital Berth record for a station dock, if any.
---@param dock table
---@return table|nil
function CapitalBerths.berthForDock(dock)
    return CapitalBerths.byDock[dock]
end

local function renderAll(_entity, blendMode)
    if blendMode ~= BlendMode.Additive then return end
    if #CapitalBerths.berths == 0 then return end
    local eye = CameraManager:getEye()
    if not eye then return end
    ensureAssets()

    local pass = Renderer:currentPass()
    local t = Engine:getTime()
    local isCap = CapitalBerths.isCapitalHull()

    for _, berth in ipairs(CapitalBerths.berths) do
        local dock = berth.dock
        if dock and dock.entity and dock.entity:isValid() then
            local bx, by, bz = berth.position.x, berth.position.y, berth.position.z
            local ex, ey, ez = bx - eye.x, by - eye.y, bz - eye.z
            local distSq = ex * ex + ey * ey + ez * ez
            local maxVis = berth.radius * 32
            if distSq <= maxVis * maxVis then
                local dist = math.sqrt(distSq)
                local fade = math.min(1, math.max(0, 1.15 - dist / maxVis))
                local pulse = 0.72 + 0.28 * math.sin(t * 2.4 + berth.phase)
                local frameR = berth.halfSize
                local cr, cg, cb = isCap and 0.25 or 0.35, isCap and 0.92 or 0.78, isCap and 0.85 or 0.92
                local ar, ag, ab = 0.98, 0.78, 0.32

                -- 4 corner positions of the holographic exterior berth rectangle
                local rx, ry, rz = berth.right.x * frameR, berth.right.y * frameR, berth.right.z * frameR
                local ux, uy, uz = berth.up.x * frameR * 0.65, berth.up.y * frameR * 0.65, berth.up.z * frameR * 0.65
                local c1x, c1y, c1z = bx - rx - ux, by - ry - uy, bz - rz - uz
                local c2x, c2y, c2z = bx + rx - ux, by + ry - uy, bz + rz - uz
                local c3x, c3y, c3z = bx + rx + ux, by + ry + uy, bz + rz + uz
                local c4x, c4y, c4z = bx - rx + ux, by - ry + uy, bz - rz + uz

                -- Hologram guide frame lines + approach corridor toward station airlock
                local lineW = math.max(frameR * 0.035, 0.008)
                local lineA = (isCap and 0.52 or 0.28) * fade * pulse
                pass:setPipeline(Pipelines.get(beamShader, Pipelines.Additive))
                drawLineBeam(pass, eye, c1x, c1y, c1z, c2x, c2y, c2z, lineW, cr, cg, cb, lineA, berth.phase)
                drawLineBeam(pass, eye, c2x, c2y, c2z, c3x, c3y, c3z, lineW, cr, cg, cb, lineA, berth.phase + 1)
                drawLineBeam(pass, eye, c3x, c3y, c3z, c4x, c4y, c4z, lineW, cr, cg, cb, lineA, berth.phase + 2)
                drawLineBeam(pass, eye, c4x, c4y, c4z, c1x, c1y, c1z, lineW, cr, cg, cb, lineA, berth.phase + 3)

                -- Subtle transfer corridor beam linking berth to station airlock
                local sx, sy, sz = berth.airlock.x, berth.airlock.y, berth.airlock.z
                drawLineBeam(pass, eye, bx, by, bz, sx, sy, sz, lineW * 0.55, ar, ag, ab, 0.14 * fade, berth.phase + 7)

                -- Corner holographic beacons + autonomous cargo transfer drones
                pass:setPipeline(Pipelines.get(quadShader, Pipelines.Additive))
                local beaconSize = frameR * 0.14
                local beaconA = (isCap and 0.85 or 0.50) * fade * pulse
                drawQuad(pass, eye, c1x, c1y, c1z, cr, cg, cb, beaconA, beaconSize)
                drawQuad(pass, eye, c2x, c2y, c2z, cr, cg, cb, beaconA, beaconSize)
                drawQuad(pass, eye, c3x, c3y, c3z, cr, cg, cb, beaconA, beaconSize)
                drawQuad(pass, eye, c4x, c4y, c4z, cr, cg, cb, beaconA, beaconSize)

                -- Autonomous cargo transfer drones shuttling along curved Bézier arcs
                local droneSize = frameR * 0.085
                for i = 1, DRONE_COUNT do
                    local cycle = ((t * (0.14 + (i % 3) * 0.03) + berth.phase + i * 0.21) % 2.0)
                    local outbound = cycle < 1.0
                    local u = outbound and cycle or (2.0 - cycle)
                    local inv = 1.0 - u
                    local arcSign = (i % 2 == 0) and 1.0 or -1.0
                    local arcLift = frameR * (0.55 + (i % 3) * 0.22) * arcSign
                    local mx = (bx + sx) * 0.5 + berth.up.x * arcLift + berth.right.x * (arcLift * 0.45)
                    local my = (by + sy) * 0.5 + berth.up.y * arcLift + berth.right.y * (arcLift * 0.45)
                    local mz = (bz + sz) * 0.5 + berth.up.z * arcLift + berth.right.z * (arcLift * 0.45)
                    local px = inv * inv * sx + 2 * inv * u * mx + u * u * bx
                    local py = inv * inv * sy + 2 * inv * u * my + u * u * by
                    local pz = inv * inv * sz + 2 * inv * u * mz + u * u * bz
                    local strobe = 0.65 + 0.35 * math.sin(t * 7.5 + i * 2.1)
                    if outbound then
                        drawQuad(pass, eye, px, py, pz, ar, ag, ab, 0.85 * fade * strobe, droneSize)
                    else
                        drawQuad(pass, eye, px, py, pz, cr, cg, cb, 0.75 * fade * strobe, droneSize * 0.9)
                    end
                end
            end
        end
    end
end

function CapitalBerths:clear()
    self.berths = {}
    self.byDock = {}
    if self.visualEntity and self.visualEntity:isValid() then
        Registry:destroyEntity(self.visualEntity)
    end
    self.visualEntity = nil
end

--- Populate exterior Capital Berths for every non-hideout station in the current system.
---@param game table
function CapitalBerths:enterSystem(game)
    self:clear()
    local docks = game and game.npcs and game.npcs.places and game.npcs.places.docks
    if not docks or #docks == 0 then return end

    for idx, dock in ipairs(docks) do
        if dock.entity and dock.entity:isValid() and dock.position then
            local arch = dock.entity.stationArchetype
            local isCave = (arch == "hideout" or arch == "miningOutpost")
            local r = math.max(dock.radius or 0.4, 0.25)
            local dirX, dirY, dirZ
            local rightVec, upVec
            if isCave then
                -- Align berth directly outside the carved cave mouth (-Z in station local space)
                local rbCmp = dock.entity:get(Physics.RigidBody)
                local rb = rbCmp and rbCmp:getRigidBody()
                local rot = rb and rb:getRot() or nil
                local fwd = rot and rot:mulV(Vec3f(0, 0, -1)) or Vec3f(0, 0, -1)
                dirX, dirY, dirZ = fwd.x, fwd.y, fwd.z
                rightVec = rot and rot:mulV(Vec3f(1, 0, 0)) or Vec3f(1, 0, 0)
                upVec = rot and rot:mulV(Vec3f(0, 1, 0)) or Vec3f(0, 1, 0)
            else
                local ang = (idx * 2.39996) % (math.pi * 2)
                dirX, dirY, dirZ = math.cos(ang), 0, math.sin(ang)
                rightVec = Vec3f(-dirZ, 0, dirX)
                upVec = Vec3f(0, 1, 0)
            end
            local offset = r * (isCave and 1.75 or 1.85)
            local airlockOff = r * (isCave and 0.65 or 0.95)
            local p = dock.position
            local berthPos = Position(p.x + dirX * offset, p.y + dirY * offset, p.z + dirZ * offset)
            local airlockPos = Position(p.x + dirX * airlockOff, p.y + dirY * airlockOff, p.z + dirZ * airlockOff)
            local berth = {
                dock = dock,
                position = berthPos,
                airlock = airlockPos,
                radius = r,
                captureRadius = r * 1.45,
                halfSize = r * 0.55,
                right = rightVec,
                up = upVec,
                phase = idx * 1.73,
            }
            self.berths[#self.berths + 1] = berth
            self.byDock[dock] = berth
        end
    end

    if #self.berths > 0 then
        self.visualEntity = Entity.Create(
            "CapitalBerthsVisual",
            Core.Type("Visual"),
            Physics.Transform(),
            Rendering.Render(renderAll)
        )
    end
end

return CapitalBerths
