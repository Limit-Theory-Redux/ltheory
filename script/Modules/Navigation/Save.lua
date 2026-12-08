local SaveSchema = require("Core.Save.SaveSchema")
local Nav = require("Modules.Navigation.Components")

-- Navigation saves nothing: an order in flight is a plan against the physics world, and the agents
-- that gave their orders give them again on load (`EconomyAgent`, `CombatAgent`). The order
-- entities, the navigation world and the agents' slots in it are rebuilt as they are needed.
-- Rules: doc/script/savegame.md

SaveSchema.transient(Nav.NavOrder, { entity = true, reason = "orders are given again by their agents" })
SaveSchema.transient(Nav.NavWorld, { entity = true, reason = "the engine's navigation world, made per scene" })
SaveSchema.transientAll(Nav, { reason = "navigation state, rebuilt as orders are given" })

return true
