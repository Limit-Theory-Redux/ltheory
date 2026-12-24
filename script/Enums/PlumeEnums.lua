-- How a ship's drive exhaust looks (`EngineExhaustSystem`; res/shader/fragment/effect/
-- engine_plume_draw.glsl picks its look by these indices). A hull style names one for its ships
-- (`HullStyleDefs`), a kind may name its own.
Enums.PlumeType = {
    Chemical = 0,    -- burnt gas, white-hot at the nozzle, opening into a faint streaked fan
    Ion = 1,         -- a long, clean, nearly parallel beam in one colour
    Fusion = 2,      -- a blinding thread in a sheath drawn out along a magnetic nozzle's field lines
    Bio = 3,         -- grown plasma spat out in gulps that swell as they fly
    Afterburner = 4, -- a wide, sooty, glowing jet that cools from white to red
    Pulse = 5,       -- hollow charges let off one after another, opening as they go
}
