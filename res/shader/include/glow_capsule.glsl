#ifndef include_glow_capsule
#define include_glow_capsule

/* -- The glow round a line segment, seen along a view ray -----------------------
   What shots and beams are drawn with: light spread round a segment in space,
   looked at from any side (down its length too, where a flat strip along it shows
   nothing). A billboard only has to cover it: the light is worked out per pixel
   from the ray, not from the billboard's uv.

   Usage: #include glow_capsule
     GlowRay g = glowRay(a, back, len, d);
       a     the segment's start against the eye, back its unit direction, len its
             length, d the pixel's unit ray from the eye
       g.along  how far along the segment the ray passes nearest, 0..len
       g.off    from the segment to the ray there (its length is the distance)
       g.start  from the segment's start to the ray (the head's own offset)
       g.past   how far beyond the segment's nearer end that place is on its line, 0 inside
       g.depth  how much more of the glow a ray along the segment runs through than
                one across it: 1 / sine of the angle between them, at most `most`
     glowLine(s, k, pixels)
       a line's core exp(-(s k)^2), `s` from its middle in its half widths, `pixels` a
       half width: never sharper than a pixel, where it would break up into dots, and
       dimmer for it
----------------------------------------------------------------------------- */

struct GlowRay {
  float along;
  vec3 off;
  vec3 start;
  float past;
  float depth;
};

GlowRay glowRay(vec3 a, vec3 back, float len, vec3 d, float most) {
  GlowRay g;
  float da = dot(a, d);
  g.start = d * da - a;
  float c = dot(d, back);
  float s2 = max(1.0 - c * c, 1e-5);
  // The nearest points of the ray and the segment's line; the ray only runs forward.
  float line = (c * da - dot(a, back)) / s2;
  float t = clamp(line, 0.0, len);
  vec3 p = a + back * t;
  g.along = t;
  g.past = abs(line - t);
  g.off = d * max(dot(p, d), 0.0) - p;
  g.depth = min(inversesqrt(s2), most);
  return g;
}

// A colour burnt toward white, as bright as before.
vec3 glowHot(vec3 c, float whiteness) {
  vec3 h = mix(c, vec3(1.0), whiteness);
  return h * (h / max((h.x + h.y + h.z) / 3.0, 1e-3));
}

float glowLine(float s, float k, float pixels) {
  float shown = min(k, max(pixels, 0.5));
  return exp(-(s * shown) * (s * shown)) * sqrt(shown / k);
}

#endif
