--- Draws what a strong laser drives out of rock in empty space (res/shader/include/rock_spray.glsl): drops
--- of melt that cool as they fly, chips of stone in the star's light, and a thin plume of vapour and dust,
--- all out of the one spot the beam is on. It is drawn from its ages alone.
---
---     RockSpray.draw(blendMode, spec)   -- in the additive pass
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local ImpactGlare = require("Shared.Helpers.ImpactGlare")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local StreakStrips = require("Shared.Helpers.StreakStrips")

local RockSpray = {}

---@param m number
---@return number
local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

-- How long a piece is followed (seconds): this long after the laser is off, all of them are gone.
RockSpray.FOLLOWED_S = 2.6

-- The strips drawn at once, and how many when the spray is small on screen.
local PIECES, FEW_PIECES = 256, 64
-- The largest drop's half width, the fastest's speed (a second), and the hottest's heat (K): a strong laser
-- drives rock vapour off at some 3000 K.
local DROP_WIDTH, DROP_SPEED, HOTTEST_K = metres(0.6), metres(95), 3100
-- How fast a drop loses its heat, and the seconds the eye sees at once.
local COOLING, SHUTTER_S = 0.13, 0.022
-- How far the plume shows, its quad's half size and how far out along the plume the quad lies.
local PLUME, QUAD, QUAD_OUT = metres(45), metres(70), metres(28)
-- How far its pieces fly, which goes by what is drawn of it: below this many pixels only the plume.
local SPREAD, PIECES_FROM_PX, ALL_FROM_PX = metres(120), 6, 60

local meshes = {}
local quad, pieceShader, PieceBlock, plumeShader, PlumeBlock

local function ensureAssets()
    if quad then return end
    quad = Primitive.Billboard(-1, -1, 1, 1)
    pieceShader = Cache.Shader("billboard/rock_spray", "effect/blast_pieces")
    PieceBlock = pieceShader:blockType("DrawBlock")
    plumeShader = Cache.Shader("billboard/quad_draw", "effect/rock_plume")
    PlumeBlock = plumeShader:blockType("DrawBlock")
end

---@param count integer
---@return Mesh
local function pieceMesh(count)
    meshes[count] = meshes[count] or StreakStrips.build(count, 1, 7001 + count)
    return meshes[count]
end

---@class RockSpraySpec
---@field pos Position the spot the laser is on
---@field way Vec3f out of the rock there (unit)
---@field moves Vec3f how fast the spot moves (a second)
---@field onFor number seconds since the laser came on
---@field offFor number|nil seconds since it went off, nil while it is on
---@field seed number

---Writes what both draws read of `spec` (include/rock_spray).
local function write(user, spec, dx, dy, dz, brightness)
    user[0], user[1], user[2], user[3] = spec.onFor, spec.offFor or -1, RockSpray.FOLLOWED_S, spec.seed % 100
    user[4], user[5], user[6], user[7] = QUAD, DROP_WIDTH, PLUME, COOLING
    user[8], user[9], user[10], user[11] = spec.way.x, spec.way.y, spec.way.z, DROP_SPEED
    user[12], user[13], user[14], user[15] = spec.moves.x, spec.moves.y, spec.moves.z, HOTTEST_K
    user[16], user[17], user[18], user[19] = dx, dy, dz, brightness
    user[20] = SHUTTER_S
end

---@param blendMode BlendMode
---@param spec RockSpraySpec
function RockSpray.draw(blendMode, spec)
    if blendMode ~= BlendMode.Additive or spec.offFor and spec.offFor >= RockSpray.FOLLOWED_S then return end
    ensureAssets()
    local eye, pos, way = CameraManager:getEye(), spec.pos, spec.way
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    local distance = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-6)
    local halfHeight = math.tan(math.rad(CameraManager:getFov()) * 0.5)
    local sizePx = SPREAD / distance / halfHeight * (GameState.render.resY or 720) * 0.5
    local pass = Renderer:currentPass()

    pass:setPipeline(Pipelines.get(plumeShader, Pipelines.Additive))
    local block = pass:alloc(PlumeBlock)
    local m = block.mWorld
    m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    m[12], m[13], m[14] = dx + way.x * QUAD_OUT, dy + way.y * QUAD_OUT, dz + way.z * QUAD_OUT
    -- The plume is thin gas over much of the screen from near by: dimmer there, as any burst is.
    write(block.drawUser, spec, dx, dy, dz, ImpactGlare.burstDim(PLUME * 0.25, distance))
    pass:drawMesh(quad)

    if sizePx < PIECES_FROM_PX then return end
    pass:setPipeline(Pipelines.get(pieceShader, Pipelines.PreMultAlpha))
    block = pass:alloc(PieceBlock)
    m = block.mWorld
    m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    write(block.drawUser, spec, dx, dy, dz, 1)
    pass:drawMesh(pieceMesh(sizePx < ALL_FROM_PX and FEW_PIECES or PIECES))
end

return RockSpray
