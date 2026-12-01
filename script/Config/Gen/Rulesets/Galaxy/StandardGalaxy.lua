-- A galaxy of about a hundred systems on a plane, of a drawn shape. The rules of a galaxy ruleset are
-- in its `galaxy` section (see `Shared/Galaxy/GalaxyGenerator` for how they are used, and
-- doc/script/galaxy.md); every rule is an ordinary generation rule (`Enums.Gen.Rule`), and a field
-- term's parameters may be rules too. Positions are in light years; shapes and fields are in galaxy
-- units (the radius is 1, z is height). New Game's galaxy settings change these rules
-- (`GalaxySettings.apply`); a scenario may use its own galaxy ruleset.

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
        -- In 3D, the half-thickness over the radius, by shape: spirals and rings stay discs with
        -- height, an elliptical galaxy is a spheroid, clustered and irregular ones are lumpy volumes.
        thickness = {
            type = Rule.Range,
            condition = {
                type = Condition.GalaxyShape,
                types = {
                    [Shapes.Spiral]       = { from = 0.14, to = 0.2 },
                    [Shapes.BarredSpiral] = { from = 0.14, to = 0.2 },
                    [Shapes.Ring]         = { from = 0.12, to = 0.18 },
                    [Shapes.Elliptical]   = { from = 0.55, to = 0.75 },
                    [Shapes.Clustered]    = { from = 0.35, to = 0.5 },
                    [Shapes.Irregular]    = { from = 0.3, to = 0.45 },
                },
            },
            default = 0.18,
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
                { kind = "Core",  weight = 1.2, radius = 0.12 },
                { kind = "Disc",  weight = 0.3, scale = 0.5 },
                { kind = "Arms",  weight = 1.4, count = { type = Rule.Count, min = 2, max = 4 },
                    twist = { type = Rule.Range, min = 4, max = 7 }, width = 0.16, scale = 0.55 },
                { kind = "Noise", weight = 0.5, frequency = 3, octaves = 3 },
            },
            [Shapes.BarredSpiral] = {
                { kind = "Core",  weight = 0.9, radius = 0.1 },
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
                { kind = "Core",  weight = 0.8, radius = 0.1 },
                { kind = "Ring",  weight = 1.2, radius = { type = Rule.Range, min = 0.55, max = 0.75 }, width = 0.12 },
                { kind = "Disc",  weight = 0.15, scale = 0.6 },
                { kind = "Noise", weight = 0.6, frequency = 3, octaves = 3 },
            },
            [Shapes.Clustered] = {
                { kind = "Clusters", weight = 1.5, count = { type = Rule.Count, min = 5, max = 9 }, sigma = 0.1, spread = 0.8,
                    height = 0.4 },
                { kind = "Disc",     weight = 0.25, scale = 0.6 },
                { kind = "Noise",    weight = 0.4, frequency = 3, octaves = 3 },
            },
            [Shapes.Irregular] = {
                { kind = "Disc",     weight = 0.5, scale = 0.6, height = 0.25 },
                { kind = "Clusters", weight = 0.6, count = 4, sigma = 0.2, spread = 0.7, height = 0.35 },
                { kind = "Noise",    weight = 0.9, frequency = 2, octaves = 4 },
            },
        },
        -- Placement: sparse places get spacings up to this many times the densest place's, so that
        -- arms, gaps and the thin rim show (a bright core would otherwise even out the rest).
        maxSpread = 8,
        -- Below this density (of the densest system's), a system lies in the Halo region.
        haloDensity = 0.12,
        links = {
            -- Links a system wants; more where the galaxy is dense.
            degree = {
                type = Rule.Weighted,
                values = { { value = 2, weight = 0.45 }, { value = 3, weight = 0.45 }, { value = 4, weight = 0.1 } },
                condition = {
                    type = Condition.Density,
                    ranges = {
                        { min = 0,    max = 0.25, weights = { [2] = 0.65, [3] = 0.3, [4] = 0.05 } },
                        { min = 0.25, max = 0.6,  weights = { [2] = 0.45, [3] = 0.45, [4] = 0.1 } },
                        { min = 0.6,  max = 1,    weights = { [2] = 0.25, [3] = 0.5, [4] = 0.25 } },
                    },
                },
            },
            -- The chance a leaf of the spanning tree stays a dead end.
            deadEnd = { type = Rule.Chance, value = 0.35 },
            -- No link longer than this many median spanning-tree links (wild links aside).
            maxLength = { type = Rule.Fixed, value = 2.6 },
            -- Links on the triangulation's outer boundary longer than this many median spanning-tree
            -- links are left out (the rim's long slivers).
            boundaryLength = { type = Rule.Fixed, value = 1.3 },
            -- The order the remaining possible links are walked: "longest" or "shortest" first.
            order = { type = Rule.Fixed, value = "longest" },
            -- Wild links per 100 systems, between systems wildMinLength..wildMaxLength median links apart.
            wild = { type = Rule.Range, min = 0.3, max = 1.0 },
            wildMinLength = 4,
            wildMaxLength = 14,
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
            -- The starting system: unset, the most habitable one with at least two links.
            start = nil,
        },
    },
}

return Ruleset
