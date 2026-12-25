# The intro

When the game starts, one shot of about twenty seconds plays in the main menu's own star system before the menu comes in (`script/UI/Intro`). The system is another one on each start, so the planet, its light and the ship are too.

1. The night side of a planet, out of the black. The camera rises until the star clears the edge.
2. It draws back. The planet swings round the star on the screen and gets small, and the camera comes to rest.
3. A ship flies past the camera. Its travel drive spools up and it jumps to the planet.
4. Where it arrives, the logo's large body lights up. The orbit is drawn from there, the small body lights up as the line reaches it, and the four arcs close in. The star shines in the middle of the mark.
5. The mark moves up, with the view opening at the same rate, and the name comes in under it.
6. The name goes to its place in the menu's sidebar, the sidebar slides in, and the menu's camera goes on from where the intro's was. There is no cut from the first picture to the menu.

Any key or button skips it: the menu is there on the next frame, and the picture eases over. That frame between the press and the menu keeps the press from also clicking something there. **Settings > Interface > Intro** (`GameState.ui.intro`) turns it off; the title screen shows then, as after a game.

It only plays in the game itself: not in test apps, scripted starts, captures or runs with `LTHEORY_MUTE` or `LTHEORY_BACKGROUND` (`LimitTheoryRedux:wantsIntro`). It adds nothing to the start: what the menu needs is made before it either way, and the game's other loading goes on behind it. The clock starts when the window shows. A long frame holds the intro up and doesn't skip any of it.

The space haze is thin while it plays (`Config.render.intro.haze`): in a thick one the planet sinks into the star's glow. It eases back to the player's setting as the menu's camera takes over.

## Parts

| File | What it does |
|---|---|
| `Config/Render/IntroConfig.lua` | the moments (`at`) and the measures |
| `UI/Intro/IntroSequence.lua` | runs it: the clock, the picture's brightness and bars, skipping, the way into the menu |
| `UI/Intro/IntroCamera.lua` | picks the planet, and gives the camera's pose for any moment |
| `UI/Intro/IntroShip.lua` | the ship: made over frames, moved by hand, its drive's effects through `JumpEvents` |
| `UI/Intro/IntroLogo.lua` | when and where each piece of the logo shows |
| `UI/VectorLogo.lua` | draws the logo from its SVG files |
| `UI/HmGui/Views/MainMenu/Intro.lua` | the menu page's view meanwhile: empty, with the menu's music |

## The camera

The pose is a function of the time alone. Three curves (`SmoothTrack`: through every key without a stop or an overshoot) give the camera's distance from the planet, the angle at which the planet stands from the star on the screen, and how far from it. The camera's place follows from these.

The curves end where the logo needs them. `IntroCamera:plan` takes the mark's place on the screen and works back to the distance at which the planet is as large as the mark's large body, and to the angle between the two, through the view's Panini projection. So it fits at every window shape, and is worked out again when the window changes. While the mark shrinks, the field of view opens so that the scene shrinks with it.

`IntroCamera.choose` rates the system's planets: air is good (its edge glows before the sunrise), rings are too, a star that would fill the mark or be a mere point is not, and a body in the camera's way or in front of the star rules a planet out if there is another.

## The logo

`VectorLogo` reads `res/images/LTR-logo-mark.svg` and `LTR-logo-title.svg` (`SvgPath`) and draws their shapes in a shader that measures the exact distance to the outline at each pixel (`fragment/ui/vector_shape`). It is sharp at any size and there is no texture. Curves are fitted by circular arcs, closer than a tenth of a pixel on a 4K screen. The shapes and colours are the files'; a piece may only be cut short, faded or drawn a little larger while it comes in.

At the end the drawing lies on the sidebar's picture of the name (`MenuStyle.SIDEBAR_LOGO`), which takes over from it.

## The ship

Its hull is made as a `FrameScheduler` task while the first part plays, in a style picked by the system's seed. If it isn't ready when its moment comes, the intro goes on without it. No simulation runs in the menu, so the intro sets the ship's place each frame, relative to the camera.

## Testing

`Testbeds/Intro` plays it in a fixed system, saves a picture at each moment, checks where the star and the planet stand against the mark, that the menu's camera takes over without a jump, and what a skip leaves behind, and then looks at other systems and window shapes. `LTHEORY_INTRO_FILM=<folder>` saves every frame of it as a film at 30 frames a second. The app's header lists its options.
