/* -- Grass on a planet's terrain (vertex/terrain_grass) ------------------------------------------------
   Lit as the planet's ground is (include/planet_surface): the star's light in its shadow map
   (include/planet_sun_shadow), the sky's, the nebula's from all round. The air between it and the eye is
   left out: grass is only drawn near.
   - Colour: the world's plants' (`plantColor`), green to yellow by the tuft's tint as the ground's plants
     are, darker toward the root (the tuft shades itself), paler at the tip.
   - Light: a blade lit on both faces, some of it toward the ground's up (a tuft is many blades), and the
     light through it when the star is behind it.
   - Input from the vertex stage: `uv` x how far up the blade, y its tint; `vertNormal` the ground's up.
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
#include planet_light
#include planet_material

const float kGrassExposure = 1.5;  // as the planet's surface (include/planet_surface's kExposure)

void main() {
  vec3 L = starDir;
  vec3 V = normalize(pos - eye);
  vec3 up = normalize(vertNormal);
  vec3 N = normalize(normal);
  if (dot(N, V) > 0.0) N = -N;
  float along = uv.x;
  float tint = saturate(uv.y);

  vec3 albedo = plantColor * mix(vec3(0.85, 1.0, 0.95), vec3(1.25, 1.15, 0.75), tint);
  albedo *= mix(0.6, 1.0, pow(along, 0.6)) * mix(1.0, 1.25, smoothstep(0.7, 1.0, along));

  float shadow = planetSunShadow(pos, up, L);
  vec3 sun = kGrassExposure * (ubo_starLight.xyz / 1.5) * planetNebulaTint(L);
  sun *= sunThroughAir(pos - mWorld[3].xyz, L, drawScale.x, drawScale.x * atmoScale, sky, haze, air);
  float upL = dot(up, L);
  float terminator = smoothstep(-0.06 - 0.1 * air, 0.12, upL);
  float lit = mix(max(dot(N, L), 0.0), max(upL, 0.0), 0.7) * terminator;
  // Through the blade, toward the eye, when the star is behind it.
  float through = pow(saturate(dot(V, L)), 3.0) * 0.6 * terminator;
  vec3 color = albedo * sun * shadow * (lit + through * vec3(0.9, 1.1, 0.5));
  // The sky's light, as the ground's.
  if (air > 0.0) {
    vec3 skyTint = kRayleigh * sky / max(kRayleigh.z * max(sky.z, 1e-3), 1e-3);
    float day = smoothstep(-0.1, 0.25, upL);
    color += albedo * sun * (0.12 * min(air, 1.0) * day * (0.5 + 0.5 * along)) * skyTint;
  }
  vec3 skyLight = linear(textureLod(irMap, up, 10.0).xyz);
  color += albedo * skyLight * 0.4;

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(color);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(1.0);
  setMaterial(Material_NoShade);
}
