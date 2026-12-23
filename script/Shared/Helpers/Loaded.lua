--- Typed lookup for already-loaded optional modules (`package.loaded[name]`).
--- Reads `package.loaded` directly without triggering `require`, preserving
--- lazy/optional module loading while giving LuaLS concrete nullable types.
local Loaded = {}

---@alias LoadedModule LoadingScreen|Hulls|Items|Attrition|GalaxyEconomy|Demand|MarketEvents|PlayerCargo|StationEquity|StationTradeSystem|Reputation|Polities|FactionRanks|ResourceZones|SalvageSites|Gatefire

---@overload fun(name: "UI.LoadingScreen"): LoadingScreen|nil
---@overload fun(name: "Shared.Registries.Hulls"): Hulls|nil
---@overload fun(name: "Shared.Registries.Items"): Items|nil
---@overload fun(name: "Modules.Economy.Managers.Attrition"): Attrition|nil
---@overload fun(name: "Modules.Economy.Managers.GalaxyEconomy"): GalaxyEconomy|nil
---@overload fun(name: "Modules.Economy.Managers.Demand"): Demand|nil
---@overload fun(name: "Modules.Economy.Managers.MarketEvents"): MarketEvents|nil
---@overload fun(name: "Modules.Economy.Managers.PlayerCargo"): PlayerCargo|nil
---@overload fun(name: "Modules.Economy.Managers.StationEquity"): StationEquity|nil
---@overload fun(name: "Modules.Economy.Systems.StationTradeSystem"): StationTradeSystem|nil
---@overload fun(name: "Modules.NPC.Reputation"): Reputation|nil
---@overload fun(name: "Modules.NPC.Polities"): Polities|nil
---@overload fun(name: "Modules.NPC.FactionRanks"): FactionRanks|nil
---@overload fun(name: "Modules.Exploration.Managers.ResourceZones"): ResourceZones|nil
---@overload fun(name: "Modules.Exploration.Managers.SalvageSites"): SalvageSites|nil
---@overload fun(name: "Modules.Navigation.Managers.Gatefire"): Gatefire|nil
---@param name string
---@return LoadedModule|nil
function Loaded.get(name)
    return package.loaded[name]
end

return Loaded
