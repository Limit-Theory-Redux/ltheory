-- What the player can know of the world and how it is found (doc/script/discovery.md): the levels of
-- knowledge, what the player knows when a game starts, the ranges of passive detection, the system
-- scan, resolving and surveying, and what data sells for at a cartographic agency.
--
-- Ranges are fractions of the system's reach (how far its farthest body or belt lies from its star),
-- so they hold in a small system and a wide one alike; a body's own ranges grow with its size.

---@alias DiscoveryLevel 0|1|2|3|4

local DiscoveryDefs = {}

---@enum DiscoveryLevels
DiscoveryDefs.Level = {
    Unknown = 0,  -- nothing
    Detected = 1, -- that something is there, roughly where, how strong
    Located = 2,  -- its kind and exact position
    Surveyed = 3, -- its details: name, size, owner, market
    Mapped = 4,   -- close-range detail: a body's resources and sites, a signal's contents
}

-- The key of a game's first find among its system's signals: a gutted hauler near an ore field, whose old
-- mining laser still works.
DiscoveryDefs.FirstFind = "first"

DiscoveryDefs.LevelNames = { [0] = "Unknown", "Detected", "Located", "Surveyed", "Mapped" }

---What the player knows when a game starts, by the New Game setting's id. `everything` turns
---discovery off: every thing reads as mapped (the testbeds and games before discovery).
---@type { id: string, name: string, text: string }[]
DiscoveryDefs.StartKnowledge = {
    { id = "home", name = "Homeworld", text = "The start system's star, your start planet and its stations." },
    { id = "system", name = "Home system", text = "Every body and station of the start system." },
    { id = "charted", name = "Charted space", text = "The start system, and where its holder's systems are." },
    { id = "everything", name = "Everything", text = "Discovery off: everything is known." },
}

---The things that can be known, by what they are: `passive` detects one within the range and locates
---it within `locate`, as fractions of the system's reach; `size` scales a body's ranges with the square
---root of its radius over the median of its kind's (a gas giant is seen from farther than a moon),
---between half and twice. `survey` is how close (in its
---own radii) the player's ship must stay for `surveyS` seconds to survey it; `mapS` more seconds
---there maps it. Stations are also surveyed by docking.
DiscoveryDefs.Things = {
    star = { passive = math.huge, locate = math.huge, survey = 40, surveyS = 4, mapS = 8 },
    planet = { passive = 0.45, locate = 0.18, size = true, survey = 12, surveyS = 4, mapS = 8 },
    moon = { passive = 0.2, locate = 0.08, size = true, survey = 12, surveyS = 3, mapS = 6 },
    station = { passive = 0.12, locate = 0.05, survey = 10, surveyS = 3, mapS = nil },
    field = { passive = 0.15, locate = 0.06, survey = 1.2, surveyS = 4, mapS = 8 },
    zone = { passive = 0.2, locate = 0.1, survey = 1, surveyS = 3, mapS = nil },
    signal = { passive = 0.06, locate = 0.015, survey = 6, surveyS = 3, mapS = 6 },
    -- A big sight (`Modules/Sights`): its middle is small, but it is seen across the system.
    sight = { passive = math.huge, locate = 0.04, survey = 400, surveyS = 4, mapS = nil },
}

---The system scan: it charges for `chargeS` seconds, then detects every thing within `radius` (of the
---system's reach) and counts the system's things. A thing it detects is placed within an uncertainty
---of `uncertainty` times its distance (a far one is less sure), at least `minUncertainty` of the reach;
---it locates any thing within `locate` at once.
DiscoveryDefs.Scan = { chargeS = 2.5, cooldownS = 6, radius = 1.5, locate = 0.04, uncertainty = 0.08, minUncertainty = 0.004 }

---Resolving: a detected thing within `range` (of the reach) that the player's ship points at, within
---`coneDeg` of its nose, for `holdS` seconds is located; the uncertainty shrinks while the aim holds.
DiscoveryDefs.Resolve = { range = 0.7, coneDeg = 6, holdS = 3 }

---How far (of the system's reach) the player's ship sees other ships: they are contacts, not things
---known for good, shown on the map while within it.
DiscoveryDefs.ContactRange = 0.08

---The slow clock of passive detection and surveying, in seconds.
DiscoveryDefs.TickS = 1

---What a cartographic agency pays for data the player gathered (not bought or told), by thing and
---level; a first discovery pays `firstBonus` times more. A thing's data sells once.
DiscoveryDefs.Prices = {
    star = { [3] = 300, [4] = 900 },
    planet = { [3] = 400, [4] = 1400 },
    moon = { [3] = 150, [4] = 500 },
    station = { [3] = 120 },
    field = { [3] = 200, [4] = 700 },
    zone = { [3] = 160 },
    signal = { [2] = 250, [3] = 900, [4] = 2200 },
    system = { [3] = 1500 },
}
DiscoveryDefs.FirstBonus = 1.5

---What a cartographic agency asks for its charts: the live system's bodies and stations, located
---(`chart`) or surveyed (`survey`), the outlines of the systems linked to one the player knows, and
---star charts of the unvisited systems linked to the live one (`starcharts`: their bodies and
---stations located on arrival).
DiscoveryDefs.ChartPrices = { chart = 1200, survey = 4000, outlines = 800, starcharts = 2500 }

---The name of a level.
---@param level integer
---@return string
function DiscoveryDefs.levelName(level)
    return DiscoveryDefs.LevelNames[level] or "Unknown"
end

---The level of a name ("detected"), case ignored, or nil.
---@param name string|integer
---@return integer|nil
function DiscoveryDefs.levelOf(name)
    if type(name) == "number" then return name end
    for level, n in pairs(DiscoveryDefs.LevelNames) do
        if n:lower() == tostring(name):lower() then return level end
    end
    return nil
end

return DiscoveryDefs
