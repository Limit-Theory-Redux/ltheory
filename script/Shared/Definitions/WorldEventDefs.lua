-- The happenings of the game a listener can be told of (`WorldEvents`): each kind with the fields of
-- its payload and their types, which `WorldEvents:check` holds a report to. Types: "entity" (an
-- `Entity`), "number", "string", "boolean", "table", "item" (an item id) and "any"; a field whose
-- type ends in "?" may be nil.

---@alias WorldEventKind
---| "ShipLost"       a ship was destroyed; `record` is its loss record (`LossRecords`)
---| "StationLost"    a station was destroyed
---| "SiteLost"       an unfinished station or its depot is no more; what is stored there goes to `to`
---| "DepotRobbed"    raiders took goods from the depot (`station`) of an unfinished station
---| "DepotLost"      such a depot was destroyed, and `site` waits for another
---| "StationBuilt"   a building was finished: a new station, or an `extension` of one
---| "PersonDied"     someone died with their ship or station; `figureId` is who they were in the history, `by` whose attack it was
---| "WreckMade"      a lost ship left its wreck; `record` is the wreck's log
---| "WreckGone"      a wreck left the world: "emptied" (salvaged), "broken", "aged" (too many) or "cleared" (the scene ended)
---| "Examined"       a ship reached a wreck and looked at it
---| "Scanned"        the player's scan read more of a ship or a wreck than was known: `level` 3 who it is, 4 its cargo and log too (`ScanReads`)
---| "Salvaged"       a ship took an item out of a wreck
---| "DockRequested"  a ship asked a station for a port; `waits`: all are taken, and it holds outside until one is free
---| "Docked"         a ship came to rest in a station's port
---| "Undocked"       a ship left a station's port, or its docking was let go
---| "Retreating"     a ship broke off a fight for the state of its hull (`CombatTacticsSystem`); `from` is whom it fought
---| "HelpCalled"     an unarmed ship came under attack and calls for help (`SelfDefenceSystem`); `by` attacks it
---| "RaidBegun"      a raider closed in on its prey (`RaidSystem`)
---| "RaidEnded"      and it is over: `outcome` is a `RaidOutcome`, `by` whoever saved the ship; what was taken is `cargo`, or `credits`
---| "StationRaidBegun" raiders lie off a station and hold it up (`StationRaidSystem`); `ships` of them
---| "StationRaidEnded" and it is over: "robbed" of `units` worth `worth`, "beatenOff" (by `by`, if known) or "givenUp"; what was taken is `cargo`
---| "BattleBegun"    a fight grew into a battle (`BattleSystem`)
---| "BattleEnded"    nobody fights in it any more; `winner` is the `BattleSide` whose enemies are all gone
---| "Surrendered"    a ship gave up to `by`: its cargo, credits or itself (`what`, `SurrenderSystem`)
---| "Captured"       a ship that gave up was taken over by `by`, whose owner's it is now
---| "Traded"         a market settled a trade
---| "ShortageBegan"  a station has had next to nothing left of an input for a while (`ShortageSystem`): `fill` of what it keeps; `cause` is what is known of why
---| "ShortageEnded"  it has enough of it again, after `lasted` seconds
---| "ConvoyEnded"    a trade convoy is no more (`ConvoySystem`): `outcome` "home", "lost" (no cargo ship of it is left) or "broken" (it gave up); `traded`: it had been to the other end
---| "FarShipLost"    a ship of the player's was lost in another `system`, or on the way between two (`FarAssets`)
---| "ContractTaken"  a ship took a job board contract
---| "ContractEnded"  a taken contract ended: "served", "lapsed" or "given up"
---| "MissionEnded"   a mission of the player's ended; `missionKind` is its `MissionDefs` id, `outcome` how
---| "ProjectEnded"   a project ended: "done", "failed" or "cancelled"
---| "PhotoTaken"     a photo passed a commission: `mission` is its mission, `score` 0 to 1, `path` the file
---| "ZoneEntered"    a ship flying a navigation order came into a zone
---| "ZoneLeft"       it left one
---| "PlayerDied"     the person the player is died with the `ship` they flew, by `by`'s attack, if anyone's
---| "PlayerWentOn"   the player is someone else now, in `ship`: `as` "captain", "heir", "free" or "newcomer" (`Succession`)
---| "PlayerUsed"     the player used an action or opened a screen (`action` names it)
---| "Discovered"     what the player knows of a thing rose (`Knowledge`): `space` and `key` name it, `level` is its new level
---| "SystemScanned"  the player's system scan swept the system (`found` things newly detected)
---| "DataSold"       the player sold exploration data at a station's cartographic agency
---| "WarStrike"      a war front's enemy sent a strike wing through its gate (`WarFrontSystem`)
---| "FleetOrderEnded" an admiral's `plan` ("attack" or "defend") is over: `outcome` "reached" or "failed"
---| "Offence"        a witnessed crime went into the law's books (`LawSystem`): `owner` is the offender's key, `realm` the faction whose law it broke

