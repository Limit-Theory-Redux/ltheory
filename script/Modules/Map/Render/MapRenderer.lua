local ffi = require("ffi")
local Pipelines = require("Render.Pipelines")

-- Draws the map (doc/script/map.md): its field, the galaxy's grid, haze, links, stalks and points, and
-- the star system's orbits and bodies, into the pass open when `draw` is called (the UI pass), all
-- additive. Every layer is one instanced draw of a unit quad (or, for orbits, a strip of segments)
-- whose instances read their data from a texture by their index: the galaxy's two style textures
-- (the old style and the new, blended while a mode switch fades) and the system's texture, written
-- every frame. The renderer knows no mode: it draws what the texels say.
--
-- Texel layout (four texels an instance, MapRenderer.TEX_W wide):
--   galaxy system i  at i*4:            position xyz, base size px | colour rgb, intensity | ring rgb, alpha
--                                       | size scale, haze, marker, pulse
--   galaxy link j    at linkBase+j*4:   system a, system b, kind, takes its ends' colours 0..1 | colour rgba
--                                       | width px, flow px/s, dash px, pulse | (unused)
--   system body i    at i*4:            position relative to the eye, radius | colour rgb, intensity
--                                       | kind, smallest px, seed, highlight | direction to the star, unused
--   system orbit k   at orbitBase+k*4:  centre relative to the eye, radius | u axis, width px
--                                       | v axis, dash px | colour rgba

local TEX_W = 1024
local ORBIT_SEGMENTS = 160

-- Pipeline states: light added to light, no depth; the field is opaque.
local ADDITIVE = { blend = BlendMode.Additive }
-- The field covers what is under it in the measure of its alpha (all of it in the hologram view).
local FIELD = { blend = BlendMode.Alpha, vertex = VertexLayout.Fullscreen }

local function makeQuad()
    local mesh = Mesh.Create()
    mesh:addVertex(0, 0, 0, 0, 0, 1, 0, 0)
    mesh:addVertex(1, 0, 0, 0, 0, 1, 1, 0)
    mesh:addVertex(1, 1, 0, 0, 0, 1, 1, 1)
    mesh:addVertex(0, 1, 0, 0, 0, 1, 0, 1)
    mesh:addQuad(0, 1, 2, 3)
    return mesh
end

-- A strip of segments round a unit circle: each segment's quad carries its start and end (in turns)
-- in the position, and its end (0, 1) and side (0, 1) in the uv.
local function makeOrbitStrip(segments)
    local mesh = Mesh.Create()
    for k = 0, segments - 1 do
        local a0, a1 = k / segments, (k + 1) / segments
        local b = k * 4
        mesh:addVertex(a0, a1, 0, 0, 0, 1, 0, 0)
        mesh:addVertex(a0, a1, 0, 0, 0, 1, 1, 0)
        mesh:addVertex(a0, a1, 0, 0, 0, 1, 1, 1)
        mesh:addVertex(a0, a1, 0, 0, 0, 1, 0, 1)
        mesh:addQuad(b, b + 1, b + 2, b + 3)
    end
    return mesh
end

---The bytes of a float buffer, for an upload.
local function bytesOf(buffer, floats)
    return Bytes.FromData(ffi.cast("const uint8_t*", buffer), floats * 4)
end

---A texture of `texels` RGBA32F texels, TEX_W wide, and its float buffer.
local function dataTexture(texels)
    local h = math.max(1, math.ceil(texels / TEX_W))
    local tex = Tex2D.Create(TEX_W, h, TexFormat.RGBA32F, { usage = bit.bor(TexUsage.Data, TexUsage.CopyDst) })
    return tex, h
end

---@class MapRenderer
local MapRenderer = Class("MapRenderer", function(self)
    self.shaders = {
        backdrop = Cache.Shader("fullscreen_ndc", "map/backdrop"),
        grid = Cache.Shader("map/grid", "map/grid"),
        haze = Cache.Shader("map/haze", "map/haze"),
        line = Cache.Shader("map/line", "map/line"),
        point = Cache.Shader("map/point", "map/point"),
        orbit = Cache.Shader("map/orbit", "map/line"),
        body = Cache.Shader("map/body", "map/body"),
    }
    self.ParamsType = self.shaders.point:blockType("Params")
    -- The frame's parameters: filled once a layer, copied into each draw's block.
    self.params = ffi.new(self.ParamsType)
    self.paramsSize = ffi.sizeof(self.ParamsType)
    self.quad = makeQuad()
    self.orbitStrip = makeOrbitStrip(ORBIT_SEGMENTS)
    self.indices, self.indexCount = nil, 0
    self.galaxy = nil
    self.system = { tex = nil, height = 0, buffer = nil, capacity = 0, groups = nil }
end)

MapRenderer.TEX_W = TEX_W

