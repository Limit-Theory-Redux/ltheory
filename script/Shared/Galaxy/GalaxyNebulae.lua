local NameCulture = require("Shared.History.NameCulture")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

-- A galaxy's nebulae: clouds as wide as a few links, real places in the galaxy's data. Each is a few round blobs
-- about its middle, of a kind, with a name and a seed. A way through one is hard (`share`, `Shared/History/Ways`).
-- They lie mostly in the gaps between clusters, and never on the system a game starts in.
--
-- Rules: the galaxy ruleset's `nebulae`. Design: doc/script/galaxy.md ("Nebulae")

---@class GalaxyNebula
---@field id integer
---@field name string
---@field kind string "emission" (glows), "reflection" (blue, lit by young stars) or "dark" (hides what is behind it)
---@field x number Its middle, light years
---@field y number
---@field z number
---@field radius number Light years: every blob lies within it
---@field seed integer
---@field blobs { x: number, y: number, z: number, r: number }[] From its middle, light years

local GalaxyNebulae = {}

local ruleValue = RuleEvaluator.evaluateOr

-- What a nebula's name ends in, by its kind.
local TITLES = {
    emission = { "Nebula", "Lantern", "Veil" },
    reflection = { "Nebula", "Mist", "Mirror" },
    dark = { "Shroud", "Rift", "Deep" },
}
-- How often a place is drawn for one before it is left out.
local TRIES = 24
-- Two of them keep this share of their radii added apart.
local APART = 0.8
-- The points a way is sampled at.
local SAMPLES = 16

---The blobs of a nebula of `radius`: the first round its middle, the others about it, all inside the radius.
local function blobsOf(rng, radius, count, flat)
    local blobs = { { x = 0, y = 0, z = 0, r = radius * 0.62 } }
    local turn = rng:getUniform() * 2 * math.pi
    for i = 2, count do
        local a = turn + (i - 2) / (count - 1) * 2 * math.pi + rng:getUniformRange(-0.4, 0.4)
        local r = radius * rng:getUniformRange(0.3, 0.45)
        local out = radius - r
        blobs[i] = { x = math.cos(a) * out, y = math.sin(a) * out,
            z = flat and 0 or rng:getUniformRange(-0.3, 0.3) * out, r = r }
    end
    return blobs
end

---Places the galaxy's nebulae.
---@param graph GalaxyGraph
---@param rules table|nil The ruleset's `galaxy.nebulae`; nil for none
---@param rng RNG
---@param context GenerationContext
function GalaxyNebulae.build(graph, rules, rng, context)
    graph.nebulae = {}
    local n = #graph.systems
    if not rules or n < 8 or #graph.links == 0 then return end
    local median = graph.medianLink > 0 and graph.medianLink or 1
    local per100 = ruleValue(rng, rules.per100, context, "galaxy.nebulae.per100", 0)
    local count = math.floor(per100 * n / 100 + rng:getUniform())
    -- The ways a nebula can lie across: those between clusters, and all.
    local gaps, all = {}, {}
    for _, link in ipairs(graph.links) do
        if link.kind ~= "stable" then
            all[#all + 1] = link
            if graph.systems[link.a].cluster ~= graph.systems[link.b].cluster then gaps[#gaps + 1] = link end
        end
    end
    local culture = NameCulture(rng)
    local start = graph.systems[graph.start]
    for _ = 1, count do
        for _ = 1, TRIES do
            local width = ruleValue(rng, rules.width, context, "galaxy.nebulae.width", 2)
            local inGap = rng:getUniform() < ruleValue(rng, rules.inGap, context, "galaxy.nebulae.inGap", 1)
            local ways = inGap and #gaps > 0 and gaps or all
            local link = ways[rng:getInt(1, #ways)]
            local a, b = graph.systems[link.a], graph.systems[link.b]
            local t = rng:getUniformRange(0.35, 0.65)
            local radius = width * 0.5 * median
            local x, y, z = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t
            local clear = math.sqrt((x - start.x) ^ 2 + (y - start.y) ^ 2 + (z - start.z) ^ 2)
                >= radius + (rules.startClear or 0) * median
            for _, other in ipairs(graph.nebulae) do
                local d = math.sqrt((x - other.x) ^ 2 + (y - other.y) ^ 2 + (z - other.z) ^ 2)
                clear = clear and d >= APART * (radius + other.radius)
            end
            if clear then
                local kind = ruleValue(rng, rules.kind, context, "galaxy.nebulae.kind", "emission")
                local titles = TITLES[kind] or TITLES.emission
                local blobs = ruleValue(rng, rules.blobs, context, "galaxy.nebulae.blobs", 4)
                graph.nebulae[#graph.nebulae + 1] = {
                    id = #graph.nebulae + 1, kind = kind, x = x, y = y, z = z, radius = radius, seed = rng:get31(),
                    name = "The " .. culture:placeName(rng) .. " " .. titles[rng:getInt(1, #titles)],
                    blobs = blobsOf(rng, radius, blobs, graph.dims ~= 3),
                }
                break
            end
        end
    end
end

---The nebula a point of the galaxy lies in, or nil.
---@param graph GalaxyGraph
---@param x number Light years
---@param y number
---@param z number|nil
---@return GalaxyNebula|nil
function GalaxyNebulae.at(graph, x, y, z)
    z = z or 0
    for _, nebula in ipairs(graph.nebulae or {}) do
        local dx, dy, dz = x - nebula.x, y - nebula.y, z - nebula.z
        if dx * dx + dy * dy + dz * dz <= nebula.radius * nebula.radius then
            for _, b in ipairs(nebula.blobs) do
                if (dx - b.x) ^ 2 + (dy - b.y) ^ 2 + (dz - b.z) ^ 2 <= b.r * b.r then return nebula end
            end
        end
    end
    return nil
end

---The share of the way between two systems that lies inside nebulae, and one of those.
---@param graph GalaxyGraph
---@param a integer
---@param b integer
---@return number share 0..1
---@return GalaxyNebula|nil nebula
function GalaxyNebulae.share(graph, a, b)
    if #(graph.nebulae or {}) == 0 then return 0, nil end
    local p, q = graph.systems[a], graph.systems[b]
    local inside, first = 0, nil
    for i = 0, SAMPLES - 1 do
        local t = (i + 0.5) / SAMPLES
        local nebula = GalaxyNebulae.at(graph, p.x + (q.x - p.x) * t, p.y + (q.y - p.y) * t, p.z + (q.z - p.z) * t)
        if nebula then inside, first = inside + 1, first or nebula end
    end
    return inside / SAMPLES, first
end

return GalaxyNebulae
