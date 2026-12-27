local ffi = require("ffi")
local Pipelines = require("Render.Pipelines")
local Territory = require("Modules.Map.Render.Territory")

-- Draws the map (doc/script/map.md): its field, the galaxy's grid, haze, links, stalks and points, and
-- the star system's orbits and bodies, into the pass open when `draw` is called (the UI pass), all
-- additive. Rocks large enough on screen to show their shape are drawn as their meshes, into a layer of
-- their own with depth (`addRock`, `drawRocks`), which `draw` adds to the rest. A mode's areas are closed bodies, drawn as instances of a
-- grid bent onto them. Every other layer is one instanced draw of a unit quad (or, for orbits, a strip of segments)
-- whose instances read their data from a texture by their index: the galaxy's two style textures
-- (the old style and the new, blended while a mode switch fades) and the system's texture, written
-- every frame. The renderer knows no mode: it draws what the texels say.
--
-- Texel layout (four texels an instance, MapRenderer.TEX_W wide):
--   galaxy system i  at i*4:            position xyz, base size px | colour rgb, intensity | ring rgb, alpha
--                                       | size scale, haze, marker, pulse
--   galaxy link j    at linkBase+j*4:   system a, system b, on the route 0|1, takes its ends' colours 0..1
--                                       | colour rgba | width px, flow px/s, dash px, pulse | (unused)
--   system body i    at i*4:            position relative to the eye, radius | colour rgb, intensity
--                                       | kind, smallest px, seed, highlight | direction to the star, unused
--   area zone n      at n*5 (a texture of its own, written when the areas change): `vertex/map/area`
--   system orbit k   at orbitBase+k*5:  centre relative to the eye, radius | u axis, width px
--                                       | v axis, dash px | colour rgba | flow px/s, pulse,
--                                       straight (1: a line along u, centre -+ radius; below 0: seen
--                                       close up, `vertex/map/orbit`), the near point's angle

local TEX_W = 1024
local ORBIT_SEGMENTS = 160

-- Pipeline states: light added to light, no depth; the field is opaque.
local ADDITIVE = { blend = BlendMode.Additive }
-- The volumes' texture: the territories' cells as they are, their borders blended over them.
local CELLS = { blend = BlendMode.Disabled }
local WALLS = { blend = BlendMode.Alpha }
local VOLUME = { blend = BlendMode.Additive, vertex = VertexLayout.Fullscreen }
-- The rocks' meshes, in their own layer: each hides its far side and what is behind it.
local ROCK = { blend = BlendMode.Disabled, depthTest = true, depthWrite = true }
-- The volumes' territory texture's side, texels.
local TERRITORY_SIZE = 2048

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

---A grid of `along` by `round` cells, its place in the uv (0..1).
local function makeGrid(along, round)
    local mesh = Mesh.Create()
    for i = 0, along do
        for k = 0, round do mesh:addVertex(0, 0, 0, 0, 0, 1, i / along, k / round) end
    end
    for i = 0, along - 1 do
        for k = 0, round - 1 do
            local a = i * (round + 1) + k
            mesh:addQuad(a, a + 1, a + round + 2, a + round + 1)
        end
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
        stalk = Cache.Shader("map/stalk", "map/line"),
        territory = Cache.Shader("map/territory", "map/territory"),
        territoryLine = Cache.Shader("map/territory_line", "map/line"),
        territoryWall = Cache.Shader("map/territory_line", "map/territory_wall"),
        volume = Cache.Shader("fullscreen_ndc", "map/volume"),
        sweep = Cache.Shader("fullscreen_ndc", "map/sweep"),
        area = Cache.Shader("map/area", "map/area"),
        rock = Cache.Shader("map/rock", "map/rock"),
        rockLayer = Cache.Shader("fullscreen_ndc", "map/rock_layer"),
    }
    self.ParamsType = self.shaders.point:blockType("Params")
    -- The frame's parameters: filled once a layer, copied into each draw's block.
    self.params = ffi.new(self.ParamsType)
    self.paramsSize = ffi.sizeof(self.ParamsType)
    self.quad = makeQuad()
    self.orbitStrip = makeOrbitStrip(ORBIT_SEGMENTS)
    self.indices, self.indexCount = nil, 0
    self.galaxy = nil
    self.territory = nil
    self.system = { tex = nil, height = 0, buffer = nil, capacity = 0, groups = nil }
    self.areas = { tex = nil, buffer = nil, capacity = 0, group = nil }
    -- A stretch of a band is one of many, an ellipsoid stands alone and is as round from pole to pole.
    self.areaMeshes = { band = makeGrid(8, 40), body = makeGrid(48, 96) }
    self.RockParams = self.shaders.rock:blockType("Params")
    -- The frame's rocks drawn as meshes: a list kept from frame to frame, `count` of it in use.
    self.rocks = { count = 0, list = {}, layer = nil, warmed = false, layerWarmed = false }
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

