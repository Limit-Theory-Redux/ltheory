-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class ShotField
ShotField = {}

---@return ShotField
function ShotField.Create() end

-- Adds a shot: where it is, its velocity, seconds it lives, the entity that fired it and that
-- entity's ship (never hit; 0 for none), its target (0 for none) and its proximity radius
-- against it (0 for none). Returns its slot.
---@param x number
---@param y number
---@param z number
---@param vx number
---@param vy number
---@param vz number
---@param lifetime number
---@param source integer
---@param sourceShip integer
---@param target integer
---@param proximity number
---@return integer
function ShotField:add(x, y, z, vx, vy, vz, lifetime, source, sourceShip, target, proximity) end

-- Makes the shot at `slot` guided: it turns toward its target's place `lead` seconds ahead (or
-- when it gets there, if that is sooner, but at least `least_lead`) at up to `turn_rate`
-- radians a second, speeding up by `accel` up to `max_speed` (0: no limit), for `fuel` seconds
-- (negative: as long as it flies).
---@param slot integer
---@param turnRate number
---@param accel number
---@param maxSpeed number
---@param lead number
---@param leastLead number
---@param fuel number
function ShotField:setGuidance(slot, turnRate, accel, maxSpeed, lead, leastLead, fuel) end

-- Removes the shot at `slot`; its slot is reused, under the next generation.
---@param slot integer
function ShotField:remove(slot) end

-- The generation of the shot at `slot` (0 for a slot the field never had): with the slot, a
-- handle to this shot alone.
---@param slot integer
---@return integer
function ShotField:getGeneration(slot) end

-- Whether the handle `slot`, `generation` still names a shot in flight (not one removed, its
-- slot empty or holding another).
---@param slot integer
---@param generation integer
---@return boolean
function ShotField:isCurrent(slot, generation) end

-- Live shots.
---@return integer
function ShotField:getCount() end

function ShotField:clearContacts() end

-- A contact shots can hit this step: its id, where it is, its velocity, its radius, whether it
-- can still be hit (`alive`) and the ship it belongs to, whose shots pass it (0 for none).
---@param id integer
---@param x number
---@param y number
---@param z number
---@param vx number
---@param vy number
---@param vz number
---@param radius number
---@param alive boolean
---@param owner integer
function ShotField:addContact(id, x, y, z, vx, vy, vz, radius, alive, owner) end

-- Steps every shot `dt` seconds (see the module docs). Returns the number of events.
---@param dt number
---@return integer
function ShotField:step(dt) end

-- The shot event `i` (0-based) of the last step is about.
---@param i integer
---@return integer
function ShotField:getEventSlot(i) end

-- `SHOT_HIT` (1) or `SHOT_EXPIRED` (2).
---@param i integer
---@return integer
function ShotField:getEventKind(i) end

-- The contact a hit reached (0 for an expiry).
---@param i integer
---@return integer
function ShotField:getEventContact(i) end

-- Where the hit is on the shot's step (relative to where the contact is now).
---@param i integer
---@param result Position [out]
function ShotField:getEventAt(i, result) end

-- Where the shot's step began.
---@param i integer
---@param result Position [out]
function ShotField:getEventFrom(i, result) end

-- Where the shot's step ended.
---@param i integer
---@param result Position [out]
function ShotField:getEventTo(i, result) end

-- Where the shot at `slot` is.
---@param slot integer
---@param result Position [out]
function ShotField:getPos(slot, result) end

-- Moves the shot at `slot` to `x, y, z` (where it struck).
---@param slot integer
---@param x number
---@param y number
---@param z number
function ShotField:setPos(slot, x, y, z) end

-- The velocity of the shot at `slot`.
---@param slot integer
---@param result Vec3f [out]
function ShotField:getVelocity(slot, result) end

-- How far the shot at `slot` has flown.
---@param slot integer
---@return number
function ShotField:getFlown(slot) end

-- Whether the guided shot at `slot` still steers (it has a target and fuel).
---@param slot integer
---@return boolean
function ShotField:isSteering(slot) end
