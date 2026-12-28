return {
    Age = require("Modules.CelestialObjects.Components.AgeComponent"),
    Albedo = require("Modules.CelestialObjects.Components.AlbedoComponent"),
    Atmosphere = require("Modules.CelestialObjects.Components.AtmosphereComponent"),
    Climate = require("Modules.CelestialObjects.Components.ClimateComponent"),
    Composition = require("Modules.CelestialObjects.Components.CompositionComponent"),
    Density = require("Modules.CelestialObjects.Components.DensityComponent"),
    Eccentricity = require("Modules.CelestialObjects.Components.EccentricityComponent"),
    Gravity = require("Modules.CelestialObjects.Components.GravityComponent"),
    Luminosity = require("Modules.CelestialObjects.Components.LuminosityComponent"),
    MagneticField = require("Modules.CelestialObjects.Components.MagneticFieldComponent"),
    Metallicity = require("Modules.CelestialObjects.Components.MetallicityComponent"),
    RotationPeriod = require("Modules.CelestialObjects.Components.RotationPeriodComponent"),
    Stability = require("Modules.CelestialObjects.Components.StabilityComponent"),
    Temperature = require("Modules.CelestialObjects.Components.TemperatureComponent"),
    TidalLock = require("Modules.CelestialObjects.Components.TidalLockComponent"),
    Thickness = require("Modules.CelestialObjects.Components.ThicknessComponent"),
    AsteroidBeltData = require("Modules.CelestialObjects.Components.AsteroidBeltDataComponent"),
    AsteroidProfile = require("Modules.CelestialObjects.Components.AsteroidProfileComponent"),
    AsteroidDebris = require("Modules.CelestialObjects.Components.AsteroidDebrisComponent"),
    AsteroidRubble = require("Modules.CelestialObjects.Components.AsteroidRubbleComponent"),
    DenseField = require("Modules.CelestialObjects.Components.DenseFieldComponent"),
    FieldRock = require("Modules.CelestialObjects.Components.FieldRockComponent"),
    Spin = require("Modules.CelestialObjects.Components.SpinComponent"),
    NebulaCloud = require("Modules.CelestialObjects.Components.NebulaCloudComponent"),
    RingOptics = require("Modules.CelestialObjects.Components.RingOpticsComponent"),

    -- Kind markers: no data, one per kind of entity that systems view.
    Star = require("Modules.CelestialObjects.Components.StarComponent"),
    StarSystem = require("Modules.CelestialObjects.Components.StarSystemComponent"),
    Planet = require("Modules.CelestialObjects.Components.PlanetComponent"),
    Moon = require("Modules.CelestialObjects.Components.MoonComponent"),
    Asteroid = require("Modules.CelestialObjects.Components.AsteroidComponent"),
    AsteroidBelt = require("Modules.CelestialObjects.Components.AsteroidBeltComponent"),
    AsteroidRing = require("Modules.CelestialObjects.Components.AsteroidRingComponent"),

    Gen = {
        Planet = require("Modules.CelestialObjects.Components.Gen.PlanetGenComponent"),
        PlanetRing = require("Modules.CelestialObjects.Components.Gen.PlanetRingGenComponent"),
        Moon = require("Modules.CelestialObjects.Components.Gen.MoonGenComponent"),
        Star = require("Modules.CelestialObjects.Components.Gen.StarGenComponent"),
    },

    Simulation = {
        CloudMotion = require("Modules.CelestialObjects.Components.Simulation.CloudMotionComponent"),
        PlanetaryRingMotion = require("Modules.CelestialObjects.Components.Simulation.PlanetaryRingMotionComponent")
    }
}
