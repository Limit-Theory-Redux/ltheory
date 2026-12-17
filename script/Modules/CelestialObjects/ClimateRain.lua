--- A world's rain and snow over its surface: water evaporated from its seas, carried on its winds
--- (`ClimateWind`) from cell to cell and rained out, solved to a steady state at a phase of its year.
---
--- Each cell's column of water vapour W (kg/m^2, or mm of rain) balances what comes in, on the wind
--- from its upwind neighbours and evaporated from its sea, against what leaves, on the wind and as rain:
--- - its column holds at most Ws: 35 mm at 288 K, 7% more a kelvin warmer (Clausius-Clapeyron), less
---   over high ground (water vapour's scale height, about 2 km);
--- - its sea evaporates by the bulk formula: faster in warmer air, with more wind and in drier air, and
---   little through ice;
--- - its land gives back a share of the rain on it (plants and soil);
--- - the weather's eddies mix it between cells, as the winds' own flow leaves out;
--- - it rains by its column's relative humidity r = W / Ws, steeply (Bretherton et al. 2004: rain rises
---   by e^15.6 over r from 0 to 1), more where air rises (where winds meet, and up slopes) and less where
---   it sinks.
--- So rain falls where seas' air is carried in and lifted, and air that has climbed a range comes down
--- its far side dry: a rain shadow. A world without seas has no rain.
--- Design: doc/script/climate.md
local ClimateWind = require("Modules.CelestialObjects.ClimateWind")

local ClimateRain = {}

local DAY = 86400
local SATURATED = 35 -- mm: a column's water at saturation at 288 K
local VAPOUR_HEIGHT = 2000 -- m
local TROPIC_COLUMN = 50 -- mm: the columns Bretherton et al. 2004's relation is fitted to
local EVAPORATION = 8 -- mm/day: a sea's at 288 K into dry air, with Earth's winds
local RECYCLE = 0.4 -- the share of its rain land gives back
local CONVERGE, RISE, SINK = 1, 3, 1 -- rain's growth where air meets, climbs a slope, and its fall where it sinks
local DIVERGENCE = 4e-6 -- 1/s: a strong meeting or parting of the winds
local UPLIFT = 0.02 -- m/s: a strong climb up a slope
local SPEED = 7 -- m/s: Earth's winds, for its sea's evaporation
local MAX_SWEEPS = 600 -- sweeps at most, should a solve not settle
local EDDIES = 1e6 -- m^2/s: the weather's mixing of water vapour between cells (its eddy diffusivity)

---@param map ClimateMapValues
---@param grid table
---@param phase number
---@return number[] each cell's air's temperature (K) at its land's height
local function temperatures(map, grid, phase)
    local Lapse = require("Modules.CelestialObjects.ClimateMap").LAPSE
    local a = 2 * math.pi * phase
    local c, s = math.cos(a), math.sin(a)
    local t = {}
    for k = 1, grid.count do
        t[k] = map.mean[k] + map.re[k] * c - map.im[k] * s - Lapse * (map.elevation and map.elevation[k] or 0)
            * map.land[k]
    end
    return t
end

local backs = {}

---For each cell's neighbour, the slot in that neighbour's list that points back to it.
local function backOf(grid)
    if backs[grid] then return backs[grid] end
    local back = {}
    for k = 1, grid.count do
        back[k] = {}
        for s, m in ipairs(grid.near[k]) do
            for r, b in ipairs(grid.near[m]) do
                if b == k then back[k][s] = r end
            end
        end
    end
    backs[grid] = back
    return back
end

