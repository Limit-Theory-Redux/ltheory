---Makes ships: the hull from a hull generator (`HullGenerators`) by `config.generation.id`, or by the
---ship type's legacy generator when the config names none (a fighter's, a basic ship's, a capital's;
---a capital whose generation is `layered-capital` the layered hull's). Every path returns a ShipEntity
---with ShipData (the generated mesh, its mount sockets and generator record) and, when placement config
---is given, a rigid body (a convex decomposition of the mesh) placed and scaled accordingly. A hull is
---made once per design (generator, seed, params, hull size): ships of one design share the mesh, its
---collision shape (cached by mesh) and its sockets.
---Design: doc/script/ship-generators.md
local ShipEntity     = require('Modules.Constructs.Entities.SpaceshipEntity')
local ShipComponents = require("Modules.Constructs.Components")
local Physics        = require("Modules.Physics.Components")
local HullGenerators = require("Modules.Constructs.Managers.Generators.HullGenerators")
-- Draws the engine plumes of the ships made here (their exhausts ride in the generator record).
local _ = require("Modules.Constructs.Systems.EngineExhaustSystem")
local RuleEvaluator  = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

local Materials             = require("Shared.Registries.Materials")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local FlightProfileHelper   = require("Shared.Helpers.FlightProfileHelper")

-- The hulls made so far, by design, while a ship still uses one (weak: a mesh goes with its last
-- ship), and what each mesh came with (its sockets and generator record).
local hullMeshes = setmetatable({}, { __mode = "v" })
local hullResults = setmetatable({}, { __mode = "k" })

---@class ShipGenerator
---@overload fun(): ShipGenerator
local ShipGenerator = Class("ShipGenerator", function() end)

-- The generator a ship type uses when its config names none.
local TYPE_GENERATORS = {
    [Enums.ShipType.Fighter] = HullGenerators.Legacy.Fighter,
    [Enums.ShipType.Basic] = HullGenerators.Legacy.Basic,
    [Enums.ShipType.Capital] = HullGenerators.Legacy.Capital,
}

---A string of what a value holds, the same for equal content (keys sorted, numbers to 6 digits).
---@param value any
---@return string
local function signature(value)
    local kind = type(value)
    if kind == "number" then return string.format("%.6g", value) end
    if kind ~= "table" then return tostring(value) end
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for i, key in ipairs(keys) do parts[i] = tostring(key) .. "=" .. signature(value[key]) end
    return "{" .. table.concat(parts, ",") .. "}"
end

---The generator id and its params for a ship: the config's generation, else the type's legacy one.
---@param shipType ShipType
---@param config table
---@return string id, table params
local function generationOf(shipType, config)
    local generation = config.generation
    if generation and generation.id and HullGenerators:get(generation.id) then
        -- A layered capital's generation is its own recipe; the others carry `params`.
        local params = generation.params or generation
        if params.hull == nil then
            params = setmetatable({ hull = config.hull }, { __index = params })
        end
        return generation.id, params
    end
    if generation and generation.id then
        Log.Warn("ShipGenerator: no hull generator %s; the ship type's own instead", tostring(generation.id))
    end
    return TYPE_GENERATORS[shipType] or HullGenerators.Legacy.Fighter, { hull = config.hull }
end

