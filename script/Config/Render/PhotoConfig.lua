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