---Starts solving its rain at `phase` of its year, under `winds` (`ClimateWind.at`'s): advance it with
---`ClimateRain.step`.
---@param inputs ClimateInputs
---@param map ClimateMapValues
---@param grid table
---@param winds ClimateWinds
---@param phase number
---@return table job
function ClimateRain.start(inputs, map, grid, winds, phase)
    local geo = ClimateWind.geometry(grid)
    local radius = inputs.radius
    local air = math.min(1, math.max(inputs.pressure or 0, 0) / 0.1)
    local T = temperatures(map, grid, phase)
    local job = {
        grid = grid, back = backOf(grid), air = air, wet = (inputs.ocean or 0) > 0 and air > 0,
        saturated = {}, sea = {}, out = {}, flow = {}, lift = {}, W = {}, P = {}, sweeps = 0, done = false,
    }
    for k = 1, grid.count do
        local u, v = winds.u[k], winds.v[k]
        local height = (map.elevation and map.elevation[k] or 0) * map.land[k]
        local ws = SATURATED * math.exp(0.0698 * (T[k] - 288)) * math.exp(-height / VAPOUR_HEIGHT)
        job.saturated[k] = ws
        -- Its sea's evaporation into dry air (mm/day), by the share of its sea.
        local iced = T[k] < 271.15 and 0.1 or 1
        local speed = math.sqrt(u * u + v * v)
        job.sea[k] = job.wet and EVAPORATION * math.exp(0.0698 * (T[k] - 288)) * (1 - map.land[k]) * iced
            * (0.5 + 0.5 * speed / SPEED) * air or 0
        -- The wind's flow toward each neighbour (per day, of the column), and out of it in all.
        local flow, out, div = {}, 0, 0
        local mixing = EDDIES * air
        for s, m in ipairs(grid.near[k]) do
            local b, dist = geo.bearing[k][s], geo.gap[k][s] * radius
            local along = u * b[1] + v * b[2]
            flow[s] = (math.max(0, along) / dist + mixing / (dist * dist)) * DAY
            out = out + flow[s]
            -- Its neighbour's wind, toward this cell, in this cell's axes: the opposite of its own way
            -- back's bearing.
            local r = job.back[k][s]
            local bm = geo.bearing[m][r]
            local alongM = -(winds.u[m] * bm[1] + winds.v[m] * bm[2])
            -- Its face's outward flow, by the face's length over the cell's area: their sum its divergence.
            div = div + (along + alongM) / 2 / dist
        end
        job.flow[k], job.out[k] = flow, out
        local gx, gy = ClimateWind.slope(map, grid, geo, k, radius)
        local up = u * gx + v * gy
        job.lift[k] = (1 + CONVERGE * math.max(0, -div) / DIVERGENCE + RISE * math.max(0, up) / UPLIFT)
            * math.exp(-SINK * math.max(0, div) / DIVERGENCE)
        job.W[k], job.P[k] = 0, 0
    end
    job.done = not job.wet
    return job
end

---Its rain (mm/day) from a column of `w` at cell `k`, and its rate of change with `w`: by its relative
---humidity up to saturation, and all of what is past saturation within a tenth of a day.
local function rainOf(job, k, w)
    local ws = job.saturated[k]
    local r = math.min(w / ws, 1)
    local rain = job.lift[k] * ws / TROPIC_COLUMN * math.exp(15.6 * (r - 0.603))
    local slope = w < ws and rain * 15.6 / ws or 0
    if w > ws then rain, slope = rain + (w - ws) * 10, slope + 10 end
    return rain, slope
end

---Advances a rain job by up to `sweeps` sweeps; true once it is done (`job.P` then holds each cell's
---rain, mm/day).
---@param job table from `ClimateRain.start`
---@param sweeps integer
---@param land number[] each cell's share of land
---@return boolean
function ClimateRain.step(job, sweeps, land)
    if job.done then return true end
    local grid, W, P = job.grid, job.W, job.P
    for _ = 1, sweeps do
        local change = 0
        local first, last, by = 1, grid.count, 1
        if job.sweeps % 2 == 1 then first, last, by = grid.count, 1, -1 end
        for k = first, last, by do
            local inflow = 0
            for s, m in ipairs(grid.near[k]) do
                inflow = inflow + job.flow[m][job.back[k][s]] * W[m]
            end
            local ws, sea, out = job.saturated[k], job.sea[k], job.out[k]
            local given = RECYCLE * P[k] * land[k]
            -- Newton's method on: sea (1 - w / ws) + given + inflow - out w - rain(w) = 0, which falls as w
            -- grows, kept within a bracket of its root: none at 0, and all its supply rained out past
            -- saturation by ws + supply / 10.
            local supply = sea + given + inflow
            local lo, hi = 0, ws + supply / 10
            local w = math.min(math.max(W[k], lo), hi)
            for _ = 1, 12 do
                local rain, dRain = rainOf(job, k, w)
                local g = sea * math.max(0, 1 - w / ws) + given + inflow - out * w - rain
                if g > 0 then lo = w else hi = w end
                local slope = -(w < ws and sea / ws or 0) - out - dRain
                local nextW = w - g / slope
                if nextW <= lo or nextW >= hi then nextW = (lo + hi) / 2 end
                if math.abs(nextW - w) < 1e-6 * ws then
                    w = nextW
                    break
                end
                w = nextW
            end
            local rain = rainOf(job, k, w)
            change = math.max(change, math.abs(w - W[k]) / ws)
            W[k], P[k] = w, rain
        end
        job.sweeps = job.sweeps + 1
        if change < 1e-3 or job.sweeps >= MAX_SWEEPS then
            job.done = true
            break
        end
    end
    return job.done
end

return ClimateRain
