#include fragment
#include math
#include color

#group 2
layout(std140) uniform Params {
    vec2 size;
    float threshold;  // the brightness bloom starts from (Config.render.postFx.bloom)
    float knee;       // eased in over this much below it
};
#group 3
uniform sampler2D src;

vec3 safeSample(vec2 p) {
  vec3 s = texture(src, p).xyz;
  // Strip NaN/Inf and cap extreme HDR values so one bad pixel cannot poison the
  // separable blur passes into screen-height vertical/horizontal dropout bands.
  if (isnan(s.x) || isinf(s.x)) s.x = 0.0;
  if (isnan(s.y) || isinf(s.y)) s.y = 0.0;
  if (isnan(s.z) || isinf(s.z)) s.z = 0.0;
  return clamp(s, vec3(0.0), vec3(64.0));
}

/* A tap weighted down by its own brightness (Karis average): a pixel far
   brighter than its neighbours (a star's sprite, a glint on a planet's
   limb) counts little more than a merely bright one. With a plain average,
   such a point lighting a pixel one frame and missing it the next, as the
   camera moved, swung the whole glow it spreads: the bright areas
   flickered. Broad bright areas bloom as before. */
vec4 karis(vec2 p) {
  vec3 s = safeSample(p);
  float w = 1.0 / (1.0 + lum(s));
  return vec4(s * w, w);
}

void main() {
  vec2 d = 1.0 / size;
  vec4 k = karis(uv + vec2(-d.x, -d.y)) +
           karis(uv + vec2( d.x, -d.y)) +
           karis(uv + vec2(-d.x,  d.y)) +
           karis(uv + vec2( d.x,  d.y));
  vec3 c = k.xyz / max(k.w, 1e-6);
  // Soft threshold: only what is brighter than `threshold` blooms (eased in
  // over `knee` below it), so broad mid-bright areas (a nebula, the lit face
  // of a planet) stay crisp and only hot things glow
  float l = lum(c);
  float soft = clamp(l - threshold + knee, 0.0, 2.0 * knee);
  soft = soft * soft / (4.0 * knee + 1e-5);
  c *= max(soft, l - threshold) / max(l, 1e-5);
  float a = lum(c);
  // c *= (1.0 - exp(-lum(c))) / lum(c);
  outColor = vec4(c, a);
}
