-- A big working ship (doc/script/ship-generators.md, "Big ships"): a freighter, bulk carrier, container
-- ship, tanker, mining barge, industry ship or constructor, its hull modelled in its style's language
-- (`HullSkin`), what it carries built of `CargoKit` pieces. It is a spacecraft, not a sea ship: it has no deck and no
-- up. A spine runs its length as the mounting bus; the cargo is clamped all round it in sections at a steady pitch,
-- collars and clamps between them; the crew lives in a drum at the nose, or ahead of the drive, or both; and the drive
-- block sits aft behind a shield and a bare stretch of spine that carries the radiators. Cargo that comes
-- and goes (containers, ore, girders) is not part of the hull: the hull says where it goes (`cargo`).
--
-- The params give the shape: the role, the form and the size (`radiusM`, a range drawn by the seed: the
-- hull is built in metres). The layout comes from
-- the ship ruleset's `layouts` (`Config.Gen.ShipRulesets`), rolled with `RuleEvaluator` from the seed:
-- the spine, how many sections, where the crew lives, which cargo classes and how they mix, how many
-- copies of a section stand round the spine, how many radiators and engine bells, and the like.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local CargoKit = require("Shared.Generation.Hulls.CargoKit")
local BodyParts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Languages = require("Config.Gen.Rulesets.Hulls.HullLanguages")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

local pick = HullForms.pick
local box = CargoKit.box
local row, plates, Fitted = BodyParts.row, BodyParts.plates, HullBuilder.Fitted

---@class FreighterHull
---@overload fun(self: FreighterHull): FreighterHull class internal
---@overload fun(): FreighterHull class external
local FreighterHull = Class("FreighterHull", function(self)
    self.id = "freighter"
    -- Plain data and meshes, nothing of the main thread's: a worker can make it (`HullJobs.generate`).
    self.onWorker = true
end)

-- How many copies of a section of each cargo class stand round the spine, unless the layout says.
local AROUND = { modules = 4, containers = 4, spheres = 4, cylinders = 6, hopper = 3, process = 3, gantry = 4 }
-- A space container's size in metres: length, width, height.
local CELL_M = { 20, 6, 6 }
-- The radii on screen, in pixels, below which a big ship's shape alone and its envelope are drawn.
local LOD_PX = { 110, 28 }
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

-- How many metres of detail a ship's length has (`HullSkin`), and a share of its length more: as a frigate's.
local DETAIL_M, DETAIL_PER_M = 2200, 1.4
-- The cargo bodies a ship carries with detail of that size: with more its detail grows with their number, up to
-- `MOST_LARGER` times (less on organic pods: their scales need the room), so a ship of thirty tanks holds about the
-- triangles of one of ten.
local FULL_DETAIL, MOST_LARGER, MOST_LARGER_ORGANIC = 5, 3, 1.9
-- A pod's section: few faces, wide enough for scales, swelling into arcs in a round language.
local POD = { { 0.75, 0.75 }, { -0.75, 0.75 }, { -0.75, -0.75 }, { 0.75, -0.75 } }
-- A drum's section.
local DRUM = {}
for i = 0, 7 do DRUM[i + 1] = { math.cos((i + 0.5) * math.pi / 4), math.sin((i + 0.5) * math.pi / 4) } end

---A body along z through `profile` ({z, r} each), `x`, `y` its axis.
---@param faces HullSkinRow[][]
---@param o table|nil {section, x, y, high: its height against its width, k, capTone}
local function drum(body, profile, faces, o)
    body.skin:drum(profile, o and o.section or DRUM, faces, o)
end

-- How a crew drum's radius runs along it (share of its length, of its radius), by form: a chamfered cab, a long
-- point, a seed, a stepped keep.
local BOWS = {
    industrial = { { 0, 0.4 }, { 0.1, 0.58 }, { 0.34, 0.95 }, { 0.42, 1 }, { 0.9, 1 }, { 1, 0.72 } },
    crystalline = { { 0, 0.05 }, { 0.5, 0.8 }, { 0.66, 1 }, { 0.9, 1 }, { 1, 0.6 } },
    organic = { { 0, 0.08 }, { 0.08, 0.42 }, { 0.22, 0.72 }, { 0.42, 0.95 }, { 0.6, 1 }, { 0.85, 0.93 }, { 1, 0.62 } },
    ancient = { { 0, 0.5 }, { 0.14, 0.62 }, { 0.2, 0.8 }, { 0.38, 0.86 }, { 0.44, 1 }, { 0.92, 1 }, { 1, 0.75 } },
}

