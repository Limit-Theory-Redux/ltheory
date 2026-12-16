-- A big working ship (doc/script/ship-generators.md, "Big ships"): a freighter, bulk carrier, container
-- ship, tanker, mining barge, industry ship or constructor, built of `CargoKit` pieces in its style's
-- form. It is a spacecraft, not a sea ship: it has no deck and no up. A spine runs its length as the
-- mounting bus; the cargo is clamped all round it in sections at a steady pitch, collars and clamps
-- between them; the crew lives in a drum at the nose, or ahead of the drive, or both; and the drive
-- block sits aft behind a shield and a bare stretch of spine that carries the radiators. Cargo that comes
-- and goes (containers, ore, girders) is not part of the hull: the hull says where it goes (`cargo`).
--
-- The params give the shape: the role, the form, the size (`radiusM`, a range drawn by the seed: the
-- hull is built in metres, so its details keep their true size) and the greebles. The layout comes from
-- the ship ruleset's `layouts` (`Config.Gen.ShipRulesets`), rolled with `RuleEvaluator` from the seed:
-- the spine, how many sections, where the crew lives, which cargo classes and how they mix, how many
-- copies of a section stand round the spine, how many radiators and engine bells, and the like.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local HullParts = require("Shared.Generation.Hulls.HullParts")
local CargoKit = require("Shared.Generation.Hulls.CargoKit")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

local pick, section, tube = HullForms.pick, HullForms.section, HullForms.tube
local box = CargoKit.box

---@class FreighterHull
---@overload fun(self: FreighterHull): FreighterHull class internal
---@overload fun(): FreighterHull class external
local FreighterHull = Class("FreighterHull", function(self)
    self.id = "freighter"
end)

-- How many copies of a section of each cargo class stand round the spine, unless the layout says.
local AROUND = { modules = 4, containers = 4, spheres = 4, cylinders = 6, hopper = 3, process = 3, gantry = 4 }
-- A space container's size in metres: length, width, height.
local CELL_M = { 20, 6, 6 }
-- What the layout holds when its ruleset leaves a rule out.
local DEFAULTS = {
    spine = "truss", sections = 5, crew = "nose", cargo = "modules", mix = false, secondary = "containers",
    tiers = 3, nozzles = 3, radiators = 1, cranes = 0, boom = false, pipes = false, drill = false,
    flare = false, lengthToBeam = 7,
}

---The ship's radius in metres: the first draw of its seed in its `radiusM` range, so whoever sizes the
---ship (a spawner, a gallery) knows it without building the hull.
---@param seed integer
---@param params table {radiusM}
---@return number
function FreighterHull.radiusOf(seed, params)
    return pick(RNG.Create(seed), params.radiusM or { 150, 200 })
end

