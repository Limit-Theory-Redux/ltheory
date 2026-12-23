--- A hologram for the HUD: meshes drawn into a texture of their own, as see-
--- through light (glowing where the surface is seen edge-on, with its feature
--- edges as lines), with a soft glow and scan lines. Show the texture with
--- `Gui:image`: it holds light over transparency, so it adds to what is behind
--- it.
---
---   local holo = Hologram.Create()
---   -- every frame, outside any render pass (a UI component's `render` is):
---   if holo:draw(meshes, sizeInPixels, { view = "side", rim = ..., fill = ... }) then
---       Gui:image(holo:texture())
---   end
---
--- Views (`view.view`): "side" looks at a ship along the axis its wings span
--- (the wider of x and y), a little from its top, its nose (-z) up; "quarter"
--- looks at a station from the front right, a little from above, its top (+y)
--- up. `view.rotation` turns the meshes about their
--- middle first (a ship leaning into a turn, or a target as it lies relative
--- to you): a 3x3 rotation, row-major, from the meshes' frame to the view's.
---
--- What a mesh needs for this (its middle, its reach and its feature edges)
--- is worked out the first time it is drawn and kept with the mesh.
local ffi = require("ffi")
local Cache = require("Render.Cache")
local Pipelines = require("Render.Pipelines")

---@class (exact) Hologram
---@field __index Hologram
---@field Create fun(): Hologram
local Hologram = {}
Hologram.__index = Hologram

local DEG = math.pi / 180
local FOV = 30 * DEG                              -- the camera's field of view
local SIDE_ELEVATION = 9 * DEG                    -- "side": how far above the ship's side
local QUARTER = { yaw = -32 * DEG, pitch = 14 * DEG } -- "quarter": from where round the station
local ZOOM = { side = 1.08, quarter = 0.98 }      -- room round the farthest point (1 = touching)
local DEFAULT_EDGE_ANGLE = 30                     -- degrees between faces that makes an edge a line

-- The pipelines' state: everything adds up, front and back, without depth.
-- Built on first use: this module loads before the engine's enums are needed.
---@type { faces: PipelineState, edges: PipelineState, post: PipelineState }|nil
local states

local function pipelineStates()
    if not states then
        states = {
            faces = { blend = BlendMode.Additive, cull = CullFace.None, depthTest = false, depthWrite = false },
            edges = {
                blend = BlendMode.Additive, cull = CullFace.None, depthTest = false, depthWrite = false,
                topology = Topology.Lines,
            },
            post = { vertex = VertexLayout.Fullscreen, depthTest = false, depthWrite = false },
        }
    end
    return states
end

-- MODELS: what a hologram needs to know about a list of meshes

-- By first mesh, then by edge angle.
---@type table<Mesh, table<number, HologramModel|false>>
local models = {}
setmetatable(models, { __mode = "k" })

--- The middle, reach and feature edges of `meshes` (a list of `Mesh`).
--- Points closer than a tenth of a millimetre are one point, so the faces on
--- either side of a seam meet. An edge is a line where its two faces meet at
--- more than `edgeAngle` degrees, or where it has only one face.
---@class (exact) HologramModel
---@field meshes Mesh[]
---@field edges Mesh|nil
---@field centre number[]
---@field reach number
---@field lateral "x"|"y"

---@param meshes Mesh[]
---@param edgeAngle number
---@return HologramModel|nil model its meshes, edges, centre, reach and lateral axis
local function analyse(meshes, edgeAngle)
    local cosLimit = math.cos(edgeAngle * DEG)
    ---@type table<string, integer>
    local weld = {}
    ---@type number[]
    local px = {}
    ---@type number[]
    local py = {}
    ---@type number[]
    local pz = {}
    local points = 0
    ---@type number[]
    local fnx = {}
    ---@type number[]
    local fny = {}
    ---@type number[]
    local fnz = {}
    local faces = 0
    ---@type table<integer, integer|false>
    local edgeFace = {}
    ---@type integer[]
    local lines = {}
    local area, ax, ay, az = 0, 0, 0, 0
    local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }

    ---@param a integer
    ---@param b integer
    local function addLine(a, b)
        lines[#lines + 1] = a
        lines[#lines + 1] = b
    end

    for _, mesh in ipairs(meshes) do
        local count = mesh:getVertexCount()
        local welded = ffi.new("int32_t[?]", math.max(1, count))
        mesh:lockVertexData(function(v, n)
            for i = 0, tonumber(n) - 1 do
                local vert = v[i]
                local x = tonumber(vert.px) or 0
                local y = tonumber(vert.py) or 0
                local z = tonumber(vert.pz) or 0
                local key = string.format("%d,%d,%d", math.floor(x * 1e4 + 0.5), math.floor(y * 1e4 + 0.5),
                    math.floor(z * 1e4 + 0.5))
                local id = weld[key]
                if not id then
                    points = points + 1
                    id = points
                    weld[key] = id
                    px[id], py[id], pz[id] = x, y, z
                    lo[1], lo[2], lo[3] = math.min(lo[1], x), math.min(lo[2], y), math.min(lo[3], z)
                    hi[1], hi[2], hi[3] = math.max(hi[1], x), math.max(hi[2], y), math.max(hi[3], z)
                end
                welded[i] = id
            end
        end)

        mesh:lockIndexData(function(index, n)
            for t = 0, tonumber(n) - 3, 3 do
                local i0 = math.floor(tonumber(index[t]) or 0)
                local i1 = math.floor(tonumber(index[t + 1]) or 0)
                local i2 = math.floor(tonumber(index[t + 2]) or 0)
                local a, b, c = math.floor(tonumber(welded[i0]) or 0), math.floor(tonumber(welded[i1]) or 0), math.floor(tonumber(welded[i2]) or 0)
                if a ~= b and b ~= c and a ~= c then
                    local ux, uy, uz = px[b] - px[a], py[b] - py[a], pz[b] - pz[a]
                    local vx, vy, vz = px[c] - px[a], py[c] - py[a], pz[c] - pz[a]
                    local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
                    local len = math.sqrt(nx * nx + ny * ny + nz * nz)
                    if len > 1e-12 then
                        faces = faces + 1
                        fnx[faces], fny[faces], fnz[faces] = nx / len, ny / len, nz / len
                        local w = len / 2
                        area = area + w
                        ax = ax + w * (px[a] + px[b] + px[c]) / 3
                        ay = ay + w * (py[a] + py[b] + py[c]) / 3
                        az = az + w * (pz[a] + pz[b] + pz[c]) / 3
                        for e = 1, 3 do
                            ---@type integer
                            local p
                            ---@type integer
                            local q
                            if e == 1 then p, q = a, b elseif e == 2 then p, q = b, c else p, q = c, a end
                            if p > q then local tmp = p; p = q; q = tmp end
                            local key = p * 4294967296 + q
                            local other = edgeFace[key]
                            if other == nil then
                                edgeFace[key] = faces
                            elseif other then
                                local d = fnx[other] * fnx[faces] + fny[other] * fny[faces] + fnz[other] * fnz[faces]
                                if d < cosLimit then addLine(p, q) end
                                edgeFace[key] = false
                            end
                        end
                    end
                end
            end
        end)
    end
    if faces == 0 then return nil end

    for key, face in pairs(edgeFace) do -- edges with one face: the outline of an open surface
        if face then
            local q = key % 4294967296
            addLine(math.floor((key - q) / 4294967296), q)
        end
    end

    -- The edges as a line mesh, with only the points they use.
    local edges = Mesh.Create()
    ---@type table<integer, integer>
    local used = {}
    local next = 0
    for i = 1, #lines do
        local id = lines[i]
        local at = used[id]
        if not at then
            at = next
            used[id] = at
            next = next + 1
            edges:addVertex(px[id], py[id], pz[id], 0, 0, 0, 0, 0)
        end
        edges:addIndex(at)
    end

    -- The middle: where the surface's area is centred (its visual mass).
    local cx, cy, cz = ax / area, ay / area, az / area
    local reach = 0
    for i = 1, points do
        local dx, dy, dz = px[i] - cx, py[i] - cy, pz[i] - cz
        reach = math.max(reach, dx * dx + dy * dy + dz * dz)
    end

    return {
        meshes = meshes,
        edges = #lines > 0 and edges or nil,
        centre = { cx, cy, cz },
        reach = math.sqrt(reach),
        -- The axis its wings span (the wider one across it): a side view looks
        -- along it. Generated ships differ in which one it is.
        lateral = hi[2] - lo[2] > hi[1] - lo[1] and "y" or "x",
    }
end

--- The model of `meshes` for an edge angle, worked out once.
---@param meshes Mesh[]
---@param edgeAngle number
---@return HologramModel|nil
local function modelOf(meshes, edgeAngle)
    local first = meshes[1]
    if not first then return nil end
    local byAngle = models[first]
    if not byAngle then
        byAngle = {}
        models[first] = byAngle
    end
    local model = byAngle[edgeAngle]
    if model == nil then
        local t0 = TimeStamp.Now()
        model = analyse(meshes, edgeAngle) or false
        if model then
            Log.Debug("Hologram: %d edges of %d mesh(es) in %.0f ms", model.edges and model.edges:getIndexCount() / 2 or 0,
                #meshes, t0:getElapsed() * 1000)
        end
        byAngle[edgeAngle] = model
    end
    return model or nil
end

-- VIEW: the camera round the model, as matrices

---@param x number
---@param y number
---@param z number
---@return number, number, number
local function normalize(x, y, z)
    local len = math.sqrt(x * x + y * y + z * z)
    if len < 1e-12 then return 0, 0, 0 end
    return x / len, y / len, z / len
end

---@param ax number
---@param ay number
---@param az number
---@param bx number
---@param by number
---@param bz number
---@return number, number, number
local function cross(ax, ay, az, bx, by, bz)
    return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
end

local IDENTITY = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }

--- The matrices of a view of `model`: the clip-space transform (16 numbers,
--- column-major) and the camera in the meshes' frame.
---@param model HologramModel
---@param view HologramView
---@return number[], number, number, number
local function viewOf(model, view)
    local c, reach = model.centre, model.reach
    local R = view.rotation or IDENTITY
    local kind = view.view == "quarter" and "quarter" or "side"
    local dist = reach / math.sin(FOV / 2) * ZOOM[kind]

    -- Where the camera is (relative to the middle) and which way is up, in
    -- the meshes' frame (-z is a ship's nose). "side": out along the wings'
    -- axis on the -x (or -y) side, a little toward the other axis across
    -- (its top), the nose up.
    ---@type number, number, number, number, number, number
    local dx, dy, dz, ux, uy, uz
    if kind == "side" then
        local ce, se = math.cos(SIDE_ELEVATION), math.sin(SIDE_ELEVATION)
        if model.lateral == "y" then
            dx, dy, dz = se, -ce, 0
        else
            dx, dy, dz = -ce, se, 0
        end
        ux, uy, uz = 0, 0, -1
    else
        local cp = math.cos(QUARTER.pitch)
        dx, dy, dz = math.sin(QUARTER.yaw) * cp, math.sin(QUARTER.pitch), math.cos(QUARTER.yaw) * cp
        ux, uy, uz = 0, 1, 0
    end

    -- Look at the middle: the view's rows s (right), u (up), -f (back).
    local fx, fy, fz = -dx, -dy, -dz
    local sx, sy, sz = normalize(cross(fx, fy, fz, ux, uy, uz))
    local tx, ty, tz = cross(sx, sy, sz, fx, fy, fz)

    -- The meshes turn about the middle (p' = c + R (p - c)) and the camera
    -- sits `dist` away from it along d, so a point's view position is
    -- V R (p - c) + (0, 0, -dist): each row is a row of V R, with the
    -- translation that puts the middle `dist` ahead of the camera.
    ---@param ax number
    ---@param ay number
    ---@param az number
    ---@return number, number, number, number
    local function row(ax, ay, az)
        local r1 = ax * R[1] + ay * R[4] + az * R[7]
        local r2 = ax * R[2] + ay * R[5] + az * R[8]
        local r3 = ax * R[3] + ay * R[6] + az * R[9]
        return r1, r2, r3, -(r1 * c[1] + r2 * c[2] + r3 * c[3])
    end
    local s1, s2, s3, s4 = row(sx, sy, sz)
    local t1, t2, t3, t4 = row(tx, ty, tz)
    local b1, b2, b3, b4 = row(-fx, -fy, -fz)
    b4 = b4 - dist

    local f = 1 / math.tan(FOV / 2)
    -- clip x = f * (s . p), y = f * (t . p), w = -(b . p); z unused
    local m = {
        f * s1, f * t1, 0, -b1,
        f * s2, f * t2, 0, -b2,
        f * s3, f * t3, 0, -b3,
        f * s4, f * t4, 0, -b4,
    }

    -- The camera in the meshes' frame: c + R^T (dist * d)
    local ex = c[1] + dist * (R[1] * dx + R[4] * dy + R[7] * dz)
    local ey = c[2] + dist * (R[2] * dx + R[5] * dy + R[8] * dz)
    local ez = c[3] + dist * (R[3] * dx + R[6] * dy + R[9] * dz)
    return m, ex, ey, ez
end

-- THE HOLOGRAM

---@class (exact) HologramView
---@field view "side"|"quarter"|nil how it's seen (default "side")
---@field rotation number[]|nil 3x3, row-major: turns the meshes about their middle first
---@field rim number[] the edge-on and line colour, { r, g, b }
---@field fill number[] the face-on colour, { r, g, b }
---@field faceGain number|nil how bright the faces are (default 1)
---@field edgeGain number|nil how bright the edge lines are (default 1)
---@field edgeAngle number|nil degrees between faces that make a line (default 30)
---@field flash number|nil a hit's flash, 0 to 1
---@field burst number|nil a hit's disturbance (bands slipping), 0 to 1
---@field brightness number|nil all of it, times this (default 1)
---@field time number|nil seconds, for the scan lines' grain and the burst
---@field pixelScale number|nil texture pixels per HUD pixel (glow and scan line sizes; default 1)

---@class (exact) Hologram
---@field size integer the texture's side, in pixels
---@field scene Tex2D
---@field out Tex2D
---@field sceneDesc RenderPassDesc
---@field outDesc RenderPassDesc
---@field matrix number[]|nil
local HologramObject = {}
HologramObject.__index = HologramObject

---@return Hologram
function Hologram.Create()
    return setmetatable({ size = 0 }, HologramObject)
end

--- Its textures, `size` pixels square, made again when the size changes.
---@param size number
function HologramObject:resize(size)
    size = math.min(8192, math.max(8, math.floor(size + 0.5)))
    if size == self.size then return end
    self.size = size
    self.scene = Tex2D.Create(size, size, TexFormat.RGBA16F)
    self.out = Tex2D.Create(size, size, TexFormat.RGBA8)
    self.sceneDesc = RenderPassDesc.Create("Hologram.scene")
    self.sceneDesc:color(0, self.scene:view(), LoadOp.Clear, 0, 0, 0, 0)
    self.outDesc = RenderPassDesc.Create("Hologram.post")
    self.outDesc:color(0, self.out:view(), LoadOp.Clear, 0, 0, 0, 0)
end

--- The texture the last `draw` drew into.
---@return Tex2D
function HologramObject:texture()
    return self.out
end

--- Where a point of the meshes is on the hologram, as fractions of its
--- texture from the top left, as last drawn; nil before the first draw.
---@param x number
---@param y number
---@param z number
---@return number|nil u
---@return number|nil v
function HologramObject:project(x, y, z)
    local m = self.matrix
    if not m then return nil end
    local cx = m[1] * x + m[5] * y + m[9] * z + m[13]
    local cy = m[2] * x + m[6] * y + m[10] * z + m[14]
    local w = m[4] * x + m[8] * y + m[12] * z + m[16]
    if w <= 1e-9 then return nil end
    return 0.5 + 0.5 * cx / w, 0.5 - 0.5 * cy / w
end

---@class (exact) HologramShaderParams
---@field holoMvp table<integer, number>
---@field eyeFlash { x: number, y: number, z: number, w: number }
---@field rim { x: number, y: number, z: number, w: number }
---@field fill { x: number, y: number, z: number, w: number }

---@class (exact) HologramPostParams
---@field postSize { x: number, y: number, z: number, w: number }
---@field postLook { x: number, y: number, z: number, w: number }

---@type ShaderBlockType<HologramShaderParams>|nil
local paramsType
---@type ShaderBlockType<HologramPostParams>|nil
local postParamsType

---@param shader Shader
---@param post Shader
local function ensureBlockTypes(shader, post)
    paramsType = paramsType or shader:blockType("Params")
    postParamsType = postParamsType or post:blockType("Params")
end

---@param v { x: number, y: number, z: number, w: number }|ffi.cdata*
---@param x number
---@param y number
---@param z number
---@param w number
local function setVec4(v, x, y, z, w)
    v.x, v.y, v.z, v.w = x, y, z, w
end

--- Draws `meshes` into the hologram's texture, `size` pixels square, as
--- `view` says. Records two render passes, so it must not be called while a
--- pass is open. Returns false (and draws nothing) when the meshes have no
--- faces.
---@param meshes Mesh[]
---@param size number
---@param view HologramView
---@return boolean
function HologramObject:draw(meshes, size, view)
    local model = modelOf(meshes, view.edgeAngle or DEFAULT_EDGE_ANGLE)
    if not model then return false end
    local dpi = (Window and Window.scaleFactor) and math.max(1, Window:scaleFactor()) or 1
    self:resize(size * dpi)

    local st = pipelineStates()
    local shader = Cache.Shader("hologram", "ui/hologram")
    local post = Cache.Shader("fullscreen_ndc", "ui/hologram_post")
    ensureBlockTypes(shader, post)
    ---@cast paramsType -nil
    ---@cast postParamsType -nil

    local m, ex, ey, ez = viewOf(model, view)
    self.matrix = m
    local rim, fill = view.rim, view.fill
    local flash = view.flash or 0

    local pass = Renderer:beginPass(self.sceneDesc)
    pass:setPipeline(Pipelines.get(shader, st.faces))
    for _, mesh in ipairs(model.meshes) do
        local p = pass:alloc(paramsType)
        for i = 1, 16 do p.holoMvp[i - 1] = m[i] end
        setVec4(p.eyeFlash, ex, ey, ez, flash)
        setVec4(p.rim, rim[1], rim[2], rim[3], 0)
        setVec4(p.fill, fill[1], fill[2], fill[3], view.faceGain or 1)
        pass:drawMesh(mesh)
    end
    if model.edges then
        pass:setPipeline(Pipelines.get(shader, st.edges))
        local p = pass:alloc(paramsType)
        for i = 1, 16 do p.holoMvp[i - 1] = m[i] end
        setVec4(p.eyeFlash, ex, ey, ez, flash)
        setVec4(p.rim, rim[1], rim[2], rim[3], 1)
        setVec4(p.fill, fill[1], fill[2], fill[3], view.edgeGain or 1)
        pass:drawMesh(model.edges)
    end
    pass:finish()

    local glow = Renderer:beginPass(self.outDesc)
    glow:setPipeline(Pipelines.get(post, st.post))
    glow:setInputs(self.scene:view(), Samplers.LinearClamp)
    local q = glow:alloc(postParamsType)
    setVec4(q.postSize, self.size, self.size, (view.pixelScale or 1) * dpi, view.time or 0)
    setVec4(q.postLook, view.burst or 0, flash * 0.6, view.brightness or 1, 0)
    glow:drawFullscreen()
    glow:finish()
    return true
end

return Hologram
