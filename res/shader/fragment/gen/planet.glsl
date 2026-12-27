#include fragment
#include math
#include noise
#include lava_field
#include planet_height

// A planet's surface, baked once into its cube map (`PlanetLook.bake`). Each texel:
//   x  height: 0.5 is the sea's level (terrain, include/planet_height); a band's place in its belt
//      (bands); the deck's swirl (deck)
//   y  variation: moisture and rock (terrain); storms (bands); the deck's finer swirl
//   z  the cloud field (a weather field: fronts, storm cells, latitude bands)
//   w  the share of water (0..1) of a world with drainage's lakes and rivers, below 0 (to -1) its playas; else
//      crack lines (an icy crust's cracks); on a lava world, the signed distance to its molten lava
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
    float lowlands; // 0..1: how far its continents are worn down (include/planet_height)
    float earthRadii; // its radius in Earth radii
    float carve;    // 1: carve the drainage's valleys (`drainage`), 0: the ground as it stands
};

#group 3
uniform sampler2D drainage;  // each drainage cell's channel (PlanetChannelMap; include/planet_channels)

#include planet_channels

#include texcube

// The seed's own place in the noise.
vec3 seedOffset() {
  return planetSeedOffset(seed);
}

// A giant's bands: latitude bands warped by turbulence, sheared at their jets, with storms.
vec4 giantBands(vec3 p, vec3 so) {
  float lat = asin(clamp(p.y, -1.0, 1.0));
  vec3 q = p * 2.0 + so;
  float turb = planetFbm(q * vec3(1.0, 3.0, 1.0), 5, 0.55) - 0.5;
  float y = lat / (0.5 * PI);
  float edge = abs(sin(y * bands * 0.5 * PI));
  float b = y + 0.1 * turb * (0.4 + 1.6 * (1.0 - edge)) / max(1.0, bands * 0.25);
  float band = 0.5 + 0.5 * sin(b * bands * 0.5 * PI + 3.0 * so.x);
  // Each band's own shade: some belts darker, some zones paler.
  float at = b * bands * 0.5, own = floor(at);
  band = mix(band, mix(smoothNoise(vec3(own * 3.7, so.y, 0.0)), smoothNoise(vec3((own + 1.0) * 3.7, so.y, 0.0)),
                       smoothstep(0.75, 1.0, at - own)), 0.35);
  // Storm ovals: one great spot at a mid latitude, small ones along the bands.
  float lon = atan(p.z, p.x);
  float spotLat = 0.35 * (so.z > 40.0 ? 1.0 : -1.0), spotLon = so.y;
  float dl = atan(sin(lon - spotLon), cos(lon - spotLon));
  // The great spot turns: its clouds wound round its middle, a pale collar round it.
  vec2 l = vec2(dl / 0.26, (lat - spotLat) / 0.095);
  float reach = length(l), wind = 5.0 * exp(-reach * reach);
  vec2 wound = vec2(cos(wind) * l.x - sin(wind) * l.y, sin(wind) * l.x + cos(wind) * l.y);
  float swirl = planetFbm(vec3(wound * vec2(1.2, 2.4), so.x), 5, 0.6);
  float ragged = reach + 0.5 * (swirl - 0.5);
  float spot = (1.0 - smoothstep(0.6, 1.05, ragged)) * saturate(0.65 + 2.2 * (swirl - 0.5));
  band = mix(band, 0.95, 0.6 * storms * smoothstep(0.7, 1.05, ragged) * (1.0 - smoothstep(1.1, 1.7, ragged)));
  float cells = 1.0 - smoothstep(0.0, 0.18, cellNoise(vec3(lon * 3.0, lat * 12.0, so.x), so.z));
  float stormField = storms * max(spot, 0.6 * cells * smoothstep(0.3, 0.9, planetFbm(q * 2.0 + 50.0, 2, 0.5)));
  return vec4(clamp(band, 0.0, 1.0), stormField, 0.0, 0.0);
}

// A cloud deck: broad swirls sheared by latitude (no surface seen).
vec4 deck(vec3 p, vec3 so) {
  float lat = asin(clamp(p.y, -1.0, 1.0));
  float a = 1.2 * sin(lat * 2.0);
  vec3 r = vec3(p.x * cos(a) - p.z * sin(a), p.y, p.x * sin(a) + p.z * cos(a));
  vec3 q = r * 2.0 + so;
  vec3 warp = vec3(planetFbm(q, 3, 0.5), planetFbm(q + 7.3, 3, 0.5), planetFbm(q + 13.1, 3, 0.5)) - 0.5;
  float swirl = planetFbm(q * vec3(1.0, 2.5, 1.0) + 2.0 * warp, 6, 0.55);
  float fine = planetFbm(q * 4.0 + 30.0 + warp, 4, 0.5);
  return vec4(swirl, fine, 0.0, 0.0);
}

