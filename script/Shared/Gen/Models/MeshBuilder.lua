--- Hard-surface procedural 3D mesh builder for placeholder game models.
---
--- Builds crisp faceted sci-fi geometry directly into engine `Mesh` objects
--- with explicit per-face outward normals (preserved even if a caller invokes
--- `mesh:computeNormals()`) and baked procedural ambient occlusion in `uv.x`
--- (which `res/shader/fragment/material/metal.glsl` multiplies albedo by:
--- `c *= uv.x`, so every vertex stays properly lit and never turns black).
---
--- Coordinate convention (right-handed, matching RigidBody::get_to_world_matrix
--- and Quat::get_forward = -Z):
---   -Z = forward (bow / barrel tip)
---   +Z = aft (stern / engines)
---   +Y = up (dorsal)
---   +X = right (starboard)
---@class (exact) MeshBuilderBoxOpts
---@field foreScaleX? number
---@field foreScaleY? number
---@field foreScale? number
---@field aftScaleX? number
---@field aftScaleY? number
---@field aftScale? number
---@field yaw? number
---@field pitch? number
---@field roll? number
---@field ao? number
---@field mirror? boolean

---@class (exact) MeshBuilderBevelOpts
---@field foreScale? number
---@field aftScale? number
---@field yaw? number
---@field pitch? number
---@field roll? number
---@field ao? number
---@field mirror? boolean

---@class (exact) MeshBuilderWedgeOpts
---@field tipScale? number
---@field yaw? number
---@field pitch? number
---@field roll? number
---@field ao? number
---@field mirror? boolean

---@class (exact) MeshBuilderPrismOpts
---@field radius? number
---@field radiusA? number
---@field radiusB? number
---@field rxA? number
---@field ryA? number
---@field rxB? number
---@field ryB? number
---@field sides? number
---@field axis? "x"|"y"|"z"
---@field ao? number
---@field capA? boolean
---@field capB? boolean
---@field phase? number
---@field yaw? number
---@field pitch? number
---@field roll? number
---@field mirror? boolean
---@field smooth? boolean

---@class (exact) MeshBuilderLoftStation
---@field z number
---@field x? number
---@field y? number
---@field beam? number
---@field height? number
---@field xOff? number
---@field yOff? number
---@field topW? number
---@field botW? number
---@field chineY? number
---@field chineBotY? number
---@field ao? number

---@class (exact) MeshBuilderLoftOpts
---@field ao? number
---@field closeFore? boolean
---@field closeAft? boolean
---@field axis? "x"|"z"
---@field panelUV? boolean
---@field mirror? boolean

---@class (exact) MeshBuilderWingSpec
---@field rootX? number
---@field rootY? number
---@field rootZ? number
---@field span? number
---@field rootChord? number
---@field tipChord? number
---@field rootThick? number
---@field tipThick? number
---@field sweepZ? number
---@field dihedralY? number
---@field side? number
---@field ao? number
---@field mirror? boolean

---@class (exact) MeshBuilderStrutOpts
---@field sides? number
---@field ao? number
---@field mirror? boolean
---@field phase? number
---@field caps? boolean

---@class (exact) MeshBuilderTorusOpts
---@field minorRy? number
---@field ringSegs? number
---@field tubeSegs? number
---@field axis? "y"|"z"
---@field arcStart? number
---@field arcEnd? number
---@field ao? number
---@field tubePhase? number
---@field mirror? boolean
---@field smooth? boolean

---@class (exact) MeshBuilderEngineBellOpts
---@field sides? number
---@field ao? number
---@field mirror? boolean

---@class (exact) MeshBuilderDishOpts
---@field sides? number
---@field axis? "x"|"y"|"z"
---@field ao? number
---@field mirror? boolean

---@class (exact) MeshBuilderHullRibsOpts
---@field axis? "x"|"y"|"z"
---@field ribThick? number
---@field ao? number
---@field mirror? boolean

---@class (exact) MeshBuilderVentGrilleOpts
---@field ao? number
---@field mirror? boolean

---@class (exact) MeshBuilderSensorMastOpts
---@field ao? number
---@field mirror? boolean
---@field crossbar? boolean

---@class (exact) MeshBuilder
---@field __index MeshBuilder
---@field mesh Mesh
---@field mirrorX boolean
---@field autoBeaconPhase boolean
---@field _beaconIdx integer
---@field _curUvY number|nil
---@field _curUvYMirror number|nil
---@field track MeshPartTrack|nil the part being added (`trackParts`)
---@field parts MeshPart[]|nil the parts added since `trackParts`
---@field new fun(mesh?: Mesh|nil): MeshBuilder
---@field newBeacon fun(mesh?: Mesh|nil): MeshBuilder
---@field metalMaterial fun(paintColor?: number[]|nil, paintAttrib?: number[]|nil, texSet?: string|nil, shipReflectance?: number|nil, materialType?: MaterialType|nil): MaterialInstance
---@field trimMaterial fun(texSet?: string|nil, tintColor?: number[]|nil): MaterialInstance
---@field shipTrim fun(texSet?: string|nil, materialType?: MaterialType|nil, dims?: { length: number, beam: number, height?: number }|nil): MaterialInstance
---@field emissiveMaterial fun(r: number, g: number, b: number, intensity?: number|nil, materialType?: MaterialType|nil): MaterialInstance
---@field beaconMaterial fun(r: number, g: number, b: number): MaterialInstance
---@field assemble fun(entries: { mesh: Mesh|MeshBuilder, material: MaterialInstance }[], opts?: MeshBuilderAssembleOpts|nil): MeshWithMaterial[]
local MeshBuilder = {}
MeshBuilder.__index = MeshBuilder

local sin = math.sin
local cos = math.cos
local sqrt = math.sqrt
local pi = math.pi
local max = math.max
local min = math.min

---@param x number
---@param a number
---@param b number
---@return number
local function clamp(x, a, b)
    if x < a then return a end
    if x > b then return b end
    return x
end

---@param x number
---@param y number
---@param z number
---@return number, number, number
local function normalize3(x, y, z)
    local len = sqrt(x * x + y * y + z * z)
    if len <= 1e-7 then return 0, 1, 0 end
    return x / len, y / len, z / len
end

---@param ax number
---@param ay number
---@param az number
---@param bx number
---@param by number
---@param bz number
---@return number, number, number
local function cross3(ax, ay, az, bx, by, bz)
    return ay * bz - az * by,
        az * bx - ax * bz,
        ax * by - ay * bx
end

--- Build a 3x3 rotation matrix (row-major 9 numbers) from yaw (Y), pitch (X), roll (Z).
---@param yaw number|nil
---@param pitch number|nil
---@param roll number|nil
---@return number[]
local function rotMatrixYPR(yaw, pitch, roll)
    local cy, sy = cos(yaw or 0), sin(yaw or 0)
    local cp, sp = cos(pitch or 0), sin(pitch or 0)
    local cr, sr = cos(roll or 0), sin(roll or 0)
    -- R = Ry(yaw) * Rx(pitch) * Rz(roll)
    return {
        cy * cr + sy * sp * sr,  -cy * sr + sy * sp * cr,  sy * cp,
        cp * sr,                  cp * cr,                 -sp,
        -sy * cr + cy * sp * sr,  sy * sr + cy * sp * cr,  cy * cp,
    }
end

---@param m number[]|nil
---@param x number
---@param y number
---@param z number
---@return number, number, number
local function applyRot(m, x, y, z)
    if not m then return x, y, z end
    return m[1] * x + m[2] * y + m[3] * z,
        m[4] * x + m[5] * y + m[6] * z,
        m[7] * x + m[8] * y + m[9] * z
end

--- Directional AO bias: top surfaces catch slightly more ambient light than
--- undersides, giving immediate 3D form readability on metallic hulls.
---@param baseAO number|nil
---@param ny number
---@return number
local function faceAO(baseAO, ny)
    local ao = baseAO or 0.85
    local bias = 0.90 + 0.14 * ny
    return clamp(ao * bias, 0.18, 1.0)
