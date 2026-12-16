-- The modules an asteroid base places on its rock (doc/script/asteroid-bases.md), each composed of
-- `StationKit` pieces in a builder of its own, in the station's style, about its own axis: a habitat
-- block, a sensor tower with a turning radar, a tank cluster, a smelter with radiator fins, a reactor,
-- an antenna mast, a gun emplacement and a docking pier. Sizes are in kit units (a station's girth
-- scale, `R` = 1). Each says which way is up from the ground it stands on (`up`, in its builder's
-- frame) and where its weapon sockets go (`slots`); a pier marks its berth as a port.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local StationKit = require("Shared.Generation.Hulls.StationKit")

---@class BaseModuleInfo
---@field up number[] {x, y, z}: the way up from the ground, in the builder's frame (+z, -z or +x)
---@field slots table[] Weapon sockets: each {at = {x, y, z}, normal = {x, y, z}, radius}

---@class BaseModules
---@field KINDS string[] Every module kind
---@overload fun(self: BaseModules): BaseModules class internal
---@overload fun(): BaseModules class external
local BaseModules = Class("BaseModules", function() end)

local UP, DOWN, OUT = { 0, 0, 1 }, { 0, 0, -1 }, { 1, 0, 0 }

local function steady(r) return function() return r end end

local builders = {}

-- A habitat block: a short spire with one or two lit decks round it, machinery on their faces, an
-- antenna needle with a strobe on top; a socket on the top deck's face.
function builders.hab(ctx, rng)
    local builder = ctx.builder
    local H = rng:getUniformRange(4.5, 6.5)
    local core = rng:getUniformRange(0.75, 0.95)
    builder:tagged(builder.Tag.Body, function() StationKit:segment(ctx, 0, H, core) end)
    local decks = { { z = H * rng:getUniformRange(0.4, 0.5), h = 0.45, r = rng:getUniformRange(1.8, 2.4) } }
    if rng:getUniform() < 0.6 then
        decks[2] = { z = H * rng:getUniformRange(0.75, 0.82), h = 0.35, r = decks[1].r * rng:getUniformRange(0.6, 0.75) }
    end
    for _, d in ipairs(decks) do StationKit:deck(ctx, d.z, d.h, d.r) end
    for _, d in ipairs(decks) do StationKit:deckDetail(ctx, d, core * 1.1) end
    local len = rng:getUniformRange(1.5, 2.6)
    StationKit:needle(ctx, { 0, 0, H }, { 0, 0, 1 }, len, 0.16)
    StationKit:strobe(ctx, H + len * 0.97)
    local top = decks[#decks]
    return { up = UP, slots = { { at = { top.r * 0.62, 0, top.z + top.h }, normal = UP, radius = 0.45 } } }
end

-- A sensor tower: a slim mast, a small deck near its top and a radar on the deck's face (its bar turns:
-- a moving part), short needles round the mast's foot. Built down -z (the radar's up).
function builders.tower(ctx, rng)
    local builder = ctx.builder
    local H = rng:getUniformRange(5, 7.5)
    local girth = rng:getUniformRange(0.4, 0.55)
    builder:tagged(builder.Tag.Body, function() StationKit:segment(ctx, -H, 0, girth) end)
    local deck = { z = -H * 0.88, h = 0.28, r = rng:getUniformRange(1.1, 1.4) }
    StationKit:deck(ctx, deck.z, deck.h, deck.r)
    StationKit:radar(ctx, { deck }, steady(girth))
    for i = 1, 3 do
        local a = (i - 0.5) / 3 * math.pi * 2
        StationKit:needle(ctx, { math.cos(a) * girth * 1.4, math.sin(a) * girth * 1.4, -0.2 }, { 0, 0, -1 },
            H * rng:getUniformRange(0.15, 0.3), 0.09)
    end
    return { up = DOWN, slots = {} }
end

-- A tank cluster: tanks round a core on a plate; a point-defence socket on the core's top.
function builders.tanks(ctx, rng)
    local builder = ctx.builder
    ctx.H = rng:getUniformRange(14, 18)
    local core = 0.7
    local z0 = ctx.H * 0.18
    StationKit:tanks(ctx, steady(core))
    local z1 = ctx.H * 0.36
    builder:tagged(builder.Tag.Body, function() StationKit:segment(ctx, z0 - 0.6, z1, core) end)
    StationKit:footing(ctx, z0 - 0.85, z0 - 0.45, core + 1.45)
    return { up = UP, slots = { { at = { 0, 0, z1 }, normal = UP, radius = 0.35 } } }
end

