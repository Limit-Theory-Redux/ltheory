# The map

The in-game map (M) is one instrument for the star system the player is in and the galaxy around it: a
hologram over an empty, dark field, turned and zoomed like a model on a table. Zooming out from the
system's orbits, the system shrinks into its star on the galaxy map; zooming into a star goes back
down. Map modes recolour the same picture by what is known of the galaxy: who owns it, where its
wealth and trade are, where it is dangerous.

Code: `script/Modules/Map` (the instrument, its camera, its modes and its renderer), shaders
`res/shader/{vertex,fragment}/map/*.glsl`.

## What it improves on

The original Limit Theory showed its systems as a glowing, layered hologram: light added to light,
points with halos, lines of light between them. This map keeps that look and fixes what made such
maps hard to use:

- **One map, not two.** The system and the galaxy are the same camera at different distances, with
  a continuous zoom between them, from the galaxy down to a ship's hull. Nothing switches screens.
  The galaxy's lines, names and panels stay until the system's disc almost fills the screen's height
  (`MapView:systemSize`), and come back when it is under two thirds of it; the system's planets and
  orbits show well before.
- **Depth reads.** A 3D galaxy is hard to read from points alone. Every system stands on a faint
  stalk down to the galactic plane, the plane has a grid that fades out with distance, far things are
  dimmer than near ones, and points keep a minimum size so nothing vanishes.
- **Labels never pile up.** Labels are placed by priority (selection, hover, the player's system,
  capitals, the largest systems), each only where it doesn't overlap a label already placed. An unknown
  signal under a body's or a field's name shows its mark alone, unless it is selected.
- **The jump lines say what can be flown.** A line between two systems looks as the mode makes it
  while the player knows the gates at neither end (they are and have been in neither; with discovery
  off all are known). Known, a link with working gates stands clear, one without a gate is faint and
  dashed, and a damaged, closed, derelict or unfinished gate shows in its state's colour; the legend
  keys the looks on the map. Wild links keep the mode's look. The lines show as long as the galaxy's
  view does, close up too, and fade out as it changes to the system's; a planned route's lines stay.
- **Modes are data.** A mode is a definition that colours systems and links; the renderer does not
  know any mode. Switching modes cross-fades between the two colourings.
- **Space is owned, not just dotted.** As strategy maps draw it, a faction's space is a territory on
  the galactic plane: a muted wash of its colour, a bright border where it meets another or runs out,
  its name across it. In 3D the territory rises through the galaxy's slab as tinted glass, so a
  three-dimensional galaxy reads as owned space too.
- **2D and 3D on the fly.** X (or the 2D/3D buttons) eases the whole map flat onto its plane, seen
  from above, or raises it back: heights, drop lines, orbits' tilts and volumes all follow one value.
- **Find things.** Every mode's legend is a filter: a click on an entry (a faction, a wealth band, a
  resource) keeps its systems in front and steps the rest back. `/` searches systems and factions by
  name; Enter flies to the best match. A click on a faction's space selects the faction.

## Scale

The galaxy is measured in light years (`GalaxyGraph`), a star system in game units. The map draws
the system the player is in at the galaxy position of its star, scaled so its outermost orbit is a
fraction of the typical link length (`Map.systemScale`): an exaggerated scale, so the system and its
neighbours fit in one view and the zoom between them stays short. Every layer is drawn relative to
the camera's eye (positions are subtracted in Lua's doubles), so a moon beside its planet holds still
at the deepest zoom while the galaxy is a thousand light years across.

