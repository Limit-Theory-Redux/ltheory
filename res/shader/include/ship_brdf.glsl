#ifndef include_ship_brdf
#define include_ship_brdf

/* -- Ship hulls in the lighting passes ---------------------------------------
   A ship's surface (material/metal.glsl, shipMetal) is enamel over alloy,
   bare alloy where it has worn through, and machined fittings. The G-buffer
   holds, for Material_Ship:

     albedo.rgb  base colour: the paint's colour, or the metal's reflectance
     albedo.a    occlusion: vertex AO and recesses (the drive lining raises it
                 above 1 where the throat lights it)
     roughness   as for every material
     material    Material_Ship + 0.1 * metalness

   The composite multiplies all light by albedo, which would dim a highlight
   on dark paint to nothing. The lighting passes read the albedo and add the
   highlight divided by it, so it comes out of the composite untinted.

   Not a physical model: metals keep part of their matte shading
   (kMetalSheen), since one star and a dim nebula leave a true mirror black
   everywhere but the star's reflection.

   Usage: #include deferred, then #include ship_brdf
----------------------------------------------------------------------------- */

// How much of the star's light a hull is exposed to (the scene's star is
// several times brighter than a painted plate can show without clipping).
const float kShipSun = 0.64;
// A metal's share of matte shading, tinted by its reflectance.
const float kMetalSheen = 0.58;
// The reflectance of the enamel coat, facing the viewer.
const float kShipDielectric = 0.05;

bool isShip(float mat) {
  return mat > Material_Ship - 0.015 && mat < Material_Ship + 0.115;
}

float shipMetalness(float mat) {
  return clamp((mat - Material_Ship) * 10.0, 0.0, 1.0);
}

vec3 shipF0(vec3 albedo, float metal) {
  return mix(vec3(kShipDielectric), albedo, metal);
}

// The albedo to divide a highlight by: the G-buffer's, kept off zero.
vec3 shipAlbedo(vec3 albedo) {
  return max(albedo, vec3(0.006));
}

// The share of matte shading left to a surface of this metalness.
float shipMatte(float metal) {
  return mix(1.0, kMetalSheen, metal);
}

// One light on a hull: what to add to the light buffer for a light of unit
// colour from L. N, V (toward the eye) and L are unit vectors.
vec3 shipLight(vec3 albedo, float metal, float rough, vec3 N, vec3 V, vec3 L) {
  vec3 H = normalize(L + V);
  float NdotL = max(dot(N, L), 0.0);
  float NdotV = max(dot(N, V), 0.001);
  float NdotH = max(dot(N, H), 0.0);
  float VdotH = max(dot(V, H), 0.0);

  float r = clamp(rough, 0.16, 0.95);
  float a = r * r;
  float a2 = a * a;
  float d = NdotH * NdotH * (a2 - 1.0) + 1.0;
  // GGX. The lights here carry no 1/pi for matte surfaces, so none here either.
  float D = a2 / max(d * d, 1e-6);
  float k = a * 0.5;
  float vis = 0.25 / ((NdotL * (1.0 - k) + k) * (NdotV * (1.0 - k) + k));
  vec3 F0 = shipF0(albedo, metal);
  vec3 F = F0 + (1.0 - F0) * pow(1.0 - VdotH, 5.0);
  vec3 spec = min(F * (D * vis), vec3(4.0));

  vec3 matte = (1.0 - F * (1.0 - metal)) * shipMatte(metal);
  return NdotL * (matte + spec / albedo);
}

// The environment's reflection off a hull seen at NdotV: the weight of the
// prefiltered environment colour (Karis' fit of the split-sum integral).
vec3 shipEnvReflectance(vec3 F0, float rough, float NdotV) {
  vec4 t = rough * vec4(-1.0, -0.0275, -0.572, 0.022) + vec4(1.0, 0.0425, 1.04, -0.04);
  float a004 = min(t.x * t.x, exp2(-9.28 * NdotV)) * t.x + t.y;
  vec2 ab = vec2(-1.04, 1.04) * a004 + t.zw;
  return F0 * ab.x + ab.y;
}

/* Bounded dielectric GGX rock lighting (F0 = 0.04) for Material_Diffuse.
   Divides the specular term by bounded albedo so highlights survive the
   deferred composite's `albedo * light` multiply untinted, while fading
   smoothly back to pure Lambertian as rough approaches 1.0. */
vec3 dielectricRockLight(vec3 albedo, float rough, vec3 N, vec3 V, vec3 L) {
  float NdotL = max(0.0, dot(N, L));
  float r = clamp(rough, 0.25, 1.0);
  float sheenMask = smoothstep(0.99, 0.78, r);
  if (NdotL <= 0.0 || sheenMask <= 0.0) {
    return vec3(NdotL);
  }

  vec3 H = normalize(L + V);
  float NdotV = max(0.001, dot(N, V));
  float NdotH = max(0.0, dot(N, H));
  float VdotH = clamp(dot(V, H), 0.0, 1.0);

  float a = r * r;
  float a2 = a * a;
  float denom = NdotH * NdotH * (a2 - 1.0) + 1.0;
  // GGX without 1/pi to match the unnormalized Lambertian NdotL term.
  float D = a2 / max(denom * denom, 1e-6);
  float k = a * 0.5;
  float vis = 0.25 / ((NdotL * (1.0 - k) + k) * (NdotV * (1.0 - k) + k));
  float F = mix(0.04, 1.0, pow(max(1.0 - VdotH, 1e-4), 5.0));
  float spec = min(F * (D * vis), 1.5);

  vec3 safeAlbedo = max(albedo, vec3(0.08));
  return vec3(NdotL * (1.0 - F * sheenMask)) + (NdotL * spec * sheenMask) / safeAlbedo;
}

#endif
