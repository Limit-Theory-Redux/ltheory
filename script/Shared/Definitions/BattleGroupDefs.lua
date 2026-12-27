---The battle groups a faction keeps (doc/script/projects.md): a capital ship and the ships that fly
---with it, as one wing it leads. A group is a standing `BattleGroup` project at a station; its ships
---are the owner's own, by kind (`ShipKindDefs`), the leading kind first.

---@class BattleGroupShips
---@field kind string A `ShipKindDefs` key
---@field count integer

---@class BattleGroupDefinition
---@field id string
---@field name string
---@field ships BattleGroupShips[] The capital first, then its escorts and fighters

---@type table<string, BattleGroupDefinition>
local BattleGroups = {
    -- A battleship, a destroyer that keeps fighters off it, a frigate and a pair of fighters.
    Line = {
        id = "Line",
        name = "Line group",
        ships = { { kind = "Battleship", count = 1 }, { kind = "Destroyer", count = 1 },
            { kind = "Frigate", count = 1 }, { kind = "Fighter", count = 2 } },
    },
    -- A cruiser that acts alone, with a corvette and a fighter to scout and screen for it.
    Cruiser = {
        id = "Cruiser",
        name = "Cruiser group",
        ships = { { kind = "Cruiser", count = 1 }, { kind = "Corvette", count = 1 }, { kind = "Fighter", count = 1 } },
    },
    -- Two frigates and a flight of fighters.
    Squadron = {
        id = "Squadron",
        name = "Frigate squadron",
        ships = { { kind = "Frigate", count = 2 }, { kind = "Fighter", count = 4 } },
    },
}

return BattleGroups
