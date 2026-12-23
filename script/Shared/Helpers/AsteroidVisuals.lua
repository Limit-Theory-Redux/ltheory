local AsteroidOre = require("Shared.Helpers.AsteroidOre")

--- Deterministic per-asteroid mineral colors, non-uniform 3-axis shapes,
--- mesh-variant selection, and mining quarter-depletion stages.
---
--- Shared by AsteroidBeltRenderer (distant instanced belts/rings) and
--- AsteroidFieldSystem (nearby real entities + fractured chunks) so every
--- rock keeps the exact same color and silhouette across instanced/spawned
--- transitions.
---@class (exact) AsteroidVisuals
---@field oreColor fun(oreName: string|nil, rotSeed: integer): number, number, number, number
---@field shapeOf fun(rotSeed: integer, fractureStage?: integer|nil): number, number, number
---@field meshIndexOf fun(rotSeed: integer, poolSize: integer, stageOffset?: integer|nil): integer
---@field packTintShape fun(tintVal: number, shapeVal: number): number
---@field forAsteroid fun(beltEntity: Entity|nil, asteroid: BeltAsteroidRecord, poolSize?: integer|nil): number, number, number, number, number, number, number, integer
---@field stageForFraction fun(frac: number, unitsLeft: number): integer, number
---@field setEntityState fun(entity: Entity, state: AsteroidVisualState)
---@field getEntityState fun(entity: Entity): AsteroidVisualState|nil
---@field clearEntityState fun(entity: Entity)
local AsteroidVisuals = {}

---@class (exact) AsteroidVisualState
---@field r number linear albedo tint R
---@field g number linear albedo tint G
---@field b number linear albedo tint B
---@field roughness number surface roughness (0.55..1.0)
---@field sx number local X shape scale
---@field sy number local Y shape scale
---@field sz number local Z shape scale
---@field crackGlow number transient fissure glow (0..1)

-- Ore-driven mineral color palettes (linear tint multipliers applied after
-- rock contrast squaring) and base surface roughness.
local ORE_PALETTES = {
    Siderite            = { r = 1.18, g = 0.72, b = 0.50, rough = 0.90 }, -- rusty iron-oxide ochre
    Pyrite              = { r = 1.24, g = 0.96, b = 0.48, rough = 0.72 }, -- brassy sulfide gold
    Bauxite             = { r = 1.14, g = 0.78, b = 0.64, rough = 0.94 }, -- warm terracotta clay
    Desoxene            = { r = 0.80, g = 0.90, b = 1.06, rough = 0.86 }, -- pale slate-blue quartz
    Beronite            = { r = 0.70, g = 1.02, b = 0.78, rough = 0.84 }, -- dusty sage olivine
    Chondrite           = { r = 0.50, g = 0.48, b = 0.53, rough = 0.98 }, -- dark carbonaceous basalt
    Moralite            = { r = 0.98, g = 0.70, b = 1.12, rough = 0.78 }, -- muted plum-violet thorium
    Iridite             = { r = 0.86, g = 1.04, b = 1.24, rough = 0.66 }, -- gleaming silver-blue metal
    Cobaltite           = { r = 0.56, g = 0.76, b = 1.18, rough = 0.76 }, -- deep cobalt-indigo slate
    ["Degenerate Matter"] = { r = 0.76, g = 0.48, b = 1.26, rough = 0.60 }, -- exotic obsidian-violet
    Wolframite          = { r = 0.62, g = 0.58, b = 0.56, rough = 0.70 }, -- heavy brown-black metal
    Gallowstone         = { r = 0.78, g = 0.78, b = 0.76, rough = 0.97 }, -- flat grey rock
    Duskiron            = { r = 0.46, g = 0.48, b = 0.58, rough = 0.74 }, -- dark blue-black iron
    Rhenite             = { r = 1.08, g = 1.06, b = 1.00, rough = 0.62 }, -- bright, heavy white metal
    Tenebrite           = { r = 0.30, g = 0.28, b = 0.34, rough = 0.95 }, -- almost black, no shine
    Ossuine             = { r = 1.26, g = 1.20, b = 1.02, rough = 0.92 }, -- bone white
    Stillwater          = { r = 0.74, g = 0.96, b = 1.22, rough = 0.58 }, -- still, deep blue ice
    Water               = { r = 0.88, g = 1.10, b = 1.28, rough = 0.62 }, -- glacial blue-white ice
    Hydrogen            = { r = 0.90, g = 1.04, b = 1.18, rough = 0.70 }, -- frosted cryo-rock
    Helium              = { r = 0.94, g = 1.04, b = 1.12, rough = 0.72 },
    Nitrogen            = { r = 0.86, g = 0.98, b = 1.14, rough = 0.74 },
    Oxygen              = { r = 0.84, g = 1.06, b = 1.20, rough = 0.68 },
}

