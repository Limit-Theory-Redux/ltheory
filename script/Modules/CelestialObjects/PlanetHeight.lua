local ffi = require("ffi")
local Pipelines = require("Render.Pipelines")
local PlanetChannelMap = require("Modules.CelestialObjects.PlanetChannelMap")

--- A terrain planet's heights for the CPU (colliders, landing): the GPU evaluates the surface's one
--- height function (include/planet_height, as the far body's bake and the close-up's shading do) over a
--- patch of a face of its cube (`gen/planet_height`), and the heights are read back. A request is
--- read a few frames later (`request`, `poll`); tests and tools may wait for it (`readNow`).
---
--- Height `h`: 0.5 is the sea's level, 1 the highest land; it stands `(h - 0.5) * scale(look)` planet
--- radii above the sea (`altitude`).
local PlanetHeight = {}

-- The cube's faces in the engine's order (`CubeFace`, TexGen.Cube's look and up).
PlanetHeight.FACES = {
    { look = Vec3d(1, 0, 0), up = Vec3d(0, 1, 0) },
    { look = Vec3d(-1, 0, 0), up = Vec3d(0, 1, 0) },
    { look = Vec3d(0, 1, 0), up = Vec3d(0, 0, -1) },
    { look = Vec3d(0, -1, 0), up = Vec3d(0, 0, 1) },
    { look = Vec3d(0, 0, 1), up = Vec3d(0, 1, 0) },
    { look = Vec3d(0, 0, -1), up = Vec3d(0, 1, 0) },
}

-- The relief the surface's shading gives a unit of height (material/planet), in planet radii.
local RELIEF_PER_UNIT = 0.012
-- The terrain geometry's relief as a share of that: mountains at a lifelike height (include/planet_height's
-- kPlanetTerrainRelief; the light is turned as the far body's from high up).
local TERRAIN_SHARE = 0.25

local state = { vertex = VertexLayout.Fullscreen }
local paramsType

---Planet radii of height per unit of `h` (the shading's relief).
---@param look PlanetLookValues
---@return number
function PlanetHeight.scale(look)
    return RELIEF_PER_UNIT * (look.relief or 1)
end

---Planet radii of height per unit of `h` as the terrain's geometry stands it (`PlanetTerrain`).
---@param look PlanetLookValues
---@return number
function PlanetHeight.terrainScale(look)
    return PlanetHeight.scale(look) * TERRAIN_SHARE
end

---How far ground of height `h` stands above the sea's level, in planet radii (below 0: under it).
---@param look PlanetLookValues
---@param h number
---@return number
function PlanetHeight.altitude(look, h)
    return (h - 0.5) * PlanetHeight.scale(look)
end

---The unit direction at `u`, `v` (0..1) over face `face` (1..6), as the bake's texels and the patches'.
---@param face integer
---@param u number
---@param v number
---@return Vec3d
function PlanetHeight.direction(face, u, v)
    local f = PlanetHeight.FACES[face]
    local x, y = 2 * u - 1, 2 * v - 1
    local right = f.up:cross(f.look):normalize()
    return (f.look + right * x - f.up * y):normalize()
end

---The face (1..6) a unit direction lies on, and its place over the face (`u`, `v`, 0..1), as
---`direction` places it.
---@param x number
---@param y number
---@param z number
---@return integer face
---@return number u
---@return number v
function PlanetHeight.faceOf(x, y, z)
    local best, bestDot = 1, -math.huge
    for i, f in ipairs(PlanetHeight.FACES) do
        local d = x * f.look.x + y * f.look.y + z * f.look.z
        if d > bestDot then best, bestDot = i, d end
    end
    local f = PlanetHeight.FACES[best]
    local right = f.up:cross(f.look):normalize()
    local fx = (x * right.x + y * right.y + z * right.z) / bestDot
    local fy = -(x * f.up.x + y * f.up.y + z * f.up.z) / bestDot
    return best, (fx + 1) * 0.5, (fy + 1) * 0.5
end

---The surface's height (`h`, 0.5 the sea's level) at a unit direction, for a footprint of `foot` radians,
---now: for tests and tools only.
---@param look PlanetLookValues
---@param x number
---@param y number
---@param z number
---@param foot number
---@return number|nil
function PlanetHeight.heightNow(look, x, y, z, foot)
    local face, u, v = PlanetHeight.faceOf(x, y, z)
    local w = 1e-6
    local got = PlanetHeight.readNow(look, face, { x = u - 0.5 * w, y = v - 0.5 * w, w = w, h = w }, 1, foot)
    return got and got.heights[1] or nil
end

---Draws a patch's heights: `n` x `n` texels over `rect` (the face's uv: x, y its corner, w, h its size)
---of face `face` (1..6), for a footprint of `foot` radians. Texel `i`, `j` (from 0, rows from the
---first) lies at uv `rect.x + (i + 0.5) / n * rect.w`, `rect.y + (j + 0.5) / n * rect.h`.
---@param look PlanetLookValues a terrain planet's look
---@param face integer
---@param rect table { x, y, w, h }
---@param n integer
---@param foot number
---@param format TexFormat|nil the texels' (default RGBA32F)
---@return Tex2D
local function draw(look, face, rect, n, foot, format)
    local shader = Cache.Shader('fullscreen_ndc', 'gen/planet_height')
    paramsType = paramsType or shader:blockType('Params')
    local tex = Tex2D.Create(n, n, format or TexFormat.RGBA32F)
    -- Before the pass: the first use uploads a texture, and an upload between `alloc` and the draw would flush the
    -- block early.
    local drainage, carve = PlanetChannelMap.of(look)
    local desc = RenderPassDesc.Create("PlanetHeight")
    desc:color(0, tex:view(), LoadOp.Clear, 0, 0, 0, 0)
    local pass = Renderer:beginPass(desc)
    pass:setPipeline(Pipelines.get(shader, state))
    local p = pass:alloc(paramsType)
    local f = PlanetHeight.FACES[face]
    p.faceLook.x, p.faceLook.y, p.faceLook.z = f.look.x, f.look.y, f.look.z
    p.faceUp.x, p.faceUp.y, p.faceUp.z = f.up.x, f.up.y, f.up.z
    p.rect.x, p.rect.y, p.rect.z, p.rect.w = rect.x, rect.y, rect.w, rect.h
    p.foot = foot
    p.seed, p.ocean, p.craters = look.seed or 0, look.ocean or 0, look.craters or 0
    p.maria, p.volcanoes, p.dunes = look.maria or 0, look.volcanoes or 0, look.dunes or 0
    p.lowlands, p.earthRadii = look.lowlands or 0, look.earthRadii or 1
    p.lava, p.carve, p.texels = look.lava or 0, carve, n
    pass:setInput(0, drainage:view(), Samplers.Point)
    pass:drawFullscreen()
    pass:clearInput(0)
    pass:finish()
    return tex