end

--- Create a new builder targeting an existing Mesh or a fresh `Mesh.Create()`.
---@param mesh Mesh|nil
---@return MeshBuilder
function MeshBuilder.new(mesh)
    return setmetatable({
        mesh = mesh or Mesh.Create(),
        mirrorX = false,
        autoBeaconPhase = false,
        _beaconIdx = 0,
        _curUvY = nil,
        _curUvYMirror = nil,
    }, MeshBuilder)
end

--- Create a builder for navigation beacons (`Materials.Beacon`) that stamps a
--- deterministic per-fixture strobe phase into `uv.y` so each fixture blinks
--- cleanly as one unit without cell-boundary splits.
---@param mesh Mesh|nil
---@return MeshBuilder
function MeshBuilder.newBeacon(mesh)
    local b = MeshBuilder.new(mesh)
    b.autoBeaconPhase = true
    return b
end

--- Begin a beacon fixture scope if `autoBeaconPhase` is enabled and no outer
--- scope is active. Returns true if this call owns the scope.
---@param self MeshBuilder
---@return boolean
local function beginBeaconFixture(self)
    if not self.autoBeaconPhase or self._curUvY ~= nil then
        return false
    end
    local idx = self._beaconIdx + 1
    self._beaconIdx = idx
    -- Golden-ratio sequence distributes strobe phases evenly across [0, 1).
    self._curUvY = (idx * 0.61803398875) % 1.0
    self._curUvYMirror = ((idx + 0.5) * 0.61803398875) % 1.0
    return true
end

---@param self MeshBuilder
---@param owned boolean
local function endBeaconFixture(self, owned)
    if owned then
        self._curUvY = nil
        self._curUvYMirror = nil
    end
end

--- Return the underlying engine Mesh.
---@return Mesh
function MeshBuilder:getMesh()
    return self.mesh
end

--- Add a single flat-shaded triangle (CCW winding -> outward normal).
---@param p0 number[]
---@param p1 number[]
---@param p2 number[]
---@param ao number|nil
---@param uvY number|nil
function MeshBuilder:addTri(p0, p1, p2, ao, uvY)
    local mesh = self.mesh
    local ex1, ey1, ez1 = p1[1] - p0[1], p1[2] - p0[2], p1[3] - p0[3]
    local ex2, ey2, ez2 = p2[1] - p0[1], p2[2] - p0[2], p2[3] - p0[3]
    local nx, ny, nz = normalize3(cross3(ex1, ey1, ez1, ex2, ey2, ez2))
    local u = faceAO(ao, ny)
    local vCoord = uvY or self._curUvY or 0.5
    local track = self.track
    if track then track:extend(p0); track:extend(p1); track:extend(p2) end
    local i0 = mesh:getVertexCount()
    mesh:addVertex(p0[1], p0[2], p0[3], nx, ny, nz, u, vCoord)
    mesh:addVertex(p1[1], p1[2], p1[3], nx, ny, nz, u, vCoord)
    mesh:addVertex(p2[1], p2[2], p2[3], nx, ny, nz, u, vCoord)
    mesh:addTri(i0, i0 + 1, i0 + 2)
end

--- Add a single flat-shaded quad (p0, p1, p2, p3 in CCW order from outside).
---@param p0 number[]
---@param p1 number[]
---@param p2 number[]
---@param p3 number[]
---@param ao number|nil
---@param v number[]|nil Per-corner second texture coordinates
function MeshBuilder:addQuad(p0, p1, p2, p3, ao, v)
    local mesh = self.mesh
    local ex1, ey1, ez1 = p1[1] - p0[1], p1[2] - p0[2], p1[3] - p0[3]
    local ex2, ey2, ez2 = p2[1] - p0[1], p2[2] - p0[2], p2[3] - p0[3]
    local nx, ny, nz = normalize3(cross3(ex1, ey1, ez1, ex2, ey2, ez2))
    local u = faceAO(ao, ny)
    local curV = self._curUvY
    local track = self.track
    if track then track:extend(p0); track:extend(p1); track:extend(p2); track:extend(p3) end
    local i0 = mesh:getVertexCount()
    mesh:addVertex(p0[1], p0[2], p0[3], nx, ny, nz, u, v and v[1] or curV or 0.0)
    mesh:addVertex(p1[1], p1[2], p1[3], nx, ny, nz, u, v and v[2] or curV or 0.25)
    mesh:addVertex(p2[1], p2[2], p2[3], nx, ny, nz, u, v and v[3] or curV or 0.75)
    mesh:addVertex(p3[1], p3[2], p3[3], nx, ny, nz, u, v and v[4] or curV or 1.0)
    mesh:addTri(i0, i0 + 1, i0 + 2)
    mesh:addTri(i0, i0 + 2, i0 + 3)
end

--- Add a quad with mirrored X copy when `mirror` is true (reversing winding on
--- the mirrored side so normals remain strictly outward!).
---@param p0 number[]
---@param p1 number[]
---@param p2 number[]
---@param p3 number[]
---@param ao number|nil
---@param mirror boolean|nil
---@param v number[]|nil Per-corner second texture coordinates
function MeshBuilder:addQuadSym(p0, p1, p2, p3, ao, mirror, v)
    self:addQuad(p0, p1, p2, p3, ao, v)
    if mirror then
        local mv = v and { v[1], v[4], v[3], v[2] } or nil
        local savedV = self._curUvY
        if not mv and self._curUvYMirror ~= nil then
            self._curUvY = self._curUvYMirror
        end
        self:addQuad(
            { -p0[1], p0[2], p0[3] },
            { -p3[1], p3[2], p3[3] },
            { -p2[1], p2[2], p2[3] },
            { -p1[1], p1[2], p1[3] },
            ao, mv)
        self._curUvY = savedV
    end
end

---@param p0 number[]
---@param p1 number[]
---@param p2 number[]
---@param ao number|nil
---@param mirror boolean|nil
function MeshBuilder:addTriSym(p0, p1, p2, ao, mirror)
    self:addTri(p0, p1, p2, ao)
    if mirror then
        self:addTri(
            { -p0[1], p0[2], p0[3] },
            { -p2[1], p2[2], p2[3] },
            { -p1[1], p1[2], p1[3] },
            ao, self._curUvYMirror)
    end
end

--- Add a box (optionally tapered along Z and/or rotated by {yaw, pitch, roll}).
--- `center` = {x, y, z}, `half` = {hx, hy, hz}.
--- `opts` = { aftScaleX, aftScaleY, foreScaleX, foreScaleY, yaw, pitch, roll, ao, mirror }
--- Note: fore is -Z, aft is +Z.
---@param center number[]
---@param half number[]
---@param opts MeshBuilderBoxOpts|nil
function MeshBuilder:addBox(center, half, opts)
    opts = opts or {}
    local cx, cy, cz = center[1], center[2], center[3]
    local hx, hy, hz = half[1], half[2], half[3]
    local fxS = opts.foreScaleX or opts.foreScale or 1.0
    local fyS = opts.foreScaleY or opts.foreScale or 1.0
    local axS = opts.aftScaleX or opts.aftScale or 1.0
    local ayS = opts.aftScaleY or opts.aftScale or 1.0
    local ao = opts.ao or 0.85
    local m = (opts.yaw or opts.pitch or opts.roll)
        and rotMatrixYPR(opts.yaw, opts.pitch, opts.roll) or nil

    ---@param lx number
    ---@param ly number
    ---@param lz number
    ---@return number[]
    local function pt(lx, ly, lz)
        local rx, ry, rz = applyRot(m, lx, ly, lz)
        return { cx + rx, cy + ry, cz + rz }
    end

    -- Fore face (-hz), Aft face (+hz)
    local fTL = pt(-hx * fxS,  hy * fyS, -hz)
    local fTR = pt( hx * fxS,  hy * fyS, -hz)
    local fBL = pt(-hx * fxS, -hy * fyS, -hz)
    local fBR = pt( hx * fxS, -hy * fyS, -hz)

    local aTL = pt(-hx * axS,  hy * ayS,  hz)
    local aTR = pt( hx * axS,  hy * ayS,  hz)
    local aBL = pt(-hx * axS, -hy * ayS,  hz)
    local aBR = pt( hx * axS, -hy * ayS,  hz)

    local mirror = opts.mirror == true
    local beaconOwned = beginBeaconFixture(self)
    -- Top (+Y)
    self:addQuadSym(fTL, aTL, aTR, fTR, ao, mirror)
    -- Bottom (-Y)
    self:addQuadSym(fBL, fBR, aBR, aBL, ao * 0.88, mirror)
    -- Fore (-Z)
    self:addQuadSym(fTL, fTR, fBR, fBL, ao * 0.96, mirror)
    -- Aft (+Z)
    self:addQuadSym(aTR, aTL, aBL, aBR, ao * 0.86, mirror)
    -- Port (-X)
    self:addQuadSym(aTL, fTL, fBL, aBL, ao * 0.92, mirror)
    -- Starboard (+X)
    self:addQuadSym(fTR, aTR, aBR, fBR, ao * 0.92, mirror)
    endBeaconFixture(self, beaconOwned)
