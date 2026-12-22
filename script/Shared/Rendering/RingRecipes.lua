--- What a planet's ring looks like, from what it is made of (rock or ice) and
--- the planet it circles: a palette and a build, drawn from the ring's own
--- RNG, so a seed always makes the same ring. `PlanetMaterials.ring` writes
--- the result into the ring's material (`material/planetring.glsl`).
local RingRecipes = {}

local PT = Enums.Gen.PlanetTypes
local Ring = Enums.Gen.AsteroidRingTypes

--- The `MaterialParams` of material/planetring a recipe sets. Colours are
--- linear albedo.
---@class (exact) RingLook
---@field colInner Vec3f the thin inner band
---@field colMain Vec3f the dense middle band
---@field colOuter Vec3f the outer band, past the gap
---@field colAccent Vec3f ringlets of another make, all through it
---@field colDust Vec3f the fine dust, seen against the star
---@field opacity number how thick it is (1 Saturn-like)
---@field innerEnd number where the inner band ends (0 inner edge .. 1 outer edge)
---@field mainEnd number where the dense band ends and the gap begins
---@field narrow number 1: a few thin ringlets in near-empty space, 0: a full disc
---@field haze number 1: a smooth veil of dust, 0: crisp ringlets
---@field clumps number 1: broken into arcs and banks round the planet
---@field sparkle number how much its grains glint up close (ice 1)

--- Colours of one make of ring. They differ in brightness and contrast as
--- well as hue, so they can be told apart without telling the hues.
---@class (exact) RingPalette
---@field inner Vec3f
---@field main Vec3f
---@field outer Vec3f
---@field accent Vec3f
---@field dust Vec3f