---Makes the territory's buffers for `systems` systems on a plane `extent` light years each way from
---the galaxy's centre; returns the claims buffer (per system: x, z, radius, claims; r, g, b, a), which
---`drawTerritory` makes the territory from. Call outside a pass.
---@return ffi.cdata* buffer
function MapRenderer:setTerritory(systems, extent)
    -- The volumes' texture: the floor itself is drawn from the shapes.
    local edges = Tex2D.Create(TERRITORY_SIZE, TERRITORY_SIZE, TexFormat.RGBA8)
    local edgePass = RenderPassDesc.Create("Map.territory")
    edgePass:color(0, edges:view(), LoadOp.Clear, 0, 0, 0, 0)
    local volumeGroup = BindGroupDesc.Create(self.shaders.volume, 2)
    volumeGroup:texture("territory", edges:view(), Samplers.LinearClamp)
    self.territory = {
        systems = systems, extent = extent, floats = systems * 8, buffer = ffi.new("float[?]", systems * 8),
        edges = edges, edgePass = edgePass, volumeGroup = Renderer:createBindGroup(volumeGroup),
        cells = { count = 0, capacity = 0 }, borders = { count = 0, capacity = 0 }, claimed = nil, drawn = false,
    }
    return self.territory.buffer
end

---Uploads `values` (`texels` RGBA texels an instance) into an instance list's data texture, made larger
---when needed, with a bind group for each of `shaders` (the key to keep it under, by shader).
local function fillList(list, values, texels, name, shaders)
    list.count = #values / (texels * 4)
    if list.count == 0 then return end
    local need = list.count * texels
    if need > list.capacity then
        local tex, h = dataTexture(math.max(need, list.capacity * 2))
        list.tex, list.capacity = tex, TEX_W * h
        list.buffer = ffi.new("float[?]", list.capacity * 4)
        for key, shader in pairs(shaders) do list[key] = bindGroup(shader, { [name] = tex }) end
    end
    for i = 1, #values do list.buffer[i - 1] = values[i] end
    list.tex:setDataBytes(bytesOf(list.buffer, list.capacity * 4), PixelFormat.RGBA, DataFormat.Float)
end

---Makes the territory's shapes from the claims buffer and draws the volumes' texture from them, or with
---`shown` false hides the territory. Unchanged claims keep what was made. Call outside a pass.
---@param shown boolean
function MapRenderer:drawTerritory(shown)
    local t = self.territory
    if not t then return end
    t.drawn = shown
    if not shown then return end
    local claimed = ffi.string(t.buffer, t.floats * 4)
    if claimed == t.claimed then return end
    t.claimed = claimed
    local s = self.shaders
    local triangles, lines = Territory.build(t.buffer, t.systems)
    fillList(t.cells, triangles, 3, "cells", { group = s.territory })
    fillList(t.borders, lines, 2, "borders", { group = s.territoryLine, wallGroup = s.territoryWall })
    local pass = Renderer:beginPass(t.edgePass)
    local function into(shader, state, group, count)
        if count == 0 then return end
        pass:setPipeline(Pipelines.get(shader, state))
        pass:setBindGroup(2, group)
        local block = pass:alloc(self.ParamsType)
        ffi.fill(block, self.paramsSize)
        block.mapScale.w, block.mapShape.w = t.extent, 1
        pass:drawInstancedIndices(self.quad, self:indicesFor(count), count)
    end
    into(s.territory, CELLS, t.cells.group, t.cells.count)
    into(s.territoryWall, WALLS, t.borders.wallGroup, t.borders.count)
    pass:finish()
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
            stalk = bindGroup(self.shaders.stalk, { bodyData = s.tex }),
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

