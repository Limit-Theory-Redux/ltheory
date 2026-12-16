--- A world's climate in summary, solved once from its body and orbit: its surface temperature by
--- latitude (the mean through its year and the swing through it), its ice line, how much of it can
--- hold liquid water and how far its Hadley cells reach.
---
--- A zonal energy-balance model (Budyko 1969, Sellers 1969, North 1975). Each band of latitude takes
--- in its share of starlight, gives heat back to space through a grey greenhouse, and passes heat to
--- its neighbours by diffusion. Its diffusion grows with its air's pressure, with slower rotation
--- (wider Hadley cells: Williams & Kasting 1997) and with moisture (latent heat, by Clausius-Clapeyron:
--- Ramirez 2023). A tidally locked world is solved the same way in bands about its substellar point
--- (Checlair et al. 2017, Haqq-Misra & Hayworth 2022). The bands are of equal area, in x = sin(latitude).
---
--- Its albedo is the world's whole (Bond) albedo, the same in every band, so its ice changes nothing
--- and the model has one solution: the ice line is read from it, not fed back into it.
--- Design: doc/script/climate.md
local Climate = {}

local SIGMA = 5.6704e-8 -- W/m^2/K^4
local BANDS = 60
local SAMPLES = 72 -- days through the year for its starlight
local GEOTHERMAL = 0.09 -- W/m^2: heat from within (Earth's), the floor on an unlit side
local EARTH_RADIUS = 6.371e6 -- m
-- Diffusion (W/m^2/K) at 1 bar: a rotator's at Earth's day, with Earth's moisture; a locked world's
-- across its terminator. Each sets its kind of world's contrast (`doc/script/climate.md`).
local D_ROTATOR = 0.08
local D_LOCKED = 1.0
local C_OCEAN = 2.1e8 -- J/m^2/K: a 50 m mixed layer, as deep as the seasons stir it
-- Heat traded between a band's land and sea through its air (W/m^2/K at 1 bar).
local EXCHANGE = 6
local LAND_INERTIA = 250 -- J/m^2/K/s^0.5: ground's thermal inertia (Mars's mean)
local FREEZE = 263.15 -- K: where an annual mean holds ice (Budyko's -10 C)
local MELT = 273.15

---Saturation vapour pressure at `t` (K), as a share of its value at 288 K (Clausius-Clapeyron).
local function vapour(t)
    return math.exp(5417 * (1 / 288 - 1 / t))
end

---Water's boiling point (K) at `pressure` (bar).
local function boiling(pressure)
    return 1 / (1 / 373.15 - 2.044e-4 * math.log(pressure / 1.01325))
end

---The daily mean of starlight (W/m^2) at a latitude, for `flux` overhead and the sun's declination.
local function dailyInsolation(flux, sinLat, cosLat, sinDec, cosDec)
    local c = -(sinLat * sinDec) / math.max(cosLat * cosDec, 1e-9) -- cos of the half-day's hour angle
    if c >= 1 then return 0 end
    local h0 = c <= -1 and math.pi or math.acos(c)
    return flux / math.pi * (h0 * sinLat * sinDec + cosLat * cosDec * math.sin(h0))
end

---Solves a tridiagonal system in place (Thomas): `a` below the diagonal, `b` on it, `c` above, `d`
---the right-hand side, which becomes the solution.
local function solveTridiagonal(a, b, c, d, n)
    for i = 2, n do
        local m = a[i] / b[i - 1]
        b[i] = b[i] - m * c[i - 1]
        d[i] = d[i] - m * d[i - 1]
    end
    d[n] = d[n] / b[n]
    for i = n - 1, 1, -1 do
        d[i] = (d[i] - c[i] * d[i + 1]) / b[i]
    end
end

---@class ClimateInputs
---@field flux number W/m^2: its star's light at its orbit's mean distance (Earth's about 1361)
---@field albedo number its whole (Bond) albedo
---@field greenhouse number its air's infrared optical depth (grey; Earth's about 0.84, none 0)
---@field pressure number bar at its surface (none 0)
---@field ocean number share of its surface under water
---@field tilt number degrees: its axis's tilt from its orbit's
---@field day number hours: a turn about its axis
---@field year number hours: a turn round its star
---@field eccentricity number|nil its orbit's
---@field radius number m
---@field gravity number m/s^2
---@field locked boolean|nil its star always over one point

---@class ClimateSummary
---@field locked boolean its bands are about its substellar point, not its poles
---@field angles number[] each band's centre, degrees: its latitude (-90 south), or its distance from the
---  antistellar point (0) to the substellar point (180) when locked
---@field temperature number[] K: each band's mean through the year
---@field swing number[] K: each band's range through the year on land
---@field seaSwing number[] K: each band's range through the year at sea
---@field mean number K: its surface's mean
---@field equator number K: its equator's mean; a locked world's terminator's
---@field pole number K: its poles' mean; a locked world's antistellar point's
---@field substellar number|nil K: a locked world's substellar point's
---@field day number|nil K: a locked world's lit half's mean
---@field night number|nil K: a locked world's dark half's mean
---@field iceLine number degrees: the latitude nearest the equator where ice lasts the year (90 none);
---  a locked world's angle from its substellar point
---@field frozen number share of its surface that holds ice through the year
---@field liquid number share of its surface where water stays liquid through the year
---@field hadley number degrees: how far from the equator its Hadley cells reach (0 without air)

---@class ClimateParameters
---@field n integer bands
---@field x number[] each band's centre (sine of its latitude, or of its angle from the terminator)
---@field mean number[] W/m^2: each band's starlight, the year's mean
---@field season number[] W/m^2: its seasons' first harmonic (by sin of its orbit's angle from spring)
---@field w number[] W/m^2/K: diffusion across the boundary above each band (0 at the poles)
---@field D number W/m^2/K: its diffusion
---@field emissivity number its greenhouse's share of the heat its surface gives out that leaves
---@field absorb number its share of starlight taken in
---@field pressure number bar
---@field locked boolean
---@field sinTilt number
---@field omega number its year's turn, radians a second (0 without seasons)
---@field landHeat number J/m^2/K: its land's heat capacity over the seasons (its air's and its ground's)
---@field seaHeat number J/m^2/K: its sea's

