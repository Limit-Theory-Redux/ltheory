---Whether an AI ship can find a cloaked one: the one rule that all who pick targets by themselves ask (captains,
---guns, drones, missiles in flight). They don't use their sensors for it: a hunter finds a cloaked ship only from
---close by, within a share of how far off the ship can still be heard (`CloakDefs.findShare`), so a cloak that
---hides what isn't loud helps less. One that can't find it any more holds on to it for a few seconds (`holdS`),
---and so does everyone when a cloak is switched on. A ship that isn't cloaked is never hidden.
---Design: doc/script/fitting.md

local CloakSystem = require("Modules.Constructs.Systems.CloakSystem")
local Defs = require("Shared.Definitions.CloakDefs")
local EntityPosition = require("Shared.Helpers.EntityPosition")

local CloakedTargets = {}

---Whether a ship runs a cloak.
---@param id integer Its entity id
---@return boolean
function CloakedTargets.isCloaked(id) return CloakSystem:of(id) ~= nil end

---Whether a target is hidden from a hunter now.
---@param targetId integer Its entity id
---@param hunterId integer The hunter's: a ship and its guns are one hunter
---@param distance number From the one to the other, game units
---@return boolean
function CloakedTargets.hides(targetId, hunterId, distance)
    local cloak = CloakSystem:of(targetId)
    if not cloak then return false end
    local now = CloakSystem:now()
    if distance <= cloak.foundWithin then
        cloak.foundBy[hunterId] = now
        return false
    end
    return now - (cloak.foundBy[hunterId] or cloak.since) >= Defs.holdS
end

---Whether a ship is hidden from another, where they are now.
---@param other Entity
---@param hunter Entity
---@return boolean
function CloakedTargets.hidesFrom(other, hunter)
    if not CloakedTargets.isCloaked(other.id) then return false end
    local distance = EntityPosition.Get(hunter):distance(EntityPosition.Get(other))
    return CloakedTargets.hides(other.id, hunter.id, distance)
end

return CloakedTargets