---The float buffer for the areas' zones, at least `count` of them; `writeAreas` uploads it.
---@param count integer
---@return ffi.cdata* buffer
function MapRenderer:areaBuffer(count)
    local a = self.areas
    if count * 5 > a.capacity then
        local tex, height = dataTexture(math.max(count * 5, a.capacity * 2, TEX_W))
        a.tex, a.capacity = tex, TEX_W * height
        a.buffer = ffi.new("float[?]", a.capacity * 4)
        a.group = bindGroup(self.shaders.area, { areaData = tex })
    end
    return a.buffer
end

---Uploads the areas' buffer. Call outside a pass.
function MapRenderer:writeAreas()
    local a = self.areas
    if a.tex then a.tex:setDataBytes(bytesOf(a.buffer, a.capacity * 4), PixelFormat.RGBA, DataFormat.Float) end
end

---Starts the frame's list of rocks drawn as meshes.
function MapRenderer:beginRocks()
    self.rocks.count = 0
end

---Adds a rock to the frame's meshes.
---@param mesh Mesh
---@param model Matrix The mesh to its place relative to the eye
---@param color number[]
---@param alpha number
---@param px number Its radius on screen
---@param lx number The way to the star
---@param ly number
---@param lz number
function MapRenderer:addRock(mesh, model, color, alpha, px, lx, ly, lz)
    local r = self.rocks
    r.count = r.count + 1
    local e = r.list[r.count] or {}
    r.list[r.count] = e
    e.mesh, e.model, e.color, e.alpha, e.px, e.lx, e.ly, e.lz = mesh, model, color, alpha, px, lx, ly, lz
end

---The rocks' layer, `w` by `h` pixels: a colour and a depth texture, made on first use and again when
---the size changes.
local function rockLayer(self, w, h)
    local l = self.rocks.layer
    if l and l.w == w and l.h == h then return l end
    local color = Tex2D.Create(w, h, TexFormat.RGBA8)
    local depth = Tex2D.Create(w, h, TexFormat.Depth32F)
    local pass = RenderPassDesc.Create("Map.rocks")
    pass:color(0, color:view(), LoadOp.Clear, 0, 0, 0, 0)
    pass:depth(depth:view(), LoadOp.Clear, 1.0)
    local group = BindGroupDesc.Create(self.shaders.rockLayer, 2)
    group:texture("rockLayer", color:view(), Samplers.LinearClamp)
    l = { w = w, h = h, color = color, depth = depth, pass = pass, group = Renderer:createBindGroup(group) }
    self.rocks.layer = l
    return l
end

