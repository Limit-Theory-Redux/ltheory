-- Manual LuaLS type definitions for the global `Config` namespace
-- (`script/Config/**/*.lua`).
-- Kept in meta_manual/ so luajit-ffi-gen never overwrites them.

---@meta

---@class (exact) ConfigCreditEntry
---@field name string
---@field teams? string

---@class (exact) ConfigCreditStyleFont
---@field size number
---@field weight? number
---@field family string

---@class (exact) ConfigCreditStyle
---@field font ConfigCreditStyleFont
---@field brush Color

---@class ConfigCredits
---@field [string] ConfigCreditEntry[]
local _ConfigCredits = {}
---@return { [1]: string, [2]: ConfigCreditStyle }[]
function _ConfigCredits:formatted() end

---@class (exact) ConfigAudioGeneral
---@field effectsVolume integer
---@field mainMenu string
---@field mainMenuMusicEnabled boolean
---@field masterVolume integer
---@field musicVolume number
---@field soundEnabled boolean
---@field soundMax integer
---@field soundMin integer
---@field supportedFormats string[]
---@field voiceVolume number

---@class (exact) ConfigAudioSounds
---@field click SFXObject

---@class (exact) ConfigAudio
---@field general ConfigAudioGeneral
---@field sounds ConfigAudioSounds

---@class (exact) ConfigDebugPhysics
---@field drawBoundingBoxesLocal boolean
---@field drawBoundingBoxesworld boolean
---@field drawWireframes boolean

---@class (exact) ConfigDebug
---@field instantJobs boolean
---@field jobSpeed integer
---@field metricsEnabled boolean
---@field physics ConfigDebugPhysics
---@field printConfig boolean
---@field showMapActionLines boolean
---@field timeAccelFactor integer
---@field window boolean
---@field windowSection? string

---@class (exact) ConfigEcon
---@field eInventory integer
---@field eStartCredits integer
---@field inputBacklog integer
---@field jobIterations integer
---@field lowAttentionUpdateRate integer
---@field markdown number
---@field markup number
---@field pStartCredits integer
---@field pickupDistWeightMine integer
---@field pickupDistWeightTran integer

---@class (exact) ConfigGameAcademyGraduationHullsEntryItemsEntry
---@field count integer
---@field name string

---@class (exact) ConfigGameAcademyGraduationHullsEntryItemsEntry2
---@field count integer
---@field name string

---@class (exact) ConfigGameAcademyGraduationHullsEntryItemsEntry3
---@field count integer
---@field name string

---@class (exact) ConfigGameAcademyGraduationHullsEntry
---@field hull string
---@field items ConfigGameAcademyGraduationHullsEntryItemsEntry2[]|ConfigGameAcademyGraduationHullsEntryItemsEntry3[]|ConfigGameAcademyGraduationHullsEntryItemsEntry[]
---@field note string
---@field role string

---@class (exact) ConfigGameAcademyGraduation
---@field hulls ConfigGameAcademyGraduationHullsEntry[]

---@class (exact) ConfigGameAcademy
---@field chapters AcademyChapter[]
---@field graduation ConfigGameAcademyGraduation

---@class (exact) ConfigGameActionBar
---@field slots integer

---@class (exact) ConfigGameAnomalies
---@field damage number
---@field loudShare number
---@field maxRisk number
---@field period integer
---@field periodSpread integer
---@field quietLoudness number
---@field respawnCooldown integer
---@field riskBelow integer

---@class (exact) ConfigGameAttritionLosses
---@field blockadeRunner { [1]: string, [2]: integer }[]
---@field mercenary { [1]: string, [2]: integer }[]
---@field miner { [1]: string, [2]: integer }[]
---@field pirate { [1]: string, [2]: integer }[]
---@field pirateMerchant { [1]: string, [2]: integer }[]
---@field pirateMiner { [1]: string, [2]: integer }[]
---@field pirateScout { [1]: string, [2]: integer }[]
---@field security { [1]: string, [2]: integer }[]
---@field trader { [1]: string, [2]: integer }[]
---@field worker { [1]: string, [2]: integer }[]

---@class (exact) ConfigGameAttrition
---@field buildSeconds integer
---@field enabled boolean
---@field losses ConfigGameAttritionLosses
---@field maxOpen integer
---@field maxWait integer
---@field respawnNeedsParts boolean
---@field targetBoost integer

---@class (exact) ConfigGameAutoPilot
---@field enableTravelDrive boolean
---@field minStandOff number
---@field travelDriveDelay integer
---@field arrivalRange? number

---@class (exact) ConfigGameCargo
---@field holdCapacity integer

---@class (exact) ConfigGameChaseCamera
---@field defaultRadius number
---@field maxRadius number
---@field minRadius number
---@field zoomSpeed number

---@class (exact) ConfigGameCloak
---@field detection number
---@field maxCharge integer
---@field minCharge integer
---@field rechargeRate number

---@class (exact) ConfigGameDebugLuaTimers
---@field logEvery integer
---@field top integer
---@field log? boolean

---@class (exact) ConfigGameDebug
---@field luaTimers ConfigGameDebugLuaTimers
---@field revealShips boolean
---@field traceNpcLoss boolean
---@field memoryReport? boolean

---@class (exact) ConfigGameDemandConstructionProjectsEntry
---@field bill { [1]: string, [2]: integer }[]
---@field name string
---@field room number

---@class (exact) ConfigGameDemandConstruction
---@field every integer[]
---@field keep number
---@field maxOpen integer
---@field maxRoom number
---@field maxWait integer
---@field projects ConfigGameDemandConstructionProjectsEntry[]

---@class (exact) ConfigGameDemandExoticOpsByArchetype
---@field hideout number
---@field outpost number
---@field refinery number
---@field shipyard number
---@field tradeHub integer

---@class (exact) ConfigGameDemandExoticOps
---@field basket { [1]: string, [2]: integer }[]
---@field byArchetype ConfigGameDemandExoticOpsByArchetype
---@field keep number
---@field overflowBoost integer
---@field surplusBoost number

---@class (exact) ConfigGameDemandPopulationByArchetype
---@field hideout integer
---@field outpost integer
---@field refinery integer
---@field shipyard integer
---@field tradeHub integer

---@class (exact) ConfigGameDemandPopulation
---@field basket { [1]: string, [2]: number }[]
---@field byArchetype ConfigGameDemandPopulationByArchetype
---@field grow number
---@field min number
---@field room number
---@field shrink number

---@class (exact) ConfigGameDemandUpkeep
---@field basket { [1]: string, [2]: number }[]
---@field wear number
---@field wearMaxPrice integer

---@class (exact) ConfigGameDemand
---@field construction ConfigGameDemandConstruction
---@field enabled boolean
---@field exoticOps ConfigGameDemandExoticOps
---@field population ConfigGameDemandPopulation
---@field rateHours integer
---@field stockHours integer
---@field tick integer
---@field upkeep ConfigGameDemandUpkeep

---@class (exact) ConfigGameDocking
---@field owner string
---@field rangeFactor integer

---@class (exact) ConfigGameEconomyBounties
---@field pirate integer
---@field pirateBattleship integer
---@field pirateCruiser integer
---@field pirateDestroyer integer
---@field pirateDreadnought integer
---@field pirateMerchant integer
---@field pirateMiner integer
---@field pirateRaider integer
---@field pirateScout integer

---@class (exact) ConfigGameEconomy
---@field bounties ConfigGameEconomyBounties
---@field bountyIssuer string
---@field combatStreak CombatStreakConfig
---@field defaultBounty integer
---@field hullPerPlating integer
---@field hullRepairCost integer
---@field noPlatingMarkup integer
---@field startingCredits integer

---@class (exact) ConfigGameEquity
---@field capitalMax integer
---@field dividendEvery integer
---@field investLabour number
---@field maxDividendsPerHour integer
---@field premium number
---@field sellCut number
---@field takenFrom integer
---@field takenWeight number
---@field valueMult number
---@field yieldPerHour number

---@class (exact) ConfigGameFactionGearDropsTiersEntry
---@field chance number
---@field rank integer
---@field upTo number

---@class (exact) ConfigGameFactionGearDrops
---@field tiers ConfigGameFactionGearDropsTiersEntry[]
---@field topShare number

---@class (exact) ConfigGameFactionGearLines
---@field pirate string[]
---@field security string[]

---@class (exact) ConfigGameFactionGearMeritContract
---@field courier integer
---@field escort integer
---@field hit integer
---@field mining integer
---@field procure integer
---@field raid integer
---@field salvage integer
---@field smuggle integer
---@field survey integer

---@class (exact) ConfigGameFactionGearMerit
---@field bounty integer
---@field contract ConfigGameFactionGearMeritContract