-- Fallback mineral palette when no belt/ore composition is attached (e.g. benchmarks/tests).
local FALLBACK_PALETTES = {
    { r = 1.12, g = 0.76, b = 0.56, rough = 0.90 }, -- ochre iron
    { r = 0.82, g = 0.90, b = 1.04, rough = 0.86 }, -- slate quartz
    { r = 0.56, g = 0.54, b = 0.58, rough = 0.96 }, -- dark basalt
    { r = 1.16, g = 0.92, b = 0.54, rough = 0.78 }, -- bronze sulfide
    { r = 0.76, g = 0.96, b = 0.80, rough = 0.84 }, -- dusty olivine
    { r = 0.94, g = 0.88, b = 0.80, rough = 0.92 }, -- pale limestone
}

-- Fast deterministic integer hash -> [0, 1) without allocating an RNG object.
---@param seed integer
---@param salt integer
---@return number
local function hash01(seed, salt)
    local h = math.abs(math.floor(seed or 0)) * 2654435761 + salt * 2246822519
    h = h % 2147483647
    h = (h * 48271) % 2147483647
    return h / 2147483647
end

---@param x number
---@param lo number
---@param hi number
---@return number
local function clamp(x, lo, hi)
    if x < lo then return lo end
    if x > hi then return hi end
    return x
end

