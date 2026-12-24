/* -- What falls and blows round the eye on a planet (`PlanetWeather`) ------------------------------------
   Rain, snow or blown dust in a box round the eye, by the weather there (include/planet_weather): a shared mesh
   of quads, a drop each, its place in the box a hash moved along by the drop's fall and the eye's own way, so
   the drops stand still in the world as the eye moves through them.
   - Rain falls at about 7 m/s and shows as streaks as long as it moves, against the eye, while a frame's shutter
     is open; snow drifts down at about 1 m/s in flakes; near freezing both fall together; dust races along the ground.
   - More of them are drawn the harder it rains; none over the clouds.
   - Two boxes, half the drops in each: a third of the box's side round the eye, so they stand close where they
     are seen best, and the whole.
   - Each is kept two pixels wide at least, soft across, and pales instead.
   - Vertex: `vertex_position` x the drop's number (0..1), y a salt; `vertex_uv` the corner (-1..1).
   The group-2 DrawBlock is the planet's, with:
     drawUser[0]  y: the planet's radius (metres); z: world units a metre; w: metres of
                  height per unit of its surface map's
     drawUser[1]  xyz: the eye in the planet's frame (metres, wrapped to the box); w: the box's side (metres)
     drawUser[2]  xyz: the eye's velocity over the ground (metres a second, planet frame); w: the drops' time
     drawUser[3]  xyz: the eye in the planet's frame (radii); w: a pixel's angle
----------------------------------------------------------------------------- */

#include vertex_scene
#include math
#include noise
#include planet_height
#include planet_climate
#include scattering2
#include planet_material
#include planet_weather

const float kShutter = 0.04;   // seconds a drop's streak is drawn for

vec3 dropHash(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
  q += dot(q, q.yxz + 33.33);
  return fract((q.xxy + q.yzz) * q.zyx);
}

void main() {
  VS_BEGIN
  uv = vertex_uv;
  vertPos = vec3(0.0);
  vertNormal = vec3(0.0);
  normal = vec3(0.0);
  pos = vec3(0.0);
  gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
  float id = vertex_position.x;
  vec3 eyeP = drawUser[3].xyz;
  vec3 up = normalize(eyeP);
  float radiusM = drawUser[0].y, box = drawUser[1].w;
  float eyeAltM = (length(eyeP) - 1.0) * radiusM;
  float groundM = max((textureLod(surface, up, 0.0).x - 0.5) * drawUser[0].w, 0.0);
  mat3 toWorld = mat3(mWorldIT) / max(length(mWorldIT[0].xyz), 1e-30);
  float mu = dot(toWorld * up, starDir);
  Weather w = weatherAt(up, groundM, mu);
  bool falls = w.rain > 0.0;
  bool snow = falls && fract(id * 977.13 + 0.37 * vertex_position.y) < w.snow;
  // How many of them: rain's drops by its rate; the dust's by how thick it blows.
  float share = falls ? saturate(0.25 + w.rain / (snow ? 3.0 : 7.0)) : 0.5 * w.dust;
  share *= 1.0 - smoothstep(0.75, 1.0, eyeAltM / cloudBase(groundM));
  if (id < share) {
    vec3 h = dropHash(vec2(id * 4096.0, vertex_position.y));
    if (h.z < 0.5) box /= 3.0;
    h.z = fract(2.0 * h.z);
    vec3 h2 = dropHash(vec2(id * 4096.0 + 71.3, vertex_position.y));
    vec3 east = normalize(cross(vec3(0.0, 1.0, 0.0), up) + vec3(1e-6, 0.0, 0.0));
    vec3 north = cross(up, east);
    float t = drawUser[2].w;
    // Its fall and the wind's way with it.
    vec3 v;
    float across;   // metres
    if (snow) {
      v = -up * mix(0.7, 1.5, h2.x) + east * 1.2;
      across = mix(0.006, 0.018, h2.y * h2.y);
    } else if (falls) {
      v = -up * mix(5.0, 9.0, h2.x) + east * 1.6;
      across = 0.003;
    } else {
      v = east * mix(9.0, 16.0, h2.x) + up * 0.4 * (h2.y - 0.5);
      across = 0.003;
    }
    vec3 at = (fract(h + (v * t - drawUser[1].xyz) / box) - 0.5) * box;
    if (snow) at += (east * sin(t * 1.7 + 40.0 * h.x) + north * cos(t * 1.3 + 40.0 * h.y)) * 0.25;
    vec3 seen = v - drawUser[2].xyz;
    float speed = length(seen);
    vec3 way = seen / max(speed, 1e-3);
    float streak = clamp(speed * kShutter, across, 2.5);
    float distM = max(length(at), 0.05);
    vec3 toEye = at / distM;
    vec3 side = cross(way, toEye);
    side = length(side) > 1e-3 ? normalize(side) : north;
    // No thinner than two pixels, or its line breaks up: paler instead (its profile covers two thirds of it).
    float least = 2.0 * drawUser[3].w * distM;
    float width = max(across, least);
    float cover = min(1.5 * across / least, 1.0);
    vec3 local = at + way * (0.5 * vertex_uv.y * streak) + side * (0.5 * vertex_uv.x * width);
    pos = toWorld * (local * drawUser[0].z);
    // Lit by the sky all round it and a little by its star.
    vec3 beamT = sunThroughAir(toWorld * (eyeP * drawScale.x), starDir, drawScale.x, drawScale.x * atmoScale, sky,
                               haze, air);
    vec3 star = kExposure * (ubo_starLight.xyz / 1.5) * beamT;
    float over = cloudCover(cloudPlace(up), w.amount);
    vec3 skyHere = kExposure * (ubo_starLight.xyz / 1.5) * planetSkyShare(mu, beamT);
    vec3 light = cloudedSky(skyHere, star * max(mu, 0.0), over) + 0.25 * star * (1.0 - 0.9 * over);
    vertNormal = falls ? light * (snow ? 1.25 : 1.4) : light * (plants > 0.0 ? dryColor : colorHigh) * 1.6;
    // Paler near the box's sides, and right before the eye.
    float fade = (1.0 - smoothstep(0.35 * box, 0.5 * box, distM)) * smoothstep(0.4, 1.2, distM);
    float alpha = (snow ? 0.85 : falls ? 0.8 : 0.35) * cover * fade * smoothstep(0.0, 0.05, share);
    vertPos = vec3(alpha, snow ? 1.0 : 0.0, 0.0);
    gl_Position = mProj * (mView * vec4(pos, 1.0));
  }
  VS_END
}
