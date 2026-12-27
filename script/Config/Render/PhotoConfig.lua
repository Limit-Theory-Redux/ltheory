-- Photo mode and the cinematic camera (Modules/Cameras: PhotoModeSystem,
-- CinematicDirector): their camera, the looks they put on the post chain
-- (RenderCoreSystem's `photoFx`) and the director's shots.
Config.render.photo = {
    -- Depth of field (filter/dof)
    dof = {
        aperture  = 12,  -- blur of what is far behind the focus, pixels of the screen
        maxBlur   = 18,  -- the most blur, pixels of the screen
        nearScale = 1.0, -- in front of the focus: the lens's own (1)
        apertureMax = 40,
        -- The lens's opening, which a blurred light shows (filter/dof), and how many rings of taps the blur
        -- takes in photo mode and in the cinematic camera (6 in the first, 6 more in each after it)
        shapes    = { "Round", "Five", "Six", "Oval", "Ring" },
        photoRings = 8,
        shotBands = 24, -- a hi-res shot's blur is drawn in so many bands, one below the other
        rings     = 4,
        -- The focus slider's range, metres (its far end focuses at infinity)
        focusMin = 1,
        focusMax = 1e8,
    },
    grainSize = 1.6,       -- film grain size, pixels of the screen
    -- Frames to crop to, aspect ratios (width / height; 0 = the screen's), with their names
    letterboxes = { 0, 1.85, 2.39, 1.0, 0.8 },
    letterboxNames = { "Full", "1.85", "2.39", "1:1", "4:5" },
    -- The colour looks to choose from: first the colour grades (Enums.ColorGrades), Neutral being none..
    grades = { "Neutral", "Cinematic", "Space", "Warm", "Cool", "Vibrant", "Bleach" },
    -- ..then the colour tables: the file in res/lut (tools/lut/make_lut.py) and the name in the panel. The player's
    -- own files follow them (`ColorTables`).
    tables = {
        { "softportrait", "Soft portrait" }, { "vividslide", "Vivid slide" }, { "blueslide", "Blue slide" },
        { "oldslide", "Old slide" }, { "fadedfilm", "Faded film" }, { "silver", "Silver" },
        { "twocolour", "Two-colour" }, { "cinemanight", "Cinema night" },
        { "bleach", "Steel" }, { "ember", "Ember" }, { "tealhaze", "Teal haze" },
        { "sungold", "Sun gold" }, { "whitestation", "White station" }, { "oldfreighter", "Old freighter" },
        { "grim", "Grim" }, { "limittheory", "Violet and gold" }, { "violetdust", "Violet dust" },
        { "voidviolet", "Void violet" }, { "deepspace", "Deep space" }, { "abyss", "Abyss" },
    },
    -- The previews of them: so many side by side, a preview's size and the gap between two, texels
    previews = { columns = 4, width = 184, height = 104, gap = 8 },
    -- The lamps of a picture (`PhotoLight`)
    lamps = {
        level = 1.2,       -- the light on what a lamp is set for, at 0 stops (the sun's is about 1.5)
        stops = 4,         -- the brightness slider's reach, stops either way
        kelvinMin = 1800, kelvinMax = 14000,
        -- Where each stands when it is first switched on: to the right of the camera, above it and on past it toward
        -- the focus, in shares of the focus's distance; and its colour. One in front of the subject, one behind it.
        start = {
            { right = -0.7, up = 0.45, ahead = 0.25, kelvin = 4300 },
            { right = 0.8, up = 0.5, ahead = 1.55, kelvin = 9000 },
        },
    },
    -- What the look's keys step through (the panel's sliders take any value in between)
    vignettes = { 0, 0.35, 0.6, 0.9 },
    grains = { 0, 0.02, 0.045, 0.08 },
    -- The sliders' ranges
    exposureEv = 4,        -- stops either way
    grainMax = 0.12,
    glowMax = 1,           -- the bloom's HDR glow (the Limit Theory look's is 0.25)
    streakMax = 1,         -- the strength of the anamorphic streaks (PostFxConfig `streak`)
    shadowsRange = 0.03,   -- added to the colour grade's lift, either way (it works on the HDR scene)
    midtonesRange = 1,     -- stops of the colour grade's gamma, either way
    highlightsRange = 0.5, -- of the colour grade's gain, either way
    -- Film halation (filter/halation): light that goes through the film, comes back from its base and marks the
    -- red-sensitive layer round bright things
    halation = {
        radius    = 0.007, -- how far it spreads, of the picture's width
        threshold = 0.7,   -- exposed light from which it shows
        most      = 6,     -- the most light it takes from one place, exposed
        strength  = 0.55,  -- at the slider's end
    },
    -- The sim's speed in photo mode (0 = frozen), and the names the panel gives them
    timeScales = { 0, 0.1, 0.25, 1 },
    timeNames = { "Frozen", "1/10", "1/4", "Live" },
    -- Hi-res screenshots: how many times the window's resolution (lowered to fit
    -- the 8192 px texture limit), and where they go
    shotScale = 3,
    shotDir   = "./screenshot/",
    -- The room the pictures may take together, GB (`GameState.render.photoSpace`): at first, and the slider's
    -- ends and step
    space     = { start = 1, min = 0.25, max = 20, step = 0.25 },
    -- The free-fly camera
    camera = {
        -- Flying speed per second, as a share of the distance to what the view
        -- was on when photo mode opened (Shift: x10, Alt: x0.1)
        speedPerDistance = 0.5,
        fastMultiplier = 10,
        slowMultiplier = 0.1,
        -- Ctrl + wheel and the speed slider: the speed's range, metres per second, and how much
        -- one notch of the wheel changes it
        speedMin       = 0.5,
        speedMax       = 3e8,
        speedStep      = 1.4142,
        rollSpeed      = 1.2, -- radians per second
        mouseSensitivity = 0.0015, -- radians per point of mouse motion (x the Mouse Sensitivity setting)
        fovMin         = 8,   -- degrees
        fovMax         = 110,
        fovStep        = 3,   -- degrees per wheel notch
    },
}

