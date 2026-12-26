-- Two tall walls of blocks either side of a lit nave, buttressed, their crests stepped above and below, closed ahead by
-- a high prow, a keep astride them: a capital ship.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local BodyParts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local CapitalParts = require("Shared.Generation.Hulls.Ships.CapitalParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local SLAB, BOX, X, Y, Z, smooth, row, plates = BodyParts.SLAB, BodyParts.BOX, BodyParts.X, BodyParts.Y, BodyParts.Z,
    BodyParts.smooth, BodyParts.row, BodyParts.plates
local max, min, sin, pi = math.max, math.min, math.sin, math.pi

-- How high the walls stand along the ship, 0 fore to 1 aft (`d.crest`).
local CRESTS = {
    aft = function(t) return 0.58 + 0.42 * t end,
    fore = function(t) return 1 - 0.36 * t end,
    peak = function(t) return 0.64 + 0.36 * sin(pi * t) end,
    saddle = function(t) return 1 - 0.36 * sin(pi * t) end,
}

---A block of a wall: from `z0` to `z1`, its crest `up` over the axis and its foot `down` below it.
---@class RampartBlock
---@field z0 number
---@field z1 number
---@field up number
---@field down number

---@return RampartBlock[]
local function blocksOf(body, from, to)
    local d, rng, shares, sum = body.d, body.rng, {}, 0
    for i = 1, d.blocks do
        shares[i] = 0.7 + 0.7 * rng:getUniform()
        sum = sum + shares[i]
    end
    local blocks, z = {}, from
    for i = 1, d.blocks do
        local long = (to - from) * shares[i] / sum
        local by = CRESTS[d.crest]((i - 1) / max(d.blocks - 1, 1)) * (0.9 + 0.2 * rng:getUniform())
        blocks[i] = { z0 = z, z1 = z + long, up = d.height * by, down = d.height * by * d.under }
        z = z + long
    end
    return blocks
end

---The faces of a wall: armour out, slits of light in, a walk along its crest.
local function wallFaces(body)
    local main = body.main
    local out = { row(1, "step", { tone = main, length = 110, height = 6, run = 380 }), row(0.35, "windows",
        { across = 1 }),
        row(1, "step", { tone = main, length = 110, height = 6, run = 380 }) }
    local crest = { row(1, "plate", { tone = main, length = 90, across = 1 }), row(0.4, "trench", { depth = 8,
        pitch = 70 }),
        row(1, "plate", { tone = main, length = 90, across = 1 }) }
    return { plates(body, 110), crest, plates(body, 110), out, plates(body, 110), crest, plates(body, 110), out }
end

---The two walls, a buttress over each joint of their blocks.
local function walls(body, blocks)
    local d, main = body.d, body.main
    local faces = wallFaces(body)
    body.skin:larger(1.7, function()
        for _, b in ipairs(blocks) do
            local mid, high = (b.up - b.down) / 2, (b.up + b.down) / 2
            ShipParts.fuselage(body, b.z0 - 0.004, b.z1 + 0.004, function() return d.wall end, function(z)
                return high * (0.94 + 0.06 * min(smooth((z - b.z0) / 0.02), smooth((b.z1 - z) / 0.02)))
            end, function() return mid end, { x = d.apart, mirror = true, k = 6, faces = faces })
        end
    end)
    for i = 2, #blocks do
        local a, b = blocks[i - 1], blocks[i]
        local up, down = max(a.up, b.up) * d.buttress, max(a.down, b.down) * d.buttress
        for _, s in ipairs({ -1, 1 }) do
            body.skin:beam(function(t)
                local e = 1 - (2 * t - 1) ^ 2
                return { o = { s * (d.apart + d.wall * (0.75 + 0.5 * e)), up - (up + down) * t, b.z0 }, x = Z, y = X,
                    w = d.wall * (0.32 + 0.16 * e), h = d.wall * (0.5 + 0.35 * e) }
            end, 0, 1, SLAB, { { row(1, "plate", { tone = main, length = 70, across = 1 }) } },
                { k = 10, cap = true, capTone = Fitted.Accent })
        end
    end
end

---The prow: the walls drawn together into one high blade, a slit of light down its face.
local function prow(body, first)
    local d = body.d
    local mid, high = (first.up - first.down) / 2, (first.up + first.down) / 2
    local z1 = first.z0 + 0.03
    local function by(z) return smooth((z + 1) / (z1 + 1)) ^ d.prowCurve end
    local function w(z) return (d.apart + d.wall) * (d.prowTip + (0.96 - d.prowTip) * by(z)) end
    local function h(z) return high * (d.prowHigh + (0.96 - d.prowHigh) * by(z)) end
    body.skin:larger(1.7, function()
        ShipParts.fuselage(body, -1, z1, w, h, function(z) return mid * by(z) end, { k = 14, faces = wallFaces(body) })
    end)
    ShipParts.brow(body, 0, 0, -1, w(-1), h(-1))
    -- Ribs across its cheeks, each a step out from the last.
    for i = 1, d.ribs do
        local z = -1 + (z1 + 1) * (0.25 + 0.65 * i / (d.ribs + 1))
        CapitalParts.collar(body, 0, mid * by(z), z - 0.012, z + 0.012, w(z) * 1.07, h(z) * 1.05, w(z) * 0.2,
            { section = BOX })
    end
end

---The keep: tiers of decks astride the walls at `z`, `foot` over the axis (below it, hung under them).
---@return number roof
---@return ShipGunSite[]
local function keep(body, z, foot, long, high, n, down)
    local d = body.d
    return CapitalParts.tiers(body, foot, z - long / 2, z + long / 2, d.apart + d.wall * 1.15, high, n,
        { step = long * 0.13, down = down })
end

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    local tail = 0.86
    local blocks = blocksOf(body, -1 + d.prow, tail)
    local guns = { heavy = {}, line = {}, ["point-defense"] = {} }
    -- The nave: decks of light, lower than the walls, drawn in from them.
    local low = 1
    for _, b in ipairs(blocks) do low = min(low, b.up, b.down) end
    local nave = low * d.nave
    ShipParts.fuselage(body, -1 + d.prow, tail, function() return d.apart end, function() return nave end, nil,
        { k = 20, faces = { plates(body, 80), { row(1, "windows", { across = 3 }), row(0.5, "trench", { depth = 12,
            pitch = 90 }), row(1, "windows", { across = 3 }) }, plates(body, 80), plates(body, 80), plates(body, 80),
            { row(1, "ribs", { pitch = 50, depth = 12 }), row(0.6, "windows", { across = 2 }),
                row(1, "ribs", { pitch = 50, depth = 12 }) }, plates(body, 80), plates(body, 80) } })
    walls(body, blocks)
    prow(body, blocks[1])
    -- Bridges across the nave.
    for i = 1, d.arches do
        local t = (i - 0.5) / d.arches
        local z = -1 + d.prow + (tail + 1 - d.prow) * t
        body.skin:beam(function(u)
            return { o = { d.apart * (2 * u - 1), low * (0.86 - 0.1 * (2 * u - 1) ^ 2), z }, x = Z, y = Y, w = 0.012,
                h = low * 0.07 }
        end, 0, 1, SLAB, { { row(1, "plate", { tone = main, length = 40, across = 1 }) } }, { k = 6, cap = true })
    end
    -- The keep, and on some another hung below it.
    local at = -1 + d.prow + (tail + 1 - d.prow) * d.keepAt
    local block = blocks[#blocks]
    for i = #blocks, 1, -1 do if at < blocks[i].z1 then block = blocks[i] end end
    local long = min(d.keepLong, 2 * min(at + 1 - d.prow, tail - at))
    local roof, steps = keep(body, at, block.up * 0.9, long, d.height * d.keepHigh, d.keep, false)
    guns.heavy[1], guns.heavy[2] = steps[1], steps[2]
    CapitalParts.command(body, roof, at, d.height * 0.26, (d.apart + d.wall) * 0.5, 0.026)
    if d.counter > 0 then
        local under
        _, under = keep(body, at, -block.down * 0.9, long * 0.86, d.height * d.keepHigh * 0.8, d.counter, true)
        guns.line[1], guns.line[2] = under[1], under[2]
    end
    -- Its reactors, in the nave clear of the keep, on the longer side of it.
    if body.reactors then
        local z0, z1 = at + long / 2, tail - 0.02
        if at - long / 2 + 1 - d.prow > z1 - z0 then z0, z1 = -1 + d.prow + 0.04, at - long / 2 end
        local up, down, each = 1, 1, (z1 - z0) / body.reactors
        for _, b in ipairs(blocks) do
            if b.z1 > z0 and b.z0 < z1 then up, down = min(up, b.up), min(down, b.down) end
        end
        local r = min(d.apart * 0.92, (up + down) / 2 * 0.94)
        for i = 1, body.reactors do
            CapitalParts.reactor(body, 0, up * 0.98 - r, z0 + each * (i - 0.5), r, min(each * 0.9, r * 3))
        end
    end
    -- Wings across it: a transept.
    if d.transept > 0 then
        local x = d.apart + d.wall
        local z, high = at + d.transeptAft, block.up * 0.2
        for _, s in ipairs({ -1, 1 }) do
            body.skin:larger(1.6, function()
                body.skin:beam(function(t)
                    return { o = { s * (x * 0.8 + d.transept * t), 0, z + d.transept * 0.25 * t }, x = Z, y = Y,
                        w = long * (0.32 - 0.1 * t), h = high * (1 - 0.35 * t) }
                end, 0, 1, SLAB, { plates(body, 90), { row(1, "step", { tone = main, length = 90, height = 5,
                    run = 300 }) },
                    plates(body, 90), CapitalParts.flank(body, { bays = false }) }, { k = 8, cap = true })
            end)
            -- A tower at its end, as much below as above.
            body.skin:beam(function(t)
                local e = 1 - math.abs(2 * t - 1) ^ 3
                return { o = { s * (x * 0.8 + d.transept), block.up * d.pylon * (2 * t - 1), z + d.transept * 0.25 },
                    x = Z, y = X, w = long * (0.12 + 0.14 * e), h = d.wall * (0.35 + 0.4 * e) }
            end, 0, 1, SLAB, { plates(body, 80), { row(1, "plate", { tone = main, length = 100, across = 2 }),
                row(0.4, "windows", { across = 1 }), row(1, "plate", { tone = main, length = 100, across = 2 }) } },
                { k = 14, cap = true, capTone = Fitted.Accent })
        end
        guns.heavy[#guns.heavy + 1] = { x * 0.8 + d.transept * 0.5, high * 0.82, z + d.transept * 0.12, n = { 0, 1,
            0 } }
    end
    -- Guns along the crests, above and below, and out of the walls.
    for i, b in ipairs(blocks) do
        local z = (b.z0 + b.z1) / 2
        if math.abs(z - at) > long / 2 + 0.03 then
            guns.heavy[#guns.heavy + 1] = { d.apart, b.up, z, n = { 0, 1, 0 } }
            guns.line[#guns.line + 1] = { d.apart, -b.down, z, n = { 0, -1, 0 } }
        end
        local flank = guns["point-defense"]
        for _, s in ipairs({ -1, 1 }) do
            flank[#flank + 1] = { d.apart + d.wall, (i % 2 == 0 and b.up or -b.down) * 0.4 * s,
                z + s * (b.z1 - b.z0) * 0.22, n = { 1, 0, 0 } }
        end
    end
    for _, sites in pairs(guns) do table.sort(sites, function(a, b) return a[3] < b[3] end) end
    local last = blocks[#blocks]
    CapitalParts.stern(body, body.engines, (last.up - last.down) / 2, tail - 0.02, 0.98, (d.apart + d.wall) * 0.9,
        (last.up + last.down) / 2 * 0.84)
    return { guns = guns, top = function(z, u)
        for i, b in ipairs(blocks) do
            if z <= b.z1 or i == #blocks then return (d.apart + d.wall) * u, b.up, d.apart + d.wall end
        end
    end }
end