---Draws the frame's rock meshes into their layer. Call outside a pass. With no mesh to draw yet but
---rocks in view (`near`), it has their pipeline made, so that the first to grow large does not wait for it.
---@param view Matrix Rotation only
---@param proj Matrix
---@param w integer
---@param h integer
---@param nearest number The nearest distance drawn
---@param time number
---@param near boolean
function MapRenderer:drawRocks(view, proj, w, h, nearest, time, near)
    local r = self.rocks
    if r.count == 0 and (r.warmed or not near) then return end
    local layer = rockLayer(self, w, h)
    -- An upload between a draw's block and the draw would flush the block early: the meshes first.
    for i = 1, r.count do r.list[i].mesh:resourceId(Renderer) end
    local pass = Renderer:beginPass(layer.pass)
    local pipeline = Pipelines.get(self.shaders.rock, ROCK)
    if r.count == 0 then
        pass:warmPipelineMeshes(pipeline)
    else
        pass:setPipeline(pipeline)
        for i = 1, r.count do
            local e = r.list[i]
            local p = pass:alloc(self.RockParams)
            ffi.copy(p.rockView, view.m, 64)
            ffi.copy(p.rockProj, proj.m, 64)
            ffi.copy(p.rockModel, e.model.m, 64)
            p.rockColor.x, p.rockColor.y, p.rockColor.z, p.rockColor.w = e.color[1], e.color[2], e.color[3], e.alpha
            p.rockLight.x, p.rockLight.y, p.rockLight.z, p.rockLight.w = e.lx, e.ly, e.lz, nearest
            p.rockLook.x, p.rockLook.y = e.px, time
            pass:drawMesh(e.mesh)
        end
    end
    pass:finish()
    r.warmed = true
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
    p.mapCounts.w = frame.glow or 1
    p.mapShape.x, p.mapShape.y, p.mapShape.z = frame.heightScale or 1, 0, 0
    -- The Map <-> Command sweep; at rest past every pixel, in the palette shown.
    p.mapSweep.x, p.mapSweep.y = frame.sweepRadius or 1e7, frame.sweepWidth or 1
    p.mapSweep.z, p.mapSweep.w = frame.palette or 0, frame.sweepStrength or 0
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
---@field grids number[][] Each plane grid: its quad's middle relative to the eye (x, y, z), half width,
--- alpha and a lit disc's radius (0: none); then the middle from the grid's centre in the plane (x, z),
--- that distance less the disc's radius, the grid's extent, and the pattern's phase there (three ring
--- spacings, the spokes); the first is the galaxy's plane, which the territory floor lies on
---@field territoryAlpha number|nil How strong the territory floor is (0: not drawn)
---@field volumeAlpha number|nil How strong the territory volumes are (0: not drawn)
---@field volumeThickness number|nil The volumes' half thickness, light years
---@field heightScale number|nil Heights above the galaxy's plane (1: as they are, 0: flat)
---@field realBodies integer|nil The bodies in the system texture that have drop lines (the first ones)
---@field systemPlane number|nil The system's plane height relative to the eye
---@field dropAlpha number|nil How strong the drop lines are
---@field stalkAlpha number
---@field galaxyAlpha number
---@field hazeAlpha number
---@field backdropAlpha number How much the field covers what is under it (1: all)
---@field galaxyOrigin number[] The galaxy's origin relative to the eye
---@field hiddenSystem integer|nil A system whose point fades (the one the system layer stands in for)
---@field hiddenAlpha number
---@field systemAlpha number
---@field linkFade number How far the view has changed to the system's (0..1): the links off the route fade with it
---@field bodies integer Bodies in the system texture
---@field orbits integer Orbits in the system texture, after the bodies
---@field orbitBase integer The texel of the first orbit
---@field areas MapAreaDraw[]|nil The mode's areas in the system, the first `areaCount` of the list
---@field areaCount integer|nil
---@field areaKey number|nil The key whose zones stay in front (nil: all)
---@field areaHeights number|nil Heights in the system above its plane, as its bodies' (1: as they are)
---@field stalks boolean Draw the galaxy's stalks
---@field glow number|nil How strong points' halos and the haze are (1: full), against many systems adding up
---@field palette number|nil The hologram's palette (0: the Map's cyan, 1: Command's amber) behind the sweep
---@field sweepRadius number|nil The sweep's front, px from the screen's centre (nil: at rest)
---@field sweepWidth number|nil How far its light trails behind the front, px
---@field sweepStrength number|nil How bright its front is (0: none, and no sweep is drawn)

