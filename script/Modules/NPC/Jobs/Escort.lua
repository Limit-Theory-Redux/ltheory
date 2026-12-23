local Action = require("Modules.NPC.Actions.Action")
local Actions = require("Modules.NPC.Actions")
local PhysicsComponents = require("Modules.Physics.Components")

--- Guard job (Legacy Actions/Escort): keep station at a slot beside the
--- ship being guarded (its "charge"), a little ahead of where it is going,
--- and attack hostiles that come near it, without straying further than the
--- leash from it. Legacy's Escort had "attack nearby hostiles" as a TODO;
--- this does it. Ends when the charge is gone; a charge leaving the system
--- takes its guards along (NpcSystem).
---@class (exact) NpcEscort: NpcAction
---@field charge NpcContact NpcSystem record (or ctx.player) of the guarded ship
---@field slot NpcPoint in the charge's frame
---@field scan number|nil
local Escort = Subclass("NpcEscort", Action, function(self, charge, slot)
    self.charge = charge -- NpcSystem record or ctx.player of the guarded ship
    self.slot = slot     -- {x, y, z} in the charge's frame (ship radii don't matter: game units)
end)

local SCAN_INTERVAL = 0.5
local LEAD_TIME = 1.0 -- aim for where the charge will be in a second

--- Resolve the RigidBody for either an NpcRecord or ctx.player.
---@param charge NpcContact
---@return RigidBody|nil
local function chargeBody(charge)
    local rec = charge --[[@as NpcRecord]]
    if rec.body then return rec.body end
    local entity = charge.entity
    if not entity or not entity:isValid() then return nil end
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    return rbCmp and rbCmp:getRigidBody() or nil
end

function Escort:getName() return "Escorting" end

--- Watching for hostiles near the charge (and near itself)
---@param npc NpcRecord
---@param ctx NpcSystem
---@param dt number
function Escort:onUpdatePassive(npc, ctx, dt)
    self.scan = (self.scan or 0) - dt
    if self.scan > 0 or ctx:isFighting(npc) or not ctx:isGuarding(self.charge) then return end
    self.scan = SCAN_INTERVAL
    local range = npc.pilot.stats.detectRange or 5
    local hostile = ctx:findHostile(self.charge, range) or ctx:findHostile(npc, range)
    if hostile then
        npc.pilot:pushAction(Actions.Attack(hostile, {
            entity = self.charge.entity,
            distance = npc.pilot.stats.leash or range,
        }))
    end
end

---@param npc NpcRecord
---@param ctx NpcSystem
---@param _dt number
function Escort:onUpdate(npc, ctx, _dt)
    if not ctx:isGuarding(self.charge) then
        self:finish(npc)
        return
    end
    local charge = self.charge
    local body = chargeBody(charge)
    if not body then
        self:finish(npc)
        return
    end
    local pos = body:getPos()
    local rot = body:getRot()
    local offset = rot:mulV(Vec3f(self.slot.x, self.slot.y, self.slot.z))
    local rec = charge --[[@as NpcRecord]]
    ---@type { x: number, y: number, z: number }
    local v = (rec.pilot and rec.pilot.velocity)
        or (body.getVelocity and body:getVelocity())
        or { x = 0, y = 0, z = 0 }
    npc.pilot:setGoal({
        x = pos.x + offset.x + v.x * LEAD_TIME,
        y = pos.y + offset.y + v.y * LEAD_TIME,
        z = pos.z + offset.z + v.z * LEAD_TIME,
    }, 0.15)
end

return Escort
