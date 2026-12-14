/* -- Fade (fragment) -------------------------------------------------------------
   An opaque scene mesh fading in or out (`SceneList:setFade`): drawScale.y is how
   far it has faded, 0 drawn fully to 1 gone. A stable screen-space dither drops
   that share of its pixels, so it fades without blending or sorting, and works
   with the G-buffer.

   Usage: #include draw_block, then #include fade; call fadeOut() first in main.
----------------------------------------------------------------------------- */

#include dither

void fadeOut() {
  float fade = drawScale.y;
  if (fade > 0.0 && ditherAt(gl_FragCoord.xy) < fade) discard;
}
