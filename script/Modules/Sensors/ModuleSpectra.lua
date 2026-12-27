-- The spectra of modules: what shape of the axis a module gives its power off in
-- (`ModuleSpectrumDefs`). A shape is a hand-made base for its type of equipment,
-- times three layers of detail:
--
-- - its particle's lines, the same in every module that runs on it;
-- - its maker's ripple, the same in every module of the type they make, and
--   moved along the axis by a new revision;
-- - its own ripple, by its serial number.
--
-- It is scaled so that it adds up to 1: how strong a module is goes by the power
-- it draws alone, and never by its detail.

local PlaceholderSpectra = require("Modules.Sensors.PlaceholderSpectra")
local Spectrum = require("Modules.Sensors.Spectrum")
local Defs = require("Shared.Definitions.ModuleSpectrumDefs")

local ModuleSpectra = {}

local BINS = Spectrum.BINS
local KNOTS = 64 -- of a maker's ripple, before it repeats

local rng -- reseeded for each layer

---@param text string
---@return RNG its generator, the same numbers for the same text
local function seeded(text)
    rng = rng or RNG.Create(0)
    rng:reseed(Hash.FNVStr64(text))
    return rng
end

--- What a type of equipment gives off, without any detail: its hum at the low
--- end and its lumps elsewhere.
---@param entry ModuleSpectrumType
---@return number[]
local function baseOf(entry)
    local row, left = Spectrum.new(), 1
    for _, lump in ipairs(entry.lumps) do
        Spectrum.add(row, Spectrum.hump(lump.decade, lump.width), lump.share)
        left = left - lump.share
    end
    Spectrum.add(row, Spectrum.hump(entry.hum, Defs.hum.width, Defs.hum.decade), left)
    return row
end

--- Strengthens the lines of a particle in a row.
---@param row number[]
---@param particle string
local function addLines(row, particle)
    local every, random = Defs.lines.every, seeded("particle/" .. particle)
    for from = 1, BINS, every do
        local bin = from + random:getInt(0, every - 1)
        if bin <= BINS then row[bin] = row[bin] * Defs.lines.factor end
    end
end

--- Puts a maker's ripple for a type through a row: a smooth wave between knots
--- of its own.
---@param row number[]
---@param moduleType string
---@param maker string
---@param revision number
local function addRipple(row, moduleType, maker, revision)
    local ripple, random, knots = Defs.maker, seeded("maker/" .. maker .. "/" .. moduleType), {}
    for i = 0, KNOTS - 1 do knots[i] = random:getUniformRange(-1, 1) end
    for bin = 1, BINS do
        local x = (bin + (revision - 1) * ripple.perRevision) / ripple.bins
        local knot, t = math.floor(x), x - math.floor(x)
        t = t * t * (3 - 2 * t)
        local wave = knots[knot % KNOTS] * (1 - t) + knots[(knot + 1) % KNOTS] * t
        row[bin] = row[bin] * (1 + ripple.ripple * wave)
    end
end

---@type table<string, number[]>
local makes = {}

--- The shape that all modules of a make share: a type's of one maker at one
--- revision. Nil for a type that gives nothing off. It is kept and shared, so
--- don't write to it.
---@param moduleType string a key of `ModuleSpectrumDefs.types`
---@param maker string
---@param revision number
---@return number[]|nil
function ModuleSpectra.ofMake(moduleType, maker, revision)
    local entry = Defs.types[moduleType]
    if not entry then return nil end
    local key = moduleType .. "/" .. maker .. "/" .. revision
    local row = makes[key]
    if not row then
        row = baseOf(entry)
        addLines(row, entry.particle)
        addRipple(row, moduleType, maker, revision)
        makes[key] = Spectrum.normalise(row)
    end
    return row
end

--- A module's own shape: its make's with its own ripple. Nil for one that gives
--- nothing off. It is made anew at each call.
---@param module { type: string, maker: string, revision: number, serial: integer } e.g. a `ShipModule`
---@return number[]|nil
function ModuleSpectra.of(module)
    local make = ModuleSpectra.ofMake(module.type, module.maker, module.revision)
    if not make then return nil end
    rng = rng or RNG.Create(0)
    rng:reseed(module.serial)
    local row, ripple = {}, Defs.instance
    for i = 1, BINS do row[i] = make[i] * (1 + rng:getUniformRange(-ripple, ripple)) end
    return Spectrum.normalise(row)
end

--- How strong a module is that draws `mw`, at 10 km, all along the axis.
---@param mw number
---@return number
function ModuleSpectra.strength(mw)
    return PlaceholderSpectra.powerStrength(mw)
end

return ModuleSpectra
