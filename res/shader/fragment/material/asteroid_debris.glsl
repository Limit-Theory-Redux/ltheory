#include fragment
#include deferred
#include gamma
#include color
#include math
#include asteroid_surface

// The small rocks round the camera in an asteroid field (vertex/wvp_asteroid_debris):
// the field's variant surface (include/asteroid_surface) without the ore, the rock
// texture laid on in the rock's own units (a pebble shows as much grain as a
// boulder, not a stretch of a texture sized for kilometres), tinted per rock.
#group 1
uniform sampler2D texDiffuse;

in float vertScale;
in float vertJitter;
in vec4 vSurfA;
in vec4 vSurfB;
in vec4 vSurfC;

void main() {
  vec3 N = normalize(normal);
  // 1 while the rock's fine detail spans pixels, 0 once it is a few pixels across
  float near = 1.0 - smoothstep(0.006, 0.03, length(fwidth(vertPos.xyz)));

  // Blended triplanar at two frequencies of the rock's own units
  vec3 tw = asTriWeights(vertNormal);
  vec3 sp = vertPos.xyz + vec3(17.0 * vertJitter, 5.0 * vertJitter, -9.0 * vertJitter);
  vec3 pLo = 0.9 * sp;
  vec3 pHi = 3.1 * sp;
  vec3 gx = dFdx(sp), gy = dFdy(sp);
  vec3 lx = gx * 0.9, ly = gy * 0.9, hx = gx * 3.1, hy = gy * 3.1;
  vec4 texLo = textureGrad(texDiffuse, pLo.yz, lx.yz, ly.yz) * tw.x
             + textureGrad(texDiffuse, pLo.zx, lx.zx, ly.zx) * tw.y
             + textureGrad(texDiffuse, pLo.xy, lx.xy, ly.xy) * tw.z;
  vec4 texHi = textureGrad(texDiffuse, pHi.yz, hx.yz, hy.yz) * tw.x
             + textureGrad(texDiffuse, pHi.zx, hx.zx, hy.zx) * tw.y
             + textureGrad(texDiffuse, pHi.xy, hx.xy, hy.xy) * tw.z;
  vec4 fdmColor = mix(texLo, texHi, 0.45 * near);
  float texAvg = lum(linear(textureLod(texDiffuse, vec2(0.5), 16.0).xyz));
  float detail = clamp(lum(linear(fdmColor.xyz)) / max(texAvg, 1e-3), 0.0, 2.5);
  float ao = uv.x;

  // Each rock its own tint and its own stretch of the variant's pattern
  vec4 sA = vSurfA;
  sA.y += 37.0 * vertJitter;
  sA.w = 0.0;
  vec4 sB = vSurfB;
  sB.rgb *= 1.0 + 0.16 * vertJitter * vec3(1.0, 0.8, 0.6);
  sB.w *= 1.0 + 0.12 * vertJitter;

  float relief = 0.0;
  if (near > 0.0) relief = vertScale * near * asRelief(vertPos.xyz + sA.y);
  N = asBump(N, pos, relief); // derivatives in uniform control flow

  vec3 albedo;
  float rough, mat;
  asteroidSurface(vertPos.xyz, detail, ao, sA, sB, vSurfC, albedo, rough, mat);
  albedo *= ao;

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(albedo);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(rough);
  setMaterial(mat);
}
