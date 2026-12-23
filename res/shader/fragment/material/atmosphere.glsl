#include fragment
#include math
#include color
#include noise
#include scattering2
#include planet_height
#include planet_climate
#include draw_block
#include space_fog
#include fog

#define origin (mWorld[3].xyz)    // camera-relative position of the planet
#define rPlanet (drawScale.x)     // the body's scale
#define rAtmo (rPlanet * atmoScale) // follows the body's scale when it changes

#group 1
layout(std140) uniform MaterialParams {
  vec3 sky;         // its Rayleigh scattering by colour (Earth's 1, 1, 1)
  float atmoScale;  // atmosphere radius / planet radius
  float haze;       // dust and droplets (Mie)
  float air;        // how thick it is (0: none)
  vec3 cloudColor;  // its clouds, and what else its weather needs (include/planet_weather)
  float clouds;
  vec3 dustColor;   // the dust its storms raise
  float ocean;
  vec3 weatherOften;
  float hasClimate;
  float season;
  float radiusM;    // its radius (metres), 0 without weather close up
  float reliefM;    // metres of height per unit of its surface map's
  vec4 weatherTurn;
  float eyeGroundM; // the terrain's height under the eye (metres over its sea)
};
uniform samplerCube surface;
uniform samplerCube climate;
uniform sampler3D cloudNoise;

#include planet_weather

// Albedo to the light the planet's pixels are drawn at (include/planet_material's `kExposure`).
const float kSkyExposure = 1.5;

// The clouds and the haze under them over the sky `c` (rgb its light, a how much of what lies beyond it hides).
vec4 weatherOver(vec4 c, vec3 V, vec3 ro) {
  mat3 toLocal = transpose(mat3(mWorldIT));
  float r = length(ro) / rPlanet;
  vec3 eyeP = normalize(toLocal * ro) * r;
  vec3 up = normalize(eyeP);
  float eyeAltM = (r - 1.0) * radiusM;
  float near = 1.0 - smoothstep(25000.0, 60000.0, eyeAltM);
  if (near <= 0.0) return c;
  vec3 rd = normalize(toLocal * V), Lp = normalize(toLocal * starDir);
  float mu = dot(up, Lp);
  float groundM = max((textureLod(surface, up, 0.0).x - 0.5) * reliefM, 0.0);
  Weather w = weatherAt(up, groundM, mu);
  vec3 beamT = sunThroughAir(ro, starDir, rPlanet, rAtmo, sky, haze, air);
  vec3 skyLit = weatherSky(kSkyExposure * (ubo_starLight.xyz / 1.5), beamT, mu);
  vec3 beam = kSkyExposure * (ubo_starLight.xyz / 1.5)
            * sunThroughAir(cloudStand(up, groundM, radiusM) * rPlanet, Lp, rPlanet, rAtmo, sky, haze, air);
  CloudView v = cloudsAlong(eyeP, rd, 1e3, radiusM, groundM, Lp, beam, skyLit,
                            2.0 / (mProj[1][1] * ubo_viewport.w), cloudJitter(gl_FragCoord.xy));
  vec3 light = c.rgb;
  float trans = 1.0 - c.a;
  if (v.trans < 1.0) {
    // The air before them: what it scatters toward the eye stands before them too, more of it the farther.
    PlanetAir k = planetAir(rPlanet, rAtmo, sky, haze, air);
    vec3 before = exp(-(k.kRlh + k.kMie) * (v.distM / radiusM));
    light = light * v.trans + cloudColor / 0.9 * v.light * before + light * (1.0 - v.trans) * (1.0 - before);
    trans *= v.trans;
  }
  vec3 beamEye, skyEye;
  hazeLights(eyeP, Lp, kSkyExposure * (ubo_starLight.xyz / 1.5), beamT, beamEye, skyEye);
  // A ray that starts down comes nearest the ground far off: the haze there is that place's, over its ground.
  float rise = dot(rd, up), lowM = eyeAltM;
  Weather there = w;
  float hazeM = 0.0, wayM = 0.0;
  if (rise < 0.0) {
    vec3 at = normalize(eyeP - rd * (rise * r));
    float landM = max((textureLod(surface, at, 0.0).x - 0.5) * reliefM, 0.0);
    lowM = eyeAltM - r * radiusM * rise * rise / (1.0 + sqrt(max(1.0 - rise * rise, 0.0)));
    wayM = -rise * r * radiusM;
    hazeM = hazeGroundM(landM, wayM);
    there = weatherAt(at, landM, dot(at, Lp));
  }
  vec3 depth = hazeSky(w, there, eyeAboveM(eyeP, radiusM), rise, lowM - hazeM, wayM, radiusM);
  vec4 airborne = weatherHaze(depth, beamEye, skyEye, dustColor, dot(rd, Lp));
  light = light * airborne.a + airborne.rgb;
  trans *= airborne.a;
  return vec4(mix(c.rgb, light, near), mix(c.a, 1.0 - trans, near));
}

void main() {
  // One layer of the shell: its outside seen from outside, its inside from
  // within. The shell is drawn without culling, and its far side, behind the
  // planet's faceted silhouette, passed the depth test in some pixels and not
  // in others: those got the atmosphere twice, dark facets along the limb.
  // From within, a ray crosses the shell once: every layer it shows is the sky.
  bool outside = length(eye - origin) > rAtmo;
  if ((outside && !gl_FrontFacing) || air <= 0.0) discard;

  vec3 L = starDir;
  vec3 N = normalize(normal);
  vec3 V = normalize(pos - eye);
  vec3 ro = eye - origin;
  // The light the air scatters in full, and as bright an air hides the stars beyond it, as an eye used to
  // daylight sees them. The ground below the eye's own height is its end (where the eye stands under the
  // sea-level sphere, over ground below it).
  float rClip = min(rPlanet, length(ro) * (1.0 - 1e-7));
  vec3 trans;
  vec4 atmo = atmospherePlanetSpan(V, ro, 1e30, rClip, rPlanet, rAtmo, sky, haze, air, trans);
  float lum = dot(atmo.xyz, vec3(0.2126, 0.7152, 0.0722));
  float a = max(atmo.w, saturate(lum * 15.0));
  vec4 c;
  if (outside) {
    c = vec4(atmo.xyz / max(a, 1e-4), a);
  } else {
    // From within, the space fog lies beyond the air as well: its light shows only through what the sky lets
    // through, as the stars' does.
    vec4 over = vec4(atmo.xyz, a);
    if (radiusM > 0.0) over = weatherOver(over, V, ro);
    vec4 fog = fogTo(pos);
    float through = 1.0 - over.a;
    float cover = 1.0 - through * fog.a;
    c = vec4((over.rgb + fog.rgb * through) / max(cover, 1e-4), cover);
  }
  // Drawn after the composite fogs the planet: from outside through the same fog at its own depth (the
  // haze with the star's glow in it, the clouds, the storms).
  if (outside) c.xyz = applyFog(c.xyz, pos);
  outColor = c;
  FRAGMENT_CORRECT_DEPTH;
}
