/* Auto exposure (Modules/Rendering/Managers/ExposureManager): the layout of its
   textures and the night look applied with it.

   filter/exposure_meter   the scene's luminance on a small grid: per cell, the
                           log2 luminance of what has depth (a surface) and of
                           what has none (the backdrop, glows over it), and the
                           share of each.
   filter/exposure_white   how much of each cell is white ground (snow, ice, salt),
                           from the G-buffer.
   filter/exposure_histogram  a log2-luminance histogram of the grid, one row
                           per band of the grid's rows; the column past the
                           last bin holds the band's total, surface and white weight.
   filter/exposure_reduce  the bands summed into one row, laid out the same.
   filter/exposure_adapt   the histogram's metered level, the exposure it asks
                           for and the exposure adapted toward it over time:
                           one texel, read by the scene's composite. */

// Bins of the histogram and the log2 luminance they span: below the first bin's
// floor everything counts as the first bin (black), above the last as the last.
const int kExposureBins = 64;
const float kExposureLogMin = -18.0;
const float kExposureLogMax = 8.0;

float exposureBinOf(float logLum) {
  float t = (logLum - kExposureLogMin) / (kExposureLogMax - kExposureLogMin);
  return clamp(floor(t * float(kExposureBins)), 0.0, float(kExposureBins - 1));
}

float exposureBinCenter(float bin) {
  return kExposureLogMin + (bin + 0.5) * (kExposureLogMax - kExposureLogMin) / float(kExposureBins);
}

// The adapted state (filter/exposure_adapt's texel): x the exposure in EV
// relative to the tonemap's own (what multiplies the scene: exp2(x)), y the
// night look's strength (0..1), z the EV the meter asked for this frame, w the
// metered log2 luminance (the last two for diagnostics).

// Scotopic (rod) luminance of a linear sRGB colour, scaled so a white keeps its
// photopic luminance: Jensen et al., "A Physically-Based Night Sky" (2001),
// V = Y (1.33 (1 + (Y + Z) / X) - 1.68), divided by its value for D65 white.
float scotopicLum(vec3 c) {
  vec3 xyz = mat3(0.4124, 0.2126, 0.0193,
                  0.3576, 0.7152, 0.1192,
                  0.1805, 0.0722, 0.9505) * max(c, vec3(0.0));
  float v = xyz.y * (1.33 * (1.0 + (xyz.y + xyz.z) / max(xyz.x, 1e-6)) - 1.68);
  return max(v, 0.0) / 2.5733;
}

// The night look (the Purkinje shift): with the eye dark adapted (`night` 0..1)
// a dim pixel is seen by the rods: their luminance (blue brighter, red darker
// than by day), without colour, tinted toward `tint` (a blue of luminance 1).
// A pixel bright enough for the cones (`coneLo`..`coneHi`, exposed) keeps its
// colour: city lights and engine glows at night.
vec3 exposureNight(vec3 c, float night, vec3 tint, float coneLo, float coneHi) {
  if (night <= 0.0) return c;
  float photopic = dot(c, vec3(0.2126, 0.7152, 0.0722));
  float rods = night * (1.0 - smoothstep(coneLo, coneHi, photopic));
  return mix(c, scotopicLum(c) * tint, rods);
}
