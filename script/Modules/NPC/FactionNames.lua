--- Procedural names for the galaxy's powers (Modules/NPC/Polities.lua):
--- realms that hold constellations of systems, pirate clans on the fringes,
--- and the merchants' guild. Each game's names come from its galaxy seed,
--- so a saved game keeps them.
---@class (exact) FactionNames
---@field root fun(rng: RNG, used: table<string, boolean>): string
---@field realm fun(rng: RNG, used: table<string, boolean>, index: integer): string, string, string, number[]
---@field clan fun(rng: RNG, used: table<string, boolean>, index: integer): string, string, number[]
---@field guild fun(rng: RNG, used: table<string, boolean>): string, string
local FactionNames = {}

local ONSETS = {
    "Ae", "Al", "Ar", "Bel", "Cal", "Cor", "Dra", "El", "Eth", "Fal", "Gal", "Hal", "Ith", "Kae",
    "Kor", "Lys", "Mor", "Nyr", "Or", "Pyr", "Quel", "Rha", "Sel", "Sol", "Tal", "Thal", "Ul",
    "Vae", "Vor", "Xan", "Ys", "Zer",
}
local MIDDLES = { "a", "e", "i", "o", "ae", "ia", "", "" }
local CODAS = {
    "ra", "ris", "thas", "dor", "nyx", "mir", "lune", "vane", "thea", "rion", "dris", "goth",
    "vex", "seth", "lan", "cor", "thys", "mar", "dun", "wyn",
}

-- {R} is the realm's root name
local REALMS = {
    "The {R} Concord", "Dominion of {R}", "The {R} Hegemony", "Throne of {R}", "Covenant of {R}",
    "The {R} Ascendancy", "Free Worlds of {R}", "The {R} Compact", "Imperium of {R}",
    "The {R} Directorate", "Sovereignty of {R}", "The {R} Synod",
}
local TROOPERS = { "Warden", "Lancer", "Sentinel", "Marshal", "Templar", "Vigil", "Cohort", "Paladin" }

local CLAN_ADJECTIVES = {
    "Crimson", "Ashen", "Hollow", "Black", "Gilded", "Rusted", "Sable", "Howling", "Bleeding",
    "Pale", "Starving", "Cinder", "Shattered", "Grinning", "Drowned", "Iron",
}
local CLAN_NOUNS = {
    "Maw", "Fang", "Corsairs", "Reavers", "Choir", "Lanterns", "Brood", "Tide", "Wake", "Hand",
    "Crows", "Jackals", "Knives", "Saints", "Hounds", "Veil",
}
local GUILDS = {
    "The {R} Mercantile Compact", "Guild of {R}", "The {R} Trade Syndicate", "The {R} Exchange",
    "Consortium of {R}",
}

local LAWFUL_COLORS = {
    { 0.35, 0.65, 1.0 }, { 0.45, 0.9, 0.6 }, { 0.95, 0.85, 0.4 }, { 0.75, 0.6, 1.0 },
    { 0.4, 0.9, 0.95 },
}
local CLAN_COLORS = {
    { 1.0, 0.3, 0.25 }, { 1.0, 0.55, 0.2 }, { 0.95, 0.3, 0.65 }, { 0.8, 0.45, 0.3 },
}

---@generic T
---@param rng RNG
---@param list T[]
---@return T
local function pick(rng, list)
    return list[rng:getInt(1, #list)]
end

--- A root name, e.g. "Thalarion": a few syllables, not one already used.
---@param rng RNG
---@param used table<string, boolean>
---@return string
function FactionNames.root(rng, used)
    local name, onset = "", ""
    for _ = 1, 30 do
        onset = pick(rng, ONSETS)
        -- No two roots start alike; no vowel piled on a vowel
        local middle = onset:find("[aeiou]$") and "" or pick(rng, MIDDLES)
        name = onset .. middle .. pick(rng, CODAS)
        if not used[name] and not used["onset:" .. onset] and #name <= 10 then break end
    end
    used[name] = true
    used["onset:" .. onset] = true
    return name
end

---@param rng RNG
---@param used table<string, boolean>
---@param index integer which realm (its colour)
---@return string name, string short, string trooper, number[] color
function FactionNames.realm(rng, used, index)
    local root = FactionNames.root(rng, used)
    local name = pick(rng, REALMS):gsub("{R}", root)
    local trooper = pick(rng, TROOPERS)
    for _ = 1, 10 do
        if not used["trooper:" .. trooper] then break end
        trooper = pick(rng, TROOPERS)
    end
    used["trooper:" .. trooper] = true
    return name, root, trooper, LAWFUL_COLORS[(index - 1) % #LAWFUL_COLORS + 1]
end

---@param rng RNG
---@param used table<string, boolean>
---@param index integer which clan (its colour)
---@return string name, string short, number[] color
function FactionNames.clan(rng, used, index)
    ---@type string
    local short
    for _ = 1, 20 do
        if rng:getUniform() < 0.25 then
            short = FactionNames.root(rng, used) .. "'s " .. pick(rng, CLAN_NOUNS)
        else
            short = pick(rng, CLAN_ADJECTIVES) .. " " .. pick(rng, CLAN_NOUNS)
        end
        if not used[short] then break end
    end
    used[short] = true
    local name = short:find("'s ") and short or ("The " .. short)
    return name, short, CLAN_COLORS[(index - 1) % #CLAN_COLORS + 1]
end

---@param rng RNG
---@param used table<string, boolean>
---@return string name, string short
function FactionNames.guild(rng, used)
    local root = FactionNames.root(rng, used)
    return (pick(rng, GUILDS):gsub("{R}", root)), root
end

return FactionNames