---@class (exact) ConfigGameFactionGearTitles
---@field pirate string[]
---@field security string[]

---@class (exact) ConfigGameFactionGear
---@field drops ConfigGameFactionGearDrops
---@field lines ConfigGameFactionGearLines
---@field merit ConfigGameFactionGearMerit
---@field priceFactor integer
---@field ranks integer[]
---@field titles ConfigGameFactionGearTitles

---@class (exact) ConfigGameFactionsPirateHostileTo
---@field player boolean
---@field security boolean
---@field trader boolean

---@class (exact) ConfigGameFactionsPirate
---@field color number[]
---@field hostileTo ConfigGameFactionsPirateHostileTo
---@field name string

---@class (exact) ConfigGameFactionsPlayerHostileTo
---@field pirate boolean

---@class (exact) ConfigGameFactionsPlayer
---@field color number[]
---@field hostileTo ConfigGameFactionsPlayerHostileTo
---@field name string

---@class (exact) ConfigGameFactionsSecurityHostileTo
---@field pirate boolean

---@class (exact) ConfigGameFactionsSecurity
---@field color number[]
---@field hostileTo ConfigGameFactionsSecurityHostileTo
---@field name string

---@class (exact) ConfigGameFactionsTraderHostileTo
---@field pirate boolean

---@class (exact) ConfigGameFactionsTrader
---@field color number[]
---@field hostileTo ConfigGameFactionsTraderHostileTo
---@field name string

---@class (exact) ConfigGameFactionsVesperateHostileTo
---@field pirate boolean

---@class (exact) ConfigGameFactionsVesperate
---@field color number[]
---@field hostileTo ConfigGameFactionsVesperateHostileTo
---@field name string

---@class (exact) ConfigGameFactions
---@field pirate ConfigGameFactionsPirate
---@field player ConfigGameFactionsPlayer
---@field security ConfigGameFactionsSecurity
---@field trader ConfigGameFactionsTrader
---@field vesperate ConfigGameFactionsVesperate

---@class (exact) ConfigGameFactoryLicencePaybackRuns
---@field Factory integer
---@field Hullworks integer
---@field Powerplant integer

---@class (exact) ConfigGameFactoryLicencePaybackTiersEntry
---@field Factory number
---@field Hullworks number
---@field Powerplant integer
---@field minOutputValue integer

---@class (exact) ConfigGameFactoryLicence
---@field minMarginShare number
---@field minimum integer
---@field paybackRuns ConfigGameFactoryLicencePaybackRuns
---@field paybackTiers ConfigGameFactoryLicencePaybackTiersEntry[]

---@class (exact) ConfigGameFactorySalvage
---@field maxShare number
---@field minShare number

---@class (exact) ConfigGameFactory
---@field hangarCapacity number
---@field licence ConfigGameFactoryLicence
---@field offlineCatchUpMax integer
---@field playerBonusChance number
---@field playerSpeedBonus number
---@field rentMinFee integer
---@field rentShare number
---@field rentableLines integer
---@field reprocessBaseYield number
---@field reprocessOutpostYield number
---@field reprocessTax number
---@field salvage ConfigGameFactorySalvage

---@class (exact) ConfigGameFame
---@field at integer[]
---@field huntedFrom integer

---@class (exact) ConfigGameFitting
---@field startingHull string
---@field startingModules string[]
---@field startingWeapons string[]

---@class (exact) ConfigGameForcesDrone
---@field item string
---@field label string
---@field role string

---@class (exact) ConfigGameForcesHarvester
---@field cycleSeconds integer
---@field description string
---@field hireCost integer
---@field label string
---@field maxJumps integer
---@field role string
---@field travelPerJump integer
---@field unitsPerCycle integer
---@field wagePerHour integer

---@class (exact) ConfigGameForcesLunar
---@field cycleSeconds integer
---@field description string
---@field hireCost integer
---@field hull string
---@field label string
---@field role string
---@field tool string
---@field unitsPerCycle integer
---@field wagePerHour integer

---@class (exact) ConfigGameForcesMercenary
---@field description string
---@field hireCost integer
---@field label string
---@field role string
---@field wagePerHour integer

---@class (exact) ConfigGameForcesMiner
---@field cycleSeconds integer
---@field description string
---@field hireCost integer
---@field label string
---@field role string
---@field unitsPerCycle integer
---@field wagePerHour integer

---@class (exact) ConfigGameForcesTrader
---@field cycleSeconds integer
---@field description string
---@field hireCost integer
---@field label string
---@field profitPerCycle integer
---@field role string
---@field supplyBudget integer
---@field wagePerHour integer

---@class (exact) ConfigGameForcesWorker
---@field description string
---@field hireCost integer
---@field label string
---@field role string
---@field wagePerHour integer

---@class (exact) ConfigGameForces
---@field ambush table<integer, number>
---@field drone ConfigGameForcesDrone
---@field guardRadius number
---@field harvester ConfigGameForcesHarvester
---@field lunar ConfigGameForcesLunar
---@field maxPerBase integer
---@field maxPerOutpost integer
---@field mercenary ConfigGameForcesMercenary
---@field miner ConfigGameForcesMiner
---@field trader ConfigGameForcesTrader
---@field wageInterval integer
---@field worker ConfigGameForcesWorker

---@class (exact) ConfigGameFreeCamera
---@field fastMultiplier integer
---@field mouseSensitivity number
---@field moveSpeed integer

---@class (exact) ConfigGameFreight
---@field budget integer[]
---@field exportAbove integer
---@field exportChance number
---@field galaxyDepth number
---@field galaxyDepthByItem table<string, integer>
---@field galaxyHours integer
---@field homeOnly string[]
---@field importBelow number
---@field importTo number
---@field maxLineBudgetShare number
---@field maxLines integer
---@field minExportWorth integer
---@field neighboursOnly string[]

---@class (exact) ConfigGameGalaxyRulesetsEntry
---@field name string
---@field weight integer

---@class (exact) ConfigGameGalaxySystemCount
---@field max integer
---@field min integer

---@class (exact) ConfigGameGalaxy : GalaxyGenConfig
---@field maxLinkStretch number
---@field maxLinksPerSystem integer
---@field maxLinksSecondRoute integer
---@field minSeparation number
---@field nearestLinks integer
---@field placementTries integer
---@field rulesets ConfigGameGalaxyRulesetsEntry[]
---@field systemCount ConfigGameGalaxySystemCount

---@class (exact) ConfigGameGalaxyEconomy
---@field frameBudget number
---@field haulerCycle integer
---@field interval integer
---@field legSeconds integer
---@field maxCatchUp integer
---@field maxRunsPerStep integer
---@field maxRunsPerSystem integer
---@field provisionalStations integer

---@class (exact) ConfigGameGravityWellsCharge
---@field moon number
---@field planet number
---@field star number

---@class (exact) ConfigGameGravityWellsCue
---@field edgeGain number
---@field thrumDepth number
---@field thrumEvery number
---@field thrumGain number

---@class (exact) ConfigGameGravityWellsInterdiction
---@field minDepth number
---@field range number

---@class (exact) ConfigGameGravityWellsPull
---@field moon number
---@field planet number
---@field star number

---@class (exact) ConfigGameGravityWells
---@field charge ConfigGameGravityWellsCharge
---@field cue ConfigGameGravityWellsCue
---@field floor number[]
---@field interdiction ConfigGameGravityWellsInterdiction
---@field masking number
---@field maxPull number
---@field pull ConfigGameGravityWellsPull

---@class (exact) ConfigGameHideoutsContrabandDemand
---@field hostilityBias number
---@field max number
---@field min number

---@class (exact) ConfigGameHideoutsContrabandStock
---@field cap integer
---@field restockEvery integer

---@class (exact) ConfigGameHideoutsHit
---@field base integer
---@field escorts integer[]
---@field perEscort integer
---@field time integer

---@class (exact) ConfigGameHideoutsRaid
---@field base integer
---@field escorts integer[]
---@field perEscort integer
---@field time integer

---@class (exact) ConfigGameHideoutsSmuggleTime
---@field base integer
---@field perJump integer

---@class (exact) ConfigGameHideoutsSmuggle
---@field base integer
---@field collateral integer
---@field perJump integer
---@field rewardShare number
---@field time ConfigGameHideoutsSmuggleTime
---@field units integer[]

