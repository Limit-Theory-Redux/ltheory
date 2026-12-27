-- What a signal's site holds, by its kind: a generator turns a site's spec into its pieces, from the
-- site's seed alone, so the same site lays out the same way on every visit. Generators are registered
-- by kind, as the hull generators are; a kind without one has no site. What a site holds (how many
-- of what was lost are left, how broken, what holds still carry) comes from the site ruleset
-- (`Rulesets.Sites.Standard`, drawn by `RuleEvaluator`); a generator lays it out.
-- Design: doc/script/sites.md

local Items = require("Shared.Registries.Items")
local Rulesets = require("Config.Gen.Rulesets")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")

---A site's spec (`SignalComponent.site`): what the spawner reads.
---@class SiteSpec
---@field kind string The signal's kind ("battlefield", "wreckage", "ruins", "cache", "cradle",
---"capital", "fleet", "haven")
---@field seed integer
---@field sizeM number How far its pieces spread from its middle (metres)
---@field age number Years since it was left
---@field sides SiteSide[] Who left it: the first the site's own (its station's builders, a battle's losers)
---@field amount number|nil How much was lost (the history's amount)
---@field hull table|nil What a cache's gutted hauler is made of, over its kind's: `hull`, `share`, `spread`, `loose`
---and `looseSpread`, as a piece has them
---@field legend integer|nil The history's legend it is the place of (`CivLegend.id`)

---@class SiteSide
---@field style string A `HullStyleDefs` style's name
---@field name string|nil The faction's name
---@field ships string[] The ship kinds it lost (`ShipKindDefs` keys)
---@field amount number|nil The ships it lost, when the history knows each side's

---A piece of a site, as the spawner builds it.
---@class SitePieceSpec
---@field what "hulk"|"broken"|"station"|"canister" A ship's whole hull (a wreck's hulk), a ship's
---hull broken up, a station's hull broken up (barely drifted apart: ruins), or a cargo canister
---@field ship string|nil Its ship kind (`ShipKindDefs`), for a hulk or a broken ship
---@field hull string|nil Its hull size (`Enums.ShipHulls`), its kind's when nil
---@field station string|nil Its station kind (`StationEconomyDefs`), for a broken station
---@field radiusM number|nil A station's radius (metres)
---@field style string The hull style it was built in
---@field seed integer Its hull's design
---@field name string
---@field at number[] Its place from the site's middle {x, y, z} (metres)
---@field turn number[] Its turn {yaw, pitch, roll} (radians)
---@field share number|nil A broken hull's share of its pieces still there (0..1)
---@field spread number|nil How far a broken hull's pieces drifted apart, against a fresh break (1)
---@field loose number|nil The share of a broken hull's pieces, its smallest, that drifted off by `looseSpread`
---@field looseSpread number|nil
---@field scrap number|nil Units of scrap in it (its kind's when nil)
---@field cargo { item: integer, units: integer }[] What it holds, in a set order (its state keeps the units
---left in this order)
---@field side integer|nil A battlefield's or a fleet's ship: the side it flew for
---@field nth integer|nil And which of that side's ships it is

---@class SiteGenerators
local SiteGenerators = { kinds = {} }

---Registers the generator of a kind of site.
---@param kind string
---@param generate fun(spec: SiteSpec, rng: RNG, rules: SiteRules): SitePieceSpec[]
function SiteGenerators.register(kind, generate)
    SiteGenerators.kinds[kind] = generate
end

---A site's rules: its kind's (`Rulesets.Sites.Standard.kinds`) and the shared ones, each drawn
---(`draw`) with the site's spec as its context.
---@class SiteRules
---@field kind table<string, Rule> Its kind's rules
---@field shared table The ruleset (`goods`, `holdKept`, `stationRadiusM`)
---@field context GenerationContext `age`, `amount`, `sizeM`; a broken station's `station`
local SiteRules = {}
SiteRules.__index = SiteRules

---Draws its kind's rule `name` (or a shared one with `shared`).
---@param rng RNG
---@param name string
---@param shared boolean|nil
---@return any
function SiteRules:draw(rng, name, shared)
    local rule = (shared and self.shared or self.kind)[name]
    return RuleEvaluator.evaluate(rng, rule, self.context, name)
end

---The rules of `spec`'s site.
---@param spec SiteSpec
---@return SiteRules
function SiteGenerators.rulesOf(spec)
    local ruleset = Rulesets.Sites.Standard
    local context = GenerationContext()
    context:set("age", spec.age or 0)
    context:set("amount", spec.amount or 1)
    context:set("sizeM", spec.sizeM or 0)
    return setmetatable({ kind = ruleset.kinds[spec.kind] or {}, shared = ruleset, context = context }, SiteRules)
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
    return generate(spec, RNG.Create(spec.seed), SiteGenerators.rulesOf(spec))
end

-- Helpers -------------------------------------------------------------------------------------------

---How weathered a site of `age` years is, 0 (fresh) to 1 (as old as sites get): the older, the more
---drifted its pieces.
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

---`count` kinds of goods (the ruleset's `goods`), in a set order; `plenty` scales their units.
---@param rules SiteRules
local function goods(rng, rules, count, plenty)
    local list, taken = {}, {}
    for _ = 1, count do
        local g = rules:draw(rng, "goods", true)
        local group = g and Items[g.group]
        local item = group and group[g.key]
        if item and not taken[item.id] then
            taken[item.id] = true
            list[#list + 1] = { item = item.id, units = math.max(1, math.floor(g.most * plenty * rng:getUniformRange(0.4, 1))) }
        end
    end
    return list
end

---A ship of `side` lost at `at`: a hulk, or its hull broken up (its kind's `broken` rule), weathered by
---`w`, its hold kept as the ruleset's `holdKept` has it.
---@param rules SiteRules
local function lostShip(rng, rules, side, ship, at, w, name)
    local broken = rules:draw(rng, "broken") == true
    return {
        what = broken and "broken" or "hulk", ship = ship, style = side.style, seed = rng:get31(),
        name = name or string.format("%s %s", side.name or "a lost", ship:lower()),
        at = at, turn = turn(rng),
        share = broken and math.max(0.25, 1 - w * rng:getUniformRange(0.3, 0.7)) or nil,
        spread = broken and (1 + w * 2) or nil,
        cargo = rules:draw(rng, "holdKept", true) == true and goods(rng, rules, 1, 0.5) or {},
    }
end

---A station of `side`'s broken up at the site's middle, `spread` as far as a fresh break: its kind's
---`station` (the builders' kind of station, sized by the ruleset's `stationRadiusM`) with its kind's
---`left` share of its pieces.
---@param rules SiteRules
local function brokenStation(rng, rules, side, spec, spread, name)
    local kind = rules:draw(rng, "station")
    rules.context:set("station", kind)
    local r = rules:draw(rng, "stationRadiusM", true)
    return {
        what = "station", station = kind, radiusM = rng:getUniformRange(r[1], r[2]), style = side.style,
        seed = rng:get31(), name = name, at = { 0, 0, 0 }, turn = turn(rng), share = rules:draw(rng, "left"),
        spread = spread, scrap = 300, cargo = goods(rng, rules, 2, 1 - weathering(spec.age) * 0.7),
    }
end

-- Kinds ---------------------------------------------------------------------------------------------

-- Both sides' losses spread over the fight's area: each side's line, wrecks scattered between them.
SiteGenerators.register("battlefield", function(spec, rng, rules)
    local w = weathering(spec.age)
    local pieces = {}
    local losses = math.max(1, math.floor(rules:draw(rng, "losses") * rules:draw(rng, "left") + 0.5))
    local own = math.ceil(losses * rules:draw(rng, "ownShare"))
    local a, b = spec.sides[1].amount, spec.sides[2] and spec.sides[2].amount
    if a and b and a + b > 0 then
        -- As the history has it, with a ship of each side that lost any.
        own = math.floor(losses * a / (a + b) + 0.5)
        own = math.max(a > 0 and 1 or 0, math.min(losses - (b > 0 and losses > 1 and 1 or 0), own))
    end
    for s, side in ipairs(spec.sides) do
        -- Each side's line, a third of the way out from the middle, facing the other's.
        local lx = (s == 1 and -1 or 1) * spec.sizeM * 0.3
        local n = s == 1 and own or (s == 2 and losses - own or 0)
        for i = 1, n do
            local ships = side.ships
            local ship = ships[(i - 1) % #ships + 1]
            local at = scatter(rng, spec.sizeM * 0.45, lx, 0, 0, 0.7)
            local piece = lostShip(rng, rules, side, ship, at, w)
            piece.side, piece.nth = s, i
            pieces[#pieces + 1] = piece
        end
    end
    return pieces
end)

-- A station wrecked in a war: broken up and scattered (by its kind's `spread` where it has one), most of
-- it gone, its defenders' and attackers' ships round it.
local function wreckage(spec, rng, rules)
    local w = weathering(spec.age)
    local own = spec.sides[1]
    local spread = rules.kind.spread and rules:draw(rng, "spread") or 1.2 + w
    local station = brokenStation(rng, rules, own, spec, spread, string.format("%s station", own.name or "a lost"))
    if rules.kind.loose then
        station.loose, station.looseSpread = rules:draw(rng, "loose"), rules:draw(rng, "looseSpread")
    end
    local pieces = { station }
    for s, side in ipairs(spec.sides) do
        for _ = 1, rules:draw(rng, s == 1 and "ownShips" or "otherShips") do
            local ship = side.ships[rng:getInt(1, #side.ships)]
            pieces[#pieces + 1] = lostShip(rng, rules, side, ship, scatter(rng, spec.sizeM * 0.8, 0, 0, 0, 0.6), w)
        end
    end
    return pieces
end
SiteGenerators.register("wreckage", wreckage)
-- A pirates' den that was broken: their station, torn open where it stood, and their ships.
SiteGenerators.register("haven", wreckage)

-- A station left behind: whole in its shape but dark, its pieces barely drifted apart and some of them
-- gone; a hauler or two left at it.
local function ruins(spec, rng, rules)
    local w = weathering(spec.age)
    local own = spec.sides[1]
    local name = string.format("%s station", own.name or "a lost")
    local pieces = { brokenStation(rng, rules, own, spec, 0.02 + 0.04 * w, name) }
    for _ = 1, rules:draw(rng, "haulers") do
        pieces[#pieces + 1] = lostShip(rng, rules, own, "Hauler", scatter(rng, spec.sizeM * 0.6, 0, 0, 0, 0.8), w)
    end
    return pieces
end
SiteGenerators.register("ruins", ruins)
-- Where a faction first rose: a small station left, as ruins are.
SiteGenerators.register("cradle", ruins)
-- A capital lost in a war: its colony, left as ruins are.
SiteGenerators.register("capital", ruins)

-- What was left of a fleet: its ships in a long column, as they flew, drifted out of it with the years.
SiteGenerators.register("fleet", function(spec, rng, rules)
    local w = weathering(spec.age)
    local own = spec.sides[1]
    local ships = math.max(1, math.floor(rules:draw(rng, "ships") * rules:draw(rng, "left") + 0.5))
    local pieces = {}
    for i = 1, ships do
        local along = ((i - 0.5) / ships - 0.5) * 2 * spec.sizeM * 0.8
        local at = scatter(rng, spec.sizeM * (0.08 + 0.12 * w), along, 0, 0, 0.4)
        local piece = lostShip(rng, rules, own, own.ships[(i - 1) % #own.ships + 1], at, w)
        piece.side, piece.nth = 1, i
        pieces[i] = piece
    end
    return pieces
end)

-- Sealed canisters hidden in the debris of a broken hauler.
SiteGenerators.register("cache", function(spec, rng, rules)
    local own, given = spec.sides[1], spec.hull or {}
    local hauler = {
        what = "broken", ship = "Hauler", style = own.style, seed = rng:get31(), name = "a gutted hauler",
        at = { 0, 0, 0 }, turn = turn(rng), hull = given.hull, share = given.share or 0.6,
        spread = given.spread or 1.5, loose = given.loose, looseSpread = given.looseSpread, cargo = {},
    }
    local pieces = { hauler }
    local first = rules:draw(rng, "firstGoods")
    for i = 1, rules:draw(rng, "canisters") do
        pieces[#pieces + 1] = {
            what = "canister", style = own.style, seed = rng:get31(), name = "Sealed cache",
            at = scatter(rng, spec.sizeM * 0.5, 0, 0, 0, 0.5), turn = turn(rng),
            cargo = goods(rng, rules, i == 1 and first or 1, 1),
        }
    end
    return pieces
end)

return SiteGenerators
