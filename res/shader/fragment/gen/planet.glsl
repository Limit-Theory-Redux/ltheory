#include fragment
#include math
#include noise
#include volcano

// A planet's surface, baked once into its cube map (`PlanetLook.bake`). Each texel:
//   x  height: 0.5 is the sea's level (terrain); a band's place in its belt (bands); the deck's
//      swirl (deck)
//   y  variation: moisture and rock (terrain); storms (bands); the deck's finer swirl
//   z  the cloud field (a weather field: fronts, storm cells, latitude bands); the bands' streaks
//   w  crack lines (an icy crust's cracks); on a lava world, the signed distance to its molten lava
//      (hundredths of a radian over the surface, below 0 within it: its edges stay sharp however close)
// Design: doc/script/planets.md

#group 2
layout(std140) uniform Params {
    vec4 genLook;   // face data written by TexGen.Cube (must stay the first three members)
    vec4 genUp;
    vec4 genSize;   // x = face size in pixels
    float seed;     // 0..1
    float style;    // 0 terrain, 1 bands, 2 deck
    float craters;  // 0..1
    float bands;    // belts round a giant
    float storms;   // 0..1
    float ocean;    // the share of the surface under its sea
    float cracks;   // 0..1
    float maria;    // 0..1: basins of dark basalt that flooded the craters in them
    float rays;     // 0..1: bright streaks round young craters (written where the cloud field goes)
    float lava;     // 0..1: how much of a cracked crust's lava shows (cracks open, lakes, seas)
    float volcanoes; // 0..1: the share of its volcanoes that are active (include/volcano)
};

#include texcube

// The seed's own place in the noise.
vec3 seedOffset() {
  return 61.0 * noise3(seed * 91.71 + 3.1) + vec3(7.0, 13.0, 29.0);
}

float fbm(vec3 p, int octaves, float gain) {
  float a = 0.0, w = 0.5, tw = 0.0;
  for (int i = 0; i < octaves; ++i) {
    a += w * smoothNoise(p);
    tw += w;
    p = p * 2.03 + vec3(17.1, 5.3, 11.7);
    w *= gain;
  }
  return a / tw;
}

// Ridged noise: sharp crests where the noise crosses its middle, each octave weighted by the last
// (crests branch from crests, as mountain chains do).
float ridged(vec3 p, int octaves) {
  float a = 0.0, w = 0.5, tw = 0.0, prev = 1.0;
  for (int i = 0; i < octaves; ++i) {
    float n = 1.0 - abs(2.0 * smoothNoise(p) - 1.0);
    n *= n;
    a += w * n * prev;
    tw += w;
    prev = n;
    p = p * 2.1 + vec3(31.7, 2.9, 8.3);
    w *= 0.5;
  }
  return a / tw;
}

// Craters at one scale: a bowl and a raised rim round each, of its own size, some cells without one.
float craterField(vec3 p, float salt) {
  vec3 f = floor(p);
  float h = 0.0;
  for (int x = -1; x <= 1; ++x)
  for (int y = -1; y <= 1; ++y)
  for (int z = -1; z <= 1; ++z) {
    vec3 c = f + vec3(float(x), float(y), float(z));
    vec3 r = noise3(noise(vec4(c, salt)) * 113.1);
    if (r.z < 0.35) continue;
    float radius = 0.12 + 0.33 * r.x * r.x;
    float d = length(p - (c + r)) / radius;
    if (d > 1.6) continue;
    float bowl = d < 1.0 ? (d * d - 1.0) * 0.8 : 0.0;
    float rim = exp(-pow2((d - 1.0) * 4.5)) * 0.35;
    h += (bowl + rim) * radius;
  }
  return h;
}

// The share of a roughly normal height below `v`: where the sea's level sits for its share.
float levelFor(float share) {
  share = clamp(share, 0.001, 0.999);
  return 0.5 + 0.085 * log(share / (1.0 - share));
}

