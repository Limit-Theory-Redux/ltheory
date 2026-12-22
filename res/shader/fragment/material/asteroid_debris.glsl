#include fragment
#include deferred
#include gamma
#include math

// The small rocks round the camera in an asteroid field (vertex/wvp_asteroid_debris) and in a rubble
// pocket (vertex/wvp_asteroid_rubble): the field's variant surface (include/asteroid_surface)
// without the ore, its stones sized by the metre, tinted per rock.
#define AS_NO_ORE
#group 1
uniform sampler3D texNoise;   // GroundNoise

#include asteroid_surface

in float vertScale;
in float vertJitter;
in vec3 vertView;
in vec4 vSurfA;
in vec4 vSurfB;
in vec4 vSurfC;
in vec4 vSurfD;
in vec4 vSurfE;

void main() {
  vec3 N = normalize(normal);
  // 1 while the rock's fine detail spans pixels, 0 once it is a few pixels across
  float near = 1.0 - smoothstep(0.006, 0.03, length(fwidth(vertPos.xyz)));

  // The coarse meshes' baked occlusion is coarse too: only part of it, so a
  // small rock's faces keep their light
  float ao = mix(1.0, uv.x, 0.55);

  // Each rock its own tint and its own stretch of the variant's pattern
  vec4 sA = vSurfA;
  sA.y += 37.0 * (vertJitter + 1.0);
  sA.w = 0.0;
  vec4 sB = vSurfB;
  sB.rgb *= 1.0 + 0.16 * vertJitter * vec3(1.0, 0.8, 0.6);
  sB.w *= 1.0 + 0.12 * vertJitter;

  // Crisp facets: the face's own normal blended in (most where the rock is a
  // few pixels, where the smooth normals of a coarse mesh read as a soft blob),
  // so each rock has a lit side, hard edges and a dark back
  vec3 dpx = dFdx(pos), dpy = dFdy(pos);
  vec3 F = normalize(cross(dpx, dpy));
  if (dot(F, N) < 0.0) F = -F;
  N = normalize(mix(N, F, mix(0.6, 0.3, near)));

  vec3 px = dFdx(vertPos), py = dFdy(vertPos);
  vec3 n = normalize(vertNormal);
  float metres = vertScale * vSurfD.w;
  vec3 view = normalize(vertView);
  float away = length(eye - pos) / vertScale;
  AsSurface s = asteroidSurface(vertPos, n, px, py, view, away, metres, ao, sA, sB, vSurfC, vSurfD, vSurfE,
                                asStoneCell(metres), 3);
  // About one rock in ten is a fresh chip: brighter, less dusty rock or ice that
  // catches the light among the dark ones
  float chip = step(0.9, fract(vertJitter * 53.17 + 0.31));
  s.albedo *= ao * mix(1.0, 2.2, chip);
  s.rough = mix(s.rough, 0.7, chip);

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(s.albedo);
  setAlpha(1.0);
  setDepth();
  setNormal(asToWorld(N, n, s.n, px, py, dpx, dpy));
  setRoughness(s.rough);
  setMaterial(s.material);
}
