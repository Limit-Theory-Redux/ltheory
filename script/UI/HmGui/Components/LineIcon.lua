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

---@class (exact) LineIconShape
---@field lines number[][]
---@field arcs number[][]

---@param pts number[] x1, y1, x2, y2, ... a closed outline
---@return number[][]
local function loop(pts)
    ---@type number[][]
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

--- A rank chevron, its point up at `y`
---@param y number
---@return number[][]
local function chevron(y)
    return { { 0.2, y + 0.2, 0.5, y, 0 }, { 0.5, y, 0.8, y + 0.2, 0 } }
end

local STAR4 = { 0.5, 0.08, 0.61, 0.39, 0.92, 0.5, 0.61, 0.61, 0.5, 0.92, 0.39, 0.61, 0.08, 0.5, 0.39, 0.39 }
local CROWN = { 0.18, 0.72, 0.18, 0.34, 0.34, 0.5, 0.5, 0.24, 0.66, 0.5, 0.82, 0.34, 0.82, 0.72 }

--- A shield's outline
---@return number[][]
local function shield()
    return {
        { 0.5, 0.10, 0.84, 0.22, 0 }, { 0.84, 0.22, 0.81, 0.52, 0 }, { 0.81, 0.52, 0.5, 0.90, 30 },
        { 0.5, 0.10, 0.16, 0.22, 0 }, { 0.16, 0.22, 0.19, 0.52, 0 }, { 0.5, 0.90, 0.19, 0.52, 30 },
    }
end

--- A plus sign, its middle at `y` and `r` to each tip
---@param y number
---@param r number
---@return number[][]
local function plus(y, r)
    return { { 0.5, y - r, 0.5, y + r, 0 }, { 0.5 - r, y, 0.5 + r, y, 0 } }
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
    ship = shape(loop({ 0.5, 0.14, 0.86, 0.5, 0.5, 0.86, 0.14, 0.5 }), { { 0.16, 0, 360 } }),
    resource = shape(loop(HEX)),
    cargo = shape(with(loop({ 0.18, 0.32, 0.82, 0.32, 0.82, 0.82, 0.18, 0.82 }), {
        { 0.24, 0.18, 0.76, 0.18, 0 }, { 0.42, 0.5, 0.58, 0.5, 0 },
    })),
    station = shape(with(
        loop({ 0.18, 0.18, 0.82, 0.18, 0.82, 0.82, 0.18, 0.82 }),
        loop({ 0.40, 0.40, 0.60, 0.40, 0.60, 0.60, 0.40, 0.60 })
    )),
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
    -- Bounty tiers, Petty to Dreadnought: each a step more insignia than
    -- the last (BountyBadge)
    bounty1 = shape(chevron(0.4)),
    bounty2 = shape(with(chevron(0.28), chevron(0.5))),
    bounty3 = shape(with(with(chevron(0.18), chevron(0.4)), chevron(0.62))),
    bounty4 = shape(with(loop({ 0.5, 0.1, 0.9, 0.5, 0.5, 0.9, 0.1, 0.5 }),
        { { 0.33, 0.6, 0.5, 0.43, 0 }, { 0.5, 0.43, 0.67, 0.6, 0 } })),
    bounty5 = shape(loop(STAR4)),
    bounty6 = shape(with(loop(CROWN), { { 0.18, 0.82, 0.82, 0.82, 0 } })),
    bounty7 = shape(with(loop(CROWN), { { 0.16, 0.80, 0.84, 0.80, 0 }, { 0.24, 0.90, 0.76, 0.90, 0 } })),
    info = shape({ { 0.5, 0.46, 0.5, 0.7, 0 }, { 0.5, 0.31, 0.5, 0.32, 0 } }, { { 0.78, 0, 360 } }),
    -- A cross: clear, close
    close = shape({ { 0.14, 0.14, 0.86, 0.86, 0 }, { 0.86, 0.14, 0.14, 0.86, 0 } }),
}
LineIcon.ICONS = ICONS

