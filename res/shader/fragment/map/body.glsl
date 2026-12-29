#include common
#include map_params

/* A body of the map's star system (`vertex/map/body`); `vQuad` is in body radii. A star: a white-hot
   disc, its corona and faint rays. A planet or moon: a hologram sphere, lit on the side towards the
   star, its rim bright, with latitude and longitude lines that turn with it once it is large enough
   to show them. A station: a turning diamond. A ship: a dart. A gate: a ring with its lights round it.
   An ore field: a scatter of rocks round a faint ring. A comet: a head and its tail.

   A star, planet or moon is found by the eye's ray through the pixel (`vNdc`): `q` is where the ray
   passes the sphere's centre closest, in radii across the view, so its outline (r = 1) is the one the
   rendered scene shows; `n` is the surface the ray meets. */

in vec2 vQuad;
flat in vec4 vColor;
flat in vec4 vKind;
flat in vec3 vLight;
flat in vec4 vBasis;
in vec2 vNdc;
flat in vec4 vSphere;

layout(location = 0) out vec4 outColor;

float band(float d, float width) {
  float w = fwidth(d) + 1e-5;
  return 1.0 - smoothstep(width, width + w * 1.5, abs(d));
}

void main() {
  vec2 q = vQuad;
  float kind = vKind.x;
  // A sphere: the ray from the eye, the point on it closest to the centre and the surface it meets.
  vec3 ray = vec3(0.0, 0.0, -1.0);
  vec3 n = vec3(0.0, 0.0, 1.0);
  if (kind < 2.5) {
    vec3 center = vSphere.xyz;
    float radius = vSphere.w;
    ray = normalize(vec3(vNdc.x / mapProj[0][0], vNdc.y / mapProj[1][1], -1.0));
    float along = dot(ray, center);
    vec3 off = ray * along - center;
    vec3 toward = normalize(center);
    // Any axis across the view does; the view's up is used unless the body lies along it.
    vec3 side0 = cross(vec3(0.0, 1.0, 0.0), -toward);
    vec3 across = dot(side0, side0) > 1e-12 ? normalize(side0) : vec3(1.0, 0.0, 0.0);
    vec3 up = cross(-toward, across);
    // Across the view, as long as the ray's miss: inside the outline (r < 1) is where the ray hits.
    vec2 side = vec2(dot(off, across), dot(off, up));
    q = side * (length(off) / max(length(side), 1e-20)) / radius;
    if (along <= 0.0) q = vec2(1e3);
    float inside = radius * radius - dot(off, off);
    if (inside > 0.0) n = (ray * (along - sqrt(inside)) - center) / radius;
  }
  float r = length(q);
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
      // How squarely the surface faces the eye (1 at the middle of the disc, 0 at its edge).
      float facing = clamp(dot(n, -ray), 0.0, 1.0);
      float lit = max(dot(n, L), 0.0);
      float rim = pow(1.0 - facing, 2.2);
      vec3 w = transpose(mat3(mapView)) * n;
      float lat = asin(clamp(w.y, -1.0, 1.0)) / 3.14159 * 12.0;
      float lon = (atan(w.z, w.x) / 6.2831853 + time * 0.01 + seed) * 24.0;
      float lines = max(band(fract(lat - 0.5) - 0.5, 0.035), band(fract(lon - 0.5) - 0.5, 0.035));
      lines *= smoothstep(18.0, 60.0, px) * (0.25 + 0.75 * facing);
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
  } else if (kind > 12.5) {
    // A comet: its head, and its tail away from the star.
    vec2 away = -vLight.xy;
    away = length(away) > 1e-3 ? normalize(away) : vec2(0.8, 0.6);
    vec2 p = q + away * 0.55;
    float along = dot(p, away), across = abs(dot(p, vec2(-away.y, away.x)));
    float wide = 0.2 + 0.34 * max(along, 0.0);
    float tail = (1.0 - smoothstep(0.35 * wide, wide, across)) * smoothstep(-0.1, 0.1, along)
               * (1.0 - smoothstep(0.2, 1.75, along));
    col = base * tail * 0.75 + mix(base, vec3(1.0), 0.5) * (1.0 - smoothstep(0.2, 0.32, length(p))) * 1.1
        + base * exp(-dot(p, p) * 3.0) * 0.25;
  } else if (kind > 11.5) {
    // A battle: two crossed swords, points up.
    float swords = 0.0;
    for (int i = 0; i < 2; i++) {
      vec2 p = vec2(i == 0 ? q.x : -q.x, -q.y);
      float along = (p.x + p.y) * 0.70711;
      float across = abs(p.x - p.y) * 0.70711;
      float blade = max(across - 0.1 * smoothstep(1.05, 0.75, along), max(along - 1.05, -along - 0.5));
      float guard = max(abs(along + 0.5) - 0.07, across - 0.3);
      float grip = max(across - 0.06, max(along + 0.5, -along - 0.9));
      swords = max(swords, 1.0 - smoothstep(-0.02, 0.06, min(blade, min(guard, grip))));
    }
    col = base * (swords * (1.0 + 0.25 * sin(time * 3.0)) + exp(-r * r * 1.4) * 0.2);
  } else if (kind > 10.5) {
    // Drifting cargo: a crate, its lid across it.
    vec2 p = abs(q);
    float box = max(p.x, p.y * 1.25) - 0.9;
    col = base * (band(box, 0.1) * 1.1 + band(q.y - 0.25, 0.07) * step(p.x, 0.9) * 0.7 + exp(-r * r * 1.4) * 0.25);
  } else if (kind > 9.5) {
    // A wreck: a ship's dart broken across, its halves apart.
    vec2 p = q * vec2(1.0, -1.0);
    float side = sign(p.x * 0.5 + p.y + 0.05);
    p -= vec2(0.16, 0.1) * side;
    float body = max(abs(p.x) * 1.7 + p.y * 0.6 - 0.9, -p.y - 0.75);
    float gap = 0.12 - abs(q.x * 0.5 - q.y + 0.05);
    col = base * (1.0 - smoothstep(-0.05, 0.08, max(body, gap))) * 0.95 + base * exp(-r * r * 1.2) * 0.12;
  } else if (kind > 8.5) {
    // A rock of a belt or ring from afar: an angular lump of flat faces, lit on its star's side, so that a
    // few pixels of it do not look like a star. (Up close it is its mesh: `map/rock`.)
    float turn = seed * 6.2831853;
    float outline = -1.0;
    vec2 face = vec2(0.0);
    for (int i = 0; i < 7; i++) {
      float a = turn + (float(i) + 0.55 * fract(seed * 13.7 + float(i) * 0.618)) * 0.8975979;
      vec2 dir = vec2(cos(a), sin(a));
      float d = dot(q, dir) / (0.68 + 0.3 * fract(seed * 7.3 + float(i) * 0.381966));
      if (d > outline) {
        outline = d;
        face = dir;
      }
    }
    // The faces round its edge slope away; one on top looks at the eye, a little turned.
    vec2 lean = vec2(cos(turn * 3.0), sin(turn * 3.0)) * 0.35;
    float top = 1.0 - smoothstep(0.46, 0.46 + 1.5 / max(px, 2.0), outline);
    vec3 normal = normalize(mix(vec3(face * 0.95, 0.5), vec3(lean, 1.0), top));
    float lit = 0.55 + 0.9 * max(dot(normal, normalize(vLight)), 0.0);
    float inside = 1.0 - smoothstep(1.0 - 1.2 / max(px, 2.0), 1.0, outline);
    col = base * inside * (lit + 0.3 * smoothstep(0.86, 0.97, outline));
  } else if (kind > 7.5) {
    // An ore field: five rocks of different sizes round its middle, in a faint ring.
    float rocks = 0.0;
    for (int i = 0; i < 5; i++) {
      float a = float(i) * 2.399 + seed * 6.28;
      float d = 0.35 + 0.45 * fract(float(i) * 0.618 + seed);
      vec2 c = vec2(cos(a), sin(a)) * d;
      float s = 0.16 + 0.1 * fract(float(i) * 0.37 + seed * 3.0);
      rocks = max(rocks, 1.0 - smoothstep(s * 0.7, s, length(q - c)));
    }
    col = base * (rocks * 1.1 + band(r - 1.0, 0.05) * 0.45 + exp(-r * r * 1.4) * 0.12);
  } else if (kind > 6.5) {
    // A footprint on the system's plane: a ring and a faint floor where a drop line lands.
    col = base * (band(r - 1.0, 0.06) * 0.35 + (1.0 - smoothstep(0.0, 1.0, r)) * 0.04);
  } else if (kind > 5.5) {
    // Gate: its ring, eight lights round it, and a faint clear way through.
    float a = atan(q.y, q.x) / 6.2831853 * 8.0 + 0.5;
    float lights = band(fract(a) - 0.5, 0.09) * band(r - 1.08, 0.1);
    col = base * (band(r - 0.8, 0.12) * 1.25 + lights * 0.9 + (1.0 - smoothstep(0.0, 0.7, r)) * 0.1);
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
    // A rock's gives way to the reticle as the rock grows large.
    if (kind > 8.5 && kind < 9.5) highlight *= 1.0 - smoothstep(12.0, 28.0, px);
    col += mix(base, vec3(1.0), 0.6) * band(r - ringR, 0.06) * highlight;
  }
  outColor = vec4(col * vColor.a, 0.0);
}
