local SaveGame = require("Core.Save.SaveGame")

-- What the Strategy module saves: the live history's clock and link (the live system's growth carried
-- to the next tick, the ticks run, the simulated seconds since the last). The history itself is the History module's
-- (`history`); the facts of a tick not yet run are not kept. Rules: doc/script/savegame.md
SaveGame.section {
    id = "strategy.clock",
    version = 1,
    optional = true,
    save = function()
        local live = require("Modules.Strategy.Systems.LiveHistorySystem")
        return { grown = live.state.grown, ticks = live.state.ticks, market = live.state.market,
            elapsed = live.elapsed }
    end,
    load = function(data)
        local live = require("Modules.Strategy.Systems.LiveHistorySystem")
        live.state.grown, live.state.ticks, live.state.market = data.grown or {}, data.ticks or 0, data.market
        live.elapsed = data.elapsed or 0
    end,
}

return true
