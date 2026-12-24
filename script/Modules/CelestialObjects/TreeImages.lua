local ffi        = require("ffi")
local Cache      = require("Render.Cache")
local Pipelines  = require("Render.Pipelines")
local TreeGrowth = require("Modules.CelestialObjects.TreeGrowth")

--- The trees every planet's are drawn with (`TerrainTrees`), made once: each of `TreeGrowth`'s kinds grown, its
--- branches and sprays kept in a texture for the vertex shader to draw it from near by (include/tree_quads), and its
--- pictures from all sides for those farther off (include/tree_images): an octahedral impostor, its colours, normals
--- and depths.
--- They are of no planet's colours; the trees take those where they stand.
---
--- They are made over many frames, some of it in each (`step`), as the eye comes near the first wooded ground.
--- Design: doc/script/planets.md (Woods)
local TreeImages = {}

-- As include/tree_images has them: the views a side, a view's side and a spray's (texels), the sprays' first row; and
-- how many samples a side a texel is gathered from (gen/tree_resolve).
local VIEWS, FRAME, SPRAY, SPRAY_ROW = 8, 128, 512, 2048
local WIDTH, HEIGHT = 4096, SPRAY_ROW + SPRAY
local OVER = 4
-- The pictures of sprays (`TreeGrowth`'s `leaf`, then each as a whole bough's), and the quads a view is drawn with:
-- all a tree has.
local SPRAYS = 8
local QUADS = 1460
-- The time a frame grows trees for (seconds), the views' rows it draws, and a spray's rows of texels.
local GROW_TIME = 0.002
local ROWS = 2
local STRIP = 64

local made = {}
local work
-- When this frame's growing began.
local started = 0

---The quads of `count` trees in one mesh for a shader with include/tree_quads, `quads` each: `vertex_position` xy a
---corner (-1, 1), z which quad; `vertex_normal` x `quads`; `vertex_uv` the tree's cell of `cells` x `cells`.
---@param cells integer
---@param quads integer
---@param pause function|nil called now and then while it is made
---@return Mesh
local CORNERS = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }
local meshes, wanted = {}, {}
function TreeImages.mesh(cells, quads, pause)
    local key = cells * 4096 + quads
    if meshes[key] then return meshes[key] end
    local mesh = Mesh.Create()
    mesh:reserveVertexData(4 * cells * cells * quads)
    mesh:reserveIndexData(6 * cells * cells * quads)
    local first = 0
    for j = 0, cells - 1 do
        for i = 0, cells - 1 do
            for k = 0, quads - 1 do
                for _, c in ipairs(CORNERS) do mesh:addVertex(c[1], c[2], k, quads, 0, 0, i, j) end
                mesh:addTri(first, first + 1, first + 2)
                mesh:addTri(first, first + 2, first + 3)
                first = first + 4
            end
            if pause then pause() end
        end
    end
    meshes[key] = mesh
    return mesh
end