---@class (exact) ConfigGameHideouts
---@field analyseRange number
---@field bribeFactor integer
---@field chance number
---@field contrabandBuy integer
---@field contrabandDemand ConfigGameHideoutsContrabandDemand
---@field contrabandForSale string[]
---@field contrabandMinSpread number
---@field contrabandSell number
---@field contrabandStock ConfigGameHideoutsContrabandStock
---@field fenceRate number
---@field fittings string[]
---@field hit ConfigGameHideoutsHit
---@field merchantCooldown integer
---@field merchantPlunderCap integer
---@field merchantPlunderCooldown integer
---@field merchantPlunderScale integer
---@field minHostility integer
---@field navLogChance number
---@field navLogShare number
---@field raid ConfigGameHideoutsRaid
---@field revealRange number
---@field smuggle ConfigGameHideoutsSmuggle
---@field standing number
---@field tipPrice integer
---@field tipShare number
---@field vectorShare number
---@field weights table<ContractKind, number>

---@class (exact) ConfigGameInfamy
---@field blackFlag integer
---@field job integer
---@field names string[]
---@field per1kFenced integer
---@field perHeat integer
---@field perPoint integer
---@field terrorFrom integer

---@class (exact) ConfigGameInfluenceClaim
---@field base integer
---@field standingPerShare number
---@field tariffHours number

---@class (exact) ConfigGameInfluenceGains
---@field bountyPerTier number
---@field chart number
---@field contract number
---@field equityPer10 number
---@field hideout number
---@field intel number
---@field majority number
---@field outpost number
---@field plunder number
---@field relief number
---@field shortage number
---@field terror number
---@field terrorSecurity number
---@field tradePer10k number
---@field tradeWanted integer

---@class (exact) ConfigGameInfluenceResist
---@field clan number
---@field fringe integer
---@field min number
---@field perJump number

---@class (exact) ConfigGameInfluenceTariff
---@field max integer
---@field perTaken integer

---@class (exact) ConfigGameInfluence
---@field claim ConfigGameInfluenceClaim
---@field claimRounds integer
---@field decay number
---@field embargoBelow number
---@field gains ConfigGameInfluenceGains
---@field guildFromTrade number
---@field guildRegen number
---@field guildTarget number
---@field ledgerKeep number
---@field resist ConfigGameInfluenceResist
---@field spill number
---@field takenKeep number
---@field tariff ConfigGameInfluenceTariff

---@class (exact) ConfigGameJumpDrive
---@field cooldown integer
---@field draught string
---@field embers { item: string, rest: number, tear: number, strain: number }[]
---@field restless number
---@field spoolTime integer
---@field tearLasts number

---@class (exact) ConfigGameProctors
---@field distance number
---@field every number[]
---@field grace number
---@field payShare number
---@field ships integer[]
---@field standing number

---@class (exact) ConfigGameStrayRaids
---@field distance number
---@field every number[]
---@field fleeAt number
---@field guards integer[]
---@field ships string[]
---@field spool number
---@field stay number

---@class (exact) ConfigGameNavigators
---@field grades NavigatorGrade[]
---@field insuredWait number
---@field noticedBy { dock: number, scan: number, tear: number }
---@field noticedStanding number
---@field strayChance number
---@field strays StrayGrade[]
---@field strayStay number
---@field passage number
---@field tollCut number

---@class (exact) ConfigGameJumpGatesPointsOfInterest
---@field max integer
---@field min integer

---@class (exact) ConfigGameJumpGates : JumpGateGenConfig
---@field activationRange number
---@field arrivalDistance number
---@field arrivalGrace integer
---@field beltDistance number
---@field departFade number
---@field entrySpeed number
---@field fadeTime integer
---@field graceSpeed number
---@field heightJitter number
---@field planetDistance number
---@field pointsOfInterest ConfigGameJumpGatesPointsOfInterest
---@field postWarpDelay integer
---@field radius number
---@field spoolTime number
---@field starDistance number

---@class (exact) ConfigGameLogisticsBrokerage
---@field galaxyDepthScale number
---@field globalCreditsPerHour integer
---@field perSystemCreditsPerHour integer
---@field transitSeconds integer
---@field transitSpread number

---@class (exact) ConfigGameLogisticsBuffer
---@field floor integer
---@field hours integer
---@field minRate number
---@field window integer

---@class (exact) ConfigGameLogisticsCourier
---@field maxJumps integer
---@field perJump number
---@field secondsPerJump integer

---@class (exact) ConfigGameLogisticsCrewChief
---@field hire integer
---@field wagePerHour integer

---@class (exact) ConfigGameLogisticsForeman
---@field hire integer
---@field lines integer
---@field wagePerHour integer

---@class (exact) ConfigGameLogisticsQuartermaster
---@field crewGrace integer
---@field denyFor integer
---@field grace integer
---@field hire integer
---@field maxThreshold integer
---@field threshold integer
---@field thresholdStep integer
---@field wagePerHour integer

---@class (exact) ConfigGameLogisticsRoles
---@field bonus number
---@field change integer

---@class (exact) ConfigGameLogisticsSecurity
---@field escortCover number
---@field escortLoss number
---@field hire integer
---@field wagePerHour integer

---@class (exact) ConfigGameLogisticsSkill
---@field courierDiscount number
---@field crewYield number
---@field escortCover number
---@field foremanSpeed number
---@field names string[]
---@field ranks integer[]

---@class (exact) ConfigGameLogisticsSurplus
---@field keepFactor integer
---@field keepMin integer
---@field minPriceShare number

---@class (exact) ConfigGameLogistics
---@field brokerage ConfigGameLogisticsBrokerage
---@field buffer ConfigGameLogisticsBuffer
---@field courier ConfigGameLogisticsCourier
---@field crewChief ConfigGameLogisticsCrewChief
---@field depth integer
---@field foreman ConfigGameLogisticsForeman
---@field maxRuns integer
---@field minProfitRatio integer
---@field planEvery integer
---@field quartermaster ConfigGameLogisticsQuartermaster
---@field roles ConfigGameLogisticsRoles
---@field security ConfigGameLogisticsSecurity
---@field skill ConfigGameLogisticsSkill
---@field surplus ConfigGameLogisticsSurplus

---@class (exact) ConfigGameLoot
---@field collectRange number
---@field color number[]
---@field fullWarningInterval integer
---@field lifetime integer
---@field lightIntensity integer
---@field lightRadius number
---@field pullSpeed number
---@field scale number
---@field tractorRange number

---@class (exact) ConfigGameManifestsRolesBlockadeRunner
---@field groups string[]
---@field kinds integer[]
---@field value integer[]

---@class (exact) ConfigGameManifestsRolesPirateMerchant
---@field pirateParts boolean
---@field value integer[]

---@class (exact) ConfigGameManifestsRoles
---@field blockadeRunner ConfigGameManifestsRolesBlockadeRunner
---@field pirateMerchant ConfigGameManifestsRolesPirateMerchant

---@class (exact) ConfigGameManifests
---@field roles ConfigGameManifestsRoles
---@field survival number[]

---@class (exact) ConfigGameMarket
---@field brokerFee number
---@field bulkLiquidationFactor number
---@field bulkLiquidationMaxPrice integer
---@field depth integer
---@field exoticBidDecayPower number
---@field exoticBidFloorMult number
---@field orderLifetime integer
---@field orderShare number
---@field overflowCeilingMult integer
---@field refreshInterval integer
---@field remoteJumps integer
---@field reserveShare number
---@field salesTax number
---@field scrapFactor number
---@field scrapMaxPrice integer
---@field stationMargin number

---@class (exact) ConfigGameMiningRarity
---@field common integer
---@field exotic number
---@field rare number
---@field uncommon number

---@class (exact) ConfigGameMining
---@field playerRange number
---@field playerScanInterval number
---@field rarity ConfigGameMiningRarity
---@field regrowPerSecond number
---@field rockRadiusScale number
---@field rocksPerBelt integer
---@field sellTime integer
---@field surplusAt number
---@field timePerUnit integer
---@field unitsPerScale number

---@class (exact) ConfigGameMoonsOps
---@field beamRange number
---@field fill integer
---@field minRealmSystems integer
---@field role string
---@field standoff number
---@field unitsPerHour integer

---@class (exact) ConfigGameMoons
---@field anchorSpeed number
---@field deploySeconds integer
---@field icyChance number
---@field lanceRange number
---@field minerals string[]
---@field ops ConfigGameMoonsOps
---@field regrowPerSecond number
---@field releaseSeconds integer
---@field showWithin number
---@field units integer

---@class (exact) ConfigGameOrbitCamera
---@field distance number
---@field maxDistance number
---@field minDistance number
---@field smoothing number
---@field zoomRatio number
---@field zoomSpeed number

---@class (exact) ConfigGameOutpostsDefense
---@field maxHealth integer
---@field maxShield integer
---@field offset number
---@field rebuildCost integer
---@field scale number
---@field shieldRegen integer
---@field sizeClass string

