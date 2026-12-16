-- Alternative: Optimized for space games
Config.render.postFx = {
    aberration = {
        enable   = true,
        strength = 0.3
    },
    bloom = {
        enable = true,
        radius = 128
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
    vignette = {
        enable   = true,
        strength = 0.35,
        hardness = 17.0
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
