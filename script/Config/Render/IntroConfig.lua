-- The intro played once at the start, before the main menu (`UI/Intro`, doc/script/intro.md).
Config.render.intro = {
    -- When each thing happens, seconds from the first picture. They fall on the music (`music`): it steps up
    -- at 4.5, 6.8, 9.7 and 11.6 s, and its bass comes in at 12.95 s.
    at = {
        fadeIn    = 1.8,  -- the picture is out of the black
        sunrise   = 6.7,  -- the star clears the planet's edge
        rest      = 10.2, -- the camera has drawn back and stands still
        ship      = 9.4,  -- a ship passes the camera
        spool     = 11.4, -- its travel drive charges
        jump      = 12.2,
        arrive    = 12.95, -- it is at the planet, and the logo's large body lights up there
        orbit     = 13.3, -- the logo's orbit is drawn from there round to its start
        arcs      = 14.3, -- the four arcs inside it
        orbitDone = 14.6,
        name      = 15.0, -- the mark moves up to make room for the name..
        moveUp    = 1.3,  -- ..in so many seconds
        letters   = 15.5, -- LIMIT THEORY
        redux     = 16.5,
        nameDone  = 17.2, -- all of the logo shows
        splash    = 17.8, -- it is the splash now, and waits for a press
    },
    -- The splash's line: so many seconds after the splash starts, it comes in over `seconds`; it is gone
    -- `gone` after the press.
    prompt = { after = 0.6, seconds = 1.2, gone = 0.3 },
    -- The way from the splash into the menu, seconds: the name goes to its place there.
    leave = 1.6,
    -- The game's own menu theme starts so many seconds in, past its long quiet beginning; another theme that
    -- the player has picked starts at its beginning. `fade` is how long it takes to come up, seconds.
    music = { from = 21.64, fade = 1.5 },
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
    dim = 0.85,
    -- The strength of the space haze meanwhile, where the player's own setting is not thinner still. The haze
    -- shines round the star, and as the glow adds up over all the way it reaches, a tenth of the usual strength
    -- still fills the sky with it and the planet sinks into it. It eases to the menu's (`cinematic.attractLook.haze`)
    -- over the menu camera's `blend`.
    haze = 0.001,
    -- The ship: the kinds (`ShipKindDefs`), the styles (`HullStyleDefs`) and the ways past the camera one of
    -- each is picked from, by the system's seed.
    ship = {
        kinds = { "Fighter", "Bomber", "Hauler", "Miner", "Frigate",
            "Corvette", "Destroyer", "Cruiser", "Battleship", "Dreadnought", "Freighter",
            "Tanker", "ContainerShip", "BulkFreighter", "MiningBarge", "IndustryShip" },
        understudy = "Fighter", -- the kind that flies instead when the picked one's hull isn't made in time
        styles = { "Industrial", "Ancient", "Alien", "Crystalline" },
        -- Where it goes past the camera, in its radii (right, up and ahead of the camera), and the degrees it
        -- leans to the left in its turn.
        passes = {
            { from = { 3.4, -1.7, -5 }, to = { 2.6, -1.5, 13 }, bank = 25 },    -- low on the right
            { from = { 3.0, 2.2, -5 }, to = { 2.4, 1.7, 13 }, bank = 32 },      -- over the right shoulder
            { from = { -3.4, -2.0, -5 }, to = { -1.8, -2.4, 13 }, bank = -22 }, -- low on the left
            { from = { 0.7, -2.6, -5 }, to = { 1.4, -2.2, 13 }, bank = 14 },    -- right under the camera
        },
        speed = { 26, 3 }, -- how fast it is there (radii over the time it takes): in, and before the jump
        snap = 14,        -- how steeply the jump speeds up (it covers its way as exp(snap * time))
    },
    -- The menu's camera goes over to its first shot in so many seconds.
    blend = 7,
    -- A skip cuts to the splash through black: so many seconds out of the picture, and back into it.
    cut = { out = 0.2, back = 0.6 },
}
