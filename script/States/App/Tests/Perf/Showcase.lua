-- A showcase: the benchmark tour's places (`Perf/Tour`) as one continuous flight. Between two places
-- the autopilot flies the ship, on the travel drive where there is room (`Perf/Tour/Trip`), as a
-- player would: from the new game's start to an asteroid belt and through a rubble pocket, into a
-- nebula cloud, through a battle, in to a station crowded with ships, through a gate and an ion storm
-- in the next system, and on to dock at a shipyard. It takes several times as long as the tour, and
-- writes the same report, each trip a leg of its own. The autopilot's plans come from a worker
-- thread, so two runs don't fly the trips alike: compare runs of the tour, not of the showcase. The
-- tour's settings (LTHEORY_TOUR_*) apply.
--
--   ltr Perf/Showcase
local Tour = require("States.App.Tests.Perf.Tour")

---@class TourShowcase: BenchmarkTour
local Showcase = Subclass("TourShowcase", Tour)

Showcase.tourKind = { title = "Showcase", label = "Showcase", file = "showcase", continuous = true }

return Showcase
