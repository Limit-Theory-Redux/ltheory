/* -- Trees and shrubs on a planet's terrain (vertex/terrain_tree) ---------------------------------------
   Lit as the ground they stand on (include/planet_surface) and its rocks (material/planet_rock).
   - Shape: a quad is cut to a clump of leaves, or to its whole crown (an ellipsoid, a cone, a flat top), its edge
     ragged at the sizes of boughs and leaves, each until it is a pixel's.
   - Light: a crown turns it as the round body it is, its leaves let some through toward the eye; it shades its own far
     side and its inside, and in a closed wood the crowns round it shade its lower half.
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

in vec4 treeAt;
in vec4 treeCard;
flat in vec4 treeSelf;

#define radiusM (drawUser[5].y)
#define cloudTime (drawUser[6].x) // the time its ash drifts by

// Noise of wavelength `metres` over a quad, faded out as a pixel (`footM`) comes to span it.
float leaves(vec2 q, float metres, float footM, uint salt) {
  float fade = detailFade(footM, 1.0 / metres);
  return fade > 0.0 ? fade * gradNoise(vec3(q / metres, 0.0) + vertPos, salt) : 0.0;
}

void main() {
  vec3 L = starDir;
  vec3 V = normalize(pos - eye);
  vec3 up = normalize(vertNormal);
  float height = length(vertNormal);
  vec2 q = treeCard.xy;
  float footM = max(length(fwidth(q)) * treeCard.z, 1e-4);
  TreeKind tree = treeUnpack(treeSelf.z);
  vec3 crown = vec3(treeSelf.xy, 0.0);
  bool trunk = treeCard.w < 0.5, whole = treeCard.w > 1.5;
  float cone = tree.kind == kTreeConifer ? 1.0 : 0.0;
  float bare = tree.kind == kTreeConifer ? 0.0 : smoothstep(0.5, 1.0, tree.shed);

  vec3 at = treeAt.xyz;  // from the crown's middle (world's axes, metres)
  vec3 N;
  float grain = 0.0;
  if (trunk) {
    // Broad at its foot (the tenth of it that is in the ground), then slowly thinner.
    float t = 0.5 + 0.5 * q.y;
    q.x /= (1.0 - 0.5 * t) * (1.0 + 0.7 * exp(-45.0 * max(t - 0.08, 0.0))) / 1.7;
    if (abs(q.x) > 1.0) discard;
    float fade = detailFade(footM, 1.0 / 0.05);
    grain = fade * gradNoise(vec3(asin(q.x) * treeCard.z / 0.05, q.y * height / 0.7, 0.0) + vertPos, 44u);
    vec3 side = normalize(cross(up, normal));
    N = normalize(side * q.x + normal * sqrt(max(1.0 - q.x * q.x, 0.0)));
  } else {
    vec2 onM = q * treeCard.z;
    float broad = leaves(onM, max(0.55 * treeCard.z, 0.5), footM, 41u);
    float fine = leaves(onM, max(0.2 * treeCard.z, 0.22), footM, 42u);
    float leaf = leaves(onM, 0.13, footM, 43u) + 0.6 * leaves(onM, 0.05, footM, 45u);
    grain = 0.5 * broad + 0.35 * fine + 0.35 * leaf;
    float r = length(q);
    if (whole && cone > 0.5) {
      // From beside it a cone, from over it round.
      float over = abs(dot(up, normal));
      float side = abs(q.x) + 0.52 * (q.y + 1.0) + 0.02;
      r = mix(side, r, over * over);
    }
    // Winter's twigs leave the sky between them.
    float inside = 1.0 - r + 0.5 * broad + 0.45 * fine + 0.5 * leaf - 0.5 * bare * (0.35 + abs(fine + leaf));
    if (inside < (whole ? 0.0 : 0.22)) discard;
    if (whole) at += normal * (crown.x * sqrt(max(1.0 - min(r * r, 1.0), 0.0)));
    float upAt = dot(at, up);
    vec3 around = at - up * upAt;
    if (cone > 0.5) {
      N = normalize(normalize(around + 1e-4 * normal) + 0.35 * up);
      N = normalize(mix(N, up, 0.25));
    } else {
      N = normalize(around / (crown.x * crown.x) + up * (upAt / (crown.y * crown.y)) + 1e-5 * up);
    }
    N = normalize(N + 0.55 * (q.x * normalize(cross(up, normal)) + q.y * up) * (whole ? 0.0 : 0.6)
                  + 0.8 * grain * normalize(up + normal));
  }

  float tint = treeSelf.w;
  vec3 albedo;
  if (trunk) {
    albedo = mix(vec3(0.09, 0.07, 0.055), vec3(0.14, 0.12, 0.1), tint) * (1.0 + 0.9 * grain);
  } else {
    albedo = crownColor(plantColor, cone, bare, smoothstep(0.0, 0.5, tree.shed), tint);
    if (tree.kind == kTreeShrub) albedo = mix(albedo, dryColor * 0.32, 0.4);
    if (tree.kind == kTreeUmbrella) albedo = mix(albedo, dryColor * 0.3, 0.25);
    albedo *= 1.0 + 0.7 * grain;
  }

  mat3 toLocal = transpose(mat3(mWorldIT));
  vec3 nP = normalize(toLocal * (pos - mWorld[3].xyz));
  float groundM = max((length(pos - mWorld[3].xyz) / drawScale.x - 1.0) * radiusM, 0.0);
  // Its snow: what a crown holds of it lies on its tops, more on a conifer's boughs than on bare twigs.
  SnowPack pack = SnowPack(0.5 * tree.snow / max(1.0 - tree.snow, 0.05), 200.0);
  if (air > 0.0) {
    vec3 cAt = hasClimate > 0.5 ? climatePlace(nP) : nP;
    pack = snowOnto(pack, 0.5 * snowFallen(nP, weatherClimate(cAt, groundM)));
  }
  if (pack.depth > 0.0 && !trunk) {
    float held = smoothstep(0.0, 0.15, pack.depth) * mix(mix(0.5, 0.15, bare), 0.6, cone);
    float snow = held * smoothstep(0.1, 0.7, dot(N, up) + 0.5 * grain);
    albedo = mix(albedo, snowColor(pack.dense), snow);
  }

  // How much of the light its own leaves and the crowns round it leave: of the star's, less on its far side and low
  // in a closed wood; of the sky's, less low down and inside.
  vec3 unitAt = (at - up * dot(at, up)) / crown.x + up * (dot(at, up) / max(crown.y, 0.1));
  float high = treeAt.w;
  float among = mix(1.0, smoothstep(0.25, 0.95, high), 0.85 * tree.dense);
  float self = trunk ? 0.6 : mix(0.22, 1.0, smoothstep(-0.75, 0.75, dot(unitAt, L)));
  float open = among * (trunk ? 0.5 : mix(0.4, 1.0, smoothstep(-1.0, 0.8, dot(unitAt, up))));

  float shadow = planetSunShadow(pos, up, L);
  vec3 sun = kExposure * (ubo_starLight.xyz / 1.5) * ringTransmittance(pos - mWorld[3].xyz, L);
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
    vec3 level = beamT * max(upL, 0.0);
    skyLit = sun * (cloudedSky(planetSkyShare(upL, beamT), level, over.y) + level * over.x * misted.y);
  }
  // Leaves face every way: a crown's light falls off softer than a wall's; and some comes through them.
  float lit = trunk ? max(dot(N, L), 0.0) : saturate(0.75 * dot(N, L) + 0.25);
  float through = trunk ? 0.0 : 0.18 * (1.0 - bare) * pow(saturate(dot(V, L)), 4.0);
  vec3 levelLit = beam * max(upL, 0.0) + skyLit;
  vec3 color = albedo * (beam * (among * self * (lit + through * vec3(1.0, 1.05, 0.45)))
                         + skyLit * ((0.5 + 0.5 * facing) * open)
                         + 0.12 * levelLit * (0.5 - 0.5 * facing) * open);
  color += albedo * linear(textureLod(irMap, N, 10.0).xyz) * 0.4 * open;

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

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(color);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(1.0);
  setMaterial(Material_NoShade);
}
