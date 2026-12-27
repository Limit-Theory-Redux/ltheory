#include fragment
#include deferred
#include gamma
#include color

void main() {
  vec3 V = normalize(vertPos);
  vec3 c = texture(envMap, V).xyz;

  setAlbedo(skyBrightness * linear(c.xyz));
  setAlpha(1.0);
  setDepth();
  setNormal(-normalize(vertPos));
  setRoughness(0);
  setMaterial(Material_NoShade);
}
