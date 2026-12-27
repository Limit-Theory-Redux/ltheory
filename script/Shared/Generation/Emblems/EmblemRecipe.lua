local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local Colors = require("Shared.Generation.Emblems.EmblemColors")
local Shapes = require("Shared.Generation.Emblems.EmblemShapes")
local Signs = require("Shared.Generation.Emblems.EmblemSigns")
local floor, max, min, sqrt = math.floor, math.max, math.min, math.sqrt

-- Design: doc/script/emblems.md

---An emblem as numbers: what a faction's seed draws from its rules (`Rulesets.Factions.Emblems`) and its facts
---(`EmblemFacts`), which signs it must not make, and how alike two emblems are. The same facts give the same recipe,
---on every machine.
---@class EmblemRecipes
local Recipes = {}

---@class EmblemRecipe
---@field seed integer
---@field sign string the way its main sign is built (`EmblemSigns`)
---@field main table<string, any> that sign's numbers
---@field hand EmblemHand
---@field outline table
---@field layout string
---@field field string
---@field piece EmblemPiece the second shape
---@field ground table
---@field cut table
---@field around table
---@field scheme string[] the shades of the field, the sign and the rest
---@field hue number
---@field other number the second hue
---@field rim integer the lines in its rim
---@field pirate table|nil how a pirate's plate is torn
---@field sundered boolean|nil its sign is cut in two: they broke away from whose it was
---@field border number|nil the hue of a border of its own: a loyal branch
---@field generation integer how many times its sign was handed down

local M = 2147483647 -- 2^31 - 1

---A step that mixes: exact in doubles (under 2^53), and not linear, or two streams of one seed would only be shifted
---against each other.
local function mix(x) return (x * (x % 65521 + 17) + 104729) % M end

