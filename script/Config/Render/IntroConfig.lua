-- The intro played once at the start, before the main menu (`UI/Intro`, doc/script/intro.md).
Config.render.intro = {
    -- When each thing happens, seconds from the first picture. The menu's music rises at about 7 and 10 s
    -- and swells from 13 s: the sunrise, the ship and the logo fall on them.
    at = {
        fadeIn    = 1.8,  -- the picture is out of the black
        sunrise   = 6.2,  -- the star clears the planet's edge
        rest      = 10.2, -- the camera has drawn back and stands still
        ship      = 9.3,  -- a ship passes the camera
        spool     = 11.1, -- its travel drive charges
        jump      = 12.2,
        arrive    = 12.95, -- it is at the planet, and the logo's large body lights up there
        orbit     = 13.3, -- the logo's orbit is drawn from there round to its start
        arcs      = 14.3, -- the four arcs inside it
        orbitDone = 14.6,
        name      = 15.0, -- the mark moves up to make room for the name
        letters   = 15.5, -- LIMIT THEORY
        redux     = 16.5,
        nameDone  = 17.2, -- all of the logo shows
        menu      = 19.0, -- the menu comes in and its camera takes over
        done      = 20.6, -- the name is in its place in the menu
    },
    -- The camera's distances from the planet, in its radii: at the start and as the star comes up. A ringed
    -- planet's start is outside its rings. How far it draws back follows from the logo's size.
    distance = { start = 2.2, sunrise = 2.5, ring = 1.15 },
    -- How far the star is from the planet's middle at the start and at the sunrise, over the planet's
    -- radius on the screen: under 1 it is behind it.
    clear = { start = 0.86, sunrise = 1.02 },
    -- Where the star is on the screen at the start, up from the middle (shares of the half height).
    starLow = -0.28,
    fov = 32, -- the vertical field of view, degrees, until the name comes: the view then opens with the mark
    letterbox = 2.39,
    -- The picture's brightness behind the whole logo, so that it stands out.
    dim = 0.7,
    -- The strength of the space haze meanwhile, where the player's own setting is not thinner still: in a
    -- thick one the planet sinks into the star's glow. It eases back over the menu camera's `blend`.
    haze = 0.15,
    -- The ship: the kind (`ShipKindDefs`) and the styles (`HullStyleDefs`) one is picked from.
    ship = {
        kind = "Frigate",
        styles = { "Industrial", "Ancient", "Crystalline" },
        -- Where it goes past the camera, in its radii: right, up and ahead of the camera.
        from = { 3.4, -1.7, -5 },
        to = { 2.6, -1.5, 13 },
        speed = { 26, 3 }, -- how fast it is there (radii over the time it takes): in, and before the jump
        bank = 25,        -- degrees it leans into the turn
        snap = 14,        -- how steeply the jump speeds up (it covers its way as exp(snap * time))
    },
    -- The menu's camera goes over to its first shot in so many seconds.
    blend = 7,
    -- A skip: the picture is as bright as the menu's, and the logo gone, after so many seconds.
    skip = 0.4,
}
