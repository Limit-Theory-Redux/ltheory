---@param u0 number
---@param v0 number
---@param u1 number
---@param v1 number
---@return Mesh
local function Billboard(u0, v0, u1, v1)
    local self = Mesh.Create()
    self:addVertex(0, 0, 0, 0, 0, 0, u0, v0)
    self:addVertex(0, 0, 0, 0, 0, 0, u1, v0)
    self:addVertex(0, 0, 0, 0, 0, 0, u1, v1)
    self:addVertex(0, 0, 0, 0, 0, 0, u0, v1)
    self:addQuad(0, 3, 2, 1)
    return self
end

-- Sphere from tessellated icosahedron
-- n = number of tessellation passes; default is 1
-- NOTE : Mesh size is exponential in n; should never need more than 5 or 6!
---@param n integer|nil
---@param radius number|nil
---@return Mesh
local function IcoSphere(n, radius)
    radius = radius or 1.0
    local p = (1.0 + sqrt(5)) / 2.0
    local self = PolyMesh()
        :addVertex(0, p, 1):addVertex(0, p, -1):addVertex(0, -p, 1):addVertex(0, -p, -1)
        :addVertex(-1, 0, -p):addVertex(1, 0, -p):addVertex(-1, 0, p):addVertex(1, 0, p)
        :addVertex(-p, 1, 0):addVertex(p, 1, 0):addVertex(-p, -1, 0):addVertex(p, -1, 0)
        :addTri(1, 0, 9):addTri(1, 9, 5):addTri(1, 5, 4):addTri(1, 4, 8):addTri(1, 8, 0)
        :addTri(7, 6, 2):addTri(11, 7, 2):addTri(3, 11, 2):addTri(10, 3, 2):addTri(6, 10, 2)
        :addTri(9, 0, 7):addTri(9, 7, 11):addTri(5, 9, 11):addTri(5, 11, 3):addTri(5, 3, 4)
        :addTri(4, 3, 10):addTri(4, 10, 8):addTri(8, 10, 6):addTri(0, 8, 6):addTri(0, 6, 7)

    for _ = 1, n or 1 do self:tessellate() end
    self:spherize()
    self:scale(radius, radius, radius)
    local mesh = self:getMesh()
    mesh:computeNormals()
    return mesh
end

--- A watertight, strictly convex solid cylinder enclosing a planetary ring's
--- volumetric slab (`radius = outerRadius`, `y in [-thickness/2, +thickness/2]`).
--- Rendered with `CullFace.Front` by `material/planetring.glsl`, which raymarches
--- the continuous 3D annular density field inside (skipping the inner hole and
--- clipping against opaque scene depth). Every camera ray — outside, edge-on, or
--- flying inside the ring — executes the fragment shader at most once.
---@param innerRadius number|nil
---@param outerRadius number|nil
---@param segments integer|nil
---@param _layers integer|nil unused (kept for API compatibility)
---@param thickness number|nil full height of the bounding slab (defaults to 0.36 * ring width)
---@return Mesh
local function Ring(innerRadius, outerRadius, segments, _layers, thickness)
    innerRadius = innerRadius or 1.0
    outerRadius = outerRadius or 2.0
    segments = math.max(16, math.floor(segments or 96))
    local width = math.max(outerRadius - innerRadius, 0.1)
    thickness = (thickness and thickness > 0) and thickness or (width * 0.36)
    local halfH = thickness * 0.5
    -- Slight radial padding so polygonal chord edges never clip outerRadius
    local pad = 1.0 / math.cos(math.pi / segments)
    local rBound = outerRadius * pad * 1.005

    local mesh = Mesh.Create()

    -- Cap centers (indices 0 = top center, 1 = bottom center)
    mesh:addVertex(0,  halfH, 0,  0,  1, 0,  0.5, 0.5)
    mesh:addVertex(0, -halfH, 0,  0, -1, 0,  0.5, 0.5)

    -- Rim rings: top rim [2 .. 2+segments], bottom rim [3+segments .. 3+2*segments]
    local topBase = 2
    local botBase = 2 + (segments + 1)
    for i = 0, segments do
        local a = (i / segments) * math.pi * 2.0
        local c, s = math.cos(a), math.sin(a)
        local u = i / segments
        mesh:addVertex(c * rBound,  halfH, s * rBound,  c, 0, s,  u, 1.0)
    end
    for i = 0, segments do
        local a = (i / segments) * math.pi * 2.0
        local c, s = math.cos(a), math.sin(a)
        local u = i / segments
        mesh:addVertex(c * rBound, -halfH, s * rBound,  c, 0, s,  u, 0.0)
    end

    -- Outward-facing CCW triangles (CullFace.Front renders back faces cleanly)
    for i = 0, segments - 1 do
        local t0, t1 = topBase + i, topBase + i + 1
        local b0, b1 = botBase + i, botBase + i + 1
        -- Top cap (+Y outward)
        mesh:addTri(0, t1, t0)
        -- Bottom cap (-Y outward)
        mesh:addTri(1, b0, b1)
        -- Outer cylindrical wall (+radial outward)
        mesh:addTri(b0, t0, t1)
        mesh:addTri(b0, t1, b1)
    end

    return mesh
end

---A box from -1 to 1 on every axis: eight corners, six faces (wound outwards),
---no normals or uvs (a volume's bounds, e.g. EnginePlumeSystem's volumetric plumes).
---@return Mesh
local function Cube()
    local self = Mesh.Create()
    for i = 0, 7 do
        self:addVertex(
            i % 2 == 0 and -1 or 1,
            math.floor(i / 2) % 2 == 0 and -1 or 1,
            i < 4 and -1 or 1,
            0, 0, 0, 0, 0)
    end
    self:addQuad(0, 2, 3, 1) -- z -1
    self:addQuad(4, 5, 7, 6) -- z 1
    self:addQuad(0, 1, 5, 4) -- y -1
    self:addQuad(2, 6, 7, 3) -- y 1
    self:addQuad(0, 4, 6, 2) -- x -1
    self:addQuad(1, 3, 7, 5) -- x 1
    return self
end

return {
    Billboard = Billboard,
    Cube = Cube,
    IcoSphere = IcoSphere,
    Ring = Ring
}
