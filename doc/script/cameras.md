# Cameras

Camera controllers live in `script/Modules/Cameras/Managers/CameraControllers/`. Each one drives a camera entity's transform in `onPreRender(dt)`.

## Chase camera

`ChaseCameraController` sits behind and above its target ship, at an offset given in the ship's local axes (`posRel`). The offset scales with the ship's bounding radius and the zoom (`radius`), so ships of every size fill the view alike.

- **Smoothing.** The camera smooths its offset from the ship, not its world position, at `followRate` (40 a second, so in a steady turn the view is 1/40 s behind the ship); its rotation is smoothed the same way. The step (`Shared/Helpers/Follow.lua`) takes the ship as turning evenly through the frame. The plain step, a factor of `1 - exp(-followRate·dt)` towards where the ship is now, has a lag that depends on the frame's length, so with uneven frames the view shakes in every turn. A smoothed world position would trail a ship moving at speed `v` by `v / followRate`, without bound, so a ship at travel-drive speed would run out of view. Smoothing the offset keeps the lag on turns and on changes of the trail, and none from the speed itself.
- **Speed trail.** The offset grows with the ship's speed `v` by the share `maxLag · min(1, ln(1 + v/vRef) / ln(1 + vTop/vRef))` of the rest distance. `vRef` and `vTop` are `trailReferenceRatio` and `trailTopSpeedRatio` times the ship's flight-profile max speed, and the player's camera sets `vTop` to the travel drive's top speed. Speeds span several decades, from normal flight to the full drive, so a linear trail would either stop growing during normal flight or never show during it. The log curve keeps each decade visible: with the player's settings (`maxLag` 1.5, `vRef` a tenth of max speed, `vTop` 40,000 times it), normal flight at full speed adds about 9 % to the distance, a drive at 200 times about 30 %, and the full drive 50 %. The trail grows with the ship's speed, so it follows the ship's acceleration and the drive's ramps.
- The speed is the ship's world speed, so a ship carried by a gravity well trails by its speed with the well's body included.
- **Framing.** The camera looks along the ship's heading, so the heading is the screen's middle: where the reticle is, and where the mouse steering rests (the ship flies toward what is under the reticle). The camera sits above the ship by as much as puts the ship `shipBelow` (0.2) of half the screen's height below the middle, as a chase view frames it, and more of what lies ahead shows above it. The height follows the camera's distance and the field of view, so the ship sits there at every zoom, speed and setting. A camera that looked at a point above the ship instead would put the heading above the middle, and the player would have to steer what they chase onto a mark off the reticle.

## Orbit camera

`OrbitCameraController` circles a ship or what a scenario points it at. Its distance, nearest and furthest come from
`Config.game.orbitCamera`; for a ship too big for them `PlayerController:fitOrbit` takes them from the ship's own radius
as the player boards it, so a capital ship is wholly in the picture and the camera never starts inside it.

## Photo mode

`PhotoModeSystem` (`Modules/Cameras/Systems`) is the game's photo mode, on `O` (`PhotoActions`). It pauses the sim, hides the HUD and makes a camera of its own where the view is. Its `FreeCameraController` isn't the camera entity's controller: `PhotoModeSystem:handleInput` drives it with the game's wall-clock frame time, since the sim's is 0 while paused. The same `realDt` drives the cinematic director's `update`. The exposure and the fades follow the camera by the clock too (`RenderCoreSystem:viewTime`). It flies with the free camera's keys and rolls with Q and E. Its speed is a share of the distance to what the view was on, so a camera opened next to a fighter moves slowly and one opened on a planet moves fast. The wheel sets its own field of view through `CameraManager:setFovOverride`. `CameraManager:setSteady` keeps the speed shake off the view.

The look goes through RenderCoreSystem's `photoFx` table, which the post chain reads on top of the player's settings and never saves:

