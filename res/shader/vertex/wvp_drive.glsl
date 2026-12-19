// Only the ship's trim and lamp batches use this projection. Draw data
// is per ship, even when two hulls share their mesh and materials.
#include vertex_scene

out vec3 objPos;

void main() {
  VS_BEGIN
  vec4 drive = drawUser[0]; // aperture, retained heat, thrust, ship phase
  if (uv.y >= 8.0) {
    // Frame:drive encodes the outward hinge direction in 96 angular
    // steps and the distance along the petal in local mesh units.
    float azimuth = (floor(uv.y) - 8.0) * (6.28318530718 / 96.0);
    vec2 outward = vec2(cos(azimuth), sin(azimuth));
    float arm = fract(uv.y);
    float turn = drive.x * 0.62;
    float rake = -0.28;
    vertPos.xy += outward * arm * (sin(turn + rake) - sin(rake));
    vertPos.z += arm * (cos(turn + rake) - cos(rake));
    // Rotate the face normals about the same tangential hinge.
    float radial = dot(vertNormal.xy, outward);
    float cs = cos(turn), sn = sin(turn);
    vertNormal.xy += outward * (radial * (cs - 1.0) + vertNormal.z * sn);
    vertNormal.z = vertNormal.z * cs - radial * sn;
    uv.y = 2.75;
  } else if (uv.y >= 6.0) {
    // Optical flutter in the recessed hot slots. The displacement is a
    // fraction of nozzle radius, independent of camera or pixel motion.
    // Frame:drive stores the radius at a quarter scale (6..7.9), which
    // keeps the slots of a large nozzle out of the petals' range above.
    float radius = (uv.y - 6.0) * 4.0;
    vec2 p = vertPos.xy / max(radius, 0.0001);
    float phase = shaderTime * 3.8 + drive.w + vertPos.z * 8.0;
    float wave = sin(dot(p, vec2(5.0, 3.0)) + phase);
    float eddy = sin(p.y * 7.0 - phase * 1.43 + wave);
    vertPos.xy += radius * (0.011 + 0.005 * drive.y) * vec2(eddy, wave);
    uv.x = 1.0 + 0.066 * wave + 0.041 * eddy;
  } else if (uv.y >= 4.0) {
    // Only the interior lining catches light from the throat.
    float axial = uv.y - 4.0;
    float ripple = sin(vertPos.x * 42.0 + vertPos.y * 73.0 + shaderTime * 4.7 + drive.w);
    uv.x *= 1.0 + axial * (0.08 * ripple + drive.y * 2.6);
  }
  normal = normalize((mWorldIT * vec4(vertNormal, 0.0)).xyz);
  objPos = vertPos;
  vec4 wp = mWorld * vec4(vertPos, 1.0);
  pos = wp.xyz;
  gl_Position = mProj * (mView * wp);
  VS_END
}