---@type table<string, RingPalette>
local palettes = {
    -- Ice
    Cream = {
        inner = Vec3f(0.36, 0.28, 0.21), main = Vec3f(0.74, 0.60, 0.41), outer = Vec3f(0.62, 0.58, 0.52),
        accent = Vec3f(0.52, 0.33, 0.20), dust = Vec3f(0.80, 0.63, 0.42),
    },
    Pearl = {
        inner = Vec3f(0.27, 0.27, 0.30), main = Vec3f(0.72, 0.72, 0.74), outer = Vec3f(0.50, 0.54, 0.60),
        accent = Vec3f(0.42, 0.38, 0.38), dust = Vec3f(0.66, 0.70, 0.78),
    },
    Glacier = {
        inner = Vec3f(0.14, 0.22, 0.34), main = Vec3f(0.44, 0.59, 0.74), outer = Vec3f(0.66, 0.75, 0.80),
        accent = Vec3f(0.20, 0.36, 0.60), dust = Vec3f(0.42, 0.62, 0.90),
    },
    Rose = {
        inner = Vec3f(0.27, 0.15, 0.17), main = Vec3f(0.68, 0.45, 0.42), outer = Vec3f(0.70, 0.61, 0.58),
        accent = Vec3f(0.42, 0.20, 0.25), dust = Vec3f(0.80, 0.52, 0.48),
    },
    Lilac = {
        inner = Vec3f(0.20, 0.16, 0.30), main = Vec3f(0.53, 0.45, 0.66), outer = Vec3f(0.65, 0.62, 0.74),
        accent = Vec3f(0.33, 0.22, 0.50), dust = Vec3f(0.62, 0.50, 0.82),
    },
    Seafoam = {
        inner = Vec3f(0.12, 0.25, 0.25), main = Vec3f(0.42, 0.63, 0.57), outer = Vec3f(0.66, 0.74, 0.70),
        accent = Vec3f(0.18, 0.40, 0.42), dust = Vec3f(0.46, 0.74, 0.68),
    },
    -- Ice long darkened by radiation, as round Uranus
    Charcoal = {
        inner = Vec3f(0.06, 0.07, 0.09), main = Vec3f(0.15, 0.17, 0.20), outer = Vec3f(0.28, 0.33, 0.40),
        accent = Vec3f(0.42, 0.50, 0.60), dust = Vec3f(0.30, 0.40, 0.55),
    },
    -- Ice cooked to tar by the star
    Tholin = {
        inner = Vec3f(0.24, 0.10, 0.04), main = Vec3f(0.60, 0.31, 0.13), outer = Vec3f(0.70, 0.54, 0.36),
        accent = Vec3f(0.34, 0.12, 0.06), dust = Vec3f(0.82, 0.46, 0.20),
    },
    -- Rock and metal
    Sand = {
        inner = Vec3f(0.26, 0.18, 0.11), main = Vec3f(0.56, 0.41, 0.25), outer = Vec3f(0.44, 0.38, 0.31),
        accent = Vec3f(0.32, 0.18, 0.09), dust = Vec3f(0.72, 0.52, 0.32),
    },
    Rust = {
        inner = Vec3f(0.15, 0.08, 0.055), main = Vec3f(0.44, 0.235, 0.145), outer = Vec3f(0.36, 0.26, 0.21),
        accent = Vec3f(0.62, 0.38, 0.21), dust = Vec3f(0.66, 0.31, 0.17),
    },
    Slate = {
        inner = Vec3f(0.10, 0.11, 0.12), main = Vec3f(0.33, 0.34, 0.36), outer = Vec3f(0.22, 0.24, 0.27),
        accent = Vec3f(0.48, 0.45, 0.41), dust = Vec3f(0.45, 0.47, 0.52),
    },
    Sulphur = {
        inner = Vec3f(0.24, 0.19, 0.05), main = Vec3f(0.62, 0.54, 0.19), outer = Vec3f(0.52, 0.50, 0.34),
        accent = Vec3f(0.44, 0.24, 0.07), dust = Vec3f(0.80, 0.70, 0.28),
    },
    -- Black glass, with ringlets still the colour of cooling rock
    Basalt = {
        inner = Vec3f(0.05, 0.04, 0.04), main = Vec3f(0.13, 0.11, 0.11), outer = Vec3f(0.21, 0.17, 0.15),
        accent = Vec3f(0.56, 0.22, 0.08), dust = Vec3f(0.60, 0.26, 0.12),
    },
    Soot = {
        inner = Vec3f(0.03, 0.03, 0.035), main = Vec3f(0.08, 0.08, 0.09), outer = Vec3f(0.13, 0.13, 0.15),
        accent = Vec3f(0.55, 0.56, 0.60), dust = Vec3f(0.26, 0.27, 0.32),
    },
    Amethyst = {
        inner = Vec3f(0.16, 0.10, 0.23), main = Vec3f(0.44, 0.32, 0.54), outer = Vec3f(0.36, 0.52, 0.66),
        accent = Vec3f(0.72, 0.62, 0.80), dust = Vec3f(0.62, 0.38, 0.82),
    },
    Moss = {
        inner = Vec3f(0.10, 0.12, 0.06), main = Vec3f(0.31, 0.36, 0.20), outer = Vec3f(0.42, 0.40, 0.30),
        accent = Vec3f(0.19, 0.27, 0.13), dust = Vec3f(0.45, 0.55, 0.30),
    },
    -- Wreckage: dull steel with bright scrap
    Steel = {
        inner = Vec3f(0.11, 0.13, 0.15), main = Vec3f(0.26, 0.30, 0.34), outer = Vec3f(0.40, 0.42, 0.43),
        accent = Vec3f(0.66, 0.50, 0.31), dust = Vec3f(0.42, 0.50, 0.58),
    },
}

--- What a ring round a planet of a type may be coloured like, by weight; a
--- type not listed uses `anywhere`.
---@type table<string, table<string, table<string, number>>>
local byPlanet = {
    [Ring.Icy] = {
        [PT.GasGiant]  = { Cream = 0.3, Pearl = 0.2, Rose = 0.2, Glacier = 0.15, Tholin = 0.15 },
        [PT.IceGiant]  = { Charcoal = 0.5, Glacier = 0.3, Pearl = 0.2 },
        [PT.Icy]       = { Glacier = 0.6, Pearl = 0.4 },
        [PT.SuperPuff] = { Lilac = 0.6, Rose = 0.4 },
        [PT.Methane]   = { Tholin = 0.7, Cream = 0.3 },
        [PT.Hycean]    = { Seafoam = 0.7, Pearl = 0.3 },
    },
    [Ring.Rocky] = {
        [PT.GasGiant]     = { Sand = 0.4, Rust = 0.3, Slate = 0.3 },
        [PT.Desert]       = { Rust = 0.6, Sand = 0.4 },
        [PT.Barren]       = { Slate = 0.8, Sand = 0.2 },
        [PT.Toxic]        = { Sulphur = 1.0 },
        [PT.Lava]         = { Basalt = 1.0 },
        [PT.Iron]         = { Rust = 0.5, Steel = 0.5 },
        [PT.Carbon]       = { Soot = 1.0 },
        [PT.Shattered]    = { Basalt = 0.7, Slate = 0.3 },
        [PT.Crystal]      = { Amethyst = 1.0 },
        [PT.Living]       = { Moss = 1.0 },
        [PT.Ecumenopolis] = { Steel = 1.0 },
    },
}

