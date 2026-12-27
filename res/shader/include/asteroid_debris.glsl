#ifndef include_asteroid_debris
#define include_asteroid_debris

#include field_band

/* -- Asteroid debris round the camera ---------------------------------------------
   The block every debris draw reads (AsteroidDebrisSystem writes it with
   `pass:alloc`) and where a slot's rock or mote is, and how much of it there is.

   A tier is a cube of slots `cell` wide wrapped round the camera: each slot
   has a place in the unit cube, and the copy of it nearest the camera is the
   one drawn. That copy is the slot's lattice cell `k` (whole cells, wrapped at
   `wrap`), so a copy is the same rock for as long as it is in view, and each
   copy gets its own size, turn and tint from (k, slot).

   How much of a field there is at a point: the field's band (as
   AsteroidBeltDataComponent:densityAt has it), times clusters (two octaves of
   value noise on a world lattice, from the exact cell numbers), plus rubble
   round the big rocks near the camera. A slot grows from nothing as that
   passes its rank, so clusters thin out into ever smaller rocks.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform DebrisParams {
  vec4 tier;          // x cell (units), y buckets per axis, z slots per bucket, w slots per variant
  vec4 camFrac;       // xyz the camera's place in the cube (0..1), w the cell wrap (whole cells)
  vec4 camCell;       // xyz the camera's cell (whole, mod the wrap), w seed
  vec4 sizes;         // x min radius, y max radius, z power, w tier density
  vec4 clusterA;      // x lattice 1 (cells), y lattice 2 (cells), z weight 1, w weight 2
  vec4 clusterB;      // x floor, y edge lo, z edge hi, w noise period (lattice cells)
  vec4 haloParams;    // x halos, y strength, z reach (x radius), w fields
  vec4 fadeParams;    // x fade start (share of half the cell), y near LOD distance, z LOD band (0 all, 1 near, 2 far), w variant
  vec4 spinParams;    // x spin clock (s), y fastest rate, z slowest rate (rad/s), w spin cycle (s)
  vec4 clearSphere;   // xyz the player's ship (camera-relative), w its clear radius (0: none)
  vec4 fieldOrigin[2];  // xyz origin (camera-relative), w band mid radius
  vec4 fieldAxis[2];    // xyz plane normal, w band half width
  vec4 fieldSigma;      // x, y each band's spread across its plane (AsteroidBeltData:getSigma)
  vec4 halos[16];       // xyz centre (camera-relative), w radius
  vec4 surfA;         // the variant's surface (AsteroidProcMesh.writeSurface)
  vec4 surfB;
  vec4 surfC;
  vec4 surfD;
  vec4 surfE;
  vec4 moteA;         // x streak x, y streak y, z streak z, w width (px at 1080 lines)
  vec4 moteB;         // xyz dust colour, w brightness
  vec4 moteC;         // x phase g, y ambient, z segments, w opacity
  vec4 shadowR;       // star shadow casters (include/star_shadow): xyz across the light, w the cascade centre
  vec4 shadowU;       // xyz the other axis, w the cascade centre along it
  vec4 shadowF;       // xyz along the light, w the depth range (+-)
  vec4 shadowExtent;  // x the cascade's half extent
  vec4 fieldParams;   // x the band's density from which a place has all of it, y the rubble's reach beyond a rock (units),
                      // z debug (DB_DEBUG only): 1 every slot is there, 2 the band alone, 3 the clusters alone,
                      // 4 the rubble alone, w how much debris lies along a lane's edge
  vec4 pocketParams;  // x 1: this tier is only in rubble pockets, y pockets, z the other tiers' boost in them, w core
  vec4 pockets[8];      // rubble pockets (AsteroidPockets): xyz centre (camera-relative), w radius
  vec4 laneFrom;        // the lane swept free (DenseFieldLayout): xyz where it begins (camera-relative), w its radius
  vec4 laneAxis;        // xyz its direction (unit), w its length
};

#define dbCell (tier.x)

// -- Hashes -------------------------------------------------------------------
uvec3 dbPcg3(uvec3 v) {
  v = v * 1664525u + 1013904223u;
  v.x += v.y * v.z;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  v ^= v >> 16u;
  v.x += v.y * v.z;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  return v;
}

vec3 dbRand3(uvec3 v) {
  return vec3(dbPcg3(v)) * (1.0 / 4294967296.0);
}

// A whole number held in a float (small, may be -1) as a hash key
uint dbKey(float x) {
  return uint(int(x) + 65536);
}

// -- The slot's copy ----------------------------------------------------------
// A slot's place in the unit cube: its bucket, and a random place in it
vec3 dbSlotPlace(uint slot, uint seed) {
  float B = tier.y;
  uint perBucket = uint(tier.z);
  uint b = (slot % uint(tier.w)) / perBucket;
  uint B_ = uint(B);
  vec3 bc = vec3(float(b % B_), float((b / B_) % B_), float(b / (B_ * B_)));
  return (bc + dbRand3(uvec3(slot, seed, 0x51u))) / B;
}

// Its rank in its bucket (0..1): a slot shows where there is more of the field
float dbSlotRank(uint slot) {
  float perBucket = tier.z;
  return (float(slot % uint(perBucket)) + 0.5) / perBucket;
}

// The copy of place u (unit cube) nearest the camera: camera-relative place
// (units) and its lattice cell (whole, wrapped)
vec3 dbCopy(vec3 u, out vec3 k) {
  vec3 r = fract(u - camFrac.xyz + 0.5) - 0.5;
  k = camCell.xyz + floor(camFrac.xyz + r - u + 0.5);
  float wrap = camFrac.w;
  k = k - wrap * floor(k / wrap);
  return r * dbCell;
}

// -- How much of the field there is -----------------------------------------
// A lattice cell's value (0..1), periodic in `period` cells
float dbLatticeValue(vec3 K, float period, float seed) {
  vec3 m = K - period * floor(K / period) + vec3(seed, 0.37 * seed, 0.71 * seed);
  vec3 p3 = fract(m * vec3(0.1031, 0.1030, 0.0973));
  p3 += dot(p3, p3.yxz + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

// Smooth value noise at lattice cell (k + u) / S, periodic in `period` lattice cells
float dbNoise(vec3 k, vec3 u, float S, float period, float seed) {
  vec3 q = (k + u) / S;
  vec3 K = floor(q);
  vec3 f = q - K;
  f = f * f * (3.0 - 2.0 * f);
  float v000 = dbLatticeValue(K, period, seed);
  float v100 = dbLatticeValue(K + vec3(1, 0, 0), period, seed);
  float v010 = dbLatticeValue(K + vec3(0, 1, 0), period, seed);
  float v110 = dbLatticeValue(K + vec3(1, 1, 0), period, seed);
  float v001 = dbLatticeValue(K + vec3(0, 0, 1), period, seed);
  float v101 = dbLatticeValue(K + vec3(1, 0, 1), period, seed);
  float v011 = dbLatticeValue(K + vec3(0, 1, 1), period, seed);
  float v111 = dbLatticeValue(K + vec3(1, 1, 1), period, seed);
  return mix(mix(mix(v000, v100, f.x), mix(v010, v110, f.x), f.y),
             mix(mix(v001, v101, f.x), mix(v011, v111, f.x), f.y), f.z);
}

// The clusters at the copy (0..1): the same world pattern in every tier
float dbClusters(vec3 k, vec3 u) {
  float period = clusterB.w;
  float n = clusterA.z * dbNoise(k, u, clusterA.x, period, 17.0)
          + clusterA.w * dbNoise(k, u, clusterA.y, period, 59.0);
  return mix(clusterB.x, 1.0, smoothstep(clusterB.y, clusterB.z, n));
}

// The fields' bands at camera-relative p (0..1): most of a band has all its density
float dbBand(vec3 p) {
  float d = 0.0;
  for (int i = 0; i < 2; i++) {
    if (float(i) >= haloParams.w) break;
    d = max(d, fieldBand(p - fieldOrigin[i].xyz, fieldAxis[i].xyz, fieldOrigin[i].w, fieldAxis[i].w,
                         fieldSigma[i]));
  }
  return smoothstep(0.0, fieldParams.x, d);
}

// Rubble round the big rocks near p, and whether p is inside one (0 then)
float dbHalos(vec3 p, out float outside) {
  float h = 0.0;
  outside = 1.0;
  int n = int(haloParams.x);
  for (int i = 0; i < 16; i++) {
    if (i >= n) break;
    float R = halos[i].w;
    float d = length(p - halos[i].xyz) - R;
    outside *= smoothstep(-0.1 * R, 0.0, d);
    h += exp(-max(d, 0.0) / (haloParams.z * R + fieldParams.y));
  }
  return h * haloParams.y;
}

// How dense the rubble pockets are at camera-relative p (0..1): all of it in a
// pocket's core, falling to nothing at its rim (AsteroidPockets.densityAt)
float dbPockets(vec3 p) {
  float d = 0.0;
  int n = int(pocketParams.y);
  for (int i = 0; i < 8; i++) {
    if (i >= n) break;
    float t = length(p - pockets[i].xyz) / pockets[i].w;
    d = max(d, 1.0 - smoothstep(pocketParams.w, 1.0, t));
  }
  return d;
}

// What a swept lane leaves of the field at p (0 inside it), and the debris that was
// swept to its edge: from outside the station at its beginning to the field's rim.
float dbLane(vec3 p, out float swept) {
  swept = 0.0;
  if (laneFrom.w <= 0.0) return 1.0;
  vec3 q = p - laneFrom.xyz;
  float t = max(dot(q, laneAxis.xyz), 0.0);
  float off = length(q - laneAxis.xyz * t) / laneFrom.w;
  float along = t / laneAxis.w;
  swept = fieldParams.w * exp(-4.0 * max(off - 1.0, 0.0))
        * smoothstep(0.1, 0.2, along) * (1.0 - smoothstep(0.85, 1.0, along));
  return smoothstep(1.02, 1.1, off);
}

// How much of the field there is at the copy (k, u) at camera-relative p.
// Below `least` it only matters that it is below: the clusters (the costly
// part) are left out when even all of them would not reach it.
float dbPresence(vec3 p, vec3 k, vec3 u, float least) {
  float outside;
  float halo = dbHalos(p, outside);
  float pocket = dbPockets(p);
  float swept;
  outside *= dbLane(p, swept);
  halo += swept;
  if (pocketParams.x > 0.5) {
    // A pocket tier: only in the pockets, in their clusters
    float most = pocket * outside * sizes.w;
    if (most <= least) return most;
    return pocket * (0.5 + 0.7 * dbClusters(k, u)) * outside * sizes.w;
  }
  float band = dbBand(p) + pocketParams.z * pocket;
#ifdef DB_DEBUG
  // The placement's debug shader (gen/asteroid_debris_place_debug): one part alone
  if (fieldParams.z > 0.5) {
    if (fieldParams.z < 1.5) return 2.0;
    if (fieldParams.z < 2.5) return band;
    if (fieldParams.z < 3.5) return dbClusters(k, u);
    return halo * outside;
  }
#endif
  float most = (band + halo) * outside * sizes.w;
  if (most <= least) return most;
  return (band * dbClusters(k, u) + halo) * outside * sizes.w;
}

// What a camera-relative point at distance d keeps of its size as it nears
// the cube's rim, and as it nears the player's ship (for radius r)
float dbFade(vec3 p, float r) {
  float d = length(p);
  float half_ = 0.5 * dbCell;
  float f = 1.0 - smoothstep(fadeParams.x * half_, half_, d);
  if (clearSphere.w > 0.0) {
    float ds = length(p - clearSphere.xyz) - r;
    f *= smoothstep(clearSphere.w, 2.0 * clearSphere.w, ds);
  }
  return f;
}

// -- One rock, placed once a frame -------------------------------------------
// A rock tier's slot as gen/asteroid_debris_place writes it, once a frame (the
// rock and shadow vertex shaders only fetch it): c0 its centre (camera-relative)
// and size (0: not there), c1 its turn (a quaternion), c2 its squash and tint.
void dbPlace(uint slot, uint variant, out vec4 c0, out vec4 c1, out vec4 c2) {
  uint seed = uint(camCell.w) + variant * 0x9e3779b9u;
  vec3 u = dbSlotPlace(slot, seed);
  vec3 k;
  vec3 p = dbCopy(u, k);
  uvec3 key = uvec3(dbKey(k.x), dbKey(k.y), dbKey(k.z)) ^ uvec3(slot * 747796405u, seed, slot);
  vec3 h0 = dbRand3(key);
  vec3 h1 = dbRand3(key ^ uvec3(0x68e31da4u, 0xb5297a4du, 0x1b56c4e9u));
  float radius = mix(sizes.x, sizes.y, pow(h0.x, sizes.z));
  float rank = dbSlotRank(slot);
  float s = radius * dbFade(p, radius);
  if (s > 0.0) s *= smoothstep(rank - 0.1, rank + 0.15, dbPresence(p, k, u, rank - 0.1));
  c0 = vec4(p, max(s, 0.0));
  // Its turn: about its own axis by its spin, after a fixed turn of its own
  vec3 axis = normalize(h1 * 2.0 - 1.0 + vec3(1e-4));
  float sizeT = (radius - sizes.x) / max(sizes.y - sizes.x, 1e-9);
  float rate = mix(spinParams.y, spinParams.z, sqrt(sizeT)) * mix(0.6, 1.4, h0.y);
  float cycle = spinParams.w;
  rate = floor(rate * cycle / 6.2831853 + 0.5) * 6.2831853 / cycle;
  float ang = rate * spinParams.x + 6.2831853 * h0.z;
  vec3 axis2 = normalize(vec3(h1.y - 0.5, h0.z - 0.5, h1.x - 0.5) + vec3(1e-4, 0.0, 0.0));
  float ang2 = 6.2831853 * h1.z;
  vec4 qa = vec4(axis * sin(0.5 * ang), cos(0.5 * ang));
  vec4 qb = vec4(axis2 * sin(0.5 * ang2), cos(0.5 * ang2));
  // qa * qb: qb first
  c1 = vec4(qa.w * qb.xyz + qb.w * qa.xyz + cross(qa.xyz, qb.xyz), qa.w * qb.w - dot(qa.xyz, qb.xyz));
  vec3 squash = mix(vec3(0.7), vec3(1.2), dbRand3(key ^ uvec3(0x2f6bu, 0x91a3u, 0x77d1u)));
  c2 = vec4(squash, h1.y * 2.0 - 1.0);
}

vec3 dbRotate(vec4 q, vec3 v) {
  return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

// The placement pass's texel `at` (gen/asteroid_debris_place): two pixels per
// slot (x), one row per shape (y); target 0 the centre and size (even pixel) or
// the squash and tint (odd pixel), target 1 the turn
void dbPlaceTexel(ivec2 at, out vec4 color, out vec4 turn) {
  vec4 c0, c1, c2;
  dbPlace(uint(at.x / 2), uint(at.y) + 1u, c0, c1, c2);
  color = (at.x & 1) == 1 ? c2 : c0;
  turn = c1;
}

// A placed rock's vertex (dbPlace's c0, c1, c2): camera-relative point and normal
void dbPlacedVertex(vec4 c0, vec4 c1, vec4 c2, vec3 vpos, vec3 vnorm, out vec3 wp, out vec3 wn) {
  wp = c0.xyz + dbRotate(c1, vpos * c2.xyz) * c0.w;
  wn = dbRotate(c1, normalize(vnorm / c2.xyz));
}

#endif
