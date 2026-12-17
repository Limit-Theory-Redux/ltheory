--- The light maps of a world's settlements (doc/script/colonies.md, "City lights"): each one's streets
--- grown as a road graph on a worker (`CityLightsWorker.lua`) and the lamps along them baked into a map
--- of its light (sodium and white) and its nearest road, a tile each in an atlas with mips the planet
--- shader reads (include/city_lights). `plan` sends a world's maps to be made; `collect` takes the maps
--- that have come and returns the plans whose atlas is complete, for their material to be given it
--- (`PlanetMaterials.settlements`).
---
--- Its streets are grown on its world's ground: each settlement's heights are read back from the GPU
--- first (`PlanetHeight`, the one height function the terrain is drawn with), over its map, and handed
--- to its worker. Its streets stay on disk as its plan (`streets`), for what is built along them.
---
--- A settlement's map is in its streets' frame (its tangent plane turned by its heading, `axes`),
--- centred on it, `EXTENT` of its radius out (its arms run out along its highways). Until its atlas
--- comes, and from far off, the shader draws it as a point of the same light (its record's brightness).
local ffi = require("ffi")
local PlanetHeight = require('Modules.CelestialObjects.PlanetHeight')

local CityLights = {}

local WORKER_NAME   = "CityLightsWorker"
local WORKER_SCRIPT = "script/Modules/Colonies/CityLightsWorker.lua"
local WORKER_COUNT  = 2
-- A map's half-width as a share of its settlement's radius, the size of its texels (km) and the bounds
-- of its texels a side (a power of two).
local EXTENT = 2.0
local TEXEL_KM = 0.04
local MIN_TEXELS, MAX_TEXELS = 64, 1024
-- The largest atlas a world's maps take (texels a side): past it, all but the largest maps are made
-- coarser, halving their texels a side at a time.
local MAX_ATLAS = 2048
-- A map's light per unit, against the lots' and lamps' units the worker counts (`LIGHT_SCALE` bytes per
-- unit): the radiance of a unit of light over a km², times this (km²).
local LIGHT_SCALE = 12
CityLights.UNIT_KM2 = 0.0007
-- Its ground's heights over a map: their spacing (km) and the bounds of their texels a side.
local GROUND_KM = 0.1
-- The finest relief its streets follow (km): the ground is read for a footprint no finer, so its streets climb its
-- landforms, not each bump the close-up ground shows (include/planet_height's detail fades by footprint).
local GROUND_FOOT_KM = 0.4
local MIN_GROUND, MAX_GROUND = 32, 192
-- Height requests started a frame, at most.
local GROUND_PER_FRAME = 4

local workerId, folder
local nextFile = 0
---Tasks sent and not yet taken, by task id: { plan, record, path, size }.
---@type table<integer, table>
local pending = {}
local sent = 0
---Plans with tiles still waiting for their ground.
---@type CityLightsPlan[]
local plans = {}

local function worker()
    if not workerId then
        workerId = TaskQueue:startWorker(WORKER_NAME, WORKER_SCRIPT, WORKER_COUNT)
        assert(workerId, "CityLights: the light workers did not start")
    end
    return workerId
end

---Where maps cross, made once.
local function scratch()
    if not folder then
        folder = (Config.paths and Config.paths.files or './') .. 'cities/'
        Directory.Create(folder)
    end
    nextFile = nextFile + 1
    return folder .. string.format("lights-%d.bin", nextFile)
end

local function nextPow2(x)
    local p = 1
    while p < x do p = p * 2 end
    return p
end

---The axes of a settlement's streets at the unit direction `c`, turned by `heading` (as the shader's
---`streetAxes`).
---@return number[] e, number[] f
function CityLights.axes(c, heading)
    local up = math.abs(c[2]) > 0.9 and { 1, 0, 0 } or { 0, 1, 0 }
    local ex, ey, ez = up[2] * c[3] - up[3] * c[2], up[3] * c[1] - up[1] * c[3], up[1] * c[2] - up[2] * c[1]
    local l = math.sqrt(ex * ex + ey * ey + ez * ez)
    ex, ey, ez = ex / l, ey / l, ez / l
    local fx, fy, fz = c[2] * ez - c[3] * ey, c[3] * ex - c[1] * ez, c[1] * ey - c[2] * ex
    local ch, sh = math.cos(heading), math.sin(heading)
    return { ex * ch + fx * sh, ey * ch + fy * sh, ez * ch + fz * sh },
        { fx * ch - ex * sh, fy * ch - ey * sh, fz * ch - ez * sh }
end