---Instance indices 0 .. n-1, grown when more are needed.
function MapRenderer:indicesFor(n)
    if n > self.indexCount then
        local count = math.max(n, self.indexCount * 2, 1024)
        self.indices = ffi.new("uint32_t[?]", count)
        for i = 0, count - 1 do self.indices[i] = i end
        self.indexCount = count
    end
    return self.indices
end

---A bind group of `shader`'s group 2 with the named textures.
local function bindGroup(shader, textures)
    local desc = BindGroupDesc.Create(shader, 2)
    for name, tex in pairs(textures) do desc:texture(name, tex:view(), Samplers.Point) end
    return Renderer:createBindGroup(desc)
end

---Makes the galaxy's two style textures for `systems` systems and `links` links; returns the float
---buffer a style is written into (`writeGalaxy` uploads it). Call outside a pass.
---@param systems integer
---@param links integer
---@return ffi.cdata* buffer float[TEX_W * height * 4]
---@return integer linkBase The texel of the first link
function MapRenderer:setGalaxy(systems, links)
    local linkBase = systems * 4
    local texels = linkBase + links * 4
    local a, h = dataTexture(texels)
    local b = dataTexture(texels)
    local g = {
        systems = systems, links = links, linkBase = linkBase, height = h, textures = { a, b },
        floats = TEX_W * h * 4, buffer = ffi.new("float[?]", TEX_W * h * 4), current = 1, blend = 1,
    }
    -- A bind group per shader and per order of the two textures (which is old, which new).
    g.groups = {}
    for order = 1, 2 do
        local old, new = g.textures[3 - order], g.textures[order]
        g.groups[order] = {}
        for _, name in ipairs({ "point", "haze", "line" }) do
            g.groups[order][name] = bindGroup(self.shaders[name], { styleOld = old, styleNew = new })
        end
    end
    self.galaxy = g
    return g.buffer, linkBase
end

---Uploads the galaxy buffer as the new style; with `fade`, the old style blends into it over the
---following frames (`advance`). Call outside a pass.
---@param fade boolean|nil
function MapRenderer:writeGalaxy(fade)
    local g = self.galaxy
    if not g then return end
    local nextTex = fade and (3 - g.current) or g.current
    g.textures[nextTex]:setDataBytes(bytesOf(g.buffer, g.floats), PixelFormat.RGBA, DataFormat.Float)
    if fade then
        g.current = nextTex
        g.blend = 0
    else
        -- Both textures the same, so a later fade starts from this style.
        g.textures[3 - g.current]:setDataBytes(bytesOf(g.buffer, g.floats), PixelFormat.RGBA, DataFormat.Float)
        g.blend = 1
    end
end

---Moves a mode switch's fade on.
---@param dt number Real seconds
function MapRenderer:advance(dt)
    local g = self.galaxy
    if g and g.blend < 1 then g.blend = math.min(1, g.blend + dt / 0.45) end
end

---The float buffer for the system's bodies and orbits, at least `texels` texels; it is uploaded by
---`writeSystem`.
---@param texels integer
---@return ffi.cdata* buffer
function MapRenderer:systemBuffer(texels)
    local s = self.system
    if texels > s.capacity then
        local capacity = math.max(texels, s.capacity * 2, TEX_W)
        s.tex, s.height = dataTexture(capacity)
        s.capacity = TEX_W * s.height
        s.buffer = ffi.new("float[?]", s.capacity * 4)
        s.groups = {
            body = bindGroup(self.shaders.body, { bodyData = s.tex }),
            orbit = bindGroup(self.shaders.orbit, { bodyData = s.tex }),
        }
    end
    return s.buffer
end

---Uploads the first `texels` texels of the system buffer (whole rows). Call outside a pass.
---@param texels integer
function MapRenderer:writeSystem(texels)
    local s = self.system
    if not s.tex or texels <= 0 then return end
    -- Only the rows in use: setDataBytes takes the whole texture, so write the whole of it.
    s.tex:setDataBytes(bytesOf(s.buffer, s.capacity * 4), PixelFormat.RGBA, DataFormat.Float)
end

---Fills the frame's parameters shared by every layer.
---@param frame MapFrame
function MapRenderer:beginFrame(frame)
    local p = self.params
    ffi.copy(p.mapView, frame.view.m, 64)
    ffi.copy(p.mapProj, frame.proj.m, 64)
    p.mapScreen.x, p.mapScreen.y = frame.w, frame.h
    p.mapScreen.z, p.mapScreen.w = 1 / frame.w, 1 / frame.h
    p.mapOrigin.w = frame.time
    p.mapScale.x, p.mapScale.y, p.mapScale.z, p.mapScale.w = frame.focusDist, frame.planeY, frame.hazeRadius, 1
    p.mapGrid.x, p.mapGrid.y, p.mapGrid.z, p.mapGrid.w = frame.gridSpacing, frame.gridBlend, 0, frame.stalkAlpha
    p.mapFade.z, p.mapFade.w = -1, 0
end

