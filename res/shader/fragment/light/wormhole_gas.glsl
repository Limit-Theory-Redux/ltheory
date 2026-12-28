#include fragment
#include math

in vec3 worldDir;

#group 3
uniform sampler2D texDepth;
uniform sampler3D fogNoise; // gen/fog_noise: r smooth, g ridged, b billows, a a second smooth one

#include wormhole_gas

/* -- The gas round a wormhole a ship holds open (`OwnWormholeSystem`) --------------
   Marched at a share of the screen's resolution, up to what stands before or in it; light/wormhole_opening puts it
   over the picture. rgb its light, a what it leaves of what lies behind it.

   The normal matrix's first value: how many times farther off than the opening its tunnel is drawn. */

void main() {
  vec3 V = normalize(worldDir), C = drawUser[0].xyz;
  float R = drawUser[0].w;
  vec3 z = drawUser[1].xyz, x = drawUser[2].xyz, y = cross(z, x);
  float scene = texture(texDepth, uv).x;
  if (scene <= 0.0) scene = farPlane;
  vec3 o = -vec3(dot(C, x), dot(C, y), dot(C, z)) / R;
  vec3 d = vec3(dot(V, x), dot(V, y), dot(V, z));
  float jitter = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
  float end = scene / R;
  // Toward the opening's edge the gas behind its plane shows too, as it does just outside: the tunnel's rags let it.
  // It does so round a ship inside, which is seen through the hole they leave.
  float t = -o.z / (abs(d.z) > 1e-4 ? d.z : 1e-4), deep = max(mWorldIT[0].x, 1.0);
  float rho = length((o + d * t).xy) / max(whOpen, 1e-3);
  bool isMouth = abs(end / (t * deep) - 1.0) < 0.004;
  bool isIn = deep > 1.0 && rho < 1.04 && end > t * 1.002 && end < t * deep;
  if (t > 0.0 && (isMouth || isIn)) end = t + 1.5 * smoothstep(0.35, 0.95, rho);
  outColor = marchGas(o, d, end, jitter);
}
