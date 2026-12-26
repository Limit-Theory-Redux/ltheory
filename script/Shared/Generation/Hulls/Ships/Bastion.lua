-- Great armoured masses along one bare core, their shells standing off a dark hull with a line of hangar bays between
-- them, guns on the steps of their decks, a spinal gun or a ram at the bow: a capital ship.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local BodyParts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local CapitalParts = require("Shared.Generation.Hulls.Ships.CapitalParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local SLAB, X, Y, smooth, row, plates = BodyParts.SLAB, BodyParts.X, BodyParts.Y, BodyParts.smooth, BodyParts.row,
    BodyParts.plates
local max, min, sin, pi = math.max, math.min, math.sin, math.pi

-- How large a mass is by its place, 0 the foremost to 1 the last (`d.heavy`).
local HEAVY = {
    aft = function(t) return 0.62 + 0.38 * t end,
    fore = function(t) return 1 - 0.32 * t end,
    ends = function(t) return 1 - 0.34 * sin(pi * t) end,
    middle = function(t) return 0.68 + 0.32 * sin(pi * t) end,
}

---@class BastionMass
---@field z0 number
---@field z1 number
---@field w number Half sizes
---@field h number
---@field under number How deep it is below its middle
---@field at fun(t: number): number, number How much of its breadth and of its height it has there, 0 fore to 1 aft

---The masses along the ship, fore to aft.
---@return BastionMass[]
local function massesOf(body, from, to)
    local d, rng = body.d, body.rng
    local n, shares, sum = d.masses, {}, 0
    -- (However wide its gaps, the masses keep most of its length.)
    d.gap = min(d.gap, 0.36 / max(n - 1, 1))
    for i = 1, n do
        shares[i] = 0.7 + 0.8 * rng:getUniform()
        sum = sum + shares[i]
    end
    local room, z, masses = to - from - d.gap * (n - 1), from, {}
    for i = 1, n do
        local t = n > 1 and (i - 1) / (n - 1) or 0.5
        local by, long = HEAVY[d.heavy](t), room * shares[i] / sum
        local high = d.height * by * (0.9 + 0.2 * rng:getUniform())
        masses[i] = { z0 = z, z1 = z + long, w = d.width * by * (0.92 + 0.16 * rng:getUniform()), h = high,
            under = high * d.under }
        z = z + long + d.gap
    end
    return masses
end

---One mass: a dark hull, a shell over it and one under it, its flanks open between them.
---@param front number How much of its breadth its fore end has
local function mass(body, m, front)
    local d, main = body.d, body.main
    local function taper(t)
        return min(front + (1 - front) * smooth(t / 0.3), 0.84 + 0.16 * smooth((1 - t) / 0.12))
    end
    local function low(t) return 0.55 + 0.45 * taper(t) end
    m.at = function(t) return taper(t), low(t) end
    ShipParts.fuselage(body, m.z0 + 0.008, m.z1 - 0.008, function(z)
        return m.w * 0.93 * taper((z - m.z0) / (m.z1 - m.z0))
    end, function(z)
        return (m.h + m.under) / 2 * 0.88 * low((z - m.z0) / (m.z1 - m.z0))
    end, function() return (m.h - m.under) / 2 end, { k = 12, faces = { { row(1, "ribs", { pitch = 40 }) },
        { row(1, "trench", { depth = 10, each = 2500 }) }, { row(1, "ribs", { pitch = 40 }) },
        CapitalParts.flank(body) } })
    ---A shell's line: up a flank from `foot`, over its shoulder, across its roof at `roof`.
    local function shell(foot, shoulder, roof, cut)
        return function(t)
            local w, h = m.w * taper(t), low(t)
            local function at(x, y) return { x, y * h, -d.chevron * (1 - math.abs(x) / m.w) } end
            return { at(-w, foot), at(-w, shoulder), at(-w * cut, roof), at(w * cut, roof), at(w, shoulder),
                at(w, foot) }
        end
    end
    local side = { row(1, "plate", { tone = main, length = 120, across = 1 }) }
    local slope = { row(1, "plate", { tone = main, length = 130, across = 2 }) }
    local faces = { side, slope, CapitalParts.armoured(body), slope, side }
    local thick = m.h * 0.13
    CapitalParts.armour(body, m.z0, m.z1, shell(m.h * d.belt, m.h * d.shoulder, m.h, d.roof), thick, faces)
    CapitalParts.armour(body, m.z0 + d.gap * 0.3, m.z1 - 0.01,
        shell(-m.under * d.belt * 0.6, -m.under * d.shoulder, -m.under, d.roof * 0.92), thick, faces)
end

local BOWS = {}

-- Two prongs either side of a spinal gun.
function BOWS.fork(body, m, from)
    local d, main = body.d, body.main
    local y = (m.h - m.under) / 2
    for _, s in ipairs({ -1, 1 }) do
        body.skin:larger(1.5, function()
            body.skin:beam(function(t)
                local e = smooth(t)
                return { o = { s * m.w * (0.62 - 0.08 * e), y, m.z0 + 0.05 + (from - m.z0 - 0.05) * t }, x = X, y = Y,
                    w = m.w * (0.27 - 0.1 * e), h = (m.h + m.under) / 2 * (0.82 - 0.4 * e) }
            end, 0, 1, SLAB, { plates(body, 100), { row(1, "step", { tone = main, length = 90, height = 5,
                run = 260 }) },
                plates(body, 100), { row(1, "plate", { tone = main, length = 100, across = 2 }),
                    row(0.35, "line"), row(1, "plate", { tone = main, length = 100, across = 2 }) } },
                { k = 10, cap = true, capTone = Fitted.Hull })
        end)
    end
    ShipParts.brow(body, m.w * 0.54, y, from, m.w * 0.14, (m.h + m.under) / 2 * 0.36)
    CapitalParts.lance(body, y, from + 0.03, m.z0 + 0.06, m.w * d.bore, 9)
end

-- A blunt wedge of armour drawn down to a mouth.
function BOWS.ram(body, m, from)
    local d = body.d
    local y, high = (m.h - m.under) / 2, (m.h + m.under) / 2
    local tip = d.bowTip
    local function by(z) return smooth((z - from) / (m.z0 + 0.04 - from)) end
    ShipParts.fuselage(body, from, m.z0 + 0.04, function(z) return m.w * (tip + (0.7 - tip) * by(z)) end,
        function(z) return high * (0.28 + 0.45 * by(z)) end, function(z) return y * by(z) end,
        { k = 12, faces = { plates(body, 130), CapitalParts.armoured(body), plates(body, 130),
            CapitalParts.flank(body, { bays = false }), plates(body, 130), CapitalParts.armoured(body) } })
    ShipParts.brow(body, 0, 0, from, m.w * tip, high * 0.28)
end

-- An upper and a lower jaw round a lit well.
function BOWS.jaws(body, m, from)
    local d, main = body.d, body.main
    local mid, high = (m.h - m.under) / 2, (m.h + m.under) / 2
    for _, jaw in ipairs({ { 0.56, from, 0.74 }, { -0.6, from + (m.z0 - from) * 0.35, 0.6 } }) do
        body.skin:larger(1.6, function()
            body.skin:beam(function(t)
                local e = smooth(t)
                return { o = { 0, mid + high * jaw[1] * (1 - 0.3 * e), m.z0 + 0.05 + (jaw[2] - m.z0 - 0.05) * t },
                    x = X, y = Y, w = m.w * (jaw[3] - (jaw[3] - d.bowTip) * e), h = high * (0.34 - 0.2 * e) }
            end, 0, 1, SLAB, { plates(body, 90), { row(1, "step", { tone = main, length = 90, height = 5, run = 260 }),
                row(0.2, "trench", { depth = 5 }), row(1, "step", { tone = main, length = 90, height = 5,
                    run = 260 }) },
                plates(body, 90), CapitalParts.flank(body, { bays = false }) },
                { k = 10, cap = true, capTone = Fitted.Hull })
        end)
    end
    ShipParts.brow(body, 0, mid, m.z0 + 0.004, m.w * 0.62, high * 0.36)
    CapitalParts.lance(body, mid, from + (m.z0 - from) * 0.45, m.z0 + 0.03, m.w * d.bore * 0.7, 6)
end

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    local tail = 0.86
    local masses = massesOf(body, -1 + d.bowLong, tail)
    local first, last = masses[1], masses[#masses]
    local guns = { heavy = {}, line = {}, ["point-defense"] = {} }
    -- The core, bare between the masses.
    ShipParts.fuselage(body, first.z0 + 0.05, tail - 0.04, function() return d.width * d.core end,
        function() return d.height * d.core end, nil, { k = 10, faces = CapitalParts.structure() })
    for i, m in ipairs(masses) do
        mass(body, m, i == 1 and d.front or 0.86)
        local next = masses[i + 1]
        if next and body.reactors then
            -- A reactor in the open between them, two abreast where they are broad enough.
            local up, down = min(m.h, next.h), min(m.under, next.under)
            local r, wide = (up + down) / 2 * 0.98, min(m.w, next.w) * 0.94
            local pair = wide > r * 1.8
            r = pair and min(r, wide / 2) or min(r, wide)
            CapitalParts.reactor(body, pair and r or 0, (up - down) / 2, (m.z1 + next.z0) / 2, r, d.gap * 1.04)
        elseif next then
            CapitalParts.radiators(body, (m.z1 + next.z0) / 2, d.gap * 0.7, min(m.w, next.w) * 0.9,
                min(m.h, next.h) * 0.7)
        end
        -- Decks on its roof and on its keel, guns on their steps; the longest mass has the most.
        local long = m.z1 - m.z0
        local n = max(1, min(d.tiers, math.floor(long / (d.step * 2.6))))
        local function high(z) return select(2, m.at((z - m.z0) / long)) end
        local roof, steps = CapitalParts.tiers(body, m.h * 0.98, m.z0 + long * 0.2, m.z1 - long * 0.05,
            m.w * d.roof * 0.92, m.h * d.deckHigh, n, { step = d.step,
                roof = function(z) return m.h * high(z) end })
        m.roof = roof
        -- (Too short for decks: on its bare roof.)
        if #steps == 0 then
            for _, t in ipairs({ 0.32, 0.72 }) do
                local z = m.z0 + long * t
                steps[#steps + 1] = { m.w * d.roof * 0.45, m.h * high(z), z, n = { 0, 1, 0 } }
            end
        end
        for _, site in ipairs(steps) do guns.heavy[#guns.heavy + 1] = site end
        if d.below > 0 then
            local _, hung = CapitalParts.tiers(body, -m.under * 0.98, m.z0 + long * 0.24, m.z1 - long * 0.1,
                m.w * d.roof * 0.7, m.under * d.deckHigh, max(1, n - 1), { step = d.step, down = true,
                    roof = function(z) return -m.under * high(z) end })
            for _, site in ipairs(hung) do guns.line[#guns.line + 1] = site end
        else
            local z = m.z0 + long * 0.45
            guns.line[#guns.line + 1] = { m.w * d.roof * 0.5, -m.under * high(z), z, n = { 0, -1, 0 } }
        end
        -- Along its flanks and its shoulders.
        local flank = guns["point-defense"]
        for _, t in ipairs({ 0.42, 0.78 }) do
            local w, h = m.at(t)
            flank[#flank + 1] = { m.w * w, m.h * h * (d.belt + d.shoulder) / 2, m.z0 + long * t, n = { 1, 0, 0 } }
        end
        local w, h = m.at(0.6)
        guns.line[#guns.line + 1] = { m.w * w * (0.5 + 0.5 * d.roof), m.h * h * (0.5 + 0.5 * d.shoulder),
            m.z0 + long * 0.6, n = { m.h * (1 - d.shoulder), m.w * (1 - d.roof), 0 } }
    end
    BOWS[d.bow](body, first, -1)
    -- Its command deck, aft or on the mass before it, and on some a second one under it.
    local at = masses[max(1, #masses - (d.towerFore and 1 or 0))]
    local over = at.z0 + (at.z1 - at.z0) * 0.55
    CapitalParts.command(body, at.roof, over, d.height * d.tower, at.w * 0.34, 0.034)
    -- Blocks along the flanks of its largest mass, its broadside.
    if d.side > 0 then
        local m = first
        for _, other in ipairs(masses) do
            if other.w * (other.z1 - other.z0) > m.w * (m.z1 - m.z0) then m = other end
        end
        local long = m.z1 - m.z0
        local r, z0, z1 = m.w * d.side, m.z0 + long * d.sideFrom, m.z1 - long * 0.12
        local x, y, h = m.w + r * 0.55, (m.h - m.under) / 2, (m.h + m.under) / 2 * 0.62
        body.skin:larger(1.5, function()
            ShipParts.fuselage(body, z0, z1, function(z)
                return r * (0.55 + 0.45 * smooth((z - z0) / 0.12)) * (0.8 + 0.2 * smooth((z1 - z) / 0.08))
            end, function(z) return h * (0.5 + 0.5 * smooth((z - z0) / 0.16)) end, function() return y end,
                { x = x, mirror = true, k = 12, faces = { plates(body, 90), CapitalParts.armoured(body),
                    plates(body, 90), CapitalParts.flank(body), plates(body, 90), CapitalParts.armoured(body),
                    plates(body, 90), CapitalParts.flank(body) } })
        end)
        ShipParts.brow(body, x, y, z0, r * 0.5, h * 0.42)
        guns.line[#guns.line + 1] = { x, y + h, (z0 + z1) / 2, n = { 0, 1, 0 } }
        table.insert(guns["point-defense"], 1, { x + r, y, z0 + (z1 - z0) * 0.4, n = { 1, 0, 0 } })
    end
    -- A block hung under it, a hangar's mouth at its fore end.
    if d.keel > 0 then
        local m = masses[math.ceil(#masses / 2)]
        local high, long = d.height * d.keel, (m.z1 - m.z0) * 0.72
        local z0 = (m.z0 + m.z1) / 2 - long / 2
        local y = -m.under - high * 0.7
        ShipParts.fuselage(body, z0, z0 + long, function(z) return m.w * 0.5 * (0.8 + 0.2 * smooth((z - z0) / 0.1)) end,
            function(z) return high * (0.8 + 0.2 * smooth((z0 + long - z) / 0.14)) end, function() return y end,
            { k = 10, faces = { plates(body, 90), plates(body, 90), plates(body, 90), CapitalParts.flank(body),
                plates(body, 90), { row(1, "step", { tone = main, length = 110, height = 6, run = 320 }) },
                plates(body, 90), CapitalParts.flank(body) } })
        ShipParts.brow(body, 0, y, z0, m.w * 0.4, high * 0.8)
        guns.line[1] = { m.w * 0.22, y - high, z0 + long * 0.55, n = { 0, -1, 0 } }
    end
    -- Drive pods out on its flanks.
    if d.pod > 0 then
        local r, z0, z1 = last.w * d.pod, last.z0 - 0.02, tail + 0.02
        local x = last.w + r * 1.25
        body.skin:beam(function(t)
            return { o = { (2 * t - 1) * x, 0, (z0 + z1) / 2 + 0.04 }, x = BodyParts.Z, y = Y, w = (z1 - z0) * 0.26,
                h = last.h * 0.2 }
        end, 0, 1, SLAB, { plates(body, 70) }, { k = 6, cap = true })
        ShipParts.fuselage(body, z0, z1, function(z) return r * (0.45 + 0.55 * smooth((z - z0) / 0.18)) end,
            function(z) return last.h * 0.55 * (0.45 + 0.55 * smooth((z - z0) / 0.18)) end, nil,
            { x = x, mirror = true, k = 10, faces = { plates(body, 90), { row(1, "step", { tone = main, length = 100,
                height = 6, run = 260 }) }, plates(body, 90), CapitalParts.flank(body, { bays = false }) } })
        ShipParts.engine(body, x, 0, z1 + 0.05, min(r, last.h * 0.55) * 0.86, 0)
        guns["point-defense"][#guns["point-defense"] + 1] = { x, last.h * 0.55, (z0 + z1) / 2 + 0.05,
            n = { 0, 1, 0 } }
    end
    CapitalParts.stern(body, body.engines, (last.h - last.under) / 2, tail - 0.02, 0.98, last.w * 0.84,
        (last.h + last.under) / 2 * 0.86)
    return { guns = guns, top = function(z, u)
        for i, m in ipairs(masses) do
            if z <= m.z1 or i == #masses then return m.w * u, m.h, m.w end
        end
    end }
end
