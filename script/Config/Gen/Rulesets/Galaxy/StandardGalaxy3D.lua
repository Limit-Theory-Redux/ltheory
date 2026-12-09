-- The standard galaxy with height: systems lie above and below the plane too and are linked in 3D
-- (the Delaunay tetrahedralisation). How thick it is follows the shape (`StandardGalaxy`'s
-- `thickness`): spirals and rings are discs with height, an elliptical galaxy a spheroid, clustered
-- and irregular ones lumpy volumes with their clusters off the plane.

local StandardGalaxy = require("Config.Gen.Rulesets.Galaxy.StandardGalaxy")

local Ruleset = DeepClone(StandardGalaxy)
Ruleset.name = "StandardGalaxy3D"
Ruleset.galaxy.dimensions = { type = Enums.Gen.Rule.Fixed, value = 3 }

return Ruleset
