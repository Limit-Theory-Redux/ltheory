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
#define rAtmo (rPlanet * airTopSeen(atmoScale, length(eye - origin) / rPlanet)) // follows the body's scale

#group 1
layout(std140) uniform MaterialParams {
  vec3 sky;         // its Rayleigh scattering by colour (Earth's 1, 1, 1)
  float atmoScale;  // atmosphere radius / planet radius
  float haze;       // dust and droplets (Mie)
  float air;        // how thick it is (0: none)
  float clouds;     // its clouds, and what else its weather needs (include/planet_weather)
  vec3 dustColor;   // the dust its storms raise
  float ocean;
  vec3 weatherOften;
  float hasClimate;
  float season;
  float seed;
  float radiusM;    // its radius (metres), 0 without weather close up
  float reliefM;    // metres of height per unit of its surface map's
  vec4 weatherTurn;
  float eyeGroundM; // the terrain's height under the eye (metres over its sea)
  float cloudDepth; // how thick its clouds are against an Earth's
};
uniform samplerCube surface;
uniform samplerCube climate;
uniform sampler3D cloudNoise;
uniform sampler2D cloudScreen;  // its clouds near the eye, marched this frame (light/clouds)
uniform sampler2D sceneDepth;   // the scene's linear depth: the sky's own pixels lie at the far plane and beyond

#include planet_weather
#include cloud_screen

// The sky's light overhead (game radiance) an eye used to it loses the backdrop by: what gets through falls as
// exp(-light / kSkyGlare). An Earth's day sky (about 0.08) hides it all; through its twilight the backdrop comes
// out step by step, the brightest first; a very thin air's stays near clear.
const float kSkyGlare = 0.004;

// Day or night, the air above also veils the nebula by its thickness: what gets through falls as
// exp(-kBackdropVeil * depth^2) with the optical depth overhead, on top of the extinction along the ray (which
// fades it toward the horizon): a thin air's stays near clear, an Earth's lets through under a fifth. The maps
// are drawn far brighter against the ground than a night sky's are, so the air's own extinction alone would
// leave them as bright as a day sky. The stars are points the air hides only along the ray: they are drawn
// brighter by what this takes (`Backdrop.starGain`). `PlanetLook.backdropVeil` holds the same figure.
const float kBackdropVeil = 132.0;

// The hues (luminance 1) a blue air's own light takes at dusk: deep blue overhead (what its ozone leaves of a
// low star's light) and the sunset's orange low toward the star.
const vec3 kDuskZenith = vec3(0.66, 0.95, 2.49);
const vec3 kDuskSunset = vec3(1.71, 0.85, 0.35);
// The air scatters the nebula's light too: at night it glows along the ray about as bright as the ground it
// lies over, so no dark band parts them at the horizon.
const float kAirGlow = 0.15;

// Whether nothing but the sky's maps and stars lies behind this pixel: no body, ship or other thing with a place.
bool skyBehind() {
  ivec2 at = min(ivec2(gl_FragCoord.xy), textureSize(sceneDepth, 0) - 1);
  return texelFetch(sceneDepth, at, 0).x > 0.5 * farPlane;
}

// Albedo to the light the planet's pixels are drawn at (include/planet_material's `kExposure`).
const float kSkyExposure = 1.5;

// The clouds before the sky at this pixel: rgb their light, a what they let through.
vec4 cloudsHere() {
  ivec2 size = textureSize(cloudScreen, 0);
  vec2 at = (gl_FragCoord.xy - ubo_viewport.xy) / ubo_viewport.zw * vec2(size) - 0.5;
  ivec2 first = ivec2(floor(at));
  vec2 f = at - vec2(first);
  vec4 sum = vec4(0.0);
  float all = 0.0;
  for (int k = 0; k < 4; ++k) {
    ivec2 o = ivec2(k & 1, k >> 1);
    vec4 texel = texelFetch(cloudScreen, clamp(first + o, ivec2(0), size - 1), 0);
    float w = (o.x == 1 ? f.x : 1.0 - f.x) * (o.y == 1 ? f.y : 1.0 - f.y) + 1e-3;
    w *= cloudOpen(texel) ? 1.0 : 1e-3;
    sum += w * cloudTexel(texel);
    all += w;
  }
  return sum / all;
}