---@type table<WorldEventKind, table<string, string>>
return {
    ShipLost = { ship = "entity", record = "table" },
    StationLost = { station = "entity", faction = "entity?" },
    SiteLost = { station = "entity", to = "entity?" },
    DepotRobbed = { station = "entity", site = "entity", by = "entity", units = "number" },
    DepotLost = { station = "entity", site = "entity" },
    StationBuilt = { station = "entity", extension = "boolean" },
    PersonDied = { person = "entity", name = "string", figureId = "number?", by = "entity?" },
    WreckMade = { wreck = "entity", record = "table" },
    WreckGone = { wreck = "entity", why = "string" },
    Examined = { by = "entity", entity = "entity" },
    Scanned = { by = "entity", entity = "entity", level = "number" },
    Salvaged = { by = "entity", entity = "entity", item = "item", units = "number" },
    DockRequested = { ship = "entity", station = "entity", waits = "boolean" },
    Docked = { ship = "entity", station = "entity" },
    Undocked = { ship = "entity", station = "entity?" },
    Retreating = { ship = "entity", from = "entity?" },
    HelpCalled = { ship = "entity", by = "entity" },
    RaidBegun = { ship = "entity", by = "entity" },
    RaidEnded = { ship = "entity", raider = "entity?", outcome = "string", by = "entity?",
        cargo = "table?", credits = "number?" },
    StationRaidBegun = { station = "entity", by = "entity", ships = "number" },
    ShipSaved = { ship = "entity", by = "entity" },
    StationRaidEnded = { station = "entity", outcome = "string", by = "entity?", units = "number", worth = "number",
        cargo = "table?" },
    BattleBegun = { battle = "table" },
    BattleEnded = { battle = "table", winner = "table?" },
    Surrendered = { ship = "entity", by = "entity", what = "string" },
    Captured = { ship = "entity", by = "entity" },
    Traded = { buyer = "entity", seller = "entity", item = "item", units = "number", price = "number" },
    ShortageBegan = { station = "entity", item = "item", fill = "number", cause = "table?" },
    ShortageEnded = { station = "entity", item = "item", lasted = "number" },
    ConvoyEnded = { key = "string", faction = "number", home = "number", away = "number", outcome = "string", traded = "boolean",
        lost = "number", killer = "number?", raiders = "boolean", cargo = "table" },
    FarShipLost = { name = "string", system = "number?" },
    ContractTaken = { ship = "entity", project = "entity", contractKind = "string" },
    ContractEnded = { ship = "entity", project = "entity?", contractKind = "string", why = "string" },
    MissionEnded = { mission = "entity", missionKind = "string", outcome = "string", tracked = "boolean" },
    ProjectEnded = { project = "entity", status = "string" },
    PhotoTaken = { mission = "entity", score = "number", path = "string" },
    ZoneEntered = { ship = "entity", zone = "entity" },
    ZoneLeft = { ship = "entity", zone = "entity" },
    PlayerDied = { name = "string", ship = "entity", by = "entity?" },
    PlayerWentOn = { as = "string", name = "string", ship = "entity" },
    PlayerUsed = { action = "string" },
    Discovered = { space = "string", key = "number", entity = "entity?", what = "string", level = "number", how = "string", first = "boolean" },
    SystemScanned = { found = "number" },
    DataSold = { station = "entity?", credits = "number", count = "number" },
    FleetOrderEnded = { leader = "entity", plan = "string", outcome = "string" },

    WarStrike = { attacker = "entity", target = "entity", ships = "number", wave = "string" },
    Offence = { offender = "entity?", owner = "string", realm = "entity?", crime = "string", fine = "number", bounty = "number" },
}