---@class (exact) ConfigGameOutpostsDockingBonusMaxPerOutpostHour
---@field hideout integer
---@field manufacturing integer
---@field refinery integer
---@field trading integer

---@class (exact) ConfigGameOutpostsDockingBonus
---@field diminishingDecay number
---@field exportRebateRate number
---@field globalHourlyCap integer
---@field interval integer
---@field maxPerOutpostHour ConfigGameOutpostsDockingBonusMaxPerOutpostHour
---@field rollingWindowSec integer
---@field tradeRate number

---@class (exact) ConfigGameOutpostsKindsHideout
---@field classes string[]
---@field description string
---@field isHideout boolean
---@field kit string
---@field lines integer
---@field name string

---@class (exact) ConfigGameOutpostsKindsManufacturing
---@field classes string[]
---@field description string
---@field kit string
---@field lines integer
---@field name string

---@class (exact) ConfigGameOutpostsKindsRefinery
---@field classes string[]
---@field description string
---@field kit string
---@field lines integer
---@field name string

---@class (exact) ConfigGameOutpostsKindsTrading
---@field classes table<string, number>
---@field description string
---@field kit string
---@field lines integer
---@field name string

---@class (exact) ConfigGameOutpostsKinds
---@field hideout ConfigGameOutpostsKindsHideout
---@field manufacturing ConfigGameOutpostsKindsManufacturing
---@field refinery ConfigGameOutpostsKindsRefinery
---@field trading ConfigGameOutpostsKindsTrading

---@class (exact) ConfigGameOutpostsOffscreen
---@field minerUnitsPerHour integer
---@field traderVisitsPerHour integer

---@class (exact) ConfigGameOutpostsUpkeepPerHour
---@field hideout integer
---@field manufacturing integer
---@field refinery integer
---@field trading integer

---@class (exact) ConfigGameOutpostsWholesale
---@field galaxyDepthScale number
---@field globalCreditsPerHour integer
---@field maxLocalBidShare number
---@field perSystemCreditsPerHour integer
---@field priceFactor number
---@field settlementSeconds integer

---@class (exact) ConfigGameOutposts
---@field beltSlots integer
---@field defense ConfigGameOutpostsDefense
---@field deployRange number
---@field dockingBonus ConfigGameOutpostsDockingBonus
---@field kinds ConfigGameOutpostsKinds
---@field minSpacing number
---@field minerMinPrice number
---@field offscreen ConfigGameOutpostsOffscreen
---@field orbitSlots integer
---@field order string[]
---@field scale number
---@field traderBudget integer
---@field traderMaxMarkup number
---@field upkeepPerHour ConfigGameOutpostsUpkeepPerHour
---@field wholesale ConfigGameOutpostsWholesale

---@class (exact) ConfigGameOverview
---@field asteroidRange number
---@field maxAsteroids integer
---@field maxRows integer
---@field refreshInterval number
---@field surveyMaxBonus integer
---@field surveyRangeBonus number

---@class (exact) ConfigGamePiracyRoles
---@field blockadeRunner boolean
---@field miner boolean
---@field pirateMerchant boolean
---@field pirateMiner boolean
---@field trader boolean
---@field worker boolean

---@class (exact) ConfigGamePiracy
---@field armedWeight number
---@field complyAt integer
---@field fightBelow number
---@field gunWeight number
---@field hailRange number
---@field leave string[]
---@field roles ConfigGamePiracyRoles
---@field rolls integer
---@field share number

---@class (exact) ConfigGamePlanets
---@field lanceRange number
---@field minerals string[]
---@field regrowPerSecond number
---@field units integer

---@class (exact) ConfigGamePlayerGunship
---@field enabled boolean
---@field maxHealth integer
---@field maxShield integer
---@field scale number
---@field shieldRegen integer
---@field turnScale string

---@class (exact) ConfigGamePolitiesClans
---@field max integer
---@field min integer
---@field perSystems integer

---@class (exact) ConfigGamePolitiesControl
---@field borderPenalty number
---@field capital integer
---@field clan number[]
---@field jitter number

---@class (exact) ConfigGamePolitiesDiplomacy
---@field allianceSupportMult number
---@field coolPact number
---@field deescalateRealm number
---@field escalateClan number
---@field escalateOpposite number
---@field escalateRealm number
---@field exhaustionBorder number
---@field exhaustionBorderCap number
---@field exhaustionDecayPeace number
---@field exhaustionDecayWar number
---@field exhaustionStrikeAttacker number
---@field exhaustionStrikeDefender number
---@field exhaustionTransferLoser number
---@field exhaustionTransferWinner number
---@field guildDefenseScale number
---@field guildRegenScale number
---@field truceChance number
---@field truceRelief number
---@field truceRounds integer[]
---@field truceThreshold number

---@class (exact) ConfigGamePolitiesLevels
---@field guardedFrom number
---@field interdictedFrom number
---@field lawlessFrom number
---@field margin number
---@field secureFrom number

---@class (exact) ConfigGamePolitiesPurges
---@field chance number
---@field focus number
---@field hit number[]

---@class (exact) ConfigGamePolitiesRaids
---@field chance number
---@field focus number
---@field hit number[]

---@class (exact) ConfigGamePolitiesRealmTarget
---@field min number
---@field perJump number

---@class (exact) ConfigGamePolitiesRealms
---@field max integer
---@field min integer
---@field perSystems integer

---@class (exact) ConfigGamePolities
---@field capitalFloor number
---@field clanTarget number
---@field clans ConfigGamePolitiesClans
---@field control ConfigGamePolitiesControl
---@field diplomacy ConfigGamePolitiesDiplomacy
---@field flipMargin number
---@field flipRounds integer
---@field flipTo number
---@field grace integer
---@field guildCut number
---@field hideoutShift number
---@field killShift number
---@field lawfulShare number
---@field levels ConfigGamePolitiesLevels
---@field minClanSystems integer
---@field noise number
---@field patrol number
---@field purges ConfigGamePolitiesPurges
---@field raid number
---@field raids ConfigGamePolitiesRaids
---@field realmTarget ConfigGamePolitiesRealmTarget
---@field realms ConfigGamePolitiesRealms
---@field regen number
---@field securityKillShift number
---@field support number
---@field tick integer

---@class (exact) ConfigGamePriceHistory
---@field interval integer
---@field samples integer

---@class (exact) ConfigGameProductionArchetype
---@field budgetMult number
---@field crew integer
---@field factories? integer
---@field flexBays integer
---@field hullworks? integer
---@field linesMax integer
---@field linesMin integer
---@field refineries? integer
---@field rentableLines integer

---@class (exact) ConfigGameProduction
---@field archetypes table<string, ConfigGameProductionArchetype>
---@field flexRetoolCooldown integer
---@field hullworksChance number
---@field linesMax integer
---@field linesMin integer
---@field localRefineryChance number
---@field maxLineInputValue integer
---@field minProfitRatio number
---@field noStationLines string[]
---@field refineryChance number
---@field shiftSeconds integer
---@field solarChance number
---@field stationCrew integer
---@field stockCeiling number
---@field timeScale integer
---@field urgentStockRatio number
---@field workersPerLine integer

---@class (exact) ConfigGameProgressionCopies
---@field fee integer
---@field speed number

---@class (exact) ConfigGameProgressionCopyDrops
---@field chance number
---@field minOutputValue integer
---@field runs integer[]

---@class (exact) ConfigGameProgressionMasteryTiersEntry
---@field bonusChance number
---@field fee number
---@field maxRuns integer
---@field minRuns integer
---@field runs integer
---@field speed number
---@field tier string

---@class (exact) ConfigGameProgressionMastery
---@field exponent number
---@field refSeconds integer
---@field tiers ConfigGameProgressionMasteryTiersEntry[]

---@class (exact) ConfigGameProgressionStarterSchematics
---@field classes string[]
---@field include string[]
---@field maxOutputValue integer

---@class (exact) ConfigGameProgression
---@field copies ConfigGameProgressionCopies
---@field copyDrops ConfigGameProgressionCopyDrops
---@field mastery ConfigGameProgressionMastery
---@field starterSchematics ConfigGameProgressionStarterSchematics

---@class (exact) ConfigGameRelief
---@field blockadeRise number
---@field blockadeRounds integer
---@field convoyJumpTime integer
---@field convoyLoss number[]
---@field convoyMult number
---@field convoyPerJump integer
---@field convoyRefund number
---@field convoyTime integer
---@field convoyWeight number
---@field deadline integer[]
---@field fillTo number
---@field gratefulContracts number
---@field gratitude integer
---@field kills integer[]
---@field maxAppeals integer
---@field mercPerKill number
---@field payMult number
---@field rebuildOrders integer
---@field scan integer
---@field shortageBelow number
---@field standing number
---@field units integer[]

