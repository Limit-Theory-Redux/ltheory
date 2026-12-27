local Economy       = require("Modules.Economy.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")

---Whose escort a ship is: who owns it, or pays it for an escort.
---@class EscortHire
local EscortHire = {}

---@param ship Entity
---@return integer|nil owner
local function ownerOf(ship)
    local ownership = ship:get(Economy.Ownership)
    return ownership and ownership:getOwner() or nil
end

---Who pays for the escort a ship flies: its captain's contract, or the player's for a ship of theirs.
---@param ship Entity
---@return integer|nil payer
local function payerOf(ship)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    local job = agent and agent.job
    if job and job.kind == "escort" and job.projectId then return job.payerId end
    local flown = require("Modules.Player.Managers.PlayerManager"):getShip()
    if not flown or ownerOf(flown) ~= ownerOf(ship) then return nil end
    local contract = require("Modules.Player.Managers.PlayerContracts"):current()
    return contract and contract.kind == "escort" and contract.ownerId or nil
end

---Whether a ship flies for the owner of another: it is theirs, or an escort they have hired.
---@param ship Entity
---@param leader Entity
---@return boolean
function EscortHire.fliesFor(ship, leader)
    local owner = ownerOf(leader)
    return ownerOf(ship) == owner or owner ~= nil and payerOf(ship) == owner
end

return EscortHire