-- The action bar's: a mounted tool by its kind (`tool_<kind>`) ...
ICONS.tool_mining = ICONS.miner
ICONS.tool_salvage = shape(with(loop({ 0.36, 0.60, 0.64, 0.60, 0.64, 0.88, 0.36, 0.88 }), {
    { 0.38, 0.10, 0.62, 0.10, 0 }, { 0.38, 0.10, 0.14, 0.80, 0 }, { 0.62, 0.10, 0.86, 0.80, 0 },
}))
ICONS.tool_scoop = ICONS.harvester
ICONS.tool_collector = shape({}, { { 0.24, 0, 360 }, { 0.80, -35, 70 }, { 0.80, 85, 70 }, { 0.80, 205, 70 } })
-- a rake: a bar and four tines
ICONS.tool_harrow = shape({
    { 0.5, 0.06, 0.5, 0.36, 0 }, { 0.12, 0.36, 0.88, 0.36, 0 },
    { 0.12, 0.36, 0.12, 0.90, -20 }, { 0.37, 0.36, 0.37, 0.90, -20 },
    { 0.63, 0.36, 0.63, 0.90, 20 }, { 0.88, 0.36, 0.88, 0.90, 20 },
})
ICONS.tool_moon = shape({
    { 0.5, 0.08, 0.5, 0.54, 0 }, { 0.36, 0.40, 0.5, 0.54, 0 }, { 0.64, 0.40, 0.5, 0.54, 0 },
    { 0.10, 0.88, 0.90, 0.88, 80 },
})
ICONS.tool_planet = ICONS.tool_moon
ICONS.tool_carve = shape(with(loop({ 0.42, 0.14, 0.74, 0.22, 0.86, 0.5, 0.7, 0.82, 0.36, 0.86, 0.14, 0.6, 0.2, 0.3 }), {
    { 0.62, 0.10, 0.36, 0.90, 0 },
}))
-- ... and an active module by its ability (`ability_<key>`)
ICONS.ability_afterburner = shape({
    { 0.18, 0.20, 0.48, 0.5, 0 }, { 0.48, 0.5, 0.18, 0.80, 0 },
    { 0.50, 0.20, 0.80, 0.5, 0 }, { 0.80, 0.5, 0.50, 0.80, 0 },
})
ICONS.ability_shieldBoost = shape(with(shield(), plus(0.46, 0.15)))
ICONS.ability_damageBarrier = shape(with(shield(), { { 0.34, 0.38, 0.66, 0.38, 0 }, { 0.36, 0.56, 0.64, 0.56, 0 } }))
ICONS.ability_repairPulse = shape(plus(0.5, 0.20), { { 0.82, 0, 360 } })
ICONS.ability_repairDrone = shape(with(loop({ 0.5, 0.06, 0.94, 0.86, 0.06, 0.86 }), plus(0.62, 0.14)))
ICONS.ability_surveyScan = shape({}, {
    { 0.18, 0, 360 }, { 0.54, 0, 90 }, { 0.92, 0, 90 },
})
ICONS.ability_chaff = shape({
    { 0.5, 0.92, 0.5, 0.68, 0 }, { 0.5, 0.52, 0.5, 0.38, 0 }, { 0.5, 0.22, 0.5, 0.12, 0 },
    { 0.38, 0.78, 0.29, 0.60, 0 }, { 0.22, 0.46, 0.14, 0.30, 0 },
    { 0.62, 0.78, 0.71, 0.60, 0 }, { 0.78, 0.46, 0.86, 0.30, 0 },
})
ICONS.ability_cloakField = shape(loop({ 0.5, 0.30, 0.70, 0.5, 0.5, 0.70, 0.30, 0.5 }), {
    { 0.88, 10, 40 }, { 0.88, 70, 40 }, { 0.88, 130, 40 }, { 0.88, 190, 40 }, { 0.88, 250, 40 }, { 0.88, 310, 40 },
})
ICONS.ability_interdictPulse = shape({ { 0.22, 0.22, 0.78, 0.78, 0 } }, { { 0.80, 0, 360 } })
ICONS.ability_gravField = shape({
    { 0.5, 0.04, 0.5, 0.30, 0 }, { 0.40, 0.20, 0.5, 0.30, 0 }, { 0.60, 0.20, 0.5, 0.30, 0 },
    { 0.5, 0.96, 0.5, 0.70, 0 }, { 0.40, 0.80, 0.5, 0.70, 0 }, { 0.60, 0.80, 0.5, 0.70, 0 },
    { 0.04, 0.5, 0.30, 0.5, 0 }, { 0.20, 0.40, 0.30, 0.5, 0 }, { 0.20, 0.60, 0.30, 0.5, 0 },
    { 0.96, 0.5, 0.70, 0.5, 0 }, { 0.80, 0.40, 0.70, 0.5, 0 }, { 0.80, 0.60, 0.70, 0.5, 0 },
})
ICONS.ability_gravTether = shape(with(with(
    loop({ 0.22, 0.62, 0.38, 0.78, 0.22, 0.94, 0.06, 0.78 }),
    loop({ 0.78, 0.06, 0.94, 0.22, 0.78, 0.38, 0.62, 0.22 })),
    { { 0.30, 0.70, 0.70, 0.30, 0 } }))
