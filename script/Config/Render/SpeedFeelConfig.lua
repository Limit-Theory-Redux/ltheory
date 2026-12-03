-- Speed feel: what flying, boosting and travel mode do to the view
-- (SpeedFeelSystem), in every game. The player switches each cue and sets the
-- strength in Settings > Graphics > Speed Effects (GameState.render.speed*,
-- saved in user.ini; `settings` below are their defaults). The Speed Feel
-- Test scenario switches them with numpad keys for a try, without touching
-- the settings. All values below are at strength 1.
--
-- What drives the cues (see SpeedFeelSystem):
--   flight  0..1  speed from 0 to the ship's max speed
--   boost   0..1  speed from max to boost speed (3x max)
--   boosting 0..1 the boost key, while the travel drive is off
--   charge  0..1  the travel drive charging
--   travel  0..1  the travel drive's multiplier on a log scale, 1 at the
--                 open-space cap (Config.game.travelDrive.maxSpeedByZone)
Config.render.speedFeel = {
    -- The Settings' defaults: every cue on, strength 100%
    settings = {
        fov = true, shake = true, radialBlur = true, aberration = true,
        vignette = true, travelDrive = true, dust = true,
        intensity = 1.0,
    },
    -- Field of view, degrees added to the setting
    fov = {
        flight     = 6,
        boost      = 16,
        travel     = 20,
        boostKick  = 8,   -- a short push when boost starts
        travelKick = 14,  -- ... when the travel drive engages
        kickDecay  = 3.0, -- 1/s, how fast a kick dies away
        smoothing  = 4.0, -- 1/s, how fast the offset follows the speed
    },
    -- Camera shake (CameraShake): steady rumble 0..1, kicks add trauma 0..1.
    -- The shake moves with the square of these.
    shake = {
        boostRumble  = 0.4,  -- while boosting
        chargeRumble = 0.45, -- at the end of the charge (grows with it)
        travelRumble = 0.25, -- while the travel drive is active
        boostKick    = 0.35,
        travelKick   = 0.7,  -- when the drive engages
        dropKick     = 0.45, -- when it drops out
    },
    -- Radial blur from where the ship is heading on screen: added to the post
    -- setting's strength (capped at 1), and it lengthens the streaks
    -- (RenderCoreSystem, MOTION_BLUR_REACH)
    radialBlur = {
        boost  = 0.5,
        travel = 0.9,
    },
    -- Chromatic aberration: added to the post setting's strength (capped at
    -- 1), and it widens the colour split towards the edges
    aberration = {
        boosting = 0.8,
        travel   = 0.8,
    },
    -- A round vignette on top of the post setting's (0..1, 1 = black edges)
    vignette = {
        boost  = 0.25,
        travel = 0.45,
    },
    -- The travel drive overlay (filter/traveldrive.glsl) and the dust's bubble: a point in front of
    -- the ship and a circle round it (the "ring", which is not drawn) the dust streams round
    travelDrive = {
        gain  = 0.7,
        ahead = 4,   -- the ring sits this many ship radii in front of the nose
        size  = 1.2, -- and is this many ship radii wide (its radius)
        minRadius = 0.07, -- never smaller on screen (share of its height): a
                          -- chase camera far behind still keeps the dust off the ship
        -- How space bends round the way the ship flies (filter/traveldrive.glsl): 1 lens tunnel,
        -- 2 vortex, 3 refraction, 4 squeeze, 0 none (LTHEORY_WARP_STYLE overrides it for a run)
        warpStyle = 3,
        warpFullMult = 150, -- the drive multiplier at which it bends fully
    },
    -- Leaving travel mode: "expand" = the ring and the bubble grow and fade,
    -- with a blink as the drive drops; "collapse" = they shrink to a point,
    -- then a blink (the scenario's Numpad 8 switches)
    travelExit = {
        style     = "expand",
        duration  = 0.6,  -- seconds the expand or collapse takes
        expandTo  = 3.0,  -- x the ring's size at the end of an expand
        blink     = 0.6,  -- the blink's brightness (0: none)
        blinkTime = 0.12, -- seconds for the blink to fade
    },
    -- The travel drive spooling up over the picture (filter/traveldrive.glsl): the picture
    -- shimmers round the ship
    travelBend = {
        charge = 1.0,     -- the shimmer's strength at a full charge
    },
    -- Third person: under the drive only this much of the radial blur is left (the ship and its
    -- gas stay sharp; the warp round them shows the speed), and space bends round the ship at
    -- `warp` of the warp's strength (gently, not across the whole view)
    thirdPerson = {
        travelBlur = 0.15,
        warp       = 0.3,
    },
    -- First person: the camera is in the ship and the middle of the view is
    -- where you look; these multiply the travel overlay, the radial blur and
    -- the ring's size on screen (and with it the dust's bubble)
    firstPerson = {
        travelDrive = 1.0,
        radialBlur  = 0.25,
        ring        = 0.8,
        dust        = 0,   -- of the dust's stream under the drive (the view has its own look)
        -- How the view looks under the drive (filter/traveldrive.glsl): 1 canopy flow and glass,
        -- 2 glowing ribbons, 3 drifting motes, 4 colour shift, 0 none
        -- (LTHEORY_WARP_FP_STYLE overrides it for a run)
        warpStyle   = 1,
    },
    -- Space dust (SpaceDustEntity). Speeds in multiples of the ship's max
    -- speed; a layer with `fadeIn` fades in between those two speeds.
    dust = {
        streakTime = 0.05, -- seconds of motion a streak shows
        -- Third person: streaks converge on where the ship is heading; between
        -- these speeds the dust moves on screen until they come from the ship
        fromShip = { 0.25, 1.0 },
        layers = {
            -- Close specks, from rest through boost and into travel mode
            -- (cube 3 km wide); they move at up to 5x max speed
            { cell = 0.3, count = 1100, widthPx = 1.6, color = { 0.3, 0.32, 0.38 },
              maxSpeed = 5 },
            -- Far specks that join when the travel drive takes off (30 km)
            { cell = 3.0, count = 800, widthPx = 1.8, color = { 0.34, 0.36, 0.42 },
              maxSpeed = 25, fadeIn = { 3.5, 6 } },
            -- Fine motes, a dense stream that only the travel drive shows (10 km)
            { cell = 1.0, count = 3000, widthPx = 1.0, color = { 0.3, 0.32, 0.38 },
              maxSpeed = 12, fadeIn = { 4, 8 } },
        },
        -- Travel mode: long, fine streaks in the drive's colours (include/travel_palette), pushed
        -- aside around the ship by the drive (all grow with `travel`): a wind tunnel round it
        travel = {
            bubbleRadius = 1.3, -- around the drive's ring: x its radius on screen
            curl         = 40,  -- degrees the bubble turns the dust around the ship (0: straight out)
            streakCells  = 0.6, -- streak length, in cubes
            brightness   = 1.1, -- x the colour
            width        = 0.8, -- x the width
            left         = 0,   -- of the stream left under the drive in third person (the
                                -- warp and the ship's sheath show it); first person: firstPerson.dust
        },
    },
}
