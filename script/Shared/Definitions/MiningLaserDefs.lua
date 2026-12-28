local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- Lengths are authored in metres.
local function metres(m)
    return ScaleConfig:toGameUnits(m, "starSystem")
end

---The mining laser: the beam a miner plays on an asteroid's ore. A beam effect for `BeamEntity`'s
---drawing only; it does no damage. Its width and light are a gun's of `GunSize`'s reference: a ship's follow its size.
local MiningLaser = {
    effect = {
        kind = Enums.Weapon.Effect.Beam,
        visual = {
            bodyColor = Color(1.3, 0.6, 0.12, 1.0),
            lightColor = Color(1.6, 0.8, 0.2, 1.0),
            beamWidth = metres(4),
            lightRadius = metres(260),
            lightIntensity = 0.45,
        },
    },
}

return MiningLaser
