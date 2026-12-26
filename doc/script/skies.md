# The sky behind a star system

What lies far behind a system, the same from everywhere in it: gas and dust, the light of stars too far to
tell apart, and the stars that can be told apart. It is made once from the system's seed
([Skybox](../../script/Shared/Generation/Skybox.lua)) and costs a texture read a pixel after that. The haze, the
ambient light and the reflections of hulls read the same map, so the light in a system is its sky's.

Settings > Graphics > Sky chooses between two generators; it shows from the next star system on.

- **Detailed**: lit gas and dust in 3D, described here.
- **Classic**: abstract gas ([Nebula1](../../script/Shared/Generation/Nebula1.lua), `gen/nebula`) with soft stars
  ([Starfield](../../script/Shared/Generation/Starfield.lua)).

## What a sky is made of

[SkyShape](../../script/Shared/Generation/SkyShape.lua) draws a sky from the rules in
[Skies.lua](../../script/Config/Gen/Rulesets/Shared/Skies.lua): its kind (glowing gas, blue dust, dark clouds, a
remnant, a quiet sky), its one family of colours, up to four banks of gas and up to four young stars that light them.
Everything is plain numbers, so a sky can be drawn and checked without making it.

The rules keep to three things: one family of colours a sky, most of it dark, and calm enough that ships and the
interface stay readable before it.

## How it is made

[SkyNebula](../../script/Shared/Generation/SkyNebula.lua), all in linear light, HDR:

1. `gen/sky_light` works out how much of each star's light reaches into the gas, for a volume round the banks.
2. `gen/sky_nebula` marches every direction of the sky through the gas (`include/sky_nebula`) and reads that light.
   The gas glows where the light ionizes it: all of it round a star, only the skin of a dense clump. The dust takes
   light away, blue most, and throws the stars' light on.
3. A second, small map holds how much light comes through the gas from behind it. The stars read it, so they are
   dimmed and reddened behind dust.

In a task (`FrameScheduler`) all of it goes over frames. The noise is the space fog's volume (`gen/fog_noise`).

The map has 4096 texels a side of each face, compressed (`TexFormat.BC6H`, see
[TexGen](../engine/render-api-v2.md)): a quarter of the memory it would take otherwise. An adapter without that format
gets 2048 a side, uncompressed. It is kept in display gamma, as its readers take it.

## The stars

[SkyStars](../../script/Shared/Generation/SkyStars.lua) draws their directions, light and colours: many faint and few
bright, crowded in the band of far stars and in a few clusters. A star has no size, so `vertex/sky_star` makes it a
spot a little wider than a pixel at any resolution, and its light is spread over that spot: the sky's stars add up to
the same light on every screen.
