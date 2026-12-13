-- Sites: what is physically there at a signal (wrecks of a battle, a station's wreckage or ruins, a
-- cache), made near the player from the signal's site spec and kept as a record when far. Design:
-- doc/script/sites.md
return {
    Components = require("Modules.Sites.Components"),
    Generators = require("Modules.Sites.Managers.SiteGenerators"),
    System = require("Modules.Sites.Systems.SiteSystem"),
}
