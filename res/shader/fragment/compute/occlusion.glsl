#version 330

// A mesh's ambient occlusion at each of its vertices, summed over its triangles
// as small discs. The discs come in clusters of kMembers that face alike
// (`occluders` in render/mesh.rs): one far off counts as its members' average
// times their number, one near by disc for disc.
//
// The output holds `parts` squares of the vertices one above the other, each with
// its share of every vertex's sum: every `parts`th cluster. A texel so takes no
// longer than the GPU can wait for (`BAKE_STEPS_PER_TEXEL`), and `summed` adds
// the shares up.

in vec2 uv;

out vec4 outColor;

#group 2
layout(std140) uniform Params {
  int cDim;
  int sDim;
  int parts;
  float radius;
};

#group 3
uniform sampler2D cPointBuffer;
uniform sampler2D cNormalBuffer;
uniform sampler2D sPointBuffer;
uniform sampler2D sNormalBuffer;
uniform sampler2D vPointBuffer;
uniform sampler2D vNormalBuffer;

// `CLUSTER_MEMBERS` and `CLUSTER_NEAR` in render/mesh.rs.
const int kMembers = 32;
const float kNear = 3.0;

vec2 texel(int i, int dim) {
  return (vec2(float(i % dim), float(i / dim)) + 0.5) / float(dim);
}

float occluded(vec3 r, vec3 n, vec3 sn, float area) {
  float d = dot(r, r) + 1e-16;
  r *= inversesqrt(d);
  d /= radius;

  float value = 1.0 - inversesqrt(area / (d * d) + 1.0);
  value *= clamp(-dot(r, sn), 0.0, 1.0);
  value *= clamp(4.0 * dot(r, n), 0.0, 1.0);
  return value;
}

void main() {
  float row = uv.y * float(parts);
  int part = min(int(row), parts - 1);
  vec2 at = vec2(uv.x, row - float(part));
  vec3 p = texture(vPointBuffer, at).xyz;
  vec3 n = texture(vNormalBuffer, at).xyz;

  float total = 0.0;
  for (int c = part; c < cDim * cDim; c += parts) {
    // Its middle and its members' average area; their mean normal, as long as
    // they agree, and how far they reach from the middle.
    vec4 cp = texture(cPointBuffer, texel(c, cDim));
    if (cp.w > 0.0) {
      vec4 cn = texture(cNormalBuffer, texel(c, cDim));
      vec3 r = cp.xyz - p;
      float reach = kNear * cn.w;
      if (dot(r, r) > reach * reach) {
        total += float(kMembers) * occluded(r, n, cn.xyz, cp.w);
      } else {
        for (int k = 0; k < kMembers; ++k) {
          vec2 s = texel(c * kMembers + k, sDim);
          vec4 sp = texture(sPointBuffer, s);
          vec4 sn = texture(sNormalBuffer, s);
          total += occluded(sp.xyz - p, n, sn.xyz, sp.w);
        }
      }
    }
  }

  // Never 0, which a texel that was not drawn may hold.
  outColor.x = 1.0 / (1.0 + total);
}
