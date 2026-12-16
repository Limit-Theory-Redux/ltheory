--- A world's winds at its surface, worked out from its climate (`Climate`, `ClimateMap`) rather than
--- simulated: its circulation's cells, each turned by its spin, laid over its latitudes and moved with
--- its seasons.
---
--- A rotator's hemispheres each hold cells as wide as its Hadley cells reach (`summary.hadley`, Held
--- 2000): Earth's three (Hadley, Ferrel, polar), more on a faster or larger world, one from equator to
--- pole on a slow one (Kaspi & Showman 2015). At the surface, air flows toward the equator in the
--- first cell, away from it in the second, and so on: it rises where cells meet flowing in (the ITCZ,
--- the polar front) and sinks where they part (the subtropics' highs, the poles). Its spin turns the
--- flow (Coriolis): air moving poleward turns east, air moving toward the equator west, so the trades
--- blow from the east, the westerlies from the west, and air crossing the equator turns as a monsoon
--- does. The whole pattern follows the season's thermal equator: the latitude where its map's zonal
--- mean is warmest. Mountains turn the flow along their slopes.
---
--- A tidally locked world's surface air flows toward its substellar point from every side.
---
--- East is the way its surface turns (its spin about +y), north its +y pole.
--- Design: doc/script/climate.md
local ClimateWind = {}

-- m/s: a world's trades and westerlies at their strongest, with Earth's pole-to-equator contrast
-- (about 48 K in `Climate`) and air.
local SPEED = 7
-- Degrees: how far Earth's spin turns its surface winds from flowing straight toward or away from the
-- equator (its trades blow from about east-northeast).
local TURN = 65
-- How much of a wind's climb up a slope its ground turns aside, on the steepest slopes.
local STEER = 0.6
local STEEP = 0.004 -- m/m: a slope steep enough to turn the most

local geometries = {}

---The cells' local axes and their neighbours' bearings and distances (on the unit sphere).
---@param grid table `ClimateMap.grid`'s
---@return table
function ClimateWind.geometry(grid)
    if geometries[grid] then return geometries[grid] end
    local g = { east = {}, north = {}, bearing = {}, gap = {} }
    for k = 1, grid.count do
        local x, y, z = grid.x[k], grid.y[k], grid.z[k]
        -- East: +y crossed with the cell's direction, the way the surface turns.
        local ex, ez = z, -x
        local el = math.sqrt(ex * ex + ez * ez)
        if el < 1e-9 then ex, ez, el = 1, 0, 1 end
        ex, ez = ex / el, ez / el
        -- North: the cell's direction crossed with east.
        local nx, ny, nz = y * ez, z * ex - x * ez, -y * ex
        g.east[k], g.north[k] = { ex, 0, ez }, { nx, ny, nz }
        local bearing, gap = {}, {}
        for s, m in ipairs(grid.near[k]) do
            local dot = x * grid.x[m] + y * grid.y[m] + z * grid.z[m]
            local tx, ty, tz = grid.x[m] - dot * x, grid.y[m] - dot * y, grid.z[m] - dot * z
            local tl = math.sqrt(tx * tx + ty * ty + tz * tz)
            -- Its bearing in the cell's east and north.
            bearing[s] = { (tx * ex + tz * ez) / tl, (tx * nx + ty * ny + tz * nz) / tl }
            gap[s] = math.acos(math.min(1, dot))
        end
        g.bearing[k], g.gap[k] = bearing, gap
    end
    geometries[grid] = g
    return g
end

---The latitude (degrees) of its map's warmest zonal mean at `phase` of its year, within its tilt.
---@param map ClimateMapValues
---@param grid table
---@param tilt number degrees
---@param phase number
---@return number
function ClimateWind.thermalEquator(map, grid, tilt, phase)
    local BINS = 36
    local sum, count = {}, {}
    for b = 1, BINS do sum[b], count[b] = 0, 0 end
    local a = 2 * math.pi * phase
    local c, s = math.cos(a), math.sin(a)
    for k = 1, grid.count do
        local b = math.min(BINS, math.floor((grid.y[k] + 1) / 2 * BINS) + 1)
        sum[b] = sum[b] + map.mean[k] + map.re[k] * c - map.im[k] * s
        count[b] = count[b] + 1
    end
    local best, warmest = 0, -math.huge
    for b = 2, BINS - 1 do
        -- Its mean with its neighbours', so one bin's noise does not move it.
        local t = 0
        for d = -1, 1 do t = t + sum[b + d] / math.max(count[b + d], 1) end
        if t > warmest then best, warmest = b, t end
    end
    local lat = math.deg(math.asin(-1 + (best - 0.5) * 2 / BINS))
    local limit = math.abs(tilt or 0) % 180
    if limit > 90 then limit = 180 - limit end
    return math.max(-limit, math.min(limit, lat))
end

---@class ClimateWinds
---@field u number[] m/s: each cell's wind toward its east
---@field v number[] m/s: and toward its north

---Its winds at `phase` of its year.
---@param inputs ClimateInputs
---@param summary ClimateSummary
---@param map ClimateMapValues
---@param grid table
---@param phase number 0..1 from its northern spring equinox
---@param substellar number[]|nil a locked world's substellar direction (default { 1, 0, 0 })
---@return ClimateWinds
function ClimateWind.at(inputs, summary, map, grid, phase, substellar)
    local geo = ClimateWind.geometry(grid)
    local winds = { u = {}, v = {} }
    local air = math.min(1, math.max(inputs.pressure or 0, 0) / 0.1) -- thin air carries little
    local contrast = math.max(summary.equator - summary.pole, 0) / 48
    local speed = SPEED * air * math.min(2, math.max(0.3, contrast))
    if summary.locked then
        local s = substellar or { 1, 0, 0 }
        for k = 1, grid.count do
            local x, y, z = grid.x[k], grid.y[k], grid.z[k]
            local dot = x * s[1] + y * s[2] + z * s[3]
            local tx, ty, tz = s[1] - dot * x, s[2] - dot * y, s[3] - dot * z
            -- Toward the point along the surface, as strong as the sine of the angle from it: still
            -- under it and opposite it, strongest at the terminator.
            local e, n = geo.east[k], geo.north[k]
            winds.u[k] = (tx * e[1] + tz * e[3]) * speed
            winds.v[k] = (tx * n[1] + ty * n[2] + tz * n[3]) * speed
        end
    else
        local equator = ClimateWind.thermalEquator(map, grid, inputs.tilt, phase)
        local cells = math.max(1, math.floor(90 / math.max(summary.hadley, 1) + 0.5))
        local width = 90 / cells
        local turn = math.rad(TURN) * math.min(1, math.sqrt(24 / inputs.day))
        for k = 1, grid.count do
            local lat = math.deg(math.asin(grid.y[k]))
            -- Its latitude from the thermal equator, the poles kept where they are.
            local from = 90 * (lat - equator) / (lat >= equator and 90 - equator or 90 + equator)
            local hemisphere = from >= 0 and 1 or -1
            local a = math.abs(from)
            local cell = math.min(cells - 1, math.floor(a / width))
            local strength = math.sin(math.pi * (a - cell * width) / width)
            local toward = cell % 2 == 0 and -1 or 1 -- -1 toward the thermal equator
            local v = toward * hemisphere * speed * strength * math.cos(turn)
            -- Coriolis turns it by the hemisphere it is in, and fades at the equator.
            local coriolis = math.min(1, math.abs(grid.y[k]) / math.sin(math.rad(10)))
            local side = lat >= 0 and 1 or -1
            local u = (v >= 0 and 1 or -1) * side * speed * strength * math.sin(turn) * coriolis
            winds.u[k], winds.v[k] = u, v
        end
    end

    -- Mountains turn the wind along their slopes: part of its climb is taken out.
    if map.elevation then
        for k = 1, grid.count do
            local gx, gy = ClimateWind.slope(map, grid, geo, k, inputs.radius)
            local g = math.sqrt(gx * gx + gy * gy)
            if g > 1e-9 then
                local climb = winds.u[k] * gx / g + winds.v[k] * gy / g
                if climb > 0 then
                    local take = STEER * math.min(1, g / STEEP) * climb
                    winds.u[k], winds.v[k] = winds.u[k] - take * gx / g, winds.v[k] - take * gy / g
                end
            end
        end
    end
    return winds
end

---The ground's slope at cell `k` (m/m, toward its east and its north), from its neighbours' heights
---(its land's height by its share of land).
---@return number east, number north
function ClimateWind.slope(map, grid, geo, k, radius)
    local function height(c) return map.elevation[c] * map.land[c] end
    local gx, gy = 0, 0
    local h = height(k)
    for s, m in ipairs(grid.near[k]) do
        local b = geo.bearing[k][s]
        local d = (height(m) - h) / (geo.gap[k][s] * radius)
        gx, gy = gx + d * b[1], gy + d * b[2]
    end
    return gx / 2, gy / 2 -- four neighbours, two along each axis
end

return ClimateWind
