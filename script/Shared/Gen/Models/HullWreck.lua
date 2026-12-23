--- A ship's hull broken up: its own meshes cut across into pieces that have
--- drifted apart, with holes blown in them, the plating round every break
--- scorched, dark decks and bent frames showing inside, and shards between.
--- Made from whatever the hull is, so every hull there is has its wreck.
local MeshBuilder = require("Shared.Gen.Models.MeshBuilder")

---@class (exact) HullWreck
---@field build fun(parts: MeshWithMaterial[], seed: GameSeed, size: number|nil): MeshWithMaterial[]
---@field of fun(parts: MeshWithMaterial[], seed: GameSeed): MeshWithMaterial[]
local HullWreck = {}

-- All in hull lengths
local FACET = 1 / 16     -- the longest edge left whole, so breaks look torn
local RAGGED = 0.045     -- how far a break wanders
local SCORCH = 0.16      -- how far from a break the plating is burnt
local INSIDE = 0.24      -- how far from a break the inside is drawn
local THICK = 0.006      -- the plating's thickness
local GAP = 0.13         -- the pieces' drift apart
local MAX_TRIANGLES = 24000 -- of one part, past which its facets are left as they are

local sin, cos, sqrt, abs, max, min = math.sin, math.cos, math.sqrt, math.abs, math.max, math.min

--- A corner: position, normal, and the texture coordinates (u is its AO).
---@class (exact) WreckCorner
---@field x number
---@field y number
---@field z number
---@field nx number
---@field ny number
---@field nz number
---@field u number
---@field v number

---@class (exact) WreckTriangle
---@field a WreckCorner
---@field b WreckCorner
---@field c WreckCorner

---@class (exact) WreckHole
---@field x number
---@field y number
---@field z number
---@field r number

---@class (exact) WreckCut
---@field z number
---@field tiltX number
---@field tiltY number
---@field phase number

--- Where a piece has gone: turned about its middle, then moved.
---@class (exact) WreckPiece
---@field m number[] its turn, row by row
---@field cx number
---@field cy number
---@field cz number
---@field dx number
---@field dy number
---@field dz number

---@param mesh Mesh
---@return WreckTriangle[]
local function trianglesOf(mesh)
    ---@type table<integer, WreckCorner>
    local corners = {}
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        corners[i] = { x = v.px, y = v.py, z = v.pz, nx = v.nx, ny = v.ny, nz = v.nz, u = v.uvx, v = v.uvy }
    end
    ---@type WreckTriangle[]
    local out = {}
    require("Shared.Helpers.MeshIndexData").read(mesh, function(idx, count)
        for i = 0, (tonumber(count) or 0) - 3, 3 do
            out[#out + 1] = {
                a = corners[tonumber(idx[i]) or 0],
                b = corners[tonumber(idx[i + 1]) or 0],
                c = corners[tonumber(idx[i + 2]) or 0],
            }
        end
    end)
    return out
end

---@param a WreckCorner
---@param b WreckCorner
---@return number
local function apart(a, b)
    local x, y, z = a.x - b.x, a.y - b.y, a.z - b.z
    return x * x + y * y + z * z
end

---@param a WreckCorner
---@param b WreckCorner
---@return WreckCorner
local function between(a, b)
    return {
        x = (a.x + b.x) / 2, y = (a.y + b.y) / 2, z = (a.z + b.z) / 2,
        nx = (a.nx + b.nx) / 2, ny = (a.ny + b.ny) / 2, nz = (a.nz + b.nz) / 2,
        u = (a.u + b.u) / 2, v = (a.v + b.v) / 2,
    }
end

