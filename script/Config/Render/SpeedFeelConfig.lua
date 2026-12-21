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
--   well    0..1  how deep the ship is in a gravity well (GravityWellSystem)
local Units = require("Shared.Units")

Config.render.speedFeel = {
    -- The Settings' defaults: every cue on, strength 100%
    settings = {
        fov = true, shake = true, radialBlur = true, aberration = true,
        vignette = true, travelDrive = true, dust = true,
        intensity = 1.0,
        shakeIntensity = 1.0,
    },
    -- Field of view, degrees added to the setting
    fov = {
        flight     = 6,
        boost      = 16,
        travel     = 20,
        boostKick  = 8,   -- a push that swells in and dies away when boost starts
        travelKick = 14,  -- ... when the travel drive engages
        kickDecay  = 3.0, -- 1/s, how fast a kick dies away
        spring     = 6.0, -- 1/s, the spring the offset follows the speed and
                          -- kicks with: it eases in and out, never steps
                          -- (lower is softer and slower)
    },
    -- The boost key (all or nothing) eased in and out before it drives the
    -- shake and aberration; 1/s, lower is softer
    boostEase = { omega = 7.0 },
    -- Camera shake (CameraShake): steady rumble 0..1, kicks add trauma 0..1.
    -- The shake moves with the square of these.
    shake = {
        boostRumble  = 0.4,  -- while boosting
        chargeRumble = 0.45, -- at the end of the charge (grows with it)
        travelRumble = 0.25, -- while the travel drive is active
        boostKick    = 0.35, -- rumble added by the boost kick (eased, not a trauma spike)
        travelKick   = 0.7,  -- when the drive engages
        dropKick     = 0.45, -- when it drops out
    },
    -- Event-driven camera impulses (CameraImpulse): trauma profiles, cooldowns,
    -- soft caps, and world-space distance falloff (matching Sfx.playExplosion).
    impulses = {
        shieldHit = {
            baseTrauma   = 0.08,
            damageTrauma = 0.14,
            damageRef    = 60,
            maxSingle    = 0.28,
            minGap       = 0.08,
            cap          = 0.55,
        },
        shieldBreak = {
            trauma = 0.36,
            minGap = 0.40,
            cap    = 0.72,
        },
        hullHit = {
            baseTrauma   = 0.18,
            damageTrauma = 0.24,
            damageRef    = 60,
            maxSingle    = 0.48,
            minGap       = 0.10,
            cap          = 0.78,
        },
        explosion = {
            defaultSizeClass = "medium",
            falloffExponent  = 1.35,
            minGap           = 0.09,
            cap              = 0.85,
            bySizeClass      = {
                small   = { trauma = 0.28, refDist = Units.km(147), maxDist = Units.km(825) },
                medium  = { trauma = 0.44, refDist = Units.km(189), maxDist = Units.km(975) },
                large   = { trauma = 0.62, refDist = Units.km(231), maxDist = Units.km(1125) },
                capital = { trauma = 0.85, refDist = Units.km(280), maxDist = Units.km(1300) },
            },
        },
        debrisImpact = {
            baseTrauma   = 0.14,
            damageTrauma = 0.28,
            damageRef    = 40,
            maxSingle    = 0.46,
            minGap       = 0.12,
            cap          = 0.72,
        },
        jumpDepart = {
            trauma = 0.55,
            minGap = 0.5,
            cap    = 0.80,
        },
        jumpArrive = {
            trauma = 0.45,
            minGap = 0.5,
            cap    = 0.75,
        },
        abilityKick = {
            trauma = 0.24,
            minGap = 0.25,
            cap    = 0.50,
        },
        abilityPulse = {
            trauma = 0.28,
            minGap = 0.25,
            cap    = 0.55,
        },
        abilityLight = {
            trauma = 0.14,
            minGap = 0.25,
            cap    = 0.40,
        },
        hazardPulse = {
            trauma = 0.22,
            minGap = 0.50,
            cap    = 0.55,
        },
    },
    -- The radial effects (blur, the travel drive's tunnel, the dust parting
    -- round its ring) fade in as the view turns to look along the ship's
    -- motion: from this cosine between the two (fully at the second). From
    -- the side only the dust's parallel streaks show.
    facing = { 0.35, 0.85 },
    -- Radial blur from where the ship is heading on screen: added to the post
    -- setting's strength (capped at 1), and it lengthens the streaks
    -- (RenderCoreSystem, MOTION_BLUR_REACH)
    radialBlur = {
        boost  = 0.5,
        travel = 0.6,
    },
    -- Chromatic aberration: disabled during travel drive (warp uses pure
    -- metric lensing & vignette distortion without RGB splitting)
    aberration = {
        boosting = 0.8,
        travel   = 0.0,
    },
    -- A round vignette on top of the post setting's (0..1, 1 = black edges)
    vignette = {
        boost  = 0.25,
        travel = 0.24,
        well   = 0.22, -- at the bottom of a gravity well (its depth, eased)
    },
    -- The travel drive overlay (filter/traveldrive.glsl): ring + star streaks
    travelDrive = {
        gain  = 0.5,
        ahead = 4,   -- the ring sits this many ship radii in front of the nose
        size  = 1.2, -- and is this many ship radii wide (its radius)
        minRadius = 0.07, -- never smaller on screen (share of its height): a
                          -- chase camera far behind still shows a ring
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
    -- First person: the camera is in the ship and the middle of the view is
    -- where you look; these multiply the travel overlay, the radial blur and
    -- the ring's size on screen (and with it the dust's bubble)
    firstPerson = {
        travelDrive = 0.4,
        radialBlur  = 0.6,
        ring        = 0.8,
    },
    -- Space dust (SpaceDustEntity). Speeds in multiples of the ship's max
    -- speed; a layer with `fadeIn` fades in between those two speeds.
    dust = {
        streakTime = 0.05, -- seconds of motion a streak shows
        -- How much shows at rest (x the opacity), rising to all of it at
        -- `fullAt` x max speed: dust is there to show motion, not to speckle
        -- a still view
        restOpacity = 0.2,
        fullAt      = 0.9,
        layers = {
            -- Close specks, from rest through boost and into travel mode
            -- (cube 3 km wide); they move at up to 5x max speed
            { cell = 0.3, count = 550, widthPx = 1.15, color = { 0.17, 0.18, 0.21 },
              maxSpeed = 5 },
            -- Far specks that join when the travel drive takes off (30 km)
            { cell = 3.0, count = 500, widthPx = 1.3, color = { 0.24, 0.25, 0.30 },
              maxSpeed = 25, fadeIn = { 3.5, 6 } },
        },
        -- Travel mode: long, bright streaks, pushed aside around the ship by
        -- the drive (all grow with `travel`)
        travel = {
            bubbleRadius = 1.3, -- around the drive's ring: x its radius on screen
            curl         = 40,  -- degrees the bubble turns the dust around the ship (0: straight out)
            streakCells  = 0.6, -- streak length, in cubes
            brightness   = 1.8, -- x the colour
            width        = 1.25, -- x the width
        },
    },
}
