local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenUtil = require("Shared.Generation.Meshes.GenUtil")
local PlanetBodies = require("Config.Gen.Rulesets.Shared.PlanetBodies")
local MoonBodies = require("Config.Gen.Rulesets.Shared.MoonBodies")

--- A planet's or a moon's look: drawn from its type's look rules (`planets.bodies[type].look`, see
--- `Config/Gen/Rulesets/Shared/PlanetBodies`; `moons.bodies`, `MoonBodies`) when the body is generated,
--- baked into its surface cube map (`gen/planet`) and written into its materials
--- (`PlanetMaterials.planet`) when it is drawn.
--- Design: doc/script/planets.md
local PlanetLook = {}

-- The look's values, drawn in this order (a seed gives the same look), and the kind of each.
local KEYS = {
    { "style", "number" }, { "palette", "palette" }, { "ocean", "number" }, { "oceanColor", "color" },
    { "ice", "number" }, { "cracks", "number" }, { "lava", "number" }, { "lavaHeat", "number" },
    { "clouds", "number" }, { "cloudColor", "color" }, { "air", "number" }, { "sky", "color" },
    { "haze", "number" }, { "relief", "number" }, { "craters", "number" }, { "bands", "number" },
    { "storms", "number" }, { "maria", "number" }, { "rays", "number" }, { "lumpy", "number" },
    { "volcanoes", "number" }, { "plants", "number" }, { "plantColor", "color" }, { "dunes", "number" },
    { "lowlands", "number" },
}
PlanetLook.KEYS = KEYS
-- Drawn after the palette's nudge, so that they leave the draws before them as they were.
local WATER_KEYS = { "rain", "evaporation", "erodibility" }
PlanetLook.WATER_KEYS = WATER_KEYS
-- And after those, for the same reason: its loose rocks, its weather and its ground's marks.
local GROUND_KEYS = { "rocks", "rocksRough", "rainy", "dusty", "misty", "beds", "pebbles" }
PlanetLook.GROUND_KEYS = GROUND_KEYS

