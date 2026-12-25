/* -- Asteroid rubble (AsteroidRubbleSystem) -----------------------------------------
   The rocks round the player's ship in a rubble pocket, instanced from a data
   texture of 5 RGBA32F texels a rock (as wvp_instanced_asteroid's):
     0..2  its turn x its radius, columns; w: 0 its tint (-1..1)
     3     its centre relative to the draw's anchor (originRelEye), w its radius
     4     its spin axis and rate (rad/s; 0 for a rock a physics body moves)
   It shrinks away towards the rim of the sphere it is seen in (fadeSphere:
   centre relative to the eye, radius; fadeParams.x where the shrinking starts,
   as a share of the radius), and all of them with the ship's speed (fadeParams.y).
   Paired with material/asteroid_debris.
----------------------------------------------------------------------------- */

#include vertex

#group 2
layout(std140) uniform RubbleParams {
  vec4 originRelEye;  // xyz the anchor the rocks' centres are relative to
  vec4 spinClock;     // x seconds into the spin cycle
  vec4 fadeSphere;    // xyz its centre relative to the eye, w its radius
  vec4 fadeParams;    // x the share of the radius where the rocks start to shrink, y all of them (0..1: speed)
  vec4 surfA;         // the variant's surface (AsteroidProcMesh.writeSurface)
  vec4 surfB;
  vec4 surfC;
  vec4 surfD;
  vec4 surfE;
};
uniform sampler2D instanceDataTex;

layout(location = 10) in uint instanceIndex;

out float vertScale;
flat out float vertJitter;
// From here to the eye, in the axes of the mesh (any length)
out vec3 vertView;
flat out vec4 vSurfA;
out vec4 vSurfB;
out vec4 vSurfC;
out vec4 vSurfD;
out vec4 vSurfE;

void main() {
  VS_BEGIN
  int t = int(instanceIndex) * 5;
  int W = textureSize(instanceDataTex, 0).x;
  ivec2 base = ivec2(t % W, t / W);
  vec4 c0 = texelFetch(instanceDataTex, base, 0);
  vec4 c1 = texelFetch(instanceDataTex, base + ivec2(1, 0), 0);
  vec4 c2 = texelFetch(instanceDataTex, base + ivec2(2, 0), 0);
  vec4 posScale = texelFetch(instanceDataTex, base + ivec2(3, 0), 0);
  vec4 spin = texelFetch(instanceDataTex, base + ivec2(4, 0), 0);

  vec3 centre = posScale.xyz + originRelEye.xyz;
  float d = length(centre - fadeSphere.xyz) / fadeSphere.w;
  float grow = (1.0 - smoothstep(fadeParams.x, 1.0, d)) * fadeParams.y;

  float ang = spin.w * spinClock.x;
  float cs = cos(ang), sn = sin(ang);
  vec3 k = spin.xyz;
  vec3 vp = vertex_position * cs + cross(k, vertex_position) * sn + k * dot(k, vertex_position) * (1.0 - cs);
  vec3 vn = vertex_normal * cs + cross(k, vertex_normal) * sn + k * dot(k, vertex_normal) * (1.0 - cs);
  mat3 rs = mat3(c0.xyz, c1.xyz, c2.xyz);

  vertScale = posScale.w * grow;
  vertJitter = c0.w;
  vSurfA = surfA;
  vSurfB = surfB;
  vSurfC = surfC;
  vSurfD = surfD;
  vSurfE = surfE;
  if (grow <= 0.0) {
    gl_Position = vec4(0.0, 0.0, -2.0, 1.0);
    pos = vec3(0.0);
    normal = vec3(0.0, 0.0, 1.0);
    vertView = normal;
    return;
  }
  normal = normalize(rs * vn);
  vec3 wp = rs * vp * grow + centre;
  pos = wp;
  // The way to the eye, turned back into the rock's axes
  vec3 e = transpose(rs) * (eye - wp);
  vertView = e * cs - cross(k, e) * sn + k * dot(k, e) * (1.0 - cs);
  gl_Position = mProj * (mView * vec4(wp, 1.0));
  VS_END
}
