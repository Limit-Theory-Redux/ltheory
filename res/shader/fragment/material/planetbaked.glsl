#include fragment
#include deferred
#include math
#include draw_block
#include eclipse
#include planetgen/air
#include planetgen/giant

/* -- A baked planet ---------------------------------------------------------------
   Draws a planet from its baked maps (gen/planetbake, PlanetBake.lua):
   `surface` (albedo, sea), `detail` (normal, glow) and `clouds`. Everything
   that does not move was worked out in the bake; here it is only lit: the
   ground by its normal, the sea's glint, the clouds drifting over it with
   their shadows, the night lights, eclipses, the ring's shadow and the air.
----------------------------------------------------------------------------- */

// Per-draw values of the group-2 draw block (see MaterialDefs.lua).
#define origin (mWorld[3].xyz)      // camera-relative position of the planet
#define rPlanet (drawScale.x)       // the body's scale
#define time (drawUser[0].x)        // cloud motion time (seconds)

#group 1
layout(std140) uniform MaterialParams {
  vec3 glowColor;    // the colour of what glows (cities, lava)
  float atmoScale;   // atmosphere radius / planet radius
  vec3 cloudTint;    // the clouds' albedo
  float cloudOpacity; // 0 no clouds
  vec3 atmoTint;     // the air's colour: x the Rayleigh coefficients ((1, 1, 1) a blue sky)
  float nightOnly;   // 1: what glows shows only in the dark (lights), 0 always (lava)
  float cloudSpeed;  // drift of the clouds, radians a second
  float sunLight;    // the star's light on the surface
  float glow;        // how bright what glows is
  float airDensity;  // the air's thickness (1 Earth-like)
  float haze;        // Mie haze (dust, smog) in the air
  float airSteps;    // view samples of the air
  vec3 eyeHot;       // an eyeball world's scorched face (albedo)
  float eyeball;     // 1: tidally locked, its climate set by where its star stands
  vec3 storm1;       // a giant's storms (planetgen/giant), where the bake painted them
  float jets;        // a giant's jet streams from equator to pole (0: not a giant)
  vec3 storm2;
  float jetSpeed;    // how fast they run, radians a second
  vec3 storm3;
  float stormSpeed;  // how fast the storms turn, radians a second
  float motion;      // 1: the weather drifts and casts shadows; 0 (low quality): it only turns
};
uniform samplerCube surface;
uniform samplerCube detail;
uniform samplerCube clouds;

vec3 turnY(vec3 p, float a) {
  float c = cos(a), s = sin(a);
  return vec3(c * p.x + s * p.z, p.y, -s * p.x + c * p.z);
}

// GGX highlight times Fresnel (water, F0 0.02), over the cosine
float glint(vec3 N, vec3 V, vec3 L, float rough) {
  vec3 H = normalize(L + V);
  float NH = max(dot(N, H), 0.0);
  float a2 = pow4(rough);
  float d = NH * NH * (a2 - 1.0) + 1.0;
  float D = a2 / (PI * d * d);
  float f = 1.0 - max(dot(V, H), 0.0);
  float F = 0.02 + 0.98 * f * pow4(f);
  return D * F / (4.0 * max(dot(N, V), 0.05));
}

// The look's grade: richer and brighter colour than the physical albedo
// alone, as the older looks had (saturation about the luminance, then a gain)
const float kSaturation = 1.45;
const float kGain = 1.3;
vec3 grade(vec3 a) {
  float y = dot(a, vec3(0.2126, 0.7152, 0.0722));
  return max(mix(vec3(y), a, kSaturation), 0.0) * kGain;
}

// How long one drift phase lasts (seconds): the field shears with latitude
// for this long at most before the other phase has taken over
const float kCloudPhase = 1800.0;
// The field's mean cover, about which the crossfade's contrast is restored
const float kCloudMean = 0.3;

// The cloud cover at `p`, drifting: the whole field turns east, faster at
// the equator. Turning by latitude would shear the field without end, so
// two phases run half a period apart, each restarting its shear when its
// weight is nil (a flow map); each phase reads a different longitude of the
// map, so as one fades out and the other in the weather changes, slowly.
float cloudCover(vec3 p) {
  float lat = p.y;
  float shear = cloudSpeed * 0.4 * (1.0 - abs(lat)) - cloudSpeed * 0.2;
  float base = time * cloudSpeed;
  if (motion < 0.5) return texture(clouds, turnY(p, base)).r;
  float ta = mod(time, kCloudPhase), tb = mod(time + 0.5 * kCloudPhase, kCloudPhase);
  float wa = 1.0 - abs(2.0 * ta / kCloudPhase - 1.0);
  // Each phase's own longitude: a new one every period
  float ka = floor(time / kCloudPhase), kb = floor((time + 0.5 * kCloudPhase) / kCloudPhase);
  float ca = texture(clouds, turnY(p, base + ta * shear + ka * 2.39996)).r;
  float cb = texture(clouds, turnY(p, base + tb * shear + kb * 2.39996 + 1.2)).r;
  float cMix = mix(cb, ca, wa);
  // Two fields blended are flatter than either: restore the contrast
  float k = inversesqrt(wa * wa + (1.0 - wa) * (1.0 - wa));
  return saturate(kCloudMean + (cMix - kCloudMean) * k);
}

// How long one phase of a giant's drift lasts (seconds)
const float kJetPhase = 240.0;

// Where on the maps the cloud tops now at `p` were `t` seconds ago: each
// jet carries them its own way, round the storms, which turn
vec3 giantFlow(vec3 p, float t) {
  float d = min(pgStormDist(p, storm1), min(pgStormDist(p, storm2), pgStormDist(p, storm3)));
  p = turnY(p, sin(p.y * jets * PI) * jetSpeed * t * smoothstep(1.2, 2.4, d));
  p = pgStormTurn(p, storm1, stormSpeed * t);
  p = pgStormTurn(p, storm2, stormSpeed * t);
  return pgStormTurn(p, storm3, stormSpeed * t);
}

