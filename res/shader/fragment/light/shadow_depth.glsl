/* -- Star shadow depth ----------------------------------------------------------
   The caster's distance along the star's light (world units) into the R32F
   shadow atlas; the depth test keeps the nearest to the star.
----------------------------------------------------------------------------- */

#include fragment

in float shadowDepth;

void main() {
  outColor = vec4(shadowDepth, 0.0, 0.0, 1.0);
}
