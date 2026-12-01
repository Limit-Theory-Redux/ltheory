#include fragment
#include math

/* -- Asteroid veins ---------------------------------------------------------------
   The ore veins of a procedural asteroid as a volume over [-1,1]^3 (the same
   space as its density, sdf/asteroid_proc), one z-slice per pass: R the signed
   distance across the nearest vein's mid-sheet in its own half-thicknesses (the
   vein where |R| < 1), G that vein's order (0 a trunk, 1 the finest branch).
   Signed across the sheet, the field passes zero linearly through it, so it
   survives trilinear sampling even where the vein is thinner than a voxel. The veins are
   sheets (AsteroidProcMesh.veins): each segment of a branching lightning path
   swept along a direction across the surface, with a thickness tapering along
   the path. The surface cuts them along lines that follow the paths.
----------------------------------------------------------------------------- */

#define MAX_SEGS 128

// `TexGen.Volume` writes the slice's origin, du and dv into the first three members.
#group 2
layout(std140) uniform Params {
    vec4 genOrigin;
    vec4 genDu;
    vec4 genDv;
    vec4 frame;              // x the rock's scale into the volume, y segments
    vec4 segs[MAX_SEGS * 3]; // per segment: xyz one end, w half-thickness; xyz the other, w there;
                             // xyz the sheet's sweep (unit, across the path), w its half-height
    vec4 orders[MAX_SEGS / 4]; // each segment's order, four per vec4
};
#define origin genOrigin.xyz
#define du genDu.xyz
#define dv genDv.xyz

void main() {
  vec3 q = (origin + du * uv.x + dv * uv.y) / frame.x;
  float best = 1e3;
  float across = 1e3;
  float order = 1.0;
  int n = int(frame.y);
  for (int i = 0; i < MAX_SEGS; i++) {
    if (i >= n) break;
    vec4 a = segs[i * 3];
    vec4 b = segs[i * 3 + 1];
    vec4 e = segs[i * 3 + 2];
    vec3 ab = b.xyz - a.xyz;
    // The nearest point of the sheet: along the path, then along the sweep (e is
    // across ab, so the two clamp separately), its thickness tapering along the path
    float t = clamp(dot(q - a.xyz, ab) / max(dot(ab, ab), 1e-8), 0.0, 1.0);
    vec3 onPath = a.xyz + ab * t;
    float u = clamp(dot(q - onPath, e.xyz), -e.w, e.w);
    vec3 off = q - onPath - e.xyz * u;
    float thick = max(mix(a.w, b.w, t), 1e-4);
    float d = length(off) - thick;
    if (d < best) {
      best = d;
      // Across the sheet (its normal: the path's direction x the sweep), in thicknesses
      vec3 n = normalize(cross(ab, e.xyz));
      float side = dot(off, n);
      across = (abs(side) > 0.7 * length(off) ? side : sign(side + 1e-6) * length(off)) / thick;
      order = orders[i / 4][i % 4];
    }
  }
  outColor = vec4(across, order, 0.0, 1.0);
}
