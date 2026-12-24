-- Grows a hull from a grammar (doc/script/hull-grammars.md): parts from a kit, each built along its own z
-- in a frame, joined at the sites the parts before them offer. A grammar is data (a ruleset's): a part and
-- its settings, and what grows on each of its sites. A site is a point (one part there, facing out), a
-- ring (parts round it at equal turns, facing out from its middle) or a line (parts along it at equal
-- steps, to one side or mirrored to both, leaning toward its end). So symmetry, rhythm and matching sets
-- are rules of the grammar, not luck: every copy on a site is the same part with the same settings, and
-- grows the same, drawn from one stream begun again for each.
-- A setting may be a ruleset rule (`Enums.Gen.Rule`, drawn through `RuleEvaluator` once a site) or a
-- plain value. A site's rule may list several rules (`cycle`), taken in turn round a ring or along a line:
-- spines with arms between spines without.
--
-- A rule may name another (`use`), from the grammar's `rules`, at a scale (`scale`, its lengths' share of
-- the one it grows from) and to a depth (`depth`, how many uses deep it may go): a rule that uses itself
-- grows fractals, a spine branching into smaller spines branching again, like an L-system. Sizes in
-- metres (a cradle's mouth) stay as they are at every depth.
--
-- Clear space is a rule too: a part may reserve boxes (`ctx:reserve`), a docking corridor or a hangar's
-- inside, and nothing grown after it may reach into one. A site's copies that would are all taken back
-- together, so a set stays whole or is gone; a grammar grows what reserves space first.
--
-- A part is a function (`register`) given the context, its settings and the copy's index, building in its
-- frame through the context's builder (`HullBuilder:framed`, set round it), and returning its sites by name:
--   { name = { kind = "point", o = {x, y, z}, z = {x, y, z}, y = {x, y, z} } }  facing z, up y
--   { name = { kind = "ring", o, z, radius } }  parts round z at `radius`, facing out (or leaning to z: a
--                                                fork), up along z
--   { name = { kind = "line", o, z, y, from, to } }  parts along z from `from` to `to`, facing across

local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

---@class HullGrammar
---@overload fun(self: HullGrammar): HullGrammar class internal
---@overload fun(): HullGrammar class external
local HullGrammar = Class("HullGrammar", function(self)
    self.parts = {}
end)

-- What a rule holds that is not a setting of its part.
local RESERVED = { part = true, sites = true, count = true, sides = true, turn = true, lean = true, cycle = true,
    use = true, scale = true, depth = true, rules = true }

local function cross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end

local function unit(a)
    local l = math.max(math.sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3]), 1e-9)
    return { a[1] / l, a[2] / l, a[3] / l }
end

local function mix(a, b, ca, cb)
    return { a[1] * ca + b[1] * cb, a[2] * ca + b[2] * cb, a[3] * ca + b[3] * cb }
end

---A frame at `o` facing `z`, up as near `up` as it can be: {o, x, y, z}.
local function frameOf(o, z, up)
    z = unit(z)
    local x = cross(up, z)
    if x[1] * x[1] + x[2] * x[2] + x[3] * x[3] < 1e-12 then x = cross({ 1, 0, 0 }, z) end
    x = unit(x)
    return { o = o, x = x, y = cross(z, x), z = z }
end
HullGrammar.frameOf = frameOf

---Adds part `name`: `build(ctx, settings, index)` builds it in its frame and returns its sites.
---@param name string
---@param build fun(ctx: table, settings: table, index: integer): table|nil
function HullGrammar:register(name, build)
    self.parts[name] = build
end

