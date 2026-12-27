/* -- Trees and shrubs on a planet's terrain (vertex/terrain_tree) ---------------------------------------
   Lit as the ground they stand on (include/planet_surface) and its rocks (material/planet_rock).
   - Near by a tree's branches and its sprays of leaves, cut out by their pictures; farther off the tree's own picture:
     the three views nearest to the eye's (include/tree_images), each moved by the depth it holds so its boughs lie
     where they do, and blended.
   - Depth is the vertex stage's: leaves behind others are passed over before they are lit.
   - Light: a leaf turns it as it faces, and lets some through from behind; over a texel of many leaves, as their mean
     does. The crown shades itself: as deep as a point lies behind what the star's own view of the tree shows (Beer's
     law through its leaves), and each spray sees as much of the sky as the others leave it. In a closed wood the crowns
     round it shade its lower half.
   - Colour: its world's plants' (include/planet_plants `crownColor`), by its kind and season, each a little its own;
     snow on its tops, as much as a crown holds.
----------------------------------------------------------------------------- */
#include fragment
#include planet_sun_shadow
#include deferred
#include math
#include color
#include gamma
#include noise
#include scattering2
#include draw_block
#include space_fog
#include planet_material
#include planet_detail
#include planet_shade
#include planet_height
#include planet_plants
#include climate_place
#include planet_weather
#include tree_images

in vec4 treeAt;
in vec4 treeCard;
in vec3 treeAcross;
in vec3 treeFace;
flat in vec3 treeEast;
flat in vec4 treeSelf;
flat in vec2 treeView;

#group 3
uniform sampler2D treeLook;
uniform sampler2D treeForm;

#include tree_leaf

#define radiusM (drawUser[5].y)
#define cloudTime (drawUser[6].x) // the time its ash drifts by

