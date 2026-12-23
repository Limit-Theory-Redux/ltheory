local Action = require("Modules.NPC.Actions.Action")

--- Hold still for a while (Legacy Actions/Wait).
---@class (exact) NpcWait: NpcAction
---@field duration number seconds
---@field name string
---@field left number
local Wait = Subclass("NpcWait", Action, function(self, duration, name)
    self.duration = duration
    self.name = name or "Waiting"
end)

function Wait:getName() return self.name end

function Wait:onStart(_npc, _ctx)
    self.left = self.duration
end

---@param npc NpcRecord
---@param _ctx NpcSystem
---@param dt number
function Wait:onUpdate(npc, _ctx, dt)
    npc.pilot:clearGoal()
    self.left = self.left - dt
    if self.left <= 0 then self:finish(npc) end
end

return Wait
