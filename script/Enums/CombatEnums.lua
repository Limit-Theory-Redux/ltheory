-- Combat enumerations

Enums.DamageTypes = {
    Energy    = 1,
    Kinetic   = 2,
    Explosive = 3,
    Radiation = 4,
}

Enums.Target = {
    SizeClass = {
        Small = "small",
        Medium = "medium",
        Large = "large",
        Capital = "capital",
        -- A missile in flight (`Config.weapons.munition`)
        Munition = "munition",
    },
}
