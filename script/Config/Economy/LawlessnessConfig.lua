-- Lawlessness in the live game (`Shared/Law/Lawlessness.lua`, `LawlessnessSystem`, doc/script/law.md):
-- how it is reckoned at each station, and what it does to the raiders a system starts with and to what
-- its factions spend on defense. All levels are 0 (orderly) to 1 (lawless).
return {
    -- Economy seconds between two passes over the system's stations, and the stations a frame of one.
    passS = 30,
    stationsPerFrame = 4,
    -- A system's lawlessness without a history.
    noHistory = 0.1,

    -- A station's threat and the danger round it (`ThreatSystem`) at which they raise its lawlessness the
    -- most (a raid is 3), and the share of the way to lawless they raise it then.
    threatFull = 9,
    threatShare = 0.5,
    -- Patrols near a station at which they lower its lawlessness the most, and the share they take off then.
    -- Near is within `patrolM` metres.
    patrolsFull = 4,
    patrolShare = 0.5,
    patrolM = 150e3,

    -- Raiders a system starts with, from its piracy: none below `piratesAt`, then from the least to the most.
    piratesAt = 0.15,
    piratesLeast = 2,
    piratesMost = 8,
    -- Danger hotspots a system starts with at full piracy, and the danger of each then.
    hotspotsMost = 4,
    hotspotDanger = 6,

    -- A faction's defense budget as a share of what it earns: at least and at most. It is the share of its
    -- earnings the faction expects to lose at its stations' lawlessness: `lossShare` of them at full. Each
    -- fleet interval the budget closes `defenseStep` of the gap to that.
    defenseFloor = 0.01,
    defenseCap = 0.1,
    lossShare = 0.4,
    defenseStep = 0.1,

    -- What full lawlessness adds to a station's prices, less in proportion below it: its asks by more than
    -- its bids, so the spread widens; and to the freight fee it offers a hauler.
    askPremium = 0.25,
    bidPremium = 0.1,
    freightPremium = 1,
    -- What crew hired at full lawlessness ask over their role's share of the earnings, as a share of it.
    hazardPay = 0.5,
}
