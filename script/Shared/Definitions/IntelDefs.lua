-- Intel the player can sell or follow (doc/script/intel.md): what a piece is worth to a faction, how it
-- loses its value, how sightings are told apart, and how often a wreck holds a black box.

---@alias IntelWhat "loss"|"fleet"|"battle"|"station"|"wormhole"
---@alias IntelHow "box"|"log"|"sighting"

local IntelDefs = {}

---How many wrecks still hold their ship's black box.
IntelDefs.BoxChance = 0.5

---The seconds in which a piece loses half its value, by what it is about: a fleet has flown on in
---minutes, a station stays where it is.
---@type table<IntelWhat, number>
IntelDefs.HalfLifeS = { fleet = 600, battle = 1800, loss = 7200, station = 14400, wormhole = 1800 }

---Below this share of its value a sighting is old news and is forgotten.
IntelDefs.Forgotten = 0.05

---What a piece is worth before anyone's interest in it: these shares of the start prices of the hulls and
---the cargo it tells of, at least `least`; a station's place, and a wormhole's while it is open, a flat price.
IntelDefs.Worth = { hulls = 0.06, cargo = 0.08, least = 100, station = 400,
    wormhole = 2500 }

---How rare a piece is, by how it was learned: a black box is the one original, a wreck's log can be read
---by whoever flies by. A log from the history (`history`) is rarer than either.
---@type table<IntelHow|"history", number>
IntelDefs.Rarity = { box = 1.5, log = 1, sighting = 1, history = 3 }

---Each sale to another faction leaves a piece less of a secret: its value is multiplied by this.
IntelDefs.SoldFactor = 0.6
---What an encrypted black box pays against an open one, except to the faction whose code it is.
IntelDefs.LockedFactor = 0.5

---How much a faction cares, from 0 to 1: `own` for a ship of its own it lost, `none` for the affairs of
---those it has no quarrel with; between them it grows with how badly the two stand (`FactionManager:relation`).
---`killer` is for the enemy who killed the ship rather than the one it killed.
IntelDefs.Care = { own = 1, none = 0.1, killer = 0.5 }

---What a broker takes to decrypt a black box: a share of its ship's hull at the start prices.
IntelDefs.Decrypt = { hull = 0.02, least = 50 }

---A sighting of ships, looked for every `tickS`: a fleet is `fleetMin` warships of one faction within
---`rangeM` of one of them, a battle `battleMin` on each of two hostile sides where ships were just attacked
---(`danger`, `ThreatSystem:dangerAt`). The same one seen again within `renewS` is the same piece, brought up
---to date.
IntelDefs.Sighting = { tickS = 5, rangeM = 30e3, fleetMin = 4, battleMin = 2, danger = 1, renewS = 900 }

---The pieces kept at most: past it the least worth keeping go.
IntelDefs.Kept = 40

return IntelDefs
