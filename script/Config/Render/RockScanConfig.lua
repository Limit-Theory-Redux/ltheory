-- The scan view of a rock (RockScanLayer): a scanner's projection over it, its veins showing through, the brighter
-- the more a laser takes there. All in the scanner's one colour, whatever the ore. Colours and lights are linear.
Config.render.rockScan = {
    onS        = 1.1,                   -- seconds it takes to switch on, and off
    offS       = 0.55,
    colour     = { 0.10, 0.52, 0.95 },
    hides      = 0.90,                  -- how much of the rock's own light it takes away
    body       = 0.028,                 -- the light of the rock's body
    rim        = 0.42,                  -- that of its edge
    slices     = 0.11,                  -- that of the slices through it
    slicesPerRadius = 22,
    veinLight  = 0.55,                  -- that of its veins, and how much paler they are
    veinPale   = 0.22,
    least      = 0.22,                  -- the veins' light where a laser takes little
}
