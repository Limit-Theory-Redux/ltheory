/* -- Grass on a planet's terrain patch (`PlanetTerrain`) ------------------------------------------------
   The patch's tufts (gen/terrain_scatter: a tile of the scatter atlas) as blades: a shared mesh of tufts,
   each a fan of blades, each blade a strip narrowing to its tip.
   - Vertex: `vertex_position` xy the tuft over the mesh's grid, z the blade in its tuft;
     `vertex_normal` x how far up the blade (0..1), y its side (-1, 1; 0 the tip).
   - A tuft stands on its foot (the patch's ground), its blades leaning out round it, swaying in the wind;
     its height, from the tile, is 0 where no plants grow, and lessens with distance till none is left
     (the ground's own plants beyond).
   - Each blade's root lies on the ground there, which slopes as the tufts beside this one stand, and a little under
     it; a blade is slim at its root.
   - Coarser meshes take over patch by patch. The tufts such a mesh lacks sink into the ground before it does, each at
     a distance of its own, while the others' blades widen for them: nothing changes when the mesh does.
   - Blades are kept at least a fraction of a pixel wide, so a far field does not shimmer.
   The group-2 DrawBlock is the planet's, with:
     drawUser[0]  x: the wind's time (seconds); y, z: from where on (metres from the eye) a patch is drawn with
                  every 2nd and every 4th tuft; w: how far its nearest part is
     drawUser[1]  x, y: the tile's first texel in the scatter atlas; z: the tile's tufts a side; w: the
                  mesh's step over the tile (its tufts a side: the tile's over the step)
     drawUser[2]  x: the patch's vertex spacing (radians); y: a metre in planet radii; z: where the grass
                  starts to thin (distance from the eye, metres); w: where none is left
     drawUser[3]  xyz: the patch's centre on the sphere relative to the eye (world units); w: a pixel's
                  angle (radians)
     drawUser[4]  xyz: the centre's direction in the planet's frame; w: the patch's salt for its blades
     drawUser[5]  x: world units a metre; yzw: the patch's centre (metres, planet frame) wrapped to a few
                  kilometres, where the wind's gusts are
     drawUser[6]  y: the planet's radius (metres), for material/planet_grass
----------------------------------------------------------------------------- */

#include vertex_scene
#include noise

#group 3
uniform sampler2D scatterAtlas;

#define windTime (drawUser[0].x)
#define stepFrom (drawUser[0].yz)
#define patchM (drawUser[0].w)
#define tileOrigin (drawUser[1].xy)
#define tileTufts (drawUser[1].z)
#define meshStep (drawUser[1].w)
#define spacing (drawUser[2].x)
#define metreRadii (drawUser[2].y)
#define thinFrom (drawUser[2].z)
#define thinTo (drawUser[2].w)
#define centreEye (drawUser[3].xyz)
#define pixelAngle (drawUser[3].w)
#define centreDir (drawUser[4].xyz)
#define patchSalt (drawUser[4].w)
#define worldMetre (drawUser[5].x)
#define centreWrapM (drawUser[5].yzw)

// A hash of `p` (three values 0..1).
vec3 bladeHash(vec3 p) {
  p = fract(p * vec3(0.1031, 0.1030, 0.0973));
  p += dot(p, p.yxz + 33.33);
  return fract((p.xxy + p.yxx) * p.zyx);
}

// How far (0..1) a tuft whose hash is `h` has given way to the mesh its patch is drawn with from `from` metres on.
float givenWay(float from, float h) {
  float own = from * mix(0.93, 1.0, h);
  return smoothstep(0.96 * own, own, patchM);
}

