--- Draws what a sudden release of energy throws out in empty space: hot gas (marched, res/shader/
--- include/vacuum_blast.glsl) and solid pieces (include/flying_piece.glsl). A blast has a kind, which says what blew up:
--- how hot it starts, how much of it freezes out as dust, what colour its gas shines in as it clears,
--- how many pieces fly and how large they are.
---
--- Everything in it flies straight at the speed it was given, so a blast is drawn from its age alone;
--- whoever owns it moves its middle with the speed of the body it came from.
---
---     VacuumBlast.draw(blendMode, spec)   -- in the alpha pass its gas, in the additive one its pieces
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Physics = require("Modules.Physics.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local StreakStrips = require("Shared.Helpers.StreakStrips")
local UserSettings = require("Shared.UserSettings")

local VacuumBlast = {}

---@class VacuumBlastKind
---@field heat number K, its gas's first temperature
---@field dust number 0..1, how much metal and soot freezes out of it
---@field fingers number 0..1, how far its fast gas breaks through in fingers
---@field opacity number how opaque it starts
---@field gas number[] r, g, b its gas shines in as it clears
---@field glow number how strongly
---@field throw number 0 all round, 1 a jet along the blast's way, 2 out along the surface it struck
---@field pieces integer solid pieces (0: none)
---@field pieceSize number the largest one's half width, in the blast's sizes
---@field gasLife number the share of its life its gas is drawn for (past it, too thin to see)

---@type table<string, VacuumBlastKind>
VacuumBlast.Kind = {
    -- A ship: its fuel, air and vaporised hull.
    ship = { heat = 6800, dust = 0.7, fingers = 0.55, opacity = 1.0, gas = { 1.0, 0.30, 0.06 }, glow = 0.5, throw = 0,
        pieces = 288, pieceSize = 0.0045, gasLife = 1 },
    -- A station: far more metal and soot, slower to clear.
    station = { heat = 6500, dust = 1.0, fingers = 0.45, opacity = 1.4,
        gas = { 1.0, 0.28, 0.05 }, glow = 0.5, throw = 0,
        pieces = 288, pieceSize = 0.0025, gasLife = 1 },
    -- A tank or a compartment bursting through its hull: a jet of burning propellant and air.
    breach = { heat = 6200, dust = 0.35, fingers = 0.7, opacity = 0.9,
        gas = { 0.45, 0.55, 1.0 }, glow = 0.45, throw = 0.85,
        pieces = 96, pieceSize = 0.006, gasLife = 0.8 },
    -- A warhead: nearly all heat and casing, little to make dust of.
    warhead = { heat = 8500, dust = 0.18, fingers = 0.9, opacity = 0.7,
        gas = { 1.0, 0.5, 0.2 }, glow = 0.5, throw = 0.25,
        pieces = 288, pieceSize = 0.004, gasLife = 0.7 },
    -- A slug or a shell on a hull: a flash of metal vapour and a spray of molten metal off the plate.
    kinetic = { heat = 5200, dust = 0.25, fingers = 0.8, opacity = 0.30,
        gas = { 1.0, 0.5, 0.2 }, glow = 0.4, throw = 0.9,
        pieces = 96, pieceSize = 0.008, gasLife = 0.45 },
    -- A laser or plasma on a hull: metal boiled off it, a jet of vapour and a few heavy drops.
    energy = { heat = 7000, dust = 0.3, fingers = 0.45, opacity = 0.55,
        gas = { 0.5, 0.65, 1.0 }, glow = 0.5, throw = 0.8,
        pieces = 24, pieceSize = 0.012, gasLife = 0.6 },
    -- An ion bolt: hardly any matter, its plasma glowing in its own colour as it falls apart.
    ion = { heat = 5800, dust = 0, fingers = 0.6, opacity = 0.35, gas = { 0.16, 0.36, 1.0 }, glow = 3.0, throw = 0.6,
        pieces = 0, pieceSize = 0, gasLife = 0.6 },
    -- A shot that broke up on a shield: its own thin plasma, spread over the bubble.
    shield = { heat = 5400, dust = 0, fingers = 0.4, opacity = 0.16, gas = { 0.2, 0.5, 1.0 }, glow = 2.4, throw = 0.7,
        pieces = 24, pieceSize = 0.006, gasLife = 0.45 },
    -- Rock: broken cold, its dust and chips only show by the star's light.
    rock = { heat = 2600, dust = 1.0, fingers = 0.6, opacity = 1.0, gas = { 1.0, 0.6, 0.3 }, glow = 0.1, throw = 0.85,
        pieces = 96, pieceSize = 0.012, gasLife = 1 },
    -- Rock that breaks up on a ship: cold chips and dust that splash out along its shield or its plates.
    crumble = { heat = 1500, dust = 1.0, fingers = 0.9, opacity = 0.12, gas = { 1.0, 0.6, 0.3 }, glow = 0, throw = 2,
        pieces = 96, pieceSize = 0.009, gasLife = 0.6 },
    -- Wreckage that glances off a ship: torn metal, its edges glowing, and hardly any dust.
    shards = { heat = 3000, dust = 0.4, fingers = 0.9, opacity = 0.05, gas = { 1.0, 0.5, 0.2 }, glow = 0.1, throw = 2,
        pieces = 96, pieceSize = 0.004, gasLife = 0.4 },
}

-- The seconds the eye sees at once: how long a piece's streak is.
local SHUTTER_S = 0.022
-- How fast a piece this wide (metres) loses its heat: a thick one keeps it longer.
local COOLING_PER_S, COOLING_WIDTH_M = 0.7, 1
-- A blast this small on screen (its size, in pixels) is only drawn as gas, a point of light.
local PIECES_FROM_PX = 5
-- How far its gas is seen, in sizes: what its quality on screen goes by.
local REACH = 1.4
-- How far anything of it can have flown, in sizes: the fastest pieces at the end of its life
-- (res/shader/vertex/billboard/blast_pieces.glsl), which are ahead of all its gas.
VacuumBlast.FARTHEST = 4.8

-- The camera's up, for one draw.
local cameraUp = Vec3f()

local gasMesh, gasShader, GasBlock, pieceShader, PieceBlock
local pieceMeshes = {}

local function ensureAssets()
    if gasMesh then return end
    gasMesh = Primitive.Billboard(-1, -1, 1, 1)
    gasShader = Cache.Shader("billboard/vacuum_blast", "effect/vacuum_blast")
    GasBlock = gasShader:blockType("DrawBlock")
    pieceShader = Cache.Shader("billboard/blast_pieces", "effect/blast_pieces")
    PieceBlock = pieceShader:blockType("DrawBlock")
end

---@param count integer
---@return Mesh
local function pieceMesh(count)
    local mesh = pieceMeshes[count]
    if not mesh then
        mesh = StreakStrips.build(count, 1, 4099 + count)
        pieceMeshes[count] = mesh
    end
    return mesh
end

---@class VacuumBlastSpec
---@field kind VacuumBlastKind
---@field pos Position its middle
---@field age number seconds
---@field life number seconds
---@field size number about how far its fire shows (game units)
---@field seed number
---@field way Vec3f|nil the way it is thrown (unit), for a kind that throws; none: up
---@field brightness number|nil default 1
---@field color number[]|nil r, g, b its gas shines in as it clears, in place of its kind's
---@field gas number|nil more gas than its kind has, as a share of it

---@param blendMode BlendMode
---@param spec VacuumBlastSpec
function VacuumBlast.draw(blendMode, spec)
    local gas = blendMode == BlendMode.Alpha
    if not gas and blendMode ~= BlendMode.Additive then return end
    local kind, share = spec.kind, spec.age / spec.life
    if share >= 1 or gas and share >= kind.gasLife or not gas and kind.pieces == 0 then return end

    local eye = CameraManager:getEye()
    local pos = spec.pos
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    if CameraManager:isBehind(dx, dy, dz, spec.size * VacuumBlast.FARTHEST) then return end
    local distance = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-6)
    local halfHeight = math.tan(math.rad(CameraManager:getFov()) * 0.5)
    local sizePx = spec.size / distance / halfHeight * (GameState.render.resY or 720) * 0.5
    if not gas and sizePx < PIECES_FROM_PX then return end

    ensureAssets()
    local pass = Renderer:currentPass()
    local block
    if gas then
        local noise = require("Modules.Rendering.Systems.RenderCoreSystem"):fogNoise()
        if not noise then return end
        pass:setPipeline(Pipelines.get(gasShader, Pipelines.PreMultAlpha))
        pass:setInputs(noise:view(), Samplers.LinearMipRepeat)
        block = pass:alloc(GasBlock)
    else
        pass:setPipeline(Pipelines.get(pieceShader, Pipelines.PreMultAlpha))
        block = pass:alloc(PieceBlock)
    end

    -- The Effect Quality setting's march, or Low's for a small one.
    local levels = UserSettings.effectQualities
    local level = levels[GameState.render.effectQuality] or levels[#levels]
    if sizePx * REACH < UserSettings.smallEffectBelowPx then level = levels[1] end

    local m = block.mWorld
    m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    local user, way, colour = block.drawUser, spec.way, spec.color or kind.gas
    user[0], user[1], user[2], user[3] = spec.age, spec.seed % 1024, spec.life, level.steps
    user[4], user[5], user[6], user[7] = dx, dy, dz, spec.size
    local camera = CameraManager:getActiveCameraEntity()
    local transform = camera and camera:get(Physics.Transform)
    local up = transform and transform:getRot():getUp(cameraUp)
    user[8], user[9], user[10] = up and up.x or 0, up and up.y or 1, up and up.z or 0
    user[11] = level.detail and 1 or 0
    user[12], user[13], user[14] = kind.heat, kind.dust, kind.fingers
    user[15] = kind.opacity * (1 + (spec.gas or 0))
    user[16], user[17], user[18], user[19] = colour[1], colour[2], colour[3], kind.glow
    user[20], user[21], user[22] = way and way.x or 0, way and way.y or 1, way and way.z or 0
    user[23] = kind.throw
    local width = kind.pieceSize * spec.size
    local metres = width / ScaleConfig:toGameUnits(1, "starSystem")
    user[24], user[25] = width, COOLING_PER_S * COOLING_WIDTH_M / math.max(metres, 0.05)
    user[26], user[27] = SHUTTER_S, spec.brightness or 1
    pass:drawMesh(gas and gasMesh or pieceMesh(kind.pieces))
end

---How bright a blast's light on the things round it is at `share` of its life, of its first (its
---gas's surface grows as it cools and clears).
---@param share number
---@return number
function VacuumBlast.light(share)
    local t = share / 0.11
    return share >= 1 and 0 or 1 / (1 + t * t)
end

return VacuumBlast
