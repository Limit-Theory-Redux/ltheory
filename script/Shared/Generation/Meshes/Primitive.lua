local function Billboard(u0, v0, u1, v1)
    local self = Mesh.Create()
    self:addVertex(0, 0, 0, 0, 0, 0, u0, v0)
    self:addVertex(0, 0, 0, 0, 0, 0, u1, v0)
    self:addVertex(0, 0, 0, 0, 0, 0, u1, v1)
    self:addVertex(0, 0, 0, 0, 0, 0, u0, v1)
    self:addQuad(0, 3, 2, 1)
    return self
end

---A box from -1 to 1 on every axis: eight corners, six faces (wound outwards), no normals or uvs
---(a volume's bounds, `EngineExhaustSystem`'s plumes).
local function Cube()
    local self = Mesh.Create()
    for i = 0, 7 do
        self:addVertex(i % 2 == 0 and -1 or 1, math.floor(i / 2) % 2 == 0 and -1 or 1, i < 4 and -1 or 1, 0, 0, 0, 0, 0)
    end
    self:addQuad(0, 2, 3, 1) -- z -1
    self:addQuad(4, 5, 7, 6) -- z 1
    self:addQuad(0, 1, 5, 4) -- y -1
    self:addQuad(2, 6, 7, 3) -- y 1
    self:addQuad(0, 4, 6, 2) -- x -1
    self:addQuad(1, 3, 7, 5) -- x 1
    return self
end

---The unit icosphere as a PolyMesh, tessellated `n` times.
local function IcoSphereMesh(n)
    local p = (1.0 + sqrt(5)) / 2.0
    local self = PolyMesh()
        :addVertex(0, p, 1):addVertex(0, p, -1):addVertex(0, -p, 1):addVertex(0, -p, -1)
        :addVertex(-1, 0, -p):addVertex(1, 0, -p):addVertex(-1, 0, p):addVertex(1, 0, p)
        :addVertex(-p, 1, 0):addVertex(p, 1, 0):addVertex(-p, -1, 0):addVertex(p, -1, 0)
        :addTri(1, 0, 9):addTri(1, 9, 5):addTri(1, 5, 4):addTri(1, 4, 8):addTri(1, 8, 0)
        :addTri(7, 6, 2):addTri(11, 7, 2):addTri(3, 11, 2):addTri(10, 3, 2):addTri(6, 10, 2)
        :addTri(9, 0, 7):addTri(9, 7, 11):addTri(5, 9, 11):addTri(5, 11, 3):addTri(5, 3, 4)
        :addTri(4, 3, 10):addTri(4, 10, 8):addTri(8, 10, 6):addTri(0, 8, 6):addTri(0, 6, 7)

    for i = 1, n or 1 do self:tessellate() end
    return self:spherize()
end

-- Sphere from tessellated icosahedron
-- n = number of tessellation passes; default is 1
-- NOTE : Mesh size is exponential in n; should never need more than 5 or 6!
local function IcoSphere(n, radius)
    radius = radius or 1.0
    local self = IcoSphereMesh(n)
    self:scale(radius, radius, radius)
    local mesh = self:getMesh()
    mesh:computeNormals()
    return mesh
end

-- A sphere stretched and pushed in and out by a few broad bumps: a small body its gravity never
-- rounded. The same seed gives the same shape; `lumpy` (0..1) is how far from round it is. Its
-- largest radius is 1.
---@param n integer tessellation passes (as IcoSphere's)
---@param seed integer
---@param lumpy number
---@return Mesh
local function LumpySphere(n, seed, lumpy)
    local rng = RNG.Create(seed)
    -- Its axes: longest along x, as a captured rock's often is.
    local ay, az = 1 - lumpy * rng:getUniformRange(0.4, 1.2), 1 - lumpy * rng:getUniformRange(0.8, 1.6)
    local bumps = {}
    for i = 1, 9 do
        local x, y, z = rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1)
        local l = math.max(1e-3, sqrt(x * x + y * y + z * z))
        bumps[i] = {
            x / l, y / l, z / l,
            rng:getUniformRange(-1, 1) * (i <= 3 and 0.6 or 0.3), -- its height (a dent below 0)
            rng:getUniformRange(3, 9),                             -- its sharpness
        }
    end
    local poly = IcoSphereMesh(n)
    local maxR = 0
    for i = 1, poly:getVertexCount() do
        local v = poly:getVertex(i - 1)
        local r = 1
        for _, b in ipairs(bumps) do
            r = r + lumpy * b[4] * math.exp(-b[5] * (1 - (v.x * b[1] + v.y * b[2] + v.z * b[3])))
        end
        v.x, v.y, v.z = v.x * r, v.y * r * ay, v.z * r * az
        maxR = math.max(maxR, sqrt(v.x * v.x + v.y * v.y + v.z * v.z))
    end
    poly:scale(1 / maxR, 1 / maxR, 1 / maxR)
    local mesh = poly:getMesh()
    mesh:computeNormals()
    return mesh
end

---@return Mesh
local function Ring(innerRadius, outerRadius, segments)
    innerRadius = innerRadius or 1.0
    outerRadius = outerRadius or 2.0
    segments = segments or 64

    local self = PolyMesh()

    -- Generate vertices
    for i = 0, segments do
        local a = i / segments * math.pi * 2
        local c, s = math.cos(a), math.sin(a)
        local u = i / segments

        -- Outer
        self:addVertex(c * outerRadius, 0, s * outerRadius, 0, 1, 0, u, 0.0)
        -- Inner
        self:addVertex(c * innerRadius, 0, s * innerRadius, 0, 1, 0, u, 1.0)
    end

    -- Generate quads
    for i = 1, segments do
        local base = (i - 1) * 2
        local next = i * 2
        self:addQuad(base, base + 1, next + 1, next)
    end

    local mesh = self:getMesh()
    mesh:computeNormals()
    return mesh
end

return {
    Billboard = Billboard,
    Cube = Cube,
    IcoSphere = IcoSphere,
    LumpySphere = LumpySphere,
    Ring = Ring
}
