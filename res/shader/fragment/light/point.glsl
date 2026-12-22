#include fragment
#include deferred
#include math
#include pbr
#include light_block
#include ship_brdf

in vec3 worldOrigin;
in vec3 worldDir;

#group 3
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;
uniform sampler2D texAlbedo;

const float kMinDistance = 0.0001;
const float kPointLightMult = 16.0;

void main () {
  vec4 normalMat = texture(texNormalMat, uv);
  float depth = texture(texDepth, uv).x;
  vec3 N = decodeNormal(normalMat.xy);
  float rough = normalMat.z;
  float mat = normalMat.w;

  // A cleared deferred pixel has no valid world-space surface. Reject it before
  // reconstructing p so point lights cannot paint halos into empty space.
  if (depth <= kMinDistance) {
    outColor = vec4(0.0);
    return;
  }

  vec3 p = worldOrigin + depth * normalize(worldDir);
  vec3 L = lightPos - p;
  float distanceToLight = length(L);
  float Lmag = 1.0 / max(kMinDistance, distanceToLight);
  float radiusAttenuation = lightRadius > 0.0
    ? saturate(1.0 - distanceToLight / lightRadius)
    : 1.0;

  // A spotlight (a headlamp) lights only inside its cone, softening over
  // its outer fifth
  if (dot(spotDir, spotDir) > 0.5) {
    float c = dot(-L * Lmag, spotDir);
    float edge = mix(spotCone, 1.0, 0.2);
    radiusAttenuation *= smoothstep(spotCone, edge, c);
  }

  vec3 light = vec3(0.0);
  if (mat == Material_Metal) {
    float r = clamp(rough, 0.22, 0.96);
    float specWeight = mix(0.68, 0.14, r);
    light += lightColor * Lmag * cookTorrance(L * Lmag, p, N, max(r * r, 0.05), specWeight)
      * radiusAttenuation * radiusAttenuation;
  }
  else if (mat == Material_Diffuse) {
    vec3 Ldir = L * Lmag;
    float NdotL = saturate(dot(N, Ldir));
    float atten = Lmag * radiusAttenuation * radiusAttenuation;
    if (NdotL > 0.0 && rough < 0.99) {
      vec3 albedo = textureLod(texAlbedo, uv, 0.0).rgb;
      vec3 V = normalize(eye - p);
      light += lightColor * atten * dielectricRockLight(albedo, rough, N, V, Ldir);
    } else {
      light += lightColor * atten * NdotL;
    }
  }
  else if (mat != Material_NoShade) {
    // Diffuse, ice, and future shaded environment materials all receive the
    // same bounded point-light irradiance. Only explicit NoShade is excluded.
    light += lightColor * Lmag * saturate(dot(N, L * Lmag))
      * radiusAttenuation * radiusAttenuation;
  }

  light *= kPointLightMult;
  if (isShip(mat)) {
    // Overlapping engine, muzzle and impact lights can sit almost on a
    // plate. Keep their hue and bound what each one sheds on the hull.
    vec3 shed = lightColor * (Lmag * radiusAttenuation * radiusAttenuation * kPointLightMult);
    shed /= 1.0 + 8.0 * max(shed.r, max(shed.g, shed.b));
    vec4 surface = texture(texAlbedo, uv);
    light = shed * surface.a
      * shipLight(shipAlbedo(surface.rgb), shipMetalness(mat), rough, N, normalize(eye - p), L * Lmag);
  }

  outColor = vec4(light, 1.0);
}
