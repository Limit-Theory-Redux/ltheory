#ifndef include_tree_leaf
#define include_tree_leaf

/* -- What a tree's quad shows at a pixel (include/tree_quads, include/tree_images) ------------------------------
   Fragment stage, after `treeLook` and `treeForm` are declared.
---------------------------------------------------------------------------------- */

// A spray's normal in the tree's space at a place of its picture: `form` that texel, its leaves' own tilt; bent toward
// the crown's outside, as its leaves lie round the twigs behind it. `along` its axis is across x face's other way.
vec3 sprayNormal(vec3 form, vec3 across, vec3 face, vec3 outward) {
  vec3 t = form * 2.0 - 1.0;
  vec3 n = across * t.x + cross(face, across) * t.y + face * t.z;
  return normalize(n + 0.7 * outward / max(length(outward), 1e-4));
}

// A branch's, `x` (-1..1) across it.
vec3 branchNormal(float x, vec3 across, vec3 face) {
  return normalize(across * x + face * sqrt(max(1.0 - x * x, 0.0)));
}

#endif