The map first opens centred on the player's ship; opened again, it shows what it did when it was closed.
What the view looks at is `Modules/Map/MapFocus.lua`'s:
a selected body or ship is followed from where the view is, without a jump, until a pan or another
selection lets it go. A Ctrl + click also brings it to the middle, at the zoom the view has but no
nearer than the body's closest. The wheel closes on the selection and draws it to the middle, wherever the cursor
is. A body, ship or mark gives way to another system pointed at in the galaxy, which the wheel then closes
on. With nothing selected it closes on the mark under the cursor, else on the point under the cursor
(on the active plane, the ecliptic or the galaxy's middle plane), which keep their place on the screen
(`MapCamera:hold`), and zooming out keeps following. On Command, where the ships picked stay selected, the wheel
closes on the selection only while the view is focused on it (`MapView:isFocusedOn`: it goes along with it, in the
middle, as after F or a double click); else it zooms to the cursor, in and out. A galaxy system counts as the
selection only while the galaxy shows. During a flight the wheel changes how close the flight ends, and the flight goes on. A
selection that is gone (a ship destroyed or out of contact) is deselected at the next scan, and a selected
search area moves as a scan narrows it.

The closest zoom follows what the view follows or closes on (`MapView:nearest`): just outside a body's
hull (1.4 of its radii), else, also in an ore field or a search area, about a small ship's length from the
focus. A view that is closer already is not pushed out. Flying the
view to a station or a ship stops at five of its radii, where its model fills about half the view;
to a planet or moon at eight, or wide enough for what orbits it. A station's or a ship's glyph grows
with it only to 24 pixels; over the rendered scene it fades out as the model grows past that.

How much of each layer shows follows the camera's distance to its focus:

| Distance | What shows |
|---|---|
| above ~40 system radii | the galaxy: systems, links, haze, the galactic grid |
| ~8–40 system radii | the system's orbits fade in round its star; the galaxy stays |
| below ~8 system radii | the system: orbits, bodies, stations, ships; the galaxy's point of this system is gone |

The system lies on its plane (the star's): a lit disc out to its outermost orbit, and every planet,
moon, station and ship stands on a drop line to the plane, with a footprint ring where it lands
(ships, which are many, have the line only).

Ships at a station (in a port, or holding within three of its radii) lie under its mark: the station
counts them, in its label ("Power Plant 1 · 3 ships") and in its panel's "Ships here" row. The
player's ship is always labelled ("You", on the left of its mark, so the body it is at keeps its
name on the right).

## Views

R (or the buttons at the top right) picks what lies under the hologram in the system:

| View | What |
|---|---|
| Hologram | the hologram alone, over its own dark field |
| Overlay | the system's rendered scene through the map's camera (the game's field of view, so they line up), the hologram over it at reduced strength |
| Rendered | the rendered scene, with only the orbits, labels, glyphs of stations and ships, and the controls over it |

The scene exists only for the player's system, so zoomed out to the galaxy every view is the
hologram, and the scene fades in as the view changes over to the system.

What is under the cursor (`Modules/Map/MapPick`) is what a click selects, a double click flies to and the
wheel closes on. A star, planet or moon is all of its drawn disc. Everything else is a mark: the nearest
middle within 16 pixels, where a body wins at about the same spot and a ship gives way to a station. On a
disc larger than that, a station, a field or a signal is still picked on its own mark, and a small moon or
a rock on itself when it is in front; the wheel takes a ring in front of the disc, and on the Command tab a
box can start on it.

## Drawing

Everything is drawn into the UI pass, additively (light over a dark field), so draw order does not
matter and no depth buffer is needed. The rocks of belts and rings seen up close are the exception:
their meshes are drawn into a layer of their own that has depth (`MapRenderer:drawRocks`, before the UI
pass), which is then added like the rest. A mode's areas are instances of a grid bent onto closed bodies
("Areas" below), and the orbits a strip of segments. For all else there is one mesh, a unit quad. All of
them are drawn instanced (`pass:drawInstancedIndices`): an instance's index picks its data from a data
texture (`RGBA32F`, read with `texelFetch`).

| Layer | Instances | Shader | Data |
|---|---|---|---|
| backdrop | one full-screen quad | `map/backdrop` | a vignetted deep field, faint scan lines |
| grid | one plane quad | `map/grid` | rings and spokes round the grid's centre, decade spacing blended by zoom, faded by distance; zoomed in, the quad lies under the focus and the pattern's phase there is worked out in doubles |
| haze | per system | `map/haze` | a wide soft glow in the mode's colour: territory, wealth or danger as clouds |
| links | per link | `map/line` | quads expanded in screen space between two systems, with a glow, flow dashes and pulses |
| stalks | per system | `map/line` | from a system down to the plane, with a tick where it lands |
| points | per system | `map/point` | a core, a halo and a ring (capital, contested, selected), sized in pixels, dimmed with distance |
| territory | per system, once a change of claims | `map/territory`, `map/territory_line` | each claiming system's cell as a polygon (`Render/Territory`: its claim's disc, cut where another system is nearer), and its borders; drawn into a top-down texture for the volumes |
| territory floor | one instance per triangle and per border | `map/territory`, `map/line` | a muted fill, borders as lines as wide in pixels at every zoom |
| territory volumes | one full-screen quad | `map/volume` | a short march through the galaxy's slab reading the territory texture: tinted glass, brighter walls |
| drop lines | per body | `map/stalk` | from a body down to its system's plane |
| orbits | per orbit | `map/orbit` | circles (inclined, round their parent) as screen-space lines; close up, built from the point nearest the focus, worked out in doubles |
| bodies | per body | `map/body` | stars with a corona, planets as hologram spheres (lit side, rim, latitude lines), stations and ships as glyphs |
| rocks up close | per rock, at most 32 a frame | `map/rock`, then `map/rock_layer` | the rock's own mesh and turning (`AsteroidFieldSystem.rockShape`): lit from the star, a bright rim, level lines once it is large; the layer is made when rocks first come into view |

A star, planet or moon is a sphere in perspective, not a disc: its quad is the screen's box round
its outline, and the fragment shader casts the eye's ray at it. Off the view's axis a sphere's
outline is an ellipse, larger and farther out than a disc of its radius at its depth, and near a
planet that is most of what the screen shows; the rendered scene draws it so, and the hologram lies
on it.

The galaxy's texture holds, per system, its position and base size and the current mode's style
(colour, ring, haze, size); per link, its two systems and its style. A mode switch rewrites the
styles into the second of two textures and the shaders blend from the old to the new. The system's
texture is rewritten every frame (bodies and ships move), at most a few thousand texels.

Glow and haze weaken as a galaxy grows (with the square root of its size), so a thousand systems on
screen add up to light, not to white.

Costs: one draw call per layer, a few KB uploaded per frame, no per-system work in Lua except the
labels' projections (one pass over the systems a frame, for hover and labels). In the player's
system, writing the bodies and the mode's marks is a pass over them a frame; the marks themselves
are made once a scan. The galaxy's texture
is built once when the map opens; the territory's textures when the style changes. Labels are placed
in a grid of screen cells, so placing them stays about linear in their number.

Measured on an M1 Air at 1920 x 1080, a Huge galaxy of 1000 systems with height (1399 links): the
map's Lua about 1.1 ms a frame, its GPU time 1.2 to 2.8 ms; the hologram system view (97 bodies)
1.1 ms of Lua and under 1 ms of GPU. The Overlay and Rendered views add the game's own scene render.

### The galaxy from afar

Zoomed out past the overview (1.7 of the galaxy's radii; the zoom ends at 8), the map's marks step back and the
galaxy shows as a photograph of it would (`Modules/Map/MapFarGalaxy.lua`, `Render/GalaxyPicture.lua`): the
picture comes in from 1.9 to 3.7 radii, the names and links go from 1.8 to 3.2, haze, points, grid and
territories from 2.5 to 4.6, and back in the same way. The player's own system, the selection and what is under
the cursor keep their names, and picking and zooming work as they do nearer.

It is the galaxy the player is in: `GalaxyLook` takes the terms its systems were placed by (`GalaxyGenerator.densityOf`
makes them again from its seed and ruleset, for a saved galaxy too), so the arms, the bar, the ring and the
clusters lie where the systems do. How each shape looks (gas, dust, thickness, core) is in the ruleset's `looks`.

| Step | Shader | When |
|---|---|---|
| the galaxy from above: old stars, young stars, glowing hydrogen, dust | `gen/galaxy` | once a galaxy, a tile a frame, from 1.75 radii; until it is made, the map stays as it is |
| its view: a march through the thin disc and the core, dust hiding what is behind it | `map/galaxy` | when the view changes, at 1080 lines at most |
| developed like a photograph and laid over the map, dark round the player's ring | `map/galaxy_show` | each frame it shows |

Nearer than that nothing of it is drawn or worked out. The march reads the texture from above as coarsely as the
pixel and its step are, so nothing shimmers while the view turns or zooms, and it draws no single stars: a point
of light would look like a system.

## Modes

A mode (`Modules/Map/Modes`) is a `MapMode` with a name and functions, any of them left out (the
full list is in `MapMode.lua`: territory, filter matching, named regions and a filtered key's panel
too):

```lua
MapMode {
    name = "Factions",
    system = function(ctx, s, out) ... end,     -- a galaxy system's style
    link = function(ctx, link, out) ... end,    -- a galaxy link's style
    body = function(ctx, entry, out) ... end,   -- a body or ship of the player's system
    legend = function(ctx) return { { r, g, b, "label" }, ... } end,
}
```

`ctx` is the map's data (`MapData`): the galaxy, the history's model as it stood when the game began
(owners, holdings, wars, remnants), and what is derived from them once, such as security and trade.
A new mode is one more file in `Modules/Map/Modes`, listed in its `__init__`; nothing else changes.

The modes:

| Mode | Systems | Links | Bodies |
|---|---|---|---|
| Physical | by region, brightness by density, binary and trinary stars | by kind (tree, extra, wild) | planets by kind (rocky, desert, icy, gas giant) |
| Factions | light over their owner's territory, capitals marked, contested ringed in the rival's colour | faint, war fronts red | stations and ships in their faction's colour |
| Economy | wealth (stations, people, credits) as size and heat | trade lanes by a gravity model of the two ends' wealth over the link's length, flowing | stations by market, haulers and miners |
| Security | safe green to lawless red, from order, lawlessness and war | war fronts pulsing | hostile ships red, friendly green |
| Resources | the richest resource's colour, richness as size | dim | ore fields by ore |
| History | ruins, battlefields and fallen capitals the history left (`model.remnants`), where the player knows of them; systems a trail leads to ringed (`MapLeads`) | the way a trail leads | dim |
| Exploration | by the atlas's state: unexplored dim, exploring brightening with progress, charted amber, surveyed gold | dim | the bodies still to survey stand out |
| Stars | its first star's colour and class, sized by type; protostars, Wolf-Rayet stars, pulsars, magnetars and black holes ringed, pulsars and magnetars pulsing | dim | its stars in their colours, the rest dim; the legend its stars by type |
| Realms | each realm (a liege with the factions sworn to it, theirs in turn) a territory in its head's colour; a sub-faction's systems dimmer, ringed in its own colour by its loyalty, pulsing when it wavers; each realm's emblem (`emblems.md`) over its name; the legend the realms, with their emblems and how many sub-factions | inside a realm in its colour, between realms faint | stations and ships in their faction's colour |

### In the player's system

Zoomed into the player's system, a mode draws its own layer over the bodies (`zones`: rings on the
system's plane; `lanes`: straight lines between two points), its legend lists what is in this system
(`systemLegend`: a click filters the bodies and the marks by it), and a selected body's panel gains the
mode's lines (`bodyInfo`). Marks are written into the system texture after the orbits and drawn as
orbits are: a ring round a point, or a straight line with its dashes flowing from one end to the other.
A ring is in game units, its radius kept at least `minPx` on screen where it shows a range seen from
afar, or a radius in pixels (`px`) where it only marks a thing. The marks are made once a body scan
(about a second) or a mode change; a mark at an entry follows it every frame.

| Mode | Marks | Legend | Panel |
|---|---|---|---|
| Physical | the star's habitable zone, from its luminosity | planets by kind | kind, temperature, year, in the habitable zone |
| Factions | each station's guard range (`CombatAgentSystem.guardRange`), brighter with its faction's ships in it; dashed and pulsing while an enemy is inside | the factions present, by stations | own ships and enemies in its guard range |
| Economy | each working ship's leg now (to its job's source or destination) flowing, the leg after it faint; patrols ring the station they guard | ships by job | a station's cheapest offer and best bid; a ship's job, goods and margin |
| Security | hostile ships' weapon reach, friendly stations' guard range, the danger hotspots of lately attacked ships (`ThreatSystem`) pulsing by danger | ships and stations by stance, danger zones | a hostile ship's weapon reach, a station's threat |
| Resources | see-through zones in the ores' colours where the belts, rings and ore fields are, as sharp as the player knows them ("Resource areas") | the ores, with how many places hold them, "likely" while none is sure; a picked one lists its best places and its buyer | what is known of a field's ore |
| History | the sites the history left that the player knows (lasting discovery signals), wrecks of ships lost lately fading as they cool | sites by kind | |
| Exploration | a dashed ring on what is located but not surveyed, the circle where a detected signal may be, what is being surveyed now | things by what is known, the survey under way | what is known of it and what to do next |
| Realms | a ring round each planet governed apart from the system, in its governor's colour (`TerritoryManager`) | who governs the system and its planets | a planet's or station's governor, its levy and its liege |

#### Areas

A mode can fill volumes of the system with see-through zones (`areas`, `Modules/Map/MapAreas.lua`), closed
bodies drawn as a hologram: an even fill, and a thin bright line along the outline. An area is a list of
zones, stretches of a band (a tube with an elliptic section, bent round the area's origin) or ellipsoids, in
game units from that origin, which goes along with a belt or ring or stands at a point. The zones are
uploaded into a texture of their own only when a mode hands over other ones than before (so a mode keeps its
lists while nothing changed), and each area is one instanced draw of a grid bent onto them, under the orbits
and bodies (`map/area` shaders). Lines are as wide in pixels at any zoom; a soft zone has none, and its fill
runs out towards its outline. An area fades as the eye comes into it, and keeps a smallest size on screen, so
that an ore field, a speck in its system, still tells of itself from afar and takes its true shape as the view
closes in. A zone has a key: while the legend's filter holds another, it steps back.

#### Resource areas

The Resources mode shows where ore lies with such areas (`Modes/ResourceAreas.lua`), as sharp as the
player knows it:

| Stage | When | Zones |
|---|---|---|
| Rocks | the belt, ring or field is located | a faint grey outline: rocks, their ore unknown |
| Likely | the system scan ran, or a pulse read rocks there | soft, a little wider than the rocks, in the likely ore's colour, a belt or ring in twenty parts; fuller for richer ones, in steps of a third |
| Known | the ring's planet, the belt's star or the field is surveyed | a hard outline round the rocks, a belt or ring in sixty stretches (`BandOre`) each in the colour of the ore it holds most of, fuller the richer, with a line where another ore begins; a field dims as it is mined out |

A likely ore comes from the player's own records of rocks in that part (`RockKnowledge`), else from
`Prospecting.likelyOre`: right most of the time, and the same however often the player scans. Amounts show
only once known. A field that is only detected shows no area: that it is a field isn't known yet.

Picking an ore in the legend dims the rest and lists its places in the panel (`systemKeyInfo`), at most
five: the known ones first, by what they hold for how far they are, then the likely ones, the nearest first;
above them the known station that pays the most for it. A click on a place selects it and has the autopilot
fly there; a belt's or ring's is in the stretch that holds the most for how far it is: its largest rock of
that ore once surveyed, before that its largest rock, whatever that turns out to hold. When a picked ore
leaves the legend (its last likely place holds another), the filter goes with it.

## What the player knows

With discovery on (`doc/script/discovery.md`) the map shows what the player knows, not what is
there:

- **The galaxy**: a system the player has not charted is a dim star with no name, no owner's colour
  and no claim; its label ("Unknown star", with its distance) shows only on a strong hover or
  selection. A link shows once the player knows one of its ends. Search matches known systems only.
- **The system**: a body, station, field or zone shows once located; until surveyed it carries its
  kind for a name ("Planet") and no owner. A heard thing is a fuzz ring round its search area and a
  cross, a located signal a diamond, both with their distance (`DiscoveryRenderSystem.drawMarks`,
  drawn after the mission marks). Ships show only within contact range of a ship of the player's.
- **The panels**: an uncharted system's panel says so and gives its distance; a located thing's
  panel says how well it is known and that flying close surveys it. The title line counts what the
  last scan found against what is known.

- **Exploration**: a ring round each system shows how far it is explored (`Atlas`): a faint track,
  the explored share drawn over it from the top, clockwise, in cyan; dashed amber when a star chart
  of an unvisited system is owned; whole and gold once surveyed. The Exploration mode (`exploration`
  flag) shows every known system's ring, an unvisited one's an empty track; the other modes show
  the visited and charted ones', faint. The ring rides on the point's marker in the style texture
  (`MapBuffer`). The hovered and the selected system's label carries its tag ("Unexplored",
  "Charted", "Explored 64%", "Surveyed").

The map scans its bodies again when the player's knowledge changes (`Knowledge.version`).

## A system you left

A system the player has been to opens on the map as they last saw it (`MapRemembered`, from
`SystemMemory` and `LeftWrecks`; [discovery.md](discovery.md), *A system as last seen*): double click
it, press F on it, or close in on it with the wheel. It takes the place of the player's own system
(`MapView.away`), and the title says how long ago it was last seen.

- **Shown**: the star, planets and moons with their orbits, belts, gates, and the stations, ore fields,
  located signals and wrecks the player knew. The bodies are where they are now: a system the player
  is not in does not run. The rest may have changed since, so it is dimmed.
- **Not shown**: ships, what a station trades, what a field's rocks still hold, colonies, traffic, the
  mode's layers, mission marks. The view is a hologram whatever the view button says: there is no scene.
- **Its things are no entities.** Each entry carries `remembered` (its system) and a stand-in `Entity`
  id that nothing lives under. `selectedEntity`, `pilotPoint` and the like return nil for them.
- **The course.** The selection's button, N or its menu flies there (`MapView:courseTo`, a
  `GalaxyCourse`): through the gates of the systems on the way, then on to the thing itself. A station
  or body is found again by its atlas key and flown to as it is now; one that is gone is told on
  arrival, and the autopilot stays off. To a field, a signal or a wreck it flies to where it was. A
  gate has no course: select the system behind it. Set while docked, the course starts once the ship
  has undocked.