---The hull of a design, made once while ships use it.
---@param seed integer
---@param shipType ShipType
---@param config table
---@return Mesh mesh, table result {mesh, sockets, generator}
local function hullOf(seed, shipType, config)
    local id, params = generationOf(shipType, config)
    local key = table.concat({ id, tostring(seed), tostring(config.hull), tostring(config.res), signature(config.generation) }, "|")
    local mesh = hullMeshes[key]
    if mesh then return mesh, hullResults[mesh] end
    local result = HullGenerators:generate(id, seed, params)
    mesh = result.mesh
    -- Its engines' exhausts ride in its generator record (the ship data keeps it).
    if result.exhausts and result.generator then result.generator.exhausts = result.exhausts end
    -- A generator that set its normals (a faceted or auto-smoothed hull) keeps them.
    if not (result.generator and result.generator.normals) then mesh:computeNormals() end
    mesh:computeAO(0.3 * mesh:getRadius())
    -- The metal shader scales the hull's albedo by the occlusion (the first texture coordinate): a
    -- generator's `albedo` darkens its hull there.
    local albedo = result.generator and result.generator.albedo
    if albedo and albedo ~= 1 then
        mesh:lockVertexData(function(vertices, count)
            for i = 0, tonumber(count) - 1 do vertices[i].uvx = vertices[i].uvx * albedo end
        end)
    end
    hullMeshes[key], hullResults[mesh] = mesh, result
    return mesh, result
end

-- The hull materials made so far, by design (weak: a material goes with its last ship).
local hullMaterials = setmetatable({}, { __mode = "v" })

