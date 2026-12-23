local ShipNames = require("Shared.Generation.ShipNames")

--- Factions: who is hostile to whom. A faction is also the ship's Targetable
--- team, so the weapon batteries use the same names (a battery engages the
--- teams its faction is hostile to; see WeaponBattery's `hostileTeams`).
---
--- Every realm and pirate clan of the galaxy is a faction of its own, its
--- id "p1", "p2", ... (Modules/NPC/Polities.lua); so are the player and the
--- merchants' guild ("trader"). Each faction is of a kind:
---
--- - `Factions.Security`: lawful, a realm (its navy is a system's security)
--- - `Factions.Pirate`: a pirate clan
--- - `Factions.Trader`: the guild
--- - `Factions.Player`: the player and their forces
--- - `Factions.Vesperate`: the navigators' guild, with no territory: its
---   Proctors (Modules/NPC/Proctors.lua)
---
--- Who is hostile to whom goes by kind (Config.game.factions), and two
--- pirate clans are hostile to each other. With the player it is the
--- player's standing with that one faction (Reputation).
---
--- The roles of res/data/npcs.toml name a kind; a ship spawned in a system
--- is of that kind's faction there (`here`): the realm that holds or
--- patrols it, the clan that holds or raids it. Before there is a galaxy
--- (the test scenarios), the kinds stand in as factions of their own.
---@class (exact) Factions
---@field Player string
---@field Security string
---@field Trader string
---@field Pirate string
---@field Vesperate string
---@field polities fun(): Polities
---@field reputation fun(): Reputation
---@field polity fun(faction: string|nil): Polity|nil
---@field kind fun(faction: string|nil): string
---@field isPirate fun(faction: string|nil): boolean
---@field isLawful fun(faction: string|nil): boolean
---@field here fun(kind: string, systemId?: integer): string
---@field all fun(): string[]
---@field isHostile fun(a: string, b: string): boolean
---@field hostileTeams fun(faction: string): string[]
---@field name fun(faction: string): string
---@field color fun(faction: string): number, number, number
---@field lore fun(faction: string|nil): PolityLore|nil
---@field archetype fun(faction: string|nil): string|nil
---@field motto fun(faction: string|nil): string|nil
---@field ethos fun(faction: string|nil): string|nil
---@field origin fun(faction: string|nil): string|nil
---@field shipLabel fun(faction: string, roleLabel: string, seed?: string): string
---@field titleCase fun(text: string): string
local Factions = {
    Player = "player",
    Security = "security",
    Trader = "trader",
    Pirate = "pirate",
    Vesperate = "vesperate",
}

---@class (exact) FactionKindConfig
---@field hostile? string[]
---@field hostileTo? string[]
---@field name? string
---@field color? number[]
---@field label? string
---@field dockable? boolean

---@param kind string
---@return FactionKindConfig config Config.game.factions[kind] (empty when unknown)
local function config(kind)
    return Config.game.factions[kind] or {}
end

--- Polities, required late (it is generated with the galaxy).
---@return Polities
function Factions.polities()
    return require("Modules.NPC.Polities")
end

--- Reputation, required late (it requires Factions).
function Factions.reputation()
    return require("Modules.NPC.Reputation")
end

--- The realm or clan a faction id is, or nil.
---@param faction string|nil
---@return Polity|nil
function Factions.polity(faction)
    return faction and Factions.polities().byId[faction] or nil
end

--- A faction's kind: Security, Pirate, Trader or Player.
---@param faction string|nil
---@return string
function Factions.kind(faction)
    local polity = Factions.polity(faction)
    return polity and polity.kind or faction or ""
end

---@param faction string|nil
---@return boolean
function Factions.isPirate(faction)
    return Factions.kind(faction) == Factions.Pirate
end

---@param faction string|nil
---@return boolean
function Factions.isLawful(faction)
    return Factions.kind(faction) == Factions.Security
end

--- The faction of a kind in a system (the one being played if none given):
--- for Security the realm that holds or patrols it, for Pirate the clan
--- that holds or raids it; the kind itself for the others, or before
--- there is a galaxy.
---@param kind string
---@param systemId integer|nil
---@return string
function Factions.here(kind, systemId)
    local polity = Factions.polities():present(kind, systemId)
    return polity and polity.id or kind
end

--- Every faction there is: the kinds' stand-ins and the realms and clans.
---@return string[]
function Factions.all()
    ---@type string[]
    local out = {}
    for kind in pairs(Config.game.factions) do out[#out + 1] = kind end
    for _, polity in ipairs(Factions.polities().list) do out[#out + 1] = polity.id end
    table.sort(out)
    return out
end

--- Whether ships of faction `a` attack ships of faction `b`. Between the
--- player and a faction it is the player's standing with that faction
--- (Reputation); between two generated NPC polities it follows their
--- pairwise `Polities` stance (`war`); before galaxy generation or for the
--- guild it falls back to kind hostility (Config.game.factions).
---@param a string
---@param b string
---@return boolean
function Factions.isHostile(a, b)
    if a == b then return false end
    if a == Factions.Vesperate or b == Factions.Vesperate then
        local other = a == Factions.Vesperate and b or a
        if other == Factions.Player then return require("Modules.NPC.Proctors").hostile(Factions.Vesperate) end
        return Factions.kind(other) == Factions.Pirate
    end
    -- With the player: the standing, or the law (wanted here: security
    -- attacks on sight, and the player's guns answer)
    if a == Factions.Player then
        return Factions.reputation():isHostile(b) or require("Modules.NPC.Wanted"):hostileToPlayer(b)
    end
    if b == Factions.Player then
        return Factions.reputation():isHostile(a) or require("Modules.NPC.Wanted"):hostileToPlayer(a)
    end
    local polities = Factions.polities()
    local pa, pb = polities.byId[a], polities.byId[b]
    if pa and pb then
        if pa.isPlayer then
            return Factions.reputation():isHostile(b) or polities:isAtWar(a, b)
        end
        if pb.isPlayer then
            return Factions.reputation():isHostile(a) or polities:isAtWar(a, b)
        end
        return polities:isAtWar(a, b)
    end
    local ka, kb = Factions.kind(a), Factions.kind(b)
    if ka == Factions.Pirate and kb == Factions.Pirate then return true end
    local hostile = config(ka).hostileTo
    return hostile ~= nil and hostile[kb] == true
end

--- The teams a faction's weapons engage, as a list.
---@param faction string
---@return string[]
function Factions.hostileTeams(faction)
    ---@type string[]
    local teams = {}
    for _, team in ipairs(Factions.all()) do
        if Factions.isHostile(faction, team) then teams[#teams + 1] = team end
    end
    return teams
end

---@param faction string
---@return string
function Factions.name(faction)
    local polity = Factions.polity(faction)
    if polity then return polity.name end
    local guild = Factions.polities().guild
    if faction == Factions.Trader and guild then return guild.name end
    return config(faction).name or faction
end

---@param faction string
---@return number r, number g, number b
function Factions.color(faction)
    local polity = Factions.polity(faction)
    local c = polity and polity.color or config(faction).color or { 0.8, 0.8, 0.8 }
    return c[1], c[2], c[3]
end

--- Seed-derived lore record for a polity or the merchants' guild, or nil
--- before a galaxy is generated.
---@param faction string|nil
---@return PolityLore|nil
function Factions.lore(faction)
    if not faction or faction == "" then return nil end
    return Factions.polities():loreOf(faction)
end

---@param faction string|nil
---@return string|nil
function Factions.archetype(faction)
    local lore = Factions.lore(faction)
    return lore and lore.title or nil
end

---@param faction string|nil
---@return string|nil
function Factions.motto(faction)
    local lore = Factions.lore(faction)
    return lore and lore.motto or nil
end

---@param faction string|nil
---@return string|nil
function Factions.ethos(faction)
    local lore = Factions.lore(faction)
    return lore and lore.ethos or nil
end

---@param faction string|nil
---@return string|nil
function Factions.origin(faction)
    local lore = Factions.lore(faction)
    return lore and lore.origin or nil
end

--- A ship's label: its role's (`roleLabel`), under its realm or clan, e.g.
--- "Thalvane Warden", "Sable Fang Scout". With a `seed`, one of the words for
--- that role (ShipNames): not every trader in sight is a Trader.
---@param faction string
---@param roleLabel string
---@param seed? string tells the ships of a role apart
---@return string
function Factions.shipLabel(faction, roleLabel, seed)
    -- A realm's own name for its troopers is the commonest of its patrols'
    local trooper = not seed or #seed == 0 or (seed:byte(-1) or 0) % 2 == 0
    if seed then roleLabel = ShipNames.trade(roleLabel, seed) end
    local polity = Factions.polity(faction)
    if not polity then
        -- The merchants' guild's ships (traders, miners, workers, their
        -- mercenaries) carry its name; anything else just its role
        local guild = Factions.polities().guild
        if faction == Factions.Trader and guild and guild.short then
            return guild.short .. " " .. Factions.titleCase(roleLabel)
        end
        return Factions.titleCase(roleLabel)
    end
    if polity.kind == Factions.Security then
        return polity.short .. " " .. Factions.titleCase(trooper and polity.trooper or roleLabel)
    end
    local rest = roleLabel:lower():gsub("^pirate%s*", "")
    return polity.short .. " " .. Factions.titleCase(rest ~= "" and rest or "raider")
end

--- Every word capitalised: "pirate scout" -> "Pirate Scout".
---@param text string
---@return string
function Factions.titleCase(text)
    return (text:gsub("(%a)([%w']*)", function(first, rest) return first:upper() .. rest end))
end

return Factions
