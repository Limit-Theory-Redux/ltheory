-- New Game's galaxy settings and what they change in a galaxy ruleset: its size, how many links
-- systems have, how clustered it is, wild links, flat or with height. `GalaxySettings.apply` returns a
-- changed copy; the ruleset itself stays as it is. The defaults are `Config.gen.galaxy`.

local Rule = Enums.Gen.Rule

local GalaxySettings = {}

-- Systems in the galaxy, by size.
GalaxySettings.sizes = {
    { name = "Single", min = 1,   max = 1 },
    { name = "Small",  min = 10,  max = 25 },
    { name = "Normal", min = 80,  max = 120 },
    { name = "Huge",   min = 200, max = 1000 },
}

-- Links: how the weights of a system's wanted link counts change, and the chance a leaf stays a dead end.
GalaxySettings.connections = {
    { name = "Sparse", factors = { [2] = 1.8, [3] = 0.7, [4] = 0.3 }, deadEnd = 0.5 },
    { name = "Normal", factors = { [2] = 1, [3] = 1, [4] = 1 },       deadEnd = 0.35 },
    { name = "Dense",  factors = { [2] = 0.5, [3] = 1.2, [4] = 2.5 }, deadEnd = 0.15 },
}

-- Clustering: systems per cluster, and how much more often a clustered shape is drawn.
GalaxySettings.clusterings = {
    { name = "Low",    size = { 18, 28 }, clustered = 0.3 },
    { name = "Normal", size = { 9, 14 },  clustered = 1 },
    { name = "High",   size = { 6, 9 },   clustered = 3 },
}

local function byName(list, name)
    for _, entry in ipairs(list) do
        if entry.name == name then return entry end
    end
    return nil
end

---Scales a Weighted rule's weights (its values' and its condition's) by `factors` (by value).
local function scaleWeights(rule, factors)
    if not rule or rule.type ~= Rule.Weighted then return end
    for _, v in ipairs(rule.values or {}) do
        v.weight = v.weight * (factors[v.value] or 1)
    end
    local condition = rule.condition
    for _, entry in ipairs(condition and condition.ranges or {}) do
        if entry.weights then
            for k, w in pairs(entry.weights) do entry.weights[k] = w * (factors[k] or 1) end
        end
    end
    for _, entry in pairs(condition and condition.types or {}) do
        if entry.weights then
            for k, w in pairs(entry.weights) do entry.weights[k] = w * (factors[k] or 1) end
        end
    end
end

---A copy of the galaxy ruleset with the settings applied (missing ones keep the ruleset's rules).
---@param ruleset Ruleset
---@param settings { size: string|nil, count: integer|nil, connection: string|nil, clustering: string|nil, wildLinks: boolean|nil, dimensions: integer|nil }
---@return Ruleset
function GalaxySettings.apply(ruleset, settings)
    local out = DeepClone(ruleset)
    local g = out.galaxy
    settings = settings or {}
    local size = settings.size and byName(GalaxySettings.sizes, settings.size)
    if settings.count then
        g.count = { type = Rule.Fixed, value = settings.count }
    elseif size then
        g.count = { type = Rule.Count, min = size.min, max = size.max }
    end
    local connection = settings.connection and byName(GalaxySettings.connections, settings.connection)
    if connection then
        g.links = g.links or {}
        scaleWeights(g.links.degree, connection.factors)
        g.links.deadEnd = { type = Rule.Chance, value = connection.deadEnd }
    end
    local clustering = settings.clustering and byName(GalaxySettings.clusterings, settings.clustering)
    if clustering then
        g.clusters = g.clusters or {}
        g.clusters.size = { type = Rule.Range, min = clustering.size[1], max = clustering.size[2] }
        scaleWeights(g.shape, { [Enums.Gen.GalaxyShapes.Clustered] = clustering.clustered })
    end
    if settings.wildLinks == false and g.links then
        g.links.wild = { type = Rule.Fixed, value = 0 }
    end
    if settings.dimensions then
        g.dimensions = { type = Rule.Fixed, value = settings.dimensions }
    end
    out.name = ruleset.name
    return out
end

return GalaxySettings