Command gives orders in the player's system and shows no other.

## Asteroids, assets and layers

- **Ore fields** (`SpawnerSystem.fields`) are entries of their own: a scatter-of-rocks glyph at the
  field's middle and its extent as a dashed ring on its plane. Selected, the panel gives the ore,
  the rocks counted round it, how much of their ore is left and the extent; the autopilot flies to
  its middle. A field shows once located, like the bodies.
- **Belts and rings** are soft bands round their parents, tilted as their rocks lie, and shown once
  the planet they go round is known. Closing in on one brings its **single rocks** (`MapRocks`), the
  large ones first and all of them close by. A rock can be hovered, selected, followed (F) and flown
  to. Its panel names it and tells its radius, and its ore as far as the player knows it (`RockKnowledge`).
  The wheel over a band closes on the band, and the view then goes along with it.
  The rocks are drawn and picked from the field's data (`AsteroidBeltDataComponent`): the map makes no
  entities, and those near the player's ship (`AsteroidFieldSystem`) do not depend on where the map
  looks. Each frame looks at no more than `MapView.ROCKS_LOOKED` rocks, however many a field holds: of
  its angular buckets only those in view, in each the largest first. Large enough on screen (from about
  ten pixels in radius) a rock is no longer a mark but the mesh the game draws for it, as a hologram in
  every view, turned as it is there (`MapView:addRockMesh`); over the rendered scene it gives way to the
  scene's own as it grows. A rock is its field and its index
  there, so it stays selected while it goes along with its planet, becomes an entity and stops being
  one; a cleared rock is let go.
