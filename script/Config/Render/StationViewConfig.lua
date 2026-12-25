-- The station view (Modules/Cameras: StationViewSystem, StationOrbit): the camera that circles the
-- station the player's ship is docked at. Distances are in radii of the station unless said otherwise.
Config.render.stationView = {
    fov = 38,              -- vertical, degrees: a longer lens than flight's, so the station keeps its weight
    distance = 2.9,        -- from the station's middle, when the view opens
    minDistance = 1.35,    -- the nearest and the farthest the wheel goes
    maxDistance = 8,
    -- Where the station sits, shares of the half-frame off its middle (+ right, up): between the
    -- menu at the left and the narrower list of ships at the right
    frameOffset = { 0.1, 0.02 },
    driftSpeed = 1.4,      -- degrees a second the camera goes round by itself
    -- Slow rise and fall on top of the drift: degrees of pitch and share of the distance, and their periods
    sway = { pitch = 2.5, pitchPeriod = 71, distance = 0.04, distancePeriod = 97 },
    -- The heights (degrees above the station's middle) the opening shot is picked from
    pitches = { -7, 6, 15 },
    pitchLimit = 72,       -- the highest and lowest the player turns it, degrees
    dragDegrees = 150,     -- a drag over the window's height turns this many degrees
    stickDegrees = 70,     -- the gamepad's right stick, degrees a second at full tilt
    zoomStep = 0.12,       -- a wheel notch changes the distance by this share
    resumeAfter = 1.2,     -- seconds after the player lets go that it drifts on
    -- The glides, seconds: from the flight view, more by how far round the station it goes (per half
    -- turn), and back to the ship
    glideIn = 5.5, glideInTurn = 2.5,
    glideOut = 5.5, glideOutTurn = 1.5,
    -- Out of a cave the camera backs along its path first, this fast at most (metres a second)
    caveSpeed = 160,
}
