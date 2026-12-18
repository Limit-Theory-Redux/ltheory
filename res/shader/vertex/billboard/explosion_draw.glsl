// Draw-block billboard of the volumetric explosion (paired with
// effect/explosion_volume_draw.glsl): the same slots as quadpos_draw.glsl -
// the camera-relative centre is drawUser[1].xyz, the size drawUser[1].w and
// the camera's up vector drawUser[2].xyz.
//
// The quad stands at the front of the fireball's bounding sphere, facing the
// eye, and just covers the sphere's outline, so the raymarch always has a
// fragment for every ray that crosses the sphere. Placing it at the centre,
// as it was, failed up close: with the eye near or inside the sphere the
// quad's corners went behind the eye, the logarithmic depth folds those
// (it takes |w|), and the triangles smeared across the screen in long
// bands. Inside the sphere it is a screen-filling quad just ahead of the eye.
#include vertex_scene
#include math

#define origin (drawUser[1].xyz)
#define size (drawUser[1].w)
#define up (drawUser[2].xyz)

const float BOUND = 2.25; // the fragment stage's bounding sphere, in sizes

void main() {
  VS_BEGIN
  float Rb = size * BOUND;
  vec3 toC = origin - eye;
  float D = length(toC);
  vec3 dir;
  float dNear, ext;
  if (D > Rb * 1.02) {
    dir = toC / D;
    dNear = D - Rb;
    // The sphere's outline seen from the eye, at the quad's distance
    ext = dNear * Rb / sqrt(D * D - Rb * Rb) * 1.04;
  } else {
    // Inside: fill the view just ahead of the eye along its forward axis
    dir = -vec3(mView[0][2], mView[1][2], mView[2][2]);
    dNear = max(Rb * 0.01, 1e-6);
    ext = dNear * 8.0;
  }
  vec3 right = cross(dir, up);
  float rl = length(right);
  right = rl > 1e-4 ? right / rl
                    : normalize(cross(dir, abs(dir.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
  vec3 qup = cross(right, dir);
  vec3 wp = eye + dir * dNear + ext * (uv.x * right + uv.y * qup);
  pos = wp;
  gl_Position = mProj * (mView * vec4(wp, 1.0));
  VS_END
}
