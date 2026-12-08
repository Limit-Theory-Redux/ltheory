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
    },
    grainSize = 1.6,       -- film grain size, pixels of the screen
    -- Letterbox aspect ratios to cycle through (0 = none)
    letterboxes = { 0, 1.85, 2.39 },
    -- Colour grades to cycle through (Enums.ColorGrades; nil = the Graphics setting's)
    grades = { "Setting", "Cinematic", "Space", "Warm", "Cool", "Vibrant", "Bleach", "Neutral" },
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
