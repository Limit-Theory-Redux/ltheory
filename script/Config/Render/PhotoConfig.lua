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
        -- The focus slider's range, metres (its far end focuses at infinity)
        focusMin = 1,
        focusMax = 1e8,
    },
    grainSize = 1.6,       -- film grain size, pixels of the screen
    -- Frames to crop to, aspect ratios (width / height; 0 = the screen's), with their names
    letterboxes = { 0, 1.85, 2.39, 1.0, 0.8 },
    letterboxNames = { "Full", "1.85", "2.39", "1:1", "4:5" },
    -- Colour grades to choose from (Enums.ColorGrades)
    grades = { "Neutral", "Cinematic", "Space", "Warm", "Cool", "Vibrant", "Bleach" },
    -- What the look's keys step through (the panel's sliders take any value in between)
    vignettes = { 0, 0.35, 0.6, 0.9 },
    grains = { 0, 0.02, 0.045, 0.08 },
    -- The sliders' ranges
    exposureEv = 4,        -- stops either way
    grainMax = 0.12,
    glowMax = 1,           -- the bloom's HDR glow (the Limit Theory look's is 0.25)
    shadowsRange = 0.03,   -- added to the colour grade's lift, either way (it works on the HDR scene)
    midtonesRange = 1,     -- stops of the colour grade's gamma, either way
    highlightsRange = 0.5, -- of the colour grade's gain, either way
    -- The sim's speed in photo mode (0 = frozen), and the names the panel gives them
    timeScales = { 0, 0.1, 0.25, 1 },
    timeNames = { "Frozen", "1/10", "1/4", "Live" },
    -- Hi-res screenshots: how many times the window's resolution (lowered to fit
    -- the 8192 px texture limit), and where they go
    shotScale = 3,
    shotDir   = "./screenshot/",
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
    },
}
