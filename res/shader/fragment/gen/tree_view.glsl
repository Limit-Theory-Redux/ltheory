#include common
#include math
#include tree_images

// A tree's quads as its pictures hold them (vertex/tree_view), one sample a texel; gen/tree_resolve gathers them.

in vec3 treeAt;
in vec4 treeCard;
in vec3 treeAcross;
in vec3 treeFace;
in vec3 treeOut;

layout(location = 0) out vec4 outLook;
layout(location = 1) out vec4 outForm;

#group 2
layout(std140) uniform Params {
  vec4 view;
};

#group 3
uniform sampler2D treeLook;  // the sprays' pictures, made before
uniform sampler2D treeForm;

#include tree_leaf

void main() {
  vec3 from = treeViewFrom(view.yz);
  vec3 n;
  if (treeCard.z < -0.5) {
    n = branchNormal(treeCard.x, treeAcross, treeFace);
    outLook = vec4(0.5, 0.0, treeCard.w, 1.0);
  } else {
    vec2 at = sprayUv(int(treeCard.z + 0.5), treeCard.xy);
    vec4 look = texture(treeLook, at), form = texture(treeForm, at);
    if (look.w < 0.4) discard;
    look.xyz /= look.w;
    form.xyz /= look.w;
    n = sprayNormal(form.xyz, treeAcross, treeFace, treeOut);
    outLook = vec4(look.x, look.y, treeCard.w * look.z, 1.0);
  }
  outForm = vec4(0.5 + 0.5 * n, saturate(0.5 + 0.5 * dot(treeAt, from)));
}
