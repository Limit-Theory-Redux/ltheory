-- Manual LuaLS type definitions for the global `Enums` namespace
-- (`script/Enums/*.lua`).
-- Kept in meta_manual/ so luajit-ffi-gen never overwrites them.

---@meta

---@class (exact) EnumsBufferName
---@field buffer0 0
---@field buffer1 1
---@field buffer2 2
---@field zBuffer 3
---@field zBufferL 4
---@field dsBuffer0 5
---@field dsBuffer1 6

---@class (exact) EnumsCameraMode
---@field FirstPerson 1
---@field Chase 2
---@field Orbit 3
---@field Free 4
---@field RTS 5

---@class EnumsCameraModeNames
---@field [integer] string

---@class (exact) EnumsColorGrades
---@field Neutral "Neutral"
---@field Cinematic "Cinematic"
---@field Space "Space"
---@field Warm "Warm"
---@field Cool "Cool"
---@field Vibrant "Vibrant"
---@field Bleach "Bleach"
---@field Custom "Custom"

---@class (exact) EnumsControlCategory
---@field Digital 1
---@field Analog 2

---@class (exact) EnumsControlModes
---@field Ship "Ship"
---@field Debug "Debug"
---@field Command "Command"
---@field Background "Background"
---@field Undock "Undock"

---@class (exact) EnumsControlType
---@field Single 1
---@field Combo 2
---@field Pair 3
---@field GamepadAxis 4
---@field MouseX 5
---@field MouseY 6
---@field MouseDX 7
---@field MouseDY 8
---@field MouseWheel 9

---@class EnumsCursorStyleNames
---@field [integer] string

---@class (exact) EnumsCursorStyles
---@field Meridian 1
---@field System 2

---@class (exact) EnumsGameStates
---@field Splashscreen 0
---@field MainMenu 1
---@field Menu 2
---@field LoadingScreen 3
---@field ShipCreation 4
---@field InGame 5
---@field Quickstart 6

---@class (exact) EnumsGenRule
---@field Count 1
---@field Chance 2
---@field Fixed 3
---@field Range 4
---@field Weighted 5
---@field ByType 6
---@field Custom 7

---@class (exact) EnumsGenCondition
---@field SystemAge 1
---@field StarCount 2
---@field StarType 3
---@field StarMass 4
---@field StarIndex 5
---@field OrbitRadius 6
---@field PlanetType 7
---@field PlanetSize 8
---@field PlanetCount 9
---@field SystemMetallicity 10
---@field Combined 100

---@class (exact) EnumsGenStarSystemStability
---@field Stable "Stable"
---@field Unstable "Unstable"
---@field Chaotic "Chaotic"

---@class (exact) EnumsGenStarSystem
---@field Stability EnumsGenStarSystemStability

---@class (exact) EnumsGenStarSystemTypes
---@field Single "Single"
---@field Binary "Binary"
---@field Trinary "Trinary"

---@class (exact) EnumsGenStarTypes
---@field MainSequence "MainSequence"
---@field RedGiant "RedGiant"
---@field WhiteDwarf "WhiteDwarf"

---@class (exact) EnumsGenPlanetTypes
---@field Rocky "Rocky"
---@field GasGiant "GasGiant"
---@field Icy "Icy"
---@field Desert "Desert"
---@field Lava "Lava"
---@field Ocean "Ocean"
---@field Barren "Barren"
---@field Toxic "Toxic"
---@field IceGiant "IceGiant"
---@field HotJupiter "HotJupiter"
---@field SuperPuff "SuperPuff"
---@field Eyeball "Eyeball"
---@field Iron "Iron"
---@field Methane "Methane"
---@field Carbon "Carbon"
---@field Hycean "Hycean"
---@field Shattered "Shattered"
---@field Crystal "Crystal"
---@field Living "Living"
---@field Ecumenopolis "Ecumenopolis"

---@class (exact) EnumsGenMoonTypes
---@field Rocky "Rocky"
---@field Icy "Icy"

---@class (exact) EnumsGenAsteroidRingTypes
---@field None "None"
---@field Rocky "Rocky"
---@field Icy "Icy"

