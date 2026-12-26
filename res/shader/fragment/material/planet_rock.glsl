/* -- Loose rocks on a planet's terrain (vertex/terrain_rock) -------------------------------------------
   Lit as the ground they lie on (include/planet_surface): the star's light in its shadow map
   (include/planet_sun_shadow) and under its ring and its volcanoes' ash (include/planet_shade), its sky's, what
   the ground round them sends back, the nebula's, and the air between them and the eye.
   - Colour: the bare rock of its world's palette, each rock a little its own, speckled and stained; dust of
     the ground's colour on its tops and round its foot; the snow that lies there, round its foot as deep as it lies
     and in a cap on what of it stands out.
   - Shape: grain and pits down to centimetres turn the light, each until its size is a pixel's.
----------------------------------------------------------------------------- */

#include fragment
#include planet_sun_shadow
#include deferred
#include math
#include color
#include gamma
#include noise
#include scattering2
#include draw_block
#include space_fog
#include planet_material
#include planet_detail
#include planet_shade
#include planet_height
#include planet_climate
#include planet_plants
#include climate_place
#include planet_weather

#define radiusM (drawUser[5].y)
#define cloudTime (drawUser[6].x) // the time its ash drifts by

// Gradient noise of wavelength `metres` over the stone, faded out as a pixel (`footM`) comes to span it: x its
// value, yzw its gradient times the wavelength.
vec4 stone(vec3 p, float metres, float footM, uint salt) {
  float fade = detailFade(footM, 1.0 / metres);
  if (fade <= 0.0) return vec4(0.0);
  vec3 q = p / metres;
  return fade * gradNoiseDAt(floor(q), fract(q), salt);
}