---A rule's settings drawn: each a rule drawn on the context's stream or a plain value, in the order of
---their names (a stream draws the same in any run).
local function settingsOf(ctx, rule)
    local names = {}
    for k in pairs(rule) do
        if not RESERVED[k] then names[#names + 1] = k end
    end
    table.sort(names)
    local out = {}
    for _, k in ipairs(names) do
        local v = rule[k]
        if type(v) == "table" and v.type ~= nil then
            out[k] = RuleEvaluator.evaluate(ctx.rng, v, ctx.conditions or {}, k)
        else
            out[k] = v
        end
    end
    return out
end

---The frames a site gives `n` copies: a point one, a ring `n` round it from `turn` leaning `lean`
---(radians) toward its axis (a fork), a line `n` along it on each of `sides` (1, or 2 mirrored) leaning
---`lean` toward its end.
local function framesOf(site, n, sides, turn, lean)
    local frames = {}
    if site.kind == "ring" then
        local up = unit(site.z)
        local x0 = cross(up, math.abs(up[3]) < 0.9 and { 0, 0, 1 } or { 1, 0, 0 })
        x0 = unit(x0)
        local y0 = cross(up, x0)
        for i = 1, n do
            local a = turn + (i - 1) / n * math.pi * 2
            local out = mix(x0, y0, math.cos(a), math.sin(a))
            local o = { site.o[1] + out[1] * site.radius, site.o[2] + out[2] * site.radius,
                site.o[3] + out[3] * site.radius }
            frames[#frames + 1] = frameOf(o, mix(out, up, math.cos(lean), math.sin(lean)), up)
        end
    elseif site.kind == "line" then
        local along, up = unit(site.z), unit(site.y)
        local across = cross(up, along)
        for i = 1, n do
            local t = site.from + (site.to - site.from) * (i - 0.5) / n
            local o = { site.o[1] + along[1] * t, site.o[2] + along[2] * t, site.o[3] + along[3] * t }
            for s = 1, sides do
                local side = s == 1 and across or { -across[1], -across[2], -across[3] }
                local out = mix(side, along, math.cos(lean), math.sin(lean))
                frames[#frames + 1] = frameOf(o, out, up)
            end
        end
    else
        frames[1] = frameOf(site.o, site.z, site.y or { 0, 1, 0 })
    end
    return frames
end

---Reserves a box kept clear of everything grown after it: `box` {o, x, y, z, hx, hy, hz} in the
---current frame (`HullBuilder:framed`), its half sizes along its axes.
local function reserve(ctx, box)
    local builder = ctx.builder
    local w = { o = { builder:toWorld(box.o[1], box.o[2], box.o[3]) }, x = builder:dirToWorld(box.x),
        y = builder:dirToWorld(box.y), z = builder:dirToWorld(box.z), hx = box.hx, hy = box.hy, hz = box.hz }
    ctx.reserved = ctx.reserved or {}
    ctx.reserved[#ctx.reserved + 1] = w
    return w
end
HullGrammar.reserve = reserve

---True when the point x, y, z is inside one of the reserved boxes `first` to `last` (all without them).
local function intrudes(ctx, x, y, z, first, last)
    for i = first or 1, last or #(ctx.reserved or {}) do
        local b = ctx.reserved[i]
        local dx, dy, dz = x - b.o[1], y - b.o[2], z - b.o[3]
        if math.abs(dx * b.x[1] + dy * b.x[2] + dz * b.x[3]) < b.hx
            and math.abs(dx * b.y[1] + dy * b.y[2] + dz * b.y[3]) < b.hy
            and math.abs(dx * b.z[1] + dy * b.z[2] + dz * b.z[3]) < b.hz then
            return true
        end
    end
    return false
end
HullGrammar.intrudes = intrudes

---How much the builder holds, to take back to (`rollBack`).
local function mark(builder)
    return { v = #builder.vertices, t = #builder.tris, p = #builder.ports, s = #builder.sockets,
        x = #builder.exhausts, q = #builder.parts }
end

local function rollBack(builder, m)
    for k, list in pairs({ v = builder.vertices, t = builder.tris, p = builder.ports, s = builder.sockets,
        x = builder.exhausts, q = builder.parts }) do
        for i = #list, m[k] + 1, -1 do list[i] = nil end
    end
end

---A site of the part just built, in the hull's coordinates (the part's frame is the builder's).
local function siteToWorld(builder, site)
    local out = { kind = site.kind, radius = site.radius, from = site.from, to = site.to }
    local o = site.o or { 0, 0, 0 }
    out.o = { builder:toWorld(o[1], o[2], o[3]) }
    out.z = builder:dirToWorld(site.z or { 0, 0, 1 })
    out.y = builder:dirToWorld(site.y or { 0, 1, 0 })
    return out
end

---Grows `rule` in `frame`: its part, then what grows on each of its sites.
---@param ctx table {builder, rng, conditions?} and what the parts share
---@param rule table {part, settings..., sites = { {site, rule}... }}
---@param frame table {o, x, y, z}
---@param index integer|nil which copy on its site
function HullGrammar:grow(ctx, rule, frame, index)
    if rule.use then return self:use(ctx, rule, frame, index) end
    local build = self.parts[rule.part]
    assert(build, "HullGrammar: no part " .. tostring(rule.part))
    local settings = settingsOf(ctx, rule)
    local builder = ctx.builder
    local sites = {}
    builder:framed(frame, function()
        local given = build(ctx, settings, index or 1) or {}
        for name, site in pairs(given) do sites[name] = siteToWorld(builder, site) end
    end)
    for _, child in ipairs(rule.sites or {}) do
        local site = sites[child.site]
        if site then self:growOn(ctx, child.rule, site) end
    end
end

---Grows the rule `rule` names (`use`) from the grammar's `rules`, its lengths scaled by `scale`, unless
---it is already `depth` uses deep (4 without it).
function HullGrammar:use(ctx, rule, frame, index)
    local named = ctx.rules and ctx.rules[rule.use]
    assert(named, "HullGrammar: no rule " .. tostring(rule.use))
    local depth = (ctx.depth or 0) + 1
    if depth > (rule.depth or 4) then return end
    local scale = rule.scale or 1
    if type(scale) == "table" then scale = RuleEvaluator.evaluate(ctx.rng, scale, ctx.conditions or {}, "scale") end
    local unit, before = ctx.unit, ctx.depth
    ctx.unit, ctx.depth = unit * scale, depth
    self:grow(ctx, named, frame, index)
    ctx.unit, ctx.depth = unit, before
end

---Grows copies of `rule` on `site`: their count, sides, turn and lean drawn once, each copy from the same
---stream begun again, so all grow alike; a rule with `cycle` takes its rules in turn.
function HullGrammar:growOn(ctx, rule, site)
    local function draw(v, default)
        if v == nil then return default end
        if type(v) == "table" and v.type ~= nil then
            return RuleEvaluator.evaluate(ctx.rng, v, ctx.conditions or {}, "site")
        end
        return v
    end
    local n = site.kind == "point" and 1 or math.max(1, math.floor(draw(rule.count, 1) + 0.5))
    local sides = draw(rule.sides, 1)
    local turn, lean = draw(rule.turn, 0), draw(rule.lean, 0)
    local rules = rule.cycle or { rule }
    local seeds = {}
    for k = 1, #rules do seeds[k] = ctx.rng:getInt(1, 2 ^ 30) end
    local outer = ctx.rng
    local builder = ctx.builder
    local before, reservedBefore = mark(builder), #(ctx.reserved or {})
    for i, frame in ipairs(framesOf(site, n, sides, turn, lean)) do
        local k = (math.floor((i - 1) / sides) % #rules) + 1
        ctx.rng = RNG.Create(seeds[k])
        self:grow(ctx, rules[k], frame, i)
    end
    ctx.rng = outer
    -- Into space reserved before this set, or space this set reserves over what stood before it: the
    -- whole set is taken back, with what it reserved.
    local vs = builder.vertices
    local reservedNow = #(ctx.reserved or {})
    local clash = false
    for i = before.v + 1, #vs do
        local v = vs[i]
        if intrudes(ctx, v[1], v[2], v[3], 1, reservedBefore) then clash = true break end
    end
    if not clash and reservedNow > reservedBefore then
        for i = 1, before.v do
            local v = vs[i]
            if intrudes(ctx, v[1], v[2], v[3], reservedBefore + 1, reservedNow) then clash = true break end
        end
    end
    if clash then
        rollBack(builder, before)
        for j = #ctx.reserved, reservedBefore + 1, -1 do ctx.reserved[j] = nil end
        ctx.dropped = (ctx.dropped or 0) + 1
        return false
    end
    return true
end

---Grows a whole hull from `grammar`, its root in the hull's own frame. The context gains `reserve`
---(`ctx:reserve(box)`) for its parts.
---@param ctx table
---@param grammar table a rule
function HullGrammar:build(ctx, grammar)
    ctx.reserve = reserve
    ctx.rules = grammar.rules
    self:grow(ctx, grammar, { o = { 0, 0, 0 }, x = { 1, 0, 0 }, y = { 0, 1, 0 }, z = { 0, 0, 1 } }, 1)
end

return HullGrammar()
