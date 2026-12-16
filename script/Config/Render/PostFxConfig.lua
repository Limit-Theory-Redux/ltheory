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
    -- luminance^1.5, added over the three rounds), its hue pulled toward `glowTint` by its 4th value; none
    -- but in the Limit Theory look (LookConfig).
    bloom = {
        enable   = true,
        radius   = 128,
        spread   = 0.15,
        haze     = 0.10,
        glow     = 0.0,
        glowTint = { 0.1, 0.3, 1.0, 0.4 }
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
            black = 0.8
        },
        -- The original game's grade, after the curve (any tonemapper): each channel (r, g, b) through a
        -- quartic bezier with fixed ends 0 and 1 on the display value, its three inner control points
        -- `points` at the screen's bottom-left, moving by `across` to the right edge, `up` to the top and
        -- `diagonal` times sqrt(u v). An identity curve is 0.25, 0.5, 0.75. Josh Parnell's points: blue
        -- shadows (lifted, more at the bottom), an S-curve on red, highlights warmer toward the top right.
        -- `strength` blends it in (0 none, 1 his). Off but in the Limit Theory look (LookConfig).
        splitTone = {
            enable   = false,
            strength = 1.0,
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
        autoExpose = {
            enable    = false,
            speedUp   = 0.5,
            speedDown = 0.3,
            minTarget = 0.4,
            maxTarget = 2.5
        }
    },
    colorgrade = {
        enable      = true,
        mode        = Enums.ColorGrades.Space,
        preExposure = 1.2,
        temperature = -0.05,
        tint        = 0.0,
        saturation  = 0.82,
        contrast    = 1.0,
        brightness  = 0.005,
        vibrance    = 0.125,
        lift        = { 0.0, 0.0, 0.01 },
        gamma       = { 1.0, 1.0, 1.0 },
        gain        = { 1.0, 1.0, 1.0 }
    },
    -- `beforeCurve`: the tonemap darkens the corners on the HDR light, before its curve, in place of the
    -- vignette pass after it (the original game's: a bright light near a corner still shows through)
    vignette = {
        enable      = true,
        strength    = 0.35,
        hardness    = 17.0,
        beforeCurve = false
    },
    fxaa = {
        enable           = true,
        strength         = 0.75,
        edgeThreshold    = 0.125,
        edgeThresholdMin = 0.0312
    },
    dither = {
        enable   = true,
        strength = 0.3
    }
}