end

---The texels read back: for each, its height with detail, its terrain's height with none, its variation and the depth
---of its lake's water over it (`h`; below 0 for none).
---@param bytes Bytes RGBA32F texels
---@param n integer
---@return { heights: number[], base: number[], variation: number[], water: number[], n: integer }
local function unpack(bytes, n)
    local out = { heights = {}, base = {}, variation = {}, water = {}, n = n }
    local heights, base, variation, water = out.heights, out.base, out.variation, out.water
    local texels = ffi.new("float[?]", 4 * n * n)
    bytes:rewind()
    bytes:readFloats(texels, 4 * n * n)
    for i = 1, n * n do
        local k = 4 * (i - 1)
        heights[i], base[i], variation[i], water[i] = texels[k], texels[k + 1], texels[k + 2], texels[k + 3]
    end
    return out
end

---Starts reading a patch's heights (see `draw` for where its texels lie): poll it with `poll`, once a
---frame; they arrive a few frames later.
---@param look PlanetLookValues a terrain planet's look (`PlanetLook.draw`)
---@param face integer 1..6
---@param rect table { x, y, w, h } over the face's uv
---@param n integer texels a side
---@param foot number the footprint (radians over the surface) the heights are for
---@return table request
function PlanetHeight.request(look, face, rect, n, foot)
    local tex = draw(look, face, rect, n, foot)
    return { tex = tex, n = n, ticket = Renderer:readAsync(tex:view(), 0, 0, n, n, TexFormat.RGBA32F) }
end

---A request's heights once they have arrived (row-major, rows from the first: texel `i`, `j` at
---`j * n + i + 1`), else nil; `false` if the read failed.
---@param request table from `request`
---@return table|nil|false
function PlanetHeight.poll(request)
    if request.result ~= nil then return request.result end
    local ticket = request.ticket
    if not ticket:ready() then return nil end
    request.result = not ticket:failed() and unpack(ticket:data(), request.n) or false
    ticket:release()
    request.tex, request.ticket = nil, nil
    return request.result
end

---A patch's heights now, waiting for the GPU: for tests and tools only, never in a frame. `format` is the
---texels' as drawn (default RGBA32F; RGBA16F as the bake's), read back as 32-bit floats.
---@param look PlanetLookValues
---@param face integer
---@param rect table
---@param n integer
---@param foot number
---@param format TexFormat|nil
---@return table|false
function PlanetHeight.readNow(look, face, rect, n, foot, format)
    local tex = draw(look, face, rect, n, foot, format)
    local bytes = Renderer:readSync(tex:view(), 0, 0, n, n, TexFormat.RGBA32F)
    if bytes:isEmpty() then return false end
    return unpack(bytes, n)
end

return PlanetHeight
