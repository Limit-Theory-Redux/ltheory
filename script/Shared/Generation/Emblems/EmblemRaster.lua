local max, min, floor, sqrt = math.max, math.min, math.floor, math.sqrt

-- Design: doc/script/emblems.md

---Pixels of an emblem's layers. A shape covers a pixel by its distance from its middle, so edges are smooth without
---drawing larger first.
---@class EmblemRaster
local Raster = {}

-- What a picture shows, against an emblem's height of 2: a little air round it.
local SPAN = 2.1
-- Tiles of this many pixels a side: a shape far from a tile's middle covers all of it or nothing.
local TILE = 8
-- How far a shape's distance can be off (some are only near a distance).
local LOOSE = 1.8

local function display(v)
    v = max(0, min(1, v))
    return floor(255 * (v <= 0.0031308 and 12.92 * v or 1.055 * v ^ (1 / 2.4) - 0.055) + 0.5)
end

---Draws `layers` into a square of `size` pixels: `put(x, y, r, g, b, a)` is called with every pixel, from the top left,
---its colour as it is displayed and its cover, 0..255.
---@param layers EmblemLayer[]
---@param size integer
---@param put fun(x: integer, y: integer, r: integer, g: integer, b: integer, a: integer)
function Raster.draw(layers, size, put)
    local unit = SPAN / size
    local reach = TILE * unit * sqrt(0.5) * LOOSE + unit
    local near, whole = {}, {}
    for ty = 0, size - 1, TILE do
        for tx = 0, size - 1, TILE do
            local cx, cy = (tx + TILE / 2 - size / 2) * unit, (size / 2 - ty - TILE / 2) * unit
            local n = 0
            for i = 1, #layers do
                local d = layers[i].shape(cx, cy)
                if d < reach then
                    n = n + 1
                    near[n], whole[n] = layers[i], d < -reach
                end
            end
            for y = ty, min(ty + TILE, size) - 1 do
                for x = tx, min(tx + TILE, size) - 1 do
                    local px, py = (x + 0.5 - size / 2) * unit, (size / 2 - y - 0.5) * unit
                    -- The colours are held times their cover.
                    local r, g, b, a = 0, 0, 0, 0
                    for i = 1, n do
                        local layer = near[i]
                        local v = whole[i] and 1 or max(0, min(1, 0.5 - layer.shape(px, py) / unit))
                        if v > 0 then
                            local c, to = layer.color, layer.alpha or 1
                            local cr, cg, cb = c[1], c[2], c[3]
                            if layer.by then
                                local o, t = layer.other, max(0, min(1, 0.5 - layer.by(px, py) / unit))
                                cr, cg, cb = cr + (o[1] - cr) * t, cg + (o[2] - cg) * t, cb + (o[3] - cb) * t
                            end
                            r, g, b = r + (cr * to - r) * v, g + (cg * to - g) * v, b + (cb * to - b) * v
                            a = a + (to - a) * v
                        end
                    end
                    if a > 0 then
                        put(x, y, display(r / a), display(g / a), display(b / a), floor(a * 255 + 0.5))
                    else
                        put(x, y, 0, 0, 0, 0)
                    end
                end
            end
        end
    end
end

return Raster