// The clouds and the haze under them over the sky `c` (rgb its light, a how much of what lies beyond it hides).
vec4 weatherOver(vec4 c, vec3 V, vec3 ro) {
  mat3 toLocal = transpose(mat3(mWorldIT));
  float r = length(ro) / rPlanet;
  float eyeAltM = (r - 1.0) * radiusM;
  float near = cloudsStand(eyeAltM);
  if (near <= 0.0) return c;
  vec3 up = normalize(toLocal * ro);
  vec3 rd = normalize(toLocal * V), Lp = normalize(toLocal * starDir);
  // The weather at the eye, and where the ray comes nearest the ground: at the horizon the ground's own there.
  Weather w = weatherAt(up, max((textureLod(surface, up, 0.0).x - 0.5) * reliefM, 0.0), dot(up, Lp));
  float rise = dot(rd, up);
  float wayM = max(-rise, 0.0) * r * radiusM;
  vec3 low = normalize(up * r + rd * max(-rise * r, 0.0));
  float landM = max((textureLod(surface, low, 0.0).x - 0.5) * reliefM, 0.0);
  Weather there = w;
  if (rise < 0.0) there = weatherAt(low, landM, dot(low, Lp));
  vec4 clouded = cloudsHere();
  vec3 light = c.rgb * clouded.a + clouded.rgb;
  float trans = (1.0 - c.a) * clouded.a;
  vec3 star = kSkyExposure * (ubo_starLight.xyz / 1.5);
  vec3 beamEye, skyEye;
  hazeLights(up * r, Lp, star, sunThroughAir(ro, starDir, rPlanet, rAtmo, sky, haze, air), beamEye, skyEye);
  float lowM = eyeAltM - (rise < 0.0 ? r * radiusM * rise * rise / (1.0 + sqrt(max(1.0 - rise * rise, 0.0))) : 0.0);
  vec3 depth = hazeSky(w, there, eyeAboveM(up * r, radiusM), rise, lowM - hazeGroundM(landM, wayM), wayM, radiusM);
  vec4 airborne = weatherHaze(depth, beamEye, skyEye, dustColor, dot(rd, Lp));
  airborne = mix(vec4(0.0, 0.0, 0.0, 1.0), airborne, near);
  return vec4(light * airborne.a + airborne.rgb, 1.0 - trans * airborne.a);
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
  // The light the air scatters in full. From within, as bright an air hides what lies beyond it, as an eye
  // used to daylight sees it (the sky's maps and stars by `kSkyGlare`, what has a place in the world, a moon or
  // the sun, far less); from outside it hides by its own optical depth alone, or its faint outer edge
  // would take more light from a bright sky behind it than it gives. The ground below the eye's own height is
  // its end (where the eye stands under the sea-level sphere, over ground below it).
  float rClip = min(rPlanet, length(ro) * (1.0 - 1e-7));
  vec3 trans;
  vec4 atmo = atmospherePlanetSpan(V, ro, 1e30, rClip, rPlanet, rAtmo, sky, haze, air, trans);
  float lum = dot(atmo.xyz, vec3(0.2126, 0.7152, 0.0722));
  float a = outside ? atmo.w : max(atmo.w, saturate(lum * 15.0));
  // 1 with the star just under the eye's horizon, 0 by day and by night.
  vec3 up = normalize(ro);
  float sunHeight = dot(L, up);
  float dusk = smoothstep(0.1, 0.0, sunHeight) * smoothstep(-0.25, -0.12, sunHeight);
  if (!outside && skyBehind()) {
    // The eye adapts to the sky as a whole, by the light overhead, so the backdrop fades evenly all round and
    // each direction's own light lies over it, the sunset's colours low down among them. With height the air
    // overhead thins, to the view from outside it.
    vec3 overhead;
    vec4 zenith = atmospherePlanetSpan(normalize(ro), ro, 1e30, rClip, rPlanet, rAtmo, sky, haze, air, overhead);
    float adapted = dot(zenith.xyz, vec3(0.2126, 0.7152, 0.0722));
    float depth = -log(max(dot(overhead, vec3(0.2126, 0.7152, 0.0722)), 1e-4));
    // At dusk the air's own light carries the sky: the nebula shows through less than it does by night.
    a = 1.0 - (1.0 - atmo.w) * exp(-adapted / kSkyGlare - kBackdropVeil * depth * depth * (1.0 + dusk));
  }
  if (!outside) {
    vec3 level = V - up * dot(V, up), sunLevel = L - up * sunHeight;
    float toward = smoothstep(-0.2, 0.8, dot(level, sunLevel) / max(length(level) * length(sunLevel), 1e-6));
    vec3 hue = mix(mix(vec3(1.0), kDuskSunset, toward), kDuskZenith, smoothstep(0.03, 0.35, dot(V, up)));
    float blueAir = saturate(sky.z / max(sky.x, 1e-3)) * saturate(air);
    atmo.xyz = mix(atmo.xyz, hue * dot(atmo.xyz, vec3(0.2126, 0.7152, 0.0722)), dusk * blueAir);
    atmo.xyz += atmo.w * kAirGlow * skyBrightness * linear(textureLod(irMap, up, 10.0).xyz);
  }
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
  // haze with the star's glow in it, the clouds, the storms). Its light comes from where the ray passes the
  // planet's centre nearest, as far off as the planet's limb; the shell's own far side lies about twice as far.
  if (outside) {
    float closest = max(-dot(ro, V), 0.0);
    vec4 fog = spaceBodyFog(fogTo(eye + V * closest), closest);
    c.xyz = c.xyz * fog.a + fog.rgb;
  }
  outColor = c;
}
