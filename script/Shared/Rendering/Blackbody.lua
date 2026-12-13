--- A black body's colour by its temperature: the colour of a star's disc and of the light it casts, and
--- of its mark on the maps. From the Planckian locus's chromaticity (Kang et al. 2002, 1667 to 25000 K;
--- clamped beyond), in linear sRGB, its brightest channel 1. Below 1667 K it dims toward deep red, as
--- a brown dwarf's faint glow.
local Blackbody = {}

---The locus's chromaticity (x, y) at `k` kelvin, 1667 to 25000.
local function chromaticity(k)
    local k2, k3 = k * k, k * k * k
    local x
    if k <= 4000 then
        x = -0.2661239e9 / k3 - 0.2343589e6 / k2 + 0.8776956e3 / k + 0.179910
    else
        x = -3.0258469e9 / k3 + 2.1070379e6 / k2 + 0.2226347e3 / k + 0.240390
    end
    local x2, x3 = x * x, x * x * x
    local y
    if k <= 2222 then
        y = -1.1063814 * x3 - 1.34811020 * x2 + 2.18555832 * x - 0.20219683
    elseif k <= 4000 then
        y = -0.9549476 * x3 - 1.37418593 * x2 + 2.09137015 * x - 0.16748867
    else
        y = 3.0817580 * x3 - 5.87338670 * x2 + 3.75112997 * x - 0.37001483
    end
    return x, y
end

---The colour at `kelvin`, linear sRGB, its brightest channel 1 (dimmer below 1667 K).
---@param kelvin number
---@return number r, number g, number b
function Blackbody.rgb(kelvin)
    local k = Math.Clamp(kelvin or 5772, 1667, 25000)
    local x, y = chromaticity(k)
    local X, Y, Z = x / y, 1, (1 - x - y) / y
    local r = math.max(0, 3.2406 * X - 1.5372 * Y - 0.4986 * Z)
    local g = math.max(0, -0.9689 * X + 1.8758 * Y + 0.0415 * Z)
    local b = math.max(0, 0.0557 * X - 0.2040 * Y + 1.0570 * Z)
    local m = math.max(r, g, b, 1e-6)
    r, g, b = r / m, g / m, b / m
    if kelvin and kelvin < 1667 then
        -- Cooler: deeper red and dimmer, its green and blue gone first.
        local t = Math.Clamp((kelvin - 500) / 1167, 0, 1)
        r, g, b = r * (0.35 + 0.65 * t), g * t * t, b * t * t * t
    end
    return r, g, b
end

---The colour at `kelvin` as a Vec3f (linear).
---@param kelvin number
---@return Vec3f
function Blackbody.color(kelvin)
    return Vec3f(Blackbody.rgb(kelvin))
end

---The colour at `kelvin` for the UI and the maps: { r, g, b } in sRGB (their colours' space).
---@param kelvin number
---@return number[]
function Blackbody.ui(kelvin)
    local r, g, b = Blackbody.rgb(kelvin)
    return { r ^ (1 / 2.2), g ^ (1 / 2.2), b ^ (1 / 2.2) }
end

return Blackbody
