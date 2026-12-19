-- Switchable post-processing looks (Shared/Rendering/Looks): named presets
-- selectable in Settings > Graphics > Look. Each preset lists only the fields
-- it overrides over Config.render.postFx.
Config.render.looks = {
    default = Enums.Looks.Redux,
    order = { Enums.Looks.Realistic, Enums.Looks.Redux, Enums.Looks.LimitTheory, Enums.Looks.DeepSpace },
    names = {
        [Enums.Looks.Realistic]   = "Realistic",
        [Enums.Looks.Redux]       = "Meridian (Default)",
        [Enums.Looks.LimitTheory] = "Limit Theory",
        [Enums.Looks.DeepSpace]   = "Deep Space",
    },
    aliases = {
        realistic = Enums.Looks.Realistic,
        redux     = Enums.Looks.Redux,
        meridian  = Enums.Looks.Redux,
        lt        = Enums.Looks.LimitTheory,
        deep      = Enums.Looks.DeepSpace,
    },
    presets = {
        -- Physically based: neutral colour grade, clean lens
        [Enums.Looks.Realistic] = {
            postFx = {
                colorgrade = {
                    mode        = Enums.ColorGrades.Neutral,
                    temperature = 0.0,
                    saturation  = 1.0,
                    brightness  = 0.0,
                    vibrance    = 0.0,
                    lift        = { 0.0, 0.0, 0.0 },
                },
                aberration = { strength = 0.1 },
                vignette   = { strength = 0.2 },
            },
        },
        -- Meridian's default space look: PostFxConfig defaults as-is
        [Enums.Looks.Redux] = {},
        -- Original Limit Theory painterly look: exponential shoulder curve, split tone,
        -- HDR glow, violetdust colour LUT, HDR pre-curve vignette, and fine film grain
        [Enums.Looks.LimitTheory] = {
            postFx = {
                tonemap = {
                    mode        = Enums.Tonemappers.LimitTheory,
                    splitTone   = { enable = true, strength = 1.25 },
                    limitTheory = { keepHue = 0.75 },
                    lut         = { file = "violetdust", strength = 0.75 },
                },
                colorgrade = { saturation = 0.94 },
                bloom      = { glow = 0.6, haze = 0.25, spread = 0.25, glowTint = { 0.1, 0.3, 1.0, 0.15 } },
                sharpen    = { strength = 1.0 },
                film       = { grain = 0.04 },
                aberration = { strength = 0.0 },
                vignette   = { strength = 0.35, hardness = 32.0, beforeCurve = true },
            },
        },
        -- Low-key cold void: Limit Theory curve + deepspace LUT + heavier vignette + subtle grain
        [Enums.Looks.DeepSpace] = {
            postFx = {
                tonemap = {
                    mode = Enums.Tonemappers.LimitTheory,
                    lut  = { file = "deepspace" },
                },
                bloom      = { glow = 0.25 },
                aberration = { strength = 0.0 },
                vignette   = { strength = 0.35, hardness = 32.0, beforeCurve = true },
                film       = { grain = 0.03 },
            },
        },
    },
}
