-- Intel: what the player learns that a faction pays for (the logs of lost ships, sightings of fleets,
-- battles and hostile stations), sold to the brokers at its stations or followed as a lead. Design:
-- doc/script/intel.md
return {
    Store = require("Modules.Intel.Managers.IntelStore"),
    Sources = require("Modules.Intel.Managers.IntelSources"),
    Broker = require("Modules.Intel.Managers.IntelBroker"),
    Text = require("Modules.Intel.Managers.IntelText"),
    System = require("Modules.Intel.Systems.IntelSystem"),
}
