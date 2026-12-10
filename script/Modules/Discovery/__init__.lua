-- Discovery: what the player knows of the world, how it is found (passive detection, the system scan,
-- resolving, surveying, data bought or told) and the signals worth finding. Design:
-- doc/script/discovery.md
return {
    Components = require("Modules.Discovery.Components"),
    Knowledge = require("Modules.Discovery.Managers.Knowledge"),
    Things = require("Modules.Discovery.Managers.DiscoveryThings"),
    System = require("Modules.Discovery.Systems.DiscoverySystem"),
    Signals = require("Modules.Discovery.Systems.SignalSystem"),
}
