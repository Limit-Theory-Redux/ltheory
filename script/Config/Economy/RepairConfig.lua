-- What stations ask for mending a ship, and how fast they do it (`Modules/Docking/Managers/ShipRepair`,
-- doc/script/docking.md).
return {
    -- The share of a hull's alloy and steel (its drydock recipe's) that mending all of it takes.
    metalShare = 0.5,
    -- The labour, as a share of that metal's start prices; it rises with the station's lawlessness, twice as much
    -- where there is no order at all.
    labourShare = 0.25,
    -- The share of the whole hull mended in a simulated second.
    perS = 0.01,
    -- A captain has their ship mended when less than this share of its hull is left.
    captainBelow = 0.8,
}