---Has the mesh `mesh` gives made along with the pictures.
---@param cells integer
---@param quads integer
function TreeImages.want(cells, quads)
    wanted[#wanted + 1] = { cells, quads }
end

-- Grows every kind and writes the texture of their shapes.
local function growAll(pause)
    local MOST = TreeGrowth.MOST
    local wide, kinds = 3 * MOST + 2, #TreeGrowth.KINDS
    local data = ffi.new("float[?]", wide * 2 * kinds * 4)
    local function put(x, y, a, b, c, d)
        local at = (y * wide + x) * 4
        data[at], data[at + 1], data[at + 2], data[at + 3] = a, b, c, d
    end
    for k = 1, kinds do
        local kind, tree = TreeGrowth.KINDS[k], TreeGrowth.grow(k, pause)
        local row = 2 * (k - 1)
        local breadth = 0
        for n, b in ipairs(tree.branches) do
            put(3 * n - 3, row, b.ax, b.ay, b.az, b.ra)
            put(3 * n - 2, row, b.bx, b.by, b.bz, b.rb)
        end
        for n, s in ipairs(tree.sprays) do
            put(3 * n - 3, row + 1, s.x, s.y, s.z, s.length)
            put(3 * n - 2, row + 1, s.ax, s.ay, s.az, s.leaf)
            put(3 * n - 1, row + 1, s.nx, s.ny, s.nz, s.sky)
            local x, z = s.x + s.ax * s.length, s.z + s.az * s.length
            breadth = math.max(breadth, math.sqrt(x * x + z * z) + 0.2 * s.length)
        end
        put(3 * MOST, row, tree.radius, #tree.branches, #tree.sprays, kind.middle or 0.45)
        put(3 * MOST + 1, row, math.min(breadth, tree.radius), 0, 0, 0)
        pause()
    end
    local shapes = Tex2D.Create(wide, 2 * kinds, TexFormat.RGBA32F)
    local bytes = Bytes.FromData(ffi.cast("uint8_t*", data), ffi.sizeof(data))
    shapes:setDataBytes(bytes, PixelFormat.RGBA, DataFormat.Float)
    made.shapes = shapes
end

-- A pass into the pictures.
local function picturesDesc(load)
    local desc = RenderPassDesc.Create("TreeImages")
    desc:color(0, made.look:mipView(0), load, 0, 0, 0, 0)
    desc:color(1, made.form:mipView(0), load, 0, 0, 0, 0)
    return desc
end

-- Draws the sprays' pictures.
local function drawSprays(frame)
    made.look = Tex2D.Create(WIDTH, HEIGHT, TexFormat.RGBA8)
    made.form = Tex2D.Create(WIDTH, HEIGHT, TexFormat.RGBA8)
    local shader = Cache.Shader("fullscreen_ndc", "gen/tree_spray")
    local Params = shader:blockType("Params")
    local pipeline = Pipelines.get(shader, { vertex = VertexLayout.Fullscreen })
    for k = 0, SPRAYS - 1 do
        for y = 0, SPRAY - 1, STRIP do
            local pass = Renderer:beginPass(picturesDesc(k + y == 0 and LoadOp.Clear or LoadOp.Load))
            pass:setPipeline(pipeline)
            pass:setViewport(k * SPRAY, SPRAY_ROW + y, SPRAY, STRIP)
            local p = pass:alloc(Params)
            p.place.x, p.place.y, p.place.z, p.place.w = k * SPRAY, SPRAY_ROW, SPRAY, k
            pass:drawFullscreen()
            pass:finish()
            frame()
        end
    end
    made.look:genMipmap()
    made.form:genMipmap()
end

local viewState = { depthTest = true }

-- Draws a row of the kind's (0 on) views, over larger ones (`samples`).
local function drawRow(samples, kind, row)
    local desc = RenderPassDesc.Create("TreeImages.samples")
    desc:color(0, samples.look:view(), LoadOp.Clear, 0, 0, 0, 0)
    desc:color(1, samples.form:view(), LoadOp.Clear, 0, 0, 0, 0)
    desc:depth(samples.depth:view(), LoadOp.Clear, 1)
    local shader = Cache.Shader("tree_view", "gen/tree_view")
    local Params = shader:blockType("Params")
    local mesh = TreeImages.mesh(1, QUADS)
    mesh:resourceId(Renderer)
    local pass = Renderer:beginPass(desc)
    pass:setPipeline(Pipelines.get(shader, viewState))
    pass:setInput(0, made.shapes:view(), Samplers.Point)
    pass:setInput(1, made.look:view(), Samplers.LinearMipClamp)
    pass:setInput(2, made.form:view(), Samplers.LinearMipClamp)
    for v = 0, VIEWS - 1 do
        pass:setViewport(v * FRAME * OVER, 0, FRAME * OVER, FRAME * OVER)
        local p = pass:alloc(Params)
        p.view.x, p.view.y, p.view.z = kind, v, row
        pass:drawMesh(mesh)
    end
    for k = 0, 2 do pass:clearInput(k) end
    pass:finish()

    local gather = Cache.Shader("fullscreen_ndc", "gen/tree_resolve")
    local GatherParams = gather:blockType("Params")
    pass = Renderer:beginPass(picturesDesc(LoadOp.Load))
    pass:setPipeline(Pipelines.get(gather, { vertex = VertexLayout.Fullscreen }))
    pass:setInput(0, samples.look:view(), Samplers.Point)
    pass:setInput(1, samples.form:view(), Samplers.Point)
    local x = (kind % 4) * VIEWS * FRAME
    local y = (math.floor(kind / 4) * VIEWS + row) * FRAME
    pass:setViewport(x, y, VIEWS * FRAME, FRAME)
    local p = pass:alloc(GatherParams)
    p.origin.x, p.origin.y = x, y
    pass:drawFullscreen()
    pass:clearInput(0)
    pass:clearInput(1)
    pass:finish()
end

-- All of it, `pause`d now and then while trees grow and `frame` after what a frame draws.
local function makeAll(pause, frame)
    growAll(pause)
    for _, w in ipairs(wanted) do TreeImages.mesh(w[1], w[2], pause) end
    frame()
    drawSprays(frame)
    frame()
    local samples = {
        look = Tex2D.Create(VIEWS * FRAME * OVER, FRAME * OVER, TexFormat.RGBA8),
        form = Tex2D.Create(VIEWS * FRAME * OVER, FRAME * OVER, TexFormat.RGBA8),
        depth = Tex2D.Create(VIEWS * FRAME * OVER, FRAME * OVER, TexFormat.Depth32F),
    }
    local drawn = 0
    for kind = 0, #TreeGrowth.KINDS - 1 do
        for row = 0, VIEWS - 1 do
            drawRow(samples, kind, row)
            drawn = drawn + 1
            if drawn % ROWS == 0 then frame() end
        end
    end
    made.look:genMipmap()
    made.form:genMipmap()
    made.ready = true
end

---Whether the trees can be drawn.
---@return boolean
function TreeImages.ready()
    return made.ready == true
end

---Makes some more of them, outside any pass.
function TreeImages.step()
    if made.ready then return end
    started = os.clock()
    work = work or coroutine.create(makeAll)
    local ok, err = coroutine.resume(work, function()
        if os.clock() - started > GROW_TIME then coroutine.yield() end
    end, coroutine.yield)
    if not ok then error("TreeImages: " .. tostring(err)) end
end

---Makes all that is left of them now (tests).
function TreeImages.finish()
    while not made.ready do TreeImages.step() end
end

---The kinds' branches and sprays (include/tree_quads).
---@return Tex2D
function TreeImages.shapes() return made.shapes end

---Their pictures (include/tree_images): how they look, and their form.
---@return Tex2D look, Tex2D form
function TreeImages.pictures() return made.look, made.form end

return TreeImages