---Draws with `shader` and its group, the shared parameters with the layer's origin, fade and counts.
function MapRenderer:submit(pass, shader, state, group, origin, layerAlpha, counts)
    pass:setPipeline(Pipelines.get(shader, state))
    if group then pass:setBindGroup(2, group) end
    local p = self.params
    if origin then p.mapOrigin.x, p.mapOrigin.y, p.mapOrigin.z = origin[1], origin[2], origin[3] end
    p.mapFade.y = layerAlpha
    if counts then p.mapCounts.x, p.mapCounts.y, p.mapCounts.z = counts[1], counts[2], counts[3] end
    local block = pass:alloc(self.ParamsType)
    ffi.copy(block, p, self.paramsSize)
end

---@class MapFrame
---@field view Matrix Rotation only
---@field proj Matrix
---@field w number
---@field h number
---@field time number
---@field focusDist number
---@field planeY number The galactic plane's height (relative to the eye)
---@field hazeRadius number
---@field gridSpacing number
---@field gridBlend number
---@field grids number[][] Each plane grid: its centre relative to the eye (x, y, z), extent, alpha
---@field stalkAlpha number
---@field galaxyAlpha number
---@field hazeAlpha number
---@field backdropAlpha number How much the field covers what is under it (1: all)
---@field galaxyOrigin number[] The galaxy's origin relative to the eye
---@field hiddenSystem integer|nil A system whose point fades (the one the system layer stands in for)
---@field hiddenAlpha number
---@field systemAlpha number
---@field bodies integer Bodies in the system texture
---@field orbits integer Orbits in the system texture, after the bodies
---@field orbitBase integer The texel of the first orbit
---@field stalks boolean Draw the galaxy's stalks

local ORIGIN_ZERO = { 0, 0, 0 }
local scratchCounts = { 0, 0, 0 }

---Draws the map into the open pass.
---@param frame MapFrame
function MapRenderer:draw(frame)
    local pass = Renderer:currentPass()
    local s = self.shaders
    self:beginFrame(frame)

    if frame.backdropAlpha > 0.001 then
        self:submit(pass, s.backdrop, FIELD, nil, ORIGIN_ZERO, frame.backdropAlpha, nil)
        pass:drawFullscreen()
    end

    -- Each grid: its centre (relative to the eye), extent and alpha.
    local p = self.params
    for _, grid in ipairs(frame.grids) do
        if grid[5] > 0.001 then
            p.mapCenter.x, p.mapCenter.y, p.mapCenter.z = grid[1], grid[2], grid[3]
            p.mapScale.w, p.mapGrid.z = grid[4], grid[5]
            self:submit(pass, s.grid, ADDITIVE, nil, ORIGIN_ZERO, 1, nil)
            pass:drawMesh(self.quad)
        end
    end

    local g = self.galaxy
    if g and frame.galaxyAlpha > 0 then
        local groups = g.groups[g.current]
        p.mapFade.x = g.blend
        p.mapFade.z = frame.hiddenSystem and (frame.hiddenSystem - 1) or -1
        p.mapFade.w = frame.hiddenAlpha or 0
        local origin = frame.galaxyOrigin
        local counts = scratchCounts
        counts[1], counts[2], counts[3] = g.systems, g.links, g.linkBase

        self:submit(pass, s.haze, ADDITIVE, groups.haze, origin, frame.galaxyAlpha * frame.hazeAlpha, counts)
        pass:drawInstancedIndices(self.quad, self:indicesFor(g.systems), g.systems)

        local lines = g.links + (frame.stalks and g.systems or 0)
        if lines > 0 then
            self:submit(pass, s.line, ADDITIVE, groups.line, origin, frame.galaxyAlpha, counts)
            pass:drawInstancedIndices(self.quad, self:indicesFor(lines), lines)
        end

        self:submit(pass, s.point, ADDITIVE, groups.point, origin, frame.galaxyAlpha, counts)
        pass:drawInstancedIndices(self.quad, self:indicesFor(g.systems), g.systems)
        p.mapFade.z, p.mapFade.w = -1, 0
    end

    local sys = self.system
    if sys.tex and frame.systemAlpha > 0 and (frame.bodies > 0 or frame.orbits > 0) then
        local counts = scratchCounts
        counts[1], counts[2], counts[3] = frame.bodies, frame.orbits, frame.orbitBase
        if frame.orbits > 0 then
            self:submit(pass, s.orbit, ADDITIVE, sys.groups.orbit, ORIGIN_ZERO, frame.systemAlpha, counts)
            pass:drawInstancedIndices(self.orbitStrip, self:indicesFor(frame.orbits), frame.orbits)
        end
        if frame.bodies > 0 then
            self:submit(pass, s.body, ADDITIVE, sys.groups.body, ORIGIN_ZERO, frame.systemAlpha, counts)
            pass:drawInstancedIndices(self.quad, self:indicesFor(frame.bodies), frame.bodies)
        end
    end
end

return MapRenderer