// The tree's picture where the eye's ray `ray` (tree's space) meets it at `p` (over the ball, from its middle), `lod`
// levels down: `look` and `form` as include/tree_images has them, still times the coverage. How far along the ray it
// lies from `p`.
float treePicture(int kind, vec3 p, vec3 ray, float lod, out vec4 look, out vec4 form) {
  vec2 base = min(floor(treeView), vec2(float(kTreeViews - 2))), f = treeView - base;
  bool far = f.x + f.y > 1.0;
  vec3 w = far ? vec3(f.x + f.y - 1.0, 1.0 - f.y, 1.0 - f.x) : vec3(1.0 - f.x - f.y, f.x, f.y);
  // The nearest view's all but where two are as near: a blend of all three would blur the leaves.
  w = w * w * w;
  w /= w.x + w.y + w.z;
  look = form = vec4(0.0);
  float along = 0.0;
  for (int k = 0; k < 3; ++k) {
    if (w[k] < 0.04) continue;
    vec2 v = base + (k == 0 ? vec2(far ? 1.0 : 0.0) : k == 1 ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
    vec3 from = treeViewFrom(v), across, over;
    treeViewAxes(from, across, over);
    // Along the ray to the depth this view holds there, twice.
    float slope = min(dot(ray, from), -0.35), t = -dot(p, from) / slope;
    if (lod < 2.5) {
      for (int i = 0; i < 2; ++i) {
        vec3 at = p + ray * t;
        vec2 uv0 = treeViewUv(kind, v, vec2(dot(at, across), dot(at, over)), lod + 1.0);
        float cover = textureLod(treeLook, uv0, lod + 1.0).w;
        if (cover < 0.05) break;
        float near = textureLod(treeForm, uv0, lod + 1.0).w / cover * 2.0 - 1.0;
        t = (near - dot(p, from)) / slope;
      }
    }
    vec3 at = p + ray * t;
    vec2 uv1 = treeViewUv(kind, v, vec2(dot(at, across), dot(at, over)), lod);
    look += w[k] * textureLod(treeLook, uv1, lod);
    form += w[k] * textureLod(treeForm, uv1, lod);
    along += w[k] * t;
  }
  return along;
}

// What the tree's own leaves leave of the star's light at `p` (over the ball), the star along `toStar`.
float treeOwnShade(int kind, vec3 p, vec3 toStar) {
  vec2 v = floor(treeViewAt(toStar) + 0.5);
  vec3 from = treeViewFrom(v), across, over;
  treeViewAxes(from, across, over);
  vec2 at = treeViewUv(kind, v, vec2(dot(p, across), dot(p, over)), 2.0);
  float cover = textureLod(treeLook, at, 2.0).w;
  if (cover < 0.05) return 1.0;
  float near = textureLod(treeForm, at, 2.0).w / cover * 2.0 - 1.0;
  float deep = max(near - dot(p, from) - 0.05, 0.0);
  return mix(1.0, exp(-(treeNeedles(kind) ? 5.0 : 3.6) * deep), cover);
}

void main() {
  vec3 L = starDir;
  vec3 V = normalize(pos - eye);
  vec3 up = normalize(vertNormal);
  float height = treeSelf.x, ball = treeSelf.w;
  mat3 toWorld = mat3(treeEast, up, cross(treeEast, up));
  TreeKind tree = treeUnpack(treeSelf.y);
  float cone = treeNeedles(tree.kind) ? 1.0 : 0.0;
  float bare = cone > 0.5 ? 0.0 : smoothstep(0.5, 1.0, tree.shed);
  vec3 atT = treeAt.xyz / ball;       // over the ball, from its middle
  float footM = max(uv.x * drawUser[1].w, 1e-4);

  float tone = 0.5, leafy = 0.0, skySeen = treeAt.w, spread = 1.0, moved = 0.0;
  vec3 nT;  // its normal in the tree's space
  float grain = 0.0;
  if (treeCard.z < -1.5) {
    vec4 look, form;
    float lod = clamp(log2(footM / (2.0 * ball * height / (kTreeFill * float(kTreeFrame)))), 0.0, 4.5);
    vec3 ray = V * toWorld;
    moved = treePicture(tree.kind, atT, ray, lod, look, form);
    // Winter's twigs leave the sky between them.
    float cover = look.w - 0.85 * bare * look.y;
    if (cover < mix(0.42, 0.3, saturate(0.5 * lod))) discard;
    look.xyz /= look.w;
    form /= look.w;
    tone = look.x;
    leafy = look.y;
    skySeen = look.z;
    nT = form.xyz * 2.0 - 1.0;
    spread = clamp(length(nT), 0.2, 1.0);
    nT = normalize(nT + vec3(0.0, 1e-4, 0.0));
    atT += ray * moved;
  } else if (treeCard.z < -0.5) {
    nT = branchNormal(treeCard.x, treeAcross, treeFace);
    vec3 plates = 1.0 / vec3(0.07, 0.4, 0.07), scales = 1.0 / vec3(0.022, 0.09, 0.022);
    float fade = detailFade(footM, plates.x);
    if (fade > 0.0) {
      // Bark on the round of the trunk: plates between furrows that run along it, rougher close up.
      float bulge = treeCard.w * sqrt(max(1.0 - treeCard.x * treeCard.x, 0.0));
      vec3 r = (treeAt.xyz + normalize(treeFace) * bulge) * height;
      vec3 at = r * plates + vertPos;
      vec4 plate = gradNoiseDAt(floor(at), fract(at), 44u);
      float side = plate.x < 0.0 ? -1.0 : 1.0, furrow = smoothstep(0.0, 0.3, abs(plate.x));
      vec3 slope = 0.012 * side * plate.yzw * plates * (1.0 - furrow);
      float closer = detailFade(footM, scales.x);
      grain = 1.3 * furrow - 0.9;
      if (closer > 0.0) {
        at = r * scales + vertPos.yzx;
        vec4 fine = gradNoiseDAt(floor(at), fract(at), 45u);
        slope += (0.003 * closer) * fine.yzw * scales;
        grain += 0.5 * closer * fine.x;
      }
      grain *= fade;
      nT = normalize(nT - fade * (slope - nT * dot(slope, nT)));
    }
  } else {
    vec2 uvAt = sprayUv(int(treeCard.z + 0.5), treeCard.xy);
    vec4 look = texture(treeLook, uvAt), form = texture(treeForm, uvAt);
    // Coarser levels have fewer texels past a half: the edge comes down with them, so a spray keeps its breadth.
    if (look.w < 0.42 - 0.14 * saturate(footM / 0.03)) discard;
    look.xyz /= look.w;
    form.xyz /= look.w;
    tone = look.x;
    leafy = look.y;
    skySeen *= look.z;
    nT = sprayNormal(form.xyz, treeAcross, treeFace, treeAt.xyz - vec3(0.0, 0.1, 0.0));
  }
  vec3 N = normalize(toWorld * nT);

  float tint = treeSelf.z;
  vec3 bark = mix(vec3(0.085, 0.068, 0.054), vec3(0.15, 0.135, 0.115), tint) * max(1.0 + 0.8 * grain, 0.15);
  vec3 leaf = crownColor(plantColor, cone, bare, smoothstep(0.0, 0.5, tree.shed), tint);
  if (tree.kind == kTreeScrub) leaf = mix(leaf, dryColor * 0.32, 0.45);
  if (tree.kind == kTreeUmbrella) leaf = mix(leaf, dryColor * 0.3, 0.2);
  // A fern turns to bracken.
  if (tree.kind == kTreeFern) leaf = mix(leaf, vec3(0.085, 0.05, 0.024), 0.8 * smoothstep(0.0, 0.5, tree.shed));
  if (tree.kind == kTreeFern) leaf *= 0.75;
  // Each tree's leaves its own shade.
  leaf *= (0.45 + 1.1 * tone) * mix(0.72, 1.25, fract(7.3 * tint));
  // Dry leaves let less through.
  float dried = (1.0 - cone) * smoothstep(0.0, 0.5, tree.shed);
  vec3 albedo = mix(bark, leaf, leafy);

  mat3 toLocal = transpose(mat3(mWorldIT));
  vec3 nP = normalize(toLocal * (pos - mWorld[3].xyz));
  float groundM = max((length(pos - mWorld[3].xyz) / drawScale.x - 1.0) * radiusM, 0.0);
  // Its snow: what a crown holds of it lies on its tops, more on a conifer's boughs than on bare twigs.
  SnowPack pack = SnowPack(0.5 * tree.snow / max(1.0 - tree.snow, 0.05), 200.0);
  if (air > 0.0) {
    vec3 cAt = hasClimate > 0.5 ? climatePlace(nP) : nP;
    pack = snowOnto(pack, 0.5 * snowFallen(nP, weatherClimate(cAt, groundM)));
  }
  if (pack.depth > 0.0) {
    float held = smoothstep(0.0, 0.15, pack.depth) * mix(mix(0.5, 0.15, bare), 0.6, cone);
    float snow = held * smoothstep(0.1, 0.7, dot(N, up) + 0.5 * (tone - 0.5));
    albedo = mix(albedo, snowColor(pack.dense), snow);
  }

  // How much of the light its own leaves and the crowns round it leave: of the star's, and of the sky's.
  float high = saturate(atT.y * ball + 0.5);
  float among = mix(1.0, smoothstep(0.25, 0.95, high), 0.85 * tree.dense);
  if (treeShrub(tree.kind)) among = 1.0 - 0.75 * tree.dense;
  float self = treeOwnShade(tree.kind, atT, L * toWorld);
  float open = among * mix(0.2, 1.0, skySeen);

  float shadow = planetSunShadow(pos, up, L);
  // What its ring leaves of the star's light, and of the sky's (include/planet_ring_light).
  vec2 ringed = ringLight(pos - mWorld[3].xyz, L);
  vec3 sun = kExposure * (ubo_starLight.xyz / 1.5) * ringed.x;
  vec3 sunSky = kExposure * (ubo_starLight.xyz / 1.5) * ringed.y;
  if (volcanoes > 0.0) {
    float toward = ashAt(normalize(nP + 0.01 * normalize(toLocal * L)), cloudTime, 0.0).x;
    shadow *= ashShade(ashAt(nP, cloudTime, 0.0), toward);
  }
  float upL = dot(up, L);
  vec3 beamT = sunThroughAir(pos - mWorld[3].xyz, L, drawScale.x, drawScale.x * atmoScale, sky, haze, air);
  float terminator = smoothstep(-0.06 - 0.1 * air, 0.12, upL);
  vec2 over = cloudsOver(nP, normalize(toLocal * L), upL, radiusM, groundM);
  Weather w = Weather(0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
  if (air > 0.0) w = weatherAt(nP, groundM, upL);
  vec2 misted = mistLight(w.mist, upL);
  shadow *= over.x * misted.x;
  vec3 beam = sun * beamT * (shadow * terminator);
  float facing = dot(N, up);
  vec3 skyLit = vec3(0.0);
  if (air > 0.0) {
    vec3 level = beamT * max(upL, 0.0) * (ringed.x / ringed.y);
    skyLit = sunSky * (cloudedSky(planetSkyShare(upL, beamT), level, over.y) + level * over.x * misted.y);
  }
  // Its leaves turned one way as a face is; turned every way, a quarter of it each way they could.
  float facingL = dot(N, L);
  float lit = mix(0.25, max(facingL, 0.0), spread);
  // Through a leaf comes about half of what it sends back, a yellower green, toward the eye before it most.
  // A needle is too thick to let much through.
  float through = leafy * (1.0 - bare) * (1.0 - 0.65 * cone) * mix(0.25, max(-facingL, 0.0), spread)
                * (1.0 - 0.75 * dried) * (0.45 + 0.5 * pow(saturate(dot(V, L)), 3.0));
  vec3 throughLeaf = mix(vec3(0.95, 1.0, 0.45), vec3(1.0, 0.8, 0.35), dried);
  vec3 levelLit = beam * max(upL, 0.0) + skyLit;
  vec3 color = albedo * (beam * (among * self * (lit + through * throughLeaf))
                         + skyLit * ((0.55 + 0.45 * facing) * open)
                         + 0.12 * levelLit * (0.5 - 0.5 * facing) * open);
  color += albedo * linear(textureLod(irMap, N, 10.0).xyz) * (0.4 * skyBrightness * open);

  float distM = length(pos - eye) / drawScale.x * radiusM;
  if (distM > 120.0) {  // nearer, the air between shows nothing
    vec3 trans;
    vec4 atmo = atmospherePlanetSpan(V, eye - mWorld[3].xyz, length(pos - eye), 0.0, drawScale.x,
                                     drawScale.x * atmoScale, sky, haze, air, trans);
    color = atmo.xyz + color * trans;
  }
  vec3 eyeP = toLocal * (eye - mWorld[3].xyz);
  color = throughHaze(color, w, normalize(toLocal * V), distM, eyeP, radiusM, normalize(toLocal * L),
                      kExposure * (ubo_starLight.xyz / 1.5), beamT, dryColor);

  // As far as the picture's bough lies there, not the quad.
  float nearer = 1.0 + moved * ball * height * drawScale.x / (radiusM * max(length(pos - eye), 1e-9));

  setAlbedo(color);
  setAlpha(1.0);
  outGBuffer2.x = length(pos - eye) * nearer;
  setNormal(N);
  setRoughness(1.0);
  setMaterial(Material_NoShade);
}