-- A smelter: its block round a core, long radiator fins above it. Built down -z (as on a spire's upper
-- half), on a footing.
function builders.smelter(ctx, rng)
    local builder = ctx.builder
    local H = rng:getUniformRange(14, 17)
    ctx.H = H
    local core = 0.8
    local zs = -H * 0.24
    local function girthAt(z)
        if math.abs(z - zs) <= H * 0.04 then return core + 0.9 end
        return core
    end
    builder:tagged(builder.Tag.Body, function() StationKit:segment(ctx, -H * 0.38, -H * 0.1, core) end)
    StationKit:smelter(ctx, steady(core), girthAt)
    StationKit:footing(ctx, -H * 0.1 - 0.2, -H * 0.1 + 0.3, core + 0.7)
    return { up = DOWN, slots = {} }
end

-- A reactor: a sphere in containment rings on a short core, radiator fins round it.
function builders.reactor(ctx, rng)
    local builder = ctx.builder
    ctx.H = 10
    local core = 0.7
    local zEnd = rng:getUniformRange(1.4, 1.8)
    builder:tagged(builder.Tag.Body, function() StationKit:segment(ctx, -0.3, zEnd, core) end)
    StationKit:reactor(ctx, 1, zEnd, steady(core))
    StationKit:footing(ctx, -0.6, 0.1, core + 0.6)
    return { up = UP, slots = {} }
end

-- An antenna mast: a long needle with a strobe, short ones round its foot, on a footing.
function builders.antenna(ctx, rng)
    local len = rng:getUniformRange(4, 7)
    StationKit:footing(ctx, -0.3, 0.3, 0.55)
    StationKit:needle(ctx, { 0, 0, 0.2 }, { 0, 0, 1 }, len, 0.22)
    StationKit:strobe(ctx, 0.2 + len * 0.97)
    local small = rng:getInt(2, 3)
    for i = 1, small do
        local a = (i - 1) / small * math.pi * 2 + 0.4
        StationKit:needle(ctx, { math.cos(a) * 0.42, math.sin(a) * 0.42, 0.2 }, { 0, 0, 1 },
            len * rng:getUniformRange(0.25, 0.45), 0.1)
    end
    return { up = UP, slots = {} }
end

-- A gun emplacement: a low drum, a socket on its face, lights round its rim.
function builders.battery(ctx, rng)
    local builder = ctx.builder
    local r = rng:getUniformRange(0.9, 1.15)
    local h = rng:getUniformRange(0.6, 0.8)
    builder:tagged(builder.Tag.Body, function() StationKit:footing(ctx, 0, h, r) end)
    StationKit:footing(ctx, h - 0.05, h + 0.12, r * 0.72)
    for i = 1, 4 do
        local a = (i - 0.5) / 4 * math.pi * 2
        builder:tagged(builder.Tag.Light + StationKit:lightPattern(i, 2), function()
            StationKit:cube(builder, math.cos(a) * r * 1.0, math.sin(a) * r * 1.0, h * 0.6, 0.05)
        end)
    end
    return { up = UP, slots = { { at = { 0, 0, h + 0.12 }, normal = UP, radius = r * 0.55 } } }
end

-- A docking pier: a block on the ground and the style's pier out from it along +x to its berth (a
-- port), green guides round the berth.
function builders.pier(ctx, rng)
    local builder = ctx.builder
    builder:tagged(builder.Tag.Body, function() StationKit:box(builder, 0.6, 0, 0, 0.6, 1.0, 1.0) end)
    StationKit:pier(ctx, 1.1, 0, 0, rng:getUniformRange(5, 8))
    StationKit:bayLights(ctx)
    return { up = OUT, slots = {} }
end

BaseModules.KINDS = { "hab", "tower", "tanks", "smelter", "reactor", "antenna", "battery", "pier" }

---Builds a module of `kind` into `builder` (empty, its own) from `rng`, in the style's `form`.
---@param kind string One of `KINDS`
---@param builder HullBuilder
---@param rng RNG
---@param form string A `StationKit.STYLES` key
---@return BaseModuleInfo|nil info Nil for a kind there is none of
function BaseModules:build(kind, builder, rng, form)
    local build = builders[kind]
    if not build then return nil end
    local ctx = StationKit:context(builder, rng, form, 10, 1)
    return build(ctx, rng)
end

---A fresh builder for a module in the style's `form`: its sockets' pads in that form.
---@param form string
---@return HullBuilder
function BaseModules:builder(form)
    local builder = HullBuilder()
    builder.mountForm = form
    return builder
end

return BaseModules()