---@class (exact) ConfigGameRenown
---@field deputyDiscount number
---@field deputyFrom integer
---@field job integer
---@field names string[]
---@field payoutPerRank number
---@field perKill integer
---@field perPoint integer
---@field perTier integer

---@class (exact) ConfigGameGatefire
---@field burnPerHour number
---@field emberTraffic number
---@field contract { premium: number[], units: integer }
---@field convoyLoss number[]
---@field fillPerHour number
---@field raids { every: number[], drainTo: number, darkChance: number, darkFor: number[], relight: { units: integer, pay: number } }
---@field war table<string, number>
---@field guttering number
---@field gutteringToll number
---@field perPassage table<string, number>
---@field queue number
---@field tank number
---@field toll table<string, number>
---@field tick number

---@class (exact) ConfigGameRemnant
---@field keepShare number
---@field leaveAt number
---@field minLoad integer
---@field minUnits integer
---@field regrowPerHour number
---@field timePerUnit number

---@class (exact) ConfigGameReputationDrift
---@field calm integer
---@field perMinute number

---@class (exact) ConfigGameReputationInitial
---@field pirate number
---@field security number
---@field trader number
---@field vesperate number

---@class (exact) ConfigGameReputationReparations
---@field margin number
---@field perPoint integer

---@class (exact) ConfigGameReputation
---@field damagePenalty number
---@field drift ConfigGameReputationDrift
---@field enemyKillBonus number
---@field hostilityWarningHits integer
---@field initial ConfigGameReputationInitial
---@field killPenalty number
---@field reparations ConfigGameReputationReparations

---@class (exact) ConfigGameSensorsApproach
---@field arrival number
---@field reaim number

---@class (exact) ConfigGameSensorsLeads
---@field base integer
---@field drift integer
---@field initialAge integer
---@field interval integer
---@field loudAbove number
---@field max integer
---@field patrolRange number
---@field stationRange number

---@class (exact) ConfigGameSensorsPulseQuiet
---@field loudness number
---@field time integer

---@class (exact) ConfigGameSensorsPulse
---@field attackRange number
---@field best number
---@field cooldown integer
---@field fixWindow integer
---@field goodAngle integer
---@field heardRange number
---@field quiet ConfigGameSensorsPulseQuiet
---@field single number

---@class (exact) ConfigGameSensorsScanAnalyseTime
---@field anomaly integer
---@field salvage integer
---@field ship integer
---@field station integer
---@field zone integer

---@class (exact) ConfigGameSensorsScanIdentifyTime
---@field anomaly integer
---@field salvage integer
---@field ship integer
---@field station integer
---@field zone integer

---@class (exact) ConfigGameSensorsScan
---@field analyseReach number
---@field analyseTime ConfigGameSensorsScanAnalyseTime
---@field identifyTime ConfigGameSensorsScanIdentifyTime
---@field locateRate number
---@field locatedFloor integer
---@field locatedShare number
---@field maxStrength integer
---@field minStrength number
---@field noticeAfter number
---@field passiveShare number
---@field reach integer

---@class (exact) ConfigGameSensorsTrails
---@field detectRange number
---@field drop integer
---@field life integer
---@field noticeRange number
---@field renotify integer

---@class (exact) ConfigGameSensors
---@field approach ConfigGameSensorsApproach
---@field detectRange number
---@field evaluateEvery number
---@field leads ConfigGameSensorsLeads
---@field markers integer
---@field maxNoise integer
---@field noiseShare number
---@field pulse ConfigGameSensorsPulse
---@field range number
---@field refresh integer
---@field scan ConfigGameSensorsScan
---@field strength { [1]: number, [2]: string }[]
---@field trails ConfigGameSensorsTrails

---@class (exact) ConfigGameShipFlight
---@field angularDrag number
---@field bumpSpeedMin number
---@field bumpSpeedShare number
---@field bumpSpin number
---@field chaseSteering string
---@field invertPitch boolean
---@field invertYaw boolean
---@field linearDrag number
---@field maxSpeedGame number
---@field maxTurnAccel number
---@field maxTurnRate number
---@field restitution number
---@field rollRateShare number
---@field steeringDecay number
---@field stickCurve number
---@field stickDeadZone number
---@field stickRadius number
---@field thrustForward number
---@field thrustRight number
---@field thrustUp number
---@field turnRateGain number

---@class (exact) ConfigGameShipHulls
---@field drag integer[]
---@field mass integer[]
---@field radius number[]
---@field scale number[]

---@class (exact) ConfigGameSmuggling
---@field contrabandGroup string
---@field hotTime integer
---@field playerCooldown integer
---@field scanCooldown integer
---@field scanRange number
---@field scanTime integer

---@class (exact) ConfigGameStarHazard
---@field hullBurn number
---@field inner integer
---@field outer integer
---@field shieldDrain number

---@class (exact) ConfigGameTargeting
---@field base integer
---@field cap integer
---@field min integer
---@field perMount integer

---@class (exact) ConfigGameTradeHostility
---@field finishedMult table<integer, number>
---@field hideoutBuyMult number
---@field hideoutRawMult number
---@field importScale table<integer, number>
---@field rawMult table<integer, number>

---@class (exact) ConfigGameTrade
---@field buyCeiling integer
---@field buyCeilingByGroup table<string, integer>
---@field defaultPrice integer
---@field hostility ConfigGameTradeHostility
---@field maxScarcity number
---@field minScarcity number
---@field minTargetUnits integer
---@field moonMineralTargetValue integer
---@field priceSoftness integer
---@field spread number
---@field startStockMax number
---@field startStockMin number
---@field targetValue integer
---@field targetValueByGroup table<string, integer>

---@class (exact) ConfigGameTravelDriveDropOut
---@field margin number
---@field reaction number

---@class (exact) ConfigGameTravelDriveMaxSpeedByZone
---@field moon number
---@field openSpace number
---@field planet number
---@field star number

---@class (exact) ConfigGameTravelDrive
---@field asteroidClearance number
---@field asteroidKeepRadius number
---@field chargeRequired integer
---@field dropOut ConfigGameTravelDriveDropOut
---@field fieldStandoff number
---@field maxSpeedByZone ConfigGameTravelDriveMaxSpeedByZone
---@field rampDownSpeed number
---@field rampUpSpeed number
---@field speedMultiplier integer

---@class (exact) ConfigGameWantedCrimes
---@field contraband integer
---@field demand integer
---@field hit integer
---@field kill integer
---@field killSecurity integer
---@field stolen integer

---@class (exact) ConfigGameWantedLawful
---@field security boolean
---@field trader boolean

---@class (exact) ConfigGameWanted
---@field awayDecay number
---@field crimes ConfigGameWantedCrimes
---@field decay number
---@field finePerHeat integer
---@field hunterInterval integer[]
---@field huntersAt integer
---@field lawful ConfigGameWantedLawful
---@field maxHeat integer
---@field pirateStanding number
---@field refuseAt integer
---@field stars integer[]