---The layout of a design: each rule of `rules` (a ruleset's `layouts` entry) rolled in a fixed order from
---the seed, over the defaults.
---@param seed integer
---@param rules table<string, Rule>|nil
---@return table
function FreighterHull.layoutOf(seed, rules)
    local layout = {}
    for k, v in pairs(DEFAULTS) do layout[k] = v end
    if not rules then return layout end
    local rng = RNG.Create(seed + 0x1a70)
    local names = {}
    for name in pairs(rules) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        local value = RuleEvaluator.evaluate(rng, rules[name], nil, name)
        if value ~= nil then layout[name] = value end
    end
    return layout
end

---A crew drum from `z0` to `z1` of radius `r`: a hull of window decks (Body), a glazed bridge band
---standing proud of it at `bridgeAt` (0..1 along it), a collar each end.
local function crewDrum(builder, form, z0, z1, r, bridgeAt, W)
    local len = z1 - z0
    builder:tagged(builder.Tag.Body, function()
        tube(builder, form, { { z0, r * 0.55 }, { z0 + len * 0.12, r * 0.9 }, { z0 + len * 0.22, r },
            { z1 - len * 0.12, r }, { z1, r * 0.7 } })
    end)
    local zb = z0 + len * bridgeAt
    builder:tagged(builder.Tag.Bridge, function()
        tube(builder, form, { { zb - len * 0.05, r * 1.02 }, { zb - len * 0.03, r * 1.06 },
            { zb + len * 0.03, r * 1.06 }, { zb + len * 0.05, r * 1.02 } })
    end)
    builder:tagged(builder.Tag.Inlay, function()
        for _, z in ipairs({ z0 + len * 0.22, z1 - len * 0.12 }) do
            tube(builder, form, { { z - W * 0.5, r * 1.03 }, { z + W * 0.5, r * 1.03 } })
        end
    end)
end

---@param seed integer
---A pressurised cargo module of the form on the spine's face at `y0`, half width `a`, `h` tall, from `z0`
---to `z1`: a box (industrial), a hex shard pointed at both ends (crystalline), a seed pod hanging from a stalk
---(organic) or a terraced block of two steps (ancient). Returns the half width and height of its outer face
---for hatches, or nil where it has no flat face.
local function cargoModule(builder, form, y0, a, h, z0, z1)
    local zc, hz = (z0 + z1) / 2, (z1 - z0) / 2
    if form == "crystalline" then
        tube(builder, form, { { z0, a * 0.25, h * 0.2 }, { z0 + hz * 0.45, a, h * 0.5 }, { z1 - hz * 0.45, a, h * 0.5 },
            { z1, a * 0.25, h * 0.2 } }, 0, y0 + h * 0.5)
        return nil
    elseif form == "organic" then
        local yc = y0 + h * 0.55
        tube(builder, form, { { zc - hz * 0.2, a * 0.2 }, { zc + hz * 0.2, a * 0.2 } }, 0, y0 + h * 0.1)
        tube(builder, form, { { z0, a * 0.2, h * 0.15 }, { z0 + hz * 0.3, a * 0.8, h * 0.38 }, { zc, a, h * 0.45 },
            { z1 - hz * 0.25, a * 0.75, h * 0.36 }, { z1, a * 0.15, h * 0.1 } }, 0, yc)
        return nil
    elseif form == "ancient" then
        box(builder, 0, y0 + h * 0.3, zc, a, h * 0.3, hz)
        box(builder, 0, y0 + h * 0.75, zc, a * 0.72, h * 0.15, hz * 0.88)
        return a * 0.6, y0 + h * 0.9
    end
    box(builder, 0, y0 + h * 0.5, zc, a, h * 0.5, hz)
    return a * 0.85, y0 + h
end

---A tube along z through rings of few sides (six on crystal, eight otherwise): { {z, rx, ry}, ... }.
local function lowTube(builder, form, profile, cx, cy)
    local sides = form == "crystalline" and 6 or 8
    local rings = {}
    for _, p in ipairs(profile) do
        local points = {}
        for i = 0, sides - 1 do
            local a = math.pi / 2 + i / sides * math.pi * 2
            points[#points + 1] = { (cx or 0) + math.cos(a) * p[2], (cy or 0) + math.sin(a) * (p[3] or p[2]) }
        end
        rings[#rings + 1] = { z = p[1], points = points }
    end
    builder:loft(rings)
end

---@param params table {role, form, radiusM, layout, parts, albedo, smoothAngle, movingParts}
---@return table {mesh, sockets, exhausts, ports, parts, cargo, generator, lods, collision}: `lods` the coarser
---meshes, finest first, finished as the hull was; `collision` the shape its body takes (the envelope)
function FreighterHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local radiusM = pick(rng, params.radiusM or { 150, 200 })
    local layout = FreighterHull.layoutOf(seed, params.layout)
    local form = params.form or "industrial"
    local builder = HullBuilder()
    builder.mountForm = form
    -- The small structure (beams, posts, lights) thickens a little on the larger ships, so it still
    -- reads at their size.
    local W = 2 + radiusM / 150
    local ctx = CargoKit:context(builder, rng, form, W)
    -- Cranes, booms and drill heads go into the hull unless the ship draws moving parts.
    ctx.movingParts = params.movingParts == true

    -- The cargo's reach from the axis (R) and the spine's half size (sr): every section's cargo between.
    local L = radiusM * 1.9
    local R = L / (2 * layout.lengthToBeam)
    local sr = R * 0.3
    local depth = R - sr
    local crewFore = layout.crew == "nose" or layout.crew == "both"
    local crewAft = layout.crew == "aft" or layout.crew == "both"

    -- Along z from the nose: a drill on a barge, the crew drum or a shield cap, the cargo, the shield,
    -- the bare spine with its radiators, an aft crew drum, the drive block and its bells.
    local zFront, zBack = -L / 2, L / 2
    local drillLen = layout.drill and L * 0.1 or 0
    local nose0 = zFront + drillLen
    local noseLen = crewFore and L * 0.09 or L * 0.035
    local nose1 = nose0 + noseLen
    local driveLen = L * 0.075
    local drive1 = zBack - driveLen * 0.4
    local drive0 = drive1 - driveLen
    local aft0 = drive0 - (crewAft and L * 0.07 or 0)
    local neckLen = L * (0.03 + 0.02 * layout.radiators)
    local shieldZ = aft0 - neckLen
    local cargo0, cargo1 = nose1 + L * 0.02, shieldZ - W * 2

    if layout.drill then
        CargoKit:drillHead(ctx, nose0, 0, drillLen, R * 0.45, { kind = "drill", rate = 0.8, when = "mining" })
    end
    if crewFore then
        crewDrum(builder, form, nose0, nose1, R * 0.6, 0.3, W)
        -- A docking collar on the nose; a mast with its strobe on the drum.
        builder:tagged(builder.Tag.Inlay, function()
            tube(builder, form, { { nose0 - W * 1.5, R * 0.14 }, { nose0 + W, R * 0.14 } })
        end)
        local zm = nose0 + noseLen * 0.6
        box(builder, 0, R * 0.6 + W * 2, zm, W * 0.15, W * 2, W * 0.15)
        CargoKit:runningLights(ctx, zm, zm + 1, 0, R * 0.6 + W * 4, 2, 1)
    else
        -- A shield cap on the nose: a plate against what the ship flies into.
        builder:tagged(builder.Tag.Hull, function()
            tube(builder, form, { { nose0, R * 0.3 }, { nose0 + noseLen * 0.3, R * 0.75 },
                { nose0 + noseLen * 0.7, R * 0.8 }, { nose1, R * 0.5 } })
        end)
    end

    -- The spine, the mounting bus, from the nose to the drive.
    CargoKit:spine(ctx, nose1 - W, drive0 + W, sr, sr, layout.spine)

    -- The cargo sections, each its class round the spine: the primary, every other one the secondary
    -- where they mix. Between them a collar with clamps out along the cargo's sides.
    local cargoSlots = { bays = {}, hoppers = {}, gantries = {} }
    local n = math.max(1, layout.sections)
    local pitch = (cargo1 - cargo0) / n
    local cell = { CELL_M[1], CELL_M[2], CELL_M[3] }
    local function collar(z, around)
        builder:tagged(builder.Tag.Inlay, function()
            tube(builder, form, { { z - W * 0.7, sr * 1.25 }, { z - W * 0.4, sr * 1.4 }, { z + W * 0.4, sr * 1.4 },
                { z + W * 0.7, sr * 1.25 } })
        end)
        for i = 1, around do
            builder:rolled((i - 0.5) * math.pi * 2 / around, function()
                box(builder, 0, sr + depth * 0.4, z, W * 0.35, depth * 0.4, W * 0.35)
            end)
        end
    end
    for k = 1, n do
        local z0, z1 = cargo0 + pitch * (k - 1) + W, cargo0 + pitch * k - W
        local zc = (z0 + z1) / 2
        local kind = layout.cargo
        if layout.mix and k % 2 == 0 then kind = layout.secondary end
        local around = (kind == layout.cargo and layout.around) or AROUND[kind] or 4
        -- Each copy as wide as its neighbours round the spine leave room for.
        local a = sr * math.min(0.95, math.tan(math.pi / around) * 0.95)
        collar(z0 - W, around)
        if k == n then collar(z1 + W, around) end
        for i = 1, around do
            local roll = (i - 1) * math.pi * 2 / around
            builder:rolled(roll, function()
                if kind == "modules" then
                    -- A pressurised cargo module in the form, its hatches on its outer face where it has one.
                    local hw, top
                    builder:tagged(builder.Tag.Hull, function()
                        hw, top = cargoModule(builder, form, sr, a, depth * 0.9, z0, z1)
                    end)
                    if hw then
                        CargoKit:hatchDeck(ctx, z0 + W, z1 - W, hw, top,
                            math.max(1, math.floor((z1 - z0) / (a * 2.4) + 0.5)))
                    end
                elseif kind == "containers" then
                    local tiers = math.max(1, math.min(layout.tiers, math.floor(depth / cell[3])))
                    local _, bay = CargoKit:containerBay(ctx, z0, z1, a, sr, tiers, cell)
                    bay.roll = roll
                    cargoSlots.bays[#cargoSlots.bays + 1] = bay
                elseif kind == "spheres" then
                    local r = math.min(depth * 0.5, (z1 - z0) * 0.47)
                    CargoKit:tankRow(ctx, z0, z1, sr, r, math.max(1, math.floor((z1 - z0) / (r * 2.2))), "sphere")
                elseif kind == "cylinders" then
                    CargoKit:tankRow(ctx, z0, z1, sr, math.min(a, depth * 0.5), 1, "cylinder", 1)
                elseif kind == "hopper" then
                    local _, hopper = CargoKit:hopper(ctx, z0, z1, a, sr, depth)
                    hopper.roll = roll
                    cargoSlots.hoppers[#cargoSlots.hoppers + 1] = hopper
                elseif kind == "process" then
                    CargoKit:processStack(ctx, 0, sr, zc, math.min(a, (z1 - z0) * 0.35), depth,
                        rng:getInt(2, 4), layout.flare and k == 1 and i == 1)
                elseif kind == "gantry" then
                    local _, gantry = CargoKit:gantry(ctx, z0, z1, a, sr, depth)
                    gantry.roll = roll
                    cargoSlots.gantries[#cargoSlots.gantries + 1] = gantry
                end
            end)
        end
        -- Pipe runs in the gaps between the section's copies.
        if layout.pipes then
            for i = 1, around do
                builder:rolled((i - 0.5) * math.pi * 2 / around, function()
                    CargoKit:pipeRack(ctx, z0, z1, 0, sr, 2, W * 0.3)
                end)
            end
        end
    end

    -- Cranes on the cargo's outer faces at the sections' ends, round the ship by turns. With moving parts
    -- (`movingParts`) they slew while the ship is docked, the boom too, and the drill turns while it mines
    -- (`StationMotionSystem`); built into the hull otherwise.
    for i = 1, layout.cranes do
        local z = cargo0 + pitch * math.min(i, n)
        builder:rolled(i * math.pi * 0.5, function()
            CargoKit:crane(ctx, 0, R, z, depth * 0.6, R * 1.1,
                { kind = "crane", rate = 0.2 + 0.05 * i, swing = 1.2, when = "docked" })
        end)
    end
    if layout.boom then
        CargoKit:boom(ctx, 0, R, cargo1 - W, (cargo1 - cargo0) * 0.4,
            { kind = "boom", rate = 0.12, swing = 0.5, when = "docked" })
    end

    -- The shield between the cargo and the drive, then the bare spine with radiator pairs as an X.
    builder:tagged(builder.Tag.Hull, function()
        tube(builder, form, { { shieldZ - W, R * 0.7 }, { shieldZ - W * 0.5, R * 0.85 },
            { shieldZ + W * 0.5, R * 0.85 }, { shieldZ + W, R * 0.7 } })
    end)
    local reach = R * pick(rng, { 1.2, 1.8 })
    for i = 1, layout.radiators do
        local z = shieldZ + neckLen * (i - 0.3) / (layout.radiators + 0.2)
        local chord = math.min(neckLen / (layout.radiators + 1), L * 0.05)
        for _, roll in ipairs({ math.pi / 4, -math.pi / 4 }) do
            builder:rolled(roll, function() CargoKit:radiators(ctx, z, 0, sr, reach, chord) end)
        end
    end

    -- The aft crew drum, its bridge band at its front, ahead of the drive.
    if crewAft then
        crewDrum(builder, form, aft0, drive0, R * 0.75, 0.25, W)
    end
    CargoKit:driveBlock(ctx, drive0, drive1, R * 0.82, R * 0.82, 0, layout.nozzles)

    -- Running lights down the spine in two of the gaps between the cargo.
    for _, roll in ipairs({ math.pi / 4, -3 * math.pi / 4 }) do
        builder:rolled(roll, function()
            CargoKit:runningLights(ctx, cargo0, cargo1, 0, sr * 1.05, L / 20, 4)
        end)
    end

    -- Greebles and plates on the crew drums and the drive block, as on the other hulls.
    local function detail(z0, z1, r, partSeed, share)
        if not params.parts then return end
        local rings = {}
        for k = 0, 6 do rings[#rings + 1] = { z = z0 + (z1 - z0) * k / 6, points = section(form, r, r) } end
        HullParts:add(builder, rings, partSeed, { greebles = math.floor((params.parts.greebles or 0) * share),
            plates = math.floor((params.parts.plates or 0) * share) })
    end
    if crewFore then detail(nose0, nose1, R * 0.6, seed, 0.5) end
    detail(aft0, drive1, R * (crewAft and 0.75 or 0.82), seed + 1, crewFore and 0.5 or 1)

    -- Centred on its axis along its length, so the cargo slots' rolls stay about the axis.
    local mesh, sockets = builder:finish(1, true, params.smoothAngle or 30, { x = 0, y = 0 })
    local t = builder.finishedTransform

    -- The envelope: the same zones as blocks and tubes of few sides, a few hundred triangles. It draws
    -- the ship small on screen (its level of detail) and is its collision shape.
    local env = HullBuilder()
    env.mountForm = form
    if layout.drill then lowTube(env, form, { { zFront, R * 0.12 }, { nose0, R * 0.45 } }) end
    env:tagged(crewFore and env.Tag.Body or env.Tag.Hull, function()
        lowTube(env, form, { { nose0, R * 0.35 }, { nose0 + noseLen * 0.25, R * (crewFore and 0.6 or 0.8) },
            { nose1, R * (crewFore and 0.6 or 0.5) } })
    end)
    box(env, 0, 0, (nose1 + drive0) / 2, sr, sr, (drive0 - nose1) / 2 + W)
    for k = 1, n do
        local z0, z1 = cargo0 + pitch * (k - 1) + W, cargo0 + pitch * k - W
        local kind = layout.cargo
        if layout.mix and k % 2 == 0 then kind = layout.secondary end
        local around = (kind == layout.cargo and layout.around) or AROUND[kind] or 4
        local a = sr * math.min(0.95, math.tan(math.pi / around) * 0.95)
        for i = 1, around do
            env:rolled((i - 1) * math.pi * 2 / around, function()
                box(env, 0, sr + depth * 0.45, (z0 + z1) / 2, a, depth * 0.45, (z1 - z0) / 2)
            end)
        end
    end
    lowTube(env, form, { { shieldZ - W, R * 0.7 }, { shieldZ, R * 0.85 }, { shieldZ + W, R * 0.7 } })
    for i = 1, layout.radiators do
        local z = shieldZ + neckLen * (i - 0.3) / (layout.radiators + 0.2)
        local chord = math.min(neckLen / (layout.radiators + 1), L * 0.05)
        for _, roll in ipairs({ math.pi / 4, -math.pi / 4 }) do
            env:rolled(roll, function()
                for _, side in ipairs({ -1, 1 }) do
                    box(env, side * (sr + reach * 0.56), 0, z, reach * 0.44, W * 0.06, chord * 0.46)
                end
            end)
        end
    end
    if crewAft then
        env:tagged(env.Tag.Body, function()
            lowTube(env, form, { { aft0, R * 0.55 }, { aft0 + (drive0 - aft0) * 0.25, R * 0.75 },
                { drive0, R * 0.75 } })
        end)
    end
    lowTube(env, form, { { drive0, R * 0.82 }, { drive1, R * 0.82 }, { drive1 + driveLen * 0.3, R * 0.5 } })
    local envelope = env:finish(1, true, 30, { x = t.cx, y = t.cy, z = t.cz, s = t.s })

    -- Where the cargo goes, in the finished hull's coordinates (each slot rolled by its `roll`).
    local function moved(slot)
        local out = {}
        for key, v in pairs(slot) do out[key] = v end
        for _, key in ipairs({ "z0", "z1" }) do if out[key] then out[key] = (out[key] - t.cz) * t.s end end
        for _, key in ipairs({ "y", "hw", "depth", "height" }) do if out[key] then out[key] = out[key] * t.s end end
        if out.cell then out.cell = { out.cell[1] * t.s, out.cell[2] * t.s, out.cell[3] * t.s } end
        return out
    end
    local cargoOut = {}
    for group, slots in pairs(cargoSlots) do
        cargoOut[group] = {}
        for i, slot in ipairs(slots) do cargoOut[group][i] = moved(slot) end
    end
    local generator = HullCommon:record(self.id, seed, { albedo = params.albedo or 0.2 }, sockets)
    generator.role, generator.radiusM = params.role, radiusM
    -- What its cargo look is built from (`cargoMesh`): the slots, the form and the small structure's
    -- width, in the finished hull's coordinates.
    generator.cargo, generator.form, generator.cargoW = cargoOut, form, W * t.s
    -- Occlusion over a short reach: a long hull's would darken its whole middle.
    generator.aoReach = 0.06
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), ports = builder:getPorts(),
        parts = builder:getParts(), cargo = cargoOut, generator = generator, lods = { envelope },
        collision = envelope }
end

---The cargo a design's hull carries at `fill` (0..1), as a mesh of its own in the finished hull's coordinates:
---its bays' containers laid from the middle column out, an ore heap in each hopper, girders stacked in each
---gantry's bay. `generator` is the hull's generator record (`cargo`, `form`, `cargoW`). Nil when it carries
---nothing to show.
---@param generator table
---@param fill number
---@param seed integer the colours and the heaps' lumps
---@return Mesh|nil
function FreighterHull.cargoMesh(generator, fill, seed)
    local cargo = generator and generator.cargo
    if not cargo or fill <= 0 then return nil end
    local builder = HullBuilder()
    local ctx = CargoKit:context(builder, RNG.Create(seed), generator.form or "industrial", generator.cargoW or 0.01)
    for i, bay in ipairs(cargo.bays or {}) do
        local count = math.floor(CargoKit:capacityOf(bay) * math.min(fill, 1) + 0.5)
        builder:rolled(bay.roll or 0, function() CargoKit:containers(ctx, bay, count, seed + i) end)
    end
    for i, hopper in ipairs(cargo.hoppers or {}) do
        builder:rolled(hopper.roll or 0, function() CargoKit:oreHeap(ctx, hopper, fill, seed + 100 + i) end)
    end
    for i, gantry in ipairs(cargo.gantries or {}) do
        -- At most four layers of girders, as thick as the bay's height asks: a deep bay of thin ones would
        -- be tens of thousands of beams.
        local W = math.max(ctx.W, (gantry.height or 0) * 0.7 / (4 * 0.8))
        local girderCtx = CargoKit:context(builder, RNG.Create(seed + 300 + i), ctx.form, W)
        builder:rolled(gantry.roll or 0, function() CargoKit:girders(girderCtx, gantry, fill, seed + 200 + i) end)
    end
    if #builder.tris == 0 then return nil end
    -- Already in the hull's coordinates: finished in place.
    return (builder:finish(1, true, 30, { x = 0, y = 0, z = 0, s = 1 }))
end

return FreighterHull()