void main() {
  VS_BEGIN
  ivec2 tuft = ivec2(vertex_position.xy + 0.5) * int(meshStep);
  float blade = vertex_position.z;
  float along = vertex_normal.x;
  float side = vertex_normal.y;
  vec4 t = texelFetch(scatterAtlas, ivec2(tileOrigin) + tuft, 0);
  float snowed = t.w < 0.0 ? 1.0 : 0.0;
  float held = abs(t.w);
  float wood = floor(held / 3200.0);
  float seen = floor(held / 100.0) - 32.0 * wood;
  float tint = (floor(held) - 3200.0 * wood - 100.0 * seen) / 99.0;
  float tall = fract(held);

  mat3 toWorld = mat3(mWorld);
  vec3 foot = t.xyz * spacing;  // planet radii from the centre
  vec3 up = normalize(centreDir + foot);
  vec3 footEye = centreEye + toWorld * foot;
  float distM = length(footEye) / worldMetre;
  tall *= 1.0 - smoothstep(thinFrom, thinTo, distM);
  // Its fewer tufts stand for more: their blades wider with distance, and spread over more ground at any (none glides).
  float leaves = bladeHash(vec3(vec2(tuft) + 5.1, patchSalt)).x;
  float reach = 0.44;
  if (((tuft.x | tuft.y) & 1) != 0) {
    tall *= 1.0 - givenWay(stepFrom.x, leaves);
    reach = 0.22;
  } else if (((tuft.x | tuft.y) & 2) != 0) {
    tall *= 1.0 - givenWay(stepFrom.y, leaves);
    reach = 0.33;
  }
  float widen = (1.0 + smoothstep(0.89, 1.0, patchM / stepFrom.x)) * (1.0 + smoothstep(0.89, 1.0, patchM / stepFrom.y));
  if (tall <= 0.002) {
    // No blade: all its vertices in one point.
    pos = footEye;
    normal = vertNormal = normalize(mat3(mWorldIT) * up);
    vertPos = vec3(0.0);
    gl_Position = mProj * (mView * vec4(pos, 1.0));
    VS_END
    return;
  }

  // The ground's slope, as the tufts beside it stand (the tile's last ones': the other way).
  ivec2 beside = ivec2(tuft.x + 1 < int(tileTufts) ? 1 : -1, tuft.y + 1 < int(tileTufts) ? 1 : -1);
  vec3 besideX = texelFetch(scatterAtlas, ivec2(tileOrigin) + tuft + ivec2(beside.x, 0), 0).xyz - t.xyz;
  vec3 besideY = texelFetch(scatterAtlas, ivec2(tileOrigin) + tuft + ivec2(0, beside.y), 0).xyz - t.xyz;
  vec3 ground = normalize(cross(besideX, besideY));
  if (dot(ground, up) < 0.0) ground = -ground;

  // Round the tuft: the blade's place, the way it faces and leans, its height, its share of the tint.
  vec3 h0 = bladeHash(vec3(vec2(tuft), blade + patchSalt));
  vec3 h1 = bladeHash(vec3(vec2(tuft) + 17.3, blade * 3.7 + patchSalt));
  vec3 e1 = normalize(cross(up, abs(up.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
  vec3 e2 = cross(up, e1);
  float ring = reach * sqrt(h0.x);
  float around = 6.2831853 * h0.y;
  vec3 out1 = cos(around) * e1 + sin(around) * e2;
  float facing = around + 1.2 * (h0.z - 0.5);
  vec3 across = cos(facing + 1.5707963) * e1 + sin(facing + 1.5707963) * e2;
  float height = tall * (0.55 + 0.75 * h1.x);
  // The wind: a gust field drifting over the ground, each blade swaying at its own phase.
  vec3 footM = centreWrapM + foot / metreRadii;
  float gust = 0.5 + 0.5 * sin(dot(footM, e1) * 0.35 + windTime * 1.3)
             * sin(dot(footM, e2) * 0.21 - windTime * 0.9);
  float sway = 0.12 * sin(windTime * 2.4 + 6.2831853 * h1.y) + 0.35 * gust;
  float lean = 0.25 + 0.45 * h1.z;
  vec3 leanDir = normalize(out1 + e1 * sway);
  // Along the blade: up and out, curving over toward its tip.
  float a = along;
  vec3 spine = up * height * (a - 0.25 * lean * a * a) + leanDir * height * lean * a * a;
  float width = (0.008 + 0.008 * h1.x) * widen * (1.0 - a * a) * (0.45 + 0.55 * smoothstep(0.0, 0.33, a));
  // What little stands out of deep snow is a blade's slim end.
  width = min(width, 0.1 * height);
  // At least a fraction of a pixel wide at its distance.
  width = max(width, 0.6 * pixelAngle * distM * (1.0 - a));
  // Its root on the ground there, and as far in it as hides the root's edge.
  float rise = -ring * dot(out1, ground) / max(dot(up, ground), 0.35) - min(0.012 * widen, 0.2 * height);
  vec3 localM = out1 * ring + up * rise + spine + across * width * side;

  vec3 bladeDir = normalize(up * (1.0 - 0.5 * lean * a) + leanDir * lean * (0.5 + a));
  vec3 n = normalize(cross(across, bladeDir));
  pos = footEye + toWorld * (localM * metreRadii);
  normal = normalize(mat3(mWorldIT) * n);
  // The ground's normal (world) for the light its root and the tuft round it lie in, as long as the blade is high
  // (metres).
  vertNormal = normalize(mat3(mWorldIT) * ground) * max(height, 1e-3);
  // Its root has the ground's own tint, and the rest of it one of its own.
  uv = vec2(along, tint + 0.25 * (h1.y - 0.5) * min(4.0 * along, 1.0));
  vertPos = vec3(seen / 31.0, wood / 15.0, snowed);
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_END
}
