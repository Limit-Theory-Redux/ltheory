-- The big sights of a star system (`Modules/Sights/Managers/SightPlan`), each rule drawn with a seed of the
-- system's own (`RuleEvaluator`), so a system has the same one on every visit. A sight is something extra: nothing
-- else in the system is moved or left out for it.
--
-- `kind` says which one a system has, "none" for most: at most one. Every kind takes its share from "none", which stays
-- the last of the list and fills it up to 1. A kind put in before it then changes no system that has a sight already.
--
-- `comet`: a core of ice and rock with a coma, a curved tail of dust and a straight one of gas.
-- - `farthestAU`, `tiltDeg`: it stands between two planets' orbits, in the widest gap whose middle is no farther
--   from the star than this, so many degrees over or under the plane of the orbits;
-- - `tailShare`, `tailAU`: how long its tails are, as a share of its distance from the star, and the least and
--   most of it. They point away from the star. `leanDeg` is how far the plane the dust curves in is turned up;
-- - `coreM`, `shape`: its core's radius and what sort of rock it is (`AsteroidProcMesh.ARCHETYPES`);
-- - `surface`: what sets its ground apart from an asteroid's of its make: how bright it is, how icy, how broken, how
--   dusty (each a factor or a value of `AsteroidProcMesh.rollSurface`);
-- - `quantity`: how much ore it holds, of the kind its make gives (`AsteroidOre.forComposition`);
-- - `driveOffKm`: how near travel drives still run;
-- - `dust`, `ion`, `coma`, `jets`: how strong its parts are.
-- Design: doc/script/big-sights.md

local Rule = Enums.Gen.Rule

return {
    kind = { type = Rule.Weighted, values = {
        { value = "comet", weight = 0.12 },
        { value = "none", weight = 0.88 },
    } },
    comet = {
        farthestAU = { type = Rule.Fixed, value = 4 },
        tiltDeg = { type = Rule.Range, min = 15, max = 25 },
        tailShare = { type = Rule.Range, min = 0.45, max = 0.65 },
        tailAU = { type = Rule.Fixed, value = { 0.3, 0.9 } },
        leanDeg = { type = Rule.Range, min = 20, max = 65 },
        coreM = { type = Rule.Range, min = 2200, max = 3200 },
        shape = { type = Rule.Weighted, values = {
            { value = "binary", weight = 3 },
            { value = "elongated", weight = 1 },
            { value = "crag", weight = 1 },
        } },
        surface = {
            albedo = { type = Rule.Range, min = 1.9, max = 2.3 },
            ice = { type = Rule.Range, min = 0.85, max = 1.0 },
            blocks = { type = Rule.Range, min = 0.7, max = 0.95 },
            craters = { type = Rule.Range, min = 0.35, max = 0.6 },
            fresh = { type = Rule.Range, min = 0.8, max = 1.0 },
            regolith = { type = Rule.Range, min = 0.45, max = 0.65 },
        },
        quantity = { type = Rule.Count, min = 6000, max = 12000 },
        driveOffKm = { type = Rule.Fixed, value = 60 },
        dust = { type = Rule.Range, min = 0.085, max = 0.115 },
        ion = { type = Rule.Range, min = 0.26, max = 0.38 },
        coma = { type = Rule.Range, min = 0.7, max = 0.9 },
        jets = { type = Rule.Range, min = 0.8, max = 1.1 },
    },
}
