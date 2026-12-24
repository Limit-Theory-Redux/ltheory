#include fragment
#include deferred
#include math
#include pbr

in vec3 worldOrigin;
in vec3 worldDir;
// the light's place against the eye, its reach
flat in vec4 vLight;
// its colour times its intensity; how much is left (0..1) of a light with a limit, 0 for one without
flat in vec4 vLightColor;

#group 3
uniform sampler2D texAlbedo;    // what each surface scatters (its light is radiance: albedo times light)
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;

const float kMinDistance = 0.0001;
// The light a surface takes at most from a light with a limit (`vLightColor.a`): next to a fire it is lit
// by a ball of a size, not by a point, so it never gets brighter than the fire. It eases there from
// `EASE_FROM` on. A light that fades takes its limit down with it.
const float MOST_LIGHT = 0.2, EASE_FROM = 0.08;  // before `kPointLightMult`
const float kPointLightMult = 16.0;

void main () {
  vec4 normalMat = texture(texNormalMat, uv);
  float depth = texture(texDepth, uv).x;
  vec3 N = decodeNormal(normalMat.xy);
  float rough = normalMat.z;
  float mat = normalMat.w;

  // A cleared deferred pixel has no valid world-space surface. Reject it before
  // reconstructing p so point lights cannot paint halos into empty space.
  if (depth <= kMinDistance) discard;

  vec3 p = worldOrigin + depth * normalize(worldDir);
  vec3 L = vLight.xyz - p;
  float distanceToLight = length(L);
  // Most of its rectangle lies in front of its reach or behind it.
  if (distanceToLight >= vLight.w) discard;
  float Lmag = 1.0 / max(kMinDistance, distanceToLight);
  float radiusAttenuation = 1.0 - distanceToLight / vLight.w;

  // `dim`: what is left of a light with a limit, 0 for one without
  float dim = vLightColor.a;
  vec3 arriving = vLightColor.rgb * Lmag;
  float level = max3(arriving.r, arriving.g, arriving.b) / max(dim, 1e-4), over = level - EASE_FROM;
  if (dim > 0.0 && over > 0.0) arriving *= (EASE_FROM + over / (1.0 + over / (MOST_LIGHT - EASE_FROM))) / level;

  vec3 light = vec3(0.0);
  if (mat == Material_Metal) {
    light += arriving * cookTorrance(L * Lmag, p, N, rough, 1.0)
      * radiusAttenuation * radiusAttenuation;
  }
  else if (mat != Material_NoShade) {
    // Diffuse, ice, and future shaded environment materials all receive the
    // same bounded point-light irradiance. Only explicit NoShade is excluded.
    light += arriving * saturate(dot(N, L * Lmag))
      * radiusAttenuation * radiusAttenuation;
  }

  light *= kPointLightMult * texture(texAlbedo, uv).xyz;

  outColor = vec4(light, 1.0);
}
