# Cost capture

A cost capture lists what the frames of the view on screen go to, part by part and the costliest
first: every system on the main thread, every render pass on the GPU and every material within them.
Use it to find what to make faster, and to see what a change gained. The
[benchmark tour](benchmark-tour.md) finds *where* the game is slow; a capture finds *what* is slow
there.

## Taking one

- **Ctrl+F10**, in any app, for the view on screen;
- **`LTHEORY_COSTS_AT=<s,s,...>`**, that many seconds after the start, for scripted runs of a testbed;
- **the benchmark tour** takes one partway through each leg that stays in one place, and puts it in
  its report and its digest (`LTHEORY_TOUR_COSTS=0` leaves them out);
- **`CostCapture:start(function(result) ... end)`** from code.

The costliest rows go to the log, and all of them as JSON to `costs/` in the game's files folder, or
to the path `LTHEORY_COSTS_FILE` gives.

## What it measures

A capture runs over some frames in three stages:

1. **Ordinary frames.** The frame's time, and each event subscriber's (a system's handler of an
   event) with the memory it allocated. The rows add up to the mean frame: time no subscriber holds
   has rows of its own (the scheduler's tasks, the event bus, the wait for the render thread, and the
   rest). Sections marked inside a subscriber (`SubscriberProfile:mark`) are listed apart, as parts.
2. **Each GPU pass by itself.** In an ordinary frame the passes overlap: a tile-based GPU works on one
   pass's vertices while it shades another's pixels, so the passes' times add up to more than the
   frame and can't be compared. Here each pass is submitted alone and waited for, so its time is its own.
3. **Each GPU pass split by material.** A row is a pass and a program: `Scene.Opaque:
   material/planet_terrain (terrain)`, the fragment shader and the vertex shader. A split pass loads
   and stores its targets again, and the GPU no longer skips what a later material covers, so these
   times are near what each material costs, not exactly it.

It also lists the textures the renderer holds by kind (size, format, mip levels), the largest first.

The simulation is held through the last two stages, so they measure one view. The game is slow while
they run; the hitch recorder and the tour leave those frames out. Without a capture nothing is
submitted apart or waited for.

The passes by themselves add up to about the GPU's time in an ordinary frame, or somewhat more, as
nothing overlaps. When they add up to far more, the GPU ran at a lower clock between them, or another
program used it.

## Comparing two

```sh
tools/costs/compare.py before.json after.json
```

It takes two captures, or two tours' digests (`LTHEORY_TOUR_DIGEST`), whose legs it compares by name,
and lists the rows that changed, the largest change first.

## Where it is

`script/Shared/Tools/CostCapture.lua` runs a capture and writes it; `SubscriberProfile` hands it the
main thread's times. The GPU's half is `Renderer:gpuCapture(mode)` with `gpuCaptureFrames()` and
`gpuCaptureReport()`; `gpuCaptureTextures()` is its list of textures (`engine/lib/phx/src/render/thread/gpu_timing.rs`, `GpuCapture`).
