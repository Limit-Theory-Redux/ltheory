#include fragment
#include math

in vec3 worldDir;

#group 3
uniform sampler2D texDepth;
uniform sampler3D fogNoise;  // gen/fog_noise: r smooth, g ridged, b billows, a a second smooth one
uniform samplerCube texFar;  // the other system's sky
uniform sampler2D texRays;   // light/wormhole_rays

#include wormhole_rays
#include wormhole_veil

/* -- The gas round a natural wormhole (`NaturalWormholeSystem`) --------------------
   Marched at a share of the screen's resolution, up to what stands in it and to the ball itself;
   light/wormhole_ball puts it over the picture. rgb its light, a what it leaves of what lies behind it. */

void main() {
  vec3 V = normalize(worldDir), C = nwMiddle;
  vec3 z = drawUser[1].xyz, x = drawUser[2].xyz, y = cross(z, x);
  float scene = texture(texDepth, uv).x;
  if (scene <= 0.0) scene = farPlane;
  vec3 o = -vec3(dot(C, x), dot(C, y), dot(C, z)) / nwRadius;
  vec3 d = vec3(dot(V, x), dot(V, y), dot(V, z));
  float jitter = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
  float end = scene / nwRadius;
  // The ball hides what lies behind it.
  if (nwSize > 0.0 && ballMiss(V) < 1.0) {
    float along = -dot(o, d);
    end = min(end, along - sqrt(max(nwSize * nwSize - dot(o, o) + along * along, 0.0)));
  }
  outColor = marchVeil(o, d, mat3(x, y, z), end, jitter);
}