---@class (exact) ConfigGame
---@field academy ConfigGameAcademy
---@field actionBar ConfigGameActionBar
---@field anomalies ConfigGameAnomalies
---@field asteroidFields AsteroidFieldSpec
---@field attrition ConfigGameAttrition
---@field autoPilot ConfigGameAutoPilot
---@field autoTarget boolean
---@field bounties BountyBoardConfig
---@field cargo ConfigGameCargo
---@field chaseCamera ConfigGameChaseCamera
---@field cloak ConfigGameCloak
---@field contracts ContractBoardConfig
---@field debug ConfigGameDebug
---@field demand ConfigGameDemand
---@field dispoFriendlyThreshold number
---@field dispoHostileThreshold number
---@field dispoMax integer
---@field dispoMin integer
---@field dispoName string[]
---@field dispoNeutral integer
---@field docking ConfigGameDocking
---@field droneSpeed integer
---@field droneType integer
---@field economy ConfigGameEconomy
---@field enemies integer
---@field equity ConfigGameEquity
---@field factionGear ConfigGameFactionGear
---@field factions ConfigGameFactions
---@field factory ConfigGameFactory
---@field fame ConfigGameFame
---@field fitting ConfigGameFitting
---@field forces ConfigGameForces
---@field freeCamera ConfigGameFreeCamera
---@field freight ConfigGameFreight
---@field galaxy ConfigGameGalaxy
---@field galaxyEconomy ConfigGameGalaxyEconomy
---@field gravityWells ConfigGameGravityWells
---@field hideouts ConfigGameHideouts
---@field hostility NpcHostilityConfig
---@field infamy ConfigGameInfamy
---@field influence ConfigGameInfluence
---@field jumpDrive ConfigGameJumpDrive
---@field jumpGates ConfigGameJumpGates
---@field logistics ConfigGameLogistics
---@field loot ConfigGameLoot
---@field manifests ConfigGameManifests
---@field market ConfigGameMarket
---@field marketEvents MarketEventsConfig
---@field mining ConfigGameMining
---@field moonTexRes integer
---@field navigators ConfigGameNavigators
---@field proctors ConfigGameProctors
---@field strayRaids ConfigGameStrayRaids
---@field moons ConfigGameMoons
---@field npc NpcConfig
---@field orbitCamera ConfigGameOrbitCamera
---@field outposts ConfigGameOutposts
---@field overview ConfigGameOverview
---@field piracy ConfigGamePiracy
---@field pirateLord PirateLordConfig
---@field planetAirSteps integer
---@field planetMotion boolean
---@field planetTexRes integer
---@field planets ConfigGamePlanets
---@field playerArmy PlayerArmyConfig
---@field playerGunship ConfigGamePlayerGunship
---@field polities ConfigGamePolities
---@field priceHistory ConfigGamePriceHistory
---@field production ConfigGameProduction
---@field progression ConfigGameProgression
---@field relief ConfigGameRelief
---@field renown ConfigGameRenown
---@field gatefire ConfigGameGatefire
---@field remnant ConfigGameRemnant
---@field reputation ConfigGameReputation
---@field sensors ConfigGameSensors
---@field shipFlight ConfigGameShipFlight
---@field shipHulls ConfigGameShipHulls
---@field smuggling ConfigGameSmuggling
---@field sovereignGear SovereignGearConfig
---@field starHazard ConfigGameStarHazard
---@field targeting ConfigGameTargeting
---@field trade ConfigGameTrade
---@field travelDrive ConfigGameTravelDrive
---@field wanted ConfigGameWanted
---@field weaponGroup integer

---@class (exact) ConfigGenCompArmorStats
---@field healthCurr integer
---@field healthMax integer
---@field name string

---@class (exact) ConfigGenCompBayBeamStats
---@field autoTarget boolean
---@field charge integer
---@field colorB integer
---@field colorG number
---@field colorR number
---@field cooldown integer
---@field damage integer
---@field damageType integer
---@field healthCurr integer
---@field healthMax integer
---@field heat integer
---@field name string
---@field range number
---@field size integer
---@field weaponRPM integer
---@field weaponRPMDeviation number

---@class (exact) ConfigGenCompBayCannonStats
---@field autoTarget boolean
---@field charge integer
---@field colorB integer
---@field colorG number
---@field colorR number
---@field cooldown integer
---@field damage integer
---@field damageType integer
---@field healthCurr integer
---@field healthMax integer
---@field heat integer
---@field name string
---@field range number
---@field size integer
---@field weaponRPM integer
---@field weaponRPMDeviation number

---@class (exact) ConfigGenCompBayProjStats
---@field damage integer
---@field damageType integer
---@field guidanceType integer
---@field healthCurr integer
---@field healthMax integer
---@field name string
---@field range number
---@field speed integer
---@field type integer
---@field weaponRPM integer
---@field weaponRPMDeviation number

---@class (exact) ConfigGenCompBayPulseStats
---@field autoTarget boolean
---@field charge integer
---@field colorBodyB number
---@field colorBodyG number
---@field colorBodyR number
---@field colorLightB number
---@field colorLightG number
---@field colorLightR integer
---@field cooldown integer
---@field damage integer
---@field damageType integer
---@field healthCurr integer
---@field healthMax integer
---@field heat integer
---@field name string
---@field range number
---@field size integer
---@field speed integer
---@field spread number
---@field weaponRPM integer
---@field weaponRPMDeviation number

---@class (exact) ConfigGenCompBayRailStats
---@field autoTarget boolean
---@field colorB integer
---@field colorG integer
---@field colorR integer
---@field cooldown integer
---@field damage integer
---@field damageType integer
---@field healthCurr integer
---@field healthMax integer
---@field heat integer
---@field name string
---@field range number
---@field size integer
---@field weaponRPM integer
---@field weaponRPMDeviation integer

---@class (exact) ConfigGenCompCapacitorStats
---@field chargeCurr integer
---@field chargeMax integer
---@field chargeRate integer
---@field healthCurr integer
---@field healthMax integer
---@field name string

---@class (exact) ConfigGenCompCloakStats
---@field draw number
---@field healthCurr integer
---@field healthMax integer
---@field name string
---@field rating integer

---@class (exact) ConfigGenCompCommunicatorStats
---@field healthCurr integer
---@field healthMax integer
---@field name string
---@field rating integer

---@class (exact) ConfigGenCompComputerStats
---@field healthCurr integer
---@field healthMax integer
---@field lockCount integer
---@field lockStrength integer
---@field mappingSpeed integer
---@field name string
---@field rating integer

---@class (exact) ConfigGenCompDroneStats
---@field droneRange number
---@field droneSpeed integer
---@field droneType integer
---@field dronesActive integer
---@field dronesCurr integer
---@field dronesMax integer
---@field healthCurr integer
---@field healthMax integer
---@field name string
---@field rateOfFire integer
---@field reloadTime integer

---@class (exact) ConfigGenCompHullStats
---@field healthCurr integer
---@field healthMax integer
---@field name string

---@class (exact) ConfigGenCompInventoryStats
---@field capacity integer
---@field healthCurr integer
---@field healthMax integer
---@field name string
---@field stateroom boolean

---@class (exact) ConfigGenCompSensorStats
---@field healthCurr integer
---@field healthMax integer
---@field lockBreaking integer
---@field mappingRange number
---@field name string
---@field rating integer
---@field scanDetail integer
---@field scanSpeed integer

---@class (exact) ConfigGenCompShieldStats
---@field colorB integer
---@field colorG number
---@field colorR number
---@field healthCurr integer
---@field healthMax integer
---@field name string
---@field resistances integer[]
---@field reviveRate integer
---@field strengthCurr integer
---@field strengthMax integer

---@class (exact) ConfigGenCompThrusterStats
---@field healthCurr integer
---@field healthMax integer
---@field maneuverMax integer
---@field name string
---@field speedMax integer

---@class (exact) ConfigGenCompTurretBeamStats
---@field autoTarget boolean
---@field charge integer
---@field colorB integer
---@field colorG number
---@field colorR number
---@field cooldown integer
---@field damage integer
---@field damageType integer
---@field healthCurr integer
---@field healthMax integer
---@field heat integer
---@field name string
---@field range number
---@field size integer
---@field weaponRPM integer
---@field weaponRPMDeviation number

---@class (exact) ConfigGenCompTurretProjStats
---@field damage integer
---@field damageType integer
---@field guidanceType integer
---@field healthCurr integer
---@field healthMax integer
---@field name string
---@field range number
---@field speed integer
---@field type integer
---@field weaponRPM integer
---@field weaponRPMDeviation number

---@class (exact) ConfigGenCompTurretPulseStats
---@field autoTarget boolean
---@field charge integer
---@field colorBodyB integer
---@field colorBodyG number
---@field colorBodyR number
---@field colorLightB integer
---@field colorLightG number
---@field colorLightR number
---@field damage integer
---@field damageType integer
---@field healthCurr integer
---@field healthMax integer
---@field name string
---@field range number
---@field size integer
---@field speed integer
---@field spread number
---@field weaponRPM integer
---@field weaponRPMDeviation number

---@class (exact) ConfigGenCompTurretRailStats
---@field autoTarget boolean
---@field colorB integer
---@field colorG integer
---@field colorR integer
---@field cooldown integer
---@field damage integer
---@field damageType integer
---@field healthCurr integer
---@field healthMax integer
---@field heat integer
---@field name string
---@field range number
---@field size integer
---@field weaponRPM integer
---@field weaponRPMDeviation integer

