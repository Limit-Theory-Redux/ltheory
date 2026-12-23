local Action = require("Modules.NPC.Actions.Action")

--- Fly out of the system through a gate: to the gate, then gone (NpcSystem
--- removes a pilot that is `leaving`, as if it had jumped).
---@class (exact) NpcLeaveSystem: NpcAction
---@field gate JumpGatePlacement
local LeaveSystem = Subclass("NpcLeaveSystem", Action, function(self, gate)
    self.gate = gate -- a JumpGatePlacement
end)

function LeaveSystem:getName()
    return "Leaving for " .. self.gate.destination.name
end

---@param npc NpcRecord
---@param ctx NpcSystem
---@param _dt number
function LeaveSystem:onUpdate(npc, ctx, _dt)
    npc.pilot:setGoal(self.gate.position, self.gate.radius * 0.5)
    if ctx:distance(npc, self.gate.position) <= self.gate.radius * 0.8 then
        -- A capital ship waits here while the gate is too low to take it
        if ctx.gateRefuses and ctx:gateRefuses(npc, self.gate) then return end
        if ctx.markLeaving then
            ctx:markLeaving(npc, self.gate)
        else
            npc.pilot.leaving = true
            npc.leftVia = self.gate -- where it went (a bounty contract follows it)
        end
        npc.pilot:clearGoal()
    end
end

return LeaveSystem