end

--- Add a chamfered / beveled hull block along Z (3-station octagonal-section box).
---@param center number[]
---@param half number[]
---@param bevel number|nil
---@param opts MeshBuilderBevelOpts|nil
function MeshBuilder:addBeveledBox(center, half, bevel, opts)
    opts = opts or {}
    local cx, cy, cz = center[1], center[2], center[3]
    local hx, hy, hz = half[1], half[2], half[3]
    local bx = min(bevel or (min(hx, hy) * 0.22), hx * 0.45)
    local by = min(bevel or (min(hx, hy) * 0.22), hy * 0.45)
    local bz = min(bevel or (min(hx, hy, hz) * 0.18), hz * 0.40)
    local ao = opts.ao or 0.88
    local mirror = opts.mirror == true
    local m = (opts.yaw or opts.pitch or opts.roll)
        and rotMatrixYPR(opts.yaw, opts.pitch, opts.roll) or nil

    ---@param z number
    ---@param sx number
    ---@param sy number
    ---@return number[][]
    local function ring(z, sx, sy)
        local x0, x1 = (hx - bx) * sx, hx * sx
        local y0, y1 = (hy - by) * sy, hy * sy
        local raw = {
            { -x0,  y1, z },
            {  x0,  y1, z },
            {  x1,  y0, z },
            {  x1, -y0, z },
            {  x0, -y1, z },
            { -x0, -y1, z },
            { -x1, -y0, z },
            { -x1,  y0, z },
        }
        ---@type number[][]
        local out = {}
        for i = 1, 8 do
            local rx, ry, rz = applyRot(m, raw[i][1], raw[i][2], raw[i][3])
            out[i] = { cx + rx, cy + ry, cz + rz }
        end
        return out
    end

    local foreScale = opts.foreScale or 1.0
    local aftScale = opts.aftScale or 1.0
    local r0 = ring(-hz, foreScale * 0.85, foreScale * 0.85)
    local r1 = ring(-hz + bz, foreScale, foreScale)
    local r2 = ring( hz - bz, aftScale, aftScale)
    local r3 = ring( hz, aftScale * 0.85, aftScale * 0.85)

    local rings = { r0, r1, r2, r3 }
    for s = 1, 3 do
        local a, b = rings[s], rings[s + 1]
        for i = 1, 8 do
            local j = (i % 8) + 1
            -- Outward normal: a is more fore (-Z), b is more aft (+Z),
            -- ring goes clockwise looking from +Z (Wait: (-x,+y) -> (+x,+y) -> (+x,-y) = CW in XY!)
            -- Check: a[1]=(-x0,y1,-z), a[2]=(+x0,y1,-z), b[2]=(+x0,y1,+z), b[1]=(-x0,y1,+z)
            -- (a[1], b[1], b[2], a[2]): e1=(0,0,+dz), e2=(+dx,0,0) -> e1 x e2 = (0,+1,0) OUTWARD!
            self:addQuadSym(a[i], b[i], b[j], a[j], ao, mirror)
        end
    end

    -- Fore cap (-Z normal)
    ---@type number[]
    local fc = { applyRot(m, 0, 0, -hz) }
    fc[1], fc[2], fc[3] = cx + fc[1], cy + fc[2], cz + fc[3]
    for i = 1, 8 do
        local j = (i % 8) + 1
        self:addTriSym(fc, r0[i], r0[j], ao * 0.94, mirror)
    end
    -- Aft cap (+Z normal)
    ---@type number[]
    local ac = { applyRot(m, 0, 0, hz) }
    ac[1], ac[2], ac[3] = cx + ac[1], cy + ac[2], cz + ac[3]
    for i = 1, 8 do
        local j = (i % 8) + 1
        self:addTriSym(ac, r3[j], r3[i], ao * 0.84, mirror)
    end
end

--- Add a sloped wedge (great for cockpits, armored prows, intake cowls).
--- `slope` = "fore" (top slopes down toward -Z), "aft" (top slopes down toward +Z),
---           "foreBottom" (bottom slopes up toward -Z), "aftBottom" (bottom slopes up toward +Z).
---@param center number[]
---@param half number[]
---@param slope string|nil
---@param opts MeshBuilderWedgeOpts|nil
function MeshBuilder:addWedge(center, half, slope, opts)
    opts = opts or {}
    local cx, cy, cz = center[1], center[2], center[3]
    local hx, hy, hz = half[1], half[2], half[3]
    local tipScale = opts.tipScale or 0.72
    local ao = opts.ao or 0.88
    local mirror = opts.mirror == true
    local m = (opts.yaw or opts.pitch or opts.roll)
        and rotMatrixYPR(opts.yaw, opts.pitch, opts.roll) or nil

    ---@param lx number
    ---@param ly number
    ---@param lz number
    ---@return number[]
    local function pt(lx, ly, lz)
        local rx, ry, rz = applyRot(m, lx, ly, lz)
        return { cx + rx, cy + ry, cz + rz }
    end

    ---@type number[], number[], number[], number[], number[], number[], number[], number[]
    local fTL, fTR, fBL, fBR, aTL, aTR, aBL, aBR
    if slope == "aft" then
        fTL = pt(-hx,  hy, -hz); fTR = pt( hx,  hy, -hz)
        fBL = pt(-hx, -hy, -hz); fBR = pt( hx, -hy, -hz)
        aTL = pt(-hx * tipScale, -hy * 0.65, hz); aTR = pt( hx * tipScale, -hy * 0.65, hz)
        aBL = pt(-hx * tipScale, -hy, hz);        aBR = pt( hx * tipScale, -hy, hz)
    elseif slope == "foreBottom" then
        fTL = pt(-hx * tipScale,  hy, -hz);       fTR = pt( hx * tipScale,  hy, -hz)
        fBL = pt(-hx * tipScale,  hy * 0.55, -hz); fBR = pt( hx * tipScale,  hy * 0.55, -hz)
        aTL = pt(-hx,  hy, hz); aTR = pt( hx,  hy, hz)
        aBL = pt(-hx, -hy, hz); aBR = pt( hx, -hy, hz)
    else -- "fore": classic nose/canopy sloping down toward -Z
        fTL = pt(-hx * tipScale, -hy * 0.65, -hz); fTR = pt( hx * tipScale, -hy * 0.65, -hz)
        fBL = pt(-hx * tipScale, -hy, -hz);        fBR = pt( hx * tipScale, -hy, -hz)
        aTL = pt(-hx,  hy, hz); aTR = pt( hx,  hy, hz)
        aBL = pt(-hx, -hy, hz); aBR = pt( hx, -hy, hz)
    end

    self:addQuadSym(fTL, aTL, aTR, fTR, ao * 1.02, mirror)
    self:addQuadSym(fBL, fBR, aBR, aBL, ao * 0.85, mirror)
    self:addQuadSym(fTL, fTR, fBR, fBL, ao * 0.92, mirror)
    self:addQuadSym(aTR, aTL, aBL, aBR, ao * 0.85, mirror)
    self:addQuadSym(aTL, fTL, fBL, aBL, ao * 0.92, mirror)
    self:addQuadSym(fTR, aTR, aBR, fBR, ao * 0.92, mirror)
