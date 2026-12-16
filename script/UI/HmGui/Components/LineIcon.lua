--- Line icons: one stroke weight, drawn with Gui strokes, so they are crisp
--- at any size and tint with the text beside them. What kind a thing is
--- (a crew, a module, an item) is told by its icon, not by a colour.
---
--- Each icon is strokes on a unit square (0, 0 top left to 1, 1 bottom
--- right): `lines`, each `{ x1, y1, x2, y2, bend }` (`bend` degrees of
--- curve, clockwise; 0 straight), and `arcs`, each `{ d, start, sweep }`
--- round the centre, `d` across (a fraction of the square), from `start`
--- degrees (0 up, clockwise) through `sweep`.
local LineIcon = {}

---@class LineIconShape
---@field lines number[][]
---@field arcs number[][]

---@param pts number[] x1, y1, x2, y2, ... a closed outline
---@return number[][]
local function loop(pts)
    local out = {}
    local n = #pts / 2
    for i = 1, n do
        local j = i % n + 1
        out[#out + 1] = { pts[2 * i - 1], pts[2 * i], pts[2 * j - 1], pts[2 * j], 0 }
    end
    return out
end

---@param list number[][]
---@param more number[][]
---@return number[][]
local function with(list, more)
    for _, s in ipairs(more) do list[#list + 1] = s end
    return list
end

---@param lines number[][]
---@param arcs number[][]|nil
---@return LineIconShape
local function shape(lines, arcs)
    return { lines = lines, arcs = arcs or {} }
end

local HEX = { 0.5, 0.14, 0.81, 0.32, 0.81, 0.68, 0.5, 0.86, 0.19, 0.68, 0.19, 0.32 }

---@type table<string, LineIconShape>
local ICONS = {
    -- Crew and forces
    miner = shape({
        { 0.24, 0.82, 0.68, 0.34, 0 },
        { 0.36, 0.18, 0.86, 0.62, 70 },
    }),
    trader = shape({
        { 0.18, 0.36, 0.82, 0.36, 0 }, { 0.66, 0.22, 0.82, 0.36, 0 },
        { 0.82, 0.64, 0.18, 0.64, 0 }, { 0.34, 0.78, 0.18, 0.64, 0 },
    }),
    worker = shape(loop(HEX), { { 0.30, 0, 360 } }),
    harvester = shape({
        { 0.18, 0.24, 0.82, 0.24, 0 },
        { 0.18, 0.24, 0.44, 0.58, 0 }, { 0.82, 0.24, 0.56, 0.58, 0 },
        { 0.44, 0.58, 0.44, 0.84, 0 }, { 0.56, 0.58, 0.56, 0.84, 0 },
    }),
    lunar = shape({ { 0.62, 0.5, 0.94, 0.5, 0 } }, { { 0.62, 200, 250 } }),
    mercenary = shape({
        { 0.5, 0.12, 0.82, 0.24, 0 }, { 0.82, 0.24, 0.79, 0.52, 0 }, { 0.79, 0.52, 0.5, 0.88, 30 },
        { 0.5, 0.12, 0.18, 0.24, 0 }, { 0.18, 0.24, 0.21, 0.52, 0 }, { 0.5, 0.88, 0.21, 0.52, 30 },
    }),
    drone = shape(loop({ 0.5, 0.16, 0.84, 0.8, 0.16, 0.8 })),

    -- Fittings
    weapon = shape({
        { 0.5, 0.08, 0.5, 0.3, 0 }, { 0.5, 0.7, 0.5, 0.92, 0 },
        { 0.08, 0.5, 0.3, 0.5, 0 }, { 0.7, 0.5, 0.92, 0.5, 0 },
    }, { { 0.56, 0, 360 } }),
    tool = shape({
        { 0.18, 0.82, 0.62, 0.38, 0 },
        { 0.72, 0.28, 0.86, 0.14, 0 }, { 0.74, 0.4, 0.9, 0.4, 0 }, { 0.6, 0.26, 0.6, 0.1, 0 },
    }),
    module = shape(with(loop({ 0.28, 0.28, 0.72, 0.28, 0.72, 0.72, 0.28, 0.72 }), {
        { 0.4, 0.28, 0.4, 0.14, 0 }, { 0.6, 0.28, 0.6, 0.14, 0 },
        { 0.4, 0.72, 0.4, 0.86, 0 }, { 0.6, 0.72, 0.6, 0.86, 0 },
        { 0.28, 0.5, 0.14, 0.5, 0 }, { 0.72, 0.5, 0.86, 0.5, 0 },
    })),

    -- Things
    ship = shape(loop({ 0.5, 0.12, 0.82, 0.86, 0.5, 0.68, 0.18, 0.86 })),
    resource = shape(loop(HEX)),
    cargo = shape(with(loop({ 0.18, 0.32, 0.82, 0.32, 0.82, 0.82, 0.18, 0.82 }), {
        { 0.24, 0.18, 0.76, 0.18, 0 }, { 0.42, 0.5, 0.58, 0.5, 0 },
    })),
    station = shape({
        { 0.08, 0.5, 0.22, 0.5, 0 }, { 0.78, 0.5, 0.92, 0.5, 0 },
        { 0.5, 0.36, 0.5, 0.64, 0 },
    }, { { 0.56, 0, 360 } }),
    faction = shape({
        { 0.26, 0.14, 0.26, 0.88, 0 },
        { 0.26, 0.18, 0.8, 0.3, 0 }, { 0.8, 0.3, 0.26, 0.52, 0 },
    }),
    credits = shape({
        { 0.6, 0.36, 0.4, 0.42, -60 }, { 0.4, 0.42, 0.6, 0.6, 0 }, { 0.6, 0.6, 0.4, 0.66, 60 },
    }, { { 0.7, 0, 360 } }),
    planet = shape({ { 0.06, 0.62, 0.94, 0.38, 0 } }, { { 0.6, 0, 360 } }),
    gate = shape({
        { 0.5, 0.06, 0.5, 0.2, 0 }, { 0.5, 0.8, 0.5, 0.94, 0 },
    }, { { 0.74, 0, 360 }, { 0.38, 0, 360 } }),
    asteroid = shape(loop({ 0.42, 0.14, 0.74, 0.22, 0.86, 0.5, 0.7, 0.82, 0.36, 0.86, 0.14, 0.6, 0.2, 0.3 })),
    info = shape({ { 0.5, 0.46, 0.5, 0.7, 0 }, { 0.5, 0.31, 0.5, 0.32, 0 } }, { { 0.78, 0, 360 } }),
}
LineIcon.ICONS = ICONS

--- Whether there is an icon of this name.
---@param name string|nil
---@return boolean
function LineIcon.has(name)
    return name ~= nil and ICONS[name] ~= nil
end

--- Draw an icon `size` pixels square (a widget in the current container).
---@param name string an ICONS key (an unknown one draws `cargo`)
---@param size number pixels
---@param color Color
---@param weight number|nil stroke width in pixels (default: a twelfth of the size, at least 1.25)
function LineIcon.draw(name, size, color, weight)
    local icon = ICONS[name] or ICONS.cargo
    local w = weight or math.max(1.25, size / 12)
    Gui:beginStackContainer()
    Gui:setFixedSize(size, size)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    for _, a in ipairs(icon.arcs) do
        local d = size * a[1]
        Gui:arc(color, w, a[2], a[3])
        Gui:setFixedSize(d, d)
    end
    for _, l in ipairs(icon.lines) do
        Gui:strokeBetween(color, l[1], l[2], l[3], l[4], l[5], w)
        Gui:setFixedSize(size, size)
        Gui:setStrokeRoundCaps(true)
    end
    Gui:endContainer()
end

return LineIcon
