-- The turrets' meshes: a look a weapon type (laser emitters, a railgun's rails, an autocannon's barrels
-- and drum, launcher cells), built of the hull builder's lofts in the sections of its hull style's form
-- (an industrial octagon, a crystalline hexagon, an ancient round, a grown lobe), so a gun reads as what
-- it fires and as made by those who made its hull. A look's mesh is in the space its mount scales:
-- about -1 to 1 across, forward -z, up +y, its base ring's middle `SEAT` below its origin, its muzzles
-- `muzzleReach` ahead of it. One mesh a look and form, shared by every turret.
-- Its occlusion is shaded from each vertex's way and height, not baked: a bake (`Mesh:computeAO`) waits
-- on the GPU for a frame, a stall wherever a new look first spawns. Built, a look still takes a few
-- milliseconds: they are all built ahead (`warm`), within the scheduler's budget, in a task from when
-- this is first loaded (at the menu, before any ship flies).
-- Design: doc/script/ship-generators.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullShapes = require("Shared.Generation.Hulls.HullShapes")
local HullStyleDefs = require("Shared.Definitions.HullStyleDefs")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

local Type = Enums.Weapon.Type
local Tag, Fitted = HullBuilder.Tag, HullBuilder.Fitted
---The tag of a modelled face in a tone (`HullBuilder.Fitted`), as the hulls' surfaces have (`HullSkin`).
local function toned(tone) return Fitted.Base + Fitted.Step * tone end

---@class TurretLooks
---@overload fun(self: TurretLooks): TurretLooks class internal
---@overload fun(): TurretLooks class external
local TurretLooks = Class("TurretLooks", function(self)
    self.meshes = {}
end)

-- The base ring's half-width, its widest part, and its middle below the turret's origin: seated there,
-- it is half sunk in the hull.
TurretLooks.RING = 0.95
TurretLooks.SEAT = 0.62
-- The forms a turret is built in, and the form of a hull style without its own (`HullStyleDefs`: a
-- style's stations' form).
TurretLooks.FORMS = { "industrial", "crystalline", "ancient", "organic" }
local DEFAULT_FORM = "industrial"

-- Each weapon type's look. Laser colours share one shape.
local LOOK_OF = {
    [Type.Laser] = "laser",
    [Type.LaserGreen] = "laser",
    [Type.LaserBlue] = "laser",
    [Type.LaserViolet] = "laser",
    [Type.LaserBolt] = "bolt",
    [Type.XLLongChargeLaser] = "lance",
    [Type.Plasma] = "plasma",
    [Type.IonCannon] = "ion",
    [Type.ParticleBeam] = "particle",
    [Type.Railgun] = "rail",
    [Type.Autocannon] = "autocannon",
    [Type.FlakCannon] = "flak",
    [Type.ArcProjector] = "arc",
    [Type.Disruptor] = "disruptor",
    [Type.MissileRocket] = "rockets",
    [Type.MissileTorpedo] = "torpedo",
    [Type.SwarmLauncher] = "swarm",
}
local DEFAULT_LOOK = "laser"