---@class MapAreaDraw
---@field shape "band"|"body" Whether its zones are stretches of a band or ellipsoids
---@field first integer Its first zone in the areas' texture, from 0
---@field count integer
---@field origin number[] Its origin relative to the eye
---@field scale number Map units a game unit
---@field strength number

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
            p.mapCenter.x, p.mapCenter.y, p.mapCenter.z, p.mapCenter.w = grid[1], grid[2], grid[3], grid[6] or 0
            p.mapScale.w, p.mapGrid.z = grid[4], grid[5]
            local a, f = p.mapAnchor, p.mapPhase
            a.x, a.y, a.z, a.w = grid[7] or 0, grid[8] or 0, grid[9] or -(grid[6] or 0), grid[10] or grid[4]
            f.x, f.y, f.z, f.w = grid[11] or 0, grid[12] or 0, grid[13] or 0, grid[14] or 0
            self:submit(pass, s.grid, ADDITIVE, nil, ORIGIN_ZERO, 1, nil)
            pass:drawMesh(self.quad)
        end
    end
    p.mapCenter.w = 0

    -- The territory floor, on the galaxy's plane under its stars.
    local t = self.territory
    local floorGrid = frame.grids[1]
    if t and t.drawn and (frame.territoryAlpha or 0) > 0.001 and floorGrid then
        local origin = frame.galaxyOrigin
        p.mapCenter.x, p.mapCenter.y, p.mapCenter.z = origin[1], floorGrid[2], origin[3]
        p.mapScale.w, p.mapGrid.z = t.extent, frame.territoryAlpha
        for _, layer in ipairs({ { s.territory, t.cells }, { s.territoryLine, t.borders } }) do
            local shader, list = layer[1], layer[2]
            if list.count > 0 then
                self:submit(pass, shader, ADDITIVE, list.group, ORIGIN_ZERO, 1, nil)
                pass:drawInstancedIndices(self.quad, self:indicesFor(list.count), list.count)
            end
        end
        -- And raised through the galaxy's slab, as volumes.
        if (frame.volumeAlpha or 0) > 0.001 then
            p.mapShape.y, p.mapShape.z = frame.volumeAlpha, frame.volumeThickness
            self:submit(pass, s.volume, VOLUME, t.volumeGroup, ORIGIN_ZERO, 1, nil)
            pass:drawFullscreen()
            p.mapShape.y = 0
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
            -- The lines read `mapFade.w` as the view's change to the system, the points as how hidden theirs is.
            p.mapFade.w = frame.linkFade or 0
            self:submit(pass, s.line, ADDITIVE, groups.line, origin, frame.galaxyAlpha, counts)
            pass:drawInstancedIndices(self.quad, self:indicesFor(lines), lines)
            p.mapFade.w = frame.hiddenAlpha or 0
        end

        self:submit(pass, s.point, ADDITIVE, groups.point, origin, frame.galaxyAlpha, counts)
        pass:drawInstancedIndices(self.quad, self:indicesFor(g.systems), g.systems)
        p.mapFade.z, p.mapFade.w = -1, 0
    end

    -- The mode's areas, under the system's orbits and bodies.
    if frame.systemAlpha > 0 and (frame.areaCount or 0) > 0 then
        local counts = scratchCounts
        p.mapFade.z, p.mapShape.x = frame.areaKey or -1, frame.areaHeights or 1
        for i = 1, frame.areaCount do
            local area = frame.areas[i]
            counts[1], counts[2], counts[3] = area.first, 0, 0
            p.mapScale.z = area.scale
            self:submit(pass, s.area, ADDITIVE, self.areas.group, area.origin, frame.systemAlpha * area.strength, counts)
            pass:drawInstancedIndices(self.areaMeshes[area.shape], self:indicesFor(area.count), area.count)
        end
        p.mapFade.z, p.mapShape.x, p.mapScale.z = -1, frame.heightScale or 1, frame.hazeRadius
    end

    local sys = self.system
    if sys.tex and frame.systemAlpha > 0 and (frame.bodies > 0 or frame.orbits > 0) then
        local counts = scratchCounts
        counts[1], counts[2], counts[3] = frame.bodies, frame.orbits, frame.orbitBase
        if frame.orbits > 0 then
            self:submit(pass, s.orbit, ADDITIVE, sys.groups.orbit, ORIGIN_ZERO, frame.systemAlpha, counts)
            pass:drawInstancedIndices(self.orbitStrip, self:indicesFor(frame.orbits), frame.orbits)
        end
        -- Drop lines from the bodies to the system's plane, under the bodies.
        if frame.realBodies and frame.realBodies > 0 and (frame.dropAlpha or 0) > 0.001 then
            p.mapScale.y, p.mapGrid.w = frame.systemPlane, frame.dropAlpha
            self:submit(pass, s.stalk, ADDITIVE, sys.groups.stalk, ORIGIN_ZERO, frame.systemAlpha, counts)
            pass:drawInstancedIndices(self.quad, self:indicesFor(frame.realBodies), frame.realBodies)
            p.mapScale.y, p.mapGrid.w = frame.planeY, frame.stalkAlpha
        end
        if frame.bodies > 0 then
            self:submit(pass, s.body, ADDITIVE, sys.groups.body, ORIGIN_ZERO, frame.systemAlpha, counts)
            pass:drawInstancedIndices(self.quad, self:indicesFor(frame.bodies), frame.bodies)
        end
    end

    -- The rocks drawn as meshes, from their layer.
    local rocks = self.rocks
    if rocks.count > 0 and frame.systemAlpha > 0 then
        self:submit(pass, s.rockLayer, VOLUME, rocks.layer.group, ORIGIN_ZERO, frame.systemAlpha, nil)
        pass:drawFullscreen()
    elseif rocks.warmed and not rocks.layerWarmed then
        pass:warmPipeline(Pipelines.get(s.rockLayer, VOLUME))
        rocks.layerWarmed = true
    end

    -- The sweep's front over everything, only while it runs.
    if (frame.sweepStrength or 0) > 0.001 then
        self:submit(pass, s.sweep, VOLUME, nil, ORIGIN_ZERO, 1, nil)
        pass:drawFullscreen()
    end
end

return MapRenderer
