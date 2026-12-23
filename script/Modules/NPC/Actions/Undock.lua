local Action = require("Modules.NPC.Actions.Action")

--- Leave the station the ship is docked at (Legacy Actions/Undock): it comes
--- out at the docking point, visible and targetable again.
---@class (exact) NpcUndock: NpcAction
local Undock = Subclass("NpcUndock", Action)

function Undock:getName() return "Undocking" end

---@param npc NpcRecord
---@param ctx NpcSystem
---@param _dt number
function Undock:onUpdate(npc, ctx, _dt)
    ctx:undock(npc)
    self:finish(npc)
end

return Undock
