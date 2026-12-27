-- A galaxy of about a hundred systems on a plane, of a drawn shape. The rules of a galaxy ruleset are
-- in its `galaxy` section (see `Shared/Galaxy/GalaxyGenerator` for how they are used, and
-- doc/script/galaxy.md); every rule is an ordinary generation rule (`Enums.Gen.Rule`), and a field
-- term's parameters may be rules too. Positions are in light years; shapes and fields are in galaxy
-- units (the radius is 1, z is height). `GalaxySettings.apply` changes these rules by a galaxy's
-- settings.

local Rule, Condition = Enums.Gen.Rule, Enums.Gen.Condition
local Shapes, Regions = Enums.Gen.GalaxyShapes, Enums.Gen.GalaxyRegions

---@type Ruleset
local Ruleset = {
    name = "StandardGalaxy",
    galaxy = {
        -- Systems in the galaxy: exactly this many are placed.
        count = { type = Rule.Count, min = 80, max = 120 },
        -- 2: a plane; 3: a disc with height.
        dimensions = { type = Rule.Fixed, value = 2 },
        -- In 3D, the half-thickness over the radius, by shape: spirals and rings are thin discs (about
        -- a sixteenth as thick as wide) with a flattened bulge, an elliptical galaxy is a spheroid,
        -- clustered and irregular ones are thicker, lumpy discs.
        thickness = {
            type = Rule.Range,
            condition = {
                type = Condition.GalaxyShape,
                types = {
                    [Shapes.Spiral]       = { from = 0.05, to = 0.08 },
                    [Shapes.BarredSpiral] = { from = 0.05, to = 0.08 },
                    [Shapes.Ring]         = { from = 0.04, to = 0.06 },
                    [Shapes.Elliptical]   = { from = 0.5, to = 0.7 },
                    [Shapes.Clustered]    = { from = 0.18, to = 0.28 },
                    [Shapes.Irregular]    = { from = 0.12, to = 0.2 },
                },
            },
            default = 0.08,
        },
        -- About this many light years between neighbours; the radius follows from it and the count.
        spacing = { type = Rule.Range, min = 5, max = 7 },
        shape = {
            type = Rule.Weighted,
            values = {
                { value = Shapes.Spiral,       weight = 0.3 },
                { value = Shapes.BarredSpiral, weight = 0.25 },
                { value = Shapes.Elliptical,   weight = 0.1 },
                { value = Shapes.Ring,         weight = 0.05 },
                { value = Shapes.Clustered,    weight = 0.2 },
                { value = Shapes.Irregular,    weight = 0.1 },
            },
        },
        -- The density each shape places systems by (`GalaxyField` terms). Heights matter in 3D only:
        -- planar terms without one spread over part of the thickness.
        shapes = {
            [Shapes.Spiral] = {
                { kind = "Core",  weight = 1.2, radius = 0.12, height = 0.06 },
                { kind = "Disc",  weight = 0.3, scale = 0.5 },
                { kind = "Arms",  weight = 1.4, count = { type = Rule.Count, min = 2, max = 4 },
                    twist = { type = Rule.Range, min = 4, max = 7 }, width = 0.16, scale = 0.55 },
                { kind = "Noise", weight = 0.5, frequency = 3, octaves = 3 },
            },
            [Shapes.BarredSpiral] = {
                { kind = "Core",  weight = 0.9, radius = 0.1, height = 0.05 },
                { kind = "Bar",   weight = 1.1, length = { type = Rule.Range, min = 0.25, max = 0.35 }, width = 0.06,
                    angle = { type = Rule.Range, min = 0, max = 3.14 } },
                { kind = "Disc",  weight = 0.25, scale = 0.5 },
                { kind = "Arms",  weight = 1.3, count = 2, twist = { type = Rule.Range, min = 3.5, max = 5.5 },
                    width = 0.14, scale = 0.6 },
                { kind = "Noise", weight = 0.5, frequency = 3, octaves = 3 },
            },
            [Shapes.Elliptical] = {
                { kind = "Core",  weight = 1.0, radius = 0.35 },
                { kind = "Disc",  weight = 0.4, scale = 0.35, height = 0.5 },
                { kind = "Noise", weight = 0.6, frequency = 2.5, octaves = 3 },
            },
            [Shapes.Ring] = {
                { kind = "Core",  weight = 0.8, radius = 0.1, height = 0.05 },
                { kind = "Ring",  weight = 1.2, radius = { type = Rule.Range, min = 0.55, max = 0.75 }, width = 0.12 },
                { kind = "Disc",  weight = 0.15, scale = 0.6 },
                { kind = "Noise", weight = 0.6, frequency = 3, octaves = 3 },
            },
            [Shapes.Clustered] = {
                { kind = "Clusters", weight = 1.5, count = { type = Rule.Count, min = 5, max = 9 }, sigma = 0.1, spread = 0.8,
                    height = 0.2 },
                { kind = "Disc",     weight = 0.25, scale = 0.6 },
                { kind = "Noise",    weight = 0.4, frequency = 3, octaves = 3 },
            },
            [Shapes.Irregular] = {
                { kind = "Disc",     weight = 0.5, scale = 0.6, height = 0.1 },
                { kind = "Clusters", weight = 0.6, count = 4, sigma = 0.2, spread = 0.7, height = 0.15 },
                { kind = "Noise",    weight = 0.9, frequency = 2, octaves = 4 },
            },
        },
        -- How each shape's stars and dust look from far outside (`GalaxyLook`): over the terms its systems are
        -- placed by, what is not named here as `GalaxyLook` has it.
        looks = {
            [Shapes.Spiral] = {},
            [Shapes.BarredSpiral] = { bulge = { 17, 3.6, 0.8 } },
            -- Old stars only: a spheroid without gas.
            [Shapes.Elliptical] = { gas = 0, dust = 0, young = 0, thick = { 0.2, 0.05, 0.02, 0.95 },
                bulge = { 60, 6.6, 0.42 }, disc = 0, core = { 0.35, 0.252 } },
            [Shapes.Ring] = { dust = 0.45, wound = 2.6, bulge = { 20, 2.6, 0.8 } },
            [Shapes.Clustered] = { dust = 0.8, wound = 0.8, thick = { 0.030, 0.012, 0.013, 0.42 } },
            [Shapes.Irregular] = { dust = 0.7, wound = 0.6, thick = { 0.030, 0.012, 0.013, 0.36 } },
        },
        -- Placement: uniform Poisson-disc candidates (this many per system), thinned by void and
        -- cluster (an energy of Gaussians `sigma` candidate spacings wide) until `count` remain, more
        -- where the density is high (`densityWeight` 1; 0 spreads them evenly).
        placement = {
            candidates = { type = Rule.Fixed, value = 8 },
            sigma = { type = Rule.Fixed, value = 1.9 },
            densityWeight = { type = Rule.Fixed, value = 1 },
            -- Candidates where the density is below this share of the mean are dropped first: the
            -- places the density leaves empty are not part of the galaxy.
            cutoff = { type = Rule.Fixed, value = 0.05 },
        },
        -- Below this density (of the densest system's), a system lies in the Halo region.
        haloDensity = 0.12,
        links = {
            -- Links a system wants, drawn per system.
            degree = { type = Rule.Count, min = 2, max = 3 },
            -- No link between two systems that both lie on the convex hull (long rim slivers).
            skipHull = { type = Rule.Fixed, value = true },
            -- The chance a leaf of the spanning tree stays a dead end on purpose (takes no more links);
            -- the others take links like any system.
            keepDeadEnds = { type = Rule.Fixed, value = 0.5 },
            -- No extra link longer than this many median spanning-tree links: in a thin 3D disc the
            -- tetrahedralisation has slivers joining systems far apart, which the hull rule does not catch.
            maxLength = { type = Rule.Fixed, value = 3 },
            -- Stable wormholes per 100 systems, natural ways there from the beginning, between systems
            -- stableMinLength..stableMaxLength median links apart; at least `stableLeast` in a galaxy that has any.
            stable = { type = Rule.Fixed, value = 3 },
            stableLeast = 1,
            stableMinLength = 4,
            stableMaxLength = 14,
        },
        -- Galaxy-scale nebulae (`GalaxyNebulae`), which make the ways through them hard: how many per 100
        -- systems, how wide each is across (median links), the chance one lies in a gap between clusters, how
        -- far each keeps from the start system (median links past its edge), its kinds, and the blobs it is made of.
        nebulae = {
            per100 = { type = Rule.Fixed, value = 4 },
            width = { type = Rule.Range, min = 1.5, max = 3 },
            inGap = { type = Rule.Fixed, value = 0.8 },
            startClear = 0.5,
            kind = {
                type = Rule.Weighted,
                values = {
                    { value = "emission",   weight = 0.45 },
                    { value = "reflection", weight = 0.25 },
                    { value = "dark",       weight = 0.3 },
                },
            },
            blobs = { type = Rule.Count, min = 3, max = 5 },
        },
        clusters = {
            -- Systems per cluster, about.
            size = { type = Rule.Range, min = 9, max = 14 },
            -- No cluster smaller than this share of `size`.
            minSize = { type = Rule.Fixed, value = 0.4 },
            -- How much splitting at gaps counts against splitting evenly.
            gapWeight = { type = Rule.Fixed, value = 2 },
        },
        -- Values sampled at each system, 0..1 (the richest system has 1).
        fields = {
            -- The galactic habitable zone: neither the crowded, irradiated core nor the thin rim.
            habitability = {
                terms = {
                    { kind = "Ring",     weight = 1.0, radius = 0.5, width = 0.25 },
                    { kind = "Core",     weight = -0.6, radius = 0.15 },
                    { kind = "Constant", weight = 0.15 },
                    { kind = "Noise",    weight = 0.5, frequency = 4, octaves = 2 },
                },
            },
            -- The core's radiation, and the lawless thin frontier.
            danger = {
                terms = {
                    { kind = "Core",    weight = 0.8, radius = 0.12 },
                    { kind = "Radial",  weight = 0.6, inner = 0, outer = 1 },
                    { kind = "Density", weight = -0.3 },
                    { kind = "Noise",   weight = 0.35, frequency = 3, octaves = 2, op = "add" },
                },
            },
            -- Richness by kind; `items` names the raw materials (`Items.RawMaterials`) a kind stands for.
            resources = {
                Metals = {
                    items = { "IronOre", "CopperOre", "AluminumOre" },
                    terms = {
                        { kind = "Radial", weight = 1.0, inner = 1, outer = 0.3 },
                        { kind = "Noise",  weight = 0.6, frequency = 3, octaves = 3 },
                    },
                },
                Silicates = {
                    items = { "SilicateOre" },
                    terms = {
                        { kind = "Constant", weight = 0.6 },
                        { kind = "Noise",    weight = 0.5, frequency = 2.5, octaves = 3 },
                    },
                },
                Ices = {
                    items = {},
                    terms = {
                        { kind = "Radial", weight = 1.0, inner = 0.1, outer = 1 },
                        { kind = "Noise",  weight = 0.6, frequency = 3, octaves = 3 },
                    },
                },
                Gases = {
                    items = {},
                    terms = {
                        { kind = "Density", weight = 0.8 },
                        { kind = "Noise",   weight = 0.7, frequency = 3.5, octaves = 2 },
                    },
                },
                Rare = {
                    items = { "BerylliumOre", "ThoriumOre" },
                    terms = {
                        { kind = "Clusters", weight = 1.0, count = { type = Rule.Count, min = 3, max = 6 }, sigma = 0.08, spread = 0.9 },
                        { kind = "Noise",    weight = 0.3, frequency = 6, octaves = 2, op = "add" },
                    },
                },
            },
        },
        systems = {
            -- Each system's ruleset: binaries and trinaries crowd the core; the halo's lone stars more
            -- often have a single planet with a belt.
            ruleset = {
                type = Rule.Weighted,
                values = {
                    { value = "StandardSolarSystem",        weight = 0.55 },
                    { value = "StandardBinarySolarSystem",  weight = 0.2 },
                    { value = "StandardTrinarySolarSystem", weight = 0.05 },
                    { value = "SinglePlanetWithBelt",       weight = 0.2 },
                },
                condition = {
                    type = Condition.Region,
                    types = {
                        [Regions.Core] = { weights = {
                            StandardSolarSystem = 0.35, StandardBinarySolarSystem = 0.35,
                            StandardTrinarySolarSystem = 0.15, SinglePlanetWithBelt = 0.15 } },
                        [Regions.Bar] = { weights = {
                            StandardSolarSystem = 0.4, StandardBinarySolarSystem = 0.35,
                            StandardTrinarySolarSystem = 0.1, SinglePlanetWithBelt = 0.15 } },
                        [Regions.Halo] = { weights = {
                            StandardSolarSystem = 0.3, StandardBinarySolarSystem = 0.05,
                            StandardTrinarySolarSystem = 0, SinglePlanetWithBelt = 0.65 } },
                    },
                },
            },
        },
    },
}

return Ruleset