end

--- Add a cylinder / polygonal prism / frustum along X, Y, or Z.
--- `axis` = "z" (default), "y", or "x".
--- `opts` = { radiusA, radiusB, rxA, ryA, rxB, ryB, sides, axis, ao, capA, capB, yaw, pitch, roll, mirror, phase }
---@param center number[]
---@param length number
---@param opts MeshBuilderPrismOpts|nil
function MeshBuilder:addPrism(center, length, opts)
    opts = opts or {}
    local cx, cy, cz = center[1], center[2], center[3]
    local halfL = length * 0.5
    local sides = max(3, opts.sides or 8)
    local rxA = opts.rxA or opts.radiusA or opts.radius or 0.5
    local ryA = opts.ryA or opts.radiusA or opts.radius or 0.5
    local rxB = opts.rxB or opts.radiusB or opts.radius or rxA
    local ryB = opts.ryB or opts.radiusB or opts.radius or ryA
    local axis = opts.axis or "z"
    local ao = opts.ao or 0.85
    local capA = opts.capA ~= false
    local capB = opts.capB ~= false
    local phase = opts.phase or (pi / sides)
    local mirror = opts.mirror == true
    local m = (opts.yaw or opts.pitch or opts.roll)
        and rotMatrixYPR(opts.yaw, opts.pitch, opts.roll) or nil

    ---@param u number
    ---@param v number
    ---@param w number
    ---@return number, number, number
    local function toLocal(u, v, w)
        if axis == "y" then
            return u, w, -v
        elseif axis == "x" then
            return w, v, -u
        else
            return u, v, w
        end
    end

    ---@param u number
    ---@param v number
    ---@param w number
    ---@return number[]
    local function pt(u, v, w)
        local lx, ly, lz = toLocal(u, v, w)
        local rx, ry, rz = applyRot(m, lx, ly, lz)
        return { cx + rx, cy + ry, cz + rz }
    end

    -- Ring A at -halfL, Ring B at +halfL.
    -- Angle runs clockwise around +w so (ringA[i], ringB[i], ringB[j], ringA[j]) faces outward.
    local smooth = opts.smooth ~= nil and opts.smooth or (sides >= 6)
    local beaconOwned = beginBeaconFixture(self)
    ---@type number[][], number[][]
    local ringA, ringB = {}, {}
    for i = 0, sides - 1 do
        local ang = phase - (i / sides) * 2 * pi
        local ca, sa = cos(ang), sin(ang)
        ringA[i + 1] = pt(ca * rxA, sa * ryA, -halfL)
        ringB[i + 1] = pt(ca * rxB, sa * ryB,  halfL)
    end

    if smooth then
        local mesh = self.mesh
        local track = self.track
        local drx = rxB - rxA
        local dry = ryB - ryA
        local lenW = halfL * 2
        local rxRef = (rxA + rxB) * 0.5
        local ryRef = (ryA + ryB) * 0.5
        if rxRef < 1e-5 then rxRef = 1.0 end
        if ryRef < 1e-5 then ryRef = 1.0 end

        ---@param flipX boolean
        local function emitSmoothSide(flipX)
            local vCoord = (flipX and self._curUvYMirror) or self._curUvY
            ---@type integer[], integer[]
            local idxA, idxB = {}, {}
            for i = 0, sides - 1 do
                local ang = phase - (i / sides) * 2 * pi
                local ca, sa = cos(ang), sin(ang)
                local pA = ringA[i + 1]
                local pB = ringB[i + 1]
                local ax, ay, az = flipX and -pA[1] or pA[1], pA[2], pA[3]
                local bx, by, bz = flipX and -pB[1] or pB[1], pB[2], pB[3]
                if track then
                    track:extend({ ax, ay, az })
                    track:extend({ bx, by, bz })
                end
                -- Analytic outward normal: cross(t_axis, t_circ) in (u, v, w).
                local nu = lenW * ca * ryRef
                local nv = lenW * sa * rxRef
                local nw = -(ca * ca * drx * ryRef + sa * sa * dry * rxRef)
                local lnx, lny, lnz = toLocal(nu, nv, nw)
                local nx, ny, nz = normalize3(applyRot(m, lnx, lny, lnz))
                if flipX then nx = -nx end
                local uAO = faceAO(ao, ny)
                local base = mesh:getVertexCount()
                mesh:addVertex(ax, ay, az, nx, ny, nz, uAO, vCoord or 0.0)
                mesh:addVertex(bx, by, bz, nx, ny, nz, uAO, vCoord or 1.0)
                idxA[i + 1] = base
                idxB[i + 1] = base + 1
            end
            for i = 1, sides do
                local j = (i % sides) + 1
                if flipX then
                    mesh:addTri(idxA[i], idxA[j], idxB[j])
                    mesh:addTri(idxA[i], idxB[j], idxB[i])
                else
                    mesh:addTri(idxA[i], idxB[i], idxB[j])
                    mesh:addTri(idxA[i], idxB[j], idxA[j])
                end
            end
        end

        emitSmoothSide(false)
        if mirror then
            emitSmoothSide(true)
        end
    else
        for i = 1, sides do
            local j = (i % sides) + 1
            self:addQuadSym(ringA[i], ringB[i], ringB[j], ringA[j], ao, mirror)
        end
    end

    if capA then
        local cA = pt(0, 0, -halfL)
        for i = 1, sides do
            local j = (i % sides) + 1
            self:addTriSym(cA, ringA[i], ringA[j], ao * 0.92, mirror)
        end
    end
    if capB then
        local cB = pt(0, 0, halfL)
        for i = 1, sides do
            local j = (i % sides) + 1
            self:addTriSym(cB, ringB[j], ringB[i], ao * 0.86, mirror)
        end
    end
    endBeaconFixture(self, beaconOwned)
end

