-- The parts a station's grammar grows (`HullGrammar`; doc/script/hull-grammars.md): a hub, a needle, a
-- spine, a docking arm with its cradle, and a spine's end cap. Each builds along its own z in the frame
-- the grammar sets, in its style's shapes (the form's sections, `StationKit` `STYLES`), and returns its
-- sites. Lengths in a part's settings are shares of the station's radius (`ctx.unit`, in metres, the
-- builder's units); a cradle's mouth is in metres (`ctx.mouth`), whatever the station's size.
--   industrial  chamfered drums, box spines ribbed at a steady pitch, square clamps;
--   ancient     terraced drums banded with inlay, massive spines, stepped caps;
--   organic     domes, bowed stalks tapering out, pods;
--   crystalline faceted lenses, shards, diamond nodes.
-- Design: doc/script/station-generators.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local HullGrammar = require("Shared.Generation.Hulls.HullGrammar")
local StationKit = require("Shared.Generation.Hulls.StationKit")

local tube, beam, sweep, path = HullForms.tube, HullForms.beam, HullForms.sweep, HullForms.path
local Tag, Light = HullBuilder.Tag, HullBuilder.Light

---Radii for a path of `n` points, from `r0` to `r1`.
local function taper(n, r0, r1)
    local list = {}
    for k = 1, n do list[k] = r0 + (r1 - r0) * (k - 1) / math.max(n - 1, 1) end
    return list
end

local function light(builder, x, y, z, h, pattern)
    builder:tagged(Tag.Light + (pattern or Light.Steady), function()
        StationKit:cube(builder, x, y, z, h)
    end)
end

-- The hub: the station's calm main mass, its axis along z; needles from its crown and keel, spines from
-- its rim.
HullGrammar:register("hub", function(ctx, s)
    local builder, form, u = ctx.builder, ctx.form, ctx.unit
    local r, h = s.radius * u, s.height * u
    local profile
    if form == "ancient" then
        profile = { { -h, r * 0.5 }, { -h * 0.72, r * 0.5 }, { -h * 0.7, r * 0.76 }, { -h * 0.4, r * 0.76 },
            { -h * 0.38, r }, { h * 0.2, r }, { h * 0.22, r * 0.8 }, { h * 0.55, r * 0.8 }, { h * 0.57, r * 0.6 },
            { h, r * 0.6 } }
    elseif form == "organic" then
        profile = { { -h * 0.45, r * 0.3 }, { -h * 0.3, r * 0.8 }, { -h * 0.1, r } }
        for k = 1, 8 do
            local t = k / 8 * math.pi / 2 * 0.94
            profile[#profile + 1] = { -h * 0.1 + h * 1.1 * math.sin(t), math.max(r * math.cos(t), r * 0.08) }
        end
    elseif form == "crystalline" then
        profile = { { -h, r * 0.2 }, { -h * 0.15, r }, { h * 0.15, r }, { h, r * 0.2 } }
    else
        profile = { { -h, r * 0.55 }, { -h * 0.7, r * 0.85 }, { -h * 0.45, r }, { h * 0.3, r }, { h * 0.5, r * 0.8 },
            { h * 0.62, r * 0.62 }, { h, r * 0.5 } }
    end
    builder:tagged(Tag.Body, function() tube(builder, form, profile) end)
    if form == "ancient" then
        builder:tagged(Tag.Inlay, function()
            tube(builder, form, { { -h * 0.1, r * 1.02 }, { h * 0.02, r * 1.02 } })
        end)
    end
    local top = profile[#profile][1]
    return {
        crown = { kind = "point", o = { 0, 0, top }, z = { 0, 0, 1 }, y = { 0, 1, 0 } },
        keel = { kind = "point", o = { 0, 0, profile[1][1] }, z = { 0, 0, -1 }, y = { 0, 1, 0 } },
        rim = { kind = "ring", o = { 0, 0, 0 }, z = { 0, 0, 1 }, radius = r * 0.9 },
    }
end)

-- A needle: an antenna mast tapering to a strobe on its tip.
HullGrammar:register("needle", function(ctx, s)
    local len, r = s.length * ctx.unit, s.radius * ctx.unit
    StationKit:needle(ctx, { 0, 0, 0 }, { 0, 0, 1 }, len, r)
    light(ctx.builder, 0, 0, len * 0.98, r * 0.3, Light.Strobe)
end)

-- A spine: a straight run out from the hub, its rhythm (ribs, bands, nodes) at a steady pitch and a light
-- on each; arms along it, a cap at its end, or smaller spines forking from it (a fractal grammar's).
HullGrammar:register("spine", function(ctx, s)
    local builder, form, u = ctx.builder, ctx.form, ctx.unit
    local L, w, pitch = s.length * u, s.width * u, s.pitch * u
    local beats = math.max(1, math.floor(L / pitch))
    local top = w
    if form == "organic" then
        local bow = { 0, L * 0.06, 0 }
        local list = path({ 0, 0, 0 }, { 0, 0, L }, 12, bow)
        local radii = {}
        for k = 1, #list do radii[k] = w * (1.15 - 0.6 * (k - 1) / (#list - 1)) end
        sweep(builder, list, radii, 12)
        top = 0
    elseif form == "crystalline" then
        sweep(builder, { { 0, 0, 0 }, { 0, 0, L * 0.5 }, { 0, 0, L } }, { w * 1.1, w * 0.8, w * 0.3 }, 6)
        for k = 1, beats - 1 do
            local z = L * k / beats
            local n = w * 0.9
            sweep(builder, { { 0, 0, z - n }, { 0, 0, z }, { 0, 0, z + n } }, { w * 0.2, w * 1.7, w * 0.2 }, 4, 0)
        end
        top = w * 1.7
    else
        local hw, hh = w * (form == "ancient" and 1.25 or 1), w * (form == "ancient" and 1.0 or 0.7)
        beam(builder, { 0, 0, 0 }, { 0, 0, L }, hw, hh)
        local rib = math.max(w * 0.35, pitch * 0.06)
        for k = 1, beats - 1 do
            local z = L * k / beats
            local tag = form == "ancient" and Tag.Inlay or Tag.Hull
            builder:tagged(tag, function()
                beam(builder, { 0, 0, z - rib }, { 0, 0, z + rib }, hw * 1.3, hh * 1.35)
            end)
        end
        top = hh * 1.35
    end
    for k = 1, beats - 1 do
        local z = L * k / beats
        local y = form == "organic" and (L * 0.06 * 4 * (z / L) * (1 - z / L) + w * 0.9) or top
        light(builder, 0, y, z, w * 0.12, StationKit:lightPattern(k, 4))
    end
    return {
        along = { kind = "line", o = { 0, 0, 0 }, z = { 0, 0, 1 }, y = { 0, 1, 0 }, from = L * 0.3, to = L * 0.88 },
        tip = { kind = "point", o = { 0, 0, L }, z = { 0, 0, 1 }, y = { 0, 1, 0 } },
        fork = { kind = "ring", o = { 0, 0, L - w }, z = { 0, 0, 1 }, radius = w * 0.5 },
    }
end)

-- A docking arm: a strut out from its spine to a cradle open outward, sized in metres for the ships that
-- dock there, its mouth a port with green guides round it; the way in kept clear (`reserve`).
HullGrammar:register("arm", function(ctx, s)
    local builder, form, u, m = ctx.builder, ctx.form, ctx.unit, ctx.mouth
    local la = s.length * u
    local aw = math.max(m.h * 0.12, la * 0.05)
    local hw, hh, d = m.w / 2, m.h / 2, m.d
    local wall = aw * 0.8
    if form == "organic" then
        sweep(builder, path({ 0, 0, 0 }, { 0, 0, la }, 6, { 0, la * 0.1, 0 }), taper(7, aw * 1.2, aw * 0.7), 8)
    elseif form == "crystalline" then
        sweep(builder, { { 0, 0, 0 }, { 0, 0, la } }, taper(2, aw * 1.1, aw * 0.6), 6)
    else
        beam(builder, { 0, 0, 0 }, { 0, 0, la }, aw * (form == "ancient" and 1.4 or 1), aw)
    end
    -- The cradle: a back wall, a floor and two jaws, open at its far end.
    local z0, z1 = la, la + d
    if form == "organic" then
        tube(builder, form, { { z0, hw + wall, hh + wall }, { z0 + wall, hw + wall, hh + wall } })
        for _, side in ipairs({ -1, 1 }) do
            sweep(builder, path({ side * (hw + wall * 0.5), -hh, z0 }, { side * (hw + wall * 0.5), -hh, z1 }, 6,
                { side * wall, hh * 0.6, 0 }), taper(7, wall * 0.6, wall * 0.4), 8)
        end
    else
        beam(builder, { 0, 0, z0 }, { 0, 0, z0 + wall }, hw + wall, hh + wall)
        beam(builder, { 0, -hh - wall * 0.5, z0 }, { 0, -hh - wall * 0.5, z1 }, hw + wall, wall * 0.5)
        for _, side in ipairs({ -1, 1 }) do
            local x = side * (hw + wall * 0.5)
            beam(builder, { x, -hh, z0 }, { x, -hh, z1 }, wall * 0.5, hh * (form == "crystalline" and 0.5 or 0.8))
        end
    end
    local port = builder:port(0, 0, z1, 0, 0, 1)
    port.hw, port.hh = hw, hh
    -- The way in: the cradle and a straight run out from its mouth, clear of anything grown later.
    local run = d * 3
    ctx:reserve({ o = { 0, 0, z0 + wall + (z1 - z0 - wall + run) / 2 }, x = { 1, 0, 0 }, y = { 0, 1, 0 },
        z = { 0, 0, 1 }, hx = hw * 0.95, hy = hh * 0.95, hz = (z1 - z0 - wall + run) / 2 })
end)

-- A spine's end: a cap in the style's shape with a beacon.
HullGrammar:register("cap", function(ctx, s)
    local builder, form = ctx.builder, ctx.form
    local c = s.size * ctx.unit
    if form == "organic" then
        tube(builder, form, { { -c * 0.2, c * 0.4 }, { c * 0.4, c }, { c * 1.2, c * 0.8 }, { c * 1.8, c * 0.2 } })
    elseif form == "crystalline" then
        sweep(builder, { { 0, 0, -c * 0.2 }, { 0, 0, c * 0.8 }, { 0, 0, c * 2.2 } }, { c * 0.3, c, c * 0.05 }, 6, 0)
    elseif form == "ancient" then
        beam(builder, { 0, 0, -c * 0.2 }, { 0, 0, c * 0.9 }, c * 1.1, c * 0.9)
        beam(builder, { 0, 0, c * 0.9 }, { 0, 0, c * 1.4 }, c * 0.75, c * 0.6)
    else
        beam(builder, { 0, 0, -c * 0.2 }, { 0, 0, c * 1.2 }, c, c * 0.75)
    end
    local tip = ({ organic = 1.8, crystalline = 2.2, ancient = 1.4 })[form] or 1.2
    light(builder, 0, 0, c * tip, c * 0.12, Light.Red)
end)

return HullGrammar
