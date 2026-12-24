/* -- Grass on a planet's terrain (vertex/terrain_grass) ------------------------------------------------
   Lit as the planet's ground is (include/planet_surface): the star's light in its shadow map
   (include/planet_sun_shadow), the sky's, the nebula's from all round. The clear air between it and the
   eye is left out, as grass is only drawn near; the haze of its weather (include/planet_weather) is not.
   - Colour: the world's plants' (`plantColor`), green to yellow by the tuft's tint as the ground's plants
     are, darker toward the root (the tuft shades itself), paler at the tip.
   - Light: a blade lit on both faces, some of it toward the ground's up (a tuft is many blades), and the
     light through it when the star is behind it.
   - Winter: straw where the cold half of the year has withered it; new snow round its foot and caught on its blades.
   - Input from the vertex stage: `uv` x how far up the blade, y its tint; `vertNormal` the ground's up, as long as the
     blade is high (metres); `vertPos` x the share of the sky its ground sees.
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
#include planet_ring_light
#include planet_height
#include planet_climate
#include planet_plants
#include climate_place
#include planet_weather

#define radiusM (drawUser[6].y)

void main() {
  vec3 L = starDir;
  vec3 V = normalize(pos - eye);
  vec3 up = normalize(vertNormal);
  vec3 N = normalize(normal);
  if (dot(N, V) > 0.0) N = -N;
  float along = uv.x;
  float tint = saturate(uv.y);

  float tall = length(vertNormal);
  vec3 nP = normalize(transpose(mat3(mWorldIT)) * (pos - mWorld[3].xyz));
  float groundM = max((length(pos - mWorld[3].xyz) / drawScale.x - 1.0) * radiusM, 0.0);
  PlanetClimate cl = weatherClimate(hasClimate > 0.5 ? climatePlace(nP) : nP, groundM);
  float withered = hasClimate > 0.5 ? max(grassWithered(cl), grassParched(groundWater(cl))) : 0.0;
  vec3 albedo = mix(plantColor, dryColor * 0.75, withered) * mix(vec3(0.85, 1.0, 0.95), vec3(1.25, 1.15, 0.75), tint);
  albedo *= mix(0.6, 1.0, pow(along, 0.6)) * mix(1.0, 1.25, smoothstep(0.7, 1.0, along));
  if (air > 0.0) {
    float fresh = snowFallen(nP, cl) / kSnowNew;
    float caught = 0.75 * snowCover(fresh, kSnowNew, 0.03) * smoothstep(0.1, 0.7, along + 0.4 * abs(dot(N, up)));
    albedo = mix(albedo, kFreshSnow, max(caught, smoothstep(-0.01, 0.01, fresh - along * tall)));
  }

  float shadow = planetSunShadow(pos, up, L);
  // What its ring leaves of the star's light, and of the sky's (include/planet_ring_light).
  vec2 ringed = ringLight(pos - mWorld[3].xyz, L);
  vec3 sun = kExposure * (ubo_starLight.xyz / 1.5) * ringed.x;
  vec3 sunSky = kExposure * (ubo_starLight.xyz / 1.5) * ringed.y;
  vec3 beamT = sunThroughAir(pos - mWorld[3].xyz, L, drawScale.x, drawScale.x * atmoScale, sky, haze, air);
  float upL = dot(up, L);
  float terminator = smoothstep(-0.06 - 0.1 * air, 0.12, upL);
  // The clouds over it: their shade, and the light an overcast sky sends down.
  vec3 starP = normalize(transpose(mat3(mWorldIT)) * L);
  vec2 over = cloudsOver(nP, starP, upL, radiusM, groundM);
  Weather w = Weather(0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
  if (air > 0.0) w = weatherAt(nP, groundM, upL);
  vec2 misted = mistLight(w.mist, upL);
  vec2 left = hasClimate > 0.5 ? woodsLeave(cl, nP, radiusM, seed, plants, upL) : vec2(1.0);
  shadow *= over.x * misted.x * left.x;
  float lit = mix(max(dot(N, L), 0.0), max(upL, 0.0), 0.7) * terminator;
  // Through the blade, toward the eye, when the star is behind it.
  float through = pow(saturate(dot(V, L)), 3.0) * 0.6 * terminator;
  vec3 color = albedo * sun * beamT * shadow * (lit + through * vec3(0.9, 1.1, 0.5));
  // The sky's light, as the ground's: over the share of the sky the ground sees.
  if (air > 0.0) {
    vec3 level = beamT * max(upL, 0.0) * (ringed.x / ringed.y);
    vec3 skyLit = cloudedSky(planetSkyShare(upL, beamT), level, over.y) + level * over.x * misted.y;
    color += albedo * sunSky * skyLit * (0.5 + 0.5 * along) * (vertPos.x * left.y);
  }
  vec3 skyLight = linear(textureLod(irMap, up, 10.0).xyz);
  color += albedo * skyLight * 0.4;

  // The haze its weather puts before it, as over the ground.
  color = throughHaze(color, w, normalize(transpose(mat3(mWorldIT)) * V), length(pos - eye) / drawScale.x * radiusM,
                      transpose(mat3(mWorldIT)) * (eye - mWorld[3].xyz), radiusM, starP,
                      kExposure * (ubo_starLight.xyz / 1.5), beamT, dryColor);

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(color);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(1.0);
  setMaterial(Material_NoShade);
}
