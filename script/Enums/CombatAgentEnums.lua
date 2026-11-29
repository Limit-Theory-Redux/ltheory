---@alias CombatTask integer An `Enums.CombatTask` value

-- What a fighting ship does on its job: a patrol guards its faction's station and engages hostile
-- ships near it; a raid hunts the traders and miners of the factions it is hostile to; an escort
-- flies with one ship (its ward) and engages hostile ships near it.
Enums.CombatTask = {
    Patrol = 1,
    Raid = 2,
    Escort = 3,
}