---@class (exact) ConfigGen
---@field compArmorStats ConfigGenCompArmorStats
---@field compBayBeamStats ConfigGenCompBayBeamStats
---@field compBayCannonStats ConfigGenCompBayCannonStats
---@field compBayProjStats ConfigGenCompBayProjStats
---@field compBayPulseStats ConfigGenCompBayPulseStats
---@field compBayRailStats ConfigGenCompBayRailStats
---@field compCapacitorStats ConfigGenCompCapacitorStats
---@field compCloakStats ConfigGenCompCloakStats
---@field compCommunicatorStats ConfigGenCompCommunicatorStats
---@field compComputerStats ConfigGenCompComputerStats
---@field compDroneStats ConfigGenCompDroneStats
---@field compHullStats ConfigGenCompHullStats
---@field compInventoryStats ConfigGenCompInventoryStats
---@field compSensorStats ConfigGenCompSensorStats
---@field compShieldStats ConfigGenCompShieldStats
---@field compThrusterStats ConfigGenCompThrusterStats
---@field compTurretBeamStats ConfigGenCompTurretBeamStats
---@field compTurretProjStats ConfigGenCompTurretProjStats
---@field compTurretPulseStats ConfigGenCompTurretPulseStats
---@field compTurretRailStats ConfigGenCompTurretRailStats
---@field debug boolean
---@field massAsteroidExp number[]
---@field massAsteroidTrue number
---@field massPlanetTrue number
---@field massStarTrue number
---@field minimumDistancePlacementMaxTries integer
---@field nAIPlayers integer
---@field nAsteroids integer
---@field nBeltSize fun(rng: RNG): number
---@field nDustClouds integer
---@field nDustFlecks integer
---@field nEconNPCs integer
---@field nEscortNPCs integer
---@field nFieldSize fun(rng: RNG): number
---@field nFields integer
---@field nFieldsMax integer
---@field nPirateNPCs integer
---@field nPlanets integer
---@field nPlanetsMax integer
---@field nStars fun(rng: RNG): number
---@field nStations integer
---@field nebulaMaxBrightness number
---@field nebulaMeanBrightness number
---@field nebulaRes integer
---@field objectEmissions integer[][]
---@field objectEmissionsDropoff integer[]
---@field origin Position
---@field planetComponents integer[][]
---@field planetInventorySize integer
---@field radiusAsteroidTrue integer
---@field radiusPlanetTrue integer
---@field radiusStarTrue integer
---@field randomizeAIPlayers boolean
---@field randomizeEconNPCs boolean
---@field randomizeEscortNPCs boolean
---@field randomizePirateNPCs boolean
---@field scaleAsteroid integer
---@field scaleFieldAsteroid integer
---@field scalePlanet number
---@field scalePlanetBack integer
---@field scalePlanetMod number
---@field scalePlanetModBack integer
---@field scalePlanetModReal integer
---@field scalePlanetReal integer
---@field scaleStar integer
---@field scaleStation integer
---@field scaleSystem number
---@field scaleSystemBack integer
---@field scaleSystemReal integer
---@field shipComponents integer[][]
---@field shipHullManuM number[]
---@field shipHullMass integer[]
---@field shipHullRadius integer[]
---@field shipHullScale integer[]
---@field shipHullTranM number[]
---@field shipInventorySize integer
---@field shipRes integer
---@field sizePlanet integer
---@field stationComponents integer[][]
---@field stationHullMass integer[]
---@field stationInventorySize integer
---@field stationMinimumDistance number
---@field uniqueShips boolean
---@field zFarBack integer
---@field zFarReal integer
---@field zNearBack number
---@field zNearReal number
---@field uvMapping? boolean
---@field uvMapRes? integer

---@class (exact) ConfigJitTune
---@field callUnroll integer
---@field hotExit integer
---@field hotLoop integer
---@field instUnroll integer
---@field loopUnroll integer
---@field maxConst integer
---@field maxMCode integer
---@field maxRecord integer
---@field maxSide integer
---@field maxSnap integer
---@field maxTrace integer
---@field recUnroll integer
---@field sizeMCode integer
---@field trySide integer

---@class (exact) ConfigJit
---@field dumpasm boolean
---@field loom boolean
---@field profile boolean
---@field profileInit boolean
---@field profileVM boolean
---@field tune ConfigJitTune
---@field verbose boolean

---@class (exact) ConfigRenderBelt
---@field lodBlend integer
---@field workers integer

---@class (exact) ConfigRenderCamera
---@field fov number
---@field zFar integer
---@field zNear number

---@class (exact) ConfigRenderDebug
---@field showBuffers boolean
---@field timedPasses boolean

---@class (exact) ConfigRenderFade
---@field enabled boolean
---@field seconds number

---@class (exact) ConfigRenderFarDots
---@field abovePx number
---@field belowPx number
---@field brightness number
---@field cullPx number
---@field enabled boolean
---@field footprint number
---@field minPx integer

---@class (exact) ConfigRenderGeneral
---@field deferredLighting boolean
---@field downSampleRate integer
---@field frustumCulling boolean
---@field fullscreen boolean
---@field fullscreenExclusive boolean
---@field presentMode integer
---@field renderScale integer
---@field superSampleRate number
---@field textureQuality integer
---@field vsync boolean

---@class (exact) ConfigRenderLooksAliases
---@field deep string
---@field lt string
---@field meridian string
---@field realistic string
---@field redux string

---@class (exact) ConfigRenderLooks
---@field aliases ConfigRenderLooksAliases
---@field default string
---@field names table<string, string>
---@field order string[]
---@field presets table<string, LookPreset>

---@class (exact) ConfigRenderPostFxAberration
---@field enable boolean
---@field strength number

---@class (exact) ConfigRenderPostFxBloom
---@field enable boolean
---@field glow integer
---@field glowTint number[]
---@field haze number
---@field knee number
---@field radius integer
---@field spread number
---@field threshold number

---@class (exact) ConfigRenderPostFxColorgrade
---@field brightness number
---@field contrast integer
---@field enable boolean
---@field gain integer[]
---@field gamma integer[]
---@field lift number[]
---@field mode string
---@field preExposure integer
---@field saturation number
---@field temperature number
---@field tint integer
---@field vibrance number

---@class (exact) ConfigRenderPostFxDither
---@field enable boolean
---@field strength integer

---@class (exact) ConfigRenderPostFxFilm
---@field enable boolean
---@field grain integer

---@class (exact) ConfigRenderPostFxFxaa
---@field edgeThreshold number
---@field edgeThresholdMin number
---@field enable boolean
---@field strength number

---@class (exact) ConfigRenderPostFxRadialblur
---@field center number[]
---@field enable boolean
---@field scanlines integer
---@field strength integer

---@class (exact) ConfigRenderPostFxSharpen
---@field enable boolean
---@field strength number

---@class (exact) ConfigRenderPostFxTonemapAutoExpose
---@field enable boolean
---@field maxTarget number
---@field minTarget number
---@field speedDown number
---@field speedUp number

---@class (exact) ConfigRenderPostFxTonemapLimitTheory
---@field black number
---@field k number
---@field keepHue integer
---@field power number
---@field scale number
---@field toe integer

---@class (exact) ConfigRenderPostFxTonemapLut
---@field file string
---@field strength integer

---@class (exact) ConfigRenderPostFxTonemapSplitTone
---@field across number[][]
---@field diagonal number[][]
---@field enable boolean
---@field points number[][]
---@field strength number
---@field up number[][]

---@class (exact) ConfigRenderPostFxTonemap
---@field autoExpose ConfigRenderPostFxTonemapAutoExpose
---@field enable boolean
---@field exposure number
---@field limitTheory ConfigRenderPostFxTonemapLimitTheory
---@field lut ConfigRenderPostFxTonemapLut
---@field mode string
---@field splitTone ConfigRenderPostFxTonemapSplitTone

---@class (exact) ConfigRenderPostFxVignette
---@field beforeCurve boolean
---@field enable boolean
---@field hardness integer
---@field strength number

---@class (exact) ConfigRenderPostFx
---@field aberration ConfigRenderPostFxAberration
---@field bloom ConfigRenderPostFxBloom
---@field colorgrade ConfigRenderPostFxColorgrade
---@field dither ConfigRenderPostFxDither
---@field film ConfigRenderPostFxFilm
---@field fxaa ConfigRenderPostFxFxaa
---@field radialblur ConfigRenderPostFxRadialblur
---@field sharpen ConfigRenderPostFxSharpen
---@field tonemap ConfigRenderPostFxTonemap
---@field vignette ConfigRenderPostFxVignette

---@class (exact) ConfigRenderRenderState
---@field cullFace boolean

---@class (exact) ConfigRenderShipLightsEngine
---@field intensity number
---@field radius integer

---@class (exact) ConfigRenderShipLightsHeadlamp
---@field cone number
---@field enabled boolean
---@field intensity number
---@field radius integer

---@class (exact) ConfigRenderShipLightsLamp
---@field intensity number
---@field radius number

---@class (exact) ConfigRenderShipLights
---@field engine ConfigRenderShipLightsEngine
---@field headlamp ConfigRenderShipLightsHeadlamp
---@field lamp ConfigRenderShipLightsLamp

---@class (exact) ConfigRenderSpeedFeelAberration
---@field boosting number
---@field travel number

---@class (exact) ConfigRenderSpeedFeelBoostEase
---@field omega number

---@class (exact) ConfigRenderSpeedFeelDustLayersEntry
---@field cell number
---@field color number[]
---@field count integer
---@field fadeIn? number[]
---@field maxSpeed integer
---@field widthPx number