---@type table<string, table<string, number>>
local anywhere = {
    [Ring.Icy]   = { Pearl = 0.4, Glacier = 0.3, Cream = 0.3 },
    [Ring.Rocky] = { Sand = 0.4, Slate = 0.35, Rust = 0.25 },
}

--- How a ring is built: a full disc, a few thin ringlets, or a veil of dust.
---@type table<string, number>
local builds = { Disc = 0.6, Ringlets = 0.22, Veil = 0.18 }

--- The planets whose rings are mostly built one way.
---@type table<string, table<string, number>>
local buildsOf = {
    [PT.IceGiant]     = { Disc = 0.15, Ringlets = 0.75, Veil = 0.1 },
    [PT.SuperPuff]    = { Disc = 0.2, Veil = 0.8 },
    [PT.Shattered]    = { Disc = 1.0 },
    [PT.Ecumenopolis] = { Disc = 0.7, Ringlets = 0.3 },
}

--- How broken up a planet type's ring is (0: whole).
---@type table<string, number>
local clumpsOf = { [PT.Shattered] = 0.85, [PT.Ecumenopolis] = 0.55 }

--- Pick a key of `weights` by weight, in a fixed order (repeatable per seed).
---@param rng RNG
---@param weights table<string, number>
---@return string
local function pick(rng, weights)
    ---@type string[]
    local keys = {}
    local total = 0
    for key, w in pairs(weights) do
        keys[#keys + 1] = key
        total = total + w
    end
    table.sort(keys)
    local roll = rng:getUniformRange(0, total)
    for _, key in ipairs(keys) do
        roll = roll - weights[key]
        if roll <= 0 then return key end
    end
    return keys[#keys]
end

--- `a` moved towards `b` by `t`, times `light`, each channel a little off.
---@param rng RNG
---@param a Vec3f
---@param b Vec3f
---@param t number
---@param light number
---@return Vec3f
local function blend(rng, a, b, t, light)
    ---@param x number
    ---@param y number
    ---@return number
    local function channel(x, y)
        return (x + (y - x) * t) * light * (1 + rng:getUniformRange(-0.07, 0.07))
    end
    return Vec3f(channel(a.x, b.x), channel(a.y, b.y), channel(a.z, b.z))
end

--- The look of a ring.
---@param ringType string|nil Enums.Gen.AsteroidRingTypes; anything but ice is rock
---@param planetType string|nil Enums.Gen.PlanetTypes: the planet it circles
---@param rng RNG
---@return RingLook
function RingRecipes.make(ringType, planetType, rng)
    local kind = ringType == Ring.Icy and Ring.Icy or Ring.Rocky
    local weights = planetType and byPlanet[kind][planetType] or anywhere[kind]
    local p = palettes[pick(rng, weights)]
    -- A little of another make that may be there: no two quite alike
    local q = palettes[pick(rng, weights)]
    local t = rng:getUniformRange(0, 0.4)
    local light = rng:getUniformRange(0.85, 1.1)
    local build = pick(rng, planetType and buildsOf[planetType] or builds)

    local innerEnd = rng:getUniformRange(0.12, 0.38)
    ---@type RingLook
    local look = {
        colInner  = blend(rng, p.inner, q.inner, t, light),
        colMain   = blend(rng, p.main, q.main, t, light),
        colOuter  = blend(rng, p.outer, q.outer, t, light),
        colAccent = blend(rng, p.accent, q.accent, t, light),
        colDust   = blend(rng, p.dust, q.dust, t, light),
        opacity   = rng:getUniformRange(0.75, 1.2),
        innerEnd  = innerEnd,
        mainEnd   = innerEnd + rng:getUniformRange(0.26, 0.46),
        narrow    = 0,
        haze      = 0,
        clumps    = planetType and clumpsOf[planetType] or 0,
        sparkle   = kind == Ring.Icy and 1 or 0.35,
    }
    if build == "Ringlets" then
        look.narrow = rng:getUniformRange(0.85, 1)
        look.opacity = look.opacity * 1.3
    elseif build == "Veil" then
        look.haze = rng:getUniformRange(0.6, 0.9)
        look.opacity = look.opacity * 0.5
    end
    return look
end

--- How much of the star's light its shadow takes from the planet, next to
--- a full disc's (0 .. 1).
---@param look RingLook
---@return number
function RingRecipes.shadow(look)
    return math.min(1, look.opacity * (1 - 0.65 * look.narrow) * (1 - 0.3 * look.clumps))
end

return RingRecipes