-- A form's unit section (points {x, y} round its axis), how sharp its edges shade (degrees between faces
-- shaded as one) and how far its tubes swell and shrink along their length (grown ones).
local FORM_OF = {
    industrial = { section = HullShapes:formSection("industrial"), smooth = 25 },
    crystalline = { section = HullShapes:formSection("crystalline"), smooth = 10 },
    ancient = { section = HullShapes:formSection("ancient"), smooth = 50 },
    organic = { section = HullShapes:formSection("organic"), smooth = 60, lumps = 0.1 },
}
-- A box's section, for blocks in every form.
local SQUARE = { { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }

---The look of a weapon: its type's (a generated weapon's base weapon's), a laser's when unknown.
---@param weapon WeaponDefinition|nil
---@return string
function TurretLooks:lookOf(weapon)
    if not weapon then return DEFAULT_LOOK end
    return LOOK_OF[weapon.baseWeaponId] or LOOK_OF[weapon.id] or DEFAULT_LOOK
end

---The form turrets take on the hulls of a style (a `HullStyleDefs` style's name): its stations' form,
---industrial for a style without one (or none).
---@param styleName string|nil
---@return string
function TurretLooks:formOf(styleName)
    local style = styleName and HullStyleDefs.styles[styleName]
    local form = style and style.stations and style.stations.params and style.stations.params.form
    return FORM_OF[form] and form or DEFAULT_FORM
end

---A frame across a tube's axis `t` (unit): right and up, up along +y unless the axis is, else along -z.
local function across(tx, ty, tz)
    local ux, uy, uz = 0, 1, 0
    if math.abs(ty) > 0.9 then ux, uy, uz = 0, 0, -1 end
    local rx, ry, rz = ty * uz - tz * uy, tz * ux - tx * uz, tx * uy - ty * ux
    local rl = math.max(math.sqrt(rx * rx + ry * ry + rz * rz), 1e-9)
    rx, ry, rz = rx / rl, ry / rl, rz / rl
    return rx, ry, rz, ry * tz - rz * ty, rz * tx - rx * tz, rx * ty - ry * tx
end

---The parts a look is built of, added to `builder` in `form`.
local function parts(builder, form)
    local shape = FORM_OF[form]
    local P = {}

    ---A closed tube through `path` (points {x, y, z}), each point's section `radii[k]` across (a number,
    ---or {across, up}), in `section` (the form's by default).
    function P.tube(path, radii, section)
        section = section or shape.section
        local rings = {}
        for k, p in ipairs(path) do
            local q0, q1 = path[math.max(k - 1, 1)], path[math.min(k + 1, #path)]
            local tx, ty, tz = q1[1] - q0[1], q1[2] - q0[2], q1[3] - q0[3]
            local tl = math.max(math.sqrt(tx * tx + ty * ty + tz * tz), 1e-9)
            local rx, ry, rz, ux, uy, uz = across(tx / tl, ty / tl, tz / tl)
            local r = radii[k]
            local wide, high = r, r
            if type(r) == "table" then wide, high = r[1], r[2] end
            -- A grown tube swells and shrinks along its length (never its ends, which meet others).
            if shape.lumps and k > 1 and k < #path then
                local swell = 1 + shape.lumps * math.sin(k * 2.3)
                wide, high = wide * swell, high * swell
            end
            local points = {}
            for _, s in ipairs(section) do
                local a, b = s[1] * wide, s[2] * high
                points[#points + 1] = { p[1] + rx * a + ux * b, p[2] + ry * a + uy * b, p[3] + rz * a + uz * b }
            end
            rings[#rings + 1] = { z = p[3], points = points }
        end
        builder:loft(rings, true)
        -- Built ahead (`warm`), the frame goes on between parts.
        FrameScheduler:checkpoint()
    end

    ---A rod from `a` to `b` ({x, y, z}), `r0` across at `a` and `r1` at `b`, in `steps` lengths.
    function P.rod(a, b, r0, r1, steps)
        steps = steps or 3
        local path, radii = {}, {}
        for k = 0, steps do
            local t = k / steps
            path[#path + 1] = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
            radii[#radii + 1] = r0 + ((r1 or r0) - r0) * t
        end
        P.tube(path, radii)
    end

    ---A short collar round the z axis at (x, y), from `z` forward by `length`, `r` across.
    function P.collar(x, y, z, length, r)
        P.rod({ x, y, z }, { x, y, z - length }, r, r, 1)
    end

    ---A block of half-sizes hx, hy, hz centred at (cx, cy, cz), square in every form.
    function P.block(cx, cy, cz, hx, hy, hz)
        P.tube({ { cx, cy, cz + hz }, { cx, cy, cz }, { cx, cy, cz - hz } }, { { hx, hy }, { hx, hy }, { hx, hy } },
            SQUARE)
    end

    ---A tube along z through `profile` ({ {z, r}, ... }, nose last) at (x, y).
    function P.profile(x, y, profile)
        local path, radii = {}, {}
        for _, s in ipairs(profile) do
            path[#path + 1] = { x, y, s[1] }
            radii[#radii + 1] = s[2]
        end
        P.tube(path, radii)
    end

    ---What `build` adds in the hull's accent (`HullBuilder.Tag.Inlay`): lenses, coils, emitters.
    function P.lit(build) builder:tagged(Tag.Inlay, build) end

    ---What `build` adds in a tone of the hulls' plating (`HullBuilder.Fitted`), but for what it lights.
    function P.toned(tone, build) builder:tagged(toned(tone), build) end

    return P
end

---The base every look stands on: its ring, half sunk in the hull, and a housing over it, both in the
---form's shape: an industrial box between bolted cheek plates, a crystalline spire with swept fins, an
---ancient terraced keep, a grown mound in lobes. Each has a mantlet its weapon comes out of and a sight.
local function base(P, form)
    local RING, SEAT = TurretLooks.RING, TurretLooks.SEAT
    P.toned(Fitted.Dark, function()
        P.rod({ 0, -SEAT - 0.18, 0 }, { 0, -SEAT + 0.18, 0 }, RING, RING * 0.97, 1)
    end)
    -- The race it turns on, proud of the ring.
    P.toned(Fitted.Light, function()
        P.rod({ 0, -SEAT + 0.16, 0 }, { 0, -SEAT + 0.24, 0 }, RING * 0.86, RING * 0.82, 1)
    end)
    if form == "industrial" then
        P.toned(Fitted.Hull, function()
            P.block(0, -0.06, 0.08, 0.5, 0.36, 0.62)
            for _, s in ipairs({ -1, 1 }) do
                P.tube({ { s * 0.56, -0.08, 0.6 }, { s * 0.6, -0.04, 0.3 }, { s * 0.6, -0.04, -0.3 },
                    { s * 0.54, -0.08, -0.62 } },
                    { { 0.06, 0.2 }, { 0.07, 0.34 }, { 0.07, 0.34 }, { 0.06, 0.18 } }, SQUARE)
            end
        end)
        P.toned(Fitted.Dark, function()
            for _, z in ipairs({ 0.62, 0.74 }) do P.block(0, -0.08, z, 0.36, 0.22, 0.03) end
            for _, s in ipairs({ -1, 1 }) do P.block(s * 0.68, -0.06, 0, 0.03, 0.09, 0.09) end
        end)
        P.toned(Fitted.Light, function()
            P.block(0, 0.32, 0.2, 0.3, 0.03, 0.3)
            P.block(0.3, 0.36, -0.28, 0.08, 0.07, 0.14)
        end)
        P.toned(Fitted.Panel, function() P.block(0, -0.02, -0.56, 0.4, 0.22, 0.1) end)
        P.lit(function() P.block(0.3, 0.36, -0.43, 0.05, 0.035, 0.012) end)
    elseif form == "crystalline" then
        P.toned(Fitted.Hull, function()
            P.tube({ { 0, -0.44, 0.05 }, { 0, -0.1, 0.05 }, { 0, 0.22, 0.05 }, { 0, 0.36, 0.05 } },
                { 0.7, 0.62, 0.4, 0.14 })
        end)
        P.toned(Fitted.Light, function()
            for _, s in ipairs({ -1, 1 }) do
                P.tube({ { s * 0.5, -0.2, -0.62 }, { s * 0.6, -0.08, -0.05 }, { s * 0.66, 0.16, 0.72 } },
                    { { 0.02, 0.05 }, { 0.05, 0.2 }, { 0.015, 0.03 } })
            end
        end)
        P.toned(Fitted.Panel, function() P.block(0, 0, -0.42, 0.36, 0.13, 0.16) end)
        P.lit(function() P.tube({ { 0, 0.3, -0.1 }, { 0, 0.34, 0.1 }, { 0, 0.3, 0.32 } },
            { { 0.02, 0.02 }, { 0.03, 0.06 }, { 0.02, 0.02 } }) end)
    elseif form == "ancient" then
        P.toned(Fitted.Hull, function()
            for k, s in ipairs({ { -0.4, 0.72 }, { -0.12, 0.6 }, { 0.12, 0.46 } }) do
                P.tube({ { 0, s[1], 0.05 }, { 0, s[1] + 0.22, 0.05 }, { 0, s[1] + 0.27, 0.05 } },
                    { s[2], s[2] * 0.97, s[2] * (k == 3 and 0.7 or 0.88) })
            end
        end)
        P.toned(Fitted.Dark, function()
            for _, a in ipairs({ 0.9, 2.24, 4.04, 5.38 }) do
                P.block(math.sin(a) * 0.62, -0.24, 0.05 + math.cos(a) * 0.62, 0.09, 0.18, 0.09)
            end
        end)
        P.toned(Fitted.Light, function() P.block(0, 0, -0.48, 0.42, 0.2, 0.12) end)
        P.lit(function() P.block(0, 0.3, -0.27, 0.16, 0.02, 0.015) end)
    else
        P.toned(Fitted.Hull, function()
            P.tube({ { 0, -0.44, 0.05 }, { 0, -0.2, 0.05 }, { 0, 0.05, 0.05 }, { 0, 0.26, 0.05 }, { 0, 0.36, 0.05 } },
                { 0.7, 0.68, 0.58, 0.38, 0.1 })
        end)
        P.toned(Fitted.Light, function()
            for _, s in ipairs({ -1, 1 }) do
                P.tube({ { s * 0.34, -0.12, -0.6 }, { s * 0.56, -0.08, -0.2 }, { s * 0.58, -0.06, 0.25 },
                    { s * 0.36, -0.1, 0.7 } },
                    { 0.06, 0.19, 0.2, 0.05 })
            end
        end)
        P.toned(Fitted.Dark, function()
            P.tube({ { 0, 0, -0.3 }, { 0, 0, -0.48 }, { 0, 0, -0.62 } }, { 0.36, 0.33, 0.22 })
        end)
        P.lit(function() P.tube({ { 0, 0.3, -0.12 }, { 0, 0.36, 0.02 }, { 0, 0.32, 0.18 } }, { 0.03, 0.06, 0.03 }) end)
    end
end

-- How each look adds its weapon to the base, and how far ahead its muzzles are.
local LOOKS = {
    -- Twin slim barrels, a cooling collar each, the emitter lenses at their ends lit.
    laser = { reach = 2.3, build = function(P)
        for _, s in ipairs({ -1, 1 }) do
            P.rod({ s * 0.27, 0.02, -0.2 }, { s * 0.27, 0.02, -2.0 }, 0.09, 0.07)
            P.collar(s * 0.27, 0.02, -0.9, 0.1, 0.12)
            P.lit(function() P.collar(s * 0.27, 0.02, -2.0, 0.3, 0.13) end)
        end
    end },
    -- One barrel ringed three times, a heat sink fin under it, its muzzle lit.
    bolt = { reach = 2.15, build = function(P)
        P.rod({ 0, 0.02, -0.2 }, { 0, 0.02, -2.0 }, 0.11, 0.09)
        for _, z in ipairs({ -0.8, -1.2, -1.6 }) do P.collar(0, 0.02, z, 0.08, 0.16) end
        P.block(0, -0.2, -1.0, 0.025, 0.14, 0.4)
        P.lit(function() P.collar(0, 0.02, -2.0, 0.15, 0.14) end)
    end },
    -- One long heavy barrel behind a bank of lit capacitor rings.
    lance = { reach = 2.95, build = function(P)
        P.rod({ 0, 0.06, -0.2 }, { 0, 0.06, -2.8 }, 0.14, 0.11, 4)
        P.lit(function()
            for k = 0, 3 do P.collar(0, 0.06, -0.5 - k * 0.2, 0.1, 0.24) end
        end)
        P.collar(0, 0.06, -2.8, 0.15, 0.17)
    end },
    -- A bulbous chamber feeding a short flared nozzle, a lit ring where they join.
    plasma = { reach = 1.65, build = function(P)
        P.profile(0, 0.02, { { -0.3, 0.2 }, { -0.5, 0.36 }, { -0.75, 0.42 }, { -1.0, 0.38 }, { -1.2, 0.22 } })
        P.rod({ 0, 0.02, -1.2 }, { 0, 0.02, -1.65 }, 0.2, 0.3, 2)
        P.lit(function() P.collar(0, 0.02, -1.17, 0.06, 0.3) end)
    end },
    -- A barrel through a stack of lit coils.
    ion = { reach = 2.0, build = function(P)
        P.rod({ 0, 0.02, -0.2 }, { 0, 0.02, -1.9 }, 0.1, 0.1)
        P.lit(function()
            for k = 0, 4 do P.collar(0, 0.02, -0.55 - k * 0.25, 0.07, 0.24) end
        end)
        P.collar(0, 0.02, -1.9, 0.1, 0.15)
    end },
    -- A long accelerator tube through three wide rings, its emitter lit.
    particle = { reach = 2.75, build = function(P)
        P.rod({ 0, 0.04, -0.2 }, { 0, 0.04, -2.6 }, 0.16, 0.13, 4)
        for _, z in ipairs({ -0.7, -1.4, -2.1 }) do P.collar(0, 0.04, z, 0.12, 0.3) end
        P.lit(function() P.collar(0, 0.04, -2.6, 0.15, 0.19) end)
    end },
    -- Two flat rails, yoked together, a lit core between them.
    rail = { reach = 2.8, build = function(P)
        for _, s in ipairs({ -1, 1 }) do P.block(s * 0.15, 0.02, -1.55, 0.05, 0.16, 1.25) end
        for _, z in ipairs({ -0.7, -1.5, -2.3 }) do
            P.block(0, 0.2, z, 0.2, 0.03, 0.05)
            P.block(0, -0.16, z, 0.2, 0.03, 0.05)
        end
        P.lit(function() P.block(0, 0.02, -1.5, 0.025, 0.04, 1.2) end)
    end },
    -- Three barrels round a spindle in two shrouds, an ammunition drum on the side.
    autocannon = { reach = 1.8, build = function(P)
        for k = 0, 2 do
            local a = math.pi / 2 + k * math.pi * 2 / 3
            local x, y = math.cos(a) * 0.1, 0.02 + math.sin(a) * 0.1
            P.rod({ x, y, -0.3 }, { x, y, -1.8 }, 0.055, 0.05)
        end
        P.collar(0, 0.02, -0.4, 0.2, 0.2)
        P.collar(0, 0.02, -1.55, 0.1, 0.18)
        P.rod({ 0.5, -0.12, 0.1 }, { 0.85, -0.12, 0.1 }, 0.3, 0.3, 1)
    end },
    -- One wide short bore and a muzzle brake.
    flak = { reach = 1.55, build = function(P)
        P.rod({ 0, 0.04, -0.2 }, { 0, 0.04, -1.35 }, 0.21, 0.18)
        P.block(0, 0.04, -1.45, 0.3, 0.15, 0.1)
    end },
    -- Three prongs splayed round a lit emitter, the arc leaping from their tips.
    arc = { reach = 1.6, build = function(P)
        P.rod({ 0, 0.02, -0.2 }, { 0, 0.02, -0.9 }, 0.16, 0.12)
        P.lit(function()
            P.profile(0, 0.02, { { -0.9, 0.12 }, { -1.02, 0.18 }, { -1.14, 0.12 }, { -1.22, 0.02 } })
        end)
        for k = 0, 2 do
            local a = math.pi / 2 + k * math.pi * 2 / 3
            local c, s = math.cos(a), math.sin(a)
            P.rod({ c * 0.14, 0.02 + s * 0.14, -0.6 }, { c * 0.36, 0.02 + s * 0.36, -1.6 }, 0.06, 0.025)
        end
    end },
    -- A dish opening forward round a lit spike.
    disruptor = { reach = 1.45, build = function(P)
        P.rod({ 0, 0.02, -0.2 }, { 0, 0.02, -0.6 }, 0.14, 0.14, 1)
        P.profile(0, 0.02, { { -0.6, 0.14 }, { -0.8, 0.3 }, { -0.95, 0.46 }, { -1.0, 0.5 }, { -1.05, 0.48 } })
        P.lit(function() P.rod({ 0, 0.02, -0.6 }, { 0, 0.02, -1.45 }, 0.05, 0.01) end)
    end },
    -- A pod of six tubes, their mouths ahead of the base ring's corners.
    rockets = { reach = 1.05, build = function(P)
        P.block(0, 0.12, -0.3, 0.5, 0.34, 0.6)
        for _, col in ipairs({ -1, 0, 1 }) do
            for _, row in ipairs({ -1, 1 }) do P.collar(col * 0.3, 0.12 + row * 0.16, -0.85, 0.2, 0.11) end
        end
    end },
    -- Two heavy tubes on a saddle, their mouths lit.
    torpedo = { reach = 1.42, build = function(P)
        P.block(0, 0.1, -0.2, 0.3, 0.12, 0.5)
        for _, s in ipairs({ -1, 1 }) do
            P.rod({ s * 0.32, 0.1, 0.5 }, { s * 0.32, 0.1, -1.3 }, 0.26, 0.26, 3)
            P.lit(function() P.collar(s * 0.32, 0.1, -1.3, 0.12, 0.3) end)
        end
    end },
    -- A pod of sixteen small cells, their mouths ahead of the base ring's corners.
    swarm = { reach = 1.02, build = function(P)
        P.block(0, 0.14, -0.35, 0.55, 0.38, 0.55)
        for _, x in ipairs({ -0.36, -0.12, 0.12, 0.36 }) do
            for _, y in ipairs({ -0.24, -0.08, 0.08, 0.24 }) do P.collar(x, 0.14 + y, -0.85, 0.17, 0.065) end
        end
    end },
}

---The looks there are.
---@return string[]
function TurretLooks:looks()
    local list = {}
    for name in pairs(LOOKS) do list[#list + 1] = name end
    table.sort(list)
    return list
end

---How far ahead of its middle a look's muzzles are, in the turret's scale: where its shots leave and
---its flashes burst.
---@param look string
---@return number
function TurretLooks:muzzleReach(look)
    return (LOOKS[look] or LOOKS[DEFAULT_LOOK]).reach
end

---A look's mesh in a form, built once and shared: its base and its weapon, shaded by its occlusion
---(`uv.x`, which the hull's metal shades it by), its plating in the hulls' tones and its emitters in the accent
---(`uv.y`, `HullBuilder.Tag`). Built here if `warm` has not built it yet.
---@param look string
---@param form string
---@return Mesh
function TurretLooks:mesh(look, form)
    look = LOOKS[look] and look or DEFAULT_LOOK
    form = FORM_OF[form] and form or DEFAULT_FORM
    local key = look .. "/" .. form
    local mesh = self.meshes[key]
    if mesh then return mesh end
    mesh = self:build(look, form)
    -- Built ahead (`warm`), its build may pause between parts while a spawn builds it at once: the
    -- first one built stays, every turret shares it.
    self.meshes[key] = self.meshes[key] or mesh
    return self.meshes[key]
end

---Builds every look in every form ahead, in a task (`FrameScheduler`): its budget of each frame. Once;
---the task it runs in.
---@return FrameTask
function TurretLooks:warm()
    if self.warming then return self.warming end
    self.warming = FrameScheduler:spawn("turret looks", function()
        for _, look in ipairs(self:looks()) do
            for _, form in ipairs(TurretLooks.FORMS) do
                self:mesh(look, form)
                FrameScheduler:checkpoint()
            end
        end
    end)
    return self.warming
end

---A look's mesh in a form, newly built.
---@param look string
---@param form string
---@return Mesh
function TurretLooks:build(look, form)
    local builder = HullBuilder()
    local P = parts(builder, form)
    base(P, form)
    P.toned(Fitted.Dark, function() LOOKS[look].build(P) end)
    FrameScheduler:checkpoint()
    -- Kept where it was built: the origin the turret turns about, at the scale its mount sets.
    local far = 0
    for _, v in ipairs(builder.vertices) do far = math.max(far, v[1] * v[1] + v[2] * v[2] + v[3] * v[3]) end
    local mesh = builder:finish(math.sqrt(far), true, FORM_OF[form].smooth, { x = 0, y = 0, z = 0 })
    -- Its occlusion (`uv.x`, which the hull's metal shades it by): the sky's share its way sees, half
    -- for a face looking down, and darker low on its ring, where it meets the hull.
    local foot, ring = -TurretLooks.SEAT - 0.18, 0.36
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        local sky = 0.75 + 0.25 * v.ny
        local low = math.min(math.max((v.py - foot) / ring, 0), 1)
        v.uvx = sky * (0.55 + 0.45 * low)
    end
    return mesh
end

local looks = TurretLooks()
looks:warm()
return looks
