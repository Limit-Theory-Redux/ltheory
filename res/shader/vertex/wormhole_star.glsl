// A star seen round or through a natural wormhole (paired with fragment/sky_star, as vertex/sky_star): the same
// quads, each where the bent light of its star comes from (include/wormhole_rays), as much brighter or dimmer as
// the bending spreads it over more or less of the sky. Every star shows twice, on either side of the middle;
// drawUser[6].z says which stars this draws:
//   0, 1  our own sky's round the ball: outside the ring, and mirrored inside it (vertex/sky_star leaves out those
//         that show here)
//   2, 3  the other sky's in the ball: the near image, and the mirrored one toward its edge
// drawScale.x is `SkyStarParams`' brightness.
#include common
#include view_block
#include vertex_base
#include math

#group 3
uniform samplerCube through; // how much light comes through that sky's gas from behind it
uniform sampler2D texRays;   // light/wormhole_rays

#include wormhole_rays

out vec3 starLight;
out vec2 starAt;
out float starWidth;

const float WIDTH = 0.62;     // the least a spot can be without flickering as it crosses pixels
const float FAINTEST = 0.002; // light the quad may cut off

// How far a ray of the table's texel `i` has swept.
float sweptAt(int i, int row) {
  float v = texelFetch(texRays, ivec2(i, row), 0).x;
  if (row == 0) return v;
  float u = (float(i) + 0.5) / float(RAY_COUNT);
  return PI - asin(min((1.0 + (nwReach - 1.0) * u * u) / nwAway, 1.0)) + v;
}

void main() {
  VS_BEGIN
  normal = vertNormal;
  pos = vec3(0.0);
  starLight = vec3(0.0);
  starAt = vec2(0.0);
  starWidth = 1.0;
  gl_Position = vec4(0.0, 0.0, -2.0, 1.0);

  int which = int(drawUser[6].z + 0.5);
  int row = which < 2 ? 1 : 0;
  vec3 C = nwMiddle, star = normalize(vertPos);
  float away = length(C);
  vec3 toC = C / max(away, 1e-9);
  // The angle to the star as the ray's sweep counts it, and the side of the ball it shows on.
  float cosine = clamp(row == 1 ? -dot(star, toC) : dot(star, toC), -1.0, 1.0);
  vec3 e = row == 1 ? star + toC * cosine : toC * cosine - star;
  float sine = length(e);
  if (sine < 1e-6) return;
  e /= sine;
  float phi = atan(sine, cosine);
  if (which == 1 || which == 3) {
    phi = 2.0 * PI - phi;
    e = -e;
  }

  // The ray that sweeps so far: the table grows along row 0 and falls along row 1.
  float s = row == 0 ? 1.0 : -1.0;
  int lo = 0, hi = RAY_COUNT - 1;
  if (s * sweptAt(lo, row) > s * phi || s * sweptAt(hi, row) < s * phi) return;
  for (int k = 0; k < 9; ++k) {
    int m = (lo + hi) / 2;
    if (m == lo) break;
    if (s * sweptAt(m, row) < s * phi) lo = m; else hi = m;
  }
  float p0 = sweptAt(lo, row), p1 = sweptAt(hi, row);
  float f = clamp((phi - p0) / (abs(p1 - p0) > 1e-9 ? p1 - p0 : 1e-9), 0.0, 1.0);
  float u0 = (float(lo) + 0.5) / float(RAY_COUNT), u1 = (float(hi) + 0.5) / float(RAY_COUNT);
  float b0 = row == 0 ? 1.0 - (1.0 - u0) * (1.0 - u0) : 1.0 + (nwReach - 1.0) * u0 * u0;
  float b1 = row == 0 ? 1.0 - (1.0 - u1) * (1.0 - u1) : 1.0 + (nwReach - 1.0) * u1 * u1;
  float b = mix(b0, b1, f);
  // How much larger the bending makes its spot in the sky.
  float seen = min(b / nwAway, 1.0), cosSeen = sqrt(max(1.0 - seen * seen, 1e-4));
  float larger = abs((b1 - b0) / (nwAway * cosSeen) / (abs(p1 - p0) > 1e-9 ? p1 - p0 : 1e-9)) * seen / max(sine, 1e-3);

  vec3 n = b < 1.0 ? e * b - toC * sqrt(1.0 - b * b) : e;
  float surface = b < 1.0 ? away - nwRadius * nwSize * sqrt(1.0 - b * b) : away;
  seen = min(seen * (1.0 + ballWobble(n) * (1.0 - smoothstep(1.0, 0.6 * nwReach, b))), 1.0);
  vec3 d = toC * sqrt(max(1.0 - seen * seen, 0.0)) + e * seen;

  pos = d * (row == 1 ? farPlane : surface);
  vec4 at = mProj * (mView * vec4(d, 0.0));
  if (at.w <= 0.0) return;

  float scale = 0.5 * ubo_viewport.w * mProj[1][1];
  float lines = scale / 935.0;
  starWidth = WIDTH * max(1.0, sqrt(lines));
  // The other sky is pressed together: by all of that its stars would go out, so they lose only a part.
  float gain = row == 1 ? min(larger, 5.0) : drawUser[6].w * pow(min(larger, 1.0), 0.45);
  vec3 light = vertNormal * (gain * drawScale.x * lines * lines / (2.0 * PI * starWidth * starWidth));
  light *= drawUser[5].x * (row == 0 ? 1.0 - drawUser[5].z : 1.0);
  starLight = dot(vertPos, vertPos) > 2.0 ? light : light * textureLod(through, star, 0.0).rgb;

  float peak = max(starLight.r, max(starLight.g, starLight.b));
  if (peak <= FAINTEST) return;
  float reach = starWidth * min(1.0 + sqrt(2.0 * log(peak / FAINTEST)) + 1.5 * sqrt(peak), 14.0);
  starAt = vertex_uv * reach;
  at.xy += starAt * (2.0 / ubo_viewport.zw) * at.w;
  if (row == 1) {
    gl_Position = sceneBackdrop(at);
  } else {
    // Its depth is the ball's.
    at *= surface;
    gl_Position = sceneDepth(at);
  }
}
