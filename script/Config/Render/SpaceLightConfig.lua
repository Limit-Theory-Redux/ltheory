-- Space lighting: the space fog, the ambient occlusion and the god rays that
-- RenderCoreSystem's deferred lighting adds (light/fog_fill and
-- light/fog_integrate, light/ssao and light/godray_* in res/shader/fragment).
-- The haze's medium itself (its density, how much it can veil, the strength of
-- the star's glow in it) is in res/shader/include/space_fog.glsl; the fog's
-- froxel grid (its slices) in res/shader/include/fog_grid.glsl.
--
-- For a run, LTHEORY_NO_FOG=1, LTHEORY_NO_AO=1, LTHEORY_NO_GODRAYS=1,
-- LTHEORY_NO_CLOUDS=1 and LTHEORY_NO_CLOUD_LIGHT=1 (the clouds' light on the surfaces
-- round them) turn each off without touching these (A/B captures).
-- Lengths in metres or kilometres, converted to game units here.
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end
local function km(k) return metres(k * 1000) end
Config.render.spaceLight = {
    -- Strength of the space haze, the default of Settings > Graphics > Space
    -- Haze: 1 is the medium as space_fog.glsl describes it, 0 none, 2 denser
    haze = 1.0,
    -- The space fog: the haze, the local clouds and the ion storms in one froxel grid
    fog = {
        enable       = true,
        -- How fine the fog's grid is, and how often it is filled (the Volumetric Quality setting
        -- picks one, LTHEORY_FOG_QUALITY for a run; `quality` without either): `grid` froxels
        -- across the screen (down: as the screen's aspect); with `halfRate` each frame fills every
        -- other slice, the others keep the frame before's;
        -- `detail` samples per pixel through the nebulae for the detail the grid can't hold (0:
        -- none; up to 28, placed where the clouds hold gas; 4 more in a storm), at one pixel per
        -- `detailScale` of the screen's across; `detailSparse`
        -- marches one of each 2x2 of them a frame, in turn (the rest from the frames before)
        quality      = "high",
        qualities    = {
            ultra  = { grid = 160, halfRate = false, detail = 12, detailScale = 2, detailSparse = true },
            high   = { grid = 160, halfRate = false, detail = 8, detailScale = 2, detailSparse = true },
            medium = { grid = 128, halfRate = true, detail = 4, detailScale = 2, detailSparse = true },
            low    = { grid = 96, halfRate = true, detail = 0, detailScale = 4 },
        },
        wispContrast = 0.9,                  -- how much the nebula wisps thicken and thin the medium (0..1)
        glow         = 1,                    -- how brightly the star lights the haze round it
        cellScale    = km(60000),            -- per cell of the haze's noise (its finer octaves: halves of it)
        history      = 0.85,                 -- how much of the previous frames each froxel keeps (smooths the slices)
        detailHistory = 0.9,                 -- how much of the previous frames the nebulae's and storms' detail keeps
        historyCut   = km(20000),            -- how far the eye moves in a frame that drops the history (a jump)
    },
    -- How the star lights the sky's gas, on the way to the screen (include/space_fog `spaceSkyLit`): bright banks
    -- beside near-black lanes, bright round the star and dim on the far side of the sky
    sky = {
        contrast   = 1,     -- the default of Settings > Graphics > Nebula contrast (0-2; 0: as the sky is baked)
        relief     = 1.7,   -- how far apart its bright and dark parts are drawn (a power on them)
        darkest    = 0.03,  -- the darkest part, times its own light
        brightest  = 0.2,   -- the most light any part has: it eases there, so gas round the star never blows out
        colour     = 0.25,  -- how much deeper the bright parts' colour is
        all        = 1.4,   -- its light all over
        star       = 1.0,   -- how much more there is round the star..
        starFall   = 5,     -- ..and how fast it falls off with the angle
        starColour = 0.75,  -- how much of the star's own colour the gas has close round it
    },
    -- What blasts, fires and engines light of the haze round them (light/haze_glow)
    hazeGlow = {
        gain    = 1,        -- all of it: the default of Settings > Graphics > Light in the haze (0-2)
        lights  = 0.012,    -- how strong round a point light (a blast's, a fire's, a muzzle's); 0 none
        engines = 0.05,     -- and behind a ship's engines
        reach   = 1.1,      -- how far a point light lights the haze, times its own reach
        core    = 0.16,     -- its bright middle, as a share of that
        least   = 0.03,     -- the smallest one drawn: its reach over its distance
        most    = 32,       -- of either kind, at a time
        cell    = 16,       -- the size of the noise's cells the haze is torn by (its finer ones: halves of it)
        plume   = 5,        -- how far an engine lights it, in lengths of its plume
        burn    = 0.10,     -- how bright, at full thrust
    },
    -- The sky's light on each kind of surface (light/global), by the material a surface writes:
    -- Diffuse (rock), Metal (bare metal: hulls' scratches, plain metal), Ice, Paint (a hull's coat).
    -- `diffuse` scales the sky's light falling on it (its irradiance), `reflection` the sky seen in it
    -- (blurred by its roughness), `f0` how much it reflects looking straight at it: about 0.04 for a
    -- dielectric (paint, rock, ice), which reflects light as it comes, 1 for a metal, which reflects
    -- in its own colour. Rock keeps its matte look (no reflection); hulls take the sky's light on
    -- their shaded side as well as its reflection.
    ambient = {
        diffuse    = { Diffuse = 2.5,  Metal = 1.5, Ice = 2.5,  Paint = 3.0 },
        reflection = { Diffuse = 0.0,  Metal = 1.0, Ice = 0.5,  Paint = 1.0 },
        f0         = { Diffuse = 0.04, Metal = 1.0, Ice = 0.02, Paint = 0.04 },
        -- The sunlit haze's glow all round a surface (include/space_fog `spaceFogGlowAmbient`):
        -- brightest toward the star, dim but not black on the side turned from it; also seen in
        -- what a surface reflects.
        haze       = { Diffuse = 1.0,  Metal = 1.0, Ice = 1.0,  Paint = 1.0 },
        -- The light of the clouds and storms round a surface (light/global `cloudLight`), the same
        -- from every side: a hull in or beside a glowing cloud takes on its colour, its dark side
        -- too; in open space it adds nothing. Also seen in what a surface reflects.
        cloud      = { Diffuse = 1.0,  Metal = 1.0, Ice = 1.0,  Paint = 1.0 },
        -- How far round a surface the clouds' glow lights it, at most (less where their own gas and
        -- dust hide it), and how many froxels apart across the screen their media are read.
        cloudReach  = km(10000),
        cloudSpread = 2,
    },
    -- The whole scene's share of the sky's light, over every material's weights above: `diffuse` and
    -- `reflection` scale theirs. 1 in a star system; a scene whose sky glows all round (the wormhole
    -- lane) lowers it while it runs (`RenderCoreSystem:setAmbientScale`), or the sky would light
    -- every face alike and a hull would read flat.
    ambientScale = { diffuse = 1.0, reflection = 1.0 },
    -- The star's highlight on each kind of surface (light/directional): `strength` scales the
    -- specular reflection (GGX, by the surface's roughness) added to its diffuse light, `f0` as above
    starSpecular = {
        strength = { Diffuse = 0.0,  Metal = 0.35, Ice = 0.3,  Paint = 0.6 },
        f0       = { Diffuse = 0.04, Metal = 1.0,  Ice = 0.02, Paint = 0.04 },
    },
    -- Screen-space ambient occlusion of the ambient light and planetshine
    ambientOcclusion = {
        enable      = true,
        radius      = km(30), -- round a point that occlude its sky, at most
        radiusPerDistance = 0.08, -- and at most this share of its distance from the eye
        strength    = 0.9,  -- how dark full occlusion makes the ambient light (0..1)
        maxDistance = km(15000), -- from the eye; beyond, the radius is under a pixel
        bias        = metres(500), -- how far behind a surface a tap may lie and still count as open
    },
    -- The local dust clouds (NebulaCloudSystem, baked by DustCloudVolumes, drawn in the fog): real dust,
    -- lit by the star alone, so its look follows from how much of it there is
    dustClouds = {
        thickness    = 1.16,        -- extinction over a cloud's size at its typical middle (`shape.depth` times it)
        maxReaches   = 40,          -- drawn from as far as this many times its reach (some 3 degrees across there)
    },
    -- The blobs of the fog: soft ellipsoids of glowing gas (a wormhole's lane) or of dust (the rubble
    -- pockets of asteroid fields)
    nebulaClouds = {
        enable       = true,
        maxBlobs     = 16,   -- the nearest blobs the fog takes (the shader's array size)
        glow         = 0.9,  -- how bright the gas glows (per unit of its density, in the star's full light)
        gasOpacity   = 0.35, -- how much the gas dims what lies behind it (glowing gas is thin)
        dust         = 0.5,  -- how much dust runs through the gas in lanes (0..1)
        dustOpacity  = 1.4,  -- how much the dust dims what lies behind it
        scatter      = 0.6,  -- how much of the star's light the dust scatters toward the eye
        ambient      = 0.4,  -- how much of the nebula's light it scatters
        selfShadow   = 0.8,  -- how deep the star's light reaches into a blob (higher: shallower)
        wispiness    = 0.8,  -- how much the gas gathers into filaments and sheets (0..1)
        cellScales   = { km(50000), km(12000) }, -- per noise cell of the large forms and the filaments
        maxDistance  = km(2.0e6), -- beyond this from the eye a blob is not drawn
    },
    -- The star's shadow map: ships, rocks and stations shadowing each other
    -- (planets and moons shadow by the directional light's analytic occluders)
    shadows = {
        enable          = true,
        size            = 2048,          -- texels per side of each cascade
        -- Half extent of each cascade round the eye (at most 3 cascades):
        -- ships, stations, and the rocks of asteroid fields (1-50 km)
        cascades        = { km(1.2), km(30), km(400) },
        depthRange      = km(1500),      -- how far along the light casters are kept (either side)
        casterMaxRadius = km(50),        -- bigger bodies don't cast into the map
        -- Casters with levels of detail (asteroids spawned as entities) draw, per cascade, the
        -- coarsest whose grid cell is at most this many texels, and none where they cover
        -- fewer texels than this
        casterTexelsPerCell = 2,
        casterMinTexels  = 4,
        -- ...never finer than these LODs, however many texels they cover (a big rock in the
        -- small cascade): rocks spawned as entities (a few, and a caster coarser than the
        -- drawn rock shades parts of it, so they may use the finest), and the belts' many
        -- instanced rocks (no finer than the mesh they always cast with)
        casterFinestLod  = 1,
        beltCasterFinestLod = 6,
        normalOffset    = 1.5,           -- a receiver is pushed off its surface by this many texels
        depthBias       = 1.5,           -- and tested with this much slack (texels)
        -- The dust of the planets' rings round the eye, one of the
        -- space fog's media (light/fog_fill), lit past the map's casters: the
        -- rocks carve shafts into it, visible from any side (the haze is far
        -- too thin at this scale). It thins out past the outermost cascade,
        -- so a ring seen from afar keeps its look. 0 turns it off.
        -- A star's belt has none: its rocks seldom meet, and what dust they shed is far too thin to see.
        shaftDust       = 0.0015 / km(1), -- its extinction (0.0015 a km) where a field is densest
        dustAmbient     = 0.05,          -- how much of the nebula's light it scatters (its shade's floor)
        dustPhaseMax    = 1.5,           -- the most its forward scattering brightens it toward the star (x its mean)
    },
    -- The dust between the rocks of dense fields: torn clouds the star shines through, with clear lanes between
    gravelDust = {
        depth    = 1.3,       -- its optical depth from a field's middle to its edge (0: none)
        cell     = 0.5,       -- the size of its clouds, in the field's reach
        torn     = 3.2,       -- how much it varies: 0 an even mist, higher thicker clouds and clearer lanes
        scatter  = 1.9,       -- how much of the star's light it scatters
        ambient  = 0.12,      -- how much of the sky's light it scatters
        tint     = 0.35,      -- how much of the nebula's colour the star's light has in it (0: the star's own)
        phaseMax = 1.6,       -- the most it brightens toward the star (x its mean): it never blows out
        reach    = km(2.0e4), -- drawn from as far as this from a field's edge
    },
    -- The dust of every planet's ring seen from afar (light/fog_detail): each ring's band, laid
    -- out as its rocks are, past where the shadows' dust round the eye (`shadows.shaftDust`)
    -- thins out. Far thinner than that dust, so a band seen across is a veil and edge-on a
    -- glowing line, never a wall.
    dustBands = {
        enable    = true,
        maxBands  = 4,    -- the rings drawn, nearest for their size first (the shader's array size)
        depth     = 0.3,  -- the optical depth straight across a band's plane at its middle, at density 0.5
        maxDepth  = 1.2,  -- the most a band hides of what lies behind it, along any ray (edge-on)
        steps     = 12,   -- samples through each band's slab
        ambient   = 0.05, -- how much of the nebula's light it scatters (its shade's floor)
        phaseMax  = 1.5,  -- the most its forward scattering brightens it toward the star (x its mean)
        -- The share of the light that meets it its dust sends on, over the whole sphere (a quarter of it
        -- against a white surface facing the star). A planetary ring's scales by its particles' albedo
        -- (`RingOptics`) against an icy ring's 0.6
        albedo    = 0.6,
    },
    -- How the star's light dims with distance (CelestialLightingSystem): full where it is an Earth's (flux 1) or
    -- more, below that by its flux to the power `power`, no dimmer than `least`. An eye adapts to most of the
    -- true fall, a thousandfold and more across a system.
    starDimming = { power = 0.06, least = 0.65 },
    -- Light shafts from the star past whatever stands in front of it. The march averages the scene
    -- round the star (its disc, its corona, the haze it lights) and the rays add that on top of the
    -- same scene, so near the star they lift its own glow by up to `strength` times `sourceCap`.
    godRays = {
        enable    = true,
        glowPower = 2000, -- how tightly the light source hugs the star (a power of the cosine to it)
        -- The brightest a source tap counts: white (the tone mapping's), so the disc's light past
        -- white can't flood the rays (spreading that is the bloom's) and one bright pixel can't either
        sourceCap = 1,
        reach     = 0.95, -- share of the way to the star each texel marches
        decay     = 0.99, -- falloff per tap of the march
        -- Of the shafts on the scene: under 1, the glow round the star stays under twice its own,
        -- a bright disc with a modest glow, never a blown-out blob as wide as the star is near
        strength  = 0.8,
    },
}
