local ffi = require("ffi")
local Pipelines = require("Render.Pipelines")
local GalaxyLook = require("Shared.Galaxy.GalaxyLook")

-- The galaxy as it looks from far outside (doc/script/map.md, "The galaxy from afar"), made from the terms its
-- systems are placed by (`GalaxyLook`): its stars, gas and dust seen from above are drawn once into a texture, a tile
-- a frame (`gen/galaxy`); each view of it is a march through its disc (`map/galaxy`) into a texture of its own, made
-- again only when the view changes; and that is developed like a photograph and laid over the map, its bright parts
-- hiding what is under them (`map/galaxy_show`).

local FULLSCREEN = { blend = BlendMode.Disabled, vertex = VertexLayout.Fullscreen }
local LAID_OVER = { blend = BlendMode.PreMultAlpha, vertex = VertexLayout.Fullscreen }
-- The texture from above, a side, and the tiles it is drawn in: one a frame, so that no frame waits for it.
local DISC_SIZE, TILE = 2048, 256
-- The noise and the clusters' heights: a texture's side, and its rows worked out a frame.
local FIELD_SIZE, FIELD_ROWS = 128, 8
-- Out to where the picture reaches, in the galaxy's radii (`GALAXY_REACH` in `galaxy_params.glsl`).
local REACH = 1.4
-- The clusters the shaders hold (`gCentre`).
local MOST_CLUSTERS = 16
-- The noise's least and most share of the shape.
local NOISE_LEAST, NOISE_MOST = 0.1, 1.7
-- The view is marched at this many lines at most, and drawn larger from there.
local MOST_LINES = 1080
-- How long it takes to come in once it is made, seconds.
local COMES_IN_S = 0.4

---@class GalaxyPicture
---@field graph GalaxyGraph
---@field shown number How far it has come in since it was made, 0..1
local GalaxyPicture = Class("GalaxyPicture", function(self, graph)
    self.graph = graph
    self.shown = 0
    self.row, self.tile = 0, 0
end)

---What of it is made on the first frame it is wanted: its look, its textures and their passes.
---@private
---@return boolean Whether the galaxy has a picture
function GalaxyPicture:begin()
    self.look = GalaxyLook.of(self.graph)
    if not self.look then return false end
    self.shaders = {
        bake = Cache.Shader("fullscreen_ndc", "gen/galaxy"),
        march = Cache.Shader("fullscreen_ndc", "map/galaxy"),
        show = Cache.Shader("fullscreen_ndc", "map/galaxy_show"),
    }
    self.Params = self.shaders.bake:blockType("Galaxy")
    self.params = ffi.new(self.Params)
    self:fillLook()
    self.fieldCells = ffi.new("float[?]", FIELD_SIZE * FIELD_SIZE * 4)
    self.field = Tex2D.Create(FIELD_SIZE, FIELD_SIZE, TexFormat.RGBA16F)
    self.disc = Tex2D.Create(DISC_SIZE, DISC_SIZE, TexFormat.RGBA16F, { mips = true })
    self.firstTile, self.nextTile = RenderPassDesc.Create("Map.galaxyDisc"), RenderPassDesc.Create("Map.galaxyDisc")
    self.firstTile:color(0, self.disc:mipView(0), LoadOp.Clear, 0, 0, 0, 0)
    self.nextTile:color(0, self.disc:mipView(0), LoadOp.Load, 0, 0, 0, 0)
    local bake = BindGroupDesc.Create(self.shaders.bake, 2)
    bake:texture("galaxyField", self.field:view(), Samplers.LinearClamp)
    self.bakeGroup = Renderer:createBindGroup(bake)
    local march = BindGroupDesc.Create(self.shaders.march, 2)
    march:texture("galaxyDisc", self.disc:view(), Samplers.LinearMipClamp)
    march:texture("galaxyField", self.field:view(), Samplers.LinearClamp)
    self.marchGroup = Renderer:createBindGroup(march)
    -- Both pipelines are made while the field is worked out.
    local pass = Renderer:beginPass(self.firstTile)
    pass:warmPipeline(Pipelines.get(self.shaders.bake, FULLSCREEN))
    pass:warmPipeline(Pipelines.get(self.shaders.march, FULLSCREEN))
    pass:finish()
    return true
