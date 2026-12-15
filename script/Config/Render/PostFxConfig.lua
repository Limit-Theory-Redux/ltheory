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
    },
    -- Auto exposure (Modules/Rendering/Managers/ExposureManager, include/exposure.glsl): the scene's
    -- log2-luminance histogram sets an exposure relative to the tonemap's own, in EV. LTHEORY_AUTO_EXPOSURE=0
    -- turns it off for a run (captures have it off unless =1).
    autoExposure = {
        enable         = true,
        -- The log2 luminance (before the tonemap's exposure) that 0 EV exposes for: sunlit ground of albedo about
        -- 0.28 under the surfaces' light (1.5 x albedo, `kExposure` in include/planet_surface), so a sunlit day
        -- keeps the exposure the art is tuned at. Moves with that light scale.
        key            = -1.25,
        lowCut         = 0.05,  -- the darkest share of the histogram the mean leaves out
        highCut        = 0.03,  -- the brightest share it leaves out
        highlightShare = 0.08,  -- the brightest share of the view (backdrop and all) that caps the exposure..
        headroom       = 1.5,   -- ..at this many EV over the key (the tonemap whites out near 3)
        darkAdaptation = 0.6,   -- the share of the brightening a dark view asks for that the eye manages
        coverageLo     = 0.03,  -- the share of the view on surfaces where the meter starts to count (the
        coverageHi     = 0.25,  -- backdrop alone, space, keeps the tonemap's own exposure), and where it counts fully
        skyWeight      = 0.1,   -- the weight of the backdrop's luminance in the mean against a surface's
        centreWeight   = 2.0,   -- a cell's extra weight at the middle of the view over one at its edge
        evMin          = -4.5,  -- the darkest exposure (a star's disc filling the view)
        evMax          = 5.0,   -- the brightest (a night side up close: dark, but there)
        tauBright      = 0.6,   -- seconds to adapt most of the way to a brighter view (1 - 1/e)..
        tauDark        = 4.0,   -- ..and to a darker one: the eye is slower to adapt to the dark
        -- The night look (the Purkinje shift): the rods' grey, tinted blue, over the dim parts of the scene
        -- as the eye's adaptation goes from nightLo to nightHi EV over the tonemap's own
        nightLo        = 2.0,
        nightHi        = 5.5,
        nightStrength  = 0.85,
        nightTint      = { 0.78, 0.99, 1.62 }, -- luminance 1; Jensen et al.'s night sky blue is { 0.71, 0.99, 1.97 }
        coneLo         = 0.05,  -- the exposed luminance where the cones start to see colour again..
        coneHi         = 1.0,   -- ..and where they see it fully
        grid           = 128,   -- the meter's cells across (down by the view's aspect)
        bands          = 8,     -- rows of the histogram (each sums a band of the meter's rows)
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
