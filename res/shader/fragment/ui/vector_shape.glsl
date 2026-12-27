#include common
#include math

/* A filled shape of lines and circular arcs with its stroke (`UI/VectorLogo`, over
   `vertex/fullscreen_ndc` with a scissor round the shape): the exact distance to its outline at each
   pixel, so it is sharp at any size. Inside is where a ray crosses the outline an odd number of times;
   an arc counts as its chord, and the piece between the chord and the arc turns inside to outside.

   What is drawn can be cut short (`shapeCut`), so that a shape comes into the picture bit by bit; with
   no cut it is the shape alone. */

const int CUT_WIPE = 1;
const int CUT_ORBIT = 2;

#group 2
layout(std140) uniform Params {
  vec4 shapeView;    // xy: the window's size in pixels; z: the shape's units a pixel; w: opacity
  vec4 shapePlace;   // xy: the pixel of the shape's origin; z: the stroke's width; w: 1 when it lies under the fill
  vec4 shapeCut;     // x: a CUT_ kind (0: none); y: the number of edges
                     // wipe: z how far along `shapeWay.xy` it shows
                     // orbit: z the angle the orbit is drawn to, w how long its tapering tip is (radians)
  vec4 shapeWay;     // wipe: xy the direction; orbit: xy its centre, z its radius, w half its width
  vec4 shapeBody[2]; // orbit: the bodies on it: xy centre, z radius, w how much of it shows (0..1)
  vec4 shapeEnds[64]; // an edge from xy to zw
  vec4 shapeArcs[64]; // an arc's centre xy, radius z (0: a line), w the cosine of half its angle
};

in vec2 uv;

layout(location = 0) out vec4 outColor;

/* The signed distance to the outline, less than 0 inside. */
float outline(vec2 p) {
  float nearest = 1e12;
  bool inside = false;
  int count = int(shapeCut.y);
  for (int i = 0; i < count; ++i) {
    vec2 a = shapeEnds[i].xy;
    vec2 b = shapeEnds[i].zw;
    vec4 arc = shapeArcs[i];
    if ((a.y > p.y) != (b.y > p.y) && p.x < a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x)) {
      inside = !inside;
    }
    float d2;
    if (arc.z > 0.0) {
      vec2 q = p - arc.xy;
      vec2 middle = normalize(a + b - 2.0 * arc.xy);
      float l = length(q);
      float along = dot(q, middle);
      if (l < arc.z && along > arc.z * arc.w) {
        inside = !inside;
      }
      if (along > l * arc.w) {
        d2 = (l - arc.z) * (l - arc.z);
      } else {
        d2 = min(dot(p - a, p - a), dot(p - b, p - b));
      }
    } else {
      vec2 e = b - a;
      vec2 q = p - a - e * clamp(dot(p - a, e) / dot(e, e), 0.0, 1.0);
      d2 = dot(q, q);
    }
    nearest = min(nearest, d2);
  }
  float d = sqrt(nearest);
  return inside ? -d : d;
}

/* The part of a body that shows, as a distance: light spreads over it from the side that faces the
   orbit's middle, its edge bent as a planet's day is. */
float bodyShown(vec2 p, vec4 body) {
  if (body.w <= 0.0) {
    return 1e6;
  }
  vec2 q = (p - body.xy) / body.z;
  float disc = (length(q) - 1.0) * body.z;
  if (body.w >= 1.0) {
    return disc;
  }
  vec2 light = normalize(shapeWay.xy - body.xy);
  float across = dot(q, vec2(-light.y, light.x));
  float edge = (1.0 - 2.0 * body.w) * sqrt(max(0.0, 1.0 - across * across));
  return max(disc, (edge - dot(q, light)) * body.z);
}

/* The orbit leaves a body's place free until all of the body shows. */
float clearOf(vec2 p, vec4 body) {
  return body.w >= 1.0 ? -1e6 : body.z - length(p - body.xy);
}

/* The orbit drawn clockwise from its first body as far as `shapeCut.z`, its tip thinning to a point,
   with the bodies on it. */
float orbitShown(vec2 p) {
  vec2 q = p - shapeWay.xy;
  vec2 from = shapeBody[0].xy - shapeWay.xy;
  float angle = mod(atan(q.y, q.x) - atan(from.y, from.x), 2.0 * PI);
  float behind = shapeCut.z - angle;
  float off = length(q) - shapeWay.z;
  float d;
  if (behind < 0.0) {
    d = length(vec2(behind * shapeWay.z, off));
  } else {
    // It widens ever slower to a hair over the shape's own width, whose edge then shows, without a kink.
    float t = clamp(behind / shapeCut.w, 0.0, 1.0);
    d = abs(off) - 1.01 * shapeWay.w * t * (2.0 - t);
  }
  d = max(d, max(clearOf(p, shapeBody[0]), clearOf(p, shapeBody[1])));
  return min(d, min(bodyShown(p, shapeBody[0]), bodyShown(p, shapeBody[1])));
}

void main() {
  vec2 pixel = vec2(uv.x, 1.0 - uv.y) * shapeView.xy;
  float unit = shapeView.z;
  vec2 p = (pixel - shapePlace.xy) * unit;

  float d = outline(p);
  int cut = int(shapeCut.x);
  if (cut == CUT_WIPE) {
    d = max(d, dot(p, shapeWay.xy) - shapeCut.z);
  } else if (cut == CUT_ORBIT) {
    d = max(d, orbitShown(p));
  }

  // White fill and black stroke, each covering a pixel by how far its edge is from the middle of it.
  float halfStroke = 0.5 * shapePlace.z;
  float fillEdge = shapePlace.w > 0.5 ? 0.0 : -halfStroke;
  float fill = clamp(0.5 - (d - fillEdge) / unit, 0.0, 1.0);
  float cover = clamp(0.5 - (d - halfStroke) / unit, 0.0, 1.0);
  if (cover <= 0.0) {
    discard;
  }
  outColor = vec4(vec3(fill / cover), cover * shapeView.w);
}