---The features of a design, rolled from its generation's `features` rules (a ship-generation
---ruleset's, `Config.Gen.ShipRulesets`) with its seed: the same design always gets the same.
---@param seed integer
---@param rules table<string, Rule>|nil
---@return table<string, any>
local function featuresOf(seed, rules)
    local features = {}
    if not rules then return features end
    local rng = RNG.Create(seed + 0x5eed)
    local names = {}
    for name in pairs(rules) do names[#names + 1] = name end
    table.sort(names) -- a fixed order: the rolls do not depend on the table's
    for _, name in ipairs(names) do features[name] = RuleEvaluator.evaluate(rng, rules[name], nil, name) end
    return features
end

---The procedural hull material (`Materials.ShipHull`) of a design: the generation's `material`
---colours (fields of the shader's `MaterialParams`, each `{x, y, z, w}`), with the design's rolled
---features turning windows, markings, bridge bands and canopy glass on or off. Nil without a
---`material` or before the material types exist.
---@param seed integer
---@param generation table|nil
---@return Material|nil
local function hullMaterialOf(seed, generation)
    local spec = generation and generation.material
    if not spec or not Materials.ShipHull then return nil end
    local key = signature(spec) .. "|" .. signature(generation.features) .. "|" .. tostring(seed)
    local material = hullMaterials[key]
    if material then return material end
    material = Materials.ShipHull:instance()
    local p = material:params()
    for name, v in pairs(spec) do
        local field = p[name]
        field.x, field.y, field.z, field.w = v[1], v[2], v[3], v[4]
    end
    p.panel.w = (seed % 997) * 0.731
    local features = featuresOf(seed, generation.features)
    if features.windows == false then p.windows.w = 0 end
    if features.litShare then p.windows.y = features.litShare end
    if features.decks then p.windows.z = features.decks end
    if features.markings == false then p.accentColor.w = 0 end
    if features.bridgeWindows == false then p.features.x = 0 end
    if features.canopy == false then p.features.y = 0 end
    if features.weathering then p.features.z = features.weathering end
    if features.scratches then p.features.w = features.scratches end
    material:commit()
    hullMaterials[key] = material
    return material
end

local function applyGeneratedShipData(entity, shipType, config, generated, mesh)
    local shipData = entity:get(ShipComponents.ShipData)
    if not shipData then
        return
    end
    shipData:setGeneratedMesh(mesh)
    shipData:setShipType(shipType)
    shipData:setHull(config and config.hull)
    shipData:setRes(config and config.res)
    if type(generated) == "table" then
        shipData:setGeneratedMountSockets(generated.sockets)
        shipData:setGenerationMetadata(generated.generator)
    end
end

---Give the ship its flight profile and set its rigid body to match. The body must exist, so
---the config also has to place it (position, scale, rotation or isKinematic).
---@param entity Entity
---@param flightProfileId FlightProfileId|nil
local function applyFlightProfile(entity, flightProfileId)
    if flightProfileId == nil then return end
    local rbCmp = entity:get(Physics.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    assert(rb, "a flight profile needs a rigid body: give the config a position, scale, rotation or isKinematic")

    local profile = FlightProfileRegistry:get(flightProfileId)
    FlightProfileHelper.applyToRigidBody(profile, rb)
    entity:add(ShipComponents.FlightProfile(profile))
end

---@class ShipGenConfig
---@field material Material|nil
---@field hull any
---@field res any
---@field generation table|nil {id, params, material, features}: the hull generator (`HullGenerators`), its
---params, the hull's `Materials.ShipHull` colours (`MaterialParams` fields as `{x, y, z, w}`; else metal)
---and the feature rules its design rolls (`Config.Gen.ShipRulesets`)
---@field position Position|nil
---@field scale number|nil
---@field rotation Quat|nil
---@field isKinematic boolean|nil
---@field flightProfile FlightProfileId|nil

---A ship of `shipType`: its hull, its entity, and its rigid body when the config places it.
---@param seed integer
---@param shipType ShipType
---@param config ShipGenConfig|nil
---@param stats ShipStats|nil
---@return Entity
local function build(seed, shipType, config, stats)
    config = config or {}
    local mesh, generated = hullOf(seed, shipType, config)
    local material = config.material
        or hullMaterialOf(seed, config.generation)
        or (Materials.Metal and Materials.Metal:instance())
    local entity = ShipEntity(seed, { { mesh = mesh, material = material } }, shipType, stats)
    if config.position or config.scale or config.rotation or config.isKinematic ~= nil then
        local rbCmp = entity:get(Physics.RigidBody)
        if rbCmp then
            local rb = RigidBody.CreateConvexDecompositionFromMesh(mesh)
            if config.isKinematic then rb:setKinematic(true) end
            if config.position then rb:setPos(config.position) end
            if config.scale then rb:setScale(config.scale) end
            if config.rotation then rb:setRot(config.rotation) end
            rbCmp:setRigidBody(rb)
        end
    end
    applyGeneratedShipData(entity, shipType, config, generated, mesh)
    applyFlightProfile(entity, config.flightProfile)
    return entity
end

---@param seed integer
---@param config ShipGenConfig|nil
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:createFighter(seed, config, stats)
    return build(seed, Enums.ShipType.Fighter, config, stats)
end

---@param seed integer
---@param config ShipGenConfig|nil
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:createCapital(seed, config, stats)
    return build(seed, Enums.ShipType.Capital, config, stats)
end

---@param seed integer
---@param config ShipGenConfig|nil
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:createBasic(seed, config, stats)
    return build(seed, Enums.ShipType.Basic, config, stats)
end

---Create a ship using the reusable ship-type registry.
---@param seed integer
---@param shipType ShipType
---@param config table|nil
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:create(seed, shipType, config, stats)
    assert(shipType == Enums.ShipType.Fighter
        or shipType == Enums.ShipType.Capital
        or shipType == Enums.ShipType.Basic,
        "ship generator requires a known Enums.ShipType value")
    if shipType == Enums.ShipType.Fighter then
        return self:createFighter(seed, config, stats)
    elseif shipType == Enums.ShipType.Capital then
        return self:createCapital(seed, config, stats)
    end
    return self:createBasic(seed, config, stats)
end

---Create a ship of random type
---@param seed integer
---@param config table|nil Configuration
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:createRandom(seed, config, stats)
    local rng = RNG.Create(seed)
    local shipType = rng:choose({
        Enums.ShipType.Fighter,
        Enums.ShipType.Capital,
        Enums.ShipType.Basic
    })

    if shipType == Enums.ShipType.Fighter then
        return ShipGenerator:createFighter(seed, config, stats)
    elseif shipType == Enums.ShipType.Capital then
        return ShipGenerator:createCapital(seed, config, stats)
    else
        return ShipGenerator:createBasic(seed, config, stats)
    end
end

return ShipGenerator()