void main() {
  vec3 L = starDir;
  vec3 V = normalize(eye - pos);       // toward the eye
  vec3 Ng = normalize(normal);         // the sphere's
  vec3 p = normalize(vertPos);         // object space: where on the maps
  // The star in object space (mWorld is a rotation and a uniform scale)
  vec3 Lo = normalize(transpose(mat3(mWorld)) * L);

  // A giant's cloud tops drift: like the clouds, in two phases half a period
  // apart, each jumping back while its weight is nil, so the bands never
  // wind up
  bool giant = jets > 0.0;
  bool far = pgFar(rPlanet, length(eye - origin));
  vec4 s;
  vec4 d = vec4(0.0);
  if (giant && motion < 0.5) {
    vec3 q = turnY(p, time * cloudSpeed);
    s = texture(surface, q);
    if (glow > 0.0) d = texture(detail, q);
  } else if (giant) {
    vec3 q = turnY(p, time * cloudSpeed);
    float ta = mod(time, kJetPhase), tb = mod(time + 0.5 * kJetPhase, kJetPhase);
    float wa = 1.0 - abs(2.0 * ta / kJetPhase - 1.0);
    vec3 pa = giantFlow(q, ta - 0.5 * kJetPhase), pb = giantFlow(q, tb - 0.5 * kJetPhase);
    s = mix(texture(surface, pb), texture(surface, pa), wa);
    if (glow > 0.0) d = mix(texture(detail, pb), texture(detail, pa), wa);
  } else {
    s = texture(surface, p);
    d = texture(detail, p);
  }
  vec3 albedo = grade(s.rgb * s.rgb);
  float sea = s.a;
  // An eyeball world: scorched desert face-on to its star, ice on the far
  // side, the baked temperate land and sea in the ring between; the edges
  // ragged with the terrain's own shading
  if (eyeball > 0.5) {
    float lum = dot(s.rgb, vec3(0.3, 0.5, 0.2));
    float sub = dot(p, Lo) + (lum - 0.3) * 0.5;
    float hot = smoothstep(0.45, 0.65, sub);
    float ice = 1.0 - smoothstep(-0.25, -0.08, sub);
    albedo = mix(albedo, eyeHot * (0.75 + 0.6 * lum), hot);
    albedo = mix(albedo, vec3(0.40, 0.43, 0.46) * (0.8 + 0.5 * lum), ice);
    sea *= (1.0 - hot) * (1.0 - ice);
  }
  vec3 N = giant ? Ng : normalize(mat3(mWorldIT) * (d.xyz * 2.0 - 1.0));

  float NgL = dot(Ng, L);
  // The bumps light only the day side: no lit hills past the terminator
  float day = smoothstep(-0.04, 0.12, NgL);
  float light = eclipse(pos, L, drawUser[1], drawUser[2], drawUser[3])
              * ringShadow(pos, L, origin, drawUser[4], drawUser[5].x, drawUser[5].y);

  // Airless dust and rock scatter light back (Lommel-Seeliger), so the face
  // stays bright toward the limb, unlike Lambert's fall-off; matched at the
  // centre of the disc
  float NL = max(dot(N, L), 0.0);
  float diffuse = NL;
  if (airDensity + haze <= 0.0) {
    float NV = max(dot(Ng, V), 0.05);
    diffuse = mix(NL, 2.0 * NL / (NL + NV), 0.7);
  }
  vec3 ground = albedo * diffuse * day;
  // A giant has no surface: toward the limb the light comes from higher,
  // dimmer cloud
  if (giant) ground *= mix(0.4, 1.0, sqrt(max(dot(Ng, V), 0.0)));
  // Only water shines, and broadly and faintly: a sharp hot spot reads as plastic
  if (!giant && sea > 0.0) ground += vec3(glint(N, V, L, 0.42) * NL * day * sea * 0.25);

  // Clouds: the field drifts east, its shadow where the star's ray meets
  // it a little toward the star
  float c = 0.0;
  if (cloudOpacity > 0.0) {
    c = cloudCover(p) * cloudOpacity;
    if (motion > 0.5 && !far) {
      float shade = cloudCover(normalize(p + Lo * 0.012)) * cloudOpacity;
      ground *= 1.0 - 0.65 * shade * day;
    }
  }
  // Lit clouds wrap a little past the terminator (they stand above the ground)
  vec3 cloudLit = cloudTint * saturate((NgL + 0.08) / 1.08);
  vec3 color = mix(ground, cloudLit, c) * light * sunLight * starColor;

  // What glows of itself: the lights only in the dark, under the clouds dimmed
  if (glow > 0.0) {
    float dark = mix(1.0, 1.0 - smoothstep(-0.12, 0.08, NgL * light), nightOnly);
    color += glowColor * glow * d.a * d.a * dark * (1.0 - 0.75 * c);
  }

  // The air in front of it: what it lets through, and what it scatters
  if (airDensity + haze > 0.0) {
    vec3 transmit;
    vec3 air = pgPlanetAir(-V, (eye - origin) / rPlanet, L, atmoScale, atmoTint, airDensity, haze,
                           pgAirSteps(airSteps, far), transmit);
    color = color * transmit + air * sunLight * starColor;
  }

  FRAGMENT_CORRECT_DEPTH;
  setAlbedo(color);
  setAlpha(1.0);
  setDepth();
  setNormal(Ng);
  setRoughness(1.0);
  setMaterial(Material_NoShade);
}
