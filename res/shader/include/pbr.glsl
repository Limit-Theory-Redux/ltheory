#ifndef include_pbr
#define include_pbr

#include math
#include random

/* (Approximate) GGX microsurface distribution sample in NTB frame.
   w : GGX width (1.0 = maximally diffuse) */
vec3 ggx (vec2 uv, float w) {
  float yaw = TAU * uv.x;
  float pitch = atan(w * sqrt(uv.y), sqrt(1.0 - uv.y));
  float sp = sin(pitch);
  return vec3(cos(pitch), sp * sin(yaw), sp * cos(yaw));
}

/* Cook-Torrance model. Pulled from LTC++, likely needs to be double-checked for
   correctness. */
float cookTorrance(vec3 L, vec3 position, vec3 N, float R2, float spec) {
  vec3 V = normalize(eye - position);
  vec3 H = normalize(L + V);

  float NL = max(0.0000001, dot(N, L));
  float NH = max(0.000001, dot(N, H));
  float NV = max(0.000001, dot(N, V));
  float VH = max(0.000001, dot(V, H));
  float NH2 = NH * NH;

  float G1 = (2.0 * NH * NV) / VH;
  float G2 = (2.0 * NH * NL) / VH;
  float geom = min(1.0, min(G1, G2));

  float denom = 4.0 * R2 * NH2 * NH2;
  float num = exp((NH2 - 1.0) / (R2 * NH2));
  float rough = num / denom;

  float fs = pow(saturate(1.0 - VH), 5.0);
  float fsg = exp2((-5.55473 * VH - 6.98316) * VH);
  float fresnel = mix(1.0, fsg, 0.25);

  float speccoef = fresnel * (geom * rough) / (NV * NL * 3.14159);
  return NL * mix(1.0, speccoef, spec);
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
