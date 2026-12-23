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
local Primitive      = require("Shared.Gen.Primitive")

---@class (exact) CapitalBerths
---@field berths CapitalBerthRecord[]
---@field byDock table<StationDock, CapitalBerthRecord>
---@field visualEntity Entity|nil
---@field isCapitalHull fun(): boolean
---@field berthForDock fun(dock: StationDock): CapitalBerthRecord|nil
local CapitalBerths = {
    berths = {},       -- array of berth records for the current system
    byDock = {},       -- [dock] = berth
    visualEntity = nil,
}

---@type Mesh
local quadMesh
---@type Shader
local quadShader
---@type ShaderBlockType<DrawBlockData>
local quadBlock
---@type Mesh
local beamMesh
---@type Shader
local beamShader
---@type ShaderBlockType<DrawBlockData>
local beamBlock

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
        quadMesh = Primitive.Billboard(-1, -1, 1, 1)
        quadShader = Cache.Shader("billboard/quad_draw", "effect/pulsehead_draw")
        quadBlock = quadShader:blockType("DrawBlock")
    end
    if not beamMesh then
        beamMesh = Primitive.Billboard(-1, 0, 1, 1)
        beamShader = Cache.Shader("billboard/axis_draw", "effect/beam_draw")
        beamBlock = beamShader:blockType("DrawBlock")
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
---@param a number
---@param size number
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

---@param pass RenderPass
---@param eye Position
---@param ax number
---@param ay number
---@param az number
---@param bx number
---@param by number
---@param bz number
---@param width number
---@param r number
---@param g number
---@param b number
---@param a number
---@param seed number|nil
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

---@class (exact) CapitalBerthRecord
---@field dock StationDock
---@field position Position
---@field airlock Position
---@field radius number
---@field captureRadius number
---@field halfSize number
---@field right Vec3f
---@field up Vec3f
---@field phase number

--- Return the exterior Capital Berth record for a station dock, if any.
---@param dock StationDock
---@return CapitalBerthRecord|nil
function CapitalBerths.berthForDock(dock)
    return CapitalBerths.byDock[dock]
end

