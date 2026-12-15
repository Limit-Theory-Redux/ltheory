# Planet climates

Every planet with a surface has a climate, solved once when it is generated (`Climate.solve`,
held by `CelestialComponents.Climate`). The climate covers:

- its surface temperature by latitude, as the mean through its year;
- how far that temperature swings through the year, on land and at sea;
- its ice line;
- how much of its surface can hold liquid water;
- how far its Hadley cells reach.

Giants have no surface, so they have no climate.

The plan is in issue #843: this summary first, then a climate map baked for the worlds being drawn
(temperature, wind and moisture), which the looks read.

## Inputs

The climate is solved from the planet's body and orbit (`ClimateInputs`):

- the star's light at its orbit, its albedo, its day, its year and its orbit's eccentricity;
- its radius and gravity;
- the share of its surface under its look's seas;
- three climate rules of its type's body (`Config/Gen/Rulesets/Shared/PlanetBodies`), drawn with an
  RNG of their own so they move no other draw:
  - `tilt`: degrees, its axis's tilt from its orbit's;
  - `pressure`: bar at its surface;
  - `greenhouse`: its air's infrared optical depth.

A world without air has neither pressure nor greenhouse. A tidally locked world's tides have stood
its axis upright.

The greenhouse is grey: the heat a surface at T gives out is σT⁴ / (1 + ¾τ), where τ is the
optical depth. Earth's τ is about 0.84, which turns its 255 K equilibrium into 288 K. Venus's is
about 140.

## The model

The model is a zonal energy-balance model (Budyko 1969, Sellers 1969, North 1975). It splits the
surface into 60 bands of equal area in x = sin(latitude). Each band:

- takes in the daily mean of its starlight, sampled through the year;
- gives heat back to space through the greenhouse;
- passes heat to its neighbours by diffusion, D·d/dx[(1 − x²) dT/dx].

The diffusion D sets how far the poles fall below the equator. It grows:

- with the air's pressure;
- with moisture: half of it is the wet part, which grows with the sea's share and with water
  vapour's pressure at the world's temperature (Clausius–Clapeyron);
- on a rotator, with the square of a slower day (Williams & Kasting 1997). It is held within 0.25
  to 4 times Earth's turn, the span that Ramirez 2023 fits.

At 1 bar, a day of 24 hours and Earth's moisture, D is 0.08 W/m²/K. That gives Earth's equator and
poles about 48 K apart. The albedo is the world's whole (Bond) albedo and is the same in every
band, so the model has one solution: the ice line is read from it, not fed back into it.

**The year's mean** comes from Newton's method on the full σT⁴, starting from each band's own
radiative equilibrium. It gives out the heat it takes in, to within a hundredth.

**The seasons** are each band's response to the first harmonic of its starlight, with the heat it
gives out taken as linear about its mean:

- Its land answers with its air's column (cₚ·p/g) and its ground's skin (thermal inertia 250, the
  mean for Mars).
- Its sea answers with a mixed layer of 50 m.
- Land and sea trade heat through the air at 6 W/m²/K per bar (North & Coakley 1979's land and sea),
  so a sea calms its land's seasons.

**A tidally locked world** is solved in the same bands, but about its substellar point instead of
its poles (Checlair et al. 2017, Haqq-Misra & Hayworth 2022). Its diffusion across the terminator,
1.0 W/m²/K at 1 bar, puts an Earth-aired aquaplanet's lit and dark halves about 90 K apart. That is
within what GCMs give for Proxima Centauri b (Turbet et al. 2016) and the THAI worlds.

**The Hadley cells** end where they become baroclinically unstable (Held 2000). Their reach grows as
the square root of the world's day over its radius, from Earth's 30 degrees.

## What it gives against what is known

`Gen/ClimateTest` checks the model against Earth, Mars and Venus:

| | Model | Observed |
|---|---|---|
| Earth mean | 287 K | 288 K |
| Earth equator, annual mean | 301 K | about 299 K |
| Earth poles, annual mean | 253 K | 255 K north, 224 K south |
| Earth Hadley cells | 30° | about 30° |
| Earth land range at 60°, a year | 45 K | 40 to 60 K |
| Mars mean | 214 K | about 210 K |
| Venus mean, pole to equator | 727 K, under 1 K | 737 K, a few K |

The test also checks orderings:

- a world tilted past 54° is warmer at its poles than at its equator through the year;
- an upright world has no seasons;
- a faster day chills the poles and narrows the Hadley cells;
- a locked world without air has a night at its inner heat's 35 K.

## Limits

- Each band holds the day's mean starlight. An airless or slowly turning world swings far about it
  through its day: the Moon runs from about 100 K to 390 K, which the summary does not give.
- Heat moves only by diffusion. Jets, monsoons and ocean currents are not in it. The climate map's
  wind (#843's later steps) is worked out from the temperature, not from the summary's transport.
- Dry worlds' contrasts are the least certain: Ramirez 2023 finds its 2D model within about 15 K of
  GCMs for them, against about 5 K for wet ones.
- Moons have no climate yet.