---A crew drum's profile from `z0` to `z1`, of radius `r`: its form's bow, or a plain drum ahead of a drive.
---@return number[][] {z, r} each
local function bow(form, z0, z1, r, plain)
    local profile = {}
    for i, p in ipairs(plain and { { 0, 0.7 }, { 0.14, 1 }, { 0.86, 1 },
        { 1, 0.8 } } or BOWS[form] or BOWS.industrial) do
        profile[i] = { z0 + (z1 - z0) * p[1], r * p[2] }
    end
    return profile
end

---A crew drum from `z0` to `z1` of radius `r`: decks of windows between armour, a glazed bridge band
---standing proud of it at `bridgeAt` (0..1 along it), a collar each end.
local function crewDrum(body, z0, z1, r, bridgeAt, profile)
    local len, main = z1 - z0, body.main
    local decks = { row(1, "plate", { tone = main, length = 60, across = 1 }), row(1.2, "windows", { across = 3 }),
        row(1, "plate", { tone = main, length = 60, across = 1 }) }
    drum(body, profile, { decks, { row(1, "step", { tone = main, length = 80, height = 5, run = 220 }),
        row(0.4, "trench", { depth = 6, pitch = 60 }) } }, { k = 26 })
    local zb = z0 + len * bridgeAt
    drum(body, { { zb - len * 0.06, r }, { zb - len * 0.035, r * 1.08 }, { zb + len * 0.035, r * 1.08 },
        { zb + len * 0.06, r } }, { { row(1, "glass", { pitch = 12, tone = Fitted.Window }) } }, { k = 6 })
    for _, z in ipairs({ zb + len * 0.09, z1 - len * 0.12 }) do
        drum(body, { { z - len * 0.012, r * 1.05 }, { z + len * 0.012, r * 1.05 } }, { plates(body, 40) }, { k = 2 })
    end
end

---A pressurised cargo module of the form on the spine's face at `y0`, half width `a`, `h` tall, from `z0`
---to `z1`: a box (industrial, ancient), a shard drawn in at both ends (crystalline) or a seed pod (organic).
local function cargoModule(body, form, y0, a, h, z0, z1)
    local main = body.main
    local wall = { row(1, "plate", { tone = main, length = 50, across = 1 }), row(0.35, "fins", { pitch = 12 }),
        row(1, "plate", { tone = main, length = 50, across = 1 }) }
    local faces = { plates(body, 60), { row(1, "step", { tone = main, length = 60, height = 5, run = 160 }),
        row(0.3, "trench", { depth = 5, pitch = 50 }), row(1, "step", { tone = main, length = 60, height = 5,
            run = 160 }) }, plates(body, 60), wall }
    local hz, high = z1 - z0, h * 0.5 / a
    if form == "crystalline" then
        drum(body, { { z0, a * 0.3 }, { z0 + hz * 0.2, a }, { z1 - hz * 0.2, a }, { z1, a * 0.3 } }, faces,
            { section = BodyParts.SLAB, y = y0 + h * 0.5, high = high, k = 6 })
    elseif form == "organic" then
        ShipParts.pod(body, 0, y0 + h * 0.5, (z0 + z1) / 2, hz, math.min(a, h * 0.5), nil, POD)
    else
        local c = math.min(a, hz) * 0.12
        drum(body, { { z0, a - c }, { z0 + c, a }, { z1 - c, a }, { z1, a - c } }, faces,
            { section = BodyParts.SLAB, y = y0 + h * 0.5, high = high, k = 5 })
    end
end