vec4 terrain(vec3 p, vec3 so) {
  vec3 q = p * 1.7 + so;
  // Continents: a domain-warped field, broad basins and steep shelves.
  vec3 warp = vec3(fbm(q + 1.7, 3, 0.5), fbm(q + 9.2, 3, 0.5), fbm(q + 23.1, 3, 0.5)) - 0.5;
  float c = fbm(q + 1.6 * warp, 7, 0.52);
  float level = ocean > 0.0 ? levelFor(ocean) : 0.2;
  float land = (c - level) / max(0.05, 0.8 - level);
  // Mountains: ridged chains along the boundaries of low-frequency plates, on land.
  float plates = 1.0 - abs(2.0 * fbm(q * 0.8 + 40.0 + 0.5 * warp, 3, 0.5) - 1.0);
  float belt = smoothstep(0.6, 0.95, plates);
  float mountains = ridged(q * 3.0 + 70.0, 6) * (0.25 + 0.75 * belt);
  land += mountains * 0.55 * smoothstep(-0.02, 0.12, land);
  // Maria: broad basins, lowered and smoothed (lava filled them and the craters in them).
  float mare = 0.0;
  if (maria > 0.0) {
    float b = fbm(q * 0.7 + 150.0 + 0.6 * warp, 4, 0.5);
    // From a sixth of the surface (maria 0) to a third and more (maria 1), as fbm spreads.
    float edge = 0.6 - 0.1 * maria;
    mare = smoothstep(edge, edge + 0.03, b);
    land = mix(land, 0.04 + 0.05 * (c - 0.5), mare);
  }
  // Craters at two scales; the maria hold only the small, younger ones.
  if (craters > 0.0) {
    land += craters * (0.9 * (1.0 - mare) * craterField(p * 6.0 + so, 1.3)
                       + 0.6 * craterField(p * 17.0 + so, 7.7));
  }
  float h = land >= 0.0 ? 0.5 + 0.5 * clamp(land, 0.0, 1.0) : 0.5 - 0.5 * clamp(-land * 1.5, 0.0, 1.0);
  float variation = fbm(q * 2.6 + 90.0 + warp, 5, 0.55);
  // The maria's mark on the ground's shade, below every variation.
  variation = mix(variation, 0.15 * variation, mare);
  return vec4(h, variation, 0.0, 0.0);
}

// A giant's bands: latitude bands warped by turbulence, sheared at their jets, with storms.
vec4 giantBands(vec3 p, vec3 so) {
  float lat = asin(clamp(p.y, -1.0, 1.0));
  vec3 q = p * 2.0 + so;
  float turb = fbm(q * vec3(1.0, 3.0, 1.0), 5, 0.55) - 0.5;
  float y = lat / (0.5 * PI);
  float edge = abs(sin(y * bands * 0.5 * PI));
  float b = y + 0.1 * turb * (0.4 + 1.6 * (1.0 - edge)) / max(1.0, bands * 0.25);
  float band = 0.5 + 0.5 * sin(b * bands * 0.5 * PI + 3.0 * so.x);
  // Each band's own shade: some belts darker, some zones paler.
  band = mix(band, smoothNoise(vec3(floor(b * bands * 0.5) * 3.7, so.y, 0.0)), 0.35);
  // Storm ovals: one great spot at a mid latitude, small ones along the bands.
  float lon = atan(p.z, p.x);
  float spotLat = 0.35 * (so.z > 40.0 ? 1.0 : -1.0), spotLon = so.y;
  float dl = atan(sin(lon - spotLon), cos(lon - spotLon));
  float spot = exp(-pow2(dl / 0.22) - pow2((lat - spotLat) / 0.08));
  float cells = 1.0 - smoothstep(0.0, 0.18, cellNoise(vec3(lon * 3.0, lat * 12.0, so.x), so.z));
  float stormField = storms * max(spot, 0.6 * cells * smoothstep(0.3, 0.9, fbm(q * 2.0 + 50.0, 2, 0.5)));
  // Streaks along the flow.
  float streaks = fbm(vec3(p.x * 3.0, p.y * 60.0, p.z * 3.0) + so, 4, 0.5);
  return vec4(clamp(band, 0.0, 1.0), stormField, streaks, 0.0);
}