--- Add a lofted hull along Z from ordered cross-section stations.
--- Each station is `{ z, x, y, xOff?, yOff? }` ordered from fore (-Z) to aft (+Z).
--- Uses an 8-point chined naval/sci-fi cross-section for crisp armored hulls.
--- axis='x' turns the loft across the beam (local +X points toward the bow).
---@param stations MeshBuilderLoftStation[]
---@param opts MeshBuilderLoftOpts|nil
function MeshBuilder:addChinedLoft(stations, opts)
    opts = opts or {}
    local ao = opts.ao or 0.90
    local closeFore = opts.closeFore ~= false
    local closeAft = opts.closeAft ~= false
    ---@type number[][][]
    local rings = {}

    ---@param x number
    ---@param y number
    ---@param z number
    ---@return number[]
    local function point(x, y, z)
        if opts.axis == "x" then return { z, y, -x } end
        return { x, y, z }
    end

    for idx, st in ipairs(stations) do
        local z = st.z
        local bx = st.x or st.beam or 1.0
        local by = st.y or st.height or 0.5
        local xOff = st.xOff or 0.0
        local yOff = st.yOff or 0.0
        local topW = st.topW or 0.58
        local botW = st.botW or 0.62
        local chineY = st.chineY or 0.15
        local chineBotY = st.chineBotY or -0.25
        -- 8 points clockwise looking from +Z
        rings[idx] = {
            point(xOff - bx * topW, yOff + by, z), -- 1 top port
            point(xOff + bx * topW, yOff + by, z), -- 2 top stbd
            point(xOff + bx, yOff + by * chineY, z), -- 3 upper chine stbd
            point(xOff + bx * 0.96, yOff + by * chineBotY, z), -- 4 lower chine stbd
            point(xOff + bx * botW, yOff - by, z), -- 5 bottom stbd
            point(xOff - bx * botW, yOff - by, z), -- 6 bottom port
            point(xOff - bx * 0.96, yOff + by * chineBotY, z), -- 7 lower chine port
            point(xOff - bx, yOff + by * chineY, z), -- 8 upper chine port
        }
    end

    -- Ship armor: uv.y runs across each facet, independent of its taper.
    -- Negative ranges distinguish keel and wing profiles from plain parts.
    ---@type number[]|nil
    local across
    if opts.panelUV then
        local start = opts.axis == "x" and -4 or -2
        across = { start, start, start + 1, start + 1 }
    end
    for s = 1, #rings - 1 do
        local a, b = rings[s], rings[s + 1]
        local segAO = stations[s].ao or ao
        for i = 1, 8 do
            local j = (i % 8) + 1
            self:addQuadSym(a[i], b[i], b[j], a[j], segAO, opts.mirror, across)
        end
    end

    if closeFore and #rings > 0 then
        local st = stations[1]
        local fc = point(st.xOff or 0, st.yOff or 0, st.z)
        local r = rings[1]
        for i = 1, 8 do
            local j = (i % 8) + 1
            self:addTriSym(fc, r[i], r[j], (st.ao or ao) * 0.92, opts.mirror)
        end
    end
    if closeAft and #rings > 0 then
        local st = stations[#stations]
        local ac = point(st.xOff or 0, st.yOff or 0, st.z)
        local r = rings[#rings]
        for i = 1, 8 do
            local j = (i % 8) + 1
            self:addTriSym(ac, r[j], r[i], (st.ao or ao) * 0.78, opts.mirror)
        end
    end
end

--- Add a swept sci-fi wing / stabilizer fin (optionally mirrored across X).
--- `spec` = { rootX, rootY, rootZ, span, rootChord, tipChord, rootThick, tipThick,
---            sweepZ, dihedralY, side, ao, mirror }
---@param spec MeshBuilderWingSpec
function MeshBuilder:addWing(spec)
    local side = spec.side or 1
    local rx = (spec.rootX or 0.5) * side
    local ry = spec.rootY or 0.0
    local rz = spec.rootZ or 0.0
    local span = (spec.span or 1.5) * side
    local rc = (spec.rootChord or 1.4) * 0.5
    local tc = (spec.tipChord or 0.5) * 0.5
    local rt = (spec.rootThick or 0.14) * 0.5
    local tt = (spec.tipThick or 0.05) * 0.5
    local sweep = spec.sweepZ or 0.6 -- positive sweeps aft (+Z), negative sweeps forward (-Z)
    local dih = spec.dihedralY or 0.0
    local ao = spec.ao or 0.88
    local mirror = spec.mirror == true

    local tx = rx + span
    local ty = ry + dih
    local tz = rz + sweep

    -- Build with right-side (+X) winding, flip if side < 0
    local rFT = { rx, ry + rt, rz - rc }
    local rFB = { rx, ry - rt, rz - rc }
    local rAT = { rx, ry + rt, rz + rc }
    local rAB = { rx, ry - rt, rz + rc }

    local tFT = { tx, ty + tt, tz - tc }
    local tFB = { tx, ty - tt, tz - tc }
    local tAT = { tx, ty + tt, tz + tc }
    local tAB = { tx, ty - tt, tz + tc }

    ---@param s number
    ---@param aFT number[]
    ---@param aFB number[]
    ---@param aAT number[]
    ---@param aAB number[]
    ---@param bFT number[]
    ---@param bFB number[]
    ---@param bAT number[]
    ---@param bAB number[]
    local function emitWing(s, aFT, aFB, aAT, aAB, bFT, bFB, bAT, bAB)
        if s >= 0 then
            -- Top (+Y)
            self:addQuad(aFT, aAT, bAT, bFT, ao * 1.02)
            -- Bottom (-Y)
            self:addQuad(aFB, bFB, bAB, aAB, ao * 0.84)
            -- Leading edge (-Z)
            self:addQuad(aFT, bFT, bFB, aFB, ao * 0.96)
            -- Trailing edge (+Z)
            self:addQuad(bAT, aAT, aAB, bAB, ao * 0.82)
            -- Wingtip (+X)
            self:addQuad(bFT, bAT, bAB, bFB, ao * 0.90)
            -- Root (-X)
            self:addQuad(aAT, aFT, aFB, aAB, ao * 0.72)
        else
            -- Mirror across X reverses orientation
            self:addQuad(aFT, bFT, bAT, aAT, ao * 1.02)
            self:addQuad(aFB, aAB, bAB, bFB, ao * 0.84)
            self:addQuad(aFT, aFB, bFB, bFT, ao * 0.96)
            self:addQuad(bAT, bAB, aAB, aAT, ao * 0.82)
            self:addQuad(bFT, bFB, bAB, bAT, ao * 0.90)
            self:addQuad(aAT, aAB, aFB, aFT, ao * 0.72)
        end
    end

    emitWing(side, rFT, rFB, rAT, rAB, tFT, tFB, tAT, tAB)
    if mirror then
        ---@param p number[]
        ---@return number[]
        local function mx(p) return { -p[1], p[2], p[3] } end
        emitWing(-side,
            mx(rFT), mx(rFB), mx(rAT), mx(rAB),
            mx(tFT), mx(tFB), mx(tAT), mx(tAB))
    end
end

--- Add a strut / girder beam connecting arbitrary 3D points `p1` and `p2`.
---@param p1 number[]
---@param p2 number[]
---@param radius number|nil
---@param opts MeshBuilderStrutOpts|nil
function MeshBuilder:addStrut(p1, p2, radius, opts)
    opts = opts or {}
    local dx, dy, dz = p2[1] - p1[1], p2[2] - p1[2], p2[3] - p1[3]
    local len = sqrt(dx * dx + dy * dy + dz * dz)
    if len <= 1e-6 then return end
    local wx, wy, wz = dx / len, dy / len, dz / len
    -- Pick an orthonormal basis (u, v, w)
    local upx, upy, upz = 0, 1, 0
    if math.abs(wy) > 0.92 then upx, upy, upz = 1, 0, 0 end
    local ux, uy, uz = normalize3(cross3(upx, upy, upz, wx, wy, wz))
    local vx, vy, vz = normalize3(cross3(wx, wy, wz, ux, uy, uz))

    local sides = max(3, opts.sides or 4)
    local r = radius or 0.08
    local ao = opts.ao or 0.72
    local mirror = opts.mirror == true
    local phase = opts.phase or (pi / sides)

    ---@type number[][], number[][]
    local ringA, ringB = {}, {}
    for i = 0, sides - 1 do
        local ang = phase - (i / sides) * 2 * pi
        local ca, sa = cos(ang) * r, sin(ang) * r
        local ox = ux * ca + vx * sa
        local oy = uy * ca + vy * sa
        local oz = uz * ca + vz * sa
        ringA[i + 1] = { p1[1] + ox, p1[2] + oy, p1[3] + oz }
        ringB[i + 1] = { p2[1] + ox, p2[2] + oy, p2[3] + oz }
    end

    for i = 1, sides do
        local j = (i % sides) + 1
        self:addQuadSym(ringA[i], ringB[i], ringB[j], ringA[j], ao, mirror)
    end
    if opts.caps ~= false then
        for i = 1, sides do
            local j = (i % sides) + 1
            self:addTriSym(p1, ringA[i], ringA[j], ao * 0.85, mirror)
            self:addTriSym(p2, ringB[j], ringB[i], ao * 0.85, mirror)
        end
    end
end

--- Add a faceted torus or partial arc ring (for stations, jump gates, broken wreck rings).
--- `axis` = "y" (ring lies in XZ plane, default) or "z" (ring lies in XY plane, like jump gates).
---@param center number[]
---@param majorR number
---@param minorRx number
---@param opts MeshBuilderTorusOpts|nil
function MeshBuilder:addTorus(center, majorR, minorRx, opts)
    opts = opts or {}
    local cx, cy, cz = center[1], center[2], center[3]
    local minorRy = opts.minorRy or minorRx
    local ringSegs = max(6, opts.ringSegs or 24)
    local tubeSegs = max(4, opts.tubeSegs or 6)
    local axis = opts.axis or "y"
    local arcStart = opts.arcStart or 0
    local arcEnd = opts.arcEnd or (2 * pi)
    local fullLoop = math.abs((arcEnd - arcStart) - 2 * pi) < 1e-4
    local ao = opts.ao or 0.88
    local tubePhase = opts.tubePhase or (pi / tubeSegs)
    local smooth = opts.smooth ~= false
    local beaconOwned = beginBeaconFixture(self)

    ---@type number[][][]
    local rings = {}
    ---@type integer[][]
    local ringIdx = {}
    local mesh = self.mesh
    local track = self.track
    local curV = self._curUvY

    for i = 0, ringSegs do
        if fullLoop and i == ringSegs then break end
        local t = i / ringSegs
        local u = arcStart + t * (arcEnd - arcStart)
        local cu, su = cos(u), sin(u)
        ---@type number[][]
        local ring = {}
        ---@type integer[]
        local idxRow = {}
        for j = 0, tubeSegs - 1 do
            local v = tubePhase + (j / tubeSegs) * 2 * pi
            local cv, sv = cos(v), sin(v)
            ---@type number, number, number
            local px, py, pz
            ---@type number, number, number
            local nx, ny, nz
            if axis == "z" then
                -- Ring in XY plane around Z axis
                px = cx + (majorR + minorRx * cv) * cu
                py = cy + (majorR + minorRx * cv) * su
                pz = cz + minorRy * sv
                nx, ny, nz = normalize3(minorRy * cv * cu, minorRy * cv * su, minorRx * sv)
            else
                -- Ring in XZ plane around Y axis
                px = cx + (majorR + minorRx * cv) * cu
                py = cy + minorRy * sv
                pz = cz + (majorR + minorRx * cv) * su
                nx, ny, nz = normalize3(minorRy * cv * cu, minorRx * sv, minorRy * cv * su)
            end
            local p = { px, py, pz }
            ring[j + 1] = p
            if smooth then
                if track then track:extend(p) end
                local uAO = faceAO(ao, ny)
                local vi = mesh:getVertexCount()
                mesh:addVertex(px, py, pz, nx, ny, nz, uAO, curV or (j / tubeSegs))
                idxRow[j + 1] = vi
            end
        end
        rings[i + 1] = ring
        ringIdx[i + 1] = idxRow
    end

    local numRings = #rings
    local segCount = fullLoop and numRings or (numRings - 1)
    if smooth then
        for i = 1, segCount do
            local a = ringIdx[i]
            local b = ringIdx[(i % numRings) + 1]
            for j = 1, tubeSegs do
                local jn = (j % tubeSegs) + 1
                if axis == "z" then
                    mesh:addTri(a[j], b[j], b[jn])
                    mesh:addTri(a[j], b[jn], a[jn])
                else
                    mesh:addTri(a[j], a[jn], b[jn])
                    mesh:addTri(a[j], b[jn], b[j])
                end
            end
        end
    else
        for i = 1, segCount do
            local a = rings[i]
            local b = rings[(i % numRings) + 1]
            for j = 1, tubeSegs do
                local jn = (j % tubeSegs) + 1
                if axis == "z" then
                    self:addQuad(a[j], b[j], b[jn], a[jn], ao)
                else
                    self:addQuad(a[j], a[jn], b[jn], b[j], ao)
                end
            end
        end
    end

    -- Cap ends when building a partial/broken arc (e.g. shattered station wreck ring!)
    if not fullLoop and numRings >= 2 then
        ---@param ring number[][]
        ---@param u number
        ---@param flip boolean
        local function capRing(ring, u, flip)
            local cu, su = cos(u), sin(u)
            ---@type number[]
            local c
            if axis == "z" then
                c = { cx + majorR * cu, cy + majorR * su, cz }
            else
                c = { cx + majorR * cu, cy, cz + majorR * su }
            end
            for j = 1, tubeSegs do
                local jn = (j % tubeSegs) + 1
                if flip then
                    self:addTri(c, ring[jn], ring[j], ao * 0.55)
                else
                    self:addTri(c, ring[j], ring[jn], ao * 0.55)
                end
            end
        end
        capRing(rings[1], arcStart, axis == "z")
        capRing(rings[numRings], arcEnd, axis ~= "z")
    end
    endBeaconFixture(self, beaconOwned)
end

--- Add a flared thruster engine bell pointing aft (+Z) with darkened interior nozzle recess.
---@param center number[]
---@param rBase number
---@param rTip number
---@param length number
---@param opts MeshBuilderEngineBellOpts|nil
function MeshBuilder:addEngineBell(center, rBase, rTip, length, opts)
    opts = opts or {}
    local cx, cy, cz = center[1], center[2], center[3]
    local sides = opts.sides or 8
    local ao = opts.ao or 0.74
    local mirror = opts.mirror == true

    -- Outer nozzle shroud (tapers slightly outward toward +Z exhaust lip)
    self:addPrism({ cx, cy, cz }, length, {
        radiusA = rBase,
        radiusB = rTip,
        sides = sides,
        axis = "z",
        ao = ao,
        capA = true,
        capB = false,
        mirror = mirror,
    })
    -- Recessed dark inner throat disc slightly inside the exhaust exit
    self:addPrism({ cx, cy, cz + length * 0.36 }, length * 0.12, {
        radiusA = rTip * 0.78,
        radiusB = rTip * 0.78,
        sides = sides,
        axis = "z",
        ao = 0.28,
        capA = false,
        capB = true,
        mirror = mirror,
    })
end

--- Add a parabolic radar/sensor dish (pointing along `axis`, default "+y" or "-z").
---@param center number[]
---@param radius number
---@param depth number
---@param opts MeshBuilderDishOpts|nil
function MeshBuilder:addDish(center, radius, depth, opts)
    opts = opts or {}
    local cx, cy, cz = center[1], center[2], center[3]
    local sides = max(6, opts.sides or 10)
    local axis = opts.axis or "y"
    local ao = opts.ao or 0.88
    local mirror = opts.mirror == true

    -- Outer dish bowl (2 concentric tiers)
    self:addPrism({ cx, cy, cz }, depth * 0.5, {
        radiusA = radius * 0.28,
        radiusB = radius * 0.72,
        sides = sides,
        axis = axis,
        ao = ao,
        mirror = mirror,
    })
    local ox, oy, oz = 0, 0, 0
    if axis == "y" then oy = depth * 0.45
    elseif axis == "z" then oz = -depth * 0.45
    else ox = depth * 0.45 end
    self:addPrism({ cx + ox, cy + oy, cz + oz }, depth * 0.4, {
        radiusA = radius * 0.72,
        radiusB = radius,
        sides = sides,
        axis = axis,
        ao = ao * 0.94,
        capB = false,
        mirror = mirror,
    })
    -- Feed horn spike
    self:addPrism({ cx + ox * 1.4, cy + oy * 1.4, cz + oz * 1.4 }, depth * 0.9, {
        radiusA = radius * 0.08,
        radiusB = radius * 0.04,
        sides = 6,
        axis = axis,
        ao = ao * 0.75,
        mirror = mirror,
    })
end

--- Add evenly spaced raised armor ribs / structural bulkhead bands along `axis` ("z", "x", or "y").
---@param center number[]
---@param half number[]
---@param count number|nil
---@param opts MeshBuilderHullRibsOpts|nil
function MeshBuilder:addHullRibs(center, half, count, opts)
    opts = opts or {}
    local n = max(1, count or 3)
    local cx, cy, cz = center[1], center[2], center[3]
    local hx, hy, hz = half[1], half[2], half[3]
    local axis = opts.axis or "z"
    local ribThick = opts.ribThick or 0.16
    local ao = opts.ao or 0.74
    local mirror = opts.mirror == true

    for i = 0, n - 1 do
        local t = (n == 1) and 0 or ((i / (n - 1)) * 2 - 1)
        if axis == "x" then
            local rx = cx + t * hx * 0.72
            self:addBox({ rx, cy, cz }, { hx * ribThick / n, hy, hz }, { ao = ao, mirror = mirror })
        elseif axis == "y" then
            local ry = cy + t * hy * 0.72
            self:addBox({ cx, ry, cz }, { hx, hy * ribThick / n, hz }, { ao = ao, mirror = mirror })
        else
            local rz = cz + t * hz * 0.72
            self:addBox({ cx, cy, rz }, { hx, hy, hz * ribThick / n }, { ao = ao, mirror = mirror })
        end
    end
end

--- Add a recessed radiator / intake vent housing with angled louver slats.
---@param center number[]
---@param half number[]
---@param louvers number|nil
---@param opts MeshBuilderVentGrilleOpts|nil
function MeshBuilder:addVentGrille(center, half, louvers, opts)
    opts = opts or {}
    local cx, cy, cz = center[1], center[2], center[3]
    local hx, hy, hz = half[1], half[2], half[3]
    local n = max(2, louvers or 3)
    local ao = opts.ao or 0.64
    local mirror = opts.mirror == true
    -- Outer dark frame
    self:addBox({ cx, cy, cz }, { hx, hy, hz }, { ao = ao * 0.72, mirror = mirror })
    -- Raised louver slats along Z
    for i = 0, n - 1 do
        local t = ((i + 0.5) / n) * 2 - 1
        local sz = cz + t * hz * 0.78
        self:addBox({ cx, cy + hy * 0.65, sz }, { hx * 0.88, hy * 0.55, hz * (0.28 / n) }, {
            ao = ao * 1.15, pitch = 0.22, mirror = mirror,
        })
    end
end

--- Add a stepped dorsal communications / sensor mast with cross-bar dipole arms.
---@param basePos number[]
---@param height number|nil
---@param radius number|nil
---@param opts MeshBuilderSensorMastOpts|nil
function MeshBuilder:addSensorMast(basePos, height, radius, opts)
    opts = opts or {}
    local bx, by, bz = basePos[1], basePos[2], basePos[3]
    local r = radius or 0.05
    local h = height or 0.45
    local ao = opts.ao or 0.80
    local mirror = opts.mirror == true
    -- Pedestal collar
    self:addPrism({ bx, by + h * 0.12, bz }, h * 0.24, {
        radiusA = r * 1.55, radiusB = r * 1.15, sides = 6, axis = "y", ao = ao * 0.90, mirror = mirror,
    })
    -- Tapered mast shaft
    self:addPrism({ bx, by + h * 0.60, bz }, h * 0.80, {
        radiusA = r, radiusB = r * 0.42, sides = 6, axis = "y", ao = ao, mirror = mirror,
    })
    -- Dipole crossbar arms
    if opts.crossbar ~= false then
        self:addBox({ bx, by + h * 0.68, bz }, { r * 4.2, r * 0.55, r * 0.55 }, { ao = ao * 1.05, mirror = mirror })
        self:addBox({ bx, by + h * 0.86, bz }, { r * 2.4, r * 0.45, r * 0.45 }, { ao = ao * 1.05, mirror = mirror })
    end
end

-------------------------------------------------------------------------------
-- Material helpers (safe in headless tests when Materials is stubbed)

---@type table<string, { d: string, n: string, s: string, tint?: number[] }>
local METAL_TEXTURE_SETS = {
    ["01"]       = { d = "metal/01_d", n = "metal/01_n", s = "metal/01_s" },
    ["02_gray"]  = { d = "metal/02_d", n = "metal/02_n", s = "metal/02_s", tint = { 1.00, 1.00, 1.00 } },
    ["02_green"] = { d = "metal/02_d", n = "metal/02_n", s = "metal/02_s", tint = { 0.85, 0.88, 0.67 } },
    ["02_tan"]   = { d = "metal/02_d", n = "metal/02_n", s = "metal/02_s", tint = { 2.34, 1.57, 0.97 } },
    ["03"]       = { d = "metal/03_d", n = "metal/03_n", s = "metal/03_s" },
}

---@param mat MaterialInstance|nil
---@param texSet string|nil
---@return boolean
local function applyMetalTextureSet(mat, texSet)
    local set = texSet and METAL_TEXTURE_SETS[texSet]
    if not set or texSet == "01" then return false end
    if not mat or not mat.setTexture then return false end
    local texCache = Cache
    if not texCache or not texCache.Texture then
        ---@type boolean, Cache|string
        local ok, mod = pcall(require, "Render.Cache")
        if ok and type(mod) == "table" and mod.Texture then texCache = mod end
    end
    if not texCache or not texCache.Texture then return false end
    local okD, td = pcall(texCache.Texture, set.d, false, true)
    local okN, tn = pcall(texCache.Texture, set.n)
    local okS, ts = pcall(texCache.Texture, set.s)
    if okD and okN and okS and td and tn and ts then
        mat:setTexture("texDiffuse", td)
        mat:setTexture("texNormal", tn)
        mat:setTexture("texSpec", ts)
        if set.tint and mat.params then
            local p = mat:params()
            if p and p.diffuseTint then
                p.diffuseTint.x = set.tint[1]
                p.diffuseTint.y = set.tint[2]
                p.diffuseTint.z = set.tint[3]
            end
        end
        return true
    end
    return false
end

--- Create a `Materials.Metal` instance with optional hull paint markings and
--- texture set selection (`"01"`, `"02_gray"`, `"02_green"`, `"02_tan"`, `"03"`).
--- Note: `paintScale` is clamped >= 0.5 so `metal.glsl` never divides by zero.
---@param paintColor number[]|nil { r, g, b, weight? }
---@param paintAttrib number[]|nil { gloss?, scale?, shape?, phase? }
---@param texSet string|nil
---@param shipReflectance number|nil ship lighting multiplier (nil uses ordinary scene metal)
---@param materialType MaterialType|nil
---@return MaterialInstance
function MeshBuilder.metalMaterial(paintColor, paintAttrib, texSet, shipReflectance, materialType)
    local Materials = require("Shared.Registries.Materials")
    local metal = materialType or Materials.Metal
    local mat = metal and metal:instance()
        or Materials.DebugColor:instance()
    local dirty = applyMetalTextureSet(mat, texSet)
    if mat and mat.params and paintColor then
        local p = mat:params()
        if p and p.paintColor and p.paintAttrib then
            local a = paintAttrib or {}
            p.paintAttrib.x = a[1] or 0.48
            p.paintAttrib.y = max(0.5, a[2] or 2.2)
            p.paintAttrib.z = a[3] or 0.45
            p.paintAttrib.w = a[4] or 0.0
            p.paintColor.x = paintColor[1] or 0.5
            p.paintColor.y = paintColor[2] or 0.65
            p.paintColor.z = paintColor[3] or 0.85
            p.paintColor.w = paintColor[4] or 0.65
            if shipReflectance then p.shipReflectance = shipReflectance end
            dirty = true
        end
    end
    if dirty and mat and mat.commit then
        mat:commit()
    end
    return mat
end

--- Create a contrasting darker structural/gunmetal trim `Materials.Metal`
--- instance (defaults to heavy dark layered `"03"` plating) for engine shrouds,
--- structural trusses, gun barrels, vents, and hull greebles.
---@param texSet string|nil
---@param tintColor number[]|nil { r, g, b, weight? }
---@return MaterialInstance
function MeshBuilder.trimMaterial(texSet, tintColor)
    local paint = tintColor or { 0.18, 0.21, 0.26, 0.35 }
    return MeshBuilder.metalMaterial(paint, { 0.62, 3.5, 0.5, 0.35 }, texSet or "03")
end

--- Darker drive and equipment metal, without painted markings.
---@param texSet string|nil
---@param materialType MaterialType|nil
---@param dims { length: number, beam: number, height?: number }|nil the hull's { length, beam }, for a hull's own fittings: heat stains toward its stern
---@return MaterialInstance
function MeshBuilder.shipTrim(texSet, materialType, dims)
    -- A finish family of -1 marks the first two as the hull's half-beam and half-length (metal.glsl)
    local attrib = dims and { dims.beam * 0.5, dims.length * 0.5, -1, 0 } or nil
    return MeshBuilder.metalMaterial({ 0, 0, 0, 0 }, attrib, texSet or "03", 0.74, materialType)
end

--- Create an unlit emissive accent material (`Materials.DebugColor`).
--- Unlit, it shows its colour as it is, whatever lights the hull round it:
--- `intensity` (default 1) dims it to sit with a hull in starlight.
---@param r number
---@param g number
---@param b number
---@param intensity number|nil
---@param materialType MaterialType|nil
---@return MaterialInstance
function MeshBuilder.emissiveMaterial(r, g, b, intensity, materialType)
    local Materials = require("Shared.Registries.Materials")
    local mat = (materialType or Materials.DebugColor):instance()
    local k = intensity or 1
    if mat and mat.params then
        local p = mat:params()
        if p.color then
            p.color = Vec3f((r or 0.3) * k, (g or 0.85) * k, (b or 1.0) * k)
            mat:commit()
        end
    end
    return mat
end

--- Create a blinking navigation beacon material (`Materials.Beacon`).
---@param r number
---@param g number
---@param b number
---@return MaterialInstance
function MeshBuilder.beaconMaterial(r, g, b)
    local Materials = require("Shared.Registries.Materials")
    local mat = Materials.Beacon:instance()
    if mat and mat.params then
        local p = mat:params()
        if p.color then
            p.color = Vec3f(r or 1.0, g or 0.85, b or 0.4)
            mat:commit()
        end
    end
    return mat
end

--- The bounds of the part being built, each side of x = 0 apart (a part
--- added with `mirror` is two pieces). See `MeshBuilder:trackParts`.
---@class (exact) MeshPartTrack
---@field __index MeshPartTrack
---@field pos number[] min x, y, z then max x, y, z of the points at x >= 0
---@field neg number[] the same at x <= 0
---@field mirror boolean the part was added with `mirror`
local PartTrack = {}
PartTrack.__index = PartTrack

local function emptyBox() return { 1e30, 1e30, 1e30, -1e30, -1e30, -1e30 } end

---@param b number[]
---@param p number[]
local function grow(b, p)
    for k = 1, 3 do
        if p[k] < b[k] then b[k] = p[k] end
        if p[k] > b[k + 3] then b[k + 3] = p[k] end
    end
end

---@param p number[] a point { x, y, z }
function PartTrack:extend(p)
    if p[1] >= -1e-6 then grow(self.pos, p) end
    if p[1] <= 1e-6 then grow(self.neg, p) end
end

--- A tracked part: its centre and half size.
---@class (exact) MeshPart
---@field x number
---@field y number
---@field z number
---@field size number the largest half extent

---@param b number[]
---@return MeshPart|nil
local function partOf(b)
    if b[1] > b[4] then return nil end
    return {
        x = (b[1] + b[4]) * 0.5, y = (b[2] + b[5]) * 0.5, z = (b[3] + b[6]) * 0.5,
        size = math.max(b[4] - b[1], b[5] - b[2], b[6] - b[3]) * 0.5,
    }
end

--- From now on, remember where each part this builder adds sits (each call of
--- an `add*` shape, not the triangles and quads it is made of; a mirrored
--- part as its two pieces). `takeParts` hands them over. The ship models use
--- it to put lights at their glowing parts.
function MeshBuilder:trackParts()
    ---@type MeshPart[]
    self.parts = {}
    local depth = 0
    ---@type string|nil
    local name = next(MeshBuilder)
    while name ~= nil do
        ---@type (fun(builder: MeshBuilder, ...))|nil
        local fn = rawget(MeshBuilder, name)
        if type(fn) == "function" and name:match("^add") and not name:match("^add[TQ]") then
            rawset(self, name, function(builder, ...)
                depth = depth + 1
                local outer = depth == 1
                if outer then
                    local mirror = false
                    for i = 1, select("#", ...) do
                        local a = select(i, ...)
                        if type(a) == "table" and a.mirror then mirror = true end
                    end
                    builder.track = setmetatable({ pos = emptyBox(), neg = emptyBox(), mirror = mirror }, PartTrack)
                end
                fn(builder, ...)
                depth = depth - 1
                if outer then
                    local t = builder.track
                    builder.track = nil
                    if t then
                        local apart = t.mirror and t.pos[1] > 1e-3 and t.neg[4] < -1e-3
                        if apart then
                            local p1 = partOf(t.pos)
                            if p1 then builder.parts[#builder.parts + 1] = p1 end
                            local p2 = partOf(t.neg)
                            if p2 then builder.parts[#builder.parts + 1] = p2 end
                        else
                            local b, n = t.pos, t.neg
                            if n[1] <= n[4] then
                                grow(b, { n[1], n[2], n[3] })
                                grow(b, { n[4], n[5], n[6] })
                            end
                            local p = partOf(b)
                            if p then builder.parts[#builder.parts + 1] = p end
                        end
                    end
                end
            end)
        end
        name = next(MeshBuilder, name)
    end
end

--- The parts tracked since `trackParts` (empty when not tracking).
---@return MeshPart[]
function MeshBuilder:takeParts()
    local parts = self.parts or {}
    self.parts = {}
    return parts
end

---@class (exact) MeshBuilderAssembleOpts
---@field lod? boolean

--- Assemble a `MeshWithMaterial[]` list, skipping any empty builder meshes and
--- automatically attaching multi-tier `LodMesh` chains built by Rust QEM
--- decimation (keeping full-detail `mesh` intact for bounds and physics).
---@param entries { mesh: Mesh|MeshBuilder, material: MaterialInstance }[] list of `{ mesh = Mesh|MeshBuilder, material = MaterialInstance }`
---@param opts MeshBuilderAssembleOpts|nil
---@return MeshWithMaterial[]
function MeshBuilder.assemble(entries, opts)
    local buildLod = not (opts and opts.lod == false)
        and LodMesh ~= nil and LodMesh.FromMesh ~= nil
    ---@type MeshWithMaterial[]
    local out = {}
    for _, e in ipairs(entries) do
        local rawMesh = e.mesh
        ---@type Mesh|nil
        local m
        if type(rawMesh) == "table" then
            ---@cast rawMesh -Mesh
            m = rawMesh.getMesh and rawMesh:getMesh() or nil
        else
            ---@cast rawMesh -MeshBuilder
            m = rawMesh
        end
        if m and m:getVertexCount() > 0 and e.material then
            ---@type LodMesh|nil
            local lodMesh = nil
            if buildLod then
                local triCount = math.floor(m:getIndexCount() / 3)
                if triCount >= 120 then
                    lodMesh = LodMesh.FromMesh(m, 15.0, 0.45, 50.0, 0.18)
                elseif triCount >= 24 then
                    lodMesh = LodMesh.FromMesh(m, 20.0, 0.45, 0.0, 0.0)
                end
            end
            out[#out + 1] = { mesh = m, material = e.material, lodMesh = lodMesh }
        end
    end
    return out
end

return MeshBuilder
