#ifndef include_lava_field
#define include_lava_field

#include noise
#include volcano

/* -- Lava fields -----------------------------------------------------------------
   Where a lava world's lava is: its cracked crust's open plate borders, the cracks
   branching from them, lakes and seas, and its volcanoes' calderas and flows. The
   bake writes the signed distance to it into the surface map; the material, close
   up, evaluates the same field again at each pixel, finer than the map's texels.
---------------------------------------------------------------------------------- */

// The seed's own place in the noise (`seed` 0..1).
vec3 lavaSeedOffset(float seed) {
  return 61.0 * noise3(seed * 91.71 + 3.1) + vec3(7.0, 13.0, 29.0);
}

// Fractal noise, 0..1: `octaves` layers of value noise, each `gain` as strong as the last.
float lavaFbm(vec3 p, int octaves, float gain) {
  float a = 0.0, w = 0.5, tw = 0.0;
  for (int i = 0; i < octaves; ++i) {
    a += w * smoothNoise(p);
    tw += w;
    p = p * 2.03 + vec3(17.1, 5.3, 11.7);
    w *= gain;
  }
  return a / tw;
}

// A cell's centre in a cellular field, kept 0.27 of a cell from its walls: then no centre two cells away can
// be nearer a point than its own cell's ((1 + 0.27) >= sqrt(3) * (1 - 0.27)), so the cells round a point
// always hold its nearest centre, and that centre's neighbours every border near it.
vec3 plateCentre(vec3 c, float salt) {
  return c + 0.27 + 0.46 * noise3(noise(vec4(c, salt)) * 113.1);
}

// The borders between a cellular field's cells round `p` (a crust's plates): x the distance to the nearest
// border, y to the next nearest (both small where borders meet), z and w a value of each of those borders
// of its own (the same from either side).
vec4 plateBorders(vec3 p, float salt) {
  vec3 f = floor(p);
  vec3 cell = f, centre = f;
  float best = 1e30;
  for (int x = -1; x <= 1; ++x)
  for (int y = -1; y <= 1; ++y)
  for (int z = -1; z <= 1; ++z) {
    vec3 c = f + vec3(float(x), float(y), float(z));
    vec3 r = plateCentre(c, salt);
    float d = dot(p - r, p - r);
    if (d < best) { best = d; cell = c; centre = r; }
  }
  vec4 b = vec4(1e30, 1e30, 0.0, 0.0);
  for (int x = -1; x <= 1; ++x)
  for (int y = -1; y <= 1; ++y)
  for (int z = -1; z <= 1; ++z) {
    if (x == 0 && y == 0 && z == 0) continue;
    vec3 c = cell + vec3(float(x), float(y), float(z));
    vec3 r = plateCentre(c, salt);
    // The distance to the plane halfway between the two centres: their cells' border.
    float d = dot(0.5 * (centre + r) - p, normalize(r - centre));
    float id = noise(vec4(c + cell, salt + 7.0));
    if (d < b.x) b = vec4(d, b.x, id, b.z);
    else if (d < b.y) b = vec4(b.x, d, b.z, id);
  }
  return b;
}

