-- The drawn ground of one terrain body, where something flies over it: tiles of the terrain's own heights
-- (`PlanetTerrain.requestGround`), read back a few frames after they are asked for, shared by everything over
-- them and reused. Positions are unit directions in the body's frame; heights are altitudes in body radii
-- above the sphere.
local PlanetTerrain = require("Modules.CelestialObjects.PlanetTerrain")
local PlanetHeight  = require("Modules.CelestialObjects.PlanetHeight")
local ScaleConfig   = require("Config.Gen.UniverseScaleConfig")

local N, BORDER, TILE = PlanetTerrain.N, PlanetTerrain.BORDER, PlanetTerrain.TILE
-- The finest spacing of the heights (metres), as close as the drawn ground's colliders.
local FINEST_M = 4.0
-- Tiles kept a body.
local KEEP = 128
-- How many levels finer or coarser than the one asked for a held tile may stand in.
local NEAR_LEVELS = 8

---@class PlanetGround
---@overload fun(self: PlanetGround, look: PlanetLookValues, radius: gameunit): PlanetGround class internal
---@overload fun(look: PlanetLookValues, radius: gameunit): PlanetGround class external
local PlanetGround = Class("PlanetGround", function(self, look, radius)
    self.look, self.radius = look, radius
    self.relief = PlanetHeight.terrainScale(look)
    -- Under seas the ground stops at the water's surface; elsewhere it goes as deep as it goes.
    self.floor = (look.ocean or 0) > 0 and 0 or -math.huge
    ---@type table<number, { request: table|nil, bytes: Bytes|nil, used: integer }>
    self.tiles = {}
    self.pending = {}
    self.count = 0
    self.frame = 0
end)

---The radius (game units) that no ground rises above.
---@return gameunit
function PlanetGround:ceiling()
    return self.radius * (1 + self.relief)
end

---The coarsest tile level whose heights are at most `spacing` game units apart, no finer than the colliders'.
---@param spacing gameunit
---@return integer
function PlanetGround:levelFor(spacing)
    spacing = math.max(spacing, ScaleConfig:toGameUnits(FINEST_M, "starSystem"))
    -- A level-L tile spans 2 / 2^L of a face, about as many radii.
    return math.max(0, math.ceil(math.log(2 * self.radius / (N * spacing)) / math.log(2)))
end

---The tile of `level` over a unit direction: its key, and where the direction lies on it (in vertices).
local function locate(x, y, z, level)
    local face, u, v = PlanetHeight.faceOf(x, y, z)
    local wide = 2 ^ level
    local ix = math.max(0, math.min(math.floor(u * wide), wide - 1))
    local iy = math.max(0, math.min(math.floor(v * wide), wide - 1))
    local key = ((face * 32 + level) * 1048576 + ix) * 1048576 + iy
    return key, face, ix, iy, (u * wide - ix) * N, (v * wide - iy) * N
end

---Asks for the tile of `level` over a unit direction, unless it is held or on its way; `budget` holds how
---many more may be drawn now, in `budget[1]`.
---@param budget integer[]
function PlanetGround:want(x, y, z, level, budget)
    local key, face, ix, iy = locate(x, y, z, level)
    local tile = self.tiles[key]
    if tile then
        tile.used = self.frame
        return
    end
    if budget[1] <= 0 then return end
    budget[1] = budget[1] - 1
    tile = { key = key, request = PlanetTerrain.requestGround(self.look, self.relief, face, level, ix, iy),
        used = self.frame }
    self.tiles[key] = tile
    self.pending[#self.pending + 1] = tile
    self.count = self.count + 1
end

---Gives up every tile and returns the reads still under way, for their owner to see in.
---@return table[] requests
function PlanetGround:drop()
    local requests = {}
    for _, tile in ipairs(self.pending) do requests[#requests + 1] = tile.request end
    self.tiles, self.pending, self.count = {}, {}, 0
    return requests
end

---Takes in the tiles that have arrived and gives up the least recently used past what is kept.
function PlanetGround:update()
    for i = #self.pending, 1, -1 do
        local tile = self.pending[i]
        local bytes = PlanetTerrain.pollGround(tile.request)
        if bytes ~= nil then
            tile.bytes, tile.request = bytes or nil, nil
            table.remove(self.pending, i)
            -- A failed read is asked for again when wanted.
            if not bytes then
                self.tiles[tile.key] = nil
                self.count = self.count - 1
            end
        end
    end
    while self.count > KEEP do
        local oldest, when = nil, math.huge
        for key, tile in pairs(self.tiles) do
            if not tile.request and tile.used < when then oldest, when = key, tile.used end
        end
        if not oldest then return end
        self.tiles[oldest] = nil
        self.count = self.count - 1
    end
end

---The altitude of a tile's vertex `i`, `j` (0..N).
function PlanetGround:vertex(bytes, i, j)
    bytes:setCursor(8 * ((j + BORDER) * TILE + i + BORDER))
    return math.max(bytes:readF32(), self.floor)
end

---The point of the ground over a face's `u`, `v` at altitude `alt`, in body radii.
local function point(face, u, v, alt)
    local d = PlanetHeight.direction(face, u, v)
    return d.x * (1 + alt), d.y * (1 + alt), d.z * (1 + alt)
end

---The held tile over a unit direction whose level is nearest `level`, coarser before finer.
function PlanetGround:tileAt(x, y, z, level)
    for step = 0, NEAR_LEVELS do
        for _, l in ipairs({ level - step, level + step }) do
            if l >= 0 then
                local key, face, ix, iy, s, t = locate(x, y, z, l)
                local tile = self.tiles[key]
                if tile and tile.bytes then
                    tile.used = self.frame
                    return tile, l, face, ix, iy, s, t
                end
            end
        end
    end
    return nil
end

---The ground's altitude over a unit direction and its unit normal there, from the held tile nearest `level`;
---nil while none is.
---@return number|nil altitude
---@return number|nil nx
---@return number|nil ny
---@return number|nil nz
function PlanetGround:sample(x, y, z, level)
    local tile, l, face, ix, iy, s, t = self:tileAt(x, y, z, level)
    if not tile then return nil end
    local i = math.max(0, math.min(math.floor(s), N - 1))
    local j = math.max(0, math.min(math.floor(t), N - 1))
    local fx, fy = s - i, t - j
    local a, b = self:vertex(tile.bytes, i, j), self:vertex(tile.bytes, i + 1, j)
    local c, d = self:vertex(tile.bytes, i, j + 1), self:vertex(tile.bytes, i + 1, j + 1)
    local alt = (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
    -- The normal from the cell's slopes along the tile's two ways.
    local wide = N * 2 ^ l
    local u, v = (ix * N + i) / wide, (iy * N + j) / wide
    local px, py, pz = point(face, u, v, a)
    local qx, qy, qz = point(face, u + 1 / wide, v, a + 0.5 * (b - a + d - c))
    local rx, ry, rz = point(face, u, v + 1 / wide, a + 0.5 * (c - a + d - b))
    qx, qy, qz = qx - px, qy - py, qz - pz
    rx, ry, rz = rx - px, ry - py, rz - pz
    local nx, ny, nz = qy * rz - qz * ry, qz * rx - qx * rz, qx * ry - qy * rx
    local len = math.sqrt(nx * nx + ny * ny + nz * nz)
    if nx * x + ny * y + nz * z < 0 then len = -len end
    return alt, nx / len, ny / len, nz / len
end

return PlanetGround
