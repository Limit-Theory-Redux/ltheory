--- Shared, UI-independent player-facing copy helpers: canonical Station tab
--- labels and singular/plural noun formatting.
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

return Copy
