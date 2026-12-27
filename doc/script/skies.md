# The sky behind a star system

What lies far behind a system, the same from everywhere in it: gas and dust, the light of stars too far to
tell apart, and the stars that can be told apart. It is made once from the system's seed
([Skybox](../../script/Shared/Generation/Skybox.lua)) and costs a texture read a pixel after that. The haze, the
ambient light and the reflections of hulls read the same map, so the light in a system is its sky's.

Settings > Graphics > Sky chooses between two generators; it shows from the next star system on.

- **Detailed**: lit gas and dust in 3D, described here.
- **Classic**: abstract gas ([Nebula1](../../script/Shared/Generation/Nebula1.lua), `gen/nebula`) with soft stars
  ([Starfield](../../script/Shared/Generation/Starfield.lua)).

Settings > Graphics > Nebula brightness (`GameState.render.nebulaBrightness`) changes how bright the sky is while the
game runs, in both looks, and New Game's Nebula slider (`GameState.gen.nebulaBrightnessScale`) sets it for one game.
The maps are made without either: `RenderCoreSystem` hands their product to the shaders each frame
(`Renderer:setSkyBrightness`), and every shader that reads the sky's light multiplies it by that (`skyBrightness`,
`include/view_block`). So the haze, the ambient light and the reflections follow the sky. The stars that can be told
apart keep their brightness: a dimmer nebula shows more of them.

## What a sky is made of

[SkyShape](../../script/Shared/Generation/SkyShape.lua) draws a sky from the rules in
[Skies.lua](../../script/Config/Gen/Rulesets/Shared/Skies.lua): its kind (mostly open space or thin veils, more
rarely dark clouds, glowing gas, blue dust or a remnant), its one family of colours, up to four banks of gas and up
to four young stars that light them. Everything is plain numbers, so a sky can be drawn and checked without making
it.

The rules keep to four things: one family of colours a sky, most of it dark but none of it black, stars to be seen
in all of it, and calm enough that ships and the interface stay readable before it. The bold kinds are the rare
ones, and no brighter for it.

## How it is made

[SkyNebula](../../script/Shared/Generation/SkyNebula.lua), all in linear light, HDR:

1. `gen/sky_light` works out how much of each star's light reaches into the gas, for a volume round the banks.
2. `gen/sky_gas` marches every direction of the sky through the gas (`include/sky_nebula`) and reads that
   light. The gas glows where the light ionizes it: all of it round a star, only the skin of a dense clump. Past a
   certain density the gas falls together into clouds with a sharp edge, whose skin glows and whose inside stays
   dark. The dust takes light away, blue most, and throws the stars' light on.
3. `gen/sky_nebula` puts that gas before the band of far stars, whose dust lanes are finer than the gas. That is the
   sky.
   Under all of it lies the sky's `floor`: a little light in its own deep colour, which drifts slowly over the sky.
   A `dark` sky has the least of it, so it stays darker than the others.
   So hulls and rocks show as dark shapes before it, and the haze and the shadows take that colour too.
4. A second, small map holds how much light comes through the gas from behind it. The stars read it, so they are
   dimmed and reddened behind dust.

The march is nearly all of the work, and the gas has no form finer than its steps: several texels of the finished sky.
So its map has 1536 texels a side, a seventh of the sky's marches, and is only there while the sky is made.

The light of each sky is measured on a tiny map first and levelled, so that how its gas happens to lie doesn't make
one sky far brighter than another; `strength` in the rules says how bright a kind is.

In a task (`FrameScheduler`) all of it goes over frames. The noise is the space fog's volume (`gen/fog_noise`).

The map has 4096 texels a side of each face, compressed (`TexFormat.BC6H`, see
[TexGen](../engine/render-api-v2.md)): a quarter of the memory it would take otherwise. An adapter without that format
gets 2048 a side, uncompressed. It is kept in display gamma, as its readers take it.

A mip level of that map is a different blur at each resolution, so the haze and the reflections ask for theirs with
`skyLod` (`include/sky_lod`): as soft as that level is at 2048 texels a side.

`Skybox.CreateSmall(seed)` gives the same sky in one map of 1024 texels a side, uncompressed, in linear light, with its
stars drawn into it (`gen/sky_star`): for where it shows in a small part of the view, as at the far end of a wormhole.
Its gas has 512 texels a side, a ninth of the marches of a whole sky's.

## For what stands in the same gas

`Skybox.shapeOf(seed)` gives the shape of a seed's sky before anything is made: its colours (`palette`), its banks of
gas (where, how large, how flat), its dust and its stars, all linear. The maps of a sky that is made hold the same
(`maps.shape`), with `brightness`: what every light of the shape is times in the map. `Config.gen.skyKind` and
`skyColours` ask for a kind and for colours whatever the seed.

## The stars

[SkyStars](../../script/Shared/Generation/SkyStars.lua) draws their directions, light and colours: many faint and
few bright, crowded in the band of far stars and in a few clusters. Nearly half stand before the gas and shine
undimmed, so even the densest nebula has stars; the young stars that light the gas are points too, each in a small
cluster. A star has no size, so `vertex/sky_star` makes it a spot a little wider than a pixel at any resolution, and
its light is spread over that spot: the sky's stars add up to the same light on every screen.
