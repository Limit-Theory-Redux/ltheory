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

## The map

`ClimateMap` lays the summary over a cube of 32 × 32 cells a face, about 300 km a cell on an
Earth. It solves each cell's seasons over its own land and sea:

- **Land and sea.** Each cell's share of land comes from the world's own heights (`PlanetHeight`,
  4 × 4 read a cell), as does its land's mean height. A world without a terrain's heights (a deck)
  is land but for its seas' share.
- **The mean** is the summary's, at the cell's latitude (or its angle from a locked world's
  substellar point), at its sea's level. Its ground's height cools it by 6.5 K a kilometre where it
  is read.
- **The seasons.** Each cell's seasons are the first harmonic's answer, (B + iωC)T₁ − ∇·(D∇T₁) =
  −i(1 − α)S₁. C is its land's and its sea's heat capacity by its share of each. D is the
  summary's diffusion, three times over: the seasons' contrast of land and sea is carried on the
  winds, which the zonal mean's diffusion leaves out. With it, a Eurasia-sized continent's heart
  at 60° swings about 59 K a year (Siberia's is about 60 K), its coast 25 K and the open sea 8 K.
- **The solve.** It is Gauss–Seidel sweeps (over-relaxation diverges on this system), from each
  cell's own answer without its neighbours: about 160 sweeps. `ClimateMap.request` reads the
  heights from the GPU, then `update` solves a few sweeps a frame. A drawn world's map is solved on
  a worker instead (see Readers).
- **Determinism.** The solve runs on the CPU, so the same seed gives the same climate on every
  machine. Only the heights come from the GPU.

A cell's temperature through its year is mean + Re(T₁e^{iωt}), with t from its northern spring
equinox. `ClimateMap.textures` gives the map to shaders as two RGBA16F cubes, a texel a cell:

- **climate:** its mean at its sea's level (K), T₁'s real and imaginary parts (K), and its rain
  (mm a year);
- **wind:** toward its east and its north (m/s), how far it turns between its solstices, and the
  share of its rain about its June solstice.

`Gen/ClimateMapTest` draws an Earth-like world's maps to `screenshot/climate/`: its land, its
mean, June's and December's temperatures, its range through the year, its rain and its winds. It
checks:

- land swings over twice as far as sea at 45° to 65° N;
- a continent's heart swings further than its coasts;
- the tropics barely swing;
- the hemispheres' seasons are opposite;
- a locked world's map;
- the request against the map solved at once;
- the winds and rain (see Wind and Rain);
- its cubes against its map.

The terrain's land stands high: on that world its median is about 4 km above the sea, against a
few hundred metres on Earth. So its continents come out as cold plateaus.

## Wind

`ClimateWind` works a world's surface winds out from its climate rather than simulating them.

- **Cells.** A rotator's hemispheres each hold cells as wide as its Hadley cells reach (Held 2000):
  - Earth has three: Hadley, Ferrel and polar;
  - a faster or larger world has more;
  - a slow world has one, from equator to pole (Kaspi & Showman 2015).
- **Flow.** At the surface, air flows toward the equator in the first cell, away from it in the
  second, and so on. So it rises where cells meet (the ITCZ, the polar front) and sinks where they
  part (the subtropical highs, the poles).
- **Coriolis.** The spin turns air moving poleward to the east, and air moving toward the equator
  to the west:
  - the trades blow from the east;
  - the westerlies blow from the west;
  - air crossing the equator turns as a monsoon does.

  The turn is 65° on Earth's 24-hour day. It weakens on slower days and fades within 10° of the
  equator.
- **Seasons.** The whole pattern follows the season's thermal equator: the latitude where the map's
  zonal mean is warmest, within the world's tilt.
- **Strength.** The winds' strength (7 m/s on Earth) grows with the pole-to-equator contrast and
  fades in thin air.
- **Mountains** take up to 60% of a wind's climb out of it, turning it along their slopes.
- **Locked worlds.** A tidally locked world's surface air flows toward its substellar point.

East is the way the surface turns (the spin about +y).

## Rain

`ClimateRain` carries water vapour on the winds from cell to cell and rains it out, solved to a
steady state at each solstice. Each cell's column W (mm) balances what comes in against what leaves:

- **Saturation.** A column holds at most 35 mm at 288 K, 7% more per kelvin (Clausius–Clapeyron),
  and less over high ground (water vapour's scale height is about 2 km).
- **Evaporation.** Its sea evaporates by the bulk formula: 8 mm a day into dry air at 288 K with
  Earth's winds. That is faster in warmer air, with more wind and into drier air, and a tenth as
  much through ice.
- **Recycling.** Land gives back 40% of the rain that falls on it.
- **Mixing.** The weather's eddies mix vapour between cells, at an eddy diffusivity of 10⁶ m²/s.
- **Rainfall.** It rains by the column's relative humidity, steeply: P ∝ e^15.6r (Bretherton et al.
  2004). There is more rain where air rises (where winds meet, and up slopes) and less where it
  sinks. Past saturation, all the excess falls.

Each cell's balance is solved by a bracketed Newton's method, in Gauss–Seidel sweeps that
alternate direction. Air that climbs a range comes down its far side dry: a rain shadow. A world
without seas has no rain.

On an Earth-like world it gives about 1000 mm a year in all:

| Latitudes | Model | Earth's zonal means (Earth's are smoother) |
|---|---|---|
| ITCZ | about 4000 mm | about 2000 mm |
| Subtropics | about 250 mm | |
| 40° to 60° | about 1100 mm | |
| Poles | near none | |