end

local function set(v, x, y, z, w)
    v.x, v.y, v.z, v.w = x or 0, y or 0, z or 0, w or 0
end

---The look into the shaders' parameters.
---@private
function GalaxyPicture:fillLook()
    local l, p = self.look, self.params
    local arms, bar, ring, clusters = l.arms, l.bar, l.ring, l.clusters
    set(p.gDisc, l.discTerm.weight, l.discTerm.scale)
    set(p.gCore, l.coreTerm.weight, l.coreTerm.radius, l.coreTerm.height)
    if arms then
        set(p.gArms, arms.weight, arms.count, arms.twist, arms.width)
        set(p.gArmsB, arms.scale, arms.offset, arms.join, arms.joinOver)
    end
    if bar then set(p.gBar, bar.weight, bar.length, bar.width, bar.angle) end
    if ring then set(p.gRing, ring.weight, ring.radius, ring.width) end
    if clusters then
        local count = math.min(#clusters.centres, MOST_CLUSTERS)
        set(p.gClusters, clusters.weight, clusters.sigma, count)
        -- An array in the block is one run of numbers, four to an entry.
        for i = 1, count do
            local c, at = clusters.centres[i], (i - 1) * 4
            for k = 1, 4 do p.gCentre[at + k - 1] = c[k] end
        end
    end
    set(p.gLook, l.gas, l.dust, l.young, l.wound)
    set(p.gThick, l.thick[1], l.thick[2], l.thick[3], l.thick[4])
    set(p.gBulge, l.bulge[1], l.bulge[2], l.bulge[3])
    set(p.gSeed, l.seed)
end

---The next rows of the field: x what the noise makes of the shape there, y how high its clusters stand.
---@private
function GalaxyPicture:fieldRows()
    local noise, clusters, cells = self.look.noise, self.look.clusters, self.fieldCells
    local wide = clusters and 2 * (clusters.sigma * 1.3) ^ 2
    for j = self.row, math.min(self.row + FIELD_ROWS, FIELD_SIZE) - 1 do
        local y = ((j + 0.5) / FIELD_SIZE * 2 - 1) * REACH
        for i = 0, FIELD_SIZE - 1 do
            local x = ((i + 0.5) / FIELD_SIZE * 2 - 1) * REACH
            local cell = (j * FIELD_SIZE + i) * 4
            cells[cell] = noise and Math.Clamp(noise:sample(x, y, 0, 0), NOISE_LEAST, NOISE_MOST) or 1
            if clusters then
                local sum, height = 0.15, 0
                for _, c in ipairs(clusters.centres) do
                    local dx, dy = x - c[1], y - c[2]
                    local g = c[4] * math.exp(-(dx * dx + dy * dy) / wide)
                    sum, height = sum + g, height + g * c[3]
                end
                cells[cell + 1] = 0.45 * height / sum
            end
        end
    end
    self.row = self.row + FIELD_ROWS
    if self.row >= FIELD_SIZE then
        local bytes = Bytes.FromData(ffi.cast("const uint8_t*", cells), FIELD_SIZE * FIELD_SIZE * 16)
        self.field:setDataBytes(bytes, PixelFormat.RGBA, DataFormat.Float)
        self.fieldCells = nil
    end
end

---The next tile of the galaxy from above; after the last, its smaller versions.
---@private
function GalaxyPicture:drawTile()
    local across = DISC_SIZE / TILE
    local pass = Renderer:beginPass(self.tile == 0 and self.firstTile or self.nextTile)
    pass:setScissor(self.tile % across * TILE, math.floor(self.tile / across) * TILE, TILE, TILE)
    pass:setPipeline(Pipelines.get(self.shaders.bake, FULLSCREEN))
    pass:setBindGroup(2, self.bakeGroup)
    ffi.copy(pass:alloc(self.Params), self.params, ffi.sizeof(self.Params))
    pass:drawFullscreen()
    pass:finish()
    self.tile = self.tile + 1
    if self.tile == across * across then
        self.disc:genMipmap()
        self.made = true
    end
end

---Goes on making it, a frame's share. Call outside a pass, while it is wanted or about to be.
---@param dt number Real seconds
function GalaxyPicture:advance(dt)
    if self.made then
        self.shown = math.min(1, self.shown + dt / COMES_IN_S)
    elseif not self.look then
        if self.none == nil then self.none = not self:begin() end
    elseif self.row < FIELD_SIZE then
        self:fieldRows()
    else
        self:drawTile()
    end
end

---The view's texture for a window of `w` by `h` pixels, made again when that changes.
---@private
---@param w integer
---@param h integer
function GalaxyPicture:targetFor(w, h)
    local t = self.target
    local lines = math.min(h, MOST_LINES)
    local columns = math.max(1, math.floor(w * lines / math.max(h, 1) + 0.5))
    if t and t.w == columns and t.h == lines then return t end
    local light = Tex2D.Create(columns, lines, TexFormat.RGBA16F)
    local pass = RenderPassDesc.Create("Map.galaxy")
    pass:color(0, light:view(), LoadOp.Clear, 0, 0, 0, 0)
    local group = BindGroupDesc.Create(self.shaders.show, 2)
    group:texture("galaxyLight", light:view(), Samplers.LinearClamp)
    self.target = { w = columns, h = lines, light = light, pass = pass, group = Renderer:createBindGroup(group) }
    return self.target
end

---Marches the view, if it has changed. Call outside a pass, once it is `made`.
---@param cam MapCamera
---@param w integer
---@param h integer
---@param planeY number The height, in the map, that the galaxy flattens to
---@param heightScale number How much of its heights is left
function GalaxyPicture:march(cam, w, h, planeY, heightScale)
    local t, radius = self:targetFor(w, h), self.graph.radius
    local x, y, z = cam.eye[1] / radius, -cam.eye[3] / radius, (cam.eye[2] - planeY * (1 - heightScale)) / radius
    local eye = string.format("%.6f %.6f %.6f %.4f", x, y, z, heightScale)
    local view, proj = ffi.string(cam.view.m, 64), ffi.string(cam.proj.m, 64)
    if t.eye == eye and t.view == view and t.proj == proj then return end
    t.eye, t.view, t.proj = eye, view, proj
    local p = self.params
    ffi.copy(p.gView, cam.view.m, 64)
    set(p.gEye, x, y, z, heightScale)
    local sx, sy = cam.proj.m[0], cam.proj.m[5]
    set(p.gLens, sx, sy, 2 / (t.h * sy), 0)
    local pass = Renderer:beginPass(t.pass)
    pass:setPipeline(Pipelines.get(self.shaders.march, FULLSCREEN))
    pass:setBindGroup(2, self.marchGroup)
    ffi.copy(pass:alloc(self.Params), p, ffi.sizeof(self.Params))
    pass:drawFullscreen()
    pass:finish()
end

---Lays the view over the open pass, or while it is still being made has the pipeline for that made ahead.
---@param strength number 0..1
---@param markX number|nil Where a mark lies that it stays dark behind, 0..1 across the window
---@param markY number|nil The same, down the window
---@param markSize number|nil The dark spot's radius, of the window's height
function GalaxyPicture:draw(strength, markX, markY, markSize)
    if not self.look then return end
    local pass, pipeline = Renderer:currentPass(), Pipelines.get(self.shaders.show, LAID_OVER)
    if not self.made then
        if not self.warmed then pass:warmPipeline(pipeline) end
        self.warmed = true
        return
    end
    if strength <= 0 or not self.target then return end
    self.params.gLens.w = strength
    local mark = self.params.gMark
    mark.x, mark.y, mark.z = markX or 0, 1 - (markY or 0), markX and markSize or 0
    pass:setPipeline(pipeline)
    pass:setBindGroup(2, self.target.group)
    ffi.copy(pass:alloc(self.Params), self.params, ffi.sizeof(self.Params))
    pass:drawFullscreen()
end

return GalaxyPicture
