-- A star's heat (Modules/CelestialObjects/Systems/StarHeatSystem): the light a ship gets near a star, its
-- flux, drains its shield and then its hull past a threshold, the HUD warns before that, and navigation
-- plans round the star.
--
-- The flux is L / d^2 in solar constants (the Sun's light at 1 AU): `L` the star's luminosity (the
-- Sun's 1), `d` the distance from its centre in AU. Each threshold is per luminosity: the larger of a
-- flux of its own and `perLuminosity` x L, so a bright star's threshold rises with it and its planets'
-- orbits (from 0.2 AU, where the flux is 25 L) stay cool. A threshold `F` lies at sqrt(L / F) AU from
-- the star; for a Sun-like star (L = 1) the warning starts at about 0.09 AU (20 of its radii), the
-- damage at about 0.07 AU (15 radii); past L = 4 at 0.18 and 0.14 AU, at every luminosity.
Config.game.starHeat = {
    -- The flux where the HUD warns, and where the damage starts
    warn   = { flux = 120, perLuminosity = 30 },
    damage = { flux = 200, perLuminosity = 50 },
    -- Damage a second at the damage threshold's flux x (1 + 1): it grows with the flux past the threshold,
    -- `perSecond` x (flux / threshold - 1), at most `maxPerSecond`. Shields first, then the hull.
    perSecond    = 25,
    maxPerSecond = 400,
    -- How often the ships are checked, a second (the damage is for the time since the last check)
    checksPerSecond = 4,
    -- Navigation: a star's heat is a zone of the warning's radius, its path cost per unit of path inside
    -- it on top of the plain route's, so the planner flies round it
    pathCost = 40,
}