---A round tank (one of `many`: plainer) about `x`, `y`, `z`, a belt round its middle, the cradle it stands in under it.
local function tank(body, x, y, z, r, many)
    local shell, bands = {}, body.skin.language.round and 4 or many and 6 or 8
    for i = 0, bands do
        local a = math.pi / 2 * (1 - 2 * i / bands)
        shell[i + 1] = { r * math.max(math.cos(a), 0.06), r * math.sin(a) }
    end
    -- Its poles up and down: turned about y.
    body.skin.builder:framed({ o = { x, y, z }, x = { 1, 0, 0 }, y = { 0, 0, -1 }, z = { 0, 1, 0 } }, function()
        body.skin:turn(shell, { { row(1, "plate", { tone = body.main, length = 110, across = 1 }) } },
            { open = true, solid = true, k = many and 14 or 18 })
        body.skin:turn({ { r * 0.98, -r * 0.09 }, { r * 1.05, -r * 0.07 }, { r * 1.05, r * 0.07 },
            { r * 0.98, r * 0.09 } }, { plates(body, 40, Fitted.Hull), { row(1, "ribs", { pitch = 20 }) } },
            { open = true, solid = true, k = many and 16 or 24 })
        for k = 0, 5 do
            local a = (k + 0.5) * math.pi / 3
            body.skin:bar({ math.cos(a) * r * 0.55, math.sin(a) * r * 0.55, -r * 1.02 },
                { math.cos(a) * r * 1.02, math.sin(a) * r * 1.02, 0 }, r * 0.035)
        end
        body.skin:turn({ { 0, r * 1.05 }, { r * 0.2, r * 1.04 }, { r * 0.22, r * 0.95 } },
            { plates(body, 30, Fitted.Hull) }, { open = true, solid = true, k = 16 })
    end)
end

---The spine, the mounting bus: a girder (truss), or a body with its machinery open along it.
local function spine(body, z0, z1, r, kind)
    if kind == "truss" then
        body.skin:lattice({ 0, 0, z0 }, { 0, 0, z1 }, r * 0.94, r * 0.075)
        -- Its conduit down the middle.
        body.skin:bar({ 0, 0, z0 }, { 0, 0, z1 }, r * 0.22, r * 0.22, Fitted.Dark)
        return
    end
    local swell = kind == "keel" and 0.7 or 1
    drum(body, { { z0, r * 0.85 * swell }, { (z0 + z1) / 2, r }, { z1, r * 0.85 * swell } }, { plates(body, 80),
        { row(1, "plate", { length = 70, across = 1 }), row(1, "trench", { depth = 6, pitch = 60 }),
            row(1, "plate", { length = 70, across = 1 }) } }, { section = BodyParts.SLAB, k = 12 })
end

---A pair of radiators out from the spine at `z`: from `root` out to `reach` either side, `chord` along it.
local function radiators(body, z, root, reach, chord)
    for _, s in ipairs({ -1, 1 }) do
        body.skin:bar({ 0, 0, z }, { s * (root + reach * 0.2), 0, z }, chord * 0.05, chord * 0.05)
        body.skin:beam(function(t)
            return { o = { s * (root + reach * (0.12 + 0.88 * t)), 0, z }, x = BodyParts.Z, y = BodyParts.Y,
                w = chord * 0.46 * (t < 0.08 and 0.5 + 6 * t or 1), h = chord * 0.025 }
        end, 0, 1, BodyParts.BOX, { { row(1, "plain", { tone = Fitted.Panel }) }, { row(1, "fins", { pitch = 16,
            depth = 2 }), row(0.12, "plain", { tone = Fitted.Hull }), row(1, "fins", { pitch = 16, depth = 2 }) } },
            { k = 6, cap = true, straight = true, capTone = Fitted.Hull })
    end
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

