#include fragment
#include math
#include draw_block
#include space_fog

in vec3 worldDir;

#group 3
uniform sampler2D texDepth;  // linear depth, 0 where nothing is
uniform sampler3D fogNoise;  // r smooth, g ridged, b billows, a a second smooth one

/* -- What streams off a comet's core, from close by -----------------------------------
   Marched through the ball round the core, at a share of the resolution (light/drive_gas_apply puts it over the
   picture): the jets, which leave the side the star warms and which its light pushes back, the threads it combs
   the dust into behind the core, and the core's shadow through both. rgb its light, a what it leaves of what lies
   behind.

     drawUser[0]  xyz the core from the eye, w its radius
     drawUser[1]  xyz the way the tails go, away from the star, w how far out it is marched (core radii)
     drawUser[2]  xyz across them, w the jets' strength
     drawUser[3]  x the threads' strength, y the most steps, z the turn of the jets, w a seed
----------------------------------------------------------------------------- */

const int kJets = 9;
const vec3 kDust = vec3(1.0, 0.93, 0.83);

float phase(float mu, float g) { return (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * mu, 1.5); }

float n1(vec3 p) { return textureLod(fogNoise, p, 0.0).r; }

void main() {
  outColor = vec4(0.0, 0.0, 0.0, 1.0);
  vec3 V = normalize(worldDir), C = drawUser[0].xyz, a = drawUser[1].xyz, u = drawUser[2].xyz;
  vec3 v = normalize(cross(a, u));
  float Rn = drawUser[0].w, reach = drawUser[1].w * Rn, seed = drawUser[3].w, most = drawUser[3].y;
  float t0 = dot(C, V), chord = reach * reach - dot(C - V * t0, C - V * t0);
  if (chord <= 0.0) return;
  chord = sqrt(chord);
  float scene = texelFetch(texDepth, fogDepthPixel(uv, textureSize(texDepth, 0)), 0).x;
  if (scene <= 0.0) scene = 1e12;
  float t = max(t0 - chord, 0.0), end = min(t0 + chord, scene);
  if (t >= end) return;

  // The jets' ways: spread over the lit side, a few past its edge. x toward the star, yz round it.
  vec3 ways[kJets];
  vec2 looks[kJets];
  for (int k = 0; k < kJets; k++) {
    float fk = float(k), z = 1.0 - (fk + 0.5) / float(kJets) * 1.25, turn = fk * 2.39996 + drawUser[3].z;
    float open = 0.05 + 0.07 * fract(fk * 0.618 + seed);
    ways[k] = vec3(z, sqrt(max(1.0 - z * z, 0.0)) * vec2(cos(turn), sin(turn)));
    looks[k] = vec2(1.0 / (open * open), 0.5 + 0.8 * fract(fk * 0.377 + seed * 3.1 + 0.3));
  }

  vec3 light = ubo_starLight.xyz * kDust * (0.35 + 0.65 * phase(-dot(V, a), 0.45)), sum = vec3(0.0);
  float T = 1.0;
  float jitter = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
  float share = 6.5 / most;
  for (int i = 0; i < 260; i++) {
    if (float(i) >= most || t >= end || T < 0.02) break;
    // Steps as long as the place is far from the core, and short near the eye
    float dt = share * Rn * min(length(V * t - C) / Rn, 1.7 * t / Rn + 0.02) + 1e-6;
    float at = t + dt * (i == 0 ? jitter : 0.25 + 0.5 * jitter);
    t += dt;
    vec3 q = (V * at - C) / Rn;
    float r = max(length(q), 0.6);
    float along = dot(q, a), across = length(q - a * along);
    float ext = 0.0;
    if (drawUser[2].w > 0.0 && r < 60.0) {
      // Where what is here left the core: the light has pushed it back on its way out.
      vec3 went = q - a * 0.005 * r * r * smoothstep(1.0, 8.0, r);
      vec3 dir = went / max(length(went), 1e-3);
      float warm = -dot(dir, a), day = smoothstep(-0.25, 0.5, warm);
      // Jets wind round the core as it turns.
      float wind = 0.018 * r, cw = cos(wind), sw = sin(wind);
      vec2 round_ = vec2(dot(dir, u), dot(dir, v));
      vec3 from = vec3(warm, cw * round_.x + sw * round_.y, cw * round_.y - sw * round_.x);
      float jets = 0.0;
      for (int k = 0; k < kJets; k++) {
        jets += exp(-max(1.0 - dot(from, ways[k]), 0.0) * looks[k].x) * looks[k].y;
      }
      float comb = n1(dir * 1.6 + seed), hair = n1(dir * 4.3 + vec3(0.0, 0.0, 0.02 * r) + seed);
      float puffs = 0.6 + 0.8 * n1(vec3(0.05 * r) + dir * 0.9 - seed);
      float fans = (1.9 * jets * mix(0.35, 1.0, day) + 0.10 * day) * puffs
                 * (0.12 + 2.2 * pow2(smoothstep(0.28, 0.8, 0.5 * comb + 0.5 * hair)));
      ext += drawUser[2].w * fans / (r * r + 0.3 * r) * smoothstep(0.95, 1.6, r) * smoothstep(60.0, 35.0, r);
    }
    if (drawUser[3].x > 0.0) {
      vec3 g = vec3(along * 0.0022, dot(q, u) * 0.045, dot(q, v) * 0.045);
      g.yz += 0.10 * (textureLod(fogNoise, vec3(g.x * 0.5, g.yz * 0.133) + seed, 0.0).ra - 0.5);
      float d = 0.55 * n1(g + seed) + 0.30 * n1(g * vec3(2.3, 4.1, 4.1) - seed) + 0.15 * n1(g * vec3(9.0, 23.0, 23.0));
      d = pow2(smoothstep(0.40, 0.80, d));
      float body = exp(-pow2(across / (6.0 + 0.10 * max(along, 0.0)))) * smoothstep(-6.0, 6.0, along);
      ext += 0.02 * drawUser[3].x * d * body * smoothstep(1.0, 0.7, r / drawUser[1].w);
    }
    if (ext > 0.0) {
      float shadow = along > 0.0 ? smoothstep(0.72, 1.0 + 0.004 * along, across) : 1.0;
      float held = 1.0 - exp(-ext * dt / Rn);
      sum += T * held * mix(0.04, 1.0, shadow);
      T *= 1.0 - held * 0.95;
    }
  }
  outColor = vec4(light * sum, T);
}