ICONS.ability_weaponOverclock = shape({
    { 0.60, 0.06, 0.28, 0.54, 0 }, { 0.28, 0.54, 0.70, 0.46, 0 }, { 0.70, 0.46, 0.40, 0.94, 0 },
})
ICONS.ability_fireControl = shape({
    { 0.12, 0.34, 0.12, 0.12, 0 }, { 0.12, 0.12, 0.34, 0.12, 0 },
    { 0.66, 0.12, 0.88, 0.12, 0 }, { 0.88, 0.12, 0.88, 0.34, 0 },
    { 0.88, 0.66, 0.88, 0.88, 0 }, { 0.88, 0.88, 0.66, 0.88, 0 },
    { 0.34, 0.88, 0.12, 0.88, 0 }, { 0.12, 0.88, 0.12, 0.66, 0 },
}, { { 0.24, 0, 360 } })
ICONS.ability_barrowAnchor = shape({
    { 0.5, 0.22, 0.5, 0.92, 0 }, { 0.30, 0.36, 0.70, 0.36, 0 },
    { 0.12, 0.62, 0.5, 0.92, -45 }, { 0.88, 0.62, 0.5, 0.92, 45 },
}, { { 0.16, 0, 360 } })
ICONS.ability_bloodprice = shape(with(loop({ 0.5, 0.06, 0.80, 0.60, 0.5, 0.94, 0.20, 0.60 }), {
    { 0.36, 0.62, 0.64, 0.62, 0 },
}))
ICONS.ability_balefulEye = shape(loop({ 0.04, 0.5, 0.30, 0.24, 0.70, 0.24, 0.96, 0.5, 0.70, 0.76, 0.30, 0.76 }),
    { { 0.26, 0, 360 } })
ICONS.ability_overdueClock = shape({ { 0.5, 0.5, 0.5, 0.20, 0 }, { 0.5, 0.5, 0.30, 0.60, 0 } }, { { 0.88, 0, 360 } })
ICONS.ability_foundryHeart = shape(loop({ 0.5, 0.94, 0.08, 0.46, 0.28, 0.12, 0.5, 0.30, 0.72, 0.12, 0.92, 0.46 }), {
    { 0.24, 0, 360 },
})
-- a mask: a face with two eyes
ICONS.ability_falseFace = shape(with(loop({ 0.14, 0.12, 0.86, 0.12, 0.80, 0.62, 0.5, 0.94, 0.20, 0.62 }), {
    { 0.28, 0.40, 0.42, 0.40, 0 }, { 0.58, 0.40, 0.72, 0.40, 0 },
}))
-- a wave going flat
ICONS.ability_silence = shape({
    { 0.04, 0.5, 0.14, 0.20, 0 }, { 0.14, 0.20, 0.26, 0.80, 0 }, { 0.26, 0.80, 0.36, 0.34, 0 },
    { 0.36, 0.34, 0.46, 0.5, 0 }, { 0.46, 0.5, 0.96, 0.5, 0 },
})
-- two linked rings
ICONS.ability_conjoinedFate = shape(with(
    loop({ 0.06, 0.5, 0.22, 0.26, 0.46, 0.26, 0.62, 0.5, 0.46, 0.74, 0.22, 0.74 }),
    loop({ 0.38, 0.5, 0.54, 0.26, 0.78, 0.26, 0.94, 0.5, 0.78, 0.74, 0.54, 0.74 })))
