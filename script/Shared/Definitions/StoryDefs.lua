-- The player's own story (doc/script/story.md): how often the game looks for something new to it, what it keeps, how
-- entries of a kind are joined, and how long its film takes.

---@class StoryKind
---@field big boolean|nil Kept for good and never joined; the first of its kind (`StoryEntry.first`) always is
---@field join string[]|nil The facts two small ones must share to become one entry with a number
---@field joinS number|nil Seconds of play after which the next one is an entry of its own

---@class StoryDefs
local StoryDefs = {
    -- Seconds between two looks at the galaxy's map and at what the player owns.
    LookS = 60,
    -- The most changes of the map and the most entries kept, and the share left after room was made.
    Changes = 5000,
    Entries = 500,
    Room = 0.9,
    -- Ships lost in a fight from which on it is a big one.
    BigFight = 8,
    ---@type table<string, StoryKind>
    Kinds = {
        start = { big = true }, since = { big = true }, died = { big = true }, wentOn = { big = true },
        ship = { big = true }, shipLost = { big = true }, captured = { big = true },
        built = { big = true }, stationLost = { big = true }, stationKill = { big = true },
        rank = { big = true }, faction = { big = true }, find = { big = true },
        grown = { join = { "place", "name" } },
        kills = { join = { "place", "what", "realm" } },
        fight = { join = { "place" }, joinS = 86400 },
        job = { join = { "place", "what" } },
        mapped = { join = { "place" } },
    },
    -- The film: seconds in all, for each step and after the last, and what a step weighs in them.
    Film = {
        least = 20, most = 45, step = 1.2, leastStep = 0.6, hold = 3,
        weight = { entry = 1.6, map = 1, stations = 0.4 },
        -- Entries named on the map at once, and seconds a system takes to its new owner's colour.
        named = 3, blendS = 0.5,
    },
}

return StoryDefs