// The cloud field: fronts and storm cells, more cloud at the equator and the sixtieth parallels,
// less at the thirtieth (where the air sinks), sheared by the latitude's winds.
float cloudField(vec3 p, vec3 so) {
  float lat = asin(clamp(p.y, -1.0, 1.0));
  float a = 0.2 * sin(lat * 6.0);
  vec3 r = vec3(p.x * cos(a) - p.z * sin(a), p.y, p.x * sin(a) + p.z * cos(a));
  vec3 q = r * 2.0 + so + 200.0;
  vec3 warp = vec3(planetFbm(q, 3, 0.5), planetFbm(q + 5.2, 3, 0.5), planetFbm(q + 11.7, 3, 0.5)) - 0.5;
  // Weather systems (where the cloud is) times their billows (its texture).
  float systems = planetFbm(q * 0.9 + 1.2 * warp, 3, 0.5);
  float billows = planetFbm(q * 4.0 + 0.8 * warp + 40.0, 5, 0.6);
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
  vec3 warp = vec3(planetFbm(q, 2, 0.5), planetFbm(q + 3.3, 2, 0.5), planetFbm(q + 8.1, 2, 0.5)) - 0.5;
  float n = abs(2.0 * planetFbm(q + 0.8 * warp, 4, 0.5) - 1.0);
  float m = abs(2.0 * planetFbm(q * 2.3 + 40.0 + warp, 3, 0.5) - 1.0);
  return max(1.0 - smoothstep(0.0, 0.035, n), 0.6 * (1.0 - smoothstep(0.0, 0.025, m)));
}

void main() {
  vec3 p = cubeMapDir(planetTexel(uv, cubeSize));
  vec3 so = seedOffset();
  vec4 o;
  if (style > 1.5) {
    o = deck(p, so);
  } else if (style > 0.5) {
    o = giantBands(p, so);
  } else {
    // The terrain and its volcanoes (include/planet_height), with no detail: the far body's.
    PlanetSurface s = PlanetSurface(seed, ocean, craters, maria, volcanoes, 0.0, lowlands, earthRadii, lava);
    vec3 base = planetBaseHeight(p, s);
    float plain;  // the far body has no finer detail to fade
    ChannelLake lake;
    ChannelRiver river;
    base.x = planetChanneled(base.x, planetPoint(p), carve, plain, lake, river);
    base.x = channelPlaya(base.x, lake);
    LavaPlace molten = planetLava(planetPoint(p), s);
    base.x = lavaGround(base.x, base.x, molten);
    o = vec4(base.x, base.z, 0.0, 0.0);
    o.z = rays > 0.0 ? rayField(p, so) : cloudField(p, so);
    if (lava > 0.0) {
      // Its rivers and lakes are lava as well.
      o.w = 100.0 * min(min(molten.flow, molten.pool), channelLava(planetPoint(p), o.x, carve, lake, river));
      if (ocean > 0.0) o.w = min(o.w, 100.0 * lavaSea(o.x));
    }
    if (lava <= 0.0 && cracks > 0.0) o.w = crackLines(p, so);
    // Its lakes, and its rivers and their beds by the share of a texel and a half they take, so every texel round one
    // holds some of it: where the ground looks for the river itself (include/planet_surface).
    if (carve > 0.0 && lava <= 0.0) {
      float foot = 1.5 * length(fwidth(p)) * 0.7071;
      o.w = channelLakeDepth(base.x, lake) > 0.0 ? 1.0 : 0.0;
      o.w = max(o.w, channelCover(river.outside, river.wide, foot));
      // And where a closed lake has dried, below 0: how even its playa lies.
      if (o.w <= 0.0 && lake.share >= kLakeShore && lake.floorH > lake.level) {
        o.w = smoothstep(0.4, 1.0, (base.x - lake.level) / (lake.floorH - lake.level)) - 1.0;
      }
      if (o.w == 0.0 && channelCover(river.beside, river.bed, foot) > 0.0) o.w = 0.002;
    }
  }
  outColor = o;
}
