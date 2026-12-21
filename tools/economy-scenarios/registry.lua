--[[----------------------------------------------------------------------------
  registry: central plugin registry for modular economy-sim career and
  progression scenarios under tools/economy-scenarios/.
----------------------------------------------------------------------------]]

local Registry = {}

---@type EconomySimPlugin[]
Registry.plugins = {
    require("economy-scenarios.salvager") --[[@as EconomySimPlugin]],
    require("economy-scenarios.gas-miner") --[[@as EconomySimPlugin]],
    require("economy-scenarios.flux-harvester") --[[@as EconomySimPlugin]],
    require("economy-scenarios.player-outposts") --[[@as EconomySimPlugin]],
    require("economy-scenarios.station-equity") --[[@as EconomySimPlugin]],
    require("economy-scenarios.faction-tariffs") --[[@as EconomySimPlugin]],
    require("economy-scenarios.market-events") --[[@as EconomySimPlugin]],
    require("economy-scenarios.lunar-mining") --[[@as EconomySimPlugin]],
    require("economy-scenarios.hull-upgrades") --[[@as EconomySimPlugin]],
}

---@type table<string, EconomySimPlugin>
Registry.byId = {}
for _, plugin in ipairs(Registry.plugins) do
    Registry.byId[plugin.id] = plugin
end

return Registry
