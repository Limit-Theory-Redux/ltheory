--- A world's climate over its surface: its summary's (`Climate`) temperatures laid over a cube of
--- cells, with its seasons solved cell by cell over its land and sea. Land swings with the year far
--- more than sea, and a coast's sea calms its land, so a continent's heart swings the most.
---
--- Each cell's year is T(t) = mean + Re((re + i im) e^(i omega t)), with t from its northern spring
--- equinox and omega its year's turn. Its mean is at its sea's level; its ground's height cools it
--- (`LAPSE`) where it is read. The seasons are the first harmonic's answer to its starlight, with heat
--- given out linear about its mean and moved between cells by diffusion:
---   (B + i omega C) T1 - div(D grad T1) = -i (1 - albedo) S1
--- with C its land's and its sea's heat capacity by its share of each (`Climate`'s, per cell). It is
--- solved by Gauss-Seidel sweeps, from each cell's own answer without its neighbours.
---
--- Its winds (`ClimateWind`) and its rain (`ClimateRain`) are solved after its seasons, at each of its
--- solstices.
---
--- A tidally locked world has no seasons; its means lie by the angle from its substellar point,
--- `substellar` (a unit direction in its own axes).
---
--- The cells: a cube's `n` x `n` per face in the engine's face order (`PlanetHeight.FACES`), cell
--- (face, i, j) at index (face - 1) n^2 + j n + i + 1, as a face's texels lie.
--- Design: doc/script/climate.md
local Climate = require("Modules.CelestialObjects.Climate")
local ClimateRain = require("Modules.CelestialObjects.ClimateRain")
local ClimateWind = require("Modules.CelestialObjects.ClimateWind")

local ClimateMap = {}

ClimateMap.N = 32 -- cells a face's side
ClimateMap.LAPSE = 0.0065 -- K/m: how much colder the air is a metre higher
-- The seasons' mixing against the mean's diffusion: their contrast of land and sea is carried on the
-- winds (Europe's mild winters, Siberia's harsh ones), which the zonal mean's diffusion leaves out.
ClimateMap.SEASON_MIXING = 3

local FACES = {
    { look = { 1, 0, 0 }, up = { 0, 1, 0 } },
    { look = { -1, 0, 0 }, up = { 0, 1, 0 } },
    { look = { 0, 1, 0 }, up = { 0, 0, -1 } },
    { look = { 0, -1, 0 }, up = { 0, 0, 1 } },
    { look = { 0, 0, 1 }, up = { 0, 1, 0 } },
    { look = { 0, 0, -1 }, up = { 0, 1, 0 } },
}
for _, f in ipairs(FACES) do
    local u, l = f.up, f.look
    f.right = { u[2] * l[3] - u[3] * l[2], u[3] * l[1] - u[1] * l[3], u[1] * l[2] - u[2] * l[1] }
end

---The unit direction at `u`, `v` over face `face` (as `PlanetHeight.direction`; `u`, `v` may lie
---past the face's edge, onto the plane it spans).
local function direction(face, u, v)
    local f = FACES[face]
    local x, y = 2 * u - 1, 2 * v - 1
    local dx = f.look[1] + f.right[1] * x - f.up[1] * y
    local dy = f.look[2] + f.right[2] * x - f.up[2] * y
    local dz = f.look[3] + f.right[3] * x - f.up[3] * y
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    return dx / len, dy / len, dz / len
end

---The cell (its index) of `n` a side that a unit direction falls in.
local function cellOf(n, x, y, z)
    local ax, ay, az = math.abs(x), math.abs(y), math.abs(z)
    local face
    if ax >= ay and ax >= az then
        face = x > 0 and 1 or 2
    elseif ay >= az then
        face = y > 0 and 3 or 4
    else
        face = z > 0 and 5 or 6
    end
    local f = FACES[face]
    local along = x * f.look[1] + y * f.look[2] + z * f.look[3]
    local px = (x * f.right[1] + y * f.right[2] + z * f.right[3]) / along
    local py = -(x * f.up[1] + y * f.up[2] + z * f.up[3]) / along
    local i = math.min(n - 1, math.max(0, math.floor((px + 1) / 2 * n)))
    local j = math.min(n - 1, math.max(0, math.floor((py + 1) / 2 * n)))
    return (face - 1) * n * n + j * n + i + 1
end
ClimateMap.cellOf = cellOf

local grids = {}

---The cells of `n` a side: each's direction and its four neighbours, with 1 / the angle to each
---squared (the Laplacian's weights on the unit sphere).
---@param n integer
---@return table
function ClimateMap.grid(n)
    if grids[n] then return grids[n] end
    local grid = { n = n, count = 6 * n * n, x = {}, y = {}, z = {}, near = {}, weight = {} }
    for face = 1, 6 do
        for j = 0, n - 1 do
            for i = 0, n - 1 do
                local k = (face - 1) * n * n + j * n + i + 1
                local u, v = (i + 0.5) / n, (j + 0.5) / n
                local x, y, z = direction(face, u, v)
                grid.x[k], grid.y[k], grid.z[k] = x, y, z
                local near, weight = {}, {}
                for _, step in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                    local nx, ny, nz = direction(face, u + step[1] / n, v + step[2] / n)
                    local m = cellOf(n, nx, ny, nz)
                    near[#near + 1] = m
                end
                grid.near[k], grid.weight[k] = near, weight
            end
        end
    end
    for k = 1, grid.count do
        for s, m in ipairs(grid.near[k]) do
            local dot = grid.x[k] * grid.x[m] + grid.y[k] * grid.y[m] + grid.z[k] * grid.z[m]
            local angle = math.acos(math.min(1, dot))
            grid.weight[k][s] = 1 / (angle * angle)
        end
    end
    grids[n] = grid
    return grid
end

---The summary's band value at `x` (its bands' coordinate: sine of latitude, or of the angle from the
---terminator when locked), linear between band centres.
local function band(values, x)
    local n = #values
    local f = (x + 1) / 2 * n + 0.5
    local i = math.min(n - 1, math.max(1, math.floor(f)))
    local t = math.min(1, math.max(0, f - i))
    return values[i] + (values[i + 1] - values[i]) * t
end

---@class ClimateMapValues
---@field n integer cells a face's side
---@field land number[] each cell's share of land
---@field mean number[] K: each cell's mean through the year, at its sea's level
---@field re number[] K: its seasons' harmonic, its real part (cos omega t)
---@field im number[] K: and its imaginary part (-sin omega t)
---@field iterations integer the seasons' solve's sweeps
---@field elevation number[] m: each cell's land's mean height above its sea
---@field u number[] m/s: its wind toward its east, the mean of its solstices' (`ClimateWind`)
---@field v number[] m/s: and toward its north
---@field variability number[] how far its wind turns between its solstices: 0 the same, 1 reversed
---@field rain number[] mm a year of rain and snow (`ClimateRain`)
---@field juneShare number[] the share of it that falls about its June solstice

---Starts solving the map of a world of climate `inputs`, `summary` and land shares `land` (by cell):
---`ClimateMap.step` advances it.
---@param inputs ClimateInputs
---@param summary ClimateSummary
---@param land number[]
---@param n integer|nil cells a face's side (default `ClimateMap.N`)
---@param substellar number[]|nil a locked world's substellar direction (default { 1, 0, 0 })
---@param elevation number[]|nil each cell's land's mean height above its sea (m; default none)
---@return table job
function ClimateMap.start(inputs, summary, land, n, substellar, elevation)
    n = n or ClimateMap.N
    local grid = ClimateMap.grid(n)
    local p = Climate.parameters(inputs)
    local s = substellar or { 1, 0, 0 }
    local D = p.D * ClimateMap.SEASON_MIXING
    if not elevation then
        elevation = {}
        for k = 1, grid.count do elevation[k] = 0 end
    end
    local map = { n = n, land = land, elevation = elevation, mean = {}, re = {}, im = {}, iterations = 0 }
    local job = { map = map, grid = grid, inputs = inputs, summary = summary, substellar = substellar, done = false }
    local diag = {}
    local force = {}
    for k = 1, grid.count do
        local x = summary.locked and (grid.x[k] * s[1] + grid.y[k] * s[2] + grid.z[k] * s[3]) or grid.y[k]
        local t = band(summary.temperature, x)
        map.mean[k] = t
        local heat = land[k] * p.landHeat + (1 - land[k]) * p.seaHeat
        local wsum = 0
        for _, w in ipairs(grid.weight[k]) do wsum = wsum + D * w end
        diag[k] = { 4 * p.emissivity * 5.6704e-8 * t ^ 3 + wsum, p.omega * heat }
        -- Starlight's harmonic, S1 sin(omega t), is the real part of -i S1 e^(i omega t).
        force[k] = -p.absorb * (summary.locked and 0 or band(p.season, x))
        local dr, di = diag[k][1], diag[k][2]
        local q = dr * dr + di * di
        -- Without neighbours: (0 + i force) / (dr + i di).
        map.re[k], map.im[k] = force[k] * di / q, force[k] * dr / q
    end
    job.diag, job.force, job.D = diag, force, D
    job.seasonsDone = summary.locked or p.omega == 0 or p.D == 0
    return job
end

local TOLERANCE = 0.01 -- K
local MAX_SWEEPS = 2000 -- sweeps at most, should a solve not settle

---Advances the seasons' solve by up to `sweeps` sweeps; true once it is done.
local function stepSeasons(job, sweeps)
    if job.seasonsDone then return true end
    local grid, map, diag, force, D = job.grid, job.map, job.diag, job.force, job.D
    local re, im = map.re, map.im
    for _ = 1, sweeps do
        local change = 0
        for k = 1, grid.count do
            local near, weight = grid.near[k], grid.weight[k]
            local sr, si = 0, force[k]
            for s = 1, #near do
                local w = D * weight[s]
                sr, si = sr + w * re[near[s]], si + w * im[near[s]]
            end
            -- (sr + i si) / (dr + i di)
            local dr, di = diag[k][1], diag[k][2]
            local q = dr * dr + di * di
            local nr, ni = (sr * dr + si * di) / q, (si * dr - sr * di) / q
            change = math.max(change, math.abs(nr - re[k]), math.abs(ni - im[k]))
            re[k], im[k] = nr, ni
        end
        map.iterations = map.iterations + 1
        if change < TOLERANCE or map.iterations >= MAX_SWEEPS then
            job.seasonsDone = true
            break
        end
    end
    return job.seasonsDone
end

-- Its year's phases its winds and rain are solved at: its northern summer's and winter's solstices.
local PHASES = { 0.25, 0.75 }

---Its winds and rain, from their phases' solves, into its map.
local function finish(job)
    local map, grid = job.map, job.grid
    local june, december = job.winds[1], job.winds[2]
    local wetJune, wetDecember = job.rains[1].P, job.rains[2].P
    map.u, map.v, map.variability, map.rain, map.juneShare = {}, {}, {}, {}, {}
    for k = 1, grid.count do
        local ju, jv, du, dv = june.u[k], june.v[k], december.u[k], december.v[k]
        map.u[k], map.v[k] = (ju + du) / 2, (jv + dv) / 2
        local apart = math.sqrt((ju - du) ^ 2 + (jv - dv) ^ 2)
        map.variability[k] = apart / (math.sqrt(ju * ju + jv * jv) + math.sqrt(du * du + dv * dv) + 0.5)
        local wj, wd = wetJune[k] or 0, wetDecember[k] or 0
        map.rain[k] = 365 * (wj + wd) / 2
        map.juneShare[k] = wj + wd > 1e-6 and wj / (wj + wd) or 0.5
    end
end

---Advances a map's solve by up to `sweeps` sweeps: its seasons, then its winds and its rain at each
---of its solstices. True once it is done (`job.map` then holds it).
---@param job table from `ClimateMap.start`
---@param sweeps integer
---@return boolean
function ClimateMap.step(job, sweeps)
    if job.done then return true end
    if not job.seasonsDone then
        stepSeasons(job, sweeps)
        return false
    end
    if not job.rains then
        job.winds, job.rains = {}, {}
        for i, phase in ipairs(PHASES) do
            job.winds[i] = ClimateWind.at(job.inputs, job.summary, job.map, job.grid, phase, job.substellar)
            job.rains[i] = ClimateRain.start(job.inputs, job.map, job.grid, job.winds[i], phase)
        end
        return false
    end
    for _, rain in ipairs(job.rains) do
        if not rain.done then
            ClimateRain.step(rain, sweeps, job.map.land)
            return false
        end
    end
    finish(job)
    job.done = true
    return true
end

---The whole map at once: for tests and tools, never in a frame.
---@return ClimateMapValues
function ClimateMap.solve(inputs, summary, land, n, substellar, elevation)
    local job = ClimateMap.start(inputs, summary, land, n, substellar, elevation)
    while not ClimateMap.step(job, 64) do end
    return job.map
end

---A cell's range through the year (K).
---@param map ClimateMapValues
---@param k integer
---@return number
function ClimateMap.swing(map, k)
    return 2 * math.sqrt(map.re[k] ^ 2 + map.im[k] ^ 2)
end

---A cell's temperature at its sea's level at `phase` of its year (0..1 from its northern spring
---equinox).
---@param map ClimateMapValues
---@param k integer
---@param phase number
---@return number
function ClimateMap.at(map, k, phase)
    local a = 2 * math.pi * phase
    return map.mean[k] + map.re[k] * math.cos(a) - map.im[k] * math.sin(a)
end

-- Height texels a side of a cell, read to find its share of land.
local SAMPLES = 4
-- The ground's relief per unit of the far body's (`PlanetHeight.scale`): mountains at a lifelike height,
-- as the terrain's geometry stands them.
local GROUND_RELIEF = 0.25

---One face's cells' shares of land and their land's mean heights above the sea (m), into `land` and
---`elevation`, from the face's heights (`PlanetHeight`'s patch over it, `n * SAMPLES` a side; nil: a
---world without a terrain's heights, a deck's, land but for its seas' share).
---@param look PlanetLookValues
---@param heights number[]|nil
---@param face integer 1..6
---@param n integer
---@param radius number m
---@param land number[]
---@param elevation number[]
function ClimateMap.landFace(look, heights, face, n, radius, land, elevation)
    local PlanetHeight = require("Modules.CelestialObjects.PlanetHeight")
    local m = n * SAMPLES
    local perUnit = PlanetHeight.scale(look) * GROUND_RELIEF * radius
    for j = 0, n - 1 do
        for i = 0, n - 1 do
            local k = (face - 1) * n * n + j * n + i + 1
            if not heights then
                land[k], elevation[k] = 1 - require("Modules.CelestialObjects.PlanetLook").water(look), 0
            else
                local count, high = 0, 0
                for b = 0, SAMPLES - 1 do
                    for a = 0, SAMPLES - 1 do
                        local h = heights[(j * SAMPLES + b) * m + i * SAMPLES + a + 1]
                        if h >= 0.5 then count, high = count + 1, high + (h - 0.5) * perUnit end
                    end
                end
                land[k] = count / (SAMPLES * SAMPLES)
                elevation[k] = count > 0 and high / count or 0
            end
        end
    end
end

---Each cell's share of land and its land's mean height above the sea (m), from its world's heights
---(`PlanetHeight`'s patches, one a face): see `ClimateMap.landFace`.
---@param look PlanetLookValues
---@param patches table[]|nil each face's heights (`PlanetHeight.poll`), nil without a terrain
---@param n integer
---@param radius number m
---@return number[] land, number[] elevation
function ClimateMap.landFrom(look, patches, n, radius)
    local land, elevation = {}, {}
    for face = 1, 6 do
        ClimateMap.landFace(look, patches and patches[face].heights, face, n, radius, land, elevation)
    end
    return land, elevation
end

---Metres of height per unit of the surface map's height (0.5 the sea's level) on a world of `look`
---and `radius` (m): the heights the map's land is read at, for its readers to cool the air by.
---@param look PlanetLookValues
---@param radius number m
---@return number
function ClimateMap.relief(look, radius)
    return require("Modules.CelestialObjects.PlanetHeight").scale(look) * GROUND_RELIEF * radius
end

---Starts making the map of a world of look `look` and climate `inputs`, `summary`: its heights are
---read from the GPU, then its seasons solved a few sweeps a frame. Advance it with `update`, once a
---frame.
---@param look PlanetLookValues
---@param inputs ClimateInputs
---@param summary ClimateSummary
---@param substellar number[]|nil
---@return table request
function ClimateMap.request(look, inputs, summary, substellar)
    local PlanetHeight = require("Modules.CelestialObjects.PlanetHeight")
    local PlanetLook = require("Modules.CelestialObjects.PlanetLook")
    local request = { look = look, inputs = inputs, summary = summary, substellar = substellar, n = ClimateMap.N }
    if look.style == PlanetLook.Styles.Terrain then
        local m = request.n * SAMPLES
        request.reads = {}
        for face = 1, 6 do
            request.reads[face] = PlanetHeight.request(look, face, { x = 0, y = 0, w = 1, h = 1 }, m, math.pi / 2 / m)
        end
    end
    return request
end

---Advances a request by its reads or by up to `sweeps` sweeps of its solve; its map once it is done,
---else nil; false if its heights could not be read.
---@param request table from `ClimateMap.request`
---@param sweeps integer
---@return ClimateMapValues|false|nil
function ClimateMap.update(request, sweeps)
    if request.map ~= nil then return request.map end
    if not request.job then
        local patches
        if request.reads then
            local PlanetHeight = require("Modules.CelestialObjects.PlanetHeight")
            patches = {}
            for face, read in ipairs(request.reads) do
                local result = PlanetHeight.poll(read)
                if result == false then
                    request.map = false
                    return false
                end
                if not result then return nil end
                patches[face] = result
            end
        end
        local land, elevation = ClimateMap.landFrom(request.look, patches, request.n, request.inputs.radius)
        request.job = ClimateMap.start(request.inputs, request.summary, land, request.n, request.substellar,
            elevation)
        return nil
    end
    if ClimateMap.step(request.job, sweeps) then request.map = request.job.map end
    return request.map
end

-- Floats a texel holds.
local TEXEL = 4

---Four of the map's fields as a cube's texels: RGBA32F, face by face (+x, -x, +y, -y, +z, -z), a
---face's rows in turn.
---@return ffi.cdata* floats, integer bytes
local function texels(map, r, g, b, a)
    local ffi = require("ffi")
    local count = 6 * map.n * map.n
    local data = ffi.new("float[?]", count * TEXEL)
    for c = 0, count - 1 do
        local k = c + 1
        data[TEXEL * c], data[TEXEL * c + 1], data[TEXEL * c + 2], data[TEXEL * c + 3] = r[k], g[k], b[k], a[k]
    end
    return data, count * TEXEL * 4
end

---The map's cubes' texels (`ClimateMap.cubes`): its temperatures and rain, and its winds.
---@param map ClimateMapValues
---@return ffi.cdata* climate, ffi.cdata* wind, integer bytes each one's size
function ClimateMap.texels(map)
    local climate, bytes = texels(map, map.mean, map.re, map.im, map.rain)
    local wind = texels(map, map.u, map.v, map.variability, map.juneShare)
    return climate, wind, bytes
end

---A cube of `n` texels a side from `data`'s texels (`ClimateMap.texels`'s, from `offset` bytes on).
---@param data ffi.cdata* bytes
---@param offset integer
---@param n integer
---@return TexCube
local function cubeFrom(data, offset, n)
    local ffi = require("ffi")
    local cube = TexCube.Create(n, TexFormat.RGBA16F)
    local faces = { CubeFace.PX, CubeFace.NX, CubeFace.PY, CubeFace.NY, CubeFace.PZ, CubeFace.NZ }
    local faceBytes = n * n * TEXEL * 4
    for face = 1, 6 do
        local bytes = Bytes.FromData(ffi.cast("uint8_t*", data) + offset + (face - 1) * faceBytes, faceBytes)
        cube:setDataBytes(bytes, faces[face], 0, TexFormat.RGBA32F, DataFormat.Float)
    end
    return cube
end

---The map's cubes for shaders, a texel a cell, from its texels (`ClimateMap.texels`, as one run of
---bytes: the climate's, then the wind's):
--- - climate: its mean at its sea's level (K: its readers cool it by their height, `LAPSE`), its
---   seasons' harmonic (re, im; K) and its rain (mm a year);
--- - wind: toward its east and its north (m/s), how far it turns between its solstices, and the share
---   of its rain about its June solstice.
---@param data ffi.cdata* the bytes
---@param n integer the map's cells a face's side
---@return TexCube climate, TexCube wind
function ClimateMap.cubes(data, n)
    return cubeFrom(data, 0, n), cubeFrom(data, 6 * n * n * TEXEL * 4, n)
end

---The map's cubes for shaders (`ClimateMap.cubes`).
---@param map ClimateMapValues
---@return TexCube climate, TexCube wind
function ClimateMap.textures(map)
    local ffi = require("ffi")
    local climate, wind, bytes = ClimateMap.texels(map)
    local data = ffi.new("uint8_t[?]", 2 * bytes)
    ffi.copy(data, climate, bytes)
    ffi.copy(data + bytes, wind, bytes)
    return ClimateMap.cubes(data, map.n)
end

return ClimateMap
