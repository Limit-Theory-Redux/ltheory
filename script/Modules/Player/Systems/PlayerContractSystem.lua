local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local PhysicsComponents = require("Modules.Physics.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerComponents = require("Modules.Player.Components")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---Follows the security contract the player has taken (`PlayerContractComponent`, from
---`PlayerContracts:accept`): every `checkS` it counts the time the player's ship is on post, as an
---NPC captain's job is (a patrol within `patrolRadii` of its station's radius, a sweep within
---`sweepRadius` of its hotspot, an escort within `escortRadius` of its ward), and pays it when it is
---served: a patrol or sweep after its duration on post, an escort when the ward is past the leg it
---covers with the player still by it. Pay comes out of the project's escrow, or from the project's
---owner when the project has ended first, as for a captain. A contract that lapses unserved
---(`expiresAt`), or whose station, hotspot or ward is gone, is dropped unpaid. It holds the contract's
---slot on the job board meanwhile, so captains count it as taken. Runs at PreSim.
---@class PlayerContractSystem
local PlayerContractSystem = Class("PlayerContractSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function PlayerContractSystem:registerVars()
    self.profiler = QuickProfiler("PlayerContractSystem", false, false)
    self.checkS = 0.5
    self.untilCheck = 0
    -- On post: a patrol this many station radii from its centre (a captain's patrol round is 8), a
    -- sweep and an escort within these (as a captain's).
    self.patrolRadii = 10
    self.sweepRadius = ScaleConfig:toGameUnits(50e3, "starSystem")
    self.escortRadius = ScaleConfig:toGameUnits(10e3, "starSystem")
end

function PlayerContractSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param entity Entity|nil
---@return RigidBody|nil
local function bodyOf(entity)
    local rbCmp = entity and entity:get(PhysicsComponents.RigidBody)
    return rbCmp and rbCmp:getRigidBody() or nil
end

---@param e EventData
function PlayerContractSystem:onPreSim(e)
    self.untilCheck = self.untilCheck - e:deltaTime()
    if self.untilCheck > 0 then return end
    local dt = self.checkS - self.untilCheck
    self.untilCheck = self.checkS
    local ship = PlayerManager:getShip()
    local contract = ship and ship:get(PlayerComponents.Contract)
    if not contract then return end
    self.profiler:start()
    self:follow(ship, contract, dt)
    self.profiler:stop()
end

---Where the contract's post is now and how near the ship must be; nil when it is gone.
---@param contract PlayerContractComponent
---@return Position|nil, number|nil
function PlayerContractSystem:postOf(contract)
    if contract.kind == "patrol" then
        local body = bodyOf(Registry:getEntityById(contract.stationId))
        return body and body:getPos(), body and body:getBoundingRadius() * self.patrolRadii
    elseif contract.kind == "sweep" then
        local spot = require("Modules.Factions.Systems.ThreatSystem"):getHotspot(contract.spotId)
        return spot and Position(spot.x, spot.y, spot.z), self.sweepRadius
    end
    local body = bodyOf(Registry:getEntityById(contract.wardId))
    return body and body:getPos(), self.escortRadius
end

---@param ship Entity
---@param contract PlayerContractComponent
---@param dt number
function PlayerContractSystem:follow(ship, contract, dt)
    local now = MarketplaceSystem:now()
    local post, reach = self:postOf(contract)
    if not post or now >= contract.expiresAt then return self:drop(ship, contract, "lapsed") end
    -- A ship with no body in the world (as it is torn down) is not on its post.
    local body = bodyOf(ship)
    local near = body ~= nil and body:getPos():distance(post) <= reach
    if near then contract.onPost = contract.onPost + dt end
    local served
    if contract.kind == "escort" then
        local ward = Registry:getEntityById(contract.wardId)
        served = near and not require("Modules.Economy.Systems.EconomyAgentSystem"):escortable(ward)
    else
        served = contract.onPost >= contract.duration
    end
    if served then self:pay(ship, contract) end
end

---Pays the served contract and ends it.
---@param ship Entity
---@param contract PlayerContractComponent
function PlayerContractSystem:pay(ship, contract)
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    local project = Registry:getEntityById(contract.projectId)
    local data = project and ProjectManager:dataOf(project)
    local paid = 0
    if data and data:isOpen() then
        paid = ProjectManager:pay(project, ship, contract.payout, "patrol")
    else
        local owner = Registry:getEntityById(contract.ownerId)
        paid = owner and math.min(contract.payout, AccountManager:balanceOf(owner)) or 0
        if paid <= 0 or not AccountManager:transfer(AccountManager:accountOf(owner), AccountManager:accountOf(ship), paid, "patrol") then
            paid = 0
        end
    end
    Log.Info("Player: %s contract served, paid %d", contract.kind, paid)
    self.lastResult = { kind = contract.kind, paid = paid }
    self:drop(ship, contract, "served")
end

---Ends the player's contract (served, lapsed or given up) and lets go of its slot.
---@param ship Entity
---@param contract PlayerContractComponent
---@param why string
function PlayerContractSystem:drop(ship, contract, why)
    if why ~= "served" then
        Log.Info("Player: %s contract %s", contract.kind, why)
        self.lastResult = { kind = contract.kind, paid = 0, why = why }
    end
    ship:remove(PlayerComponents.Contract)
    require("Modules.Economy.Systems.EconomyAgentSystem"):setExternalClaim("player", nil)
    local Entity = require("Core.ECS.Entity")
    local project = contract.projectId and Entity(contract.projectId)
    require("Shared.Helpers.WorldEvents"):report("ContractEnded", {
        ship = ship, contractKind = contract.kind, why = why,
        project = project and Registry:hasEntity(project) and project or nil,
    })
end

return PlayerContractSystem()