---A stream of numbers from a seed and a name (Lehmer's generator, exact in doubles, as `CivModel:draw`). Every rule
---draws from its own, so a rule added or changed leaves what the others give.
---@class EmblemStream
local Stream = {}
Stream.__index = Stream

---@param seed integer
---@param name string
---@return EmblemStream
local function stream(seed, name)
    local x = mix(seed % M)
    for i = 1, #name do x = mix((x + name:byte(i) * 7919) % M) end
    x = mix(mix(x))
    return setmetatable({ x = x == 0 and 1 or x }, Stream)
end
Recipes.stream = stream

function Stream:getUniform()
    self.x = self.x * 48271 % M
    return self.x / M
end

function Stream:getUniformRange(lower, upper) return lower + (upper - lower) * self:getUniform() end

function Stream:getInt(lower, upper) return lower + floor(self:getUniform() * (upper - lower + 1)) end

---What the rules may depend on (`RuleEvaluator`).
local Context = {}
Context.__index = Context
function Context:get(key) return self[key] end

---@param rule table
---@return boolean
local function isRule(rule) return rawget(rule, "type") ~= nil end

---What `spec` gives: a rule's draw, a list's (`many` draws of `of`), or a table of each of its parts'. A number between
---two others is kept in steps of 1/64, so that no rounding of a machine's own gets into it.
---@param spec any
---@param seed integer
---@param name string
---@param context table
---@return any
local function draw(spec, seed, name, context)
    if type(spec) ~= "table" then return spec end
    if isRule(spec) then
        local given = RuleEvaluator.evaluate(stream(seed, name), spec, context, name)
        if spec.type == Enums.Gen.Rule.Range then return floor(given * 64 + 0.5) / 64 end
        -- A rule can give another, or a table of them.
        return type(given) == "table" and draw(given, seed, name .. ".", context) or given
    end
    local out = {}
    if spec.of then
        for i = 1, draw(spec.many, seed, name .. "#", context) do
            out[i] = draw(spec.of, seed, name .. i, context)
        end
        return out
    end
    for key, part in pairs(spec) do out[key] = draw(part, seed, name .. "." .. key, context) end
    return out
end
Recipes.draw = draw

local function shades(scheme)
    local list = {}
    for name in scheme:gmatch("%a+") do list[#list + 1] = name end
    return list
end

---The recipe the faction's seed gives at its `try`th draw.
---@param rules table
---@param facts EmblemFacts
---@param try integer 0 at first
---@return EmblemRecipe
local function recipe(rules, facts, try)
    local seed = facts.seed + try * 7919
    local context = setmetatable({ kind = facts.kind, voice = facts.voice, star = facts.star,
        habitability = facts.livable, living = facts.living }, Context)
    local pirate = facts.kind == "Marauders"
    local hand = draw(rules.hand, facts.people, "hand", context)
    if pirate then hand = { fold = 7, tip = "pointed", weight = 1.35 } end
    -- After many draws the ring itself is what a rule forbids: one part more.
    hand.fold = hand.fold + floor(try / 12)
    context.calling = rules.living.types[facts.kind] and facts.kind or "Other"
    context.living = context.living or draw(rules.living, facts.seed, "living", context)
    context.world = facts.world or draw(rules.world, facts.seed, "world", context)
    local theme = draw(rules.theme, seed, "theme", context)
    local sign = draw(rules.sign[theme], seed, "sign", context)
    if sign == "home" then sign = draw(rules.sign.home, seed, "home", context) end
    local layout = draw(rules.layout, seed, "layout", context)
    context.layout = layout
    local q = {
        seed = facts.seed, generation = 0, hand = hand, theme = theme, sign = sign, layout = layout,
        main = draw(rules.signs[sign], seed, sign, context), outline = draw(rules.outline, seed, "outline", context),
        field = draw(rules.field, seed, "field", context), piece = draw(rules.piece, seed, "piece", context),
        ground = draw(rules.groundForm, seed, "ground", context), cut = draw(rules.cut, seed, "cut", context),
        around = draw(rules.around, seed, "around", context), scheme = shades(draw(rules.scheme, seed, "scheme",
            context)),
        hue = facts.hue, other = facts.hue + draw(rules.otherHue, seed, "otherHue", context),
    }
    for key, value in pairs(draw(rules.pieceForm, seed, "pieceForm", context)) do q.piece[key] = value end
    q.ground.kind = draw(rules.ground, seed, "groundKind", context)
    q.around.many = hand.fold * (q.around.twice and hand.fold < 8 and 2 or 1)
    if pirate then
        q.pirate = draw(rules.pirates, seed, "pirates", context)
        q.layout, q.hue = "pirate", q.pirate.hue
        q.other, q.scheme = q.hue + 0.1, shades(q.pirate.scheme)
    end
    -- A dark field always has a rim, to stand out on the dark map.
    local dark = q.scheme[1] == "deep" or q.scheme[1] == "ink"
    q.rim = facts.age > rules.rim.two.value and 2 or (facts.age > rules.rim.one.value or dark) and 1 or 0
    return q
end

local function one(name, ...)
    for i = 1, select("#", ...) do if select(i, ...) == name then return true end end
    return false
end

---Why an emblem must not be: it would read as a symbol of the real world, or not at all. Nil for a good one.
---@param q EmblemRecipe
---@return string|nil
function Recipes.forbidden(q)
    local broken = q.sundered or q.pirate and q.pirate.mark == "broken"
    if broken and (q.sign == "giant" or q.sign == "sun" and q.main.eye == "bands") then return "a letter S" end
    if q.pirate then return nil end
    local hue, n = q.hue % 1, q.hand.fold
    local red, blue, gold = hue < 0.11 or hue > 0.97, hue > 0.6 and hue < 0.8, hue > 0.14 and hue < 0.32
    local field, sign, rest = q.scheme[1], q.scheme[2], q.scheme[3]
    if n < 6 then return "a cross or three arms" end
    if q.layout == "crown" and q.around.many == 6 and q.piece.tip == "pointed" then return "six-pointed star" end
    if q.sign == "sun" then
        if n == 6 and q.hand.tip == "pointed" then return "six-pointed star" end
        if (n == 8 or n == 12 or n == 16) and (blue and sign == "pale" and field ~= "pale" or gold and sign == "vivid"
            or red and (field == "pale" or one("pale", sign, rest) or one("other", sign, rest))) then
            return "a real state's sun"
        end
    end
    if red and field == "pale" and sign == "vivid" and one(q.sign, "giant", "sun") then return "a red disc on white" end
    if red and field == "vivid" and sign == "pale" and one(rest, "deep", "ink") then return "red, white and black" end
    local dark = one(sign, "deep", "ink")
    if q.sign == "wings" and dark and (red or gold) then return "a dark state eagle" end
    if q.sign == "wings" and hue > 0.24 and hue < 0.48 and q.main.many < 5 then return "a hemp leaf" end
    if q.sign == "bloom" and q.main.many == 5 and red and not dark then return "a white blossom on red" end
    local c = Colors.shades(q.hue, q.other)
    if Colors.contrast(c[field], c[sign]) < 2.2 then return "too little contrast" end
    return nil
end

-- The main sign ---------------------------------------------------------------

-- What stands in the middle and fills it as it is built; the others are measured (`fit`).
local CENTRED = { sun = true, redDwarf = true, giant = true, binary = true, neutron = true, blackHole = true,
    gasGiant = true, belt = true, moon = true, haze = true }

---Where a sign's middle is and how much it must grow to fill its room, measured on a grid, in steps of 1/64.
---@param q EmblemRecipe
---@return { x: number, y: number, size: number }
local function fit(q)
    local f = Signs[q.sign](q.main, q.hand)
    local xs, ys, n, x0, x1, y0, y1 = {}, {}, 0, 9, -9, 9, -9
    for j = 0, 47 do
        for i = 0, 47 do
            local x, y = (i - 23.5) * 0.046, (j - 23.5) * 0.046
            if f(x, y) < 0 then
                n = n + 1
                xs[n], ys[n] = x, y
                x0, x1, y0, y1 = min(x0, x), max(x1, x), min(y0, y), max(y1, y)
            end
        end
    end
    local x, y, r = (x0 + x1) / 2, (y0 + y1) / 2, 0.1
    for i = 1, n do r = max(r, sqrt((xs[i] - x) ^ 2 + (ys[i] - y) ^ 2)) end
    local function step(v) return floor(v * 64 + 0.5) / 64 end
    return { x = step(x), y = step(y), size = step(min(1.6, 0.92 / (r + 0.02))) }
end

---An emblem's main sign, filling a circle of about 0.92.
---@param q EmblemRecipe
---@param weight number|nil how heavy its lines are; nil: as its people draw
---@return EmblemShape
function Recipes.sign(q, weight)
    if not CENTRED[q.sign] and not q.fit then q.fit = fit(q) end
    local hand = weight and { fold = q.hand.fold, tip = q.hand.tip, weight = weight } or q.hand
    local f, k = Signs[q.sign](q.main, hand), q.fit
    return k and Shapes.move(f, -k.x * k.size, -k.y * k.size, k.size) or f
end

---Whether its sign leaves the ring round it less room (one of a ring shape of its own does not).
---@param q EmblemRecipe
---@return boolean
function Recipes.measured(q) return not CENTRED[q.sign] end

-- Alike or not ------------------------------------------------------------------

-- Two emblems are alike when their signs nearly cover each other and their colours are close too. `unlike` is 1 at the
-- limit; a new one is drawn again until it is this far from every older one.
local APART, SIGN, TINT = 1.1, 0.35, 0.13
local GRID = 24

---@class EmblemLook
---@field recipe EmblemRecipe
---@field field number[]
---@field main number[]
---@field points number[]|nil how much of each of 24 x 24 points the sign covers, made when it is needed

---@param q EmblemRecipe
---@return EmblemLook
function Recipes.look(q)
    local c = Colors.shades(q.hue, q.other)
    local function seen(v) return { v[1] ^ (1 / 3), v[2] ^ (1 / 3), v[3] ^ (1 / 3) } end
    return { recipe = q, field = seen(c[q.scheme[1]]), main = seen(c[q.scheme[2]]) }
end

local function points(look)
    if look.points then return look.points end
    local f, list = Recipes.sign(look.recipe, 1.1), {}
    for i = 0, GRID * GRID - 1 do
        local x, y = (i % GRID - 11.5) * 0.084, (11.5 - floor(i / GRID)) * 0.084
        list[i + 1] = max(0, min(1, 0.5 - f(x, y) / 0.084))
    end
    look.points = list
    return list
end

local function far(a, b) return sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2) end

---How unlike two emblems are: under 1 a player would take one for the other.
---@param a EmblemLook
---@param b EmblemLook
---@return number
function Recipes.unlike(a, b)
    local tint = (far(a.field, b.field) + far(a.main, b.main)) / 2 / TINT
    -- Colours this far apart settle it, without a look at the signs.
    if tint >= APART then return tint end
    local p, q, shared, either = points(a), points(b), 0, 0
    for i = 1, GRID * GRID do shared, either = shared + min(p[i], q[i]), either + max(p[i], q[i]) end
    return max(tint, (1 - shared / either) / SIGN)
end

---How unlike `look` is to the nearest of the others.
---@param look EmblemLook
---@param others EmblemLook[]
---@return number
function Recipes.nearest(look, others)
    local near = 99
    for i = 1, #others do near = min(near, Recipes.unlike(look, others[i])) end
    return near
end

-- A faction's emblem --------------------------------------------------------------

---Its parent's sign, as a realm keeps it that came out of another: cut in two, in a colour and an outline of its own,
---when it broke away; whole, in a border of its own, when it stayed loyal; torn when it turned to piracy. Nil when that
---makes no good emblem.
---@param parent EmblemRecipe
---@param own EmblemRecipe
---@param broke boolean
---@return EmblemRecipe|nil
local function handedDown(parent, own, broke)
    local q = {}
    for key, value in pairs(own) do q[key] = value end
    q.sign, q.main, q.fit, q.hand = parent.sign, parent.main, parent.fit, parent.hand
    q.generation = parent.generation + 1
    if own.pirate then return not Recipes.forbidden(q) and q or nil end
    if broke then
        q.sundered, q.other, q.scheme = true, parent.hue, { "deep", "pale", "other" }
        q.layout, q.field, q.rim = "crown", "plain", 1
        q.around = { many = max(own.around.many, 8), at = own.around.at, size = own.around.size }
        return not Recipes.forbidden(q) and q or nil
    end
    q.hue, q.other, q.outline, q.piece, q.ground = parent.hue, parent.other, parent.outline, parent.piece, parent.ground
    q.sundered, q.layout, q.field, q.rim, q.border = parent.sundered, "alone", "plain", 0, own.hue
    for _, scheme in ipairs({ "vivid,pale,deep", "vivid,deep,pale", "deep,pale,vivid", "pale,deep,vivid" }) do
        q.scheme = shades(scheme)
        if scheme ~= table.concat(parent.scheme, ",") and not Recipes.forbidden(q) then return q end
    end
    return nil
end

---The emblem of a faction: the first draw of its seed that no rule forbids and that is not too like one that was there
---before.
---@param rules table `Rulesets.Factions.Emblems`
---@param facts EmblemFacts
---@param others EmblemLook[] those of the factions founded before it; its own is added
---@param parent EmblemRecipe|nil the emblem of the realm it came out of
---@param tally table<string, integer>|nil counts why a draw was thrown away
---@return EmblemRecipe
function Recipes.of(rules, facts, others, parent, tally)
    local best, most, bestLook
    local function thrown(why) if tally then tally[why] = (tally[why] or 0) + 1 end end
    local function weigh(q)
        local look = Recipes.look(q)
        local near = Recipes.nearest(look, others)
        if not best or near > most then best, most, bestLook = q, near, look end
        return near >= APART
    end
    -- A sign is handed down once: a branch of a branch has its own.
    if parent and parent.generation == 0 then
        local rule = facts.broke and rules.keeps.broke or rules.keeps.loyal
        if draw(rule, facts.seed, "keeps", {}) then
            local q = handedDown(parent, recipe(rules, facts, 0), facts.broke)
            if q and weigh(q) then
                others[#others + 1] = bestLook
                return q
            end
            best = nil
        end
    end
    for try = 0, 59 do
        local q = recipe(rules, facts, try)
        local why = Recipes.forbidden(q)
        if why then
            thrown(why)
        else
            if weigh(q) or try > 24 then break end
            thrown("too like another")
        end
    end
    assert(best, "EmblemRecipe: no emblem for a faction")
    others[#others + 1] = bestLook
    return best
end

return Recipes
