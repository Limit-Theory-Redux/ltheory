#ifndef include_texturing
#define include_texturing

/* NOTE : Sampler-typed function parameters are deliberately avoided (not
          portable to wgpu/naga). These helpers compute blend weights and
          coordinates; call sites sample the texture directly, e.g.
            texture(tex, triplanarCoords(pos))
            triplanarBumpmap(texture(tex, pos.yz).xyz,
                             texture(tex, pos.zx).xyz,
                             texture(tex, pos.xy).xyz) */

vec3 triplanarBlend() {
  vec3 n = normalize(vertNormal);
  return n * n;
}

/* Smooth power-weighted triplanar blend weights (exponent 4) that eliminate
   hard 45-degree plane switches while keeping projection transitions tight. */
vec3 triplanarWeights() {
  vec3 w = abs(normalize(vertNormal));
  w = w * w;
  w = w * w;
  return w / max(w.x + w.y + w.z, 1e-5);
}

/* Screen-space surface-gradient bump mapping (Mikkelsen 2010) from a blended
   scalar height field. Requires zero extra texture fetches and normalizes
   position derivatives by pixel footprint so micro-relief stays scale-invariant
   across Meridian's 10 km game units. */
vec3 perturbNormalFromHeight(vec3 N, vec3 worldPos, float height, float strength) {
  vec3 dPosX = dFdx(worldPos);
  vec3 dPosY = dFdy(worldPos);
  float dHx = dFdx(height);
  float dHy = dFdy(height);
  float posScale = max(length(dPosX), length(dPosY));
  if (posScale < 1e-12) {
    return N;
  }
  vec3 dpX = dPosX / posScale;
  vec3 dpY = dPosY / posScale;
  vec3 r1 = cross(dpY, N);
  vec3 r2 = cross(N, dpX);
  float det = dot(dpX, r1);
  float absDet = abs(det);
  if (absDet < 1e-6) {
    return N;
  }
  vec3 surfGrad = sign(det) * (dHx * r1 + dHy * r2);
  vec3 gradUnit = surfGrad / sqrt(absDet);
  float gradLen = length(gradUnit);
  if (gradLen > 1.5) {
    gradUnit *= 1.5 / gradLen;
  }
  float grazingFade = smoothstep(0.02, 0.15, absDet);
  return normalize(N - (strength * grazingFade) * gradUnit);
}

/* Projection coordinates along the dominant axis of the (squared) normal. */
vec2 triplanarCoords(vec3 pos) {
  vec3 blend = triplanarBlend();
  float maxBlend = max(blend.x, max(blend.y, blend.z));
  vec3 mask = vec3(step(maxBlend, blend.x),
                   step(maxBlend, blend.y),
                   step(maxBlend, blend.z));
  // vec3 ddx = dFdx(pos);
  // vec3 ddy = dFdy(pos);
  // vec2 dx = mask.x * ddx.yz + mask.y * ddx.xz + mask.z * ddx.xy;
  // vec2 dy = mask.x * ddy.yz + mask.y * ddy.xz + mask.z * ddy.xy;
  // float lod = max(0.0, 9.0 + 0.5 * log2(max(dot(dx, dx), dot(dy, dy))));
  return mask.x * pos.yz + mask.y * pos.xz + mask.z * pos.xy;
}

/* Blend three raw (unexpanded, 0..1) normal-map samples taken along the
   x (pos.yz), y (pos.zx) and z (pos.xy) projections. */
vec3 triplanarBumpmap(vec3 sx, vec3 sy, vec3 sz) {
  vec3 blend = triplanarBlend();
  vec3 tx = 2.0 * sx - 1.0;
  vec3 ty = 2.0 * sy - 1.0;
  vec3 tz = 2.0 * sz - 1.0;
  return blend.x * tx + blend.y * ty + blend.z * tz;
}

#endif
