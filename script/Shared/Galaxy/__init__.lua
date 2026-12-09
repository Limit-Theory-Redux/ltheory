-- Galaxy generation (doc/script/galaxy.md): where star systems are, how they are linked and how they
-- group into clusters, from a galaxy ruleset. Plain data that runs anywhere a Lua state does.

return {
    Generator = require("Shared.Galaxy.GalaxyGenerator"),
    Graph = require("Shared.Galaxy.GalaxyGraph"),
    Field = require("Shared.Galaxy.GalaxyField"),
    Layout = require("Shared.Galaxy.GalaxyLayout"),
}