---@param _entity Entity
---@param blendMode BlendMode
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
                -- Blade Runner / Cyberpunk hologram shimmer: steady carrier + subtle high-freq scanline & micro-glitch
                local scanWave = 0.86 + 0.14 * math.sin(t * 11.0 + berth.phase * 3.0)
                local glitchDip = ((math.sin(t * 27.3 + berth.phase) * math.sin(t * 13.7)) > 0.94) and 0.55 or 1.0
                local holoFlicker = scanWave * glitchDip
                local frameR = berth.halfSize
                local depth = frameR * 0.72

                -- Neon cyan primary + Blade Runner amber-gold docking chevrons + magenta holo-emitter accents
                local cr, cg, cb = isCap and 0.12 or 0.18, isCap and 0.94 or 0.84, isCap and 1.00 or 0.96
                local ar, ag, ab = 1.00, 0.72, 0.18
                local mr, mg, mb = 1.00, 0.24, 0.62

                -- Forward axis pointing from station airlock outward through berth center
                local sx, sy, sz = berth.airlock.x, berth.airlock.y, berth.airlock.z
                local fx, fy, fz = bx - sx, by - sy, bz - sz
                local fLen = math.max(1e-6, math.sqrt(fx * fx + fy * fy + fz * fz))
                fx, fy, fz = fx / fLen, fy / fLen, fz / fLen

                local rx, ry, rz = berth.right.x * frameR, berth.right.y * frameR, berth.right.z * frameR
                local ux, uy, uz = berth.up.x * frameR * 0.62, berth.up.y * frameR * 0.62, berth.up.z * frameR * 0.62
                local dx, dy, dz = fx * depth * 0.5, fy * depth * 0.5, fz * depth * 0.5

                -- Front (outer entry) and rear (station-side) holographic frame corners
                local f1x, f1y, f1z = bx + dx - rx - ux, by + dy - ry - uy, bz + dz - rz - uz
                local f2x, f2y, f2z = bx + dx + rx - ux, by + dy + ry - uy, bz + dz + rz - uz
                local f3x, f3y, f3z = bx + dx + rx + ux, by + dy + ry + uy, bz + dz + rz + uz
                local f4x, f4y, f4z = bx + dx - rx + ux, by + dy - ry + uy, bz + dz - rz + uz

                local r1x, r1y, r1z = bx - dx - rx - ux, by - dy - ry - uy, bz - dz - rz - uz
                local r2x, r2y, r2z = bx - dx + rx - ux, by - dy + ry - uy, bz - dz + rz - uz
                local r3x, r3y, r3z = bx - dx + rx + ux, by - dy + ry + uy, bz - dz + rz + uz
                local r4x, r4y, r4z = bx - dx - rx + ux, by - dy - ry + uy, bz - dz - rz + uz

                local lineW = math.max(frameR * 0.024, 0.006)
                local lineA = (isCap and 0.62 or 0.36) * fade * holoFlicker
                local rearA = lineA * 0.58

                pass:setPipeline(Pipelines.get(beamShader, Pipelines.Additive))

                -- 1. Outer & inner holographic rectangular frames + 4 longitudinal cradle rails
                drawLineBeam(pass, eye, f1x, f1y, f1z, f2x, f2y, f2z, lineW, cr, cg, cb, lineA, berth.phase)
                drawLineBeam(pass, eye, f2x, f2y, f2z, f3x, f3y, f3z, lineW, cr, cg, cb, lineA, berth.phase + 1)
                drawLineBeam(pass, eye, f3x, f3y, f3z, f4x, f4y, f4z, lineW, cr, cg, cb, lineA, berth.phase + 2)
                drawLineBeam(pass, eye, f4x, f4y, f4z, f1x, f1y, f1z, lineW, cr, cg, cb, lineA, berth.phase + 3)

                drawLineBeam(pass, eye, r1x, r1y, r1z, r2x, r2y, r2z, lineW * 0.8, cr, cg, cb, rearA, berth.phase + 4)
                drawLineBeam(pass, eye, r2x, r2y, r2z, r3x, r3y, r3z, lineW * 0.8, cr, cg, cb, rearA, berth.phase + 5)
                drawLineBeam(pass, eye, r3x, r3y, r3z, r4x, r4y, r4z, lineW * 0.8, cr, cg, cb, rearA, berth.phase + 6)
                drawLineBeam(pass, eye, r4x, r4y, r4z, r1x, r1y, r1z, lineW * 0.8, cr, cg, cb, rearA, berth.phase + 7)

                drawLineBeam(pass, eye, f1x, f1y, f1z, r1x, r1y, r1z, lineW * 0.7, cr, cg, cb, rearA, berth.phase + 8)
                drawLineBeam(pass, eye, f2x, f2y, f2z, r2x, r2y, r2z, lineW * 0.7, cr, cg, cb, rearA, berth.phase + 9)
                drawLineBeam(pass, eye, f3x, f3y, f3z, r3x, r3y, r3z, lineW * 0.7, cr, cg, cb, rearA, berth.phase + 10)
                drawLineBeam(pass, eye, f4x, f4y, f4z, r4x, r4y, r4z, lineW * 0.7, cr, cg, cb, rearA, berth.phase + 11)

                -- 2. Sweeping horizontal hologram scanline moving top-to-bottom across the entry plane
                local scanU = ((t * 0.42 + berth.phase * 0.3) % 1.0) * 2.0 - 1.0
                local slx = bx + dx + berth.up.x * (frameR * 0.62 * scanU)
                local sly = by + dy + berth.up.y * (frameR * 0.62 * scanU)
                local slz = bz + dz + berth.up.z * (frameR * 0.62 * scanU)
                drawLineBeam(pass, eye, slx - rx, sly - ry, slz - rz, slx + rx, sly + ry, slz + rz,
                    lineW * 0.65, cr, cg, cb, lineA * 0.65, berth.phase + 19)

                -- 3. Animated Blade Runner amber-gold approach chevrons pulsing inward toward the airlock
                local chevronCount = 3
                for cIdx = 0, chevronCount - 1 do
                    local chFrac = (cIdx + 0.5) / chevronCount
                    local wave = math.max(0, math.sin((t * 3.2 - cIdx * 1.1 + berth.phase)))
                    local chA = (isCap and 0.78 or 0.44) * (0.30 + 0.70 * wave) * fade * holoFlicker
                    local distOut = depth * (0.95 - chFrac * 1.25)
                    local cx = bx + fx * distOut
                    local cy = by + fy * distOut
                    local cz = bz + fz * distOut
                    local cw = frameR * (0.52 - chFrac * 0.08)
                    local tipOff = depth * 0.22
                    local tipX, tipY, tipZ = cx - fx * tipOff, cy - fy * tipOff, cz - fz * tipOff
                    local leftX, leftY, leftZ = cx - berth.right.x * cw, cy - berth.right.y * cw, cz - berth.right.z * cw
                    local rightX, rightY, rightZ = cx + berth.right.x * cw, cy + berth.right.y * cw, cz + berth.right.z * cw
                    -- Bottom & top docking guide chevrons
                    local offUpX, offUpY, offUpZ = berth.up.x * frameR * 0.42, berth.up.y * frameR * 0.42, berth.up.z * frameR * 0.42
                    drawLineBeam(pass, eye, leftX - offUpX, leftY - offUpY, leftZ - offUpZ,
                        tipX - offUpX, tipY - offUpY, tipZ - offUpZ, lineW * 0.85, ar, ag, ab, chA, berth.phase + 20 + cIdx)
                    drawLineBeam(pass, eye, rightX - offUpX, rightY - offUpY, rightZ - offUpZ,
                        tipX - offUpX, tipY - offUpY, tipZ - offUpZ, lineW * 0.85, ar, ag, ab, chA, berth.phase + 25 + cIdx)
                    drawLineBeam(pass, eye, leftX + offUpX, leftY + offUpY, leftZ + offUpZ,
                        tipX + offUpX, tipY + offUpY, tipZ + offUpZ, lineW * 0.85, ar, ag, ab, chA * 0.7, berth.phase + 30 + cIdx)
                    drawLineBeam(pass, eye, rightX + offUpX, rightY + offUpY, rightZ + offUpZ,
                        tipX + offUpX, tipY + offUpY, tipZ + offUpZ, lineW * 0.85, ar, ag, ab, chA * 0.7, berth.phase + 35 + cIdx)
                end

                -- 4. Subtle holo-projector cones linking station airlock to rear frame corners
                drawLineBeam(pass, eye, sx, sy, sz, r1x, r1y, r1z, lineW * 0.45, mr, mg, mb, 0.16 * fade * holoFlicker, berth.phase + 41)
                drawLineBeam(pass, eye, sx, sy, sz, r2x, r2y, r2z, lineW * 0.45, mr, mg, mb, 0.16 * fade * holoFlicker, berth.phase + 42)
                drawLineBeam(pass, eye, sx, sy, sz, r3x, r3y, r3z, lineW * 0.45, mr, mg, mb, 0.16 * fade * holoFlicker, berth.phase + 43)
                drawLineBeam(pass, eye, sx, sy, sz, r4x, r4y, r4z, lineW * 0.45, mr, mg, mb, 0.16 * fade * holoFlicker, berth.phase + 44)

                -- Corner holographic emitter nodes + autonomous cargo transfer drones
                pass:setPipeline(Pipelines.get(quadShader, Pipelines.Additive))
                local beaconSize = frameR * 0.11
                local beaconA = (isCap and 0.90 or 0.55) * fade * holoFlicker
                drawQuad(pass, eye, f1x, f1y, f1z, cr, cg, cb, beaconA, beaconSize)
                drawQuad(pass, eye, f2x, f2y, f2z, cr, cg, cb, beaconA, beaconSize)
                drawQuad(pass, eye, f3x, f3y, f3z, cr, cg, cb, beaconA, beaconSize)
                drawQuad(pass, eye, f4x, f4y, f4z, cr, cg, cb, beaconA, beaconSize)
                drawQuad(pass, eye, r1x, r1y, r1z, mr, mg, mb, beaconA * 0.65, beaconSize * 0.75)
                drawQuad(pass, eye, r2x, r2y, r2z, mr, mg, mb, beaconA * 0.65, beaconSize * 0.75)
                drawQuad(pass, eye, r3x, r3y, r3z, mr, mg, mb, beaconA * 0.65, beaconSize * 0.75)
                drawQuad(pass, eye, r4x, r4y, r4z, mr, mg, mb, beaconA * 0.65, beaconSize * 0.75)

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
---@param game Meridian
function CapitalBerths:enterSystem(game)
    self:clear()
    local docks = game and game.npcs and game.npcs.places and game.npcs.places.docks
    if not docks or #docks == 0 then return end

    for idx, dock in ipairs(docks) do
        if dock.entity and dock.entity:isValid() and dock.position then
            local arch = dock.entity.stationArchetype
            local isCave = (arch == "hideout" or arch == "miningOutpost")
            local r = math.max(dock.radius or 0.4, 0.25)
            ---@type number, number, number
            local dirX, dirY, dirZ
            ---@type Vec3f, Vec3f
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
            ---@type CapitalBerthRecord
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