The ITCZ is narrower and wetter than Earth's because the zonal mean moves only about ±5° with the
seasons, so its rain is not spread.

## Readers

A drawn world's map shades its surface (`PlanetClimate`):

1. Its heights are read back from the GPU when it is drawn (`ClimateMap.request`).
2. Its cells' land and heights are found a face a frame.
3. Its seasons, winds and rain are solved on a worker (`ClimateWorker.lua`), which writes its cubes'
   texels to a file.
4. The cubes are given to its material (`PlanetMaterials.climate`) and kept with its climate, so
   drawing it again reuses them.

Until they come, and on a world without a map, the material shades it as before. Only planets with a
terrain have a map, and a tidally locked world's waits until its drawing faces its star the way its
map does.

The material reads its climate where it shades (`include/planet_climate`). Each pixel's own height
cools the cell's sea-level temperatures by the lapse rate, so mountains are colder than the cell
round them:

- **Plants.** On a world with plants (its look's `plants`), they cover the ground where it is wet
  and warm enough; elsewhere its palette's `dry` ground shows, or its highland scrub where it is
  cold.
  - *Wet enough* is rain against the potential evapotranspiration, from Holdridge's life zones
    (Holdridge 1967): 58.93 mm a year for each degree of biotemperature, the year's mean of the
    temperature held between 0 and 30 °C. Forest grows where the rain is past it, grass and
    shrubs down to a quarter of it, and desert lies below an eighth.
  - *Warm enough* is a warmest season past 10 °C, the tree line (Köppen's polar climates; Körner
    2012). Tundra's sparse cover goes down to 0 °C.
- **Ice and snow.** On a world with seas, whose water snow needs:
  - ice sheets where even the warmest season stays below freezing (Köppen's EF) and any snow falls;
  - snow lying where it is freezing at the season and 30 mm a year or more falls;
  - sea ice where the sea's surface is below −1.8 °C, sea water's freezing point: white under snow, bare and
    blue-grey where less than some 250 mm a year fall.

  A dry world keeps its look's polar caps.
- **Clouds.** The look's cover is weighted by the rain: from 0.45 of it where it is driest to 1.4
  where it is wettest. That follows the satellite cloud climatology (ISCCP): over 80% cover along
  the ITCZ and the storm tracks, under 30% over the great deserts.

The season is the material's `season`, 0 until the year turns in time (#843's last step).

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
  wind is worked out from the temperature, not from the summary's transport.
- Dry worlds' contrasts are the least certain: Ramirez 2023 finds its 2D model within about 15 K of
  GCMs for them, against about 5 K for wet ones.
- Moons have no climate yet, and a tidally locked world's map does not yet shade it.
- Clouds follow the rain only: the low decks over cool subtropical seas (stratocumulus), cloudy
  though dry, are thinner than they should be.
- The map's seasons mix land and sea within a cell of a coast by their shares, and spread by
  diffusion alone: the winds do not yet carry a sea's mildness inland.
- The winds are worked out, not simulated: no jets, storms or ocean currents, and the thermal
  equator moves with the zonal mean only, not further over continents as monsoons do.
