-- The moments of a ship's travel drive: its spool-up starting, the jump out (the drive engaging) and
-- the arrival (the drive dropping out), each reported once with where it happened and which way the
-- ship flies, and listeners are told at once. A flown ship reports them from its drive
-- (`TravelDriveSystem`); a virtual ship from the legs it is moved along (`DormantShipSystem`), which
-- marks it `virtual`. Effects, the arrival's shockwave and anything else that reacts to jumps listen.

---@class JumpEvents
local JumpEvents = Class("JumpEvents", function(self)
    ---@type table<fun(kind: JumpEventKind, ship: Entity, pos: Position, dir: Vec3f, virtual: boolean), boolean>
    self.listeners = {}
end)

---@alias JumpEventKind
---| "spool"   the drive began charging
---| "depart"  the drive engaged: the ship jumps out
---| "arrive"  the drive dropped out: the ship arrives
---| "abort"   the charge was cancelled before it engaged
---| "resume"  a ship goes virtual, or comes back into the scene, with its drive running
JumpEvents.Spool, JumpEvents.Depart, JumpEvents.Arrive, JumpEvents.Abort = "spool", "depart", "arrive", "abort"
JumpEvents.Resume = "resume"

---@param listener fun(kind: JumpEventKind, ship: Entity, pos: Position, dir: Vec3f, virtual: boolean)
---@return fun() unsubscribe
function JumpEvents:subscribe(listener)
    self.listeners[listener] = true
    return function() self.listeners[listener] = nil end
end

---Tells the listeners of a moment of `ship`'s drive.
---@param kind JumpEventKind
---@param ship Entity
---@param pos Position Where the ship is
---@param dir Vec3f The way it flies (unit length)
---@param virtual boolean|nil A virtual ship's, moved without a drive
function JumpEvents:report(kind, ship, pos, dir, virtual)
    if not next(self.listeners) then return end
    for listener in pairs(self.listeners) do listener(kind, ship, pos, dir, virtual == true) end
end

return JumpEvents()
