#ifndef include_hull_cut
#define include_hull_cut

/* -- A hull sinking into an opening ------------------------------------------------
   A ship on its way through a wormhole's opening is drawn only as far as it is in
   front of the opening's plane; along the cut the opening's gas burns on the hull in
   a thin, uneven line (`Shared/Rendering/HullCut` fills the values).

   Usage: #include deferred and draw_block, then #include hull_cut (needs `pos`, camera-relative)
     cutHull()          call last in main: drops what is past the plane. In Metal a shader runs on
                        after a `discard`, so its outputs are empty by then and nothing follows
     cutGlow(at, glow)  whether the line runs here, and its HDR light; `at` a place on
                        the hull (mesh units, so the line's unevenness stays on it)

   drawUser[5]: xyz the plane's normal, toward the side that shows, w its distance
                from the eye along it
   drawUser[6]: x how far the ship has gone through (0..1), w the line's width
                (world units); 0: not cut; below 0: what is past the plane shows as
                well where it is seen through the opening, whose radius is so many
                times that width (`kInsideLines`), and yz its middle on the plane,
                from the foot of the eye, along `cutAxis` and across it
----------------------------------------------------------------------------- */

#include draw_block
#include noise
#include travel_palette

float cutDistance() {
  return dot(pos, drawUser[5].xyz) - drawUser[5].w;
}

const float kInsideLines = 20.0;

// An axis across `n`, as `Shared/Rendering/HullCut` makes it.
vec3 cutAxis(vec3 n) {
  return abs(n.y) < 0.9 ? normalize(vec3(-n.z, 0.0, n.x)) : normalize(vec3(0.0, n.z, -n.y));
}

// Whether a place past the plane is seen through the opening: the way to it from the eye crosses the plane there.
bool cutInside() {
  vec3 n = drawUser[5].xyz;
  // The eye is through it itself.
  if (drawUser[5].w >= 0.0) return true;
  vec3 across = pos * (drawUser[5].w / dot(pos, n)) - n * drawUser[5].w, a = cutAxis(n);
  vec2 off = vec2(dot(across, a), dot(across, cross(n, a))) - drawUser[6].yz;
  return length(off) < -drawUser[6].w * kInsideLines;
}

void cutHull() {
  if (drawUser[6].w != 0.0 && cutDistance() < 0.0 && (drawUser[6].w > 0.0 || !cutInside())) {
    outColor = outGBuffer1 = outGBuffer2 = vec4(0.0);
    discard;
  }
}

float cutNoise(vec3 x) {
  vec3 f = floor(x), i = fract(x);
  i = i * i * (3.0 - 2.0 * i);
  return mix(mix(mix(noise(f), noise(f + vec3(1, 0, 0)), i.x),
                 mix(noise(f + vec3(0, 1, 0)), noise(f + vec3(1, 1, 0)), i.x), i.y),
             mix(mix(noise(f + vec3(0, 0, 1)), noise(f + vec3(1, 0, 1)), i.x),
                 mix(noise(f + vec3(0, 1, 1)), noise(f + vec3(1, 1, 1)), i.x), i.y), i.z);
}

bool cutGlow(vec3 at, out vec3 glow) {
  glow = vec3(0.0);
  float width = abs(drawUser[6].w);
  if (width <= 0.0) return false;
  float off = cutDistance() / width;
  if (off < 0.0 || off > 2.0) return false;
  // Tongues of gas that lick along the hull: wide patches with finer ones in them, moving on as the ship sinks.
  vec3 q = at * 9.0 + drawUser[6].x * 5.0;
  float wide = cutNoise(q), fine = cutNoise(q * 3.7 + 9.0);
  float reach = 0.35 + 1.5 * wide * (0.45 + 0.8 * fine);
  float heat = 1.0 - off / reach;
  if (heat <= 0.0) return false;
  glow = mix(travelGasColor(wide), vec3(1.0, 1.15, 1.7), 0.5 * heat * heat) * (0.25 + 1.6 * heat * heat);
  return true;
}

#endif
