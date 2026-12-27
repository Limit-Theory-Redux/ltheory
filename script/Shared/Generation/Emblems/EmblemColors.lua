local cos, sin, max, min, pi = math.cos, math.sin, math.max, math.min, math.pi

---The shades of an emblem, linear RGB (`{ r, g, b }`, 0..1): made in OKLCH, so that every hue is equally strong.
---A hue is a share of a turn.
---@class EmblemColors
local Colors = {}

---@param lightness number
---@param chroma number
---@param hue number
---@return number[]
local function oklch(lightness, chroma, hue)
    local a, b = chroma * cos(hue * 2 * pi), chroma * sin(hue * 2 * pi)
    local l = (lightness + 0.3963377774 * a + 0.2158037573 * b) ^ 3
    local m = (lightness - 0.1055613458 * a - 0.0638541728 * b) ^ 3
    local s = (lightness - 0.0894841775 * a - 1.291485548 * b) ^ 3
    local r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
    local g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
    local bl = -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s
    return { max(0, min(1, r)), max(0, min(1, g)), max(0, min(1, bl)) }
end

local function linear(v) return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end

---The hue of a displayed colour, in steps of 1/256.
---@return number
function Colors.hueOf(r, g, b)
    r, g, b = linear(r), linear(g), linear(b)
    local l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ^ (1 / 3)
    local m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ^ (1 / 3)
    local s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ^ (1 / 3)
    local a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s
    local bb = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
    return math.floor((math.atan2(bb, a) / (2 * pi)) % 1 * 256 + 0.5) / 256 % 1
end

---A faction's shades: from `hue` a deep, a vivid, a pale and a nearly black one, from `other` one more; and a
---half step beside each (`deep2`, ...), for what lies quietly on a field.
---@param hue number
---@param other number
---@return table<string, number[]>
function Colors.shades(hue, other)
    return {
        deep = oklch(0.31, 0.075, hue), vivid = oklch(0.70, 0.15, hue), pale = oklch(0.94, 0.028, hue + 0.02),
        other = oklch(0.80, 0.125, other), ink = oklch(0.18, 0.02, hue),
        deep2 = oklch(0.39, 0.09, hue), vivid2 = oklch(0.62, 0.145, hue), pale2 = oklch(0.86, 0.055, hue),
        other2 = oklch(0.72, 0.125, other), ink2 = oklch(0.27, 0.05, hue),
    }
end

---How strongly two shades stand out from each other (WCAG): 1 not at all, 21 black on white.
---@return number
function Colors.contrast(a, b)
    local la = 0.2126 * a[1] + 0.7152 * a[2] + 0.0722 * a[3]
    local lb = 0.2126 * b[1] + 0.7152 * b[2] + 0.0722 * b[3]
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
end

return Colors
