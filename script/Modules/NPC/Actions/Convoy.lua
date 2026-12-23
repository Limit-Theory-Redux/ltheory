local Action = require("Modules.NPC.Actions.Action")
local PhysicsComponents = require("Modules.Physics.Components")

--- A trader under the player's escort (ContractBoard's escort contracts)
--- running to a station or a gate. Meridian:updateEscorts sets its
--- pace each step in `npc.convoy`:
---   speed   how fast it goes: its own, or the escort's when that is faster
---           (so it keeps up at warp speed)
---   hold    true: it waits (the escort is away, or pirates are on it)
--- It flies straight, setting its position itself, since a trader's thrust
--- could never keep up with a ship at warp. On arrival it docks, or leaves
--- through the gate; `npc.convoy.arrived` says so.
---@class (exact) NpcConvoy: NpcAction
---@field to { position: NpcPoint, dock: StationDock|nil, gate: JumpGatePlacement|nil }
---@field convoy NpcConvoyRun|nil
local Convoy = Subclass("NpcConvoy", Action, function(self, to)
    self.to = to -- { position, dock = place|nil, gate = place|nil }
end)

function Convoy:getName()
    local c = self.convoy
    if c and c.ambushed then return "Under attack" end
    if c and c.hold then return "Waiting for its escort" end
    return "Under escort"
end

---@param x number
---@param y number
---@param z number
---@return number
local function length(x, y, z) return math.sqrt(x * x + y * y + z * z) end

---@param npc NpcRecord
---@param ctx NpcSystem
---@param dt number
function Convoy:onUpdate(npc, ctx, dt)
    local c = npc.convoy
    self.convoy = c
    if not c or c.abandoned then
        self:finish(npc)
        return
    end
    local v = npc.pilot.velocity
    v.x, v.y, v.z = 0, 0, 0
    npc.pilot:clearGoal()
    local pos = npc.body:getPos()
    local goal = self.to.position
    local arriveAt = self.to.dock and (self.to.dock.radius * 0.5 + 0.1) or (self.to.gate and self.to.gate.radius * 0.6) or 0.5
    local dx, dy, dz = goal.x - pos.x, goal.y - pos.y, goal.z - pos.z
    local dist = length(dx, dy, dz)
    c.remaining = dist
    if dist <= arriveAt then
        c.arrived = true
        if self.to.dock then
            if ctx:canDock(npc, self.to.dock) then ctx:dock(npc, self.to.dock) end
        elseif self.to.gate then
            if ctx.markLeaving then
                ctx:markLeaving(npc, self.to.gate)
            else
                npc.pilot.leaving = true
                npc.leftVia = self.to.gate
            end
        end
        self:finish(npc)
        return
    end
    if c.hold or dt <= 0 then return end
    -- Round planets and stations on the way (Avoidance), by no more than is
    -- left to go
    local step = math.min((c.speed or npc.pilot.stats.maxSpeed) * dt, dist - arriveAt * 0.5)
    ctx.flight:glide(npc.entity.id, npc.body, goal.x, goal.y, goal.z, 0, step, npc.pilot.stats.turnRate, dt)
    local transform = npc.entity:get(PhysicsComponents.Transform)
    if transform then transform:setPos(npc.body:getPos()) end
end

return Convoy
