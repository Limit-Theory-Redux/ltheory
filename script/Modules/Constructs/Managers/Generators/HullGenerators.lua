-- The hull generators, by id: a ship's `config.generation.id` picks one (`ShipGenerator`), and each
-- makes a hull for a seed and its params: { mesh, sockets (mount sockets, may be empty), generator (a
-- record for the ship data) }. The legacy generators are kept under their own ids; the others come
-- from the prototypes (doc/script/ship-generators.md). A new generator is a `register` call.

local ShipBasic = require("Shared.Generation.Meshes.ShipBasic")
local ShipCapital = require("Shared.Generation.Meshes.ShipCapital")
local ShipFighter = require("Shared.Generation.Meshes.ShipFighter")
local CapitalHullGenerator = require("Modules.Constructs.Managers.Generators.CapitalHullGenerator")

---@class HullGenerator
---@field id string
---@field generate fun(self: HullGenerator, seed: integer, params: table|nil): table

---@class HullGenerators
---@overload fun(self: HullGenerators): HullGenerators class internal
---@overload fun(): HullGenerators class external
local HullGenerators = Class("HullGenerators", function(self)
    ---@type table<string, HullGenerator>
    self.byId = {}
end)

-- The ids of the legacy generators, and of the ship types' defaults (what `ShipGenerator` used
-- before generators had ids).
HullGenerators.Legacy = {
    Fighter = "legacy-fighter",
    Basic = "legacy-basic",
    Capital = "legacy-capital",
    LayeredCapital = Enums.ShipGeneration.LayeredCapital,
}

---@param generator HullGenerator
function HullGenerators:register(generator)
    assert(generator.id and generator.generate, "a hull generator needs an id and generate")
    self.byId[generator.id] = generator
end

---@param id string
---@return HullGenerator|nil
function HullGenerators:get(id)
    return self.byId[id]
end

---@return string[] The ids, sorted
function HullGenerators:ids()
    local ids = {}
    for id in pairs(self.byId) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

---A hull from the generator `id`.
---@param id string
---@param seed integer
---@param params table|nil
---@return table {mesh, sockets, generator}
function HullGenerators:generate(id, seed, params)
    local generator = assert(self.byId[id], "no hull generator " .. tostring(id))
    local result = generator:generate(seed, params or {})
    if type(result) ~= "table" or not result.mesh then result = { mesh = result } end
    result.sockets = result.sockets or {}
    return result
end

---A legacy generator: a function of an RNG made from the seed and the hull size.
local function legacy(id, make)
    return {
        id = id,
        generate = function(_, seed, params)
            local rng = RNG.Create(seed)
            Profiler.Begin("Gen." .. id)
            local mesh = make(rng, params and params.hull)
            Profiler.End()
            return { mesh = mesh, generator = { id = id, seed = seed } }
        end,
    }
end

local generators = HullGenerators()
generators:register(legacy(HullGenerators.Legacy.Fighter, function(rng, hull)
    -- The draw the fighter's style choice made, so a seed keeps its old hull.
    rng:choose({ 1, 2 })
    return ShipFighter.Standard(rng, hull)
end))
generators:register(legacy(HullGenerators.Legacy.Basic, function(rng, hull) return ShipBasic.Tube(rng, hull) end))
generators:register(legacy(HullGenerators.Legacy.Capital, function(rng, hull) return ShipCapital.Sausage(rng, hull) end))
generators:register({
    id = HullGenerators.Legacy.LayeredCapital,
    generate = function(_, seed, params) return CapitalHullGenerator:generate(seed, params) end,
})
generators:register(require("Shared.Generation.Hulls.Generators.FlameRevolveHull"))
generators:register(require("Shared.Generation.Hulls.Generators.FlameExtrudeHull"))
generators:register(require("Shared.Generation.Hulls.Generators.IndustrialHull"))
generators:register(require("Shared.Generation.Hulls.Generators.FractalExtrudeHull"))
generators:register(require("Shared.Generation.Hulls.Generators.HardSurfaceHull"))

return generators
