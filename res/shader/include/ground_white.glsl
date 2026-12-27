/* -- How white a planet's ground is, for the exposure ------------------------------------
   From -1 (as black as a lava world's crust) over 0 (neither) to 1 (white: snow, ice, salt). The G-buffer holds it in
   the ground's roughness lane, which lights nothing (include/deferred: `setGroundWhite`), and a picture of the ground
   kept in 8 bits holds it too.
----------------------------------------------------------------------------- */

// In the G-buffer: from 2 (neither) to 3 (white), over any roughness, and past 3, up to 4, how black. Its 16-bit steps
// there are 1/512, so ground less black than 1/256 counts as neither: it would round to 3, which is white.
float groundWhiteLane(float white) {
  return white < -1.0 / 256.0 ? 3.0 - white : 2.0 + max(white, 0.0);
}

// What a lane of the G-buffer says; 0 for a roughness, and where nothing was drawn.
float groundWhiteOfLane(float lane) {
  return lane > 3.0 ? max(3.0 - lane, -1.0) : clamp(lane - 2.0, 0.0, 1.0);
}

// In 8 bits, 0 exactly 128.
float packGroundWhite(float white) {
  return (128.0 + 127.0 * white) / 255.0;
}

float unpackGroundWhite(float kept) {
  return (kept * 255.0 - 128.0) / 127.0;
}
