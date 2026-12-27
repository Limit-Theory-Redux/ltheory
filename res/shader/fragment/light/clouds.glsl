#include fragment
#include math
#include color
#include noise
#include scattering2
#include planet_height
#include planet_climate
#include draw_block
#include space_fog
#include planet_material
#include planet_ring_light
#include planet_weather
#include cloud_screen
#include volcano

// The billows of its volcanoes' smoke, from the clouds' own noise.
vec2 plumeNoise(vec3 q, float lod) { return textureLod(cloudNoise, q, lod).xy; }

#include volcano_plume

/* -- A planet's clouds near the eye, marched -----------------------------------------
   One march (include/planet_weather's `cloudsAlong`) for the sky and the ground alike, a texel for a block of the
   screen's pixels, along the way to what lies at its middle (include/space_fog's `fogDepthPixel`). Its target
   (include/cloud_screen) is put over the ground by light/clouds_apply and over the sky by the air's own shell
   (material/atmosphere). Drawn with the planet's surface material.
     rgb  the clouds' light toward the eye through the air before them, and that air's own as far as they hide
          what lies behind
     a    what they let through; `kOpenSky` more where the ray meets nothing
   The smoke over its volcanoes stands among them (include/volcano_plume; vertex/fullscreen_clouds finds its vents).
----------------------------------------------------------------------------- */

in vec3 worldDir;
flat in vec4 plumeAt0;
flat in vec4 plumeAt1;
flat in vec4 plumeAt2;
flat in vec4 plumeAt3;
flat in vec4 plumeAt4;
flat in vec4 plumeOf0;
flat in vec4 plumeOf1;
flat in vec4 plumeOf2;
flat in vec4 plumeOf3;
flat in vec4 plumeOf4;

#define radiusM (drawUser[0].x)  // the planet's radius (metres)
#define reliefM (drawUser[0].y)  // metres of height per unit of its surface map's

#group 3
uniform sampler2D texDepth;

void main() {
  float depth = texelFetch(texDepth, fogDepthPixel(uv, textureSize(texDepth, 0)), 0).x;
  bool open = depth <= 0.0 || depth >= 0.5 * farPlane;
  float flag = open ? kOpenSky : 0.0;
  outColor = vec4(0.0, 0.0, 0.0, 1.0 + flag);

  vec3 V = normalize(worldDir);
  vec3 ro = eye - mWorld[3].xyz;
  float rPlanet = drawScale.x, rAtmo = rPlanet * atmoScale;
  float worldM = rPlanet / radiusM;
  mat3 toLocal = transpose(mat3(mWorldIT));
  float r = length(ro) / rPlanet;
  vec3 up = normalize(toLocal * ro), rd = normalize(toLocal * V), toStar = normalize(toLocal * starDir);
  float near = cloudsStand((r - 1.0) * radiusM);
  if (near <= 0.0) return;

  // Their light is the same all over the view, so the ground's and the sky's meet evenly at the horizon.
  float groundM = max((textureLod(surface, up, 0.0).x - 0.5) * reliefM, 0.0);
  vec3 star = kExposure * (ubo_starLight.xyz / 1.5);
  // What the ring's shadow leaves of it here (include/planet_ring_light): one band is far broader than this view.
  vec2 ringed = ringLight(ro, starDir);
  vec3 beam = star * ringed.x
            * sunThroughAir(cloudStand(up, groundM, radiusM) * rPlanet, toStar, rPlanet, rAtmo, sky, haze, air);
  vec3 skyLit = weatherSky(star * ringed.y, sunThroughAir(ro, starDir, rPlanet, rAtmo, sky, haze, air),
                           dot(up, toStar));
  CloudView v = cloudsAlong(up * r, rd, open ? 1e3 : depth / rPlanet, radiusM, groundM, toStar, beam, skyLit,
                            2.0 / (mProj[1][1] * float(textureSize(texDepth, 0).y)), cloudJitter(gl_FragCoord.xy));
  v.light *= cloudColor / 0.9;

  // The clouds and the smoke, the nearest first, each behind the air before it.
  vec4 at[5] = vec4[5](plumeAt0, plumeAt1, plumeAt2, plumeAt3, plumeAt4);
  vec4 of[5] = vec4[5](plumeOf0, plumeOf1, plumeOf2, plumeOf3, plumeOf4);
  vec3 light = vec3(0.0);
  float trans = 1.0;
  bool clouded = v.trans < 1.0;
  for (int i = 0; i < 6; ++i) {
    PlumeView p = PlumeView(vec3(0.0), 1.0, 1e30);
    if (i < 5 && at[i].w > 0.0) {
      vec3 vent = at[i].xyz;
      mat2x3 frame = volcanoFrame(vent);
      float wind = volcanoWind(vent, seed);
      vec3 down = cos(wind) * frame[0] + sin(wind) * frame[1];
      mat3 toVent = transpose(mat3(down, cross(vent, down), vent));
      Plume f = Plume(at[i].w, of[i].y, of[i].z, of[i].w, shaderTime);
      p = plumeAlong(f, toVent * (up * r - vent * (1.0 + of[i].x / radiusM)) * radiusM, toVent * rd,
                     open ? 1e9 : depth / worldM, toVent * toStar, beam, skyLit,
                     3.0 * blackbody(clamp(0.9 * lavaHeat, 1200.0, 1500.0)),
                     2.0 / (mProj[1][1] * float(textureSize(texDepth, 0).y)), cloudJitter(gl_FragCoord.xy));
    }
    if (clouded && (i == 5 || (p.trans < 1.0 && v.distM < p.distM))) {
      vec3 through;
      vec4 before = atmospherePlanetSpan(V, ro, v.distM * worldM, 0.0, rPlanet, rAtmo, sky, haze, air, through);
      light += trans * (v.light * through + before.rgb * (1.0 - v.trans));
      trans *= v.trans;
      clouded = false;
    }
    if (p.trans < 1.0) {
      vec3 through;
      vec4 before = atmospherePlanetSpan(V, ro, p.distM * worldM, 0.0, rPlanet, rAtmo, sky, haze, air, through);
      light += trans * (p.light * through + before.rgb * (1.0 - p.trans));
      trans *= p.trans;
    }
  }
  if (trans >= 1.0) return;
  outColor = vec4(light * near, mix(1.0, trans, near) + flag);
}
