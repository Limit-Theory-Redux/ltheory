-- Diplomacy in the running game (doc/script/diplomacy.md). What agreements weigh and how long they run is the
-- history's (`Shared/Diplomacy`), the same for the player and for every realm.
return {
    -- Seconds between two looks at truces, wars and what is owed.
    lookS = 2,
    -- Seconds between two readings of what the player has for the history.
    factsS = 20,
    -- Seconds goods promised in a deal have to arrive in.
    bringS = 7200,
    -- Seconds before an agreement ends at which the player is told.
    warnS = 600,
}