---@class (exact) ConfigRenderSpeedFeelDustTravel
---@field brightness number
---@field bubbleRadius number
---@field curl number
---@field streakCells number
---@field width number

---@class (exact) ConfigRenderSpeedFeelDust
---@field fullAt number
---@field layers ConfigRenderSpeedFeelDustLayersEntry[]
---@field restOpacity number
---@field streakTime number
---@field travel ConfigRenderSpeedFeelDustTravel

---@class (exact) ConfigRenderSpeedFeelFirstPerson
---@field radialBlur number
---@field ring number
---@field travelDrive number

---@class (exact) ConfigRenderSpeedFeelFov
---@field boost number
---@field boostKick number
---@field flight number
---@field kickDecay number
---@field spring number
---@field travel number
---@field travelKick number

---@class (exact) ConfigRenderSpeedFeelImpulsesAbilityKick
---@field cap number
---@field minGap number
---@field trauma number

---@class (exact) ConfigRenderSpeedFeelImpulsesAbilityLight
---@field cap number
---@field minGap number
---@field trauma number

---@class (exact) ConfigRenderSpeedFeelImpulsesAbilityPulse
---@field cap number
---@field minGap number
---@field trauma number

---@class (exact) ConfigRenderSpeedFeelImpulsesDebrisImpact
---@field baseTrauma number
---@field cap number
---@field damageRef number
---@field damageTrauma number
---@field maxSingle number
---@field minGap number

---@class (exact) ConfigRenderSpeedFeelImpulsesExplosionBySizeClassCapital
---@field maxDist number
---@field refDist number
---@field trauma number

---@class (exact) ConfigRenderSpeedFeelImpulsesExplosionBySizeClassLarge
---@field maxDist number
---@field refDist number
---@field trauma number

---@class (exact) ConfigRenderSpeedFeelImpulsesExplosionBySizeClassMedium
---@field maxDist number
---@field refDist number
---@field trauma number

---@class (exact) ConfigRenderSpeedFeelImpulsesExplosionBySizeClassSmall
---@field maxDist number
---@field refDist number
---@field trauma number

---@class (exact) ConfigRenderSpeedFeelImpulsesExplosionBySizeClass
---@field capital ConfigRenderSpeedFeelImpulsesExplosionBySizeClassCapital
---@field large ConfigRenderSpeedFeelImpulsesExplosionBySizeClassLarge
---@field medium ConfigRenderSpeedFeelImpulsesExplosionBySizeClassMedium
---@field small ConfigRenderSpeedFeelImpulsesExplosionBySizeClassSmall

---@class (exact) ConfigRenderSpeedFeelImpulsesExplosion
---@field bySizeClass ConfigRenderSpeedFeelImpulsesExplosionBySizeClass
---@field cap number
---@field defaultSizeClass string
---@field falloffExponent number
---@field minGap number

---@class (exact) ConfigRenderSpeedFeelImpulsesHazardPulse
---@field cap number
---@field minGap number
---@field trauma number

---@class (exact) ConfigRenderSpeedFeelImpulsesHullHit
---@field baseTrauma number
---@field cap number
---@field damageRef number
---@field damageTrauma number
---@field maxSingle number
---@field minGap number

---@class (exact) ConfigRenderSpeedFeelImpulsesJumpArrive
---@field cap number
---@field minGap number
---@field trauma number

---@class (exact) ConfigRenderSpeedFeelImpulsesJumpDepart
---@field cap number
---@field minGap number
---@field trauma number

---@class (exact) ConfigRenderSpeedFeelImpulsesShieldBreak
---@field cap number
---@field minGap number
---@field trauma number

---@class (exact) ConfigRenderSpeedFeelImpulsesShieldHit
---@field baseTrauma number
---@field cap number
---@field damageRef number
---@field damageTrauma number
---@field maxSingle number
---@field minGap number

---@class (exact) ConfigRenderSpeedFeelImpulses
---@field abilityKick ConfigRenderSpeedFeelImpulsesAbilityKick
---@field abilityLight ConfigRenderSpeedFeelImpulsesAbilityLight
---@field abilityPulse ConfigRenderSpeedFeelImpulsesAbilityPulse
---@field debrisImpact ConfigRenderSpeedFeelImpulsesDebrisImpact
---@field explosion ConfigRenderSpeedFeelImpulsesExplosion
---@field hazardPulse ConfigRenderSpeedFeelImpulsesHazardPulse
---@field hullHit ConfigRenderSpeedFeelImpulsesHullHit
---@field jumpArrive ConfigRenderSpeedFeelImpulsesJumpArrive
---@field jumpDepart ConfigRenderSpeedFeelImpulsesJumpDepart
---@field shieldBreak ConfigRenderSpeedFeelImpulsesShieldBreak
---@field shieldHit ConfigRenderSpeedFeelImpulsesShieldHit

---@class (exact) ConfigRenderSpeedFeelRadialBlur
---@field boost number
---@field travel number

---@class (exact) ConfigRenderSpeedFeelSettings
---@field aberration boolean
---@field dust boolean
---@field fov boolean
---@field intensity number
---@field radialBlur boolean
---@field shake boolean
---@field shakeIntensity number
---@field travelDrive boolean
---@field vignette boolean

---@class (exact) ConfigRenderSpeedFeelShake
---@field boostKick number
---@field boostRumble number
---@field chargeRumble number
---@field dropKick number
---@field travelKick number
---@field travelRumble number

---@class (exact) ConfigRenderSpeedFeelTravelDrive
---@field ahead number
---@field gain number
---@field minRadius number
---@field size number

---@class (exact) ConfigRenderSpeedFeelTravelExit
---@field blink number
---@field blinkTime number
---@field duration number
---@field expandTo number
---@field style string

---@class (exact) ConfigRenderSpeedFeelVignette
---@field boost number
---@field travel number
---@field well number

---@class (exact) ConfigRenderSpeedFeel
---@field aberration ConfigRenderSpeedFeelAberration
---@field boostEase ConfigRenderSpeedFeelBoostEase
---@field dust ConfigRenderSpeedFeelDust
---@field facing number[]
---@field firstPerson ConfigRenderSpeedFeelFirstPerson
---@field fov ConfigRenderSpeedFeelFov
---@field impulses ConfigRenderSpeedFeelImpulses
---@field radialBlur ConfigRenderSpeedFeelRadialBlur
---@field settings ConfigRenderSpeedFeelSettings
---@field shake ConfigRenderSpeedFeelShake
---@field travelDrive ConfigRenderSpeedFeelTravelDrive
---@field travelExit ConfigRenderSpeedFeelTravelExit
---@field vignette ConfigRenderSpeedFeelVignette

---@class (exact) ConfigRenderWindow
---@field defaultResX integer
---@field defaultResY integer

---@class (exact) ConfigRender
---@field belt ConfigRenderBelt
---@field camera ConfigRenderCamera
---@field debug ConfigRenderDebug
---@field fade ConfigRenderFade
---@field farDots ConfigRenderFarDots
---@field general ConfigRenderGeneral
---@field looks ConfigRenderLooks
---@field postFx ConfigRenderPostFx
---@field renderState ConfigRenderRenderState
---@field shipLights ConfigRenderShipLights
---@field speedFeel ConfigRenderSpeedFeel
---@field window ConfigRenderWindow

---@class (exact) ConfigUIGeneralTrackerBracketingRenderDistances
---@field Asteroid integer
---@field Colony integer
---@field Jumpgate integer
---@field Planet number
---@field Ship integer
---@field Station number

---@class (exact) ConfigUIGeneral
---@field controlBarHeight integer
---@field cursorStyle integer
---@field cursorX integer
---@field cursorY integer
---@field defaultControl string
---@field drawHud boolean
---@field holdToConfirm number
---@field hudFade boolean
---@field hudPopupTime integer
---@field hudScale integer
---@field hudStyle integer
---@field maxTrackingRange number
---@field overviewFilterOrder string
---@field overviewFilters string
---@field overviewSort string
---@field overviewSortDescending boolean
---@field rangeDistances integer[]
---@field sensorsDisplayed boolean
---@field showIndicatorNames boolean
---@field showTrackers boolean
---@field trackerBracketingRenderDistances ConfigUIGeneralTrackerBracketingRenderDistances
---@field trackerObjectOcclusion number

---@class (exact) ConfigUI
---@field general ConfigUIGeneral

---@class (exact) ConfigWeaponsDeathExplosionPreset
---@field duration number
---@field lightIntensity number
---@field lightRadius number
---@field secondary integer
---@field size number

---@class (exact) ConfigWeapons
---@field deathExplosion table<string, ConfigWeaponsDeathExplosionPreset>
---@field targetPriorityByRole table<string, table<string, number>>