---The directions (radians, in its streets' frame) its highways leave a settlement in.
local function bearings(index, r, roads, records)
    local out = {}
    local c = { r.x, r.y, r.z }
    local e, f = CityLights.axes(c, r.heading)
    for _, road in ipairs(roads or {}) do
        local other = road.a == index and records[road.b] or road.b == index and records[road.a] or nil
        if other then
            local p = { other.x, other.y, other.z }
            local d = p[1] * c[1] + p[2] * c[2] + p[3] * c[3]
            local t = { p[1] - c[1] * d, p[2] - c[2] * d, p[3] - c[3] * d }
            out[#out + 1] = math.atan(t[1] * f[1] + t[2] * f[2] + t[3] * f[3], t[1] * e[1] + t[2] * e[2] + t[3] * e[3])
        end
    end
    return out
end

---Places tiles (each a power of two a side) in a square atlas, the largest first, each at a multiple
---of its size (so its mips never take in a neighbour's): returns the atlas's side.
local function pack(tiles)
    table.sort(tiles, function(a, b) return a.size > b.size end)
    local area = 0
    for _, t in ipairs(tiles) do area = area + t.size * t.size end
    local side = nextPow2(math.max(tiles[1] and tiles[1].size or 1, math.ceil(math.sqrt(area))))
    while true do
        -- Free squares by size: start with the whole atlas, split as needed.
        local free = { { x = 0, y = 0, size = side } }
        local ok = true
        for _, t in ipairs(tiles) do
            local best
            for i, f in ipairs(free) do
                if f.size >= t.size and (not best or f.size < free[best].size) then best = i end
            end
            if not best then ok = false break end
            local f = table.remove(free, best)
            while f.size > t.size do
                local h = f.size / 2
                free[#free + 1] = { x = f.x + h, y = f.y, size = h }
                free[#free + 1] = { x = f.x, y = f.y + h, size = h }
                free[#free + 1] = { x = f.x + h, y = f.y + h, size = h }
                f = { x = f.x, y = f.y, size = h }
            end
            t.x, t.y = f.x, f.y
        end
        if ok then return side end
        side = side * 2
    end
end

---The settlement a centre (`kind` 1) lies in: the nearest town of its colony whose radius it is inside.
local function parentOf(c, records)
    local best, bestD
    for index, r in ipairs(records) do
        if r.kind == 0 and r.colony == c.colony then
            local d = math.acos(math.max(-1, math.min(1, r.x * c.x + r.y * c.y + r.z * c.z)))
            if d < r.radius * 1.2 and (not bestD or d < bestD) then best, bestD = index, d end
        end
    end
    return best
end

---@class CityLightsPlan
---@field records SettlementRecord[] the world's settlements; each given its map's place once the atlas
---  is complete (`map`, `tile`, `extent`, `texel`, `flux`, `radianceScale`)
---@field tiles table[] each map's place in the atlas: { record, size, x, y }
---@field side integer the atlas's texels a side
---@field atlas ffi.cdata*|nil the atlas's bytes (RGBA8) while maps come
---@field texture Tex2D|nil the atlas, once complete
---@field waiting integer maps not yet come
---@field dropped boolean|nil

---Sends a world's settlements' maps to be made. Not blocking.
---@param records SettlementRecord[]
---@param roads SettlementRoad[]|nil the highways between them (their arms run out along them)
---@param radiusKm number the world's radius
---@param look PlanetLookValues|nil its terrain's look (nil: flat land)
---@return CityLightsPlan
function CityLights.plan(records, roads, radiusKm, look)
    local plan = { records = records, tiles = {}, waiting = 0, radiusKm = radiusKm, look = look }
    local byIndex = {}
    for index, r in ipairs(records) do
        if r.kind == 0 then
            local extentKm = EXTENT * r.radius * radiusKm
            local size = math.max(MIN_TEXELS, math.min(MAX_TEXELS, nextPow2(2 * extentKm / TEXEL_KM)))
            local tile = { record = r, index = index, size = size, extentKm = extentKm, centres = {} }
            plan.tiles[#plan.tiles + 1] = tile
            byIndex[index] = tile
        end
    end
    if #plan.tiles == 0 then return plan end
    -- Each centre a peak of its settlement's density (km, in its streets' frame); its map holds its light.
    for _, c in ipairs(records) do
        local parent = c.kind == 1 and parentOf(c, records)
        if parent then
            local tile, p = byIndex[parent], records[parent]
            local e, f = CityLights.axes({ p.x, p.y, p.z }, p.heading)
            local t = { c.x - p.x, c.y - p.y, c.z - p.z }
            tile.centres[#tile.centres + 1] = {
                x = (t[1] * e[1] + t[2] * e[2] + t[3] * e[3]) * radiusKm,
                y = (t[1] * f[1] + t[2] * f[2] + t[3] * f[3]) * radiusKm,
                decay = c.decay * radiusKm, weight = c.brightness / math.max(p.brightness, 1e-6),
            }
            c.within = tile
        end
    end
    plan.side = pack(plan.tiles)
    while plan.side > MAX_ATLAS do
        local largest = plan.tiles[1]
        local coarsened = false
        for i = 2, #plan.tiles do
            local tile = plan.tiles[i]
            if tile.size > MIN_TEXELS then tile.size, coarsened = tile.size / 2, true end
        end
        if not coarsened and largest.size > MIN_TEXELS then largest.size = largest.size / 2 end
        plan.side = pack(plan.tiles)
    end
    plan.atlas = ffi.new("uint8_t[?]", plan.side * plan.side * 4)
    for _, tile in ipairs(plan.tiles) do
        local r = tile.record
        tile.task = {
            seed = math.floor(math.abs(r.x * 7919 + r.y * 104729 + r.z * 1299709) * 1e4) % 2147483646,
            radius = r.radius * radiusKm, decay = r.decay * radiusKm, culture = r.culture,
            bearings = bearings(tile.index, r, roads, records), centres = tile.centres, size = tile.size,
            extent = tile.extentKm,
        }
        plan.waiting = plan.waiting + 1
        sent = sent + 1
    end
    plans[#plans + 1] = plan
    return plan
end

---The patch of its world's cube a tile's ground is read from: the face its centre is on, over the
---tile's corners (its face's gnomonic plane holds them all, however near an edge).
local function groundPatch(plan, tile)
    local r, R = tile.record, plan.radiusKm
    local c = { r.x, r.y, r.z }
    local best, face = -math.huge, 1
    for i, f in ipairs(PlanetHeight.FACES) do
        local t = c[1] * f.look.x + c[2] * f.look.y + c[3] * f.look.z
        if t > best then best, face = t, i end
    end
    local f = PlanetHeight.FACES[face]
    local right = f.up:cross(f.look):normalize()
    local look, up = { f.look.x, f.look.y, f.look.z }, { f.up.x, f.up.y, f.up.z }
    local rt = { right.x, right.y, right.z }
    local e, g = CityLights.axes(c, r.heading)
    local u0, v0, u1, v1 = math.huge, math.huge, -math.huge, -math.huge
    local ext = tile.extentKm / R
    for _, sx in ipairs({ -1, 1 }) do
        for _, sy in ipairs({ -1, 1 }) do
            local d = {}
            for k = 1, 3 do d[k] = c[k] + (e[k] * sx + g[k] * sy) * ext end
            local t = d[1] * look[1] + d[2] * look[2] + d[3] * look[3]
            local u = ((d[1] * rt[1] + d[2] * rt[2] + d[3] * rt[3]) / t + 1) * 0.5
            local v = (-(d[1] * up[1] + d[2] * up[2] + d[3] * up[3]) / t + 1) * 0.5
            u0, v0, u1, v1 = math.min(u0, u), math.min(v0, v), math.max(u1, u), math.max(v1, v)
        end
    end
    local n = math.max(MIN_GROUND, math.min(MAX_GROUND, math.ceil(2 * tile.extentKm / GROUND_KM)))
    local rect = { x = u0, y = v0, w = u1 - u0, h = v1 - v0 }
    return face, rect, n, { look = look, right = rt, up = up, c = c, e = e, f = g }
end

---Starts reading tiles' ground and sends the tiles whose ground has come to be made.
local function advance(plan, budget)
    local look = plan.look
    for _, tile in ipairs(plan.tiles) do
        if tile.task then
            local ground
            if look then
                if not tile.request then
                    if budget <= 0 then goto next end
                    budget = budget - 1
                    local face, rect, n, axes = groundPatch(plan, tile)
                    tile.request = PlanetHeight.request(look, face, rect, n,
                        math.max(2 * tile.extentKm / n, GROUND_FOOT_KM) / plan.radiusKm)
                    tile.axes, tile.rect = axes, rect
                end
                local got = PlanetHeight.poll(tile.request)
                if got == nil then goto next end
                if got then
                    local a = tile.axes
                    ground = {
                        heights = got.heights, n = got.n, rect = tile.rect, look = a.look, right = a.right,
                        up = a.up, c = a.c, e = a.e, f = a.f, radius = plan.radiusKm,
                        relief = PlanetHeight.scale(look) * plan.radiusKm, sea = (look.ocean or 0) > 0,
                    }
                else
                    Log.Warn("CityLights: a settlement's ground was not read; its streets are grown on flat land")
                end
            end
            local task = tile.task
            task.ground, task.path = ground, scratch()
            local taskId = TaskQueue:sendTask(worker(), task)
            assert(taskId, "CityLights: the light task was not sent")
            pending[taskId] = { plan = plan, tile = tile, path = task.path }
            tile.task, tile.request, tile.axes = nil, nil, nil
        end
        ::next::
    end
    return budget
end

---Forgets a plan: its maps still to come are thrown away.
---@param plan CityLightsPlan|nil
function CityLights.drop(plan)
    if plan and not plan.dropped then
        plan.dropped = true
        plan.atlas = nil
        for _, tile in ipairs(plan.tiles) do
            -- Tiles not yet sent are not coming.
            if tile.task then
                tile.task, tile.request = nil, nil
                plan.waiting, sent = plan.waiting - 1, sent - 1
            end
            if tile.streets then os.remove(tile.streets) end
        end
    end
end

---A settlement's streets, as its worker grew them (nil until its map has come): the file of their
---float32 seven-tuples (its ends' x, y in km in its streets' frame, `axes`, and their ground's height in
---km above the sea, then its tier: 1 an avenue, 2 a collector, 3 a local street) and their count.
---@param record SettlementRecord
---@return string|nil path, integer|nil count
function CityLights.streets(record)
    local tile = record.lightTile
    if tile and tile.streets then return tile.streets, tile.streetCount end
    return nil
end

---Maps sent and not yet come, over every plan.
---@return integer
function CityLights.pending()
    return sent
end

---Copies a map's bytes into its place in its plan's atlas.
local function place(plan, tile, bytes)
    local size = tile.size
    local row = ffi.new("uint8_t[?]", size * 4)
    bytes:rewind()
    for j = 0, size - 1 do
        bytes:read(row, size * 4)
        ffi.copy(plan.atlas + ((tile.y + j) * plan.side + tile.x) * 4, row, size * 4)
    end
end

---Gives a plan's records their maps' places, and makes its atlas.
local function complete(plan)
    local side, R = plan.side, plan.radiusKm
    for _, tile in ipairs(plan.tiles) do
        local r = tile.record
        local texelKm = 2 * tile.extentKm / tile.size
        r.map, r.extent, r.lightTile = tile.light ~= nil, tile.extentKm / R, tile
        r.tileU, r.tileV, r.tileSize = tile.x / side, tile.y / side, tile.size / side
        r.lodMax = math.log(tile.size) / math.log(2)
        r.texel = texelKm / R
        r.radianceScale = 255 / LIGHT_SCALE * CityLights.UNIT_KM2 / (texelKm * texelKm)
        if tile.light then
            -- Its light as a point from afar: the map's whole light.
            r.flux = tile.light * CityLights.UNIT_KM2 / (R * R)
            r.brightness = r.flux / (2 * math.pi * r.decay * r.decay)
        end
    end
    -- A centre's light is its settlement's map's now.
    for _, r in ipairs(plan.records) do
        if r.kind == 1 and r.within and r.within.light then r.brightness = 0 end
    end
    plan.texture = Tex2D.Create(side, side, TexFormat.RGBA8, { mips = true })
    plan.texture:setDataBytes(Bytes.FromData(plan.atlas, side * side * 4), PixelFormat.RGBA, DataFormat.U8)
    plan.texture:genMipmap()
    plan.atlas = nil
end

---Takes every map that has come into its plan's atlas.
---@return CityLightsPlan[] the plans whose atlas is now complete
function CityLights.collect()
    local budget = GROUND_PER_FRAME
    for i = #plans, 1, -1 do
        local plan = plans[i]
        if not plan.dropped then budget = advance(plan, budget) end
        local waitingGround = false
        for _, tile in ipairs(plan.tiles) do
            if tile.task then waitingGround = true end
        end
        if plan.dropped or not waitingGround then table.remove(plans, i) end
    end
    if not workerId then return {} end
    local done = {}
    while true do
        local taskId, value, err = TaskQueue:nextTaskResult(workerId)
        if not taskId then break end
        local job = pending[taskId]
        pending[taskId] = nil
        if job then
            sent = sent - 1
            local plan = job.plan
            plan.waiting = plan.waiting - 1
            if err then
                Log.Warn("CityLights: a light map failed: %s", tostring(err))
            elseif not plan.dropped then
                local bytes = Bytes.Load(job.path)
                if bytes and type(value) == "table" then
                    place(plan, job.tile, bytes)
                    job.tile.light = value.light
                    job.tile.streets, job.tile.streetCount = job.path .. ".roads", value.streets
                end
            end
            os.remove(job.path)
            if plan.dropped then os.remove(job.path .. ".roads") end
            if plan.waiting == 0 and not plan.dropped then
                complete(plan)
                done[#done + 1] = plan
            end
        end
    end
    return done
end

return CityLights