// A cloud deck: broad swirls sheared by latitude (no surface seen).
vec4 deck(vec3 p, vec3 so) {
  float lat = asin(clamp(p.y, -1.0, 1.0));
  float a = 1.2 * sin(lat * 2.0);
  vec3 r = vec3(p.x * cos(a) - p.z * sin(a), p.y, p.x * sin(a) + p.z * cos(a));
  vec3 q = r * 2.0 + so;
  vec3 warp = vec3(fbm(q, 3, 0.5), fbm(q + 7.3, 3, 0.5), fbm(q + 13.1, 3, 0.5)) - 0.5;
  float swirl = fbm(q * vec3(1.0, 2.5, 1.0) + 2.0 * warp, 6, 0.55);
  float fine = fbm(q * 4.0 + 30.0 + warp, 4, 0.5);
  return vec4(swirl, fine, 0.0, 0.0);
}

// The cloud field: fronts and storm cells, more cloud at the equator and the sixtieth parallels,
// less at the thirtieth (where the air sinks), sheared by the latitude's winds.
float cloudField(vec3 p, vec3 so) {
  float lat = asin(clamp(p.y, -1.0, 1.0));
  float a = 0.2 * sin(lat * 6.0);
  vec3 r = vec3(p.x * cos(a) - p.z * sin(a), p.y, p.x * sin(a) + p.z * cos(a));
  vec3 q = r * 2.0 + so + 200.0;
  vec3 warp = vec3(fbm(q, 3, 0.5), fbm(q + 5.2, 3, 0.5), fbm(q + 11.7, 3, 0.5)) - 0.5;
  // Weather systems (where the cloud is) times their billows (its texture).
  float systems = fbm(q * 0.9 + 1.2 * warp, 3, 0.5);
  float billows = fbm(q * 4.0 + 0.8 * warp + 40.0, 5, 0.6);
  float c = 0.62 * systems + 0.38 * billows;
  float belts = 0.88 + 0.12 * cos(lat * 6.0);
  return clamp(0.5 + (c - 0.5) * 1.3 * belts, 0.0, 1.0);
}

// Ray streaks: bright ejecta thrown out radially by a few young craters, fading with distance.
float rayField(vec3 p, vec3 so) {
  float r = 0.0;
  for (int i = 0; i < 7; ++i) {
    vec3 c = normalize(noise3(so.x * 0.37 + float(i) * 17.31) * 2.0 - 1.0 + 1e-3);
    float size = 0.03 + 0.05 * noise(vec4(c, so.y));
    float d = acos(clamp(dot(p, c), -1.0, 1.0));
    if (d > 1.4) continue;
    // Its direction round the crater: the streaks are narrow wedges of it.
    vec3 t = normalize(cross(c, abs(c.y) > 0.9 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0)));
    vec3 b = cross(c, t);
    vec3 dp = p - c * dot(p, c);
    float a = atan(dot(dp, b), dot(dp, t));
    // Streaks of their own widths, broken along their length.
    float streak = smoothstep(0.5, 0.85, smoothNoise(vec3(a * 9.0, float(i) * 3.1, so.z)))
      * (0.35 + 0.65 * smoothNoise(vec3(a * 31.0, d * 18.0, float(i) + so.y)));
    float fade = exp(-d / (7.0 * size)) * smoothstep(size * 0.8, size * 1.6, d);
    float halo = exp(-pow2(d / (size * 1.6)));
    r = max(r, max(streak * fade, 0.8 * halo) * (0.4 + 0.6 * noise(vec4(c, so.z))));
  }
  return r;
}

// Crack lines: thin where a warped noise crosses its middle.
float crackLines(vec3 p, vec3 so) {
  vec3 q = p * 3.5 + so + 300.0;
  vec3 warp = vec3(fbm(q, 2, 0.5), fbm(q + 3.3, 2, 0.5), fbm(q + 8.1, 2, 0.5)) - 0.5;
  float n = abs(2.0 * fbm(q + 0.8 * warp, 4, 0.5) - 1.0);
  float m = abs(2.0 * fbm(q * 2.3 + 40.0 + warp, 3, 0.5) - 1.0);
  return max(1.0 - smoothstep(0.0, 0.035, n), 0.6 * (1.0 - smoothstep(0.0, 0.025, m)));
}

