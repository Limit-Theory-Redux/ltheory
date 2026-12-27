/* The fit of the finished picture to the screen it is shown on (Settings > Graphics > Set up your screen): `fit.x`
   lifts (over 0) or lowers the dark end and leaves white where it is, `fit.y` lowers (over 0) or lifts the bright
   end and leaves black where it is. Both 0: the picture as it was. */
vec3 screenFit(vec3 c, vec2 fit) {
  c = clamp(c, 0.0, 1.0);
  c += fit.x * pow(1.0 - c, vec3(4.0));
  c = clamp(c, 0.0, 1.0);
  c *= 1.0 - fit.y * pow(c, vec3(6.0));
  return clamp(c, 0.0, 1.0);
}
