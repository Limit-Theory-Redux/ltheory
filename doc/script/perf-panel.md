# Performance panel

A panel in the window's bottom-right corner with the game's live performance figures, drawn over
everything else: in flight, docked, on the map and in the menus. It is a developer tool, not part of
the HUD: the HUD's settings and presets don't move or hide it.

## Showing it

- **Settings > Interface > Performance Panel** shows it until it is switched off; the setting is
  saved with the others in `user.ini`.
- **`ltr --perf-panel`** shows it for that run, whatever the setting.
- The [benchmark tour](benchmark-tour.md) shows it whatever the setting (`PerfPanel:force`).

In capture mode (`LTHEORY_CAPTURE`) the setting alone doesn't show it, so captures stay the same;
the flag and the tour still do.

## What it shows

- frames a second, the frame's time, the world's speed (1.00x is the clock's; less, in amber, when it is
  [slowed at very low frame rates](sim-pace.md), in slow motion or paused), and a graph of the last five seconds, each bar the slowest
  frame of its slice of time (green to 60 frames a second, amber to 30, red past that);
- the median, 95%, 99% and worst frame of the last five seconds, or, in the tour, of the leg;
- the main thread's, the render thread's and the GPU's time a frame, the GPU's share of the frame
  and the draw calls. Windows doesn't give a process the driver's GPU usage: the share of the frame
  the GPU worked is the nearest figure the game has;
- what the render thread's time goes to: the command buffers submitted and the time that took, uploads,
  and shaders made while the frame waited for them. Below it what it waits for, which is not in its
  bar: the GPU, and the picture's turn on the screen;
- the GPU's three heaviest render passes and their time a frame (without GPU timing, none);
- the process's memory since the panel was shown, with a tick at each of the tour's legs, the Lua
  heap, the textures' memory and the entities;
- the hitches of the last minute, or, in the tour, of the leg, and what the worst of them went to.

## What it costs

Hidden, the panel reads nothing. Shown, it reads the renderer's figures every frame and the memory
and entities twice a second, and its drawing is part of every frame it measures (under a
millisecond in a release build). While it shows, the hitch recorder (`HitchRecorder`) runs, so the
log gets a line for each hitch; the panel turns it off again when it hides, unless
`LTHEORY_HITCH_LOG` or the tour turned it on.

The panel is `script/Shared/Tools/PerfPanel.lua`; the application ticks it each frame and draws it
(`Application:eventLoop`, `Application:onPostRender`). For more than it shows, the render info
overlay (Ctrl+Shift+F3) and the [stats server](../STAT_SERVER.md) give the renderer's figures in
detail.
