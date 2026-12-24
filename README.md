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
| [ground-detail](planets/ground-detail) | 7 | 2026-12-24 | 2026-12-24 | [`c5b6a3e49`](https://github.com/Limit-Theory-Redux/ltheory/commit/c5b6a3e49) | 4 | [#1179](https://github.com/Limit-Theory-Redux/ltheory/issues/1179) |
| [ring-shadow-light](planets/ring-shadow-light) | 4 | 2026-12-24 | 2026-12-24 | [`2b1c31ce6`](https://github.com/Limit-Theory-Redux/ltheory/commit/2b1c31ce6) | 4 to 13 | [#1173](https://github.com/Limit-Theory-Redux/ltheory/issues/1173) |
| [snow](planets/snow) | 4 | 2026-12-24 | 2026-12-24 | [`4f36f5a18`](https://github.com/Limit-Theory-Redux/ltheory/commit/4f36f5a18) | 20 to 22 | [#1156](https://github.com/Limit-Theory-Redux/ltheory/issues/1156) |
| [stars](planets/stars) | 1 | 2026-12-24 | 2026-12-24 | [`7ee4d2c49`](https://github.com/Limit-Theory-Redux/ltheory/commit/7ee4d2c49) | 13 | [#1131](https://github.com/Limit-Theory-Redux/ltheory/issues/1131) |
| [vegetation](planets/vegetation) | 4 | 2026-12-24 | 2026-12-24 | [`809dea1b6`](https://github.com/Limit-Theory-Redux/ltheory/commit/809dea1b6) | 4 | [#1184](https://github.com/Limit-Theory-Redux/ltheory/issues/1184) |
| [worlds](planets/worlds) | 5 | 2026-12-23 | 2026-12-23 | [`d71f0d14d`](https://github.com/Limit-Theory-Redux/ltheory/commit/d71f0d14d) | 32 | [#1153](https://github.com/Limit-Theory-Redux/ltheory/issues/1153) |
| [air](planets/air) | 2 | 2026-12-22 | 2026-12-22 | ~[`97d7e3e17`](https://github.com/Limit-Theory-Redux/ltheory/commit/97d7e3e17) | 86 | [#1099](https://github.com/Limit-Theory-Redux/ltheory/issues/1099) |
| [rocks](planets/rocks) | 2 | 2026-12-22 | 2026-12-22 | ~[`c33cc7a98`](https://github.com/Limit-Theory-Redux/ltheory/commit/c33cc7a98) | 78 | [#1100](https://github.com/Limit-Theory-Redux/ltheory/issues/1100) |
| [starlight](planets/starlight) | 1 | 2026-12-22 | 2026-12-22 | ~[`00f614fb0`](https://github.com/Limit-Theory-Redux/ltheory/commit/00f614fb0) | 55 | [#1109](https://github.com/Limit-Theory-Redux/ltheory/issues/1109) |
| [terrain-sawtooth](planets/terrain-sawtooth) | 1 | 2026-12-22 | 2026-12-22 | ~[`05848b705`](https://github.com/Limit-Theory-Redux/ltheory/commit/05848b705) | 94 | [#1096](https://github.com/Limit-Theory-Redux/ltheory/issues/1096) |
| [weather](planets/weather) | 3 | 2026-12-22 | 2026-12-22 | ~[`ef0b277eb`](https://github.com/Limit-Theory-Redux/ltheory/commit/ef0b277eb) | 63 to 67 | [#1102](https://github.com/Limit-Theory-Redux/ltheory/issues/1102) |
| [bounce-light](planets/bounce-light) | 20 | 2026-12-21 | 2026-12-21 | ~[`05848b705`](https://github.com/Limit-Theory-Redux/ltheory/commit/05848b705) | 94 | [#1087](https://github.com/Limit-Theory-Redux/ltheory/issues/1087) |
| [sky-visibility](planets/sky-visibility) | 20 | 2026-12-21 | 2026-12-21 | ~[`1772c8a7f`](https://github.com/Limit-Theory-Redux/ltheory/commit/1772c8a7f) | 90 | [#1092](https://github.com/Limit-Theory-Redux/ltheory/issues/1092) |

## effects

Weapons, shields, explosions, exhausts, travel effects, dust and storms

| Work | Pictures | Newest | Oldest | Game commit (newest) | Changes since | PR |
|---|---|---|---|---|---|---|
| [explosions](effects/explosions) | 2 | 2026-12-24 | 2026-12-23 | [`f99fa4092`](https://github.com/Limit-Theory-Redux/ltheory/commit/f99fa4092) | 2 to 14 | [#1138](https://github.com/Limit-Theory-Redux/ltheory/issues/1138) |
| [ion-storms](effects/ion-storms) | 4 | 2026-12-24 | 2026-12-23 | [`528f70c49`](https://github.com/Limit-Theory-Redux/ltheory/commit/528f70c49) | 1 to 19 | [#1170](https://github.com/Limit-Theory-Redux/ltheory/issues/1170), [#1140](https://github.com/Limit-Theory-Redux/ltheory/issues/1140) |
| [lens-flares](effects/lens-flares) | 1 | 2026-12-24 | 2026-12-24 | [`bff1544c3`](https://github.com/Limit-Theory-Redux/ltheory/commit/bff1544c3) | 2 | [#1132](https://github.com/Limit-Theory-Redux/ltheory/issues/1132) |
| [dust-clouds](effects/dust-clouds) | 2 | 2026-12-23 | 2026-12-23 | [`6bd6417d5`](https://github.com/Limit-Theory-Redux/ltheory/commit/6bd6417d5) | 21 | [#1134](https://github.com/Limit-Theory-Redux/ltheory/issues/1134) |
| [exhausts](effects/exhausts) | 1 | 2026-12-23 | 2026-12-23 | [`3588c53b5`](https://github.com/Limit-Theory-Redux/ltheory/commit/3588c53b5) | 13 | [#1139](https://github.com/Limit-Theory-Redux/ltheory/issues/1139) |
| [jump](effects/jump) | 2 | 2026-12-23 | 2026-12-23 | ~[`5a6650018`](https://github.com/Limit-Theory-Redux/ltheory/commit/5a6650018) | 22 | [#1125](https://github.com/Limit-Theory-Redux/ltheory/issues/1125) |
| [shields-glare](effects/shields-glare) | 1 | 2026-12-23 | 2026-12-23 | [`b774e2560`](https://github.com/Limit-Theory-Redux/ltheory/commit/b774e2560) | 17 | [#1124](https://github.com/Limit-Theory-Redux/ltheory/issues/1124) |
| [shields-lights](effects/shields-lights) | 1 | 2026-12-23 | 2026-12-23 | ~[`b32cc4941`](https://github.com/Limit-Theory-Redux/ltheory/commit/b32cc4941) | 21 | [#1124](https://github.com/Limit-Theory-Redux/ltheory/issues/1124) |
| [shields](effects/shields) | 3 | 2026-12-23 | 2026-12-23 | [`b774e2560`](https://github.com/Limit-Theory-Redux/ltheory/commit/b774e2560) | 17 to 22 | [#1124](https://github.com/Limit-Theory-Redux/ltheory/issues/1124) |
| [space-dust](effects/space-dust) | 1 | 2026-12-23 | 2026-12-23 | ~[`06f2a3d68`](https://github.com/Limit-Theory-Redux/ltheory/commit/06f2a3d68) | 22 | [#1122](https://github.com/Limit-Theory-Redux/ltheory/issues/1122) |
| [weapons](effects/weapons) | 1 | 2026-12-23 | 2026-12-23 | [`3588c53b5`](https://github.com/Limit-Theory-Redux/ltheory/commit/3588c53b5) | 13 | [#1137](https://github.com/Limit-Theory-Redux/ltheory/issues/1137) |

## rendering

Exposure, shadows, haze, antialiasing: what the renderer does to every scene

| Work | Pictures | Newest | Oldest | Game commit (newest) | Changes since | PR |
|---|---|---|---|---|---|---|
| [belt-cull](rendering/belt-cull) | 2 | 2026-12-24 | 2026-12-24 | [`8bf281bf0`](https://github.com/Limit-Theory-Redux/ltheory/commit/8bf281bf0) | 19 | [#1163](https://github.com/Limit-Theory-Redux/ltheory/issues/1163) |
| [render-resolution](rendering/render-resolution) | 4 | 2026-12-24 | 2026-12-24 | [`757a5e9d3`](https://github.com/Limit-Theory-Redux/ltheory/commit/757a5e9d3) | 3 | [#1190](https://github.com/Limit-Theory-Redux/ltheory/issues/1190), [#1077](https://github.com/Limit-Theory-Redux/ltheory/issues/1077) |
| [scene-depth](rendering/scene-depth) | 4 | 2026-12-24 | 2026-12-24 | [`32c0de059`](https://github.com/Limit-Theory-Redux/ltheory/commit/32c0de059) | 2 | [#1185](https://github.com/Limit-Theory-Redux/ltheory/issues/1185) |
| [space-exposure](rendering/space-exposure) | 4 | 2026-12-24 | 2026-12-24 | [`9a83d34a9`](https://github.com/Limit-Theory-Redux/ltheory/commit/9a83d34a9) | 18 | [#1168](https://github.com/Limit-Theory-Redux/ltheory/issues/1168) |
| [local-exposure](rendering/local-exposure) | 17 | 2026-12-23 | 2026-12-21 | ~[`30ad0a3c6`](https://github.com/Limit-Theory-Redux/ltheory/commit/30ad0a3c6) | 43 to 46 | [#1084](https://github.com/Limit-Theory-Redux/ltheory/issues/1084) |
| [antialias-small-outlines](rendering/antialias-small-outlines) | 2 | 2026-12-22 | 2026-12-22 | ~[`29af496b3`](https://github.com/Limit-Theory-Redux/ltheory/commit/29af496b3) | 45 | [#1098](https://github.com/Limit-Theory-Redux/ltheory/issues/1098) |
| [space-haze](rendering/space-haze) | 1 | 2026-12-22 | 2026-12-22 | ~[`4fde9aaa3`](https://github.com/Limit-Theory-Redux/ltheory/commit/4fde9aaa3) | 46 | [#1116](https://github.com/Limit-Theory-Redux/ltheory/issues/1116) |
| [auto-exposure](rendering/auto-exposure) | 12 | 2026-12-15 | 2026-12-15 | ~[`c9652f243`](https://github.com/Limit-Theory-Redux/ltheory/commit/c9652f243) | 61 | [#833](https://github.com/Limit-Theory-Redux/ltheory/issues/833) |
| [star-shadow-maps](rendering/star-shadow-maps) | 5 | 2026-12-01 | 2026-12-01 | ~[`58b625234`](https://github.com/Limit-Theory-Redux/ltheory/commit/58b625234) | 145 | [#465](https://github.com/Limit-Theory-Redux/ltheory/issues/465) |
| [volumetric-shadow-shafts](rendering/volumetric-shadow-shafts) | 7 | 2026-12-01 | 2026-12-01 | ~[`7659a0022`](https://github.com/Limit-Theory-Redux/ltheory/commit/7659a0022) | 152 to 163 | [#468](https://github.com/Limit-Theory-Redux/ltheory/issues/468) |

## ships-stations

Ships, stations, asteroids and gates

| Work | Pictures | Newest | Oldest | Game commit (newest) | Changes since | PR |
|---|---|---|---|---|---|---|
| [asteroid-bases](ships-stations/asteroid-bases) | 3 | 2026-12-24 | 2026-12-24 | [`2ef6cffe0`](https://github.com/Limit-Theory-Redux/ltheory/commit/2ef6cffe0) | 4 | [#1193](https://github.com/Limit-Theory-Redux/ltheory/issues/1193) |
| [ships](ships-stations/ships) | 3 | 2026-12-24 | 2026-12-23 | [`8cfbc17a1`](https://github.com/Limit-Theory-Redux/ltheory/commit/8cfbc17a1) | 22 to 33 | [#1158](https://github.com/Limit-Theory-Redux/ltheory/issues/1158), [#1151](https://github.com/Limit-Theory-Redux/ltheory/issues/1151) |
| [stations](ships-stations/stations) | 27 | 2026-12-24 | 2026-12-21 | [`8cfbc17a1`](https://github.com/Limit-Theory-Redux/ltheory/commit/8cfbc17a1) | 22 to 62 | [#1158](https://github.com/Limit-Theory-Redux/ltheory/issues/1158), [#1093](https://github.com/Limit-Theory-Redux/ltheory/issues/1093), [#1086](https://github.com/Limit-Theory-Redux/ltheory/issues/1086), [#1082](https://github.com/Limit-Theory-Redux/ltheory/issues/1082) |
| [asteroids](ships-stations/asteroids) | 5 | 2026-12-23 | 2026-12-22 | [`08bcb5c77`](https://github.com/Limit-Theory-Redux/ltheory/commit/08bcb5c77) | 38 to 61 | [#1118](https://github.com/Limit-Theory-Redux/ltheory/issues/1118) |
| [scale-chart](ships-stations/scale-chart) | 2 | 2026-12-22 | 2026-12-20 | ~[`8160b3d3d`](https://github.com/Limit-Theory-Redux/ltheory/commit/8160b3d3d) | 63 | [#1006](https://github.com/Limit-Theory-Redux/ltheory/issues/1006), [#1005](https://github.com/Limit-Theory-Redux/ltheory/issues/1005) |
| [big-ships](ships-stations/big-ships) | 31 | 2026-12-17 | 2026-12-16 | ~[`f1964dbec`](https://github.com/Limit-Theory-Redux/ltheory/commit/f1964dbec) | 85 to 100 | [#949](https://github.com/Limit-Theory-Redux/ltheory/issues/949), [#886](https://github.com/Limit-Theory-Redux/ltheory/issues/886), [#873](https://github.com/Limit-Theory-Redux/ltheory/issues/873), [#866](https://github.com/Limit-Theory-Redux/ltheory/issues/866), [#864](https://github.com/Limit-Theory-Redux/ltheory/issues/864), [#863](https://github.com/Limit-Theory-Redux/ltheory/issues/863), [#862](https://github.com/Limit-Theory-Redux/ltheory/issues/862), [#857](https://github.com/Limit-Theory-Redux/ltheory/issues/857), [#853](https://github.com/Limit-Theory-Redux/ltheory/issues/853) |

## interface

Map, menus, HUD

| Work | Pictures | Newest | Oldest | Game commit (newest) | Changes since | PR |
|---|---|---|---|---|---|---|
| [map-asteroids](interface/map-asteroids) | 10 | 2026-12-24 | 2026-12-24 | [`d7ce2ca74`](https://github.com/Limit-Theory-Redux/ltheory/commit/d7ce2ca74) | 18 | [#1155](https://github.com/Limit-Theory-Redux/ltheory/issues/1155) |
| [map-pick](interface/map-pick) | 3 | 2026-12-24 | 2026-12-24 | [`945f6b936`](https://github.com/Limit-Theory-Redux/ltheory/commit/945f6b936) | 18 | [#1075](https://github.com/Limit-Theory-Redux/ltheory/issues/1075) |
| [fleet-commands](interface/fleet-commands) | 4 | 2026-12-17 | 2026-12-16 | ~[`facebbfad`](https://github.com/Limit-Theory-Redux/ltheory/commit/facebbfad) | 69 to 72 | [#929](https://github.com/Limit-Theory-Redux/ltheory/issues/929), [#888](https://github.com/Limit-Theory-Redux/ltheory/issues/888) |
