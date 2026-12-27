#include fragment
#include deferred
#include gamma
#include math
#include draw_block
#include wormhole_sky
#include travel_palette
#include sky_lod
#include space_fog

/* -- A wormhole's opening from behind -----------------------------------------------
   The far side of an opening that stands in a gate (GateGuideSystem), on a disc
   (vertex/wvp) of its ring's radius. It leads nowhere from this side: a dim sheet of mist, and in it
   the sky behind the opening, its light bent round the middle, so stars near the rim are
   drawn aside and those of the far side show mirrored further in. Opaque, with its depth:
   a ship half through is seen as a dark shape before it from the front alone, and from
   here only as far as it has not come through.
   drawUser[0]: x how wide it stands open (0..1), y seconds (wrapped), z the mist's seed,
                w how far its light is blue and white instead of many colours (0..1)
   drawUser[1]: xyz its centre (camera-relative), w its radius (world units)
----------------------------------------------------------------------------- */

#define width (drawUser[0].x)
#define time (drawUser[0].y)
#define seed (drawUser[0].z)
#define middle (drawUser[1].xyz)
#define radius (drawUser[1].w)

// How far in the bent sky repeats itself before the mist hides it (the share of the ring its light is bent round at),
// and the furthest its light is turned (radians).
const float kEinstein = 0.78;
const float kMostTurn = 2.2;

void main() {
  // Where on the disc this is (its radii), from its place: an angle round the middle, handed from corner to corner,
  // tears there.
  vec3 at = (pos - middle) / radius, axis = normalize(mWorld[2].xyz);
  float away = length(at), r = away / max(width, 1e-3);
  // Uneven at its edge while it opens and closes.
  float torn = wsNoise(at * (2.0 / max(away, 1e-4)) + axis * (time * 0.4 + seed));
  if (r > 1.0 - 0.45 * torn * 4.0 * width * (1.0 - width)) discard;

  // The sky, bent: seen at the angle `r` from the middle is what lies at r - E^2 / r (as include/wormhole_sky).
  vec3 V = normalize(pos), C = normalize(middle);
  vec3 side = V - C * dot(V, C);
  side /= max(length(side), 1e-5);
  float across = atan(radius, length(middle));
  float turn = clamp(across * (r - kEinstein * kEinstein / max(r, 0.02)), -kMostTurn, kMostTurn);
  vec3 d = C * cos(turn) + side * sin(turn);
  // Softer where it is squeezed.
  float squeeze = clamp(kEinstein * kEinstein / max(r * r, 0.02), 0.0, 24.0);
  vec3 sky = skyBrightness * linear(textureLod(envMap, d, skyLod(0.5 + log2(1.0 + squeeze))).rgb);
  // Under the haze that lies over the backdrop everywhere.
  sky = mix(sky, spaceBackdropHaze(d), spaceSkyHaze);

  // The mist: slow billows that hardly move, denser toward the middle, where nothing is seen through it.
  at /= max(width, 1e-3);
  float billow = wsFbm(at * 1.8 + axis * (time * 0.03 + seed));
  float fine = wsFbm(at * 5.0 + 2.0 * billow + axis * (time * 0.05 - seed));
  float smoke = smoothstep(0.25, 0.8, 0.65 * billow + 0.35 * fine);
  float cover = clamp(mix(0.92, 0.35, smoothstep(0.15, 0.95, r)) * (0.55 + 0.75 * smoke), 0.0, 0.97);
  vec3 mist = mix(vec3(0.05, 0.07, 0.17), 0.12 * travelGasColor(billow), 0.5) * (0.25 + 0.9 * smoke);
  mist = mix(mist, vec3(0.70, 0.95, 1.50) * dot(mist, vec3(0.30, 0.45, 0.25)), 0.85 * drawUser[0].w);
  // What light gathers round the rim.
  float rim = exp(-pow2((r - 0.97) / 0.05)) * (0.3 + 0.9 * fine);

  setAlbedo(sky * (1.0 - cover) + mist + vec3(0.10, 0.17, 0.42) * rim);
  setAlpha(1.0);
  setDepth();
  setNormal(-V);
  setRoughness(0.0);
  setMaterial(Material_NoShade);
}