---@class (exact) EnumsGenAsteroidBeltTypes
---@field Rocky "Rocky"
---@field Metallic "Metallic"
---@field Icy "Icy"

---@class (exact) EnumsGenAsteroidTypes
---@field Resource "Resource"

---@class (exact) EnumsGen
---@field Rule EnumsGenRule
---@field Condition EnumsGenCondition
---@field StarSystem EnumsGenStarSystem
---@field StarSystemTypes EnumsGenStarSystemTypes
---@field StarTypes EnumsGenStarTypes
---@field PlanetTypes EnumsGenPlanetTypes
---@field MoonTypes EnumsGenMoonTypes
---@field AsteroidRingTypes EnumsGenAsteroidRingTypes
---@field AsteroidBeltTypes EnumsGenAsteroidBeltTypes
---@field AsteroidTypes EnumsGenAsteroidTypes

---@class EnumsHudStyleNames
---@field [integer] string

---@class (exact) EnumsHudTacMapRanges
---@field Close 1
---@field Normal 2
---@field Distant 3

---@class (exact) EnumsLooks
---@field Realistic "Realistic"
---@field Redux "Redux"
---@field LimitTheory "LimitTheory"
---@field DeepSpace "DeepSpace"

---@class (exact) EnumsRegistryEntityDestroyMode
---@field KeepChildren 0
---@field DestroyChildren 1

---@class (exact) EnumsRegistry
---@field EntityDestroyMode EnumsRegistryEntityDestroyMode

---@class (exact) EnumsRenderingPasses
---@field Skybox 0
---@field Opaque 1
---@field Lighting 2
---@field Additive 3
---@field Alpha 4
---@field Debug 5
---@field UI 6

---@class (exact) EnumsShipGeneration
---@field LayeredCapital "layered-capital"

---@class (exact) EnumsShipHulls
---@field Solo 1
---@field Small 2
---@field Compact 3
---@field Medium 4
---@field Large 5
---@field VeryLarge 6

---@class (exact) EnumsShipType
---@field Fighter 0
---@field Capital 1
---@field Basic 2

---@class EnumsSoundGroupLimits
---@field [integer] integer

---@class (exact) EnumsSoundGroups
---@field Ambient 1
---@field Effects 2
---@field Music 3

---@class (exact) EnumsTargetSizeClass
---@field Small "small"
---@field Medium "medium"
---@field Large "large"
---@field Capital "capital"

---@class (exact) EnumsTarget
---@field SizeClass EnumsTargetSizeClass

---@class (exact) EnumsTonemappers
---@field Linear "Linear"
---@field Reinhard "Reinhard"
---@field ACES "ACES"
---@field Filmic "Filmic"
---@field Uncharted2 "Uncharted2"
---@field Lottes "Lottes"
---@field Uchimura "Uchimura"
---@field GranTurismo "GranTurismo"
---@field NarkowiczACES "NarkowiczACES"
---@field ReinhardExt "ReinhardExtended"
---@field ReinhardLum "ReinhardLuminance"
---@field AgX "AgX"
---@field LimitTheory "LimitTheory"
---@field Illustris "Illustris"

---@class (exact) EnumsUIScrollDirection
---@field Both 0
---@field Horizontal 1
---@field Vertical 2

---@class (exact) EnumsUI
---@field ScrollDirection EnumsUIScrollDirection

---@class (exact) EnumsWeaponCategory
---@field Turret 1
---@field Bay 2

---@class (exact) EnumsWeaponType
---@field Laser 1
---@field Plasma 2
---@field LaserGreen 3
---@field LaserBlue 4
---@field LaserViolet 5
---@field LaserBolt 6
---@field CapitalBeam 7
---@field MissileRocket 8
---@field MissileTorpedo 9
---@field FlakCannon 10
---@field Railgun 11
---@field PlasmaMk2 12
---@field LaserBoltMk2 13
---@field FlakCannonMk2 14
---@field RailgunMk2 15
---@field CapitalBeamMk2 16
---@field BulwarkBeam 17
---@field LanceRail 18
---@field VanguardPulse 19
---@field ReaverFlak 20
---@field ShadeRail 21
---@field CorsairBeam 22
---@field SovereignLance 23
---@field BulwarkBeamMk2 24
---@field LanceRailMk2 25
---@field VanguardPulseMk2 26
---@field ReaverFlakMk2 27
---@field ShadeRailMk2 28
---@field CorsairBeamMk2 29
---@field Rimefrost 30
---@field Stormbreaker 31
---@field Duskdrinker 32
---@field Cinderlash 33
---@field DirgeCannon 34
---@field Emberswarm 35
---@field Ravenflight 36
---@field Ribsplitter 37
---@field Wraithneedle 38
---@field NailDriver 39
---@field Oathbreaker 40
---@field Kingsbane 41
---@field Worldscar 42
---@field WidowsLance 43

