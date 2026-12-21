#include fragment
#include math

// How much of the sky a terrain patch's ground sees (`PlanetTerrain`), for its tile of the terrain atlas: each
// texel's altitude and morph as gen/terrain_patch made them (in `staged`, with `kReach` texels more round the
// tile's border), the morph's low bits carrying the sky's share (include/terrain_place).
//
// From each vertex, the highest the ground rises over the horizontal along 8 directions within `kReach`
// vertices (the planet's curve taken away), and the sky's share a level surface sees past those horizons: the
// mean of cos^2 of their elevations, a cosine-weighted dome's share above each (after horizon-based ambient
// occlusion on height fields: Snyder and Nowrouzezahrai 2008, Timonen 2014). A patch sees only so far, so it
// takes the share its parent's tile found for the ground beyond (already made: coarse tiles come first), and
// keeps for its own children the share beyond its own nearer half: each level adds the band of distances its
// vertices see, from its own spacing out, and a finer patch sees the large valleys its coarser ones do. The
// smaller of the two shares holds, not their product: a plain hillside rises as steeply at every level, and
// would hide the same sky once for each. A pit in a valley's floor so sees a little more sky than it should.
//   x  the altitude, as made
//   y  the morph, its low 5 bits the sky's share the vertex sees (0..31): it keeps its value to 1 part in 2^19,
//      a few millimetres on a morph of kilometres
//   z  the share the patch's children take from it for the ground beyond their reach (the carry texture,
//      gen/terrain_copy)

#group 2
layout(std140) uniform Params {
  vec4 tile;    // x, y: the staged tile's first texel (its reach's); z: n; w: the altitude the ground stops
                // at (the sea's level, planet radii)
  vec4 target;  // x, y: the first texel written; z: the step between vertices over the face; w: 1 when the
                // parent's tile is read, 0 for none (the whole sky beyond)
  vec4 parent;  // x, y: the parent's tile's first texel (its border's) in the atlas; z, w: the quadrant of it the
                // patch is (0 or 1 each way)
  vec4 grid;    // x, y: the grid's first vertex over the face (-1..1)
};

#group 3
uniform sampler2D staged;        // the patch's altitudes and morph (gen/terrain_patch), `kReach` texels wider
uniform sampler2D carry;         // the share each made tile keeps for its children (gen/terrain_copy)

const int kBorder = 2;
const int kReach = 8;
// The nearer distances (vertices) the patch's children see for themselves.
const int kNear = 4;

float groundAt(ivec2 t) {
  return max(texelFetch(staged, t, 0).x, tile.w);
}

// The share the parent's tile keeps for its children at its vertex `j`.
float parentShare(ivec2 j) {
  return texelFetch(carry, ivec2(parent.xy) + ivec2(kBorder) + j, 0).x;
}

void main() {
  ivec2 ij = ivec2(gl_FragCoord.xy) - ivec2(target.xy);
  ivec2 p = ivec2(tile.xy) + ivec2(kReach) + ij;
  vec2 texel = texelFetch(staged, p, 0).xy;
  float h0 = max(texel.x, tile.w);
  int n = int(tile.z);
  // The vertex's place over the face, for how long a step from it is on the sphere (shorter toward the corners).
  vec2 xy = grid.xy + vec2(ij - ivec2(kBorder)) * target.z;
  float l2 = 1.0 + dot(xy, xy);

  float all = 0.0, far = 0.0;
  for (int d = 0; d < 8; ++d) {
    float a = float(d) * 0.25 * PI;
    ivec2 step = ivec2(round(cos(a)), round(sin(a)));
    vec2 s = vec2(step);
    float along = dot(xy, s);
    float len = target.z * sqrt(dot(s, s) * l2 - along * along) / l2;
    float rise = 0.0, riseFar = 0.0;
    for (int k = 1; k <= kReach; ++k) {
      float dist = float(k) * len;
      // The tangent of the ground's elevation there, the sphere's drop over the distance taken away.
      float t = (groundAt(p + step * k) - h0 - 0.5 * dist * dist) / dist;
      rise = max(rise, t);
      if (k >= kNear) riseFar = max(riseFar, t);
    }
    // cos^2 of the elevation: 1 / (1 + tan^2).
    all += 1.0 / (1.0 + rise * rise);
    far += 1.0 / (1.0 + riseFar * riseFar);
  }
  all /= 8.0;
  far /= 8.0;

  // What the parent's tile found beyond: between its vertices round this one (the patch is a quarter of it,
  // its vertices every other of the parent's).
  float beyond = 1.0;
  if (target.w > 0.5) {
    ivec2 v = clamp(ij - ivec2(kBorder), ivec2(0), ivec2(n));
    vec2 f = (parent.zw * float(n) + vec2(v)) * 0.5;
    ivec2 j0 = ivec2(floor(f));
    ivec2 j1 = min(j0 + 1, ivec2(n));
    vec2 w = f - vec2(j0);
    beyond = mix(mix(parentShare(j0), parentShare(ivec2(j1.x, j0.y)), w.x),
                 mix(parentShare(ivec2(j0.x, j1.y)), parentShare(j1), w.x), w.y);
  }

  uint seen = uint(round(saturate(min(all, beyond)) * 31.0));
  // A morph of 0 would leave its low bits a denormal a GPU may flush: kept at a size no morph notices.
  float y = abs(texel.y) < 1e-30 ? 1e-30 : texel.y;
  uint bits = (floatBitsToUint(y) & ~31u) | seen;
  outColor = vec4(texel.x, uintBitsToFloat(bits), saturate(min(far, beyond)), 0.0);
}