void main() {
  vec3 L = starDir;
  vec3 V = normalize(pos - eye);
  vec3 up = normalize(vertNormal);
  float snowAt = min(floor(uv.y) / 15.0, 0.93);
  float tall = length(vertNormal);
  float tint = saturate((fract(uv.y) - 0.05) / 0.9);
  float above = uv.x;

  float footM = length(fwidth(vertPos));
  vec4 broad = stone(vertPos, 0.5, footM, 61u);
  vec4 grain = stone(vertPos, 0.11, footM, 62u);
  vec4 fine = stone(vertPos, 0.02, footM, 63u);
  vec3 turn = 0.18 * broad.yzw + 0.16 * grain.yzw + 0.12 * fine.yzw;
  vec3 N = normalize(normal);
  N = normalize(N - (mat3(mWorldIT) * turn) * (1.0 / max(length(mWorldIT[0].xyz), 1e-30)) * 0.6);
  float facing = dot(N, up);

  // (A lava world's stones are its black crust, not what its vents breathe out.)
  vec3 fresh = lava > 0.0 ? mix(colorLow, colorHigh, 0.4) : colorPeak;
  vec3 bare = mix(fresh, colorHigh, 0.35 + 0.3 * tint) * mix(0.7, 1.15, tint);
  vec3 albedo = bare * (1.0 + 0.25 * broad.x + 0.22 * grain.x + 0.18 * fine.x);
  float dust = max(0.6 * smoothstep(0.55, 0.95, facing + 0.25 * broad.x), 1.0 - smoothstep(0.0, 0.25, above));
  albedo = mix(albedo, colorHigh * (0.95 + 0.1 * grain.x), 0.7 * dust);
  mat3 toLocal = transpose(mat3(mWorldIT));
  vec3 nP = normalize(toLocal * (pos - mWorld[3].xyz));
  float groundM = max((length(pos - mWorld[3].xyz) / drawScale.x - 1.0) * radiusM, 0.0);
  // The snow: drifted against it as high as it lies, and on what stands out of that a cap, on its flatter faces and in
  // its hollows first, no deeper than the rock can carry.
  SnowPack pack = SnowPack(0.5 * snowAt / (1.0 - snowAt), 200.0);
  vec2 left = vec2(1.0);  // the star's and the sky's light the wood it lies in leaves
  if (air > 0.0) {
    vec3 at = hasClimate > 0.5 ? climatePlace(nP) : nP;
    PlanetClimate cl = weatherClimate(at, groundM);
    pack = snowOnto(pack, snowFallen(nP, cl));
    if (hasClimate > 0.5) left = woodsLeave(cl, nP, radiusM, seed, plants, dot(up, L));
  }
  float snow = 0.0;
  if (pack.depth > 0.0) {
    float steep = sqrt(max(1.0 - facing * facing, 0.0)) / max(facing, 0.05);
    float cap = min(pack.depth, 0.4 * tall) * snowHeld(0.8 * steep) * step(0.0, facing);
    cap = snowCover(cap - 0.03 * broad.x - 0.012 * grain.x, pack.dense, 0.01);
    float drift = pack.depth * (1.0 + 0.5 * broad.x + 0.15 * grain.x) - above * tall;
    snow = max(cap, smoothstep(-0.02, 0.02, drift));
    albedo = mix(albedo, snowColor(pack.dense), snow);
    N = normalize(mix(N, up, 0.6 * snow));
    facing = dot(N, up);
  }

  float shadow = planetSunShadow(pos, up, L);
  // What its ring leaves of the star's light, and of the sky's (include/planet_ring_light).
  vec2 ringed = ringLight(pos - mWorld[3].xyz, L);
  vec3 sun = kExposure * (ubo_starLight.xyz / 1.5) * ringed.x;
  vec3 sunSky = kExposure * (ubo_starLight.xyz / 1.5) * ringed.y;
  if (volcanoes > 0.0) {
    float toward = ashAt(normalize(nP + 0.01 * normalize(toLocal * L)), cloudTime, 0.0).x;
    shadow *= ashShade(ashAt(nP, cloudTime, 0.0), toward);
  }
  float upL = dot(up, L);
  vec3 beamT = sunThroughAir(pos - mWorld[3].xyz, L, drawScale.x, drawScale.x * atmoScale, sky, haze, air);
  float terminator = smoothstep(-0.06 - 0.1 * air, 0.12, upL);
  // The clouds over it: their shade, and the light an overcast sky sends down.
  vec2 over = cloudsOver(nP, normalize(toLocal * L), upL, radiusM, groundM);
  // Only air carries weather.
  Weather w = Weather(0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
  if (air > 0.0) w = weatherAt(nP, groundM, upL);
  vec2 misted = mistLight(w.mist, upL);
  shadow *= over.x * misted.x * left.x;
  vec3 beam = sun * beamT * (shadow * terminator);
  // The sky over it and the ground under it: less of the sky low between the rock and the ground.
  float open = mix(0.6, 1.0, smoothstep(-0.05, 0.5, above)) * left.y;
  float skyView = (0.5 + 0.5 * facing) * open;
  vec3 skyLit = vec3(0.0);
  if (air > 0.0) {
    vec3 level = beamT * max(upL, 0.0) * (ringed.x / ringed.y);
    skyLit = sunSky * (cloudedSky(planetSkyShare(upL, beamT), level, over.y) + level * over.x * misted.y);
  }
  vec3 ground = mix(colorHigh, vec3(0.75), snowCover(pack.depth, pack.dense, 0.02));
  vec3 levelLit = beam * max(upL, 0.0) + skyLit;
  vec3 color = albedo * (beam * max(dot(N, L), 0.0) + skyLit * skyView
                         + ground * levelLit * (0.5 - 0.5 * facing) * open);
  color += albedo * linear(textureLod(irMap, N, 10.0).xyz) * (0.4 * skyBrightness * open);

  vec3 trans;
  vec4 atmo = atmospherePlanetSpan(V, eye - mWorld[3].xyz, length(pos - eye), 0.0, drawScale.x,
                                   drawScale.x * atmoScale, sky, haze, air, trans);
  color = atmo.xyz + color * trans;
  // The haze its weather puts before it, as over the ground.
  float distM = length(pos - eye) / drawScale.x * radiusM;
  vec3 eyeP = toLocal * (eye - mWorld[3].xyz);
  color = throughHaze(color, w, normalize(toLocal * V), distM, eyeP, radiusM, normalize(toLocal * L),
                      kExposure * (ubo_starLight.xyz / 1.5), beamT, plants > 0.0 ? dryColor : colorHigh);

  setAlbedo(color);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(1.0);
  setMaterial(Material_NoShade);
}
