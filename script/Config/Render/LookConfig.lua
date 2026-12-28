-- The game's looks (Shared/Looks, doc/script/post-fx.md): named sets of post-processing and lighting values
-- the player switches between (Settings > Graphics > Look, the Look key in flight and in photo mode), as
-- photo mode switches colour grades. A look holds only what it changes, in the shape of the config it
-- changes: `postFx` over Config.render.postFx, `spaceLight` over Config.render.spaceLight. Switching puts
-- those configs' own values back first, so a look's fields start from the defaults in PostFxConfig and
-- SpaceLightConfig. A look may set only fields those files have, and none of a player setting's
-- (Brightness, Bloom, Smoothing, Space Haze). A list (a colour, a curve's points) is one value.
Config.render.looks = {
    -- The look of a new player
    default = Enums.Looks.Redux,
    -- What the Look key and the Settings dropdown step through, in order, and the names they show
    order = { Enums.Looks.Realistic, Enums.Looks.Redux, Enums.Looks.LimitTheory, Enums.Looks.DeepSpace },
    names = {
        [Enums.Looks.Realistic]   = "Realistic",
        [Enums.Looks.Redux]       = "Limit Theory Redux",
        [Enums.Looks.LimitTheory] = "Limit Theory",
        [Enums.Looks.DeepSpace]   = "Deep Space",
    },
    -- Short names for LTHEORY_LOOK (case is ignored; a look's own id works too)
    aliases = {
        realistic = Enums.Looks.Realistic,
        redux     = Enums.Looks.Redux,
        lt        = Enums.Looks.LimitTheory,
        deep      = Enums.Looks.DeepSpace,
    },
    presets = {
        -- Physically based: the scene's own colour, no stylised grade, a little lens
        [Enums.Looks.Realistic] = {
            postFx = {
                tonemap    = { splitTone = { enable = false } },
                bloom      = { glow = 0.0, spread = 0.15 },
                colorgrade = {
                    mode        = Enums.ColorGrades.Neutral,
                    temperature = 0.0,
                    saturation  = 1.0,
                    contrast    = 1.0,
                    brightness  = 0.0,
                    vibrance    = 0.0,
                    lift        = { 0.0, 0.0, 0.0 },
                },
                aberration   = { strength = 0.1 },
                vignette     = { strength = 0.2 },
                streak       = { strength = 0.16 },
                autoExposure = { enable = true },
            },
        },
        -- The game's own look: the configs as they are
        [Enums.Looks.Redux] = {},
        -- The original Limit Theory's painterly look, as Josh Parnell made it (doc/script/post-fx.md): his tonemap
        -- curve (`tonemap.limitTheory`), split tone (`tonemap.splitTone`) and HDR glow (`bloom.glow`), his vignette
        -- (its hardness, on the HDR light before the curve), and no colour fringes over the whole frame. Over them the
        -- owner's pick of the variants tried: a stronger split tone and glow, a muted grade, grain.
        -- The original's frames are strongly saturated (HSV 0.58 on the median shot): 0.94 with the Space grade's 0.95
        -- leaves the scene about 0.9 of its own colour, as fitted to them with the curve.
        [Enums.Looks.LimitTheory] = {
            postFx = {
                tonemap    = {
                    mode        = Enums.Tonemappers.LimitTheory,
                    splitTone   = { enable = true, strength = 0.8 },
                    -- A lit hull or an engine flare keeps most of its colour as it rolls off to white
                    limitTheory = { keepHue = 0.75, toe = 1.5 },
                    -- The owner's pick of the grades (tools/lut/make_lut.py): muted colour, violet-grey mist in
                    -- the blacks
                    lut         = { file = "violetdust", strength = 0.35 },
                },
                colorgrade = { saturation = 0.94 },
                -- The owner's "dreamy grittiness": big soft glows in the light's own colour, a haze over the dark,
                -- crisp edges under a fine film grain
                bloom      = { glow = 0.6, haze = 0.25, spread = 0.25, glowTint = { 0.1, 0.3, 1.0, 0.15 } },
                sharpen    = { strength = 0.6 },
                film       = { grain = 0.012 }, -- barely there
                aberration = { strength = 0.0 },
                vignette   = { strength = 0.35, hardness = 32.0, beforeCurve = true },
                -- His curve rolls the highlights off later (white near +3.5 EV over mid-grey): more room over the key
                autoExposure = { headroom = 1.9 },
            },
        },
        -- Darker and grimmer: the original's curve and its deep blacks, graded low key and cold by the deepspace LUT
        -- (sunk mid-tones, a blue-black void, clean white light), a heavier vignette, a little grain
        [Enums.Looks.DeepSpace] = {
            postFx = {
                tonemap    = {
                    mode      = Enums.Tonemappers.LimitTheory,
                    splitTone = { enable = false },
                    lut       = { file = "deepspace" },
                },
                bloom      = { glow = 0.25 },
                aberration = { strength = 0.0 },
                vignette   = { strength = 0.35, hardness = 32.0, beforeCurve = true },
                film       = { grain = 0.012 },
                -- The curve whites out later than Illustris: the auto exposure leaves it the Limit Theory look's room
                autoExposure = { headroom = 1.9 },
            },
        },
    },
}
