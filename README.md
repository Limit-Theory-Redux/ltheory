# Pictures for pull requests and issues

Every picture a pull request, issue or comment shows lies on this one branch, `pr_media`. It holds no code and is
never merged into `main`. The tables say when a picture was taken and which commit of the game it shows; a `~` marks
a commit worked out afterwards from the date. **Changes since** counts the commits on `main` that touched that part of
the game after the picture: 0 is up to date, a high number means it is probably old and can be replaced.

- **Replacing** a picture is fine: use the same name. Links go by commit, so older pull requests keep the old one.
- **Adding or replacing**: `python3 media.py add <category>/<work> <PR> <game commit> name.jpg=path ...` prints the links.
- **Never force-push** and make no `pr-media/...` branches: the history keeps the older links alive.

## planets

Planets: terrain, water, air, clouds, rocks, snow

| Work | Pictures | Newest | Oldest | Game commit (newest) | Changes since | PR |
|---|---|---|---|---|---|---|
| [forest-floor](planets/forest-floor) | 5 | 2026-12-27 | 2026-12-27 | [`5cd641b08`](https://github.com/Limit-Theory-Redux/ltheory/commit/5cd641b08) | 29 | [#1584](https://github.com/Limit-Theory-Redux/ltheory/issues/1584) |
| [grass-feet](planets/grass-feet) | 8 | 2026-12-27 | 2026-12-27 | [`3da6ade8f`](https://github.com/Limit-Theory-Redux/ltheory/commit/3da6ade8f) | 27 to 28 | [#1587](https://github.com/Limit-Theory-Redux/ltheory/issues/1587) |
| [lava-worlds](planets/lava-worlds) | 3 | 2026-12-27 | 2026-12-27 | [`521e5d98f`](https://github.com/Limit-Theory-Redux/ltheory/commit/521e5d98f) | 56 | [#1451](https://github.com/Limit-Theory-Redux/ltheory/issues/1451) |
| [orbit-texture](planets/orbit-texture) | 9 | 2026-12-27 | 2026-12-27 | [`7c462c960`](https://github.com/Limit-Theory-Redux/ltheory/commit/7c462c960) | 41 to 47 | [#1556](https://github.com/Limit-Theory-Redux/ltheory/issues/1556) |
| [plants-light](planets/plants-light) | 2 | 2026-12-27 | 2026-12-27 | [`9755cba8b`](https://github.com/Limit-Theory-Redux/ltheory/commit/9755cba8b) | 31 | [#1583](https://github.com/Limit-Theory-Redux/ltheory/issues/1583) |
| [sky-through-air](planets/sky-through-air) | 3 | 2026-12-27 | 2026-12-27 | [`daef8cd1e`](https://github.com/Limit-Theory-Redux/ltheory/commit/daef8cd1e) | 36 to 40 | [#1554](https://github.com/Limit-Theory-Redux/ltheory/issues/1554), [#1533](https://github.com/Limit-Theory-Redux/ltheory/issues/1533) |
| [tree-shadows](planets/tree-shadows) | 3 | 2026-12-27 | 2026-12-27 | [`401357b04`](https://github.com/Limit-Theory-Redux/ltheory/commit/401357b04) | 27 | [#1599](https://github.com/Limit-Theory-Redux/ltheory/issues/1599) |
| [quarter-shading](planets/quarter-shading) | 4 | 2026-12-25 | 2026-12-25 | [`760a0a817`](https://github.com/Limit-Theory-Redux/ltheory/commit/760a0a817) | 60 to 62 | [#1294](https://github.com/Limit-Theory-Redux/ltheory/issues/1294) |
| [air](planets/air) | 13 | 2026-12-24 | 2026-12-22 | [`05ccc6b7b`](https://github.com/Limit-Theory-Redux/ltheory/commit/05ccc6b7b) | 86 to 204 | [#1236](https://github.com/Limit-Theory-Redux/ltheory/issues/1236), [#1099](https://github.com/Limit-Theory-Redux/ltheory/issues/1099) |
| [clouds](planets/clouds) | 8 | 2026-12-24 | 2026-12-24 | [`04554c5bb`](https://github.com/Limit-Theory-Redux/ltheory/commit/04554c5bb) | 86 | [#1243](https://github.com/Limit-Theory-Redux/ltheory/issues/1243) |
| [forest](planets/forest) | 7 | 2026-12-24 | 2026-12-24 | [`1e7d718ad`](https://github.com/Limit-Theory-Redux/ltheory/commit/1e7d718ad) | 79 to 86 | [#1247](https://github.com/Limit-Theory-Redux/ltheory/issues/1247) |
| [frozen-rivers](planets/frozen-rivers) | 8 | 2026-12-24 | 2026-12-24 | [`d72d9b95b`](https://github.com/Limit-Theory-Redux/ltheory/commit/d72d9b95b) | 79 | [#1252](https://github.com/Limit-Theory-Redux/ltheory/issues/1252) |
| [ground-detail](planets/ground-detail) | 7 | 2026-12-24 | 2026-12-24 | [`c5b6a3e49`](https://github.com/Limit-Theory-Redux/ltheory/commit/c5b6a3e49) | 115 to 118 | [#1179](https://github.com/Limit-Theory-Redux/ltheory/issues/1179) |
| [ground-once-a-pixel](planets/ground-once-a-pixel) | 1 | 2026-12-24 | 2026-12-24 | [`d3015e305`](https://github.com/Limit-Theory-Redux/ltheory/commit/d3015e305) | 81 | [#923](https://github.com/Limit-Theory-Redux/ltheory/issues/923) |
| [ground](planets/ground) | 11 | 2026-12-24 | 2026-12-24 | [`69ade941f`](https://github.com/Limit-Theory-Redux/ltheory/commit/69ade941f) | 86 to 111 | [#1203](https://github.com/Limit-Theory-Redux/ltheory/issues/1203), [#1198](https://github.com/Limit-Theory-Redux/ltheory/issues/1198) |
| [ring-shadow-light](planets/ring-shadow-light) | 4 | 2026-12-24 | 2026-12-24 | [`2b1c31ce6`](https://github.com/Limit-Theory-Redux/ltheory/commit/2b1c31ce6) | 122 to 131 | [#1173](https://github.com/Limit-Theory-Redux/ltheory/issues/1173) |
| [ripples](planets/ripples) | 6 | 2026-12-24 | 2026-12-24 | [`3fe21b73f`](https://github.com/Limit-Theory-Redux/ltheory/commit/3fe21b73f) | 81 | [#1249](https://github.com/Limit-Theory-Redux/ltheory/issues/1249) |
| [rivers](planets/rivers) | 8 | 2026-12-24 | 2026-12-24 | [`df1069e07`](https://github.com/Limit-Theory-Redux/ltheory/commit/df1069e07) | 83 | [#1246](https://github.com/Limit-Theory-Redux/ltheory/issues/1246) |
| [snow](planets/snow) | 4 | 2026-12-24 | 2026-12-24 | [`4f36f5a18`](https://github.com/Limit-Theory-Redux/ltheory/commit/4f36f5a18) | 138 to 140 | [#1156](https://github.com/Limit-Theory-Redux/ltheory/issues/1156) |
| [stars](planets/stars) | 1 | 2026-12-24 | 2026-12-24 | [`7ee4d2c49`](https://github.com/Limit-Theory-Redux/ltheory/commit/7ee4d2c49) | 131 | [#1131](https://github.com/Limit-Theory-Redux/ltheory/issues/1131) |
| [vegetation](planets/vegetation) | 5 | 2026-12-24 | 2026-12-24 | [`809dea1b6`](https://github.com/Limit-Theory-Redux/ltheory/commit/809dea1b6) | 91 to 107 | [#1184](https://github.com/Limit-Theory-Redux/ltheory/issues/1184) |
| [worlds](planets/worlds) | 5 | 2026-12-23 | 2026-12-23 | [`d71f0d14d`](https://github.com/Limit-Theory-Redux/ltheory/commit/d71f0d14d) | 150 | [#1153](https://github.com/Limit-Theory-Redux/ltheory/issues/1153) |
| [rocks](planets/rocks) | 2 | 2026-12-22 | 2026-12-22 | ~[`c33cc7a98`](https://github.com/Limit-Theory-Redux/ltheory/commit/c33cc7a98) | 196 | [#1100](https://github.com/Limit-Theory-Redux/ltheory/issues/1100) |
| [starlight](planets/starlight) | 1 | 2026-12-22 | 2026-12-22 | ~[`00f614fb0`](https://github.com/Limit-Theory-Redux/ltheory/commit/00f614fb0) | 173 | [#1109](https://github.com/Limit-Theory-Redux/ltheory/issues/1109) |
| [terrain-sawtooth](planets/terrain-sawtooth) | 1 | 2026-12-22 | 2026-12-22 | ~[`05848b705`](https://github.com/Limit-Theory-Redux/ltheory/commit/05848b705) | 212 | [#1096](https://github.com/Limit-Theory-Redux/ltheory/issues/1096) |
| [weather](planets/weather) | 3 | 2026-12-22 | 2026-12-22 | ~[`ef0b277eb`](https://github.com/Limit-Theory-Redux/ltheory/commit/ef0b277eb) | 181 to 185 | [#1102](https://github.com/Limit-Theory-Redux/ltheory/issues/1102) |
| [bounce-light](planets/bounce-light) | 20 | 2026-12-21 | 2026-12-21 | ~[`05848b705`](https://github.com/Limit-Theory-Redux/ltheory/commit/05848b705) | 212 | [#1087](https://github.com/Limit-Theory-Redux/ltheory/issues/1087) |
| [sky-visibility](planets/sky-visibility) | 20 | 2026-12-21 | 2026-12-21 | ~[`1772c8a7f`](https://github.com/Limit-Theory-Redux/ltheory/commit/1772c8a7f) | 208 | [#1092](https://github.com/Limit-Theory-Redux/ltheory/issues/1092) |

## effects

Weapons, shields, explosions, exhausts, travel effects, dust and storms

| Work | Pictures | Newest | Oldest | Game commit (newest) | Changes since | PR |
|---|---|---|---|---|---|---|
| [sight-comet](effects/sight-comet) | 9 | 2026-12-28 | 2026-12-28 | [`b692a35a6`](https://github.com/Limit-Theory-Redux/ltheory/commit/b692a35a6) | 0 | [#1746](https://github.com/Limit-Theory-Redux/ltheory/issues/1746) |
| [beam-sizes-2](effects/beam-sizes-2) | 18 | 2026-12-27 | 2026-12-27 | [`d4823adf2`](https://github.com/Limit-Theory-Redux/ltheory/commit/d4823adf2) | 20 | [#1611](https://github.com/Limit-Theory-Redux/ltheory/issues/1611) |
| [beam-sizes](effects/beam-sizes) | 10 | 2026-12-27 | 2026-12-27 | [`eadfa6dd3`](https://github.com/Limit-Theory-Redux/ltheory/commit/eadfa6dd3) | 21 | [#1601](https://github.com/Limit-Theory-Redux/ltheory/issues/1601) |
| [galaxy-far](effects/galaxy-far) | 2 | 2026-12-27 | 2026-12-27 | [`317eccafc`](https://github.com/Limit-Theory-Redux/ltheory/commit/317eccafc) | 20 | [#1624](https://github.com/Limit-Theory-Redux/ltheory/issues/1624) |
| [gate-star](effects/gate-star) | 3 | 2026-12-27 | 2026-12-27 | [`18fc4bdd9`](https://github.com/Limit-Theory-Redux/ltheory/commit/18fc4bdd9) | 32 to 35 | [#1496](https://github.com/Limit-Theory-Redux/ltheory/issues/1496) |
| [hd-sky](effects/hd-sky) | 7 | 2026-12-27 | 2026-12-26 | [`498cc50a7`](https://github.com/Limit-Theory-Redux/ltheory/commit/498cc50a7) | 41 | [#1447](https://github.com/Limit-Theory-Redux/ltheory/issues/1447), [#1407](https://github.com/Limit-Theory-Redux/ltheory/issues/1407) |
| [menu-sky](effects/menu-sky) | 1 | 2026-12-27 | 2026-12-27 | [`d6d6f1e66`](https://github.com/Limit-Theory-Redux/ltheory/commit/d6d6f1e66) | 38 | [#1507](https://github.com/Limit-Theory-Redux/ltheory/issues/1507) |
| [missile-fuse](effects/missile-fuse) | 3 | 2026-12-27 | 2026-12-27 | [`17f75adfd`](https://github.com/Limit-Theory-Redux/ltheory/commit/17f75adfd) | 20 | [#1656](https://github.com/Limit-Theory-Redux/ltheory/issues/1656) |
| [own-wormhole](effects/own-wormhole) | 20 | 2026-12-27 | 2026-12-27 | [`725d26b3c`](https://github.com/Limit-Theory-Redux/ltheory/commit/725d26b3c) | 13 to 25 | [#1613](https://github.com/Limit-Theory-Redux/ltheory/issues/1613), [#1571](https://github.com/Limit-Theory-Redux/ltheory/issues/1571), [#1564](https://github.com/Limit-Theory-Redux/ltheory/issues/1564) |
| [ships-through-gates](effects/ships-through-gates) | 15 | 2026-12-27 | 2026-12-27 | [`6daba03f5`](https://github.com/Limit-Theory-Redux/ltheory/commit/6daba03f5) | 25 to 28 | [#1567](https://github.com/Limit-Theory-Redux/ltheory/issues/1567) |
| [travel-drive](effects/travel-drive) | 7 | 2026-12-27 | 2026-12-24 | [`8ee8938e0`](https://github.com/Limit-Theory-Redux/ltheory/commit/8ee8938e0) | 30 to 63 | [#1568](https://github.com/Limit-Theory-Redux/ltheory/issues/1568), [#1217](https://github.com/Limit-Theory-Redux/ltheory/issues/1217) |
| [weapon-sizes](effects/weapon-sizes) | 3 | 2026-12-27 | 2026-12-27 | [`613ee06db`](https://github.com/Limit-Theory-Redux/ltheory/commit/613ee06db) | 20 | [#1626](https://github.com/Limit-Theory-Redux/ltheory/issues/1626) |
| [gate-jump](effects/gate-jump) | 14 | 2026-12-26 | 2026-12-25 | [`4b382b2a1`](https://github.com/Limit-Theory-Redux/ltheory/commit/4b382b2a1) | 41 to 60 | [#1399](https://github.com/Limit-Theory-Redux/ltheory/issues/1399), [#1259](https://github.com/Limit-Theory-Redux/ltheory/issues/1259) |
| [air-burn](effects/air-burn) | 2 | 2026-12-25 | 2026-12-25 | [`3c5120312`](https://github.com/Limit-Theory-Redux/ltheory/commit/3c5120312) | 59 | [#1231](https://github.com/Limit-Theory-Redux/ltheory/issues/1231) |
| [plume-boost](effects/plume-boost) | 1 | 2026-12-25 | 2026-12-25 | [`1a0f42c9c`](https://github.com/Limit-Theory-Redux/ltheory/commit/1a0f42c9c) | 58 | [#1277](https://github.com/Limit-Theory-Redux/ltheory/issues/1277) |
| [still-dust](effects/still-dust) | 1 | 2026-12-25 | 2026-12-25 | [`f84fcc7a9`](https://github.com/Limit-Theory-Redux/ltheory/commit/f84fcc7a9) | 59 | [#1276](https://github.com/Limit-Theory-Redux/ltheory/issues/1276) |
| [belt-dust](effects/belt-dust) | 4 | 2026-12-24 | 2026-12-24 | [`524d41471`](https://github.com/Limit-Theory-Redux/ltheory/commit/524d41471) | 69 | [#1221](https://github.com/Limit-Theory-Redux/ltheory/issues/1221), [#1209](https://github.com/Limit-Theory-Redux/ltheory/issues/1209) |
| [explosions](effects/explosions) | 2 | 2026-12-24 | 2026-12-23 | [`f99fa4092`](https://github.com/Limit-Theory-Redux/ltheory/commit/f99fa4092) | 73 to 85 | [#1138](https://github.com/Limit-Theory-Redux/ltheory/issues/1138) |
| [impact-sparks](effects/impact-sparks) | 5 | 2026-12-24 | 2026-12-24 | [`869411824`](https://github.com/Limit-Theory-Redux/ltheory/commit/869411824) | 66 | [#1222](https://github.com/Limit-Theory-Redux/ltheory/issues/1222) |
| [ion-storms](effects/ion-storms) | 4 | 2026-12-24 | 2026-12-23 | [`528f70c49`](https://github.com/Limit-Theory-Redux/ltheory/commit/528f70c49) | 70 to 90 | [#1170](https://github.com/Limit-Theory-Redux/ltheory/issues/1170), [#1140](https://github.com/Limit-Theory-Redux/ltheory/issues/1140) |
| [lens-flares](effects/lens-flares) | 1 | 2026-12-24 | 2026-12-24 | [`bff1544c3`](https://github.com/Limit-Theory-Redux/ltheory/commit/bff1544c3) | 73 | [#1132](https://github.com/Limit-Theory-Redux/ltheory/issues/1132) |
| [dust-clouds](effects/dust-clouds) | 2 | 2026-12-23 | 2026-12-23 | [`6bd6417d5`](https://github.com/Limit-Theory-Redux/ltheory/commit/6bd6417d5) | 92 | [#1134](https://github.com/Limit-Theory-Redux/ltheory/issues/1134) |
| [exhausts](effects/exhausts) | 1 | 2026-12-23 | 2026-12-23 | [`3588c53b5`](https://github.com/Limit-Theory-Redux/ltheory/commit/3588c53b5) | 84 | [#1139](https://github.com/Limit-Theory-Redux/ltheory/issues/1139) |
| [jump](effects/jump) | 2 | 2026-12-23 | 2026-12-23 | ~[`5a6650018`](https://github.com/Limit-Theory-Redux/ltheory/commit/5a6650018) | 93 | [#1125](https://github.com/Limit-Theory-Redux/ltheory/issues/1125) |
| [shields-glare](effects/shields-glare) | 1 | 2026-12-23 | 2026-12-23 | [`b774e2560`](https://github.com/Limit-Theory-Redux/ltheory/commit/b774e2560) | 88 | [#1124](https://github.com/Limit-Theory-Redux/ltheory/issues/1124) |
| [shields-lights](effects/shields-lights) | 1 | 2026-12-23 | 2026-12-23 | ~[`b32cc4941`](https://github.com/Limit-Theory-Redux/ltheory/commit/b32cc4941) | 92 | [#1124](https://github.com/Limit-Theory-Redux/ltheory/issues/1124) |
| [shields](effects/shields) | 3 | 2026-12-23 | 2026-12-23 | [`b774e2560`](https://github.com/Limit-Theory-Redux/ltheory/commit/b774e2560) | 88 to 93 | [#1124](https://github.com/Limit-Theory-Redux/ltheory/issues/1124) |
| [space-dust](effects/space-dust) | 1 | 2026-12-23 | 2026-12-23 | ~[`06f2a3d68`](https://github.com/Limit-Theory-Redux/ltheory/commit/06f2a3d68) | 93 | [#1122](https://github.com/Limit-Theory-Redux/ltheory/issues/1122) |
| [weapons](effects/weapons) | 1 | 2026-12-23 | 2026-12-23 | [`3588c53b5`](https://github.com/Limit-Theory-Redux/ltheory/commit/3588c53b5) | 84 | [#1137](https://github.com/Limit-Theory-Redux/ltheory/issues/1137) |

## rendering

Exposure, shadows, haze, antialiasing: what the renderer does to every scene

| Work | Pictures | Newest | Oldest | Game commit (newest) | Changes since | PR |
|---|---|---|---|---|---|---|
| [planet-haze](rendering/planet-haze) | 1 | 2026-12-27 | 2026-12-27 | [`9ad938762`](https://github.com/Limit-Theory-Redux/ltheory/commit/9ad938762) | 34 | [#1544](https://github.com/Limit-Theory-Redux/ltheory/issues/1544) |
| [flare-occlusion](rendering/flare-occlusion) | 8 | 2026-12-26 | 2026-12-26 | [`a5dfc02bf`](https://github.com/Limit-Theory-Redux/ltheory/commit/a5dfc02bf) | 44 | [#1410](https://github.com/Limit-Theory-Redux/ltheory/issues/1410) |
| [belt-cull](rendering/belt-cull) | 2 | 2026-12-24 | 2026-12-24 | [`8bf281bf0`](https://github.com/Limit-Theory-Redux/ltheory/commit/8bf281bf0) | 95 | [#1163](https://github.com/Limit-Theory-Redux/ltheory/issues/1163) |
| [fog-detail](rendering/fog-detail) | 2 | 2026-12-24 | 2026-12-24 | [`eab2a4157`](https://github.com/Limit-Theory-Redux/ltheory/commit/eab2a4157) | 69 | [#1197](https://github.com/Limit-Theory-Redux/ltheory/issues/1197) |
| [planet-surfaces](rendering/planet-surfaces) | 1 | 2026-12-24 | 2026-12-24 | [`a6fe244f6`](https://github.com/Limit-Theory-Redux/ltheory/commit/a6fe244f6) | 66 | [#1210](https://github.com/Limit-Theory-Redux/ltheory/issues/1210) |
| [render-resolution](rendering/render-resolution) | 4 | 2026-12-24 | 2026-12-24 | [`757a5e9d3`](https://github.com/Limit-Theory-Redux/ltheory/commit/757a5e9d3) | 79 | [#1190](https://github.com/Limit-Theory-Redux/ltheory/issues/1190), [#1077](https://github.com/Limit-Theory-Redux/ltheory/issues/1077) |
| [scene-depth](rendering/scene-depth) | 4 | 2026-12-24 | 2026-12-24 | [`32c0de059`](https://github.com/Limit-Theory-Redux/ltheory/commit/32c0de059) | 78 | [#1185](https://github.com/Limit-Theory-Redux/ltheory/issues/1185) |
| [space-exposure](rendering/space-exposure) | 4 | 2026-12-24 | 2026-12-24 | [`9a83d34a9`](https://github.com/Limit-Theory-Redux/ltheory/commit/9a83d34a9) | 94 | [#1168](https://github.com/Limit-Theory-Redux/ltheory/issues/1168) |
| [local-exposure](rendering/local-exposure) | 17 | 2026-12-23 | 2026-12-21 | ~[`30ad0a3c6`](https://github.com/Limit-Theory-Redux/ltheory/commit/30ad0a3c6) | 119 to 122 | [#1084](https://github.com/Limit-Theory-Redux/ltheory/issues/1084) |
| [antialias-small-outlines](rendering/antialias-small-outlines) | 2 | 2026-12-22 | 2026-12-22 | ~[`29af496b3`](https://github.com/Limit-Theory-Redux/ltheory/commit/29af496b3) | 121 | [#1098](https://github.com/Limit-Theory-Redux/ltheory/issues/1098) |
| [space-haze](rendering/space-haze) | 1 | 2026-12-22 | 2026-12-22 | ~[`4fde9aaa3`](https://github.com/Limit-Theory-Redux/ltheory/commit/4fde9aaa3) | 122 | [#1116](https://github.com/Limit-Theory-Redux/ltheory/issues/1116) |
| [auto-exposure](rendering/auto-exposure) | 12 | 2026-12-15 | 2026-12-15 | ~[`c9652f243`](https://github.com/Limit-Theory-Redux/ltheory/commit/c9652f243) | 137 | [#833](https://github.com/Limit-Theory-Redux/ltheory/issues/833) |
| [star-shadow-maps](rendering/star-shadow-maps) | 5 | 2026-12-01 | 2026-12-01 | ~[`58b625234`](https://github.com/Limit-Theory-Redux/ltheory/commit/58b625234) | 221 | [#465](https://github.com/Limit-Theory-Redux/ltheory/issues/465) |
| [volumetric-shadow-shafts](rendering/volumetric-shadow-shafts) | 7 | 2026-12-01 | 2026-12-01 | ~[`7659a0022`](https://github.com/Limit-Theory-Redux/ltheory/commit/7659a0022) | 228 to 239 | [#468](https://github.com/Limit-Theory-Redux/ltheory/issues/468) |

## ships-stations

Ships, stations, asteroids and gates

| Work | Pictures | Newest | Oldest | Game commit (newest) | Changes since | PR |
|---|---|---|---|---|---|---|
| [berth-lights](ships-stations/berth-lights) | 1 | 2026-12-27 | 2026-12-27 | [`138a39601`](https://github.com/Limit-Theory-Redux/ltheory/commit/138a39601) | 59 | [#1450](https://github.com/Limit-Theory-Redux/ltheory/issues/1450) |
| [building-depot](ships-stations/building-depot) | 2 | 2026-12-27 | 2026-12-27 | [`6cc2c2831`](https://github.com/Limit-Theory-Redux/ltheory/commit/6cc2c2831) | 48 to 57 | [#1510](https://github.com/Limit-Theory-Redux/ltheory/issues/1510) |
| [dreadnought](ships-stations/dreadnought) | 11 | 2026-12-27 | 2026-12-26 | [`63226eb91`](https://github.com/Limit-Theory-Redux/ltheory/commit/63226eb91) | 50 to 52 | [#1449](https://github.com/Limit-Theory-Redux/ltheory/issues/1449), [#1388](https://github.com/Limit-Theory-Redux/ltheory/issues/1388) |
| [pirate-dens](ships-stations/pirate-dens) | 2 | 2026-12-27 | 2026-12-27 | [`bc4e45f6d`](https://github.com/Limit-Theory-Redux/ltheory/commit/bc4e45f6d) | 44 | [#1537](https://github.com/Limit-Theory-Redux/ltheory/issues/1537) |
| [warship-classes](ships-stations/warship-classes) | 3 | 2026-12-27 | 2026-12-27 | [`41f06bd3b`](https://github.com/Limit-Theory-Redux/ltheory/commit/41f06bd3b) | 39 to 47 | [#1475](https://github.com/Limit-Theory-Redux/ltheory/issues/1475), [#1389](https://github.com/Limit-Theory-Redux/ltheory/issues/1389) |
| [berth-holograms](ships-stations/berth-holograms) | 3 | 2026-12-26 | 2026-12-26 | [`d04621921`](https://github.com/Limit-Theory-Redux/ltheory/commit/d04621921) | 60 | [#1421](https://github.com/Limit-Theory-Redux/ltheory/issues/1421) |
| [heavy-flight](ships-stations/heavy-flight) | 1 | 2026-12-26 | 2026-12-26 | [`420b4f0f3`](https://github.com/Limit-Theory-Redux/ltheory/commit/420b4f0f3) | 60 | [#1418](https://github.com/Limit-Theory-Redux/ltheory/issues/1418) |
| [home-fleets](ships-stations/home-fleets) | 4 | 2026-12-26 | 2026-12-26 | [`1372e9793`](https://github.com/Limit-Theory-Redux/ltheory/commit/1372e9793) | 60 | [#1280](https://github.com/Limit-Theory-Redux/ltheory/issues/1280) |
| [station-building](ships-stations/station-building) | 3 | 2026-12-26 | 2026-12-26 | [`03b92c537`](https://github.com/Limit-Theory-Redux/ltheory/commit/03b92c537) | 61 | [#1357](https://github.com/Limit-Theory-Redux/ltheory/issues/1357) |
| [asteroid-bases](ships-stations/asteroid-bases) | 3 | 2026-12-24 | 2026-12-24 | [`2ef6cffe0`](https://github.com/Limit-Theory-Redux/ltheory/commit/2ef6cffe0) | 89 | [#1193](https://github.com/Limit-Theory-Redux/ltheory/issues/1193) |
| [ships](ships-stations/ships) | 3 | 2026-12-24 | 2026-12-23 | [`8cfbc17a1`](https://github.com/Limit-Theory-Redux/ltheory/commit/8cfbc17a1) | 121 to 132 | [#1158](https://github.com/Limit-Theory-Redux/ltheory/issues/1158), [#1151](https://github.com/Limit-Theory-Redux/ltheory/issues/1151) |
| [stations](ships-stations/stations) | 27 | 2026-12-24 | 2026-12-21 | [`8cfbc17a1`](https://github.com/Limit-Theory-Redux/ltheory/commit/8cfbc17a1) | 121 to 161 | [#1158](https://github.com/Limit-Theory-Redux/ltheory/issues/1158), [#1093](https://github.com/Limit-Theory-Redux/ltheory/issues/1093), [#1086](https://github.com/Limit-Theory-Redux/ltheory/issues/1086), [#1082](https://github.com/Limit-Theory-Redux/ltheory/issues/1082) |
| [asteroids](ships-stations/asteroids) | 5 | 2026-12-23 | 2026-12-22 | [`08bcb5c77`](https://github.com/Limit-Theory-Redux/ltheory/commit/08bcb5c77) | 137 to 160 | [#1118](https://github.com/Limit-Theory-Redux/ltheory/issues/1118) |
| [scale-chart](ships-stations/scale-chart) | 2 | 2026-12-22 | 2026-12-20 | ~[`8160b3d3d`](https://github.com/Limit-Theory-Redux/ltheory/commit/8160b3d3d) | 162 | [#1006](https://github.com/Limit-Theory-Redux/ltheory/issues/1006), [#1005](https://github.com/Limit-Theory-Redux/ltheory/issues/1005) |
| [big-ships](ships-stations/big-ships) | 31 | 2026-12-17 | 2026-12-16 | ~[`f1964dbec`](https://github.com/Limit-Theory-Redux/ltheory/commit/f1964dbec) | 184 to 199 | [#949](https://github.com/Limit-Theory-Redux/ltheory/issues/949), [#886](https://github.com/Limit-Theory-Redux/ltheory/issues/886), [#873](https://github.com/Limit-Theory-Redux/ltheory/issues/873), [#866](https://github.com/Limit-Theory-Redux/ltheory/issues/866), [#864](https://github.com/Limit-Theory-Redux/ltheory/issues/864), [#863](https://github.com/Limit-Theory-Redux/ltheory/issues/863), [#862](https://github.com/Limit-Theory-Redux/ltheory/issues/862), [#857](https://github.com/Limit-Theory-Redux/ltheory/issues/857), [#853](https://github.com/Limit-Theory-Redux/ltheory/issues/853) |

## interface

Map, menus, HUD

| Work | Pictures | Newest | Oldest | Game commit (newest) | Changes since | PR |
|---|---|---|---|---|---|---|
| [diplomacy-talk](interface/diplomacy-talk) | 4 | 2026-12-28 | 2026-12-28 | [`673e27d84`](https://github.com/Limit-Theory-Redux/ltheory/commit/673e27d84) | 6 | [#1683](https://github.com/Limit-Theory-Redux/ltheory/issues/1683) |
| [hud-settings](interface/hud-settings) | 5 | 2026-12-28 | 2026-12-28 | [`dfd739e64`](https://github.com/Limit-Theory-Redux/ltheory/commit/dfd739e64) | 9 to 11 | [#1681](https://github.com/Limit-Theory-Redux/ltheory/issues/1681) |
| [command-battles](interface/command-battles) | 4 | 2026-12-27 | 2026-12-27 | [`5e5d06c4e`](https://github.com/Limit-Theory-Redux/ltheory/commit/5e5d06c4e) | 79 | [#1577](https://github.com/Limit-Theory-Redux/ltheory/issues/1577) |
| [command-screen](interface/command-screen) | 6 | 2026-12-27 | 2026-12-27 | [`55090c112`](https://github.com/Limit-Theory-Redux/ltheory/commit/55090c112) | 79 | [#1576](https://github.com/Limit-Theory-Redux/ltheory/issues/1576) |
| [debug-menu-tools](interface/debug-menu-tools) | 9 | 2026-12-27 | 2026-12-27 | [`9f7dcb498`](https://github.com/Limit-Theory-Redux/ltheory/commit/9f7dcb498) | 85 | [#1552](https://github.com/Limit-Theory-Redux/ltheory/issues/1552) |
| [debug-menu](interface/debug-menu) | 5 | 2026-12-27 | 2026-12-27 | [`c20ddb806`](https://github.com/Limit-Theory-Redux/ltheory/commit/c20ddb806) | 86 | [#1542](https://github.com/Limit-Theory-Redux/ltheory/issues/1542) |
| [first-hour](interface/first-hour) | 6 | 2026-12-27 | 2026-12-27 | [`bc4e45f6d`](https://github.com/Limit-Theory-Redux/ltheory/commit/bc4e45f6d) | 88 to 91 | [#1527](https://github.com/Limit-Theory-Redux/ltheory/issues/1527), [#1526](https://github.com/Limit-Theory-Redux/ltheory/issues/1526), [#1525](https://github.com/Limit-Theory-Redux/ltheory/issues/1525) |
| [go-on-as-someone-else](interface/go-on-as-someone-else) | 5 | 2026-12-27 | 2026-12-27 | [`7e59d2bbe`](https://github.com/Limit-Theory-Redux/ltheory/commit/7e59d2bbe) | 58 | [#1649](https://github.com/Limit-Theory-Redux/ltheory/issues/1649) |
| [map-bugs](interface/map-bugs) | 10 | 2026-12-27 | 2026-12-27 | [`1cf392dad`](https://github.com/Limit-Theory-Redux/ltheory/commit/1cf392dad) | 105 | [#1488](https://github.com/Limit-Theory-Redux/ltheory/issues/1488) |
| [map-lines](interface/map-lines) | 2 | 2026-12-27 | 2026-12-27 | [`40c0cae97`](https://github.com/Limit-Theory-Redux/ltheory/commit/40c0cae97) | 90 | [#1535](https://github.com/Limit-Theory-Redux/ltheory/issues/1535) |
| [menu-credits](interface/menu-credits) | 9 | 2026-12-27 | 2026-12-27 | [`43dc8549a`](https://github.com/Limit-Theory-Redux/ltheory/commit/43dc8549a) | 83 to 84 | [#1565](https://github.com/Limit-Theory-Redux/ltheory/issues/1565) |
| [menu-pick-and-seed](interface/menu-pick-and-seed) | 4 | 2026-12-27 | 2026-12-27 | [`e7cfbb855`](https://github.com/Limit-Theory-Redux/ltheory/commit/e7cfbb855) | 61 to 68 | [#1629](https://github.com/Limit-Theory-Redux/ltheory/issues/1629) |
| [own-station](interface/own-station) | 6 | 2026-12-27 | 2026-12-27 | [`70a5f578b`](https://github.com/Limit-Theory-Redux/ltheory/commit/70a5f578b) | 103 | [#1474](https://github.com/Limit-Theory-Redux/ltheory/issues/1474) |
| [photo-contract](interface/photo-contract) | 7 | 2026-12-27 | 2026-12-27 | [`f6e06489e`](https://github.com/Limit-Theory-Redux/ltheory/commit/f6e06489e) | 72 | [#1607](https://github.com/Limit-Theory-Redux/ltheory/issues/1607), [#1600](https://github.com/Limit-Theory-Redux/ltheory/issues/1600) |
| [photo-looks-and-light](interface/photo-looks-and-light) | 13 | 2026-12-27 | 2026-12-26 | [`0f05ec456`](https://github.com/Limit-Theory-Redux/ltheory/commit/0f05ec456) | 73 to 118 | [#1561](https://github.com/Limit-Theory-Redux/ltheory/issues/1561), [#1430](https://github.com/Limit-Theory-Redux/ltheory/issues/1430) |
| [photo-room](interface/photo-room) | 3 | 2026-12-27 | 2026-12-27 | [`76c1e7049`](https://github.com/Limit-Theory-Redux/ltheory/commit/76c1e7049) | 63 | [#1621](https://github.com/Limit-Theory-Redux/ltheory/issues/1621) |
| [screen-setup](interface/screen-setup) | 3 | 2026-12-27 | 2026-12-27 | [`f60c66ef8`](https://github.com/Limit-Theory-Redux/ltheory/commit/f60c66ef8) | 59 | [#1651](https://github.com/Limit-Theory-Redux/ltheory/issues/1651) |
| [settings-previews](interface/settings-previews) | 4 | 2026-12-27 | 2026-12-27 | [`5a25427e4`](https://github.com/Limit-Theory-Redux/ltheory/commit/5a25427e4) | 60 | [#1650](https://github.com/Limit-Theory-Redux/ltheory/issues/1650) |
| [tactical-close](interface/tactical-close) | 9 | 2026-12-27 | 2026-12-27 | [`ba269bcc2`](https://github.com/Limit-Theory-Redux/ltheory/commit/ba269bcc2) | 69 | [#1642](https://github.com/Limit-Theory-Redux/ltheory/issues/1642) |
| [enter-screen](interface/enter-screen) | 4 | 2026-12-26 | 2026-12-26 | [`30a7773f9`](https://github.com/Limit-Theory-Redux/ltheory/commit/30a7773f9) | 137 | [#661](https://github.com/Limit-Theory-Redux/ltheory/issues/661) |
| [history-legends](interface/history-legends) | 4 | 2026-12-26 | 2026-12-26 | [`9c601f5df`](https://github.com/Limit-Theory-Redux/ltheory/commit/9c601f5df) | 144 | [#1338](https://github.com/Limit-Theory-Redux/ltheory/issues/1338) |
| [hud-icons](interface/hud-icons) | 1 | 2026-12-26 | 2026-12-26 | [`fdaee81a0`](https://github.com/Limit-Theory-Redux/ltheory/commit/fdaee81a0) | 123 | [#1401](https://github.com/Limit-Theory-Redux/ltheory/issues/1401) |
| [intel-broker](interface/intel-broker) | 3 | 2026-12-26 | 2026-12-26 | [`8dc1da90d`](https://github.com/Limit-Theory-Redux/ltheory/commit/8dc1da90d) | 132 | [#1365](https://github.com/Limit-Theory-Redux/ltheory/issues/1365) |
| [live-editing](interface/live-editing) | 2 | 2026-12-26 | 2026-12-26 | [`bd7e49e8e`](https://github.com/Limit-Theory-Redux/ltheory/commit/bd7e49e8e) | 125 | [#1396](https://github.com/Limit-Theory-Redux/ltheory/issues/1396) |
| [mission-cards](interface/mission-cards) | 1 | 2026-12-26 | 2026-12-26 | [`7502ed72f`](https://github.com/Limit-Theory-Redux/ltheory/commit/7502ed72f) | 123 | [#1403](https://github.com/Limit-Theory-Redux/ltheory/issues/1403) |
| [remembered-systems](interface/remembered-systems) | 1 | 2026-12-26 | 2026-12-26 | [`445e40b79`](https://github.com/Limit-Theory-Redux/ltheory/commit/445e40b79) | 141 | [#1359](https://github.com/Limit-Theory-Redux/ltheory/issues/1359) |
| [reported-bugs-2](interface/reported-bugs-2) | 3 | 2026-12-26 | 2026-12-26 | [`76332bcc2`](https://github.com/Limit-Theory-Redux/ltheory/commit/76332bcc2) | 108 | [#1448](https://github.com/Limit-Theory-Redux/ltheory/issues/1448) |
| [set-speed](interface/set-speed) | 3 | 2026-12-26 | 2026-12-26 | [`8c7fb011a`](https://github.com/Limit-Theory-Redux/ltheory/commit/8c7fb011a) | 140 | [#1362](https://github.com/Limit-Theory-Redux/ltheory/issues/1362) |
| [ship-scan](interface/ship-scan) | 4 | 2026-12-26 | 2026-12-26 | [`4351a6498`](https://github.com/Limit-Theory-Redux/ltheory/commit/4351a6498) | 134 | [#1055](https://github.com/Limit-Theory-Redux/ltheory/issues/1055) |
| [battles-on-maps](interface/battles-on-maps) | 2 | 2026-12-25 | 2026-12-25 | [`711d2e677`](https://github.com/Limit-Theory-Redux/ltheory/commit/711d2e677) | 177 | [#1227](https://github.com/Limit-Theory-Redux/ltheory/issues/1227) |
| [fly-own-ships](interface/fly-own-ships) | 5 | 2026-12-25 | 2026-12-25 | [`f9a6ee5b5`](https://github.com/Limit-Theory-Redux/ltheory/commit/f9a6ee5b5) | 148 | [#1323](https://github.com/Limit-Theory-Redux/ltheory/issues/1323) |
| [hot-reload](interface/hot-reload) | 2 | 2026-12-25 | 2026-12-25 | [`8331d82eb`](https://github.com/Limit-Theory-Redux/ltheory/commit/8331d82eb) | 178 | [#1267](https://github.com/Limit-Theory-Redux/ltheory/issues/1267) |
| [intro-and-menus](interface/intro-and-menus) | 12 | 2026-12-25 | 2026-12-25 | [`255e1eada`](https://github.com/Limit-Theory-Redux/ltheory/commit/255e1eada) | 160 to 161 | [#1292](https://github.com/Limit-Theory-Redux/ltheory/issues/1292), [#1268](https://github.com/Limit-Theory-Redux/ltheory/issues/1268) |
| [mining-belts](interface/mining-belts) | 1 | 2026-12-25 | 2026-12-25 | [`9a22dd125`](https://github.com/Limit-Theory-Redux/ltheory/commit/9a22dd125) | 152 | [#1308](https://github.com/Limit-Theory-Redux/ltheory/issues/1308) |
| [pirate-realms](interface/pirate-realms) | 5 | 2026-12-25 | 2026-12-25 | [`6deb630c4`](https://github.com/Limit-Theory-Redux/ltheory/commit/6deb630c4) | 145 | [#884](https://github.com/Limit-Theory-Redux/ltheory/issues/884) |
| [places-in-view](interface/places-in-view) | 4 | 2026-12-25 | 2026-12-24 | [`17539dd31`](https://github.com/Limit-Theory-Redux/ltheory/commit/17539dd31) | 174 to 178 | [#1253](https://github.com/Limit-Theory-Redux/ltheory/issues/1253), [#1223](https://github.com/Limit-Theory-Redux/ltheory/issues/1223) |
| [raid-calls](interface/raid-calls) | 1 | 2026-12-25 | 2026-12-25 | [`931fbc9e6`](https://github.com/Limit-Theory-Redux/ltheory/commit/931fbc9e6) | 177 | [#1226](https://github.com/Limit-Theory-Redux/ltheory/issues/1226) |
| [rescue](interface/rescue) | 1 | 2026-12-25 | 2026-12-25 | [`3b5971e53`](https://github.com/Limit-Theory-Redux/ltheory/commit/3b5971e53) | 152 | [#1314](https://github.com/Limit-Theory-Redux/ltheory/issues/1314) |
| [station-view](interface/station-view) | 9 | 2026-12-25 | 2026-12-25 | [`971ae98e5`](https://github.com/Limit-Theory-Redux/ltheory/commit/971ae98e5) | 157 | [#1275](https://github.com/Limit-Theory-Redux/ltheory/issues/1275) |
| [surrender](interface/surrender) | 2 | 2026-12-25 | 2026-12-25 | [`ef6076ded`](https://github.com/Limit-Theory-Redux/ltheory/commit/ef6076ded) | 152 | [#1315](https://github.com/Limit-Theory-Redux/ltheory/issues/1315) |
| [war-fleets](interface/war-fleets) | 1 | 2026-12-25 | 2026-12-25 | [`e8b5248dd`](https://github.com/Limit-Theory-Redux/ltheory/commit/e8b5248dd) | 172 | [#1286](https://github.com/Limit-Theory-Redux/ltheory/issues/1286) |
| [map-asteroids](interface/map-asteroids) | 10 | 2026-12-24 | 2026-12-24 | [`d7ce2ca74`](https://github.com/Limit-Theory-Redux/ltheory/commit/d7ce2ca74) | 199 | [#1155](https://github.com/Limit-Theory-Redux/ltheory/issues/1155) |
| [map-ore-zones](interface/map-ore-zones) | 3 | 2026-12-24 | 2026-12-24 | [`9a2eab3b4`](https://github.com/Limit-Theory-Redux/ltheory/commit/9a2eab3b4) | 176 | [#1256](https://github.com/Limit-Theory-Redux/ltheory/issues/1256) |
| [map-pick](interface/map-pick) | 3 | 2026-12-24 | 2026-12-24 | [`945f6b936`](https://github.com/Limit-Theory-Redux/ltheory/commit/945f6b936) | 199 | [#1075](https://github.com/Limit-Theory-Redux/ltheory/issues/1075) |
| [mining-find](interface/mining-find) | 4 | 2026-12-24 | 2026-12-24 | [`06b78106e`](https://github.com/Limit-Theory-Redux/ltheory/commit/06b78106e) | 178 | [#1244](https://github.com/Limit-Theory-Redux/ltheory/issues/1244) |
| [mining-scan-view](interface/mining-scan-view) | 2 | 2026-12-24 | 2026-12-24 | [`5041affae`](https://github.com/Limit-Theory-Redux/ltheory/commit/5041affae) | 176 | [#1257](https://github.com/Limit-Theory-Redux/ltheory/issues/1257) |
| [panel-fading](interface/panel-fading) | 2 | 2026-12-24 | 2026-12-24 | [`357d8c604`](https://github.com/Limit-Theory-Redux/ltheory/commit/357d8c604) | 180 | [#1245](https://github.com/Limit-Theory-Redux/ltheory/issues/1245) |
| [radio-calls](interface/radio-calls) | 2 | 2026-12-24 | 2026-12-24 | [`8e372f666`](https://github.com/Limit-Theory-Redux/ltheory/commit/8e372f666) | 177 | [#768](https://github.com/Limit-Theory-Redux/ltheory/issues/768) |
| [ships-on-hud](interface/ships-on-hud) | 1 | 2026-12-24 | 2026-12-24 | [`52108acd4`](https://github.com/Limit-Theory-Redux/ltheory/commit/52108acd4) | 180 | [#1224](https://github.com/Limit-Theory-Redux/ltheory/issues/1224) |
| [sim-pace](interface/sim-pace) | 3 | 2026-12-24 | 2026-12-24 | [`8b9cc1610`](https://github.com/Limit-Theory-Redux/ltheory/commit/8b9cc1610) | 180 | [#1215](https://github.com/Limit-Theory-Redux/ltheory/issues/1215), [#1212](https://github.com/Limit-Theory-Redux/ltheory/issues/1212) |
| [target-crew](interface/target-crew) | 2 | 2026-12-24 | 2026-12-24 | [`0226d30b1`](https://github.com/Limit-Theory-Redux/ltheory/commit/0226d30b1) | 179 | [#1225](https://github.com/Limit-Theory-Redux/ltheory/issues/1225) |
| [fleet-commands](interface/fleet-commands) | 4 | 2026-12-17 | 2026-12-16 | ~[`facebbfad`](https://github.com/Limit-Theory-Redux/ltheory/commit/facebbfad) | 250 to 253 | [#929](https://github.com/Limit-Theory-Redux/ltheory/issues/929), [#888](https://github.com/Limit-Theory-Redux/ltheory/issues/888) |