---@param params table {role, form, radiusM, layout, albedo, movingParts,
---coarse: the hull's transform, for its shape alone}
---@return table {mesh, sockets, exhausts, ports, parts, cargo, generator, lods, collision}: `lods` the coarser
---meshes, finest first, finished as the hull was, `lodPx` where each takes over; `collision` the shape its body takes
---(the envelope)
function FreighterHull:generate(seed, params)
    params = params or {}
    local form = params.form or "industrial"
    local radiusM = FreighterHull.radiusOf(seed, params)
    local own = seed + HullCommon.saltOf(params.role, form)
    local rng = RNG.Create(own)
    local layout = FreighterHull.layoutOf(own, params.layout)
    local builder = HullBuilder()
    builder.mountForm = form
    -- The small structure (beams, posts, lights) thickens a little on the larger ships, so it still
    -- reads at their size.
    local W = 2 + radiusM / 150
    local ctx = CargoKit:context(builder, rng, form, W)
    -- Its surfaces, modelled in its style's language as its smaller ships are (`HullSkin`).
    local L = radiusM * 1.9
    local language = Languages[form] or Languages.industrial
    local skin = HullSkin(builder, RNG.Create(own + 7919), L / (DETAIL_M + DETAIL_PER_M * L), language)
    skin.weld, skin.plainOnly = L / 100000, params.coarse ~= nil
    builder.weld = true
    local body = { skin = skin, m = skin.m, main = skin.rough < 0.6 and Fitted.Light or Fitted.Hull, crewed = true }
    -- Cranes, booms and drill heads go into the hull unless the ship draws moving parts.
    ctx.movingParts = params.movingParts == true

    -- The cargo's reach from the axis (R) and the spine's half size (sr): every section's cargo between.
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
    local noseLen = crewFore and L * (form == "crystalline" and 0.18 or 0.13) or L * 0.05
    local nose1 = nose0 + noseLen
    local driveLen = L * 0.1
    local drive1 = zBack - driveLen * 0.4
    local drive0 = drive1 - driveLen
    local aft0 = drive0 - (crewAft and L * 0.07 or 0)
    local neckLen = L * (0.03 + 0.02 * layout.radiators)
    local shieldZ = aft0 - neckLen
    local cargo0, cargo1 = nose1 + L * 0.02, shieldZ - W * 2

    if layout.drill then
        CargoKit:drillHead(ctx, nose0, 0, drillLen, R * 0.45, { kind = "drill", rate = 0.8, when = "mining" })
        -- The shaft it turns on.
        drum(body, { { nose0 - drillLen * 0.55, R * 0.16 }, { nose0 - drillLen * 0.1, R * 0.2 },
            { nose0 + W, R * 0.3 } },
            { plates(body, 30), { row(1, "ribs", { pitch = 22, depth = 4 }) } }, { k = 6 })
    end
    local prow = bow(form, nose0, nose1, R * 0.66)
    if crewFore then
        crewDrum(body, nose0, nose1, R * 0.66, 0.7, prow)
        -- A docking collar on the nose; a mast with its strobe on the drum.
        if prow[1][2] > R * 0.2 then
            drum(body, { { nose0 - W * 1.5, R * 0.1 }, { nose0 + W, R * 0.1 } }, { plates(body, 20) },
                { k = 3, capTone = Fitted.Panel })
        end
        local zm = nose0 + noseLen * 0.86
        box(builder, 0, R * 0.66 + W * 2, zm, W * 0.15, W * 2, W * 0.15)
        CargoKit:runningLights(ctx, zm, zm + 1, 0, R * 0.66 + W * 4, 2, 1)
    else
        -- A shield cap on the nose: a plate against what the ship flies into.
        drum(body, { { nose0, R * 0.3 }, { nose0 + noseLen * 0.3, R * 0.75 }, { nose0 + noseLen * 0.7, R * 0.8 },
            { nose1, R * 0.5 } }, { { row(1, "step", { tone = body.main, length = 60, height = 5, run = 120 }),
            row(0.3, "trench", { depth = 6, pitch = 40 }) }, plates(body, 60) })
    end

    -- The spine, the mounting bus, from the nose to the drive.
    spine(body, nose1 - W, drive0 + W, sr, layout.spine)

    -- The cargo sections, each its class round the spine: the primary, every other one the secondary
    -- where they mix. Between them a collar with clamps out along the cargo's sides.
    local cargoSlots = { bays = {}, hoppers = {}, gantries = {} }
    local n = math.max(1, layout.sections)
    local pitch = (cargo1 - cargo0) / n
    local cell = { CELL_M[1], CELL_M[2], CELL_M[3] }
    local function collar(z, around)
        drum(body, { { z - W, sr * 1.3 }, { z - W * 0.6, sr * 1.48 }, { z + W * 0.6, sr * 1.48 },
            { z + W, sr * 1.3 } }, { plates(body, 40), { row(1, "ribs", { pitch = 22, depth = 4 }) } }, { k = 4 })
        for i = 1, around do
            builder:rolled((i - 0.5) * math.pi * 2 / around, function()
                body.skin:bar({ 0, sr, z }, { 0, sr + depth * 0.82, z }, W * 0.35, W * 0.5)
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
        local ball = math.min(depth * 0.5, (z1 - z0) * 0.47)
        local balls = kind == "spheres" and math.max(1, math.floor((z1 - z0) / (ball * 2.2))) or 1
        local larger = math.max(1, math.min((n * around * balls / FULL_DETAIL) ^ 0.7,
            form == "organic" and MOST_LARGER_ORGANIC or MOST_LARGER))
        for i = 1, around do
            local roll = (i - 1) * math.pi * 2 / around
            local function load()
                if kind == "modules" then
                    cargoModule(body, form, sr, a, depth * 0.9, z0, z1)
                elseif kind == "containers" then
                    local tiers = math.max(1, math.min(layout.tiers, math.floor(depth / cell[3])))
                    local _, bay = CargoKit:containerBay(ctx, z0, z1, a, sr, tiers, cell)
                    bay.roll = roll
                    cargoSlots.bays[#cargoSlots.bays + 1] = bay
                elseif kind == "spheres" then
                    -- Round tanks in a row, each in a cradle.
                    local step = (z1 - z0) / balls
                    for t = 1, balls do tank(body, 0, sr + ball, z0 + step * (t - 0.5), ball, larger > 2) end
                elseif kind == "cylinders" then
                    local r = math.min(a, depth * 0.5)
                    ShipParts.pod(body, 0, sr + r, zc, z1 - z0, r, { { row(1, "plate", { tone = body.main,
                        length = 60, across = 1 }), row(0.1, "line") } })
                    for _, q in ipairs({ -0.25, 0.25 }) do
                        body.skin:bar({ -r * 0.7, sr + r * 0.2, zc + q * (z1 - z0) },
                            { r * 0.7, sr + r * 0.2, zc + q * (z1 - z0) }, W * 0.6, r * 0.2)
                    end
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
            end
            builder:rolled(roll, function() body.skin:larger(larger, load) end)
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

    -- The rails the cargo is held by (below), and how far out they run.
    local rails, railY = layout.around or AROUND[layout.cargo] or 4, sr + depth * 0.82
    -- Cranes on those rails at the sections' ends, round the ship by turns. With moving parts
    -- (`movingParts`) they slew while the ship is docked, the boom too, and the drill turns while it mines
    -- (`StationMotionSystem`); built into the hull otherwise.
    for i = 1, layout.cranes do
        local z = cargo0 + pitch * math.min(i, n)
        builder:rolled((i - 0.5) * math.pi * 2 / rails, function()
            CargoKit:crane(ctx, 0, railY, z, depth * 0.6, R * 1.1,
                { kind = "crane", rate = 0.2 + 0.05 * i, swing = 1.2, when = "docked" })
        end)
    end
    if layout.boom then
        builder:rolled(-math.pi / rails, function()
            CargoKit:boom(ctx, 0, railY, cargo1 - W, (cargo1 - cargo0) * 0.4,
                { kind = "boom", rate = 0.12, swing = 0.5, when = "docked" })
        end)
    end

    -- Rails along the clamps' ends, bow to shield: they hold the cargo in as one body.
    for i = 1, rails do
        builder:rolled((i - 0.5) * math.pi * 2 / rails, function()
            local y, w = railY, R * 0.035
            body.skin:beam(function(t)
                -- Drawn in to the bow and the shield at its ends.
                local q = math.min(1, 7 * math.min(t, 1 - t))
                return { o = { 0, R * 0.5 + (y - R * 0.5) * BodyParts.smooth(q),
                    nose1 - W + (shieldZ - nose1 + W) * t },
                    x = BodyParts.X, y = BodyParts.Y, w = w * 1.5, h = w }
            end, 0, 1, BodyParts.SLAB, { plates(body, 70), { row(1, "plate", { tone = body.main, length = 70,
                across = 1 }), row(0.4, "line", { tone = Fitted.Window }) } }, { k = 24, cap = true })
        end)
    end

    -- The shield between the cargo and the drive, then the bare spine with radiator pairs as an X.
    drum(body, { { shieldZ - W * 1.4, R * 0.62 }, { shieldZ - W * 0.8, R * 0.85 }, { shieldZ + W * 0.8, R * 0.85 },
        { shieldZ + W * 1.4, R * 0.62 } }, { plates(body, 40) }, { k = 5, capTone = Fitted.Dark })
    local reach = R * pick(rng, { 1.2, 1.8 })
    for i = 1, layout.radiators do
        local z = shieldZ + neckLen * (i - 0.3) / (layout.radiators + 0.2)
        local chord = math.min(neckLen / (layout.radiators + 1), L * 0.05)
        for _, roll in ipairs({ math.pi / 4, -math.pi / 4 }) do
            builder:rolled(roll, function() radiators(body, z, sr, reach, chord) end)
        end
    end

    -- The aft crew drum, its bridge band at its front, ahead of the drive.
    if crewAft then
        crewDrum(body, aft0, drive0, R * 0.8, 0.3, bow(form, aft0, drive0, R * 0.8, true))
    end
    -- The drive block, armoured, its bells behind it.
    drum(body, { { drive0, R * 0.7 }, { drive0 + driveLen * 0.22, R * 0.92 }, { drive1 - driveLen * 0.3, R * 0.92 },
        { drive1, R * 0.76 } }, { { row(1, "step", { tone = body.main, length = 70, height = 6, run = 180 }),
        row(0.4, "fins", { pitch = 14 }) }, plates(body, 70) }, { capTone = Fitted.Dark })
    ShipParts.drives(body, layout.nozzles, 0, drive1 + driveLen * 0.25, R * 0.7, R * 0.7, drive1)

    -- Running lights down the spine in two of the gaps between the cargo.
    for _, roll in ipairs({ math.pi / 4, -3 * math.pi / 4 }) do
        builder:rolled(roll, function()
            CargoKit:runningLights(ctx, cargo0, cargo1, 0, sr * 1.05, L / 20, 4)
        end)
    end

    -- Its shape alone, finished as the hull was: its middle level.
    if params.coarse then return { mesh = (builder:finish(1, true, 32, params.coarse)) } end

    -- Centred on its axis along its length, so the cargo slots' rolls stay about the axis.
    local mesh, sockets = builder:finish(1, true, 32, { x = 0, y = 0 })
    local t = builder.finishedTransform
    -- Over the params, not a copy of them: what a caller laid over others (a metatable's `__index`) is not in `pairs`.
    local plain = setmetatable({ coarse = { x = t.cx, y = t.cy, z = t.cz, s = t.s } }, { __index = params })
    local shape = self:generate(seed, plain).mesh

    -- The envelope: the same zones as blocks and tubes of few sides, a few hundred triangles. It draws
    -- the ship small on screen (its level of detail) and is its collision shape.
    local env = HullBuilder()
    env.mountForm = form
    if layout.drill then lowTube(env, form, { { zFront, R * 0.12 }, { nose0, R * 0.45 } }) end
    env:tagged(crewFore and env.Tag.Body or env.Tag.Hull, function()
        lowTube(env, form, crewFore and prow or { { nose0, R * 0.35 }, { nose0 + noseLen * 0.25, R * 0.8 },
            { nose1, R * 0.5 } })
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
    lowTube(env, form, { { drive0, R * 0.9 }, { drive1, R * 0.82 }, { drive1 + driveLen * 0.3, R * 0.5 } })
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
        parts = builder:getParts(), cargo = cargoOut, generator = generator, lods = { shape, envelope },
        lodPx = LOD_PX, collision = envelope }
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
    local gantries = cargo.gantries or {}
    -- The more bays, the fewer and longer stacks in each.
    local most = math.max(2, math.floor(90 / math.max(#gantries, 1)))
    for i, gantry in ipairs(gantries) do
        -- At most four layers of girders, as thick as the bay's height asks: a deep bay of thin ones would
        -- be tens of thousands of beams.
        local W = math.max(ctx.W, (gantry.height or 0) * 0.7 / (4 * 0.8))
        local girderCtx = CargoKit:context(builder, RNG.Create(seed + 300 + i), ctx.form, W)
        builder:rolled(gantry.roll or 0, function()
            CargoKit:girders(girderCtx, gantry, fill, seed + 200 + i, most)
        end)
    end
    if #builder.tris == 0 then return nil end
    -- Already in the hull's coordinates: finished in place.
    return (builder:finish(1, true, 30, { x = 0, y = 0, z = 0, s = 1 }))
end

return FreighterHull()