// Lava under a cracked crust: the signed distance (radians over the surface) to the nearest molten lava,
// below 0 within it. The crust's plates part along their borders, each border opening to its own width and
// narrowing along its length, more of them open the more of the lava shows (`lava`, 0..1); thinner cracks
// branch off them into the plates and taper out; lakes pool along the open cracks, and seas over the lowest
// ground (`h`).
float lavaField(vec3 p, vec3 so, float h, float lava) {
  const float kPlates = 2.6;  // plates across a radian
  const float kBranches = 3.2; // branch cracks' cells to a plate's
  vec3 q = p * kPlates + so + 500.0;
  vec3 warp = vec3(lavaFbm(q * 1.3, 3, 0.5), lavaFbm(q * 1.3 + 4.1, 3, 0.5),
                   lavaFbm(q * 1.3 + 9.7, 3, 0.5)) - 0.5;
  vec3 w = q + 0.5 * warp;

  // The plates' borders: open where their own value is below the share that shows, each to its own width,
  // narrowing along its length. The nearest two borders each, so nothing jumps where they swap.
  vec4 b = plateBorders(w, 1.0);
  float along = 0.3 + 0.7 * smoothstep(0.3, 0.65, lavaFbm(q * 3.0 + 70.0, 3, 0.5));
  float reach = 0.0045 * along * (0.6 + 0.8 * lava);
  vec2 open = 1.0 - smoothstep(vec2(lava * 1.5 - 0.1), vec2(lava * 1.5 + 0.1), b.zw);
  vec2 width = reach * open * (0.35 + 1.3 * fract(b.zw * 7.13));
  // Closed borders only scar the crust: kept a little way off the lava's distance, the narrowest open ones
  // eased toward them (no step that the map's texels would show).
  vec2 shut = 0.03 * (1.0 - smoothstep(vec2(0.0), vec2(0.002), width));
  float sd = min(b.x / kPlates - width.x + shut.x, b.y / kPlates - width.y + shut.y);

  // Branches: the borders of smaller cells, some of them, wider near the cracks they leave.
  vec4 c = plateBorders(w * kBranches + 31.0, 2.0);
  float near = exp(-max(sd, 0.0) / 0.05);
  float branchy = smoothstep(0.4, 0.7, lavaFbm(q * 14.0 + 11.0, 3, 0.5)) * max(open.x, open.y);
  vec2 branch = (1.0 - smoothstep(vec2(0.45), vec2(0.6), c.zw)) * branchy;
  vec2 branchWidth = 0.0022 * branch * (0.2 + 0.8 * near) * (0.5 + lava);
  float scale = kPlates * kBranches;
  // Closed branches are no lava at all: their borders kept out of the distance (eased in, as the plates').
  vec2 closed = 0.05 * (1.0 - smoothstep(vec2(0.0), vec2(0.001), branchWidth));
  sd = min(sd, min(c.x / scale - branchWidth.x + closed.x, c.y / scale - branchWidth.y + closed.y));

  // Lakes pooled along the open cracks, ragged round their shores.
  float pool = lavaFbm(q * 1.7 + 23.0, 3, 0.5);
  float shore = 0.008 * (lavaFbm(q * 9.0 + 3.0, 3, 0.5) - 0.5);
  float lakes = 0.7 - 0.1 * lava;
  // Lakes keep to open cracks: the nearest border's openness, its neighbour's blended in as they meet.
  float opens = mix(0.5 * (open.x + open.y), open.x, smoothstep(0.0, 0.15, b.y - b.x));
  sd = min(sd, (lakes - pool) * 0.25 + 1.5 * b.x / kPlates * (1.5 - opens) + shore);

  // Seas over the lowest ground, on worlds where much of the lava shows.
  float sea = 0.5 + 0.12 * smoothstep(0.3, 0.6, lava);
  sd = min(sd, (h - sea) * 1.2 + shore);
  return sd;
}

// The active volcanoes' cones round the direction `hi + lo` (its parts kept apart for precision,
// `volcanoLocal`): x the height they add (shields, a caldera sunk in each summit), y the signed distance
// (radians) to their lava: the caldera's lake and the flows down their flanks, each winding its own way and
// thinning toward its end.
vec2 volcanoField(vec3 hi, vec3 lo, float seed, float volcanoes) {
  vec3 p = hi + lo;
  vec2 o = vec2(0.0, 1e30);
  int n = volcanoCount(volcanoes);
  for (int i = 0; i < kVolcanoes; ++i) {
    if (i >= n) break;
    vec4 v = volcanoAt(i, seed);
    if (dot(p, v.xyz) < 0.9) continue;
    vec2 l = volcanoLocal(hi, lo, v.xyz);
    float d = length(l);
    float x = d / v.w;
    if (x > 2.5) continue;
    // A shield: broad and low, steeper near its summit, its caldera a step down within it.
    float cone = pow(saturate(1.0 - x / 2.5), 2.2) * 0.22 - 0.05 * (1.0 - smoothstep(0.12, 0.2, x));
    o.x += cone;
    float caldera = d - 0.16 * v.w;
    float a = atan(l.y, l.x);
    for (int k = 0; k < 5; ++k) {
      float salt = float(i) * 7.0 + float(k);
      float dir = 6.2832 * noise(vec4(v.xyz, salt + seed));
      float reach = v.w * (1.2 + 1.6 * noise(vec4(v.xyz, salt + seed + 3.1)));
      // Winding downhill: its heading drifts with the distance.
      float heading = dir + 0.3 * (smoothNoise(vec3(d * 40.0, salt, seed * 10.0)) - 0.5);
      float off = a - heading;
      off = atan(sin(off), cos(off));
      if (abs(off) > 1.2) continue;
      float across = d * sin(abs(off));
      float width = 0.003 * saturate(1.0 - d / reach) * (0.6 + 0.6 * noise(vec4(v.xyz, salt + 9.0)));
      caldera = min(caldera, across - width);
    }
    o.y = min(o.y, caldera);
  }
  return o;
}

vec2 volcanoField(vec3 p, float seed, float volcanoes) {
  return volcanoField(p, vec3(0.0), seed, volcanoes);
}

#endif