-- The cinematic director: which shots it frames and how long they last.
Config.render.cinematic = {
    -- Film the main menu's star system behind the menu (attract mode)
    attractMode = true,
    -- Seconds a shot lasts, at least and at most (a shot ends early when its
    -- subject is gone)
    shotMin = 7,
    shotMax = 13,
    -- Seconds the camera eases from one shot's framing into the next one's
    -- when they are near each other (farther apart, it cuts)
    blendTime   = 2.0,
    cutDistance = 20000, -- metres between the two framings above which it cuts
    -- Seconds between the director's looks at the world for something to film
    scanInterval = 1.5,
    -- How much each kind of action is worth (the director films the best,
    -- and lowers what it just filmed so the shots vary)
    interest = {
        battle   = 10,
        explosion = 8,
        jump     = 7,
        dock     = 5,
        flight   = 2,
        station  = 1.5,
        planet   = 1,
    },
    repeatPenalty = 0.35, -- multiplies the interest of a subject filmed in the last few shots
    -- Shot framing, in subject radii unless said otherwise
    orbit   = { distance = { 2.6, 4 }, speed = 0.12, height = { -0.3, 0.5 } },
    flyby   = { lead = 8, maxLead = 40, offset = 2.5, pass = 0.5 },
    chase   = { distance = 4.5, height = 1.0, lag = 0.35 },
    tracking = { distance = { 10, 18 } },
    -- Planets and stations are framed from farther
    sceneryDistance = { 2.4, 4 },
    -- Smallest radius a subject is framed by, metres (a fighter is tiny)
    minRadius = 12,
    -- The look while filming
    look = {
        letterbox = 2.39,
        grain     = 0.025,
        vignette  = 0.45,
        dof       = true,
        aperture  = 6,
        maxBlur   = 10,
    },
    -- The main menu's own shot (`PlanetEdgeShot`): a planet's night side over the picture's left and its
    -- sunlit edge down the middle. Places in the picture are in shares of half its height from its middle,
    -- + right and up.
    edge = {
        phase        = 112,             -- degrees at the planet between the star and the camera
        middle       = { -2.97, -0.28 }, -- the planet's middle
        rim          = 0.06,            -- its edge, level with that
        fov          = 30,              -- vertical, degrees
        drift        = 3,               -- degrees round the planet to each side ...
        driftSeconds = 140,             -- ... there and back
    },
    -- The look behind the main menu (attract mode): no bars over the menu
    attractLook = {
        letterbox = 0,
        -- The subject low and to the right, clear of the title and the menu
        frameOffset = { 0.38, -0.42 },
        grain     = 0.015,
        vignette  = 0.5,
        dof       = false,
        aperture  = 4,
        maxBlur   = 8,
        -- The space haze behind the menu, as a share of the player's own setting: its glow round the star, which
        -- the picture looks nearly into, would lie over all of the sky's clouds and stars. The glow adds up over
        -- all the way the haze reaches, so at a tenth it is still whole; here an eighteenth of it is left.
        haze      = 0.00035,
    },
}