--- The triangles with their long edges halved until none that a break might
--- reach is over `edge`.
---@param tris WreckTriangle[]
---@param edge number
---@param breakAt fun(x: number, y: number, z: number): integer, number
---@param burnt number how far from a break its plating is burnt
---@return WreckTriangle[]
local function facet(tris, edge, breakAt, burnt)
    local limit = edge * edge
    ---@type WreckTriangle[]
    local out = {}
    local stack = tris
    while #stack > 0 do
        local t = table.remove(stack)
        if not t then break end
        local a, b, c = t.a, t.b, t.c
        local ab, bc, ca = apart(a, b), apart(b, c), apart(c, a)
        local longest = max(ab, bc, ca)
        local whole = longest <= limit
        if not whole then
            local _, near = breakAt((a.x + b.x + c.x) / 3, (a.y + b.y + c.y) / 3, (a.z + b.z + c.z) / 3)
            whole = near > sqrt(longest) * 0.7 + burnt
        end
        if whole or #out + #stack > MAX_TRIANGLES then
            out[#out + 1] = t
        elseif longest == ab then
            local m = between(a, b)
            stack[#stack + 1] = { a = a, b = m, c = c }
            stack[#stack + 1] = { a = m, b = b, c = c }
        elseif longest == bc then
            local m = between(b, c)
            stack[#stack + 1] = { a = a, b = b, c = m }
            stack[#stack + 1] = { a = a, b = m, c = c }
        else
            local m = between(c, a)
            stack[#stack + 1] = { a = a, b = b, c = m }
            stack[#stack + 1] = { a = m, b = b, c = c }
        end
    end
    return out
end

--- How far a point is behind a cut (its z over the cut's), which wanders.
---@param cut WreckCut
---@param x number
---@param y number
---@param z number
---@param len number
---@return number
local function past(cut, x, y, z, len)
    local k = 1 / (len * 0.05)
    local wander = sin(x * k + cut.phase) + sin(y * k * 1.7 + cut.phase * 2.3) + 0.7 * sin((x - y) * k * 2.9 + cut.phase)
    return z - cut.z - cut.tiltX * x - cut.tiltY * y - wander * len * RAGGED / 2.7
end

---@param rng RNG
---@param turn number the most it turns, radians
---@return number[]
local function randomTurn(rng, turn)
    local yaw, pitch, roll = rng:getUniformRange(-turn, turn), rng:getUniformRange(-turn, turn),
        rng:getUniformRange(-turn, turn) * 1.6
    local cy, sy, cp, sp, cr, sr = cos(yaw), sin(yaw), cos(pitch), sin(pitch), cos(roll), sin(roll)
    return {
        cy * cr + sy * sp * sr, -cy * sr + sy * sp * cr, sy * cp,
        cp * sr, cp * cr, -sp,
        -sy * cr + cy * sp * sr, sy * sr + cy * sp * cr, cy * cp,
    }
end

---@param p WreckPiece
---@param x number
---@param y number
---@param z number
---@return number, number, number
local function place(p, x, y, z)
    local m = p.m
    x, y, z = x - p.cx, y - p.cy, z - p.cz
    return m[1] * x + m[2] * y + m[3] * z + p.cx + p.dx,
        m[4] * x + m[5] * y + m[6] * z + p.cy + p.dy,
        m[7] * x + m[8] * y + m[9] * z + p.cz + p.dz
end

--- Break a hull up.
---@param parts MeshWithMaterial[] the hull's render parts (they are only read), the hull itself first
---@param seed GameSeed
---@param size number|nil how much bigger to make it (1)
---@return MeshWithMaterial[]
function HullWreck.build(parts, seed, size)
    size = size or 1
    local Materials = require("Shared.Registries.Materials")
    local rng = RNG.Create(seed)
    local hullPart = parts[1]
    if not hullPart then return {} end

    ---@type WreckTriangle[][]
    local tris = {}
    ---@type number, number, number
    local bow, stern, beam = math.huge, -math.huge, 0
    for i, part in ipairs(parts) do
        tris[i] = trianglesOf(part.mesh)
        for _, t in ipairs(tris[i]) do
            bow, stern = min(bow, t.a.z), max(stern, t.a.z)
            beam = max(beam, abs(t.a.x))
        end
    end
    local len = stern - bow
    if len <= 0 then return {} end

    -- Where it broke: across, in two places, or three for a long hull
    local cutCount = len > beam * 6 and 3 or 2
    ---@type WreckCut[]
    local cuts = {}
    for i = 1, cutCount do
        cuts[i] = {
            z = bow + len * (i / (cutCount + 1) + rng:getUniformRange(-0.06, 0.06)),
            tiltX = rng:getUniformRange(-0.35, 0.35), tiltY = rng:getUniformRange(-0.5, 0.5),
            phase = rng:getUniformRange(0, 6.28),
        }
    end
    -- and what was blown out of it
    ---@type WreckHole[]
    local holes = {}
    local skin = tris[1] or {}
    for i = 1, 4 do
        local t = skin[rng:getInt(1, max(1, #skin))]
        if t then holes[i] = { x = t.a.x, y = t.a.y, z = t.a.z, r = len * rng:getUniformRange(0.045, 0.10) } end
    end

    ---@type WreckPiece[]
    local pieces = {}
    for i = 1, cutCount + 1 do
        local fore = cuts[i - 1] and cuts[i - 1].z or bow
        local aft = cuts[i] and cuts[i].z or stern
        local along = i - (cutCount + 2) / 2
        pieces[i] = {
            m = randomTurn(rng, 0.10 + 0.14 * abs(along)),
            cx = 0, cy = 0, cz = (fore + aft) / 2,
            dx = rng:getUniformRange(-0.07, 0.07) * len, dy = rng:getUniformRange(-0.07, 0.07) * len,
            dz = along * GAP * len,
        }
    end

    --- The piece a point is of, and how far it is from the nearest break
    --- (below 0: it is gone).
    ---@param x number
    ---@param y number
    ---@param z number
    ---@return integer piece, number distance
    local function breakAt(x, y, z)
        local piece, near = 1, math.huge
        for _, cut in ipairs(cuts) do
            local d = past(cut, x, y, z, len)
            if d > 0 then piece = piece + 1 end
            near = min(near, abs(d) - len * 0.008)
        end
        for _, h in ipairs(holes) do
            local dx, dy, dz = x - h.x, y - h.y, z - h.z
            local r = h.r * (1 + 0.28 * sin(dx * 40 / len + dy * 63 / len) + 0.2 * sin(dz * 71 / len))
            near = min(near, sqrt(dx * dx + dy * dy + dz * dz) - r)
        end
        return piece, near
    end

    --- A corner put where its piece has gone; `inward` moves it in off the
    --- plating and turns it to face inside.
    ---@param mesh Mesh
    ---@param c WreckCorner
    ---@param piece WreckPiece
    ---@param ao number
    ---@param inward number
    local function addCorner(mesh, c, piece, ao, inward)
        local x, y, z = place(piece, c.x - c.nx * inward, c.y - c.ny * inward, c.z - c.nz * inward)
        local m, s = piece.m, inward > 0 and -1 or 1
        mesh:addVertex(x * size, y * size, z * size,
            (m[1] * c.nx + m[2] * c.ny + m[3] * c.nz) * s,
            (m[4] * c.nx + m[5] * c.ny + m[6] * c.nz) * s,
            (m[7] * c.nx + m[8] * c.ny + m[9] * c.nz) * s, ao, c.v)
    end

    local inside, ember = MeshBuilder.new(), MeshBuilder.new()
    local innerMesh = inside:getMesh()
    ---@type { mesh: Mesh|MeshBuilder, material: MaterialInstance }[]
    local out = {}
    -- The plating's points round each break, for what shows inside: [cut][side]
    ---@type WreckCorner[][][]
    local rims = {}
    for i = 1, cutCount do rims[i] = { {}, {} } end

    for i, part in ipairs(parts) do
        local kind = part.material.type
        -- (its lights are out)
        if kind ~= Materials.DriveGlow and kind ~= Materials.DebugColor and kind ~= Materials.Beacon then
            local mesh = Mesh.Create()
            for _, t in ipairs(facet(tris[i], len * FACET, breakAt, len * SCORCH)) do
                local a, b, c = t.a, t.b, t.c
                local at, near = breakAt((a.x + b.x + c.x) / 3, (a.y + b.y + c.y) / 3, (a.z + b.z + c.z) / 3)
                -- Beside a break some of the plating has gone too
                if near > 0 and (near > len * 0.02 or rng:getUniform() < 0.6) then
                    local piece = pieces[at] or pieces[1]
                    local base = mesh:getVertexCount()
                    for _, corner in ipairs({ a, b, c }) do
                        local burnt = 1
                        if near < len * SCORCH * 1.5 then
                            local _, d = breakAt(corner.x, corner.y, corner.z)
                            burnt = min(1, max(0, d / (len * SCORCH)))
                        end
                        addCorner(mesh, corner, piece, corner.u * (0.16 + 0.70 * burnt * burnt), 0)
                    end
                    mesh:addTri(base, base + 1, base + 2)
                    if i == 1 and near < len * INSIDE then
                        base = innerMesh:getVertexCount()
                        for _, corner in ipairs({ a, c, b }) do addCorner(innerMesh, corner, piece, 0.22, len * THICK) end
                        innerMesh:addTri(base, base + 1, base + 2)
                    end
                    if i == 1 and near < len * 0.05 then
                        for k, cut in ipairs(cuts) do
                            local d = past(cut, a.x, a.y, a.z, len)
                            if abs(d) < len * 0.06 then
                                local rim = rims[k][d > 0 and 2 or 1]
                                rim[#rim + 1] = a
                            end
                        end
                    end
                end
            end
            out[#out + 1] = { mesh = mesh, material = part.material }
        end
    end

    -- Behind each break: a torn bulkhead across the hull, its frames bent out
    -- of the wound, and here and there something still burning
    for k = 1, cutCount do
        for side = 1, 2 do
            local rim, piece = rims[k][side], pieces[k + side - 1]
            local back = (side == 1 and -1 or 1) * len
            if #rim >= 6 and piece then
                local cx, cy, cz = 0, 0, 0
                for _, p in ipairs(rim) do cx, cy, cz = cx + p.x / #rim, cy + p.y / #rim, cz + p.z / #rim end
                -- its outline: the furthest of the rim in each direction
                local SPOKES = 14
                ---@type number[]
                local reach = {}
                for s = 1, SPOKES do reach[s] = 0 end
                for _, p in ipairs(rim) do
                    local s = math.floor((math.atan2(p.y - cy, p.x - cx) / (2 * math.pi) + 0.5) * SPOKES) % SPOKES + 1
                    reach[s] = max(reach[s], sqrt((p.x - cx) ^ 2 + (p.y - cy) ^ 2))
                end
                ---@param s integer
                ---@param share number
                ---@param z number
                ---@return number[]
                local function spoke(s, share, z)
                    s = (s - 1) % SPOKES + 1
                    local r = reach[s]
                    if r == 0 then r = min(reach[s % SPOKES + 1], reach[(s - 2) % SPOKES + 1]) end
                    local ang = ((s - 0.5) / SPOKES - 0.5) * 2 * math.pi
                    local x, y, zz = place(piece, cx + cos(ang) * r * share, cy + sin(ang) * r * share, z)
                    return { x * size, y * size, zz * size }
                end
                for deck = 1, 2 do
                    local z = cz + back * (0.02 + 0.055 * deck)
                    local mx, my, mz = place(piece, cx, cy, z)
                    local mid = { mx * size, my * size, mz * size }
                    for s = 1, SPOKES do
                        if deck == 2 or rng:getUniform() < 0.62 then
                            local p, q = spoke(s, 0.90, z), spoke(s + 1, 0.90, z)
                            inside:addTri(mid, p, q, 0.34)
                            inside:addTri(mid, q, p, 0.34)
                        end
                    end
                end
                for _ = 1, 9 do
                    local s = rng:getInt(1, SPOKES)
                    local share = rng:getUniformRange(0.35, 0.9)
                    local from = spoke(s, share, cz + back * 0.08)
                    local to = spoke(s, share * rng:getUniformRange(0.75, 1.15),
                        cz - back * rng:getUniformRange(-0.01, 0.06))
                    inside:addStrut(from, to, len * size * rng:getUniformRange(0.0025, 0.006), { sides = 4, ao = 0.5 })
                end
                for _ = 1, 3 do
                    local s = rng:getInt(1, SPOKES)
                    local share, z = rng:getUniformRange(0.2, 0.8), cz + back * 0.068
                    ember:addStrut(spoke(s, share, z), spoke(s + 1, share * 0.9, z),
                        len * size * 0.0022, { sides = 3 })
                end
            end
        end
    end

    -- Shards, thickest where it came apart
    local shards = MeshBuilder.new()
    for i = 1, 22 do
        local cut = cuts[(i - 1) % cutCount + 1]
        local side = rng:getUniformRange(0, 6.28)
        local out2 = beam * 0.3 + len * 0.22 * rng:getUniform()
        local r = len * 0.004 + len * 0.022 * rng:getUniform() ^ 3
        shards:addBox({
            cos(side) * out2 * size, sin(side) * out2 * 0.7 * size,
            (cut.z + len * rng:getUniformRange(-0.16, 0.16)) * size,
        }, { r * size, r * rng:getUniformRange(0.12, 0.3) * size, r * rng:getUniformRange(0.5, 1.6) * size }, {
            ao = 0.42, yaw = side, pitch = rng:getUniformRange(-1.5, 1.5), roll = rng:getUniformRange(-1.5, 1.5),
        })
    end

    out[#out + 1] = { mesh = shards, material = hullPart.material }
    out[#out + 1] = { mesh = inside, material = MeshBuilder.trimMaterial("01", { 0.16, 0.15, 0.15, 0.5 }) }
    out[#out + 1] = { mesh = ember, material = MeshBuilder.emissiveMaterial(0.95, 0.36, 0.10) }
    return MeshBuilder.assemble(out)
end

-- How many ways each hull breaks up
local WAYS = 3

--- Wrecks made, by the hull part list they are of: ships share their hull's
--- list, so its wrecks go when the last ship and the cache let go of it.
---@type table<MeshWithMaterial[], table<integer, MeshWithMaterial[]>>
local made = setmetatable({}, { __mode = "k" })

--- A ship's wreck, one of the few ways its hull breaks up, made once each.
---@param parts MeshWithMaterial[]
---@param seed GameSeed
---@return MeshWithMaterial[]
function HullWreck.of(parts, seed)
    local ways = made[parts]
    if not ways then
        ways = {}
        made[parts] = ways
    end
    local way = math.floor(tonumber(seed) or 0) % WAYS + 1
    local wreck = ways[way]
    if not wreck then
        wreck = HullWreck.build(parts, way * 7919)
        ways[way] = wreck
    end
    return wreck
end

return HullWreck