---@class (exact) EnumsWeaponLaserFamily
---@field Red 1
---@field Green 2
---@field Blue 3
---@field Violet 4

---@class (exact) EnumsWeaponLaserProfile
---@field Red 1
---@field Green 2
---@field Blue 3
---@field Violet 4

---@class (exact) EnumsWeaponProjectile
---@field Plasma 1
---@field LaserBolt 2
---@field Flak 3
---@field RailSlug 4

---@class (exact) EnumsWeaponBeam
---@field Laser 1

---@class (exact) EnumsWeaponEffect
---@field Beam 1
---@field Projectile 2

---@class (exact) EnumsWeaponVisual
---@field Beam 1
---@field Pulse 2

---@class (exact) EnumsWeaponFireMode
---@field Volley 1
---@field Sequence 2

---@class (exact) EnumsWeaponCapacityPolicy
---@field Burst 1
---@field Sustain 2

---@class (exact) EnumsWeaponMountSizeClass
---@field S "s"
---@field M "m"
---@field L "l"
---@field C "c"

---@class (exact) EnumsWeaponCapacitorGroup
---@field Laser 1
---@field Plasma 2

---@class (exact) EnumsWeaponFamily
---@field Laser "laser"
---@field Plasma "plasma"
---@field Missile "missile"

---@class (exact) EnumsWeaponVariant
---@field ShortBurst "short-burst"
---@field FastBolt "fast-bolt"
---@field FastSmall "fast-small"
---@field Guided "guided"
---@field Rocket "rocket"
---@field Torpedo "torpedo"
---@field LongCharge "long-charge"

---@class (exact) EnumsWeaponProceduralKey
---@field BurstLaser "burstLaser"
---@field BurstLaserGreen "burstLaserGreen"
---@field BurstLaserBlue "burstLaserBlue"
---@field BurstLaserViolet "burstLaserViolet"
---@field FastPlasma "fastPlasma"
---@field Missile "missile"
---@field RocketM "rocketM"
---@field TorpedoL "torpedoL"
---@field CapitalBeam "capitalBeam"
---@field FastBolt "fastBolt"
---@field Flak "flakCannon"
---@field Railgun "assaultRailgun"

---@class (exact) EnumsWeaponLauncherFamily
---@field Missile "missile-launcher"

---@class (exact) EnumsWeaponIdentityKind
---@field Builtin "builtin"
---@field Procedural "procedural"
---@field ProceduralWeapon "procedural-weapon"

---@class (exact) EnumsWeaponCombatRole
---@field Line "line"
---@field Heavy "heavy"
---@field PointDefense "point-defense"
---@field Missile "missile"
---@field CapitalHeavy "capital-heavy"

---@class (exact) EnumsWeaponMountRole
---@field Line "line"
---@field Heavy "heavy"
---@field PointDefense "point-defense"
---@field Missile "missile"
---@field CapitalHeavy "capital-heavy"