-- a hanging bowl and its smoke
ICONS.ability_censer = shape(with(loop({ 0.20, 0.56, 0.80, 0.56, 0.66, 0.90, 0.34, 0.90 }), {
    { 0.36, 0.42, 0.36, 0.10, 35 }, { 0.62, 0.42, 0.62, 0.10, -35 },
}))
-- a bell
ICONS.ability_vesperBell = shape(with(loop({ 0.36, 0.16, 0.64, 0.16, 0.72, 0.60, 0.90, 0.76, 0.10, 0.76, 0.28, 0.60 }), {
    { 0.42, 0.92, 0.58, 0.92, 0 },
}))
-- a flask and its flame
ICONS.ability_cuttingStill = shape(with(loop({ 0.42, 0.10, 0.58, 0.10, 0.58, 0.32, 0.80, 0.68, 0.20, 0.68, 0.42, 0.32 }), {
    { 0.40, 0.92, 0.50, 0.78, 0 }, { 0.60, 0.92, 0.50, 0.78, 0 },
}))
ICONS.ability_onboardRefine = shape(with(loop(HEX), {
    { 0.5, 0.30, 0.5, 0.68, 0 }, { 0.36, 0.54, 0.5, 0.68, 0 }, { 0.64, 0.54, 0.5, 0.68, 0 },
}))

--- Each overview category's icon: what a row (or a marker in the world) is
--- is told by its icon
---@type table<string, string>
LineIcon.CATEGORY = {
    celestial = "planet",
    station = "station",
    gate = "gate",
    ship = "ship",
    asteroid = "asteroid",
    salvage = "cargo",
    resource = "harvester",
}

--- A point on a quadratic curve from (x1, y1) to (x2, y2) through control
--- (qx, qy), at `t`.
---@param x1 number
---@param y1 number
---@param qx number
---@param qy number
---@param x2 number
---@param y2 number
---@param t number
---@return number, number
local function quad(x1, y1, qx, qy, x2, y2, t)
    local u = 1 - t
    return u * u * x1 + 2 * u * t * qx + t * t * x2, u * u * y1 + 2 * u * t * qy + t * t * y2
end

--- Draw an icon centred on screen pixel (x, y), `size` pixels square, in
--- immediate mode (the world overlay, under the Gui): the same strokes as
--- `draw`.
---@param name string an ICONS key (an unknown one draws `cargo`)
---@param x number
---@param y number
---@param size number
---@param color Color
---@param weight number|nil stroke width in pixels (default: a twelfth of the size, at least 1.25)
function LineIcon.drawAt(name, x, y, size, color, weight)
    local DrawEx = require("UI.DrawEx")
    local icon = ICONS[name] or ICONS.cargo
    local w = weight or math.max(1.25, size / 12)
    local x0, y0 = x - size / 2, y - size / 2
    for _, a in ipairs(icon.arcs) do
        local r = size * a[1] / 2
        local n = math.max(4, math.ceil(math.abs(a[3]) / 15))
        ---@type number|nil, number|nil
        local px, py
        for i = 0, n do
            local ang = math.rad(a[2] + a[3] * i / n)
            local qx, qy = x + r * math.sin(ang), y - r * math.cos(ang)
            if px and py then DrawEx.SimpleLine(px, py, qx, qy, color, w) end
            px, py = qx, qy
        end
    end
    for _, l in ipairs(icon.lines) do
        local x1, y1 = x0 + l[1] * size, y0 + l[2] * size
        local x2, y2 = x0 + l[3] * size, y0 + l[4] * size
        if l[5] == 0 then
            DrawEx.SimpleLine(x1, y1, x2, y2, color, w)
        else
            -- Bent `bend` degrees clockwise: it bows to the left of its way
            local dx, dy = x2 - x1, y2 - y1
            local len = math.sqrt(dx * dx + dy * dy)
            local h = len / 2 * math.tan(math.rad(l[5]) / 4) * 2
            local nx, ny = dy / math.max(len, 1e-6), -dx / math.max(len, 1e-6)
            local qx, qy = (x1 + x2) / 2 + nx * h, (y1 + y2) / 2 + ny * h
            local px, py = x1, y1
            for i = 1, 6 do
                local cx, cy = quad(x1, y1, qx, qy, x2, y2, i / 6)
                DrawEx.SimpleLine(px, py, cx, cy, color, w)
                px, py = cx, cy
            end
        end
    end
end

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
