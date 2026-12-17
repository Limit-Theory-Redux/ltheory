-- The coarse history model's rates (`CivModel`), a year at a time, in credits and ships, measured from
-- 24-hour `Testbeds/EconomySim` runs (doc/script/history.md, "Calibration"). Each rate keeps the daily
-- measurement it comes from.

local DAY_PER_YEAR = 365

local measured = {
    -- Station credits grew 450k -> 868k over 22 h across nine stations.
    stationNetPerDay = (868000 - 450000) / 22 * 24 / 9,
    -- The faction's treasury grew about 5.5k an hour once its fleet was built.
    treasuryNetPerDay = 5500 * 24,
    -- Ships lost and bought in a day, the system's fleet holding at about 15.
    shipsLostPerDay = 8,
    shipsBoughtPerDay = 14,
    fleetPerSystem = 15,
    -- A Solo hull at the shipyard's asking price.
    hullCost = 10400,
}

---@class CivRates
local CivRates = {
    measured = measured,
    -- What a station makes a year net of its own costs, kept by the station.
    stationNet = measured.stationNetPerDay * DAY_PER_YEAR,
    -- What the faction's treasury takes from a system's stations a year: its net, plus what it spent on
    -- ships in the measurement (bought ships), spread over the nine stations.
    stationTax = (measured.treasuryNetPerDay + measured.shipsBoughtPerDay * measured.hullCost) * DAY_PER_YEAR / 9,
    -- The share of a ship lost a year in peace (raids, accidents): lost a day over the fleet.
    attrition = measured.shipsLostPerDay * DAY_PER_YEAR / measured.fleetPerSystem,
    hullCost = measured.hullCost,
    -- The fleet a system of nine stations keeps (haulers, miners and fighters), a station's share.
    fleetPerStation = measured.fleetPerSystem / 9,
    -- The most stations a system holds: this many at the poorest, this many more at the best
    -- habitability (the standard system has nine).
    minStations = 4,
    extraStations = 26,
    -- A new station's cost: what nine stations' production chain earns in about two years.
    stationCost = measured.stationNetPerDay * DAY_PER_YEAR * 2,
    -- Population, in millions: a station supports this many at full prosperity, growing at most this
    -- share a year toward it.
    popPerStation = 0.5,
    popGrowth = 0.03,
    -- Colonies (doc/script/history.md#colonies): the most worlds a system has that people live on; the
    -- people a colony supports on a world of full habitability, millions; the people that make it a
    -- settlement, and a city; what a colony weighs in who controls its system, in stations; and a
    -- year's chance that a faction with means founds a colony on a free world of its systems.
    maxWorlds = 4,
    colonyPop = 2,
    settlementPop = 0.2,
    cityPop = 1,
    colonyWeight = 1,
    colonyChance = 0.02,
    -- A treasury keeps this many years of its systems' tax before it invests the rest.
    reserveYears = 0.5,
    -- A treasury holds at most this many years of its tax; the rest flows back into its systems.
    treasuryYears = 10,
    -- A seeded faction starts with at most this many days of its system's tax (a live treasury spends as
    -- it earns: the measured one starts at 60k and holds tens of thousands), scaled by how full the
    -- history left its coffers.
    seedTreasuryDays = 2,
    -- Research a year from a share of tax, and the research the first era takes (each era takes twice
    -- the last, and makes this much more than the last per station).
    researchShare = 0.05,
    eraResearch = 2e9,
    eraOutput = 1.15,
    -- Diplomacy: tension a year per shared border link, its decay, and the tension a war starts at;
    -- war weariness a year at war, and the weariness that ends a war in a treaty.
    tensionPerBorder = 0.04,
    tensionDecay = 0.85,
    warAt = 1.0,
    wearinessPerYear = 0.12,
    peaceAt = 1.0,
    -- A war year: each side loses this share of the other's strength in ships; a border system falls
    -- to an attacker this many times stronger.
    battleLoss = 0.08,
    conquestRatio = 1.6,
    -- Events, a year: a large faction's far system secedes; a broke faction collapses; plague; a faction
    -- with means settles an unowned neighbouring system.
    secessionChance = 0.001,
    -- A large faction charters a sub-faction in one of its systems (`EventsProcess:charter`): each system's
    -- chance, a year.
    charterChance = 0.0003,
    -- The share of a holding's station tax a governor takes as its levy, by the governor's kind of state
    -- (`NameCulture.KindOfPolity`): empires take the most, unions the least.
    levy = { Empire = 0.3, Kingdom = 0.25, Corporation = 0.2, TradingGuild = 0.15, DemocraticUnion = 0.1,
        TribalUnion = 0.1 },
    collapseYears = 8,
    -- Order and piracy (`CivOrderProcess`): what keeping full order in a system of piracy 0.5 costs a
    -- year, a station's share; the share of output and growth full lawlessness costs; how much dearer
    -- full lawlessness at both ends makes carrying goods along a link (times the carry cost); and how
    -- much harder it makes settling (a frontier is lawless by nature: at 1 the history spread so
    -- little that a third of its systems' goods sat at their price ceiling; 0.25 keeps the market near
    -- main's).
    securityCost = 0.15 * (measured.treasuryNetPerDay + measured.shipsBoughtPerDay * measured.hullCost) * DAY_PER_YEAR / 9,
    lawlessOutput = 0.4,
    lawlessCarry = 2,
    lawlessSettle = 0.25,
    plagueChance = 0.002, -- each system's, a year
    plagueToll = 0.25,
    colonizeChance = 0.15,
}

return CivRates