- **Wrecks and drifting cargo** show as contacts, like ships: within contact range of the player's ship
  (one at a signal's site only once the signal is located), with the other ships' layer.
- **The player's own ships and stations** (`PlayerAssets`) are drawn in their own colour (`OWN`),
  named where there is room and shown wherever they are. Their panel adds what they do, their
  orders and their hull; a fleet ship's right-click menu sets its standing orders. The Assets panel
  (`MapAssets`) under Missions lists them all on the Map tab (`doc/script/player.md`), Command's list there.
- **Battles** the player knows of are entries of kind "battle" (`MapBattles`): crossed swords in every mode,
  fainter as the report gets old. On Command each has a plate with both sides' strengths, which opens a window with
  the details; see [battles.md](battles.md).
- **Layers**: three toggles over the legend (bottom left) show or hide the asteroids (fields and
  belts), the player's assets and everyone else's ships (`MapView:toggleLayer`); on Command they are in
  its legend.

## The game menu

The map is one tab of the game menu (`Modules/Map/GameMenu.lua`), whose bar runs across the top of
the screen in the map's style. Each tab is its own screen; on all but the map, the map dims behind
it and its controls rest:

| Tab | Key | What it shows | Drawn by |
|---|---|---|---|
| Ship | I | the ship's condition and flight, its hold (an item a row: drop or vent a unit or all of it) and its loadout | `Screens/ShipScreen.lua` |
| Map | M | the galaxy and system map | `MapOverlay` |
| Command | K | the same map turned to what the player commands: its own modes (below), Hologram and Overlay only, with its list, its card and "Show on map" | `MapOverlay`, `MapOutliner`, `MapCommandCard`, `MapWings`, `Modules/Map/Command/` |
| Missions | Y | the active missions (track, drop) and those that ended | `Screens/MissionsScreen.lua` |
| Universe | L | three pages. News: the galaxy's stories the player heard ([news](news.md), "The page"). Your story: what the player did, and its film ([your story](story.md)). Finds: what the player knows, by kind and level, the galaxy's systems known and the latest discoveries, the first ones marked | `Screens/UniverseScreen.lua`, `Screens/NewsPage.lua`, `Screens/StoryPage.lua`, `Screens/CodexScreen.lua` |

A tab's key opens the menu on that tab from flight, shows it from any other tab and closes the menu
from its own. Q and E step through the tabs. Escape opens the pause menu over any tab, and closing
the pause menu goes back to it. A screen is drawn immediately, its buttons in the overlay's list
like the map's own (`Screens/ScreenKit.lua` has the pieces). A screen may say where the map stays bright
(`window`) and how much on it is unread (`unread`, the number on its tab). On the map tab, the modes are a rail
down the left side, the Missions and Assets panels beside it.

### Command

Command is the map with another set of modes (`Modules/Map/Command/`, `MapView:useModeSet`, picked by
the tab's `modes`): the same camera, galaxy to system, but every mode about the player's assets, in
the tab's amber, and panels of its own (below). Each set keeps the mode it showed last, and a filter is
dropped on the switch (the legends differ). Command offers the Hologram and Overlay views, not Rendered;
leaving it gives back the view as it was.

- **The list** (`MapOutliner`, right) is everything the player commands, in groups whose order never
  changes and which fold: what they pinned, ships (the one they fly, the wings with their ships, the
  rest), stations, building sites, projects and missions, battles, and what they have elsewhere. EXPAND
  makes it wide, with a column each for orders, hull, hold, distance and credits a minute, to sort by;
  COLLAPSE makes it narrow again, with fewer words for what a ship does ("buying Iron Ore"). A row tells
  at its right what is wrong: under fire, badly hit, lost, waiting, idle. NEEDS YOU and IDLE show only
  those, FIND by name. `OutlinerRows` makes the rows, only when `PlayerAssets` made its list again or
  `CommandList` changed; only the rows in view are drawn, and no row changes its place while the pointer
  is over the list. `CommandList` keeps the player's choices, saved with the game. A click picks a row, Ctrl + click
  adds it to the picked ones or takes it out, and Shift + click picks every ship from the row clicked last to this one
  (`MapView:pickRange`).
- **The card** (left) is about the one thing picked: the map's own panel, a fleet ship's with its orders
  under it, or `MapCommandCard`'s for a wing, several ships, a mission, a project or another system. A fleet
  ship's begins with what it does and why ([economy.md](economy.md#why-a-ship-does-what-it-does)); in the list a
  ship that waits says why in place of what it does.
- **The system's overview** opens in the card's place with SYSTEM INFO, at the system's name, until
  something is picked.
- **Show on map** (bottom left, `MapOverlay:drawShown`) has the layers, the search, the modes beside Assets (the
  lit one again: back to Assets), the active plane's height, and the mode's legend.
- **Wings** ([player.md](player.md#the-fleet)) are made and changed here with the mouse (`MapWings`). A
  ship, or all picked ones, dragged from the list or the map onto a wing joins it (with Shift, and stays
  in its old one), onto another ship makes a wing of them, onto "no wing" leaves it, onto Pinned pins
  it, and onto a thing on the map opens the orders for it; a wing dragged onto another joins it. The
  right-click menus of ships, wings and an empty spot of the list have the same and more: rename, change
  number, pick every ship of a kind, end the wing. Its ships stay the player's.
- **Orders for a target**: with ships picked, a right click on something else offers what they can do with
  it (`MapView:sendRows`). A thin line goes from each picked ship to what its direct order is about.

- **Build here** (`MapBuild`): in the player's system, a right click on a free spot, where the cursor meets the active
  plane, offers it. It lists the kinds of station, each with its price there or what is in the way; the one picked
  starts as a *Build station* project, or waits on the Projects screen to be changed first
  ([construction.md](construction.md#who-builds)).

| Mode | In the player's system | Legend | Panel | At the galaxy |
|---|---|---|---|---|
| Assets | the player's ship, fleet and stations in amber, enemies in red, the rest stepped back; each asset ringed, an armed one with its weapons' reach, a working one with its leg now | assets by standing orders | orders, what it does, hull, cargo, earnings | the system the player is in |
| Sensors | round each asset the ranges at which its array hears, classes and identifies a frigate; every other ship and station by how well the best asset senses it | ships by tier (unseen, heard, classed, identified) | an asset's array and ranges; another's tier and who senses it | the system the player is in |
| Heat | every ship from cold to white hot; round each asset how far a sensor that hears the whole axis hears its heat now, and how far anyone hears its power draw | ships by heat (cold, warm, hot) | heat, and how far it is heard | the system the player is in |
| Threat | hostiles and their weapons' reach, a line from each to what it fights, danger hotspots, war fronts' gates, assets at risk ringed red | assets at risk, hostiles, danger zones, fronts | an asset's danger and attackers; a hostile's reach and target | Security's |
| Logistics | the fleet's legs by job, the stations it works with, each asset's ring as bright as its hold is full | the fleet by job | job, goods, margin, hold, earnings | Economy's |

Enemies, a faction that hunts the player among them (`PlayerStance`), are red in every mode; Sensors and Heat, whose
colours tell something else, ring them (`CommandMarks.ringHostiles`).

The sensor and heat figures are the sensor model's (`Modules/Sensors/SensorModel.lua`, asked by
`Command/CommandMarks.lua`): in play only the ship the player flies carries a live sensor
([sensors.md](sensors.md)), which these modes don't read. So every asset's sensor is its hull's preset
by size, and a ship's power draw and heat are what its modules draw and give off now
([how a hull glows](sensors.md#how-a-hull-glows)).

#### Cameras and the active plane

The map has three cameras (`Modules/Map/MapTactical.lua`), stepped through with X or picked with the
2D / 3D / TAC buttons: 2D looks down with the heights flattened, 3D orbits freely, and Tactical is a
strategy camera. Tactical holds its pitch (about 55 degrees in a system, steepening as it zooms out
until it looks almost straight down at the galaxy), turns only round the vertical, goes to the active
plane's height in the player's system when the plane moves or the view is panned, unless it follows
something (as it does when the map first opens and after a click on a body or ship) or closes on it, which
keeps its own height, and pans at the screen's edges while the window has the focus.

On Command, in the player's system, Tactical opens close ("The close look" below).

In Command, in the player's system, orders and the cursor work on an active plane: a height above or
below the system's plane. Shift + wheel steps it by a round tenth of what the view spans (with Ctrl,
a hundredth), stopping at the ecliptic and at any body's or ship's height on the way; a body's menu
sets it to that body's height. The head of "Show on map" gives its height, and a patch of its grid
under the cursor shows where the cursor meets it, with a drop line to the ecliptic.
`MapView:cursorOnPlane` gives that point in the system's world.

#### The close look

Picked on Command, the tactical camera flies in on the ships picked, or on the player's ship, and shows the scene
itself there with what a fight needs to be read over it (`Modules/Map/MapClose.lua`, `MapCloseMarks.lua`):

| Mark | What |
|---|---|
| amber rings and spokes | distances from the lead ship on the active plane, which goes along at the lead's height until it is stepped (Shift + wheel) |
| a line from a ship or station with a small ring at its foot | how high it is over that plane, in its side's colour |
| two bars over a ship | its shield, and under it its hull, in the colours of the Command list; ships of no side have them once they are hit |
| a number in a box | its wing |
| corners | the ships picked |
| a red diamond | a hostile ship still too small to see |
| radio waves on both sides | a ship that only [another ship of the player's](sensors.md#what-your-other-ships-hear) hears, or knows more of |
| a green line | where a ship of the player's goes: its order's target or place, else its job's next stop |
| a red line | what a ship of the player's attacks, or who attacks one of theirs; brighter for the ships picked |
| a dotted ring | how far the weapons of the ships picked and of the lead reach |

It opens turned towards the side the system's star lights. The plane's height is told from the lead's. The lead is the
player's ship or asset the view went along with last. A right drag also tilts this view. Zooming out
fades it into the hologram of the whole system, over camera distances of 120 to 400 km; another camera goes back out to
where the view was. It works in both of Command's views; the Map tab's tactical camera has no close look.

A ship's glyph and the ring round it give way once its hull can be made out, and height lines grow fainter with many
ships in view. Only ships in view are marked, those of no side up to a number, and the lists are kept from frame to frame. The
marks in space are written with the mode's (`MapBuffer`), so they cost no draw call of their own.

While the map's camera looks at the scene, in this look and in the views that show it:

- the tactical camera leaves out the ships and wrecks the player's sensors never found (`MapView.unseen`): the scene does
  not draw them, and the camera does not bring them into it;
- what is round the player's ship stays in the scene as if the camera were there
  ([presence.md](presence.md), "What looks at the scene").

A ship that fights one of the player's ships is known wherever they are: the ship it fights reports it.

Dropping cargo puts it in a canister thrown clear of the ship (`CanisterSystem`, doc/script/player.md);
venting it destroys it, and venting all of an item asks for a second click.

## Panels

The selection panel and the system's overview at the right reach down to the flight strip (or the
scale) at most, the Missions panel at the left down to the legend and its layers. Rows that do not
fit scroll under the panel's title (`MapScroll`): the wheel over them scrolls them a row at a time
instead of zooming the map, and a bar at the panel's edge shows where they are. Rows scroll whole,
so none is cut; the selection panel's footer (its autopilot button) stays.

## The system's overview

While the system shows and nothing is selected (on Command: with SYSTEM INFO), the selection panel's
place holds the system's overview (`MapSystemInfo`), in sections, each a few rows, bars or swatches in
the panel's style:

| Section | What it shows | From |
|---|---|---|
| Bodies | the star (its type and luminosity), planets and moons, belts and ore fields (how many not yet surveyed), stations and gates | the map's entries and orbits |
| Control | the history's owner (and a rival that contests it), then the stations by holder in the history's colours | the history (`MapData:civ`); the entries' factions |
| Economy | wealth, people and credits | the history (`MapData.wealth`, `civ`) |
| Security | security, danger, a war front | `MapData.security`, `atWar` |
| Resources | the galaxy's richness by kind, then each surveyed ore with what its fields' rocks hold now over the most they hold | the galaxy (`resources`, the Resources mode's kinds); `SpawnerSystem.fields` and `.rocks` |
| Colonies | each colony: its planet, size and people, in its owner's colour | `ColonyInfo.all` |
| Traffic | the ships in contact by stance, as a bar and counts | the entries' stances |

The live sections come from the map's entries, so they hold only what the player knows; the
galaxy's sections show only in a galaxy (economy only with its history). The facts are gathered
again when the map scans its bodies, not every frame.

## Controls

| Input | What |
|---|---|
| M | open and close the map (the game menu's Map tab) |
| I, K, Y, L | the game menu's Ship, Command, Missions and Universe tabs |
| Q / E, or the tab bar | the game menu's previous and next tab |
| scroll | zoom, towards the selection (on Command only while it is centred, else towards the cursor); with nothing selected, or another system pointed at in the galaxy, towards what is under the cursor |
| right drag | turn and tilt |
| middle drag, WASD | pan (the view no longer follows the selection) |
| Space (Command) | the next that needs you, or with none the next idle ship: picked, and the view flies there |
| drag a ship or a wing (Command) | onto a wing, a ship or a thing on the map (see "Command"); Escape stops it |
| F | fly to the selection, else to what is under the cursor, else to your ship |
| left click | select, and follow it from where the view is; double click flies to it (into the system if it is the player's or one they left; to a planet or moon with what orbits it in view) |
| Ctrl + left click | select, and move the view to it at the zoom it has |
| 1–8, or the mode rail | map mode |
| a legend entry | filter by it (again: clear) |
| / | search by name; Enter flies to the best match, Escape leaves the search |
| X, or 2D / 3D / TAC | the camera: flat, free 3D, or tactical |
| Shift + wheel (Command, in a system) | the active plane up or down (with Ctrl, finer) |
| R, or the view buttons | Hologram, Overlay, Rendered |
| (typing in the search) | the app's hotkeys (pause, HUD, metrics, wireframe, time) and the travel drive leave the letters to it |
| Tab | fly between the system and the galaxy |
| Home | the whole galaxy |
| right click | the menu of what is under the cursor (selecting it): autopilot to it or cancel, the travel drive (on your ship), for a ship of yours [Fly this ship](player.md#flying-another-of-your-ships) and its orders, fly the view to it; on Command over a free spot, Build here. With ships of yours picked, a right click on Command gives them an order instead, and holding the button opens the menu (over a free spot: Move here, Build here). The order is what the thing is for, shown at the cursor first: go to a free spot, attack a hostile ship or station, guard another station or one of your ships (unarmed ones dock or follow), follow the ship you fly, jump at a gate. Where an attack would break a truce, and on anything else, the menu opens |
| the Assets button (Map) | the Assets panel beside the mode rail: your ships and stations, their orders, GO TO; under them, what you have in other systems, with RECALL, and the ships on their way |
| N (autopilot), or the panel's button | fly the ship to the selection; on the autopilot's target, or with nothing to fly to, cancel. The map stays open. A system several jumps away is flown to gate after gate through systems you know and over no link you know to be closed (`GalaxyRoute`, ai/inter-system-travel.md), and on to a thing selected in a system you left |
| T (travel drive), or the flight strip's button | engage or stop the travel drive while you fly the ship; the autopilot runs its own |

To a belt's or ring's rock, or a wreck, the autopilot flies to a point beside it
(`AutoPilotSystem:engagePlace`, doc/script/nav/navigation.md).

The flight strip (bottom right) shows the autopilot's target, or Off, with a button that cancels it,
and the travel drive's state with a button that engages or stops it. The autopilot's route draws
over the system: the legs it has left, the part flown, and the target. A click on the map is not a
shot: it does not stop the travel drive.

## Testing

`Map/MapCaptureTest` (a test app of the game) starts the Galaxy scenario, opens the map and runs a
script of views over the frames (`LTHEORY_MAP`), with the map's clock stepped evenly, so captures
show the same views every run. It also logs the map's CPU time (`LTHEORY_MAP_STATS`) and takes the
galaxy's size and shape from the environment (`LTHEORY_GALAXY_COUNT`, `LTHEORY_GALAXY_DIMS`,
`LTHEORY_GALAXY_SHAPE`), and another
scenario and its economy (`LTHEORY_MAP_SCENARIO`, `LTHEORY_MAP_ECONOMY`, e.g. `SinglePlanetWithBelt`
and 1 for a system with stations and ships), the years of history to run first
(`LTHEORY_MAP_HISTORY`, for the history's holders and measures in a galaxy) and what the player knows
(`LTHEORY_MAP_KNOWLEDGE`). Its script presses the map's own buttons too
(`autopilot`, `drive`, `menu`). Its header lists the script's actions.

`Testbeds/PlayerAssets` buys the player a hauler, a miner and a fighter, gives them orders and checks
the assets HUD, the Assets panel, the own ships and ore fields on the map, the orders menu and the
layers, saving a screenshot of each view (`LTHEORY_ASSETS_SHOTS`).

`Map/CommandListTest` buys three ships and works Command's list through the map's input: a wing made, named,
filled by dragging, renumbered, joined and ended, the menus, Build here, Expand, pins and folds, a save and a load
(`LTHEORY_COMMAND_LIST_SHOTS` for screenshots). `Map/CommandTest` steps through Command's modes and cameras.
`Map/TacticalCloseTest` checks the close look: what it opens on and marks, that unfound ships stay out of the scene
and the ships round the player's stay in it, a far ship, a docked one, a crowd, and every way out (`LTHEORY_CLOSE_SHOTS` for screenshots).

`Map/MapPickTest` double-clicks a planet with stations and ore fields beside it, from far off and close by,
at its middle and at its edge, and picks the stations and fields on their own marks
(`LTHEORY_PICK_SHOTS` saves the view before and after).

`Map/MapFocusTest` works the map with a mouse and keys of its own: a mark and a point under the cursor
stay there through the wheel's steps in the three cameras, the wheel closes on a selection, the view goes
along with a selected ship, and F and the map's opening centre the player's ship.

`Map/MapAsteroidsTest` closes in on a ring and on a belt of 100,000 rocks, checks how many rocks the map
looks at and that a large one is drawn as the game's own mesh of it, selects single ones and flies the
ship to them with the autopilot while the planet moves:
one far from the ship, one near it, one mined empty, one cleared on the way; and to a wreck.

`Travel/RememberedSystemTest` opens a system left two jumps ago and flies the course back to a station
in it ([discovery.md](discovery.md), *Tests and the testbed*).

`Map/RealmsMapTest` opens the map in the Realms mode in a Galaxy game with its history, in a system
with planets governed apart, and checks the realms' legend, filters, rings and panels, and the
governors of the player's system (`LTHEORY_MAP_SHOTS` saves the galaxy and the system).
