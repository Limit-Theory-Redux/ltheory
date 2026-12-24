-- The scan look of a rock (RockScanLayer): the ore glows out of the dimmed rock, the brighter the more a laser
-- takes there.
Config.render.rockScan = {
    dim        = 0.62,                  -- how much of the rock's own light it takes away
    light      = { 0.62, 1.06, 1.22 },  -- the ore's light (linear)
    ownColour  = 0.0,                   -- how far it turns to the ore's own colour, 0..1
    brightness = 1.0,
    least      = 0.10,                  -- the light left where a laser takes little
}
