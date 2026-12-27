-- New Game's galaxy settings and what they change in a galaxy ruleset: its size, how many links
-- systems have, how clustered it is, how many stable wormholes it has, flat or with height.
-- `GalaxySettings.apply` returns a changed copy; the ruleset itself stays as it is. The defaults are
-- `Config.gen.galaxy`.

local Rule = Enums.Gen.Rule

local GalaxySettings = {}

-- Systems in the galaxy, by size.
GalaxySettings.sizes = {
    { name = "Single", min = 1,   max = 1 },
    { name = "Small",  min = 10,  max = 25 },
    { name = "Normal", min = 80,  max = 120 },
    { name = "Huge",   min = 200, max = 1000 },
}

-- Links: how many links a system wants (weights by count), and the chance a leaf of the tree stays a
-- dead end.
GalaxySettings.connections = {
    { name = "Sparse", degree = { [2] = 0.75, [3] = 0.25 }, keepDeadEnds = 0.75 },
    { name = "Normal", degree = { [2] = 0.5, [3] = 0.5 },   keepDeadEnds = 0.5 },
    { name = "Dense",  degree = { [3] = 0.5, [4] = 0.5 },   keepDeadEnds = 0 },
}

-- Clustering: systems per cluster, and how much more often a clustered shape is drawn.
GalaxySettings.clusterings = {
    { name = "Low",    size = { 18, 28 }, clustered = 0.3 },
    { name = "Normal", size = { 9, 14 },  clustered = 1 },
    { name = "High",   size = { 6, 9 },   clustered = 3 },
}

-- Stable wormholes per 100 systems. `old`: a rate older settings had, not offered any more.
GalaxySettings.wormholes = {
    { name = "None",   per100 = { 0, 0 } },
    { name = "Few",    per100 = { 1.5, 1.5 } },
    { name = "Normal", per100 = { 3, 3 } },
    { name = "Many",   per100 = { 6, 6 } },
    { name = "Rare",   per100 = { 0.3, 1.0 }, old = true },
}

local function byName(list, name)
    for _, entry in ipairs(list) do
        if entry.name == name then return entry end
    end
    return nil
end

---The galaxy's seed from a game's seed (a number or a 64-bit seed): a plain number, the same for
---the same game seed.
---@param seed number|ffi.cdata*
---@return integer
function GalaxySettings.galaxySeed(seed)
    return tonumber(seed % 2147483647ULL)
end

---Brings settings of an older game up to date: what was `wildLinks` is `stableWormholes`, none or at its old rate.
---@param settings table Changed in place
---@return table settings
function GalaxySettings.upToDate(settings)
    if settings.stableWormholes == nil and settings.wildLinks ~= nil then
        settings.stableWormholes = settings.wildLinks and "Rare" or "None"
    end
    settings.wildLinks = nil
    return settings
end

---The default settings (`Config.gen.galaxy`), with the size and the dimensions of a text as "Small,3".
---@param text string|nil
---@return table
function GalaxySettings.fromText(text)
    local settings = {}
    for key, value in pairs(Config.gen.galaxy) do settings[key] = value end
    local size, dimensions = (text or ""):match("^(%a+),?(%d?)$")
    if size then
        assert(byName(GalaxySettings.sizes, size), "GalaxySettings: there is no size '" .. size .. "'")
        settings.size, settings.dimensions = size, tonumber(dimensions) or settings.dimensions
    end
    return settings
end

---Scales a Weighted rule's weights by `factors` (by value).
local function scaleWeights(rule, factors)
    if not rule or rule.type ~= Rule.Weighted then return end
    for _, v in ipairs(rule.values or {}) do
        v.weight = v.weight * (factors[v.value] or 1)
    end
end

---@class GalaxyGenSettings
---@field size string|nil
---@field count integer|nil
---@field connection string|nil
---@field clustering string|nil
---@field stableWormholes string|nil
---@field unstableWormholes boolean|nil Whether wormholes open for a while as the game runs; false leaves them out
---@field dimensions integer|nil

---A copy of the galaxy ruleset with the settings applied (missing ones keep the ruleset's rules).
---@param ruleset Ruleset
---@param settings GalaxyGenSettings
---@return Ruleset
function GalaxySettings.apply(ruleset, settings)
    local out = DeepClone(ruleset)
    local g = out.galaxy
    settings = GalaxySettings.upToDate(DeepClone(settings or {}))
    local size = settings.size and byName(GalaxySettings.sizes, settings.size)
    if settings.count then
        g.count = { type = Rule.Fixed, value = settings.count }
    elseif size then
        g.count = { type = Rule.Count, min = size.min, max = size.max }
    end
    local connection = settings.connection and byName(GalaxySettings.connections, settings.connection)
    if connection then
        g.links = g.links or {}
        local values = {}
        for count = 1, 8 do
            local weight = connection.degree[count]
            if weight then values[#values + 1] = { value = count, weight = weight } end
        end
        g.links.degree = { type = Rule.Weighted, values = values }
        g.links.keepDeadEnds = { type = Rule.Fixed, value = connection.keepDeadEnds }
    end
    local clustering = settings.clustering and byName(GalaxySettings.clusterings, settings.clustering)
    if clustering then
        g.clusters = g.clusters or {}
        g.clusters.size = { type = Rule.Range, min = clustering.size[1], max = clustering.size[2] }
        scaleWeights(g.shape, { [Enums.Gen.GalaxyShapes.Clustered] = clustering.clustered })
    end
    local wormholes = settings.stableWormholes and byName(GalaxySettings.wormholes, settings.stableWormholes)
    if wormholes and g.links then
        g.links.stable = { type = Rule.Range, min = wormholes.per100[1], max = wormholes.per100[2] }
        if wormholes.old then g.links.stableLeast = 0 end
    end
    if settings.dimensions then
        g.dimensions = { type = Rule.Fixed, value = settings.dimensions }
    end
    out.name = ruleset.name
    return out
end

return GalaxySettings
