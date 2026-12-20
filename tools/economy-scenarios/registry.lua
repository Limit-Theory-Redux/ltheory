--[[----------------------------------------------------------------------------
  registry: central plugin registry for modular economy-sim career and
  progression scenarios under tools/economy-scenarios/.
----------------------------------------------------------------------------]]

local Registry = {}

Registry.plugins = {
    require("economy-scenarios.salvager"),
    require("economy-scenarios.gas-miner"),
    require("economy-scenarios.flux-harvester"),
    require("economy-scenarios.player-outposts"),
    require("economy-scenarios.station-equity"),
    require("economy-scenarios.faction-tariffs"),
    require("economy-scenarios.market-events"),
    require("economy-scenarios.lunar-mining"),
    require("economy-scenarios.hull-upgrades"),
}

Registry.byId = {}
for _, plugin in ipairs(Registry.plugins) do
    Registry.byId[plugin.id] = plugin
end

return Registry