- **Exposure** multiplies the tonemap's exposure, in thirds of a stop (1 and 2).
- **Depth of field** is the `filter/dof` pass on the scene before the UI is composited (G toggles it, 3 and 4 set the strength). The circle of confusion is a thin lens's: the aperture times `|1 − focus/distance|`, in screen pixels, capped. One pass gathers a golden-angle spiral, so a sharp subject keeps its edge and the background doesn't bleed over it. F, or the middle mouse button, focuses on the nearest body under the cursor by its bounding sphere (planets by their transform's scale). The **blur shape** is the lens's opening, which small lights out of focus show: round, five or six blades, an anamorphic lens's tall oval, or a mirror lens's ring. Photo mode takes more taps than the cinematic camera (`dof.photoRings`) and reads the frame at the mip they lie apart at, so a small light fills the shape. The blur is in pixels of the window, so a hi-res shot has as much of it as the screen.
- **Look** (`.`, the game's Look key) switches the game's look under the photo's (see
  [the game's looks](post-fx.md#photo-mode)). Photo mode starts from the game's look and puts it back when it closes.
- **Colour look** (C the next, Shift + C the previous, the COLOUR section): one of the scene's colour grades
  (`Enums.ColorGrades`, Neutral being none) or of the [colour tables](post-fx.md#colour-luts), with its strength (none
  for Neutral). The section shows the picture in each (`RenderCoreSystem:tablePreviews`), only in frames that show the
  section: one small copy of the frame's light goes through each grade and the tone curve, and the game's own grade of
  it through each table. A click takes one.
- **Own colour tables**: files in the `looks` folder beside the saves (`ColorTables.folder()`) are in the choice too: a
  `.cube` (up to 65 entries a side), or a PNG strip as the game's own. The folder is read when photo mode opens. A file
  that can't be used is left out, with a line that says why. The PNGs are read in Lua (`Shared/Helpers/PngReader`):
  the engine ends the game over an image that it can't decode.
- **Sun round, sun height** (the LIGHT section) turn the stars about the camera (`PhotoLight`), so the disc, the light,
  the shadows and the flare agree. They are moved right before a frame is drawn and put back right after it: the sim,
  the sensors, the heat and the photo commissions only ever see the real sun.
- **Lamps**: two point lights of the renderer's own (`LightManager:addLightSource`), with a brightness in stops and a
  colour temperature. The first time, one stands before the focus and one behind it; "Put it here" puts it where the
  camera is. The sun is back and the lamps are gone when photo mode closes, by its key or with the scene.
- **Halation** is film's red rim round bright light (`filter/halation`); **streaks** set the strength of the
  anamorphic streaks. Off, neither costs anything. Both work with the bloom setting off.
- **Shadows, midtones and highlights** move the scene grade's lift, gamma and gain on every channel; **split tone** and
  **glow** are the look's split tone and bloom glow (see [the game's looks](post-fx.md)). Their ranges are in
  `Config.render.photo`.
- **Vignette** (X), **film grain** (N) and **letterbox** (L, 1.85 or 2.39 : 1). The grain and the bars are the `filter/film` pass at the end of the chain.
- **Hi-res screenshot** (Enter): `RenderCoreSystem:requestHiResShot` renders the next frame at `Config.render.photo.shotScale` times the window's size, lowered to fit the 8192 px texture limit, without supersampling. It saves buffer0, the finished image, with the lens flares, without the HUD or the panel, to `screenshot/photo <date>.webp` (WebP, lossless). That frame reallocates the scene buffers for its size and back afterwards.
  A thread compresses and writes the file (`Tex2D:saveAsync`); the game waits for it when it closes. Until
  it is written Enter takes no other and says so.
- **Room for pictures** (`PhotoFolder`): the panel's PICTURES section shows what the pictures take on the disk and sets
  the most they may (`GameState.render.photoSpace`, kept in `user.ini`). None is ever deleted: once they fill the room,
  the shutter saves no more and says so. Only what a crash left of a picture half written is cleared, as photo mode
  opens.
- **For the contract only** (V, and a button while a photo commission runs): the picture is judged and kept for the
  hand-in like any other, but no large picture is drawn and no file is written.
- **Photo commissions**: while one runs, a ring marks its subject and a card at the top left lists what the picture
  needs, what to do next and what it pays; the shutter judges the picture for every running commission, and the
  card says how it did ([photo commissions](missions.md#photo-commissions)).

For scripted captures, the `Cameras/PhotoCaptureTest` app runs the game with a script on top. `LTHEORY_PHOTO=<frame>[:<actions>]` opens photo mode at a game frame and then does the named actions one per frame: `PhotoModeSystem:act` names, plus the test's own `FocusCenter`, `ZoomIn`/`ZoomOut`, `Orbit:<yaw>;<pitch>;<dolly>` and `~<n>` to wait. The test's header lists them.

## Cinematic camera

`CinematicDirector` (`I`; Tab cuts to the next shot) films the world on its own. Every `scanInterval` seconds it looks over a few component views for subjects and scores them by `Config.render.cinematic.interest`:

- fights: ships with `CombatTactics`, framed with their `CombatAgent` target, scored higher while their weapons fire
- young explosions
- ships gliding into or out of a dock
- ships charging or running their travel drive
- ships in flight
- stations and planets, with ringed planets framed with their rings, as scenery

Dormant (virtual) ships are skipped: there is nothing to see of them. The best subject gets the next shot. Its score drops for a few shots after it is filmed, so the film moves on. A much better subject (1.5 times the score) cuts the current shot short once it has run its least length.

A `CinematicShot` is one of four kinds:

- **orbit** circles the subject with an eased sweep and a change of height
- **flyby** waits off the subject's path ahead of it and turns to watch it pass
- **chase** rides behind it with a lag on its turns
- **tracking** holds still far off on a long lens

Shot maths runs in doubles, not `Vec3f`, so the camera doesn't jitter about a ship far from the origin. A new shot eases in from the last one over `blendTime` when its framing is near, and cuts otherwise. The look (`cinematic.look`) adds letterbox bars, grain, a vignette and depth of field focused on the subject.

The director also runs behind the main menu (`cinematic.attractMode`) with `attractLook`, which has no bars over the menu. There it stays with one shot, a planet's lit edge (`PlanetEdgeShot`, measures in `cinematic.edge`), and films the rest of the system only while the menu is hidden (`setRoaming`). Render validation captures keep the menu's fixed orbit. When the game starts, the [intro](intro.md) films the menu's star system first; it hands its last pose to `start` as an `opening`, and the menu's shot, of the same planet, comes round to its place from there. `Cameras/PhotoCaptureTest` films the attract mode under a capture too with `LTHEORY_CINEMATIC=1`, and starts the cinematic camera in a game with `LTHEORY_CINEMATIC_GAME=<frame>`. The Battle testbed films its battle on `I`, or from the start with `LTHEORY_CINEMATIC=1`.

## Station view

While the player's ship is docked, `StationViewSystem` circles the station with a camera of its own (`StationCamera`), and the [station's menu](docked-screens.md) stands beside it. `GameState.ui.stationView` (Settings → Interface → Station view) turns it off; its numbers are in `Config.render.stationView`, in radii of the station, so every size of station is framed alike.

- **The orbit** (`StationOrbit`) opens on the best of a ring of candidate shots: the light falls on the station from the side (about 55° off the camera), a planet or moon stands behind it when there is one, the docked ship is on the near side, and nothing is in the way. The lens is longer than the flight's, and the station sits between the menu at the left and the list of ships at the right. The camera drifts on at 1.4° a second with a slow rise and fall. A drag with either mouse button or the right stick turns it, the wheel zooms, and it drifts on 1.2 s after the player lets go.
- **Room.** The camera never comes nearer than the station's bounding sphere. The other stations, the nearest rocks, planets and moons are spheres: one that would come between the camera and the station brings the camera in before it gets there, and where there is no room at all the drift turns back.
- **The glide in** starts as the ship touches down, before it turns round in its port, from where the flight's camera is and with its speed running out. It goes round the station in angles and distance rather than in a line, so it can't cross the station, and the distance leads. In an asteroid base's cave the camera first backs out along the port's path, looking back in, and goes round from the gate on.
- **The glide back** runs as the ship leaves, to where the flight's camera is now. It closes in on the ship, looks at it all the way and swings round it to behind it, from where the flight looks ahead. Where a hull stands in its way it swings out over it, by the least that clears it, found as it starts (`swellFor`); broken off at the start of the glide in, it goes straight back. The player's own controller keeps following the ship, and its pose is what the glide ends on, so the hand-over shows nothing. Out of a cave it starts when the ship is nearly at the mouth. Once the player has the ship again it ends within a second or two.
- **Cuts.** The view is cut to only when nobody saw the way there: the ship docked while the map was open.

The world runs on under it, and the docked screens open over it. While they cover it the picture stands still: the scene isn't drawn (`isSceneCovered`, `RenderCoreSystem:renderStill`) and the camera holds, so the screens don't cost a planet's worth of drawing. The view stops with the world in the pause menu, and there the picture stands still as well, wherever the ship is; under Settings it is drawn, since they change it. It draws the player's ship in first person too, where the flight hides it. The berths' guide holograms are for the pilot: they fade with `StationViewSystem:getShare`, how much of the view is the station's. A station that dies while the ship is docked releases the ship, and the camera glides back to it.

`Tests/Docking/StationViewTest` docks at the largest and the smallest station, in first person and at an asteroid base, and checks the camera's way for jumps, hulls and planets in it, the menu, the screens, the setting, a save and a load while docked, and a station that dies.

## Field of view

The field of view setting (`Config.render.camera.fov`, Settings → Picture) is horizontal, in degrees: how much of the scene shows from side to side. The projection takes a vertical angle, and `CameraManager:getFov` gives the one that spans the setting across the screen's width (`verticalFov`), so a wider window shows more at the sides and the same at the top and bottom, and things show the same size whatever the window's shape. The speed effects' offset (`setFovOffset`) is added to the setting, so it is horizontal too; the projection follows it at once, so what the HUD draws before the scene is placed by the scene's field of view. An override (`setFovOverride`: photo mode's lens, a cinematic shot, the travel lane) is vertical. Every camera mode draws with the same field of view: first person shows things as large as the chase camera does from the same distance (`Tests/Cameras/ViewSizeProbe`).

## Wide-angle correction (Panini projection)

At a wide field of view the plain perspective stretches whatever is near the sides of the screen. The Panini projection (`Shared/Helpers/PaniniProjection.lua`) draws them in instead, as if the view were wrapped round an upright cylinder seen from `distance` behind its axis. Vertical lines stay straight, and the middle keeps its look. Its strength is `Config.render.camera.panini` (Settings → Picture → Wide-Angle Correction): 0 is the plain perspective, 1 the classic Panini.

- The scene is drawn as usual, then `RenderCoreSystem:panini` draws each pixel of the screen from where its direction lands in that frame (`filter/panini`). This happens right after the scene is composited, before bloom and the other screen-space effects, so they work on the image as shown. The image is cropped so the screen stays filled: the screen's corners and the middle of its sides show the frame's.
- `CameraManager:getPanini` gives the projection's parameters for the frame being drawn, or nil when it is off. It is always off for the map's camera, whose overlay lines up with its own perspective.
- Whatever places things on the screen by hand maps them through it: `CameraManager:projectDirection` (pass `rendered` for a place in the frame before the pass, as the god rays need), `ScreenProjection` projectors (`ScreenProjection.active` carries it), the sensor HUD and the speed effects. `CameraManager:screenToRay` maps the mouse back (`PaniniProjection.toFrame`).