--- Per-rock mineral color tint (r, g, b) and roughness for an ore name + seed.
---@param oreName string|nil
---@param rotSeed integer
---@return number r, number g, number b, number roughness
function AsteroidVisuals.oreColor(oreName, rotSeed)
    local base = oreName and ORE_PALETTES[oreName]
    if not base then
        local idx = (math.abs(math.floor(rotSeed or 0)) % #FALLBACK_PALETTES) + 1
        base = FALLBACK_PALETTES[idx]
    end
    -- Natural per-rock micro-variation so adjacent rocks of the same ore
    -- still differ subtly in value and mineral warmth.
    local lum = 0.84 + hash01(rotSeed, 11) * 0.32          -- 0.84 .. 1.16
    local dr  = (hash01(rotSeed, 23) * 2 - 1) * 0.11       -- -0.11 .. +0.11
    local dg  = (hash01(rotSeed, 37) * 2 - 1) * 0.08
    local db  = (hash01(rotSeed, 53) * 2 - 1) * 0.11
    local r = clamp(base.r * lum + dr, 0.25, 1.85)
    local g = clamp(base.g * lum + dg, 0.25, 1.85)
    local b = clamp(base.b * lum + db, 0.25, 1.85)
    local rough = clamp(base.rough + (hash01(rotSeed, 67) * 2 - 1) * 0.08, 0.55, 1.0)
    return r, g, b, rough
end

--- Deterministic non-uniform 3-axis shape proportions (sx, sy, sz), volume-
--- normalized so `(sx * sy * sz)^(1/3) == 1.0`. Covers 5 distinct geological
--- silhouettes: boulder, elongated cigar, flat slab, craggy spire, and wedge.
---@param rotSeed integer
---@param fractureStage integer|nil optional mining fracture stage (0..3) nudging silhouette as chunks break off
---@return number sx, number sy, number sz
function AsteroidVisuals.shapeOf(rotSeed, fractureStage)
    local pick = hash01(rotSeed, 101)
    local u1 = hash01(rotSeed, 131)
    local u2 = hash01(rotSeed, 157)
    local u3 = hash01(rotSeed, 191)

    ---@type number, number, number
    local sx, sy, sz
    if pick < 0.28 then
        -- Classic lumpy boulder / potato
        sx = 0.86 + u1 * 0.30
        sy = 0.80 + u2 * 0.34
        sz = 0.86 + u3 * 0.30
    elseif pick < 0.52 then
        -- Elongated cigar / spindle (Eros / Oumuamua)
        sx = 1.42 + u1 * 0.52
        sy = 0.56 + u2 * 0.24
        sz = 0.58 + u3 * 0.24
    elseif pick < 0.72 then
        -- Flat tectonic slab / plate
        sx = 1.22 + u1 * 0.38
        sy = 0.40 + u2 * 0.22
        sz = 1.15 + u3 * 0.34
    elseif pick < 0.88 then
        -- Tall craggy spire / monolith
        sx = 0.58 + u1 * 0.24
        sy = 1.48 + u2 * 0.56
        sz = 0.58 + u3 * 0.24
    else
        -- Sharp jagged wedge / shard
        sx = 1.35 + u1 * 0.40
        sy = 0.86 + u2 * 0.28
        sz = 0.46 + u3 * 0.22
    end

    -- As quarters are mined away, slightly shear/chip one axis so the rock
    -- visibly changes silhouette instead of only shrinking uniformly.
    if fractureStage and fractureStage > 0 then
        local f1 = 0.84 + hash01(rotSeed, 307 + fractureStage * 19) * 0.34
        local f2 = 0.84 + hash01(rotSeed, 353 + fractureStage * 23) * 0.34
        local f3 = 0.84 + hash01(rotSeed, 401 + fractureStage * 29) * 0.34
        sx, sy, sz = sx * f1, sy * f2, sz * f3
    end

    -- Volume-normalize so average diameter stays faithful to asteroid.scale
    local vol = sx * sy * sz
    if vol > 1e-6 then
        local inv = 1.0 / (vol ^ (1.0 / 3.0))
        return clamp(sx * inv, 0.35, 2.25), clamp(sy * inv, 0.35, 2.25), clamp(sz * inv, 0.35, 2.25)
    end
    return clamp(sx, 0.35, 2.25), clamp(sy, 0.35, 2.25), clamp(sz, 0.35, 2.25)
end

--- Deterministic 1-based mesh variant index in [1, poolSize].
---@param rotSeed integer
---@param poolSize integer
---@param stageOffset integer|nil
---@return integer
function AsteroidVisuals.meshIndexOf(rotSeed, poolSize, stageOffset)
    local n = math.max(1, math.floor(poolSize or 1))
    local base = math.abs(math.floor(rotSeed or 0))
    return ((base + (stageOffset or 0)) % n) + 1
end

--- Pack a mineral tint component (0..2) and shape scale component (0.25..2.5)
--- into a single exact IEEE-754 float32 integer (`hi * 1024 + lo`).
---@param tintVal number
---@param shapeVal number
---@return number
function AsteroidVisuals.packTintShape(tintVal, shapeVal)
    local a = math.floor(clamp(tintVal / 2.0, 0, 1) * 1023 + 0.5)
    local b = math.floor(clamp((shapeVal - 0.25) / 2.25, 0, 1) * 1023 + 0.5)
    return a * 1024 + b
end

--- Complete deterministic visual traits for a belt asteroid.
---@param beltEntity Entity|nil
---@param asteroid BeltAsteroidRecord { rotSeed, scale, ... }
---@param poolSize integer|nil
---@return number r, number g, number b, number roughness, number sx, number sy, number sz, integer meshIndex
function AsteroidVisuals.forAsteroid(beltEntity, asteroid, poolSize)
    local seed = asteroid and asteroid.rotSeed or 0
    local oreName = nil
    if beltEntity then
        local ore = AsteroidOre.forAsteroid(beltEntity, asteroid)
        oreName = ore and ore.displayName or nil
    end
    local r, g, b, rough = AsteroidVisuals.oreColor(oreName, seed)
    local sx, sy, sz = AsteroidVisuals.shapeOf(seed)
    local meshIndex = AsteroidVisuals.meshIndexOf(seed, poolSize or 8)
    return r, g, b, rough, sx, sy, sz, meshIndex
end

--- Quarter-interval mining depletion stage (0..4) and target scale multiplier.
---   Stage 0: >75% remaining -> 1.00x (intact)
---   Stage 1: 50%..75%       -> 0.86x (1st quarter fractured)
---   Stage 2: 25%..50%       -> 0.72x (half fractured)
---   Stage 3:  1%..25%       -> 0.56x (3rd quarter fractured)
---   Stage 4:  0% (spent)    -> 0.00x (shattered)
---@param frac number remaining yield fraction (0..1)
---@param unitsLeft number
---@return integer stage, number scaleMult
function AsteroidVisuals.stageForFraction(frac, unitsLeft)
    if (unitsLeft or 0) < 1 then
        return 4, 0.0
    elseif frac <= 0.25 then
        return 3, 0.56
    elseif frac <= 0.50 then
        return 2, 0.72
    elseif frac <= 0.75 then
        return 1, 0.86
    else
        return 0, 1.0
    end
end

-- Weak-keyed entity -> AsteroidVisualState table read by Materials.Asteroid.perDraw.
---@type table<Entity, AsteroidVisualState>
local entityStates = setmetatable({}, { __mode = "k" })

---@param entity Entity
---@param state AsteroidVisualState
function AsteroidVisuals.setEntityState(entity, state)
    if entity then entityStates[entity] = state end
end

---@param entity Entity
---@return AsteroidVisualState|nil
function AsteroidVisuals.getEntityState(entity)
    return entity and entityStates[entity] or nil
end

---@param entity Entity
function AsteroidVisuals.clearEntityState(entity)
    if entity then entityStates[entity] = nil end
end

return AsteroidVisuals
