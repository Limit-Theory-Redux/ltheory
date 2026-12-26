-- Discovery: what the player knows of the world, how it is found (passive detection, the system scan,
-- resolving, surveying, data bought or told), the signals worth finding, and the atlas that keeps
-- what is known of each system across visits, and how each looked when the player left it. Design:
-- doc/script/discovery.md
return {
    Components = require("Modules.Discovery.Components"),
    Knowledge = require("Modules.Discovery.Managers.Knowledge"),
    Atlas = require("Modules.Discovery.Managers.Atlas"),
    Memory = require("Modules.Discovery.Managers.SystemMemory"),
    Things = require("Modules.Discovery.Managers.DiscoveryThings"),
    System = require("Modules.Discovery.Systems.DiscoverySystem"),
    Signals = require("Modules.Discovery.Systems.SignalSystem"),
}