---What a world of `inputs` is solved from: its starlight by band and its heat's ways.
---@param inputs ClimateInputs
---@return ClimateParameters
function Climate.parameters(inputs)
    local n, dx = BANDS, 2 / BANDS
    local locked = inputs.locked == true
    local pressure = math.max(inputs.pressure or 0, 0)
    local emissivity = 1 / (1 + 0.75 * math.max(inputs.greenhouse or 0, 0))
    local absorb = 1 - inputs.albedo
    local ecc = math.min(inputs.eccentricity or 0, 0.9)
    local flux = inputs.flux / math.sqrt(1 - ecc * ecc) -- its year's mean, over an eccentric orbit

    -- Starlight by band: the year's mean and the first harmonic of its seasons.
    local x, mean, season = {}, {}, {}
    local tilt = math.rad(math.abs(inputs.tilt or 0) % 180)
    if tilt > math.pi / 2 then tilt = math.pi - tilt end -- a retrograde spin's seasons are a prograde one's
    local sinTilt = math.sin(tilt)
    for i = 1, n do
        x[i] = -1 + (i - 0.5) * dx
        if locked then
            local x0, x1 = x[i] - dx / 2, x[i] + dx / 2
            local lit = x0 >= 0 and (x0 + x1) / 2 or (x1 <= 0 and 0 or x1 * x1 / (2 * dx))
            mean[i], season[i] = flux * lit, 0
        else
            local sinLat, cosLat = x[i], math.sqrt(1 - x[i] * x[i])
            local m, h = 0, 0
            for k = 0, SAMPLES - 1 do
                local sinLong = math.sin(2 * math.pi * (k + 0.5) / SAMPLES)
                local sinDec = sinTilt * sinLong
                local q = dailyInsolation(flux, sinLat, cosLat, sinDec, math.sqrt(1 - sinDec * sinDec))
                m, h = m + q, h + 2 * q * sinLong
            end
            mean[i], season[i] = m / SAMPLES, h / SAMPLES
        end
    end

    -- Its diffusion: none without air; more with thicker air, with moisture and, on a rotator, with a
    -- slower turn (within the 0.25 to 4 times Earth's rate Ramirez 2023 fits).
    local globalMean = 0
    for i = 1, n do globalMean = globalMean + mean[i] end
    globalMean = globalMean / n
    local radiative = ((absorb * globalMean + GEOTHERMAL) / (emissivity * SIGMA)) ^ 0.25
    local wet = math.min(1, math.max(inputs.ocean or 0, 0) / 0.71) -- Earth's 1
    local moist = 0.5 + 0.5 * wet * math.min(vapour(radiative), 4)
    local D
    if locked then
        D = D_LOCKED * pressure * moist
    else
        local slow = (inputs.day / 24) ^ 2
        D = D_ROTATOR * pressure * moist * math.max(1 / 16, math.min(16, slow))
    end
    local w = {} -- across the boundary above band i
    for i = 1, n - 1 do
        local xb = -1 + i * dx
        w[i] = D * (1 - xb * xb) / (dx * dx)
    end
    w[0], w[n] = 0, 0

    local yearSeconds = inputs.year * 3600
    local seasons = not locked and sinTilt >= 1e-6
    return {
        n = n, x = x, mean = mean, season = season, w = w, D = D, emissivity = emissivity, absorb = absorb,
        pressure = pressure, locked = locked, sinTilt = sinTilt,
        omega = seasons and 2 * math.pi / yearSeconds or 0,
        landHeat = 1004 * pressure * 1e5 / math.max(inputs.gravity, 0.1)
            + LAND_INERTIA * math.sqrt(yearSeconds / (2 * math.pi)),
        seaHeat = C_OCEAN,
    }
end

---The climate of a world of `inputs`.
---@param inputs ClimateInputs
---@return ClimateSummary
function Climate.solve(inputs)
    local p = Climate.parameters(inputs)
    local n, x, mean, season, w = p.n, p.x, p.mean, p.season, p.w
    local emissivity, absorb, pressure, locked = p.emissivity, p.absorb, p.pressure, p.locked

    -- The year's mean: radiative balance with diffusion, by Newton's method from each band's own
    -- radiative equilibrium.
    local T = {}
    for i = 1, n do T[i] = ((absorb * mean[i] + GEOTHERMAL) / (emissivity * SIGMA)) ^ 0.25 end
    local a, b, c, d = {}, {}, {}, {}
    for _ = 1, 40 do
        for i = 1, n do
            local t3 = emissivity * SIGMA * T[i] ^ 3
            local flow = w[i] * ((T[i + 1] or T[i]) - T[i]) - w[i - 1] * (T[i] - (T[i - 1] or T[i]))
            a[i], c[i] = w[i - 1], w[i]
            b[i] = -4 * t3 - w[i - 1] - w[i]
            d[i] = -(absorb * mean[i] + GEOTHERMAL - t3 * T[i] + flow)
        end
        solveTridiagonal(a, b, c, d, n)
        local step = 0
        for i = 1, n do
            local t = math.max(3, T[i] + d[i])
            step = math.max(step, math.abs(t - T[i]))
            T[i] = t
        end
        if step < 1e-3 then break end
    end

    -- The seasons: each band's first harmonic, with heat given out linear about its mean. Its land (its
    -- air's column and its ground's skin) and its sea (its mixed layer) answer apart, each trading heat
    -- with the other through its air (North & Coakley 1979's land and sea), so a coast's sea calms its
    -- land; the seasons' heat moved between bands is small beside it and left out.
    local swing, seaSwing = {}, {}
    if p.omega == 0 then
        for i = 1, n do swing[i], seaSwing[i] = 0, 0 end
    else
        local omega, landHeat = p.omega, p.landHeat
        local sea = math.min(math.max(inputs.ocean or 0, 0), 1)
        local k = EXCHANGE * pressure
        local kl, ks = k * sea, k * (1 - sea) -- what land gets from sea, and sea from land, per kelvin
        for i = 1, n do
            local B = 4 * emissivity * SIGMA * T[i] ^ 3
            -- [zl, -kl; -ks, zs] (land, sea) = forcing (1, 1), by Cramer's rule.
            local lr, li = B + kl, omega * landHeat
            local sr, si = B + ks, omega * p.seaHeat
            local detr, deti = lr * sr - li * si - kl * ks, lr * si + li * sr
            local det = math.sqrt(detr * detr + deti * deti)
            local force = absorb * math.abs(season[i])
            local cap = 2 * (T[i] - 3) -- no colder than space
            swing[i] = math.min(2 * force * math.sqrt((sr + kl) ^ 2 + si * si) / det, cap)
            seaSwing[i] = math.min(2 * force * math.sqrt((lr + ks) ^ 2 + li * li) / det, cap)
        end
    end

    local summary = { locked = locked, temperature = T, swing = swing, seaSwing = seaSwing, angles = {} }
    local total, frozen, liquid = 0, 0, 0
    local boil = pressure >= 0.00612 and boiling(pressure) or nil -- liquid only above water's triple point
    local iceLine = 90
    for i = 1, n do
        local angle = math.deg(math.asin(x[i]))
        summary.angles[i] = locked and angle + 90 or angle
        total = total + T[i]
        if T[i] < FREEZE then
            frozen = frozen + 1
            iceLine = math.min(iceLine, locked and 90 - angle or math.abs(angle))
        elseif boil and T[i] >= MELT and T[i] < boil then
            liquid = liquid + 1
        end
    end
    summary.mean = total / n
    summary.frozen, summary.liquid, summary.iceLine = frozen / n, liquid / n, iceLine
    local half = n / 2
    summary.equator = (T[half] + T[half + 1]) / 2
    if locked then
        summary.pole, summary.substellar = T[1], T[n]
        local night, day = 0, 0
        for i = 1, half do night, day = night + T[i], day + T[n + 1 - i] end
        summary.day, summary.night = day / half, night / half
    else
        summary.pole = (T[1] + T[n]) / 2
    end

    -- Its Hadley cells end where they turn baroclinically unstable (Held 2000): their reach grows as the
    -- square root of a slower, smaller world's turn, Earth's about 30 degrees.
    if pressure <= 0 then
        summary.hadley = 0
    elseif locked then
        summary.hadley = 90
    else
        local reach = (inputs.day / 24) * (EARTH_RADIUS / inputs.radius)
        summary.hadley = math.min(90, 30 * (summary.mean / 288) ^ 0.25 * math.sqrt(reach))
    end
    return summary
end

return Climate
