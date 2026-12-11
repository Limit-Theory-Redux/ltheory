---The hull material of a generated design (`Materials.ShipHull`): its generation's `material`
---colours and the features its seed rolls from the generation's `features` rules (a ship-generation
---ruleset's, `Config/Gen/ShipRulesets`). Ships and stations share it, so a faction's hulls match.
local Materials     = require("Shared.Registries.Materials")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

local HullMaterials = {}

-- The albedo each hull mesh was scaled by (`scaleAlbedo`), for the fittings on it to match. Weak: a
-- mesh that is gone takes its entry with it.
local albedos = setmetatable({}, { __mode = "k" })

---A string of what a value holds, the same for equal content (keys sorted, numbers to 6 digits).
---@param value any
---@return string
---Scales a hull mesh's albedo by `factor` where the metal shader reads it: its occlusion, the first
---texture coordinate (`uvx`). Vertex by vertex through `Mesh:getVertex`, not `lockVertexData`: a
---Lua callback run from C can crash LuaJIT when the call into C was made from compiled code.
---@param mesh Mesh
---@param factor number
function HullMaterials.scaleAlbedo(mesh, factor)
    for i = 0, mesh:getVertexCount() - 1 do
        local vertex = mesh:getVertex(i)
        vertex.uvx = vertex.uvx * factor
    end
    albedos[mesh] = (albedos[mesh] or 1) * factor
end

---The albedo `mesh` was scaled by (`scaleAlbedo`): 1 when never.
---@param mesh Mesh
---@return number
function HullMaterials.albedoOf(mesh)
    return albedos[mesh] or 1
end

function HullMaterials.signature(value)
    local kind = type(value)
    if kind == "number" then return string.format("%.6g", value) end
    if kind ~= "table" then return tostring(value) end
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for i, key in ipairs(keys) do parts[i] = tostring(key) .. "=" .. HullMaterials.signature(value[key]) end
    return "{" .. table.concat(parts, ",") .. "}"
end

-- The hull materials made so far, by design (weak: a material goes with its last ship).
local hullMaterials = setmetatable({}, { __mode = "v" })

---The features of a design, rolled from its generation's `features` rules (a ship-generation
---ruleset's, `Config.Gen.ShipRulesets`) with its seed: the same design always gets the same.
---@param seed integer
---@param rules table<string, Rule>|nil
---@return table<string, any>
function HullMaterials.featuresOf(seed, rules)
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
---`material` or before the material types exist. The generation's `detailScale` (1 by default)
---draws plates, windows and decks that many times larger; with `station`, windows run in decks along
---the design's axis and its engine-tagged parts glow as lights.
---@param seed integer
---@param generation table|nil
---@return Material|nil
function HullMaterials.of(seed, generation)
    local spec = generation and generation.material
    if not spec or not Materials.ShipHull then return nil end
    local key = HullMaterials.signature(spec) .. "|" .. HullMaterials.signature(generation.features) .. "|" .. tostring(seed)
        .. "|" .. tostring(generation.detailScale or 1) .. "|" .. tostring(generation.station or false)
    local material = hullMaterials[key]
    if material then return material end
    material = Materials.ShipHull:instance()
    local p = material:params()
    for name, v in pairs(spec) do
        local field = p[name]
        field.x, field.y, field.z, field.w = v[1], v[2], v[3], v[4]
    end
    p.panel.w = (seed % 997) * 0.731
    -- A design far larger than a ship (a station) draws its plates, windows and decks larger.
    p.pattern.z = generation.detailScale or 1
    -- A station's windows: decks stacked along its axis; its engine-tagged parts are its lights.
    p.pattern.w = generation.station and 1 or 0
    local features = HullMaterials.featuresOf(seed, generation.features)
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


return HullMaterials
