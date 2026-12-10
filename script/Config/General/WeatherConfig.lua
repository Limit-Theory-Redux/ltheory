-- Space weather (Modules/Weather): ion storms, dense clouds of charged nebula gas that form in the
-- open space between a system's stations. Inside one the fog thickens and lightning runs through
-- it, sensors and the HUD lose the picture, travel drives can't reach their speed and the ship is
-- pushed off its line; navigation plans around them and captains price the risk of a route through
-- one (Shared/Economy/JobPlanner), and the stations cut off by one bid more for what they need.
Config.game.weather = {
    -- Storms per system, when there are stations to lie between
    storms = 3,
    -- A storm's radius, as a share of the distance between the two stations it lies between
    radiusShare  = { 0.16, 0.26 },
    -- ... and the gap kept between its edge and either station, as a share of that distance
    stationGap = 0.12,
    -- How bad a storm is (0..1): scales everything below
    severity = { 0.5, 1.0 },
    -- How long a storm lasts and how long the sky stays clear of it after, in simulated seconds:
    -- a storm grows in over `rampS`, rages, dies down over `rampS` and forms again elsewhere
    lifeS  = { 1800, 3600 },
    rampS  = 120,
    clearS = { 300, 900 },

    -- Navigation: a storm's path cost (per unit of path inside it, at full severity) on top of the
    -- plain route's, so the planner flies round one unless the way round is much longer
    pathCost = 6,
    -- Travel drives inside a storm reach at most this share of their speed (at full severity, the
    -- middle of the storm), and are pushed sideways by up to `deflect` of their thrust
    driveCap = 0.08,
    deflect  = 0.35,
    -- A virtual ship's leg through a storm is slowed as a flown ship's would be: the share of the leg
    -- inside a storm takes 1 / this longer
    virtualSlow = 0.25,

    -- Lightning: strikes per second at full severity, and each strike's flash
    strikesPerS = 1.5,
    flashS      = 0.45,
    -- Sensors and the HUD: the interference at a storm's centre (0..1), and how far out of its edge
    -- it reaches, as a share of the radius
    interference = 0.85,
    interferenceReach = 0.35,

    -- The look (linear colours): the cloud's own glow, the lightning's light
    tint      = { 0.42, 0.22, 0.95 },
    lightning = { 0.75, 0.85, 1.0 },
    -- How thick the cloud is: optical depth across its middle
    density   = 10.0,

    -- The economy: captains weigh a storm on a route as `risk` x its severity (beside the danger of
    -- hotspots), and a station within `premiumReach` radii of a storm's centre bids up to `premium`
    -- more for what it needs
    risk = 2.5,
    premium = 0.35,
    premiumReach = 2.0,
}
