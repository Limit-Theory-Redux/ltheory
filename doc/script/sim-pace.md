# The world's speed at very low frame rates

The simulation does one step a frame, as long as the frame took (0.25 s at most). At a few frames a second such a
step carries a ship past its turn, and the player can neither steer nor aim. So the game slows the world down a
little while the frame rate is very low, which keeps the steps short.

Full speed is the goal:

- it begins only when the typical frame of the last 24 is slower than 15 frames a second. Stutters and loading
  don't count, and neither do the frames while the world is held (a jump, a save);
- the speed follows the frame rate, down to 50 % and no lower. Below 4 frames a second the world still falls further
  behind the clock, as at any speed, because a step is cut off at 0.25 s; the notice and the panel show the speed it
  really runs at;
- it eases down and back up, and is at 100 % again once the rate holds 18 frames a second.

A frame costs nearly the same either way, since it does one step at any speed. This keeps the game playable where it
is slow; it doesn't make it faster.

**Settings > Interface > Slow Down at Low FPS** turns it off. While the world is slowed
down, a line at the bottom left of the flight view says so, with its speed (`SlowWorldNotice`). The
[performance panel](perf-panel.md) always shows the speed, and the log has a line for each change.

It stays off while paused, in photo mode, with a fixed step, in captures and in test apps;
`LTHEORY_SIM_PACE=1` turns it on for a test app, `0` turns it off in the game.

The thresholds are in `script/Core/Util/SimPace.lua`; `Application:paceFactor` applies it. The test is
`Core/SimPaceTest`.
