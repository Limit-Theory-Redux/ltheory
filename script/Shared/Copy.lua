--- Shared, UI-independent player-facing copy helpers: canonical Station tab
--- labels, NPC role and faction labels, fleet order labels, sentence
--- formatting, and singular/plural noun formatting.
---
--- Keep this module free of HmGui or UI view dependencies so simulation,
--- config, and headless scripts can require it safely.
local Copy = {}

--- Canonical top-level Station tab labels keyed by tab id (matching
--- `UI.HmGui.Views.Gameplay.Station`).
---@type table<string, string>
Copy.STATION_TABS = {
    market        = "Market",
    fence         = "Fence",
    nearby        = "Sector",
    hangar        = "Hangar",
    refit         = "Fitting",
    crew          = "Crew",
    contracts     = "Contracts",
    bounties      = "Bounties",
    cartographics = "Cartographics",
    storage       = "Storage",
    factory       = "Industry",
    logistics     = "Logistics",
    equity        = "Equity",
    factions      = "Factions",
    relief        = "Relief",
    research      = "Research",
    academy       = "Academy",
}

--- Return the visible Station tab label for `tabId`, accounting for pirate
--- hideouts where the `"contracts"` tab is labeled `"Jobs"`.
---@param tabId string
---@param isHideout? boolean
---@return string
function Copy.stationTabLabel(tabId, isHideout)
    if tabId == "contracts" and isHideout then
        return "Jobs"
    end
    return Copy.STATION_TABS[tabId] or tabId
end

--- Format a count with its singular or plural noun ("1 stack", "0 stacks", "3 rounds").
---@param n number
---@param singular string
---@param plural? string
---@return string
function Copy.plural(n, singular, plural)
    local count = tonumber(n) or 0
    return string.format("%d %s", count, count == 1 and singular or (plural or (singular .. "s")))
end

--- Human-readable label for an NPC role key (from res/data/npcs.toml, with a
--- camelCase fallback if a role key is missing from config).
---@param role string
---@return string
function Copy.roleLabel(role)
    if not role or role == "" then
        return "Unknown"
    end
    local key = tostring(role)
    ---@type table<string, { label?: string }>|nil
    local roles = Config and Config.game and Config.game.npc and Config.game.npc.roles or nil
    local entry = roles and (roles[key] or roles[key:sub(1, 1):lower() .. key:sub(2)]) or nil
    if entry and entry.label and entry.label ~= "" then
        return entry.label
    end
    local spaced = key:gsub("(%l)(%u)", "%1 %2"):gsub("(%u)(%u%l)", "%1 %2")
    return spaced:sub(1, 1):upper() .. spaced:sub(2)
end

--- Human-readable faction name for `factionId`, falling back to `"Unknown"` when
--- the faction cannot be resolved rather than exposing a raw internal faction id.
---@param factionId string|nil
---@return string
function Copy.factionLabel(factionId)
    if not factionId or factionId == "" then
        return "Unknown"
    end
    local Factions = require("Modules.NPC.Factions")
    local resolved = Factions and Factions.name and Factions.name(factionId) or nil
    if not resolved or resolved == "" or resolved == factionId then
        return "Unknown"
    end
    return resolved
end

--- Canonical fleet order labels keyed by internal order key.
---@type table<string, string>
Copy.FLEET_ORDERS = {
    garrison = "Garrison",
    patrol   = "Patrol",
    raid     = "Raid",
    invade   = "Invade",
    idle     = "Idle",
}

--- Return the canonical Title Case label for a fleet order key
--- (`"garrison"`, `"patrol"`, `"raid"`, `"invade"`, `"idle"`).
---@param orderKey string|nil
---@return string
function Copy.fleetOrderLabel(orderKey)
    if not orderKey or orderKey == "" then
        return Copy.FLEET_ORDERS.idle
    end
    local raw = tostring(orderKey)
    local canonical = Copy.FLEET_ORDERS[raw:lower()]
    if canonical then
        return canonical
    end
    local spaced = raw:gsub("(%l)(%u)", "%1 %2"):gsub("_+", " ")
    return spaced:sub(1, 1):upper() .. spaced:sub(2)
end

--- Format a short alert or reason string as a capitalized sentence ending with
--- terminal punctuation (`.`, `!`, or `?`).
---@param text string|nil
---@return string
function Copy.sentence(text)
    if not text then
        return ""
    end
    local trimmed = tostring(text):match("^%s*(.-)%s*$")
    if not trimmed or trimmed == "" then
        return ""
    end
    local out = trimmed:sub(1, 1):upper() .. trimmed:sub(2)
    if not out:match("[%.%!%?]$") then
        out = out .. "."
    end
    return out
end

return Copy
