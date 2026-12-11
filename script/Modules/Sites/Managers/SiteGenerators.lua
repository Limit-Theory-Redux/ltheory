-- What a signal's site holds, by its kind: a generator turns a site's spec into its pieces, from the
-- site's seed alone, so the same site lays out the same way on every visit. Generators are registered
-- by kind, as the hull generators are; a kind without one has no site.
-- Design: doc/script/sites.md

local Items = require("Shared.Registries.Items")

---A site's spec (`SignalComponent.site`): what the spawner reads.
---@class SiteSpec
---@field kind string The signal's kind ("battlefield", "wreckage", "ruins", "cache", "cradle")
---@field seed integer
---@field sizeM number How far its pieces spread from its middle (metres)
---@field age number Years since it was left
---@field sides SiteSide[] Who left it: the first the site's own (its station's builders, a battle's losers)
---@field amount number|nil How much was lost (the history's amount)

---@class SiteSide
---@field style string A `HullStyleDefs` style's name
---@field name string|nil The faction's name
---@field ships string[] The ship kinds it lost (`ShipKindDefs` keys)

---A piece of a site, as the spawner builds it.
---@class SitePieceSpec
---@field what "hulk"|"broken"|"station"|"canister" A ship's whole hull (a wreck's hulk), a ship's
---hull broken up, a station's hull broken up (barely drifted apart: ruins), or a cargo canister
---@field ship string|nil Its ship kind (`ShipKindDefs`), for a hulk or a broken ship
---@field station string|nil Its station kind (`StationEconomyDefs`), for a broken station
---@field radiusM number|nil A station's radius (metres)
---@field style string The hull style it was built in
---@field seed integer Its hull's design
---@field name string
---@field at number[] Its place from the site's middle {x, y, z} (metres)
---@field turn number[] Its turn {yaw, pitch, roll} (radians)
---@field share number|nil A broken hull's share of its pieces still there (0..1)
---@field spread number|nil How far a broken hull's pieces drifted apart, against a fresh break (1)
---@field scrap number|nil Units of scrap in it (its kind's when nil)
---@field cargo { item: integer, units: integer }[] What it holds, in a set order (its state keeps the units
---left in this order)

---@class SiteGenerators
local SiteGenerators = { kinds = {} }

---Registers the generator of a kind of site.
---@param kind string
---@param generate fun(spec: SiteSpec, rng: RNG): SitePieceSpec[]
function SiteGenerators.register(kind, generate)
    SiteGenerators.kinds[kind] = generate
end

---Whether a kind of signal has a site.
---@param kind string
---@return boolean
function SiteGenerators.has(kind)
    return SiteGenerators.kinds[kind] ~= nil
end

---A site's pieces, from its spec alone.
---@param spec SiteSpec
---@return SitePieceSpec[]
function SiteGenerators.generate(spec)
    local generate = SiteGenerators.kinds[spec.kind]
    if not generate then return {} end
    return generate(spec, RNG.Create(spec.seed))
end

-- Helpers -------------------------------------------------------------------------------------------

---How weathered a site of `age` years is, 0 (fresh) to 1 (as old as sites get): the older, the fewer
---and the more drifted its pieces.
local function weathering(age)
    return math.min(1, (age or 0) / 400)
end

---A place within `r` metres of (cx, cy, cz), flattened toward the plane by `flat` (0..1).
local function scatter(rng, r, cx, cy, cz, flat)
    local d = rng:getDir3()
    local s = r * rng:getUniform() ^ 0.5
    return { (cx or 0) + d.x * s, (cy or 0) + d.y * s * (1 - (flat or 0.6)), (cz or 0) + d.z * s }
end

local function turn(rng)
    return { rng:getUniformRange(0, 2 * math.pi), rng:getUniformRange(-0.6, 0.6), rng:getUniformRange(-math.pi, math.pi) }
end

-- Goods a cache or a hold may still have: `group`'s `key` (`Items`), and how many units at most.
local GOODS = {
    { group = "Equipment", key = "ShipComputer", most = 2 },
    { group = "Equipment", key = "ShipSensor", most = 2 },
    { group = "RefinedMaterials", key = "Steel", most = 40 },
    { group = "Miscellaneous", key = "EnergyCell", most = 60 },
    { group = "Miscellaneous", key = "RadioactiveIsotopes", most = 12 },
}

---`count` kinds of goods, in a set order.
local function goods(rng, count, plenty)
    local list, taken = {}, {}
    for _ = 1, count do
        local g = GOODS[rng:getInt(1, #GOODS)]
        local group = Items[g.group]
        local item = group and group[g.key]
        if item and not taken[item.id] then
            taken[item.id] = true
            list[#list + 1] = { item = item.id, units = math.max(1, math.floor(g.most * plenty * rng:getUniformRange(0.4, 1))) }
        end
    end
    return list
end

---A ship of `side` lost at `at`: a hulk, or its hull broken up (`breakShare` the chance), weathered by `w`.
local function lostShip(rng, side, ship, at, w, breakShare, name)
    local broken = rng:getUniform() < breakShare
    return {
        what = broken and "broken" or "hulk", ship = ship, style = side.style, seed = rng:get31(),
        name = name or string.format("%s %s", side.name or "a lost", ship:lower()),
        at = at, turn = turn(rng),
        share = broken and math.max(0.25, 1 - w * rng:getUniformRange(0.3, 0.7)) or nil,
        spread = broken and (1 + w * 2) or nil,
        cargo = rng:getUniform() < 0.3 * (1 - w) and goods(rng, 1, 0.5) or {},
    }
end

---A station of `side`'s broken up at the site's middle: its builders' kind, sized from its kind.
local function brokenStation(rng, side, spec, share, spread, name)
    local kinds = { "Outpost", "Refinery", "Foundry", "Colony" }
    local radii = { Outpost = { 400, 700 }, Refinery = { 600, 900 }, Foundry = { 600, 900 }, Colony = { 700, 1000 } }
    local kind = kinds[rng:getInt(1, #kinds)]
    local r = radii[kind]
    return {
        what = "station", station = kind, radiusM = rng:getUniformRange(r[1], r[2]), style = side.style, seed = rng:get31(),
        name = name, at = { 0, 0, 0 }, turn = turn(rng), share = share, spread = spread,
        scrap = 300, cargo = goods(rng, 2, 1 - weathering(spec.age) * 0.7),
    }
end

-- Kinds ---------------------------------------------------------------------------------------------

-- Both sides' losses spread over the fight's area: each side's line, wrecks scattered between them,
-- fighters most, a few heavier hulls.
SiteGenerators.register("battlefield", function(spec, rng)
    local w = weathering(spec.age)
    local pieces = {}
    local losses = math.min(18, math.max(6, math.floor(6 + 4 * (spec.amount or 1) * (1 - w * 0.5))))
    for s, side in ipairs(spec.sides) do
        -- Each side's line, a third of the way out from the middle, facing the other's.
        local lx = (s == 1 and -1 or 1) * spec.sizeM * 0.3
        local n = s == 1 and math.ceil(losses * 0.6) or math.floor(losses * 0.4)
        for i = 1, n do
            local ships = side.ships
            local ship = ships[(i - 1) % #ships + 1]
            local at = scatter(rng, spec.sizeM * 0.45, lx, 0, 0, 0.7)
            pieces[#pieces + 1] = lostShip(rng, side, ship, at, w, 0.5 + w * 0.3)
        end
    end
    return pieces
end)

-- A station wrecked in a war: broken up and scattered, most of it gone, its defenders' and attackers'
-- ships round it.
SiteGenerators.register("wreckage", function(spec, rng)
    local w = weathering(spec.age)
    local own = spec.sides[1]
    local pieces = { brokenStation(rng, own, spec, rng:getUniformRange(0.35, 0.55) * (1 - w * 0.3), 1.2 + w,
        string.format("%s station", own.name or "a lost")) }
    for s, side in ipairs(spec.sides) do
        for _ = 1, rng:getInt(1, s == 1 and 3 or 2) do
            local ship = side.ships[rng:getInt(1, #side.ships)]
            pieces[#pieces + 1] = lostShip(rng, side, ship, scatter(rng, spec.sizeM * 0.8, 0, 0, 0, 0.6), w, 0.7)
        end
    end
    return pieces
end)

-- A station left behind: whole in its shape but dark, its pieces barely drifted apart and some of them
-- gone; a hauler or two left at it.
SiteGenerators.register("ruins", function(spec, rng)
    local w = weathering(spec.age)
    local own = spec.sides[1]
    local pieces = { brokenStation(rng, own, spec, rng:getUniformRange(0.72, 0.88) * (1 - w * 0.15), 0.02 + 0.04 * w,
        string.format("%s station", own.name or "a lost")) }
    for _ = 1, rng:getInt(0, 2) do
        pieces[#pieces + 1] = lostShip(rng, own, "Hauler", scatter(rng, spec.sizeM * 0.6, 0, 0, 0, 0.8), w, 0.3)
    end
    return pieces
end)

-- Where a faction first rose: a small station left, as ruins are.
SiteGenerators.register("cradle", SiteGenerators.kinds.ruins)

-- Sealed canisters hidden in the debris of a broken hauler.
SiteGenerators.register("cache", function(spec, rng)
    local own = spec.sides[1]
    local pieces = { lostShip(rng, own, "Hauler", { 0, 0, 0 }, 0.5, 1, "a gutted hauler") }
    pieces[1].share, pieces[1].spread = 0.6, 1.5
    for i = 1, rng:getInt(2, 4) do
        pieces[#pieces + 1] = {
            what = "canister", style = own.style, seed = rng:get31(), name = "Sealed cache",
            at = scatter(rng, spec.sizeM * 0.5, 0, 0, 0, 0.5), turn = turn(rng),
            cargo = goods(rng, i == 1 and 2 or 1, 1),
        }
    end
    return pieces
end)

return SiteGenerators
