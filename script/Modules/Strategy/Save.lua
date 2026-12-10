local SaveGame = require("Core.Save.SaveGame")

-- What the Strategy module saves: the live history's clock (the years carried to the next tick, the
-- ticks run, the simulated seconds since the last). The history itself is the History module's
-- (`history`); the facts of a tick not yet run are not kept. Rules: doc/script/savegame.md
SaveGame.section {
    id = "strategy.clock",
    version = 1,
    optional = true,
    save = function()
        local live = require("Modules.Strategy.Systems.LiveHistorySystem")
        return { carry = live.state.carry, ticks = live.state.ticks, elapsed = live.elapsed }
    end,
    load = function(data)
        local live = require("Modules.Strategy.Systems.LiveHistorySystem")
        live.state.carry, live.state.ticks = data.carry or 0, data.ticks or 0
        live.elapsed = data.elapsed or 0
    end,
}

return true
