/* -- Fade (fragment) -------------------------------------------------------------
   An opaque scene mesh fading in or out (`SceneList:setFade`): drawScale.y is how
   far it has faded, 0 drawn fully to 1 gone. A stable screen-space dither drops
   that share of its pixels, so it fades without blending or sorting, and works
   with the G-buffer.

   Usage: #include draw_block, then #include fade; call fadeOut() first in main.
----------------------------------------------------------------------------- */

void fadeOut() {
  float fade = drawScale.y;
  if (fade > 0.0) {
    // Interleaved gradient noise: even, and still from frame to frame.
    float n = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
    if (n < fade) discard;
  }
}
