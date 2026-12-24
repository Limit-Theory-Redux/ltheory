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

/* -- A planet's clouds near the eye, marched -----------------------------------------
   One march (include/planet_weather's `cloudsAlong`) for the sky and the ground alike, a texel for a block of the
   screen's pixels, along the way to what lies at its middle (include/space_fog's `fogDepthPixel`). Its target
   (include/cloud_screen) is put over the ground by light/clouds_apply and over the sky by the air's own shell
   (material/atmosphere). Drawn with the planet's surface material.
     rgb  the clouds' light toward the eye through the air before them, and that air's own as far as they hide
          what lies behind
     a    what they let through; `kOpenSky` more where the ray meets nothing
----------------------------------------------------------------------------- */

in vec3 worldDir;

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
  if (v.trans >= 1.0) return;
  vec3 through;
  vec4 before = atmospherePlanetSpan(V, ro, v.distM * worldM, 0.0, rPlanet, rAtmo, sky, haze, air, through);
  vec3 light = cloudColor / 0.9 * v.light * through + before.rgb * (1.0 - v.trans);
  outColor = vec4(light * near, mix(1.0, v.trans, near) + flag);
}
