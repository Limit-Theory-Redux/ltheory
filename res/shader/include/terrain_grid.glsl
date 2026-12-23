#ifndef include_terrain_grid
#define include_terrain_grid

/* -- A terrain patch's grid (`PlanetTerrain`) ----------------------------------
   Where the vertices of a patch's (n + 1) x (n + 1) grid lie on the unit sphere: each vertex's direction
   and its offset from the patch's centre's, the offset found from small quantities alone (the step over
   the face from the centre), so it holds its precision on a planet's scale, where a float on the sphere
   itself resolves no better than about 6e-8 of the radius. The patch's generator (gen/terrain_patch) and
   its vertex stage (vertex/terrain) place their vertices with it alike.

   Faces as TexGen.Cube's (`PlanetHeight.FACES`): look and up, right = up x look; a direction over a face
   is look + x right - y up, x and y in -1..1.
----------------------------------------------------------------------------- */

const vec3 kTerrainFaceLook[6] = vec3[6](vec3(1.0, 0.0, 0.0), vec3(-1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0),
  vec3(0.0, -1.0, 0.0), vec3(0.0, 0.0, 1.0), vec3(0.0, 0.0, -1.0));
const vec3 kTerrainFaceUp[6] = vec3[6](vec3(0.0, 1.0, 0.0), vec3(0.0, 1.0, 0.0), vec3(0.0, 0.0, -1.0),
  vec3(0.0, 0.0, 1.0), vec3(0.0, 1.0, 0.0), vec3(0.0, 1.0, 0.0));

// The direction of vertex `ij` of a patch of face `face` (0..5) whose first vertex lies at `first` over the
// face, `step` between vertices, `n` quads a side; returns its offset from the direction of the patch's
// centre (exact steps of a power of two from it: the offset is as precise as the step).
vec3 terrainOffset(int face, vec2 first, float step, float n, ivec2 ij, out vec3 dir) {
  vec3 look = kTerrainFaceLook[face], up = kTerrainFaceUp[face];
  vec3 right = cross(up, look);
  float mid = 0.5 * n;
  vec2 c = first + mid * step;
  vec2 dxy = (vec2(ij) - mid) * step;
  vec3 qc = look + c.x * right - c.y * up;
  vec3 dq = dxy.x * right - dxy.y * up;
  vec3 q = qc + dq;
  float l = length(q), lc = length(qc);
  // dir - dirc from the small offset alone: dq / l + qc (1 / l - 1 / lc).
  float dl = -(2.0 * dot(qc, dq) + dot(dq, dq)) / (l + lc);
  dir = q / l;
  return dq / l + qc * (dl / (l * lc));
}

// A tile's second value (gen/terrain_sky): its high 16 bits the vertex's morph as a float (1 part in 256), its next
// 11 the water over the vertex, its low 5 the sky's share the vertex sees. The water in metres (below 0 how far the
// ground stands over it), its size on a log scale from 5 cm to 20 km, within 1.3%.
const float kWaterLeastM = 0.05;
const float kWaterStep = 0.0182;  // of log2 (1 + size / kWaterLeastM) a unit

float terrainPack(float morph, float waterM, float sky) {
  // A morph of 0 would leave its low bits a denormal a GPU may flush: kept at a size no morph notices.
  uint high = (floatBitsToUint(abs(morph) < 1e-30 ? 1e-30 : morph) + 0x8000u) & 0xffff0000u;
  uint size = uint(clamp(round(log2(1.0 + abs(waterM) / kWaterLeastM) / kWaterStep), 0.0, 1023.0));
  uint wet = waterM > 0.0 ? 1024u : 0u;
  return uintBitsToFloat(high | ((wet | size) << 5) | uint(round(clamp(sky, 0.0, 1.0) * 31.0)));
}

float terrainMorph(float texelY) {
  return uintBitsToFloat(floatBitsToUint(texelY) & 0xffff0000u);
}

float terrainWaterM(float texelY) {
  uint bits = floatBitsToUint(texelY) >> 5;
  float size = kWaterLeastM * (exp2(float(bits & 1023u) * kWaterStep) - 1.0);
  return (bits & 1024u) != 0u ? size : -size;
}

float terrainSkyShare(float texelY) {
  return float(floatBitsToUint(texelY) & 31u) / 31.0;
}

#endif
