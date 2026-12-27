// A ship in a settings picture (`Render/PicturePreview`): its hull lit by the picture's star and the sky round
// it, its windows and nozzles glowing, as the light the scene holds. Alpha says which ship it is. The dark one
// (3) is one flat shade: a mark to set the picture's dark end by. The bright one (4) is its plates in a few shades
// close to white, as screen values: a mark for the bright end.
#include fragment
#include gamma

in vec3 shipNormal;
flat in vec4 shipKind;
flat in vec4 shipPaint;
flat in vec4 shipAccent;
flat in vec4 shipStar;

// The light of the star, of lit windows and of a burning nozzle.
const vec3 starLightColour = vec3(2.6, 2.45, 2.2);
const vec3 windowLight = vec3(2.4, 1.7, 1.0);
const vec3 nozzleLight = vec3(3.2, 5.0, 7.0);

void main() {
  float kind = shipKind.x;
  if (kind > 2.5 && kind < 3.5) {
    outColor = vec4(vec3(shipKind.y), kind);
    return;
  }
  // The hull's tags and occlusion, as its own material reads them (material/shiphull).
  float tag = uv.y;
  bool fitted = tag > 8.5;
  float fit = fitted ? floor((tag - 9.0) * 20.0 + 0.5) : -1.0;
  if (fit > 9.5) fit -= 10.0;
  if (kind > 3.5) {
    // Eight-bit steps under white, a plate's tone to each.
    float under = fit == 2.0 ? 5.0 : fit == 1.0 ? 19.0 : fit == 3.0 ? 27.0 : 11.0;
    outColor = vec4(vec3((255.0 - under) / 255.0), kind);
    return;
  }
  vec3 albedo = shipPaint.rgb;
  if (fit == 1.0) albedo *= 0.5;
  else if (fit == 2.0) albedo *= 1.3;
  else if (fit == 3.0) albedo *= 0.2;
  else if (fit == 4.0) albedo *= 0.08;
  else if (fit == 5.0 || abs(tag - 4.0) < 0.5) albedo = shipAccent.rgb;
  float open = clamp(uv.x / 0.15, 0.0, 1.0);
  vec3 n = normalize(shipNormal);
  vec3 around = linear(textureLod(irMap, n, 6.0).xyz) * shipStar.w;
  vec3 c = albedo * open * (starLightColour * max(dot(n, shipStar.xyz), 0.0) + around + 0.015);
  if (fit > 5.5 && fit < 8.5) c = fit == 7.0 ? nozzleLight * 0.25 : windowLight;
  if (abs(tag - 5.0) < 0.5 && vertNormal.z > 0.5) c = nozzleLight;
  outColor = vec4(c, kind);
}
