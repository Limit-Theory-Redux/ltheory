-- The design language of each style's form (`HullStyleDefs` `form`), shared by all it builds: its ships, its
-- stations and its gates (`HullSkin`). A builder says what a surface is (plating, armour, decks, machinery);
-- the language says how that form makes it, so one faction's works belong together.
--   finish   0 rough (mixed plates, clutter) .. 1 elegant (long, even plates, few add-ons)
--   corner   how a section's corners stand: below 1 pushed out toward a box, above drawn in toward a ridge
--   round    its sections are round and its faces swell between their edges
--   plate    how long its plates are, a share of what the builder asks for
--   heavy    how much more its surfaces take than others' (1): its largest hulls have larger plates sooner
--   guide    the frames of its approaches' holograms (`HoloGuide.frame`): `sides` a polygon round the lane (none: a
--            circle), `cut` how far its corners reach at most (lane radii), `lobes` waves round a circle and how
--            high, `gap` the share of each side left open (`at` its "middle" or its "corner"), `twin` a second,
--            fainter frame that much farther out
--   rows     the row (`HullSkinRow`) a kind of surface becomes: a kind of its own, and fields laid over

local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

return {
    -- Bolted together to work: chamfered boxes, short mixed plates, heavy frames, bare machinery, rows of small
    -- square panes.
    industrial = {
        finish = 0.15, corner = 0.9, plate = 0.7,
        guide = { sides = 8, gap = 0.4, at = "middle" },
        rows = {
            step = { run = 170, height = 9, inset = 0.12 },
            windows = { pitch = 8, lit = 0.5 },
            line = { kind = "ribs", pitch = 16, depth = 3, height = 1, tone = Fitted.Hull },
        },
    },
    -- Cut and polished: sharp ridges, long unbroken plates, light lines, glass, long ribbons of light for windows.
    crystalline = {
        finish = 0.82, corner = 1.3, plate = 2.2,
        guide = { sides = 6, gap = 0.12, at = "corner", twin = 0.06 },
        rows = {
            step = { run = 620, height = 6, inset = 0.2 },
            windows = { pitch = 34, lit = 0.7 },
        },
    },
    -- Grown, not built: round, ribbed, scaled; pores that glow in place of windows.
    organic = {
        finish = 0.9, corner = 1, round = true, plate = 1, heavy = 1.4,
        guide = { lobes = 6, high = 0.12 },
        rows = {
            plate = { kind = "scales", length = 55, width = 42 },
            step = { kind = "scales", length = 80, width = 60, height = 9 },
            windows = { kind = "pores", pitch = 22, lit = 0.6 },
            trench = { kind = "ribs", pitch = 26, depth = 9, height = 1 },
            glass = { kind = "pores", pitch = 16, lit = 0.8 },
            fins = { kind = "ribs", pitch = 14, depth = 7, height = 3, tone = Fitted.Panel },
            line = { kind = "ribs", pitch = 18, depth = 4, height = 0, tone = Fitted.Hull },
        },
    },
    -- Raised to last: square and heavy, terraced, broad slabs, tall slits of light.
    ancient = {
        finish = 0.5, corner = 0.5, plate = 1.9,
        guide = { sides = 4, cut = 1.24, twin = 0.1 },
        rows = {
            step = { kind = "terrace", run = 380, height = 9, inset = 0.14 },
            windows = { kind = "slits", pitch = 26, lit = 0.6 },
            line = { kind = "ribs", pitch = 34, depth = 5, height = 0, tone = Fitted.Hull },
        },
    },
}