-- The top of a world's air, in its scale heights (include/scattering2's `kAirHeights`): 1 / 160000 of its density
-- at the surface.
local AIR_HEIGHTS = 12
-- The highest an air's top may reach (radii): within its shell's mesh (include/scattering2's `kAirTop`).
local AIR_TOP = 1.45

-- As thick an air as an Earth-like world's thinnest: clouds stand in it as thick as an Earth's.
local FULL_CLOUDS_AIR = 0.8

local Styles = { Terrain = 0, Bands = 1, Deck = 2 }
PlanetLook.Styles = Styles

---The body rules of a planet type: the ruleset's `planets.bodies`, else the shared ones
---(`Config/Gen/Rulesets/Shared/PlanetBodies`); a type neither knows is drawn as a rocky world.
---@param cfg Ruleset|nil
---@param planetType string
---@return table
function PlanetLook.body(cfg, planetType)
    local bodies = cfg and cfg.planets and cfg.planets.bodies or PlanetBodies
    return bodies[planetType] or PlanetBodies[planetType] or PlanetBodies[Enums.Gen.PlanetTypes.Rocky]
end

---The body rules of a moon type: the ruleset's `moons.bodies`, else the shared ones
---(`Config/Gen/Rulesets/Shared/MoonBodies`); a type neither knows is drawn as a rocky moon.
---@param cfg Ruleset|nil
---@param moonType string
---@return table
function PlanetLook.moonBody(cfg, moonType)
    local bodies = cfg and cfg.moons and cfg.moons.bodies or MoonBodies
    return bodies[moonType] or MoonBodies[moonType] or MoonBodies[Enums.Gen.MoonTypes.Rocky]
end

---A colour from a rule's result: { r, g, b }, or a weighted entry's `{ low = { r, g, b } }`.
local function color(v)
    if type(v) == "table" and v.low and not v[1] then v = v.low end
    if type(v) ~= "table" then return Vec3f(0, 0, 0) end
    return Vec3f(v[1] or 0, v[2] or 0, v[3] or 0)
end

---Draws a look from `rules` (a type's `look` table of rules) with `rng`, in `context` (the
---planet's generation context: its type, temperature and size steer the rules that ask for them).
---@param rng RNG
---@param rules table<string, Rule>
---@param context GenerationContext
---@param label string|nil the rules' name in messages, e.g. "planets.bodies.Rocky.look"
---@return PlanetLookValues
function PlanetLook.draw(rng, rules, context, label)
    ---@class PlanetLookValues
    local look = { seed = rng:getUniform() }
    for _, entry in ipairs(KEYS) do
        local key, kind = entry[1], entry[2]
        local rule = rules[key]
        local v = rule and RuleEvaluator.evaluate(rng, rule, context, (label or "look") .. "." .. key)
        if kind == "number" then
            look[key] = tonumber(v) or 0
        elseif kind == "color" then
            look[key] = color(v)
        else
            local p = type(v) == "table" and v or {}
            look.low, look.high, look.peak = color(p.low), color(p.high), color(p.peak)
            look.dry = p.dry and color(p.dry) or nil
        end
    end
    -- Nudges within the palette, so two worlds of one palette differ.
    local shade = 0.85 + 0.3 * rng:getUniform()
    look.low, look.high, look.peak = look.low * shade, look.high * shade, look.peak * shade
    if look.dry then look.dry = look.dry * shade end
    for _, key in ipairs(WATER_KEYS) do
        local rule = rules[key]
        look[key] = tonumber(rule and RuleEvaluator.evaluate(rng, rule, context, (label or "look") .. "." .. key)) or 0
    end
    for _, key in ipairs(GROUND_KEYS) do
        local rule = rules[key]
        look[key] = tonumber(rule and RuleEvaluator.evaluate(rng, rule, context, (label or "look") .. "." .. key)) or 0
    end
    -- What its air is made of (grams a mole; an Earth's 29), which its rules may give.
    look.airMass = tonumber(rules.airMass and RuleEvaluator.evaluate(rng, rules.airMass, context,
        (label or "look") .. ".airMass")) or 29
    PlanetLook.setAir(look, 1, 1, context and context:get("temperature") or 288)
    -- Its radius in Earth radii, which sizes its ground's detail in metres (include/planet_height's
    -- `PlanetSurface.size`): an Earth's until its maker gives the body's own.
    look.earthRadii = 1
    return look
end

---Sets how high a body's air reaches (`look.atmoScale`, its top in the body's radii), by its scale height: the
---height over which it thins to 1 / e, RT / Mg (an Earth's about 8 km). A cold or heavy air on a large world lies
---thin along its ground, a light one on a small moon stands high over it.
---@param look PlanetLookValues
---@param radii number the body's radius (Earth radii)
---@param gravity number at its surface (g)
---@param temperature number K
function PlanetLook.setAir(look, radii, gravity, temperature)
    local metres = 8.314 * temperature / (look.airMass * 1e-3 * gravity * 9.81)
    look.atmoScale = math.min(1 + AIR_HEIGHTS * metres / (radii * 6.371e6), AIR_TOP)
end

-- include/scattering2's `kAirColumn` and `kRayleigh`, and material/atmosphere's `kBackdropVeil`.
local AIR_COLUMN, RAYLEIGH, BACKDROP_VEIL = 0.00409, { 11.0, 26.0, 44.8 }, 132

---How much of the backdrop (the sky's maps and stars) a body's air veils from `height` of its radii over its sea
---level (0: nothing, 1: all of it): by the air's optical depth overhead, its Rayleigh column and haze as
---include/scattering2's `planetAir` has them, thinning with height by the scale height.
---@param look PlanetLookValues
---@param height number
---@return number
function PlanetLook.backdropVeil(look, height)
    local air = look.air or 0
    if air <= 0 then return 0 end
    local sky, haze = look.sky, look.haze or 0
    local r, g, b = 1, 1, 1
    if sky then r, g, b = sky.x, sky.y, sky.z end
    local column = AIR_COLUMN * air * (RAYLEIGH[1] * r + RAYLEIGH[2] * g + RAYLEIGH[3] * b) / 3
    local dust = (0.004 + 0.35 * haze * haze) * math.min(3 * air, 1)
    local scale = ((look.atmoScale or 1.1) - 1) / AIR_HEIGHTS
    local depth = (column + dust) * math.exp(-math.max(height, 0) / scale)
    return 1 - math.exp(-BACKDROP_VEIL * depth * depth)
end

---A look under no air: no sky, haze or clouds (a world whose atmosphere its star stripped, or that
---never had one).
---@param look PlanetLookValues
---@return PlanetLookValues
function PlanetLook.withoutAir(look)
    look.air, look.haze, look.clouds, look.dunes = 0, 0, 0, 0
    return look
end

---The surface map's face size by the Texture Quality setting.
---@return integer
function PlanetLook.mapSize()
    return Config.game.planetTexRes or 1024
end

---The arguments and inputs of `gen/planet` for a look.
local function surfaceShader(look)
    local drainage, carve = require("Modules.CelestialObjects.PlanetChannelMap").of(look)
    return {
        seed = look.seed, style = look.style, craters = look.craters, bands = look.bands,
        storms = look.storms, ocean = look.ocean, cracks = look.cracks,
        maria = look.maria or 0, rays = look.rays or 0, lava = look.lava, volcanoes = look.volcanoes or 0,
        lowlands = look.lowlands or 0, earthRadii = look.earthRadii or 1, carve = carve,
    }, { { drainage:view(), Samplers.Point } }
end

---The surface's cube map (`gen/planet`): height, variation, cloud field (or ray streaks) and crack
---lines (or the distance to a lava world's molten lava). The height is carved by the world's drainage valleys
---once its map is solved (`PlanetChannelMap`).
---@param look PlanetLookValues
---@param res integer|nil face size (default `PlanetLook.mapSize`)
---@return TexCube
---@return number|nil rowSeconds (`GenUtil.ShaderToTexCube`)
function PlanetLook.bake(look, res)
    local args, inputs = surfaceShader(look)
    return GenUtil.ShaderToTexCube(res or PlanetLook.mapSize(), TexFormat.RGBA16F, 'gen/planet', args, inputs)
end

---`bake` as a job for its caller to draw over frames (`TexGen.CubeJob`).
---@param look PlanetLookValues
---@param res integer face size
---@return TexGenJob
---@return table opts for `TexGen.FinishCubeJob`
function PlanetLook.bakeJob(look, res)
    local args, inputs = surfaceShader(look)
    local opts = require("Core.ECS.Mesh.Util.GenUtil").cubeOptions(res, TexFormat.RGBA16F, 'gen/planet', args, inputs)
    return TexGen.CubeJob(opts), opts
end

---The share of a world under water: its seas', none of a lava world's, whose seas are molten rock.
---@param look PlanetLookValues
---@return number 0..1
function PlanetLook.water(look)
    return (look.lava or 0) > 0 and 0 or look.ocean or 0
end

---How thick a world's clouds are against an Earth's (1), as optical depths. Clouds of water or ice are thin where
---the air is: it holds little to make them of (Mars's are veils of an optical depth of 0.1 to 0.5). A molten world's
---are its volcanoes' ash, and a giant's its own deep air's, thick in any air.
---@param look PlanetLookValues
---@return number 0..1
function PlanetLook.cloudDepth(look)
    if (look.lava or 0) > 0 or (look.style or Styles.Terrain) ~= Styles.Terrain then return 1 end
    return math.min((look.air or 0) / FULL_CLOUDS_AIR, 1) ^ 2
end

---How the planet reflects the star's light, as one colour (its planetshine): its ground by its
---palette, under its sea, ice and clouds.
---@param look PlanetLookValues
---@return Vec3f
function PlanetLook.albedo(look)
    local ground = (look.low + look.high) * 0.5
    local maria = Math.Saturate((look.maria or 0) * 0.5)
    ground = ground * (1 - maria) + look.low * maria
    if look.style ~= Styles.Terrain then ground = (look.low + look.high + look.peak) * (1 / 3) end
    local sea = Math.Saturate(PlanetLook.water(look))
    local c = ground * (1 - sea) + look.oceanColor * sea
    local ice = Math.Saturate(look.ice * 0.6)
    c = c * (1 - ice) + Vec3f(0.8, 0.82, 0.85) * ice
    local cloud = Math.Saturate(look.clouds * 0.8) * (1 - math.exp(-12 * PlanetLook.cloudDepth(look)))
    return c * (1 - cloud) + look.cloudColor * cloud
end

return PlanetLook
