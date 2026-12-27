-- Money in words for the Finances screen's views: what each ledger category is called, and a move of
-- the player's book or a line of a project report as a sentence.

local EntityName = require("Shared.Helpers.EntityName")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")

local FinancesText = {}

---The categories' names as the ledger books them, in words, and the lines a project report adds.
local NAMES = {
    sales = "Sales", purchases = "Purchases", ships = "Ships", projects = "Projects",
    patrol = "Security pay", loot = "Loot", wages = "Wages", income = "Production income",
    harbour = "Harbour fees", storage = "Warehouse storage", taxes = "Market tax", living = "Living",
    provisions = "Provisions", defense = "Defense", exploration = "Exploration data", charter = "Charter fee",
    levy = "Levy", equipment = "Equipment", ["far fleet"] = "Fleets elsewhere", war = "War chest",
    contract = "Contract pay", bounty = "Bounties", contractors = "Paid to contractors", commission = "Service pay",
    fines = "Fines and bounties", tribute = "Paid to be let go", permits = "Building permits", stations = "Your stations", estate = "Inheritance", protection = "Protection", toll = "Gate tolls",
    surplus = "Station takings",
}

---@param category string
---@return string
function FinancesText.nameOf(category)
    return NAMES[category] or (category:sub(1, 1):upper() .. category:sub(2))
end

---A move in words: "Sold 35 Steel", "Harbour fees, Shipyard 1".
---@param move AccountMove
---@return string
function FinancesText.describe(move)
    local item = move.item and PlayerTrade:itemName(move.item)
    if item and move.category == "sales" then return string.format("Sold %d %s", move.quantity or 0, item) end
    if item and move.category == "purchases" then return string.format("Bought %d %s", move.quantity or 0, item) end
    local text = FinancesText.nameOf(move.category)
    if move.category == "ships" then text = move.amount < 0 and "Ship bought" or "Ship sold" end
    local party = move.party and EntityName.within(move.party, nil)
    return party and (text .. ", " .. party) or text
end

---A faction's name, or nil when it is gone.
---@param id integer|nil
---@return string|nil
function FinancesText.factionName(id)
    local faction = id and require("Core.ECS.Registry"):alive(id)
    local cmp = faction and faction:get(require("Modules.Factions.Components").Faction)
    return cmp and cmp:getName() or nil
end

---Who did something, in words: the entity's name, with its faction's when that differs.
---@param party integer|nil
---@param faction integer|nil
---@return string
local function who(party, faction)
    local name = party and EntityName.within(party, nil)
    local factionName = FinancesText.factionName(faction)
    if name and factionName and name ~= factionName then return string.format("%s (%s)", name, factionName) end
    return name or factionName or "someone unknown"
end

---What a ship of the report went through, in words: "Viper 2 attacked by Raider (Wraiths)".
---@param verb string
---@return fun(entry: PlayerReportEntry): string
local function befell(verb)
    return function(entry)
        return string.format("%s %s by %s", entry.text or "A ship", verb, who(entry.party, entry.faction))
    end
end

-- How each kind of report entry that isn't money reads.
local ENTRY_WORDS = {
    note = function(entry) return entry.text or "" end,
    attacked = befell("attacked"),
    lost = befell("destroyed"),
    funds = function(entry)
        return entry.text or (entry.amount >= 0 and "Put in from your account" or "Back to your account")
    end,
}

-- A trade's verb, by its category.
local TRADE_WORDS = { sales = "Sold", purchases = "Bought" }
-- A payment out of a project's escrow: with its payee, and without.
local PAID_WORDS = {
    contractors = { "Paid %s", "Paid contractors" },
    ships = { "Ship bought at %s", "Ship bought" },
}

---A money entry of a project report in words: "Sold 35 Steel at Shipyard 1", "Paid Hauler 3".
---@param entry PlayerReportEntry
---@return string
local function moneyWords(entry)
    local party = entry.party and EntityName.within(entry.party, nil)
    local item, verb = entry.item and PlayerTrade:itemName(entry.item), TRADE_WORDS[entry.category]
    local at = party and (" at " .. party) or ""
    if item and verb then return string.format("%s %d %s%s", verb, entry.quantity or 0, item, at) end
    local paid = PAID_WORDS[entry.category]
    if paid then return party and string.format(paid[1], party) or paid[2] end
    if entry.amount > 0 and party then
        return string.format("%s from %s", FinancesText.nameOf(entry.category), who(entry.party, entry.faction))
    end
    return FinancesText.nameOf(entry.category) .. at
end

---A line of a project report in words: "Sold 35 Steel at Shipyard 1", "Paid Hauler 3", "Viper 2
---attacked by Raider (Wraiths)".
---@param entry PlayerReportEntry
---@return string
function FinancesText.describeEntry(entry)
    local words = ENTRY_WORDS[entry.type]
    return words and words(entry) or moneyWords(entry)
end

return FinancesText
