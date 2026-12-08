-- How a ship's drive exhaust looks (`EngineExhaustSystem`; res/shader/fragment/effect/
-- engine_plume_draw.glsl picks its look by these indices). A hull style names one for its ships
-- (`HullStyleDefs`), a kind may name its own.
Enums.PlumeType = {
    Chemical = 0,    -- a white-hot core in a soft envelope, with shock diamonds
    Ion = 1,         -- a long, thin, steady beam with motes streaming out
    Fusion = 2,      -- a blinding narrow torch in a magnetic nozzle ring
    Bio = 3,         -- grown plasma pushed out in swelling pulses
    Afterburner = 4, -- a short, wide, ragged flame that turns orange
    Pulse = 5,       -- rings fired back down a faint column
}
