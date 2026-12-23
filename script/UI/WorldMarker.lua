local DrawEx = require("UI.DrawEx")
local PoiIcons = require("UI.PoiIcons")
local LineIcon = require("UI.HmGui.Components.LineIcon")
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")

--- One look for everything marked in the view -- ships, stations, gates, the
--- star, planets and moons, rocks, wrecks, caches and clouds: the icon the
--- overview gives it (LineIcon; a ship its hull class's, UI/PoiIcons) on it, and beside the icon one line, its name and then its
--- distance, dimmer. What to do with it, when there is anything, goes on a
--- second line under the name, and only for the one being looked at.
---
--- Sizes are 1080p pixels, scaled by `s` (`EdgeStyle.hudScale()`).
---
---     local w = WorldMarker.width(name, dist, s)
---     WorldMarker.icon("ship-medium", px, py, s, rgb, 1)
---     WorldMarker.text(px + WorldMarker.clearance(s), py, name, dist, s, nil, 1)
---@class (exact) WorldMarker
---@field FONT string
---@field DIST_FONT string
---@field ICON_R number
---@field SHIP_ICON_R number
---@field soften fun(rgb: number[]|{ r?: number, g?: number, b?: number }|nil): number[]|nil
---@field clearance fun(s: number, kind?: string): number
---@field iconR fun(s: number, kind?: string): number
---@field lineH fun(s: number): number
---@field width fun(name: string, dist: string|nil, s: number): number
---@field hintWidth fun(hint: string, s: number): number
---@field icon fun(kind: string|nil, x: number, y: number, s: number, rgb: UIRgbColor|number[]|nil, alpha: number)
---@field text fun(x: number, y: number, name: string, dist: string|nil, s: number, color: UIRgbColor|number[]|nil, alpha: number)
---@field hint fun(x: number, y: number, hint: string, s: number, alpha: number, color?: UIRgbColor|number[]|nil)
---@field bar fun(x: number, y: number, width: number, frac: number, color: UIRgbColor|number[]|nil, alpha: number, s: number)
local WorldMarker = {}

WorldMarker.FONT = "RobotoMedium"
--- Distances in a mono face, so their digits hold still as they count
WorldMarker.DIST_FONT = "FiraMono"
WorldMarker.ICON_R = 8       -- non-ship icon, centre to edge
WorldMarker.SHIP_ICON_R = 12 -- ship icon, centre to edge (matches SensorHud MARKER_ICON)
local NAME_SIZE = EdgeStyle.type.label
local DIST_SIZE = EdgeStyle.type.mono
local HINT_SIZE = EdgeStyle.type.caption
local GAP = 6                -- between the name and the distance
local LINE = 16              -- a line's height
local NAME = { 0.89, 0.91, 0.93 }
local DIM = { 0.58, 0.62, 0.67 }
local HINT = { 0.76, 0.80, 0.85 }

--- The overview's icon (LineIcon) for each place kind (PoiIcons) that is
--- not a ship: a marker in the world looks as its row does
---@type table<string, string>
local LINE_OF = {
    star = "planet", planet = "planet", moon = "planet", belt = "planet",
    station = "station", gate = "gate", anomaly = "gate", asteroid = "asteroid",
    salvage = "cargo", cache = "cargo", gas = "harvester", radiation = "harvester",
    signal = "ship",
}

---@param kind string|nil
---@return boolean
local function isShipKind(kind)
    return type(kind) == "string" and kind:sub(1, 5) == "ship-"
end

---@param size number
---@param s number
---@return integer
local function px(size, s)
    return EdgeStyle.screenFontSize(size, s)
end

---@param text string
---@param size integer
---@return number
local function measure(text, size) return Cache.Font(WorldMarker.FONT, size):getSize(text).z end

---@param text string
---@param size integer
---@return number
local function measureDist(text, size) return Cache.Font(WorldMarker.DIST_FONT, size):getSize(text).z end

--- A colour made light and soft, as the place icons are: part way to white.
---@param rgb number[]|{ r?: number, g?: number, b?: number }|nil { r, g, b } or { [1], [2], [3] }
---@return number[]|nil
function WorldMarker.soften(rgb)
    if not rgb then return nil end
    local r, g, b = rgb[1] or rgb.r or 1, rgb[2] or rgb.g or 1, rgb[3] or rgb.b or 1
    return { r + (1 - r) * 0.35, g + (1 - g) * 0.35, b + (1 - b) * 0.35 }
end

--- How far right of the icon's centre the text starts.
---@param s number
---@param kind string|nil
---@return number
function WorldMarker.clearance(s, kind)
    local r = isShipKind(kind) and WorldMarker.SHIP_ICON_R or WorldMarker.ICON_R
    return (r + 6) * s
end

--- The icon's radius at this scale.
---@param s number
---@param kind string|nil
---@return number
function WorldMarker.iconR(s, kind)
    local r = isShipKind(kind) and WorldMarker.SHIP_ICON_R or WorldMarker.ICON_R
    return r * s
end

--- A line's height at this scale.
---@param s number
---@return number
function WorldMarker.lineH(s)
    return math.max(px(NAME_SIZE, s) + 4, LINE * s)
end

--- The width of the name-and-distance line.
---@param name string
---@param dist string|nil
---@param s number
---@return number
function WorldMarker.width(name, dist, s)
    local w = measure(name, px(NAME_SIZE, s))
    if dist and dist ~= "" then w = w + GAP * s + measureDist(dist, px(DIST_SIZE, s)) end
    return w
end

--- The width of a hint line.
---@param hint string
---@param s number
---@return number
function WorldMarker.hintWidth(hint, s) return measure(hint, px(HINT_SIZE, s)) end

--- The icon, centred on (x, y).
---@param kind string|nil a PoiIcons kind
---@param x number
---@param y number
---@param s number
---@param rgb UIRgbColor|number[]|nil its tint (nil: the kind's colour)
---@param alpha number
function WorldMarker.icon(kind, x, y, s, rgb, alpha)
    local line = kind and (LINE_OF[kind] or (PoiIcons.isPlanet(kind) and "planet")
        or (LineIcon.has(kind) and kind)) or nil
    if line then
        local c = rgb or (kind and PoiIcons.COLORS[kind]) or NAME
        local r = WorldMarker.iconR(s, kind)
        LineIcon.drawAt(line, x, y, r * 2.1, Color(c[1], c[2], c[3], alpha))
    else
        PoiIcons.draw(kind, x, y, WorldMarker.iconR(s, kind), rgb, alpha)
    end
end

--- The name and distance, from `x`, centred on `y`.
---@param x number
---@param y number
---@param name string
---@param dist string|nil
---@param s number
---@param color UIRgbColor|number[]|nil the name's colour (nil: the usual pale)
---@param alpha number
function WorldMarker.text(x, y, name, dist, s, color, alpha)
    local c = color or NAME
    local nameSize, distSize = px(NAME_SIZE, s), px(DIST_SIZE, s)
    local h = WorldMarker.lineH(s)
    local nameW = measure(name, nameSize)
    DrawEx.TextAlpha(WorldMarker.FONT, name, nameSize, x, y - h / 2, nameW + 4, h,
        c[1], c[2], c[3], 0.92 * alpha, 0.0, 0.5)
    if dist and dist ~= "" then
        local dx = x + nameW + GAP * s
        DrawEx.TextAlpha(WorldMarker.DIST_FONT, dist, distSize, dx, y - h / 2, measureDist(dist, distSize) + 4, h,
            DIM[1], DIM[2], DIM[3], 0.8 * alpha, 0.0, 0.5)
    end
end

--- What to do with it, on a second line from `x` under a line centred on `y`.
---@param x number
---@param y number
---@param hint string
---@param s number
---@param alpha number
---@param color UIRgbColor|number[]|nil its colour (nil: the usual hint grey; red when something is missing)
function WorldMarker.hint(x, y, hint, s, alpha, color)
    local size = px(HINT_SIZE, s)
    local h = WorldMarker.lineH(s)
    local c = color or HINT
    DrawEx.TextAlpha(WorldMarker.FONT, hint, size, x, y + h / 2, measure(hint, size) + 4, h,
        c[1], c[2], c[3], (color and 0.95 or 0.85) * alpha, 0.0, 0.5)
end

--- A slim harvest/health progress bar starting at `(x, y)` (below the name line).
---@param x number
---@param y number
---@param width number
---@param frac number 0..1 remaining
---@param color UIRgbColor|number[]|nil { r, g, b }
---@param alpha number
---@param s number
function WorldMarker.bar(x, y, width, frac, color, alpha, s)
    local w = math.max(40 * s, width)
    local h = math.max(3, math.floor(4 * s + 0.5))
    local f = math.max(0, math.min(1, frac or 0))
    local c = color or { 0.30, 0.92, 0.85 }
    DrawEx.SimpleRect(x, y, w, h, Color(0.05, 0.07, 0.10, 0.72 * alpha))
    if f > 0.005 then
        DrawEx.SimpleRect(x, y, w * f, h, Color(c[1], c[2], c[3], 0.92 * alpha))
    end
end

return WorldMarker
