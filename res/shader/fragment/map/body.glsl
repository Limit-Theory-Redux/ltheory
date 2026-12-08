#include common
#include map_params

/* A body of the map's star system (`vertex/map/body`); `vQuad` is in body radii. A star: a white-hot
   disc, its corona and faint rays. A planet or moon: a hologram sphere, lit on the side towards the
   star, its rim bright, with latitude and longitude lines that turn with it once it is large enough
   to show them. A station: a turning diamond. A ship: a dart. */

in vec2 vQuad;
flat in vec4 vColor;
flat in vec4 vKind;
flat in vec3 vLight;
flat in vec4 vBasis;

layout(location = 0) out vec4 outColor;

float band(float d, float width) {
  float w = fwidth(d) + 1e-5;
  return 1.0 - smoothstep(width, width + w * 1.5, abs(d));
}

void main() {
  vec2 q = vQuad;
  float r = length(q);
  float kind = vKind.x;
  float px = vKind.y;
  float seed = vKind.z;
  float highlight = vKind.w;
  float time = vBasis.x;
  vec3 base = vColor.rgb;
  vec3 col = vec3(0.0);

  if (kind < 0.5) {
    // Star
    float disc = 1.0 - smoothstep(0.85, 1.0, r);
    float corona = exp(-max(r - 0.9, 0.0) * 1.6) * 0.75 + exp(-r * 0.6) * 0.18;
    float a = atan(q.y, q.x);
    float rays = pow(abs(cos(a * 2.0 + time * 0.05)), 40.0) + pow(abs(cos(a * 2.0 + 0.785)), 60.0) * 0.6;
    rays *= exp(-r * 0.9) * smoothstep(0.9, 1.3, r) * 0.6;
    col = mix(base, vec3(1.0), 0.45) * disc * 1.05 + base * (corona * 0.65 + rays * 0.7);
  } else if (kind < 2.5) {
    // Planet (1) or moon (2): a hologram sphere.
    vec3 L = normalize(vLight);
    if (r < 1.0) {
      vec3 n = vec3(q.x, q.y, sqrt(max(1.0 - r * r, 0.0)));
      float lit = max(dot(n, L), 0.0);
      float rim = pow(1.0 - n.z, 2.2);
      vec3 w = transpose(mat3(mapView)) * n;
      float lat = asin(clamp(w.y, -1.0, 1.0)) / 3.14159 * 12.0;
      float lon = (atan(w.z, w.x) / 6.2831853 + time * 0.01 + seed) * 24.0;
      float lines = max(band(fract(lat - 0.5) - 0.5, 0.035), band(fract(lon - 0.5) - 0.5, 0.035));
      lines *= smoothstep(18.0, 60.0, px) * (0.25 + 0.75 * n.z);
      float scan = 0.85 + 0.15 * sin((q.y * px) * 1.6 + time * 3.0);
      col = base * (0.1 + 0.95 * lit) * 0.75 * scan + base * rim * 1.1 + mix(base, vec3(1.0), 0.3) * lines * 0.35;
      // The edge, a crisp line at small sizes.
      col += base * band(r - 1.0, 0.04) * 0.9;
    } else {
      // The atmosphere's glow, brighter on the lit side.
      vec2 dir = q / max(r, 1e-4);
      float side = 0.45 + 0.55 * max(dot(dir, normalize(L.xy + 1e-5)), 0.0);
      col = base * exp(-(r - 1.0) * 7.0) * 0.55 * side;
      col += base * band(r - 1.0, 0.04) * 0.9;
    }
    // Small, it is a dot with a halo: the sphere would be a few pixels of noise.
    float small = 1.0 - smoothstep(4.0, 10.0, px);
    col = mix(col, base * ((1.0 - smoothstep(0.6, 1.0, r)) * 1.1 + exp(-r * r * 1.5) * 0.4), small);
  } else if (kind < 3.5) {
    // Station: a diamond turning slowly.
    float a = time * 0.4 + seed * 6.28;
    vec2 p = mat2(cos(a), -sin(a), sin(a), cos(a)) * q;
    float d = abs(p.x) + abs(p.y) - 1.0;
    col = base * (band(d, 0.09) * 1.2 + (1.0 - smoothstep(0.0, 0.35, r)) * 0.9 + exp(-r * r * 1.2) * 0.25);
  } else if (kind > 6.5) {
    // A footprint on the system's plane: a ring and a faint floor where a drop line lands.
    col = base * (band(r - 1.0, 0.06) * 0.35 + (1.0 - smoothstep(0.0, 1.0, r)) * 0.04);
  } else {
    // Ship: a dart, nose up.
    vec2 p = q * vec2(1.0, -1.0);
    float body = max(abs(p.x) * 1.7 + p.y * 0.6 - 0.9, -p.y - 0.75);
    float notch = 0.55 - (abs(p.x) * 1.2 - p.y);
    float d = max(body, -notch);
    col = base * ((1.0 - smoothstep(-0.05, 0.08, d)) * 1.1 + exp(-r * r * 0.9) * 0.3);
    if (kind > 4.5) {
      col += base * band(r - 2.1, 0.08) * (0.8 + 0.2 * sin(time * 4.0));
    }
  }
  // Selected or under the cursor: a ring round it.
  if (highlight > 0.0) {
    float ringR = kind < 0.5 ? 1.6 : (kind < 2.5 ? 1.35 : 2.2);
    col += mix(base, vec3(1.0), 0.6) * band(r - ringR, 0.06) * highlight;
  }
  outColor = vec4(col * vColor.a, 0.0);
}