// A cell's centre in a cellular field, kept to the middle of its cell, so the cells round the nearest
// centre's own hold every border near a point.
vec3 plateCentre(vec3 c, float salt) {
  return c + 0.15 + 0.7 * noise3(noise(vec4(c, salt)) * 113.1);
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
// pinching shut along its length, more of them open the more of the lava shows; thinner cracks branch off
// them into the plates and taper out; lakes pool where cracks meet, and seas over the lowest ground (`h`).
float lavaField(vec3 p, vec3 so, float h) {
  const float kPlates = 2.6;  // plates across a radian
  const float kBranches = 3.2; // branch cracks' cells to a plate's
  vec3 q = p * kPlates + so + 500.0;
  vec3 warp = vec3(fbm(q * 1.3, 3, 0.5), fbm(q * 1.3 + 4.1, 3, 0.5), fbm(q * 1.3 + 9.7, 3, 0.5)) - 0.5;
  vec3 w = q + 0.5 * warp;

  // The plates' borders: open where their own value is below the share that shows.
  vec4 b = plateBorders(w, 1.0);
  float border = b.x / kPlates;
  float open = 1.0 - smoothstep(lava * 1.5 - 0.1, lava * 1.5 + 0.1, b.z);
  float along = smoothstep(0.32, 0.62, fbm(q * 5.0 + 70.0, 3, 0.5));
  float width = 0.0045 * open * along * (0.35 + 1.3 * fract(b.z * 7.13)) * (0.6 + 0.8 * lava);
  float sd = border - width;

  // Branches: the borders of smaller cells, some of them, wider near the cracks they leave.
  vec4 c = plateBorders(w * kBranches + 31.0, 2.0);
  float near = exp(-max(sd, 0.0) / 0.05);
  float branch = (1.0 - smoothstep(0.45, 0.6, c.z)) * smoothstep(0.4, 0.7, fbm(q * 14.0 + 11.0, 3, 0.5));
  float branchWidth = 0.0022 * branch * (0.2 + 0.8 * near) * (0.5 + lava) * open;
  sd = min(sd, c.x / (kPlates * kBranches) - branchWidth);

  // Lakes where open borders meet, ragged round their shores.
  float junction = length(b.xy) / kPlates;
  float lake = 0.02 * smoothstep(0.45, 0.9, fract((b.z + b.w) * 13.7)) * (0.3 + lava) * open;
  float shore = 0.008 * (fbm(q * 9.0 + 3.0, 3, 0.5) - 0.5);
  sd = min(sd, junction - lake + shore);

  // Seas over the lowest ground, on worlds where much of the lava shows.
  float sea = 0.5 + 0.12 * smoothstep(0.3, 0.6, lava);
  sd = min(sd, (h - sea) * 1.2 + shore);
  return sd;
}

// The active volcanoes' cones round `p`: x the height they add (shields, a caldera sunk in each summit),
// y the signed distance (radians) to their lava: the caldera's lake and the flows down their flanks, each
// winding its own way and thinning toward its end.
vec2 volcanoField(vec3 p) {
  vec2 o = vec2(0.0, 1e30);
  int n = volcanoCount(volcanoes);
  for (int i = 0; i < kVolcanoes; ++i) {
    if (i >= n) break;
    vec4 v = volcanoAt(i, seed);
    if (dot(p, v.xyz) < 0.9) continue;
    vec2 l = volcanoLocal(p, v.xyz);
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
      float heading = dir + 0.5 * (smoothNoise(vec3(d * 40.0, salt, seed * 10.0)) - 0.5);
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

void main() {
  vec3 p = cubeMapDir(uv);
  vec3 so = seedOffset();
  vec4 o;
  if (style > 1.5) {
    o = deck(p, so);
  } else if (style > 0.5) {
    o = giantBands(p, so);
  } else {
    o = terrain(p, so);
    o.z = rays > 0.0 ? rayField(p, so) : cloudField(p, so);
    if (volcanoes > 0.0) {
      vec2 v = volcanoField(p);
      o.x = min(1.0, o.x + v.x);
      if (lava > 0.0) o.w = 100.0 * min(lavaField(p, so, o.x), v.y);
    } else if (lava > 0.0) {
      o.w = 100.0 * lavaField(p, so, o.x);
    }
    if (lava <= 0.0 && cracks > 0.0) o.w = crackLines(p, so);
  }
  outColor = o;
}
