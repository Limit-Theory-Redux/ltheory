-- Alternative: Optimized for space games
Config.render.postFx = {
    aberration = {
        enable   = true,
        strength = 0.3
    },
    -- Josh Parnell's two blooms from the original game, over three rounds of a wider blur each
    -- (filter/bloomcomposite): `radius` the blur's taps at a quarter of the resolution; `spread` how much
    -- of the blur's colour spreads into dark parts; `haze` the geometric average with the blur where it
    -- is dark (a soft haze that keeps detail); `glow` the HDR glow round bright light (the blur by its
    -- luminance^1.5, added over the three rounds), its hue pulled toward `glowTint` by its 4th value.
    bloom = {
        enable   = true,
        radius   = 128,
        spread   = 0.20,
        haze     = 0.10,
        glow     = 0.4,
        glowTint = { 0.1, 0.3, 1.0, 0.12 }
    },
    -- The streaks an anamorphic lens draws out of small, very bright lights (RenderCoreSystem:streak):
    -- `threshold` the exposed luminance one starts at, `most` the most a pixel gives, `stretch` how far they
    -- reach (0..1), `limit` the brightest one gets (exposed), `coating` the lens coating's colour and its share.
    streak = {
        enable    = true,
        strength  = 0.20,
        threshold = 1.8,
        most      = 8.0,
        stretch   = 0.92,
        limit     = 0.45,
        coating   = { 0.25, 0.5, 1.0, 0.55 }
    },
    radialblur = {
        enable    = false,
        strength  = 1.0,
        scanlines = 1.0,
        center    = { 0.5, 0.5 }
    },
    sharpen = {
        enable   = true,
        strength = 0.5
    },
    tonemap = {
        enable     = true,
        mode       = Enums.Tonemappers.Illustris,
        exposure   = 1.2,
        -- The LimitTheory tonemapper's curve (the Limit Theory look's, LookConfig), Josh Parnell's from the original
        -- game: `1 - exp(-k * g^(power + g))` on the gamma-encoded value g. Shadows stay close to plain sRGB (the
        -- nebula's hue survives in them) and highlights roll off to white instead of clipping. k = 2.3 and power = 1.25
        -- are his. Before it the scene (times `exposure`) is scaled by `scale` and goes through a black point,
        -- x^2 / (x + black), which sinks the space haze's veil toward black as the original's frames were (their 1st
        -- percentile is near black, ours sat at a grey veil). `scale` and `black` were fitted to 100 of the original's
        -- shots: median luma, saturation and shadow colour (doc/script/post-fx.md).
        limitTheory = {
            k     = 2.3,
            power = 1.25,
            scale = 0.8,
            black = 0.8,
            -- The black point's toe power n, x * x^n / (x^n + black^n): 1 is the curve above; higher leaves the
            -- highlights nearly whole and sinks the shadows harder
            toe = 1.0,
            -- How much of the highlights' hue to keep, 0..1: per channel, the shoulder turns bright colours white;
            -- 1 applies it to the brightest channel and scales the others with it
            keepHue = 0.0
        },
        -- A colour LUT on the display value, last in the tonemap pass: `file` names res/lut/<file>.png, a size^3 LUT
        -- as a strip size wide and size^2 tall (slice b from the top, red across, green down: the identity is
        -- res/lut/identity.png). "" is none and costs nothing. `strength` blends it in, 0..1. A grade made on a
        -- capture in any tool can be baked into one (tools/lut/make_lut.py).
        lut = {
            file     = "",
            strength = 1.0
        },
        -- The original game's grade, after the curve (any tonemapper): each channel (r, g, b) through a
        -- quartic bezier with fixed ends 0 and 1 on the display value, its three inner control points
        -- `points` at the screen's bottom-left, moving by `across` to the right edge, `up` to the top and
        -- `diagonal` times sqrt(u v). An identity curve is 0.25, 0.5, 0.75. Josh Parnell's points: blue
        -- shadows (lifted, more at the bottom), an S-curve on red, highlights warmer toward the top right.
        -- `strength` blends it in (0 none, 1 his): a hint of it here, more in the Limit Theory look (LookConfig).
        splitTone = {
            enable   = true,
            strength = 0.35,
            points   = { { 0.25, 0.20, 0.35 }, { 0.40, 0.50, 0.50 }, { 0.80, 0.80, 0.80 } },
            across   = { { 0.00, 0.10, 0.00 }, { 0.00, 0.00, 0.00 }, { 0.00, 0.00, 0.00 } },
            up       = { { 0.00, 0.00, -0.15 }, { 0.00, -0.20, 0.00 }, { 0.20, 0.00, 0.00 } },
            diagonal = { { 0.00, 0.00, 0.00 }, { 0.00, 0.00, 0.00 }, { 0.00, 0.00, -0.40 } },
            -- Each star system's own mood: every control point moved by a Gaussian of this size (at most
            -- 2.5 of them), drawn from the system's seed with its sky (`RenderCoreSystem:setSystemGrade`);
            -- it shows wherever the split tone is on
            perSystem = {
                amplitude = 0.04
            }
        },
    },
    -- Auto exposure (Modules/Rendering/Managers/ExposureManager, include/exposure.glsl): the scene's
    -- log2-luminance histogram sets an exposure relative to the tonemap's own, in EV. A look may set its values
    -- (LookConfig). LTHEORY_AUTO_EXPOSURE=0 turns it off for a run (captures have it off unless =1).
    autoExposure = {
        enable         = true,
        -- The log2 luminance (before the tonemap's exposure) that 0 EV exposes for: sunlit ground of albedo about
        -- 0.28 under the surfaces' light (1.5 x albedo, `kExposure` in material/planet), so a sunlit day
        -- keeps the exposure the art is tuned at. Moves with that light scale.
        key            = -1.25,
        -- White ground (snow, ice, salt) is exposed up to this many EV over the mid-grey the meter takes it for..
        whiteLift      = 0.8,
        whiteHeadroom  = 0.5,   -- ..with the highlights this many EV over the key at most: its slopes in full sun
                                -- keep their ripples and drifts
        -- Black ground (a lava world's crust, albedo about 0.05) is brightened this many EV less than the mid-grey the
        -- meter takes it for asks: log2(0.28 / 0.05) is 2.5, short of it so that its relief still reads
        blackDrop      = 1.4,
        lowCut         = 0.05,  -- the darkest share of the histogram the mean leaves out
        highCut        = 0.03,  -- the brightest share it leaves out
        highlightShare = 0.08,  -- the brightest share of the view (backdrop and all) that caps the exposure..
        headroom       = 1.5,   -- ..at this many EV over the key (the tonemap whites out near 3)
        darkAdaptation = 0.6,   -- the share of the brightening a dim view asks for that the eye manages..
        -- ..once its surfaces are as dim as `dimLuminance` (cd/m^2); from `photopicLuminance` on it manages all of it
        -- and sees no night look. The cones see fully from 5 cd/m^2 (CIE 191:2010's photopic range), but a night
        -- side's ground, lit by the sky's backdrop, sits near 3 cd/m^2 (a real night's is under 0.005, below the
        -- meter's reach): up to 5 the night is left as it was set, and the eye adapts fully from 20 (a dusk's ground
        -- is some hundreds)
        photopicLuminance = 20.0,
        dimLuminance   = 5.0,
        -- The cd/m^2 a scene luminance of 1 is: the Sun's light (1.5, material/planet's kExposure) is its
        -- 128 klx over the air, a white surface under it 128000 / pi cd/m^2
        luminance      = 128000 / math.pi / 1.5,
        coverageLo     = 0.03,  -- the share of the view on surfaces where the meter starts to count (the
        coverageHi     = 0.25,  -- backdrop alone, space, keeps the tonemap's own exposure), and where it counts fully
        skyWeight      = 0.1,   -- the weight of the backdrop's luminance in the mean against a surface's
        centreWeight   = 2.0,   -- a cell's extra weight at the middle of the view over one at its edge
        evMin          = -4.5,  -- the darkest exposure (a star's disc filling the view)
        evMax          = 5.0,   -- the brightest (a night side up close: dark, but there)
        spaceEvMax     = 0.75,  -- the brightest in space: a dark rock up close is brightened this much and no more,
                                -- so space looks alike near it and far from it, and stays black..
        groundLo       = 0.5,   -- ..up to a planet's disc of this radius in view (heights of the view), going to evMax
        groundHi       = 1.0,   -- at this one: it fills the view
        -- The share of the EV the meter asks for that the exposure goes: little in space, where hulls, stations and
        -- stars pass through the view all the time, more over a planet's ground, going over as `evMax` does. Times
        -- the player's Automatic exposure setting (GameState.render.autoExposure)
        strength       = 0.35,
        groundStrength = 0.8,
        tauBright      = 1.5,   -- seconds to adapt most of the way to a brighter view (1 - 1/e)..
        tauDark        = 4.0,   -- ..and to a darker one: the eye is slower to adapt to the dark
        -- The night look (the Purkinje shift): the rods' grey, tinted blue, over the dim parts of the scene
        -- as the eye's adaptation goes from nightLo to nightHi EV over the tonemap's own
        nightLo        = 2.0,
        nightHi        = 5.5,
        nightStrength  = 0.85,
        nightTint      = { 0.78, 0.99, 1.62 }, -- luminance 1; Jensen et al.'s night sky blue is { 0.71, 0.99, 1.97 }
        coneLo         = 0.05,  -- the exposed luminance where the cones start to see colour again..
        coneHi         = 1.0,   -- ..and where they see it fully
        grid           = 64,    -- the meter's cells across (down by the view's aspect)
        bands          = 16,    -- rows of the histogram (each sums a band of the meter's rows)
        -- The local exposure (filter/exposure_local): on the meter's grid, how far a cell's surfaces' or backdrop's
        -- light sits off the metered level past `headroom` EV is compressed, so a twilight sky over dark ground
        -- reads with both: the frame is exposed for the ground and the sky held down where it is
        localExposure = {
            enable            = true,
            highlightContrast = 0.5,  -- the share of a brighter cell's distance past the headroom kept (1: none)
            shadowContrast    = 0.85, -- the share of a darker one's kept: shadows lift little, a night side stays dark
            maxDrop           = 1.0,  -- most EV a cell is darkened by
            maxLift           = 1.0,  -- most EV a cell's surfaces are brightened by (the backdrop never is)
            tau               = 0.6,  -- seconds to follow the view most of the way, both ways
        },
    },
    colorgrade = {
        enable      = true,
        mode        = Enums.ColorGrades.Space,
        preExposure = 1.2,
        temperature = -0.05,
        tint        = 0.0,
        saturation  = 1.0,
        contrast    = 1.05, -- space is black between the clouds
        brightness  = 0.005,
        vibrance    = 0.2,
        lift        = { 0.0, 0.0, 0.01 },
        gamma       = { 1.0, 1.0, 1.0 },
        gain        = { 1.0, 1.0, 1.0 }
    },
    -- `beforeCurve`: the tonemap darkens the corners on the HDR light, before its curve, in place of the
    -- vignette pass after it (the original game's: a bright light near a corner still shows through)
    vignette = {
        enable      = true,
        strength    = 0.3,
        hardness    = 7.0,
        beforeCurve = false
    },
    fxaa = {
        enable           = true,
        strength         = 0.75,
        -- The least contrast smoothed, on the light's square root: a share of the brighter side, and at all.
        edgeThreshold    = 0.125,
        edgeThresholdMin = 0.008
    },
    dither = {
        enable   = true,
        strength = 0.3
    },
    -- Film grain on the finished image (filter/film), strongest in the mid-tones and new every frame, its size
    -- PhotoConfig `grainSize`. 0 is none and costs nothing; a look may set it, and photo mode starts from it.
    -- `enable` is the player's Film Grain setting (Settings > Graphics), which no look sets: off, no look has grain.
    film = {
        enable = true,
        grain  = 0.0,
        grainSize = 1.0 -- pixels: as fine as the screen
    }
}
