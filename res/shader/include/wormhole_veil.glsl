#ifndef include_wormhole_veil
#define include_wormhole_veil

/* -- The gas round a natural wormhole ----------------------------------------------
   Thin gas has leaked through its throat for ages. Worked in the ball's radii, z the axis it turns round.

   - calm: a faint old veil, a flat, wide spiral of smoke that turns slowly, lit by nothing but what comes through the
     throat: the light of the other system's sky on that side;
   - in trouble: the throat throws gas out. It leaves in torn plumes on all sides, glowing where it has just come
     through as gas does round a drive (include/drive_gas), and cools on its way out.

   Usage: #include wormhole_veil (after `texFar`, the other sky, and include/wormhole_rays with `fogNoise`)
     marchVeil(o, d, t1, jitter)  the light along the ray, and what it leaves of what lies behind it (a)
----------------------------------------------------------------------------- */

#include gamma
#include math
#include drive_gas

// How far the gas reaches.
const float kVeilReach = 4.2;

vec4 veilNoise(vec3 q, float foot) {
  return textureLod(fogNoise, q * 0.125, log2(max(foot * 16.0, 1.0)));
}

// The light of the other sky that comes out of the throat the way `n` (world axes): that of the far side.
vec3 throughLight(vec3 n) {
  float soft = log2(float(textureSize(texFar, 0).x)) - 1.5;
  return linear(textureLod(texFar, -n, soft).rgb) * (skyBrightness * drawUser[5].y);
}

// Its light (rgb) and density (a) at `p`; `n` the way there in the world's axes, `foot` a pixel's width.
vec4 veilAt(vec3 p, vec3 n, float foot) {
  float r = max(length(p), 1e-3), out_ = max(r - nwSize, 0.0);
  vec3 seed = nwSeed * vec3(0.37, 0.71, 0.53);

  // The old veil: a spiral, wound the more the nearer it is.
  float turn = 0.025 * nwSeconds - 1.5 * log(r);
  float cs = cos(turn), sn = sin(turn);
  vec3 q = vec3(p.x * cs - p.y * sn, p.x * sn + p.y * cs, p.z * 1.6);
  vec4 broad = veilNoise(q * 1.25 + seed, foot * 1.25);
  vec4 fine = veilNoise(q * 3.1 + (broad.xyw - 0.5) * 2.4 + seed.zxy, foot * 3.1);
  float smoke = 0.58 * broad.x + 0.42 * fine.z;
  float high = p.z / (0.16 + 0.17 * out_);
  float flat_ = exp(-high * high - 0.75 * out_) * smoothstep(0.02, 0.35, out_);
  float veil = 0.55 * flat_ * smoothstep(0.36, 0.72, smoke + 0.10 * flat_);

  // What is thrown out, streaming away from the throat.
  float torn = 0.0, heat = 0.25;
  if (nwTrouble > 0.0) {
    vec3 m = p / r;
    // It breaks out in a few places at a time, which wander.
    vec4 where = veilNoise(m * 1.15 + seed.yxz + 0.021 * nwSeconds, 0.0);
    float breach = smoothstep(0.60 - 0.13 * nwTrouble, 0.72 - 0.10 * nwTrouble, where.x + 0.35 * (where.w - 0.5));
    vec3 flow = vec3(0.3, 0.5, 0.8) * (1.5 * log(r) - 0.16 * nwSeconds);
    vec4 wide = veilNoise(m * 2.6 + flow + seed.yzx, foot * 2.6);
    vec4 thin = veilNoise(m * 7.0 + flow * 2.1 + (wide.xyw - 0.5) * 2.6, foot * 7.0);
    float plume = 0.55 * wide.x + 0.45 * thin.y;
    float near = exp(-out_ / (0.30 + 0.60 * nwTrouble));
    torn = near * breach * (0.35 + 0.65 * nwTrouble) * smoothstep(0.40, 0.66, plume) * smoothstep(-0.02, 0.10, out_);
    heat = clamp(0.14 + 0.80 * exp(-1.25 * out_) + 0.45 * (thin.y - 0.45) + 0.25 * nwSurge, 0.0, 1.0);
  }
  float dens = veil + 1.4 * torn;
  // Out before the end of what is marched.
  dens *= nwGas * (1.0 - smoothstep(0.7, 1.0, r / kVeilReach));
  if (dens < 1e-4) return vec4(0.0);

  // The throat's light falls off as its disc does; the gas scatters it.
  vec3 lit = throughLight(n) * (9.0 * nwSize * nwSize / (1.0 + r * r)) * (0.5 + fine.z);
  float kind = driveKind(nwKind, broad.w);
  float hot = clamp(1.4 * torn / max(dens, 1e-4), 0.0, 1.0);
  vec3 own = driveGas(heat, kind) * (0.35 + 1.3 * heat * heat) * (0.3 + 1.4 * fine.y * fine.y);
  vec3 c = lit * mix(1.0, 0.35, hot) + own * mix(0.05, 2.4 + 2.4 * nwSurge, hot);
  return vec4(c, dens);
}

vec4 marchVeil(vec3 o, vec3 d, mat3 axes, float t1, float jitter) {
  float along = -dot(o, d), miss2 = dot(o, o) - along * along;
  float h = kVeilReach * kVeilReach - miss2;
  if (h <= 0.0) return vec4(0.0, 0.0, 0.0, 1.0);
  h = sqrt(h);
  float t = max(along - h, 0.0), end = min(along + h, t1);
  int steps = int(drawUser[4].z);
  vec3 light = vec3(0.0);
  float left = 1.0;
  if (end <= t) return vec4(0.0, 0.0, 0.0, 1.0);
  // Finer the nearer the middle: even steps of the angle seen from there.
  float miss = sqrt(max(miss2, 0.36));
  float a0 = atan((t - along) / miss), a1 = atan((end - along) / miss);
  float da = (a1 - a0) / float(steps), was = t;
  for (int i = 0; i < 64; ++i) {
    if (i >= steps || left < 0.02) break;
    float next = along + miss * tan(a0 + da * float(i + 1));
    float at = mix(was, next, jitter), dt = next - was;
    was = next;
    vec3 p = o + d * at;
    vec4 g = veilAt(p, normalize(axes * p), nwPixel * at);
    if (g.a <= 0.0) continue;
    float a = (1.0 - exp(-g.a * 1.5 * dt)) * smoothstep(0.0, 0.4, at);
    light += left * a * g.rgb;
    left *= 1.0 - 0.6 * a;
  }
  return vec4(light, left);
}

#endif