---@class (exact) EnumsWeaponMountId
---@field ForeOuterPort "fore_outer_port"
---@field ForeOuterStarboard "fore_outer_starboard"
---@field ForeInnerPort "fore_inner_port"
---@field ForeInnerStarboard "fore_inner_starboard"
---@field ForePdOuterPort "fore_pd_outer_port"
---@field ForePdOuterStarboard "fore_pd_outer_starboard"
---@field MidPdPort "mid_pd_port"
---@field MidPdStarboard "mid_pd_starboard"
---@field MidPort "mid_port"
---@field MidStarboard "mid_starboard"
---@field MidOuterPort "mid_outer_port"
---@field MidOuterStarboard "mid_outer_starboard"
---@field ForeHeavyPort "fore_heavy_port"
---@field ForeHeavyStarboard "fore_heavy_starboard"
---@field MidHeavyPort "mid_heavy_port"
---@field MidHeavyStarboard "mid_heavy_starboard"
---@field FlakBatteryPort "flak_battery_port"
---@field FlakBatteryStarboard "flak_battery_starboard"
---@field RailgunBatteryPort "railgun_battery_port"
---@field RailgunBatteryStarboard "railgun_battery_starboard"
---@field ForePdBottomPort "fore_pd_bottom_port"
---@field ForePdBottomStarboard "fore_pd_bottom_starboard"
---@field MidPdBottomPort "mid_pd_bottom_port"
---@field MidPdBottomStarboard "mid_pd_bottom_starboard"
---@field AftPdBottomPort "aft_pd_bottom_port"
---@field AftPdBottomStarboard "aft_pd_bottom_starboard"
---@field AftInnerPort "aft_inner_port"
---@field AftInnerStarboard "aft_inner_starboard"
---@field AftPdPort "aft_pd_port"
---@field AftPdStarboard "aft_pd_starboard"
---@field AftOuterPort "aft_outer_port"
---@field AftOuterStarboard "aft_outer_starboard"

---@class (exact) EnumsWeaponMountPairId
---@field ForeOuter "fore_outer"
---@field ForeInner "fore_inner"
---@field ForePdOuter "fore_pd_outer"
---@field MidPd "mid_pd"
---@field Mid "mid"
---@field MidOuter "mid_outer"
---@field ForeHeavy "fore_heavy"
---@field MidHeavy "mid_heavy"
---@field FlakBattery "flak_battery"
---@field RailgunBattery "railgun_battery"
---@field ForePdBottom "fore_pd_bottom"
---@field MidPdBottom "mid_pd_bottom"
---@field AftInner "aft_inner"
---@field AftPd "aft_pd"
---@field AftPdBottom "aft_pd_bottom"
---@field AftOuter "aft_outer"

---@class (exact) EnumsWeaponMountZone
---@field Fore "fore"
---@field Mid "mid"
---@field Aft "aft"

---@class (exact) EnumsWeaponMountSide
---@field Port "port"
---@field Starboard "starboard"
---@field Center "center"

---@class (exact) EnumsWeaponMountSurfaceBand
---@field Top "top"
---@field Bottom "bottom"
---@field Dorsal "dorsal"
---@field Ventral "ventral"
---@field Underside "underside"
---@field Side "side"

---@class (exact) EnumsWeapon
---@field Category EnumsWeaponCategory
---@field Type EnumsWeaponType
---@field LaserFamily EnumsWeaponLaserFamily
---@field LaserProfile EnumsWeaponLaserProfile
---@field Projectile EnumsWeaponProjectile
---@field Beam EnumsWeaponBeam
---@field Effect EnumsWeaponEffect
---@field Visual EnumsWeaponVisual
---@field FireMode EnumsWeaponFireMode
---@field CapacityPolicy EnumsWeaponCapacityPolicy
---@field MountSizeClass EnumsWeaponMountSizeClass
---@field CapacitorGroup EnumsWeaponCapacitorGroup
---@field Family EnumsWeaponFamily
---@field Variant EnumsWeaponVariant
---@field ProceduralKey EnumsWeaponProceduralKey
---@field LauncherFamily EnumsWeaponLauncherFamily
---@field IdentityKind EnumsWeaponIdentityKind
---@field CombatRole EnumsWeaponCombatRole
---@field MountRole EnumsWeaponMountRole
---@field MountId EnumsWeaponMountId
---@field MountPairId EnumsWeaponMountPairId
---@field MountZone EnumsWeaponMountZone
---@field MountSide EnumsWeaponMountSide
---@field MountSurfaceBand EnumsWeaponMountSurfaceBand

---@class (exact) EnumsZoneShape
---@field Sphere 0
---@field Cube 1
