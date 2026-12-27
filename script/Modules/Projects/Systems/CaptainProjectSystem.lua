local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")

-- Design: doc/script/projects.md

---Independent captains' own projects (doc/script/projects.md, "Who makes projects"): every `checkS`
---it looks at the independents (captains who own their ship, with an account of their own). One
---with savings of `saveShips` times a ship's price, fewer than `maxShips` ships and no ship on order
---sets a Build ship project for another ship of the kind it flies, funded from its account: it grows
---into a small company, its new ships crewed by its employees and working for it. Runs at PreSim.
---@class CaptainProjectSystem
local CaptainProjectSystem = Class("CaptainProjectSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function CaptainProjectSystem:registerVars()
    self.profiler = QuickProfiler("CaptainProjectSystem", false, false)
    self.checkS = 60
    self.untilCheck = 0
    self.saveShips = 2
    self.maxShips = 3
    self.orderGiveUpS = 1800
end

function CaptainProjectSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function CaptainProjectSystem:onPreSim(e)
    self.untilCheck = self.untilCheck - e:deltaTime()
    if self.untilCheck > 0 then return end
    self.untilCheck = self.checkS
    self.profiler:start()
    self:check()
    self.profiler:stop()
end

---The independents' fleets: owner id -> { ships, kind } (the kind of its first ship). Without the player's: they
---are a person with ships too, and order theirs themselves.
---@return table<integer, { ships: integer, kind: string }>
local function independents()
    local fleets = {}
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
    for _, entry in ipairs(spawner:getAgents()) do
        local ship = entry.entity
        local ownership = Registry:hasEntity(ship) and ship:get(Economy.Ownership)
        local owner = ownership and Registry:getEntityById(ownership:getOwner())
        -- An independent's ship is owned by a person with an account and no faction to serve.
        local FactionManager = require("Modules.Factions.Managers.FactionManager")
        if owner and owner ~= player and owner:get(Economy.PlayerBankAccount) and owner:get(require("Modules.People.Components").Person)
            and not FactionManager:factionOf(owner) then
            local fleet = fleets[owner.id] or { ships = 0, kind = entry.kind }
            fleet.ships = fleet.ships + 1
            fleets[owner.id] = fleet
        end
    end
    return fleets
end

function CaptainProjectSystem:check()
    local estimate = ProjectMethods.shipEstimate and ProjectMethods.shipEstimate() or nil
    if not estimate or estimate <= 0 then return end
    for ownerId, fleet in pairs(independents()) do
        local owner = Registry:getEntityById(ownerId)
        local budget = fleet.ships < self.maxShips and #ProjectManager:openOf(ownerId, "BuildShip") == 0
            and AccountManager:balanceOf(owner) >= self.saveShips * estimate
            and ProjectMethods.shipBudget(ownerId, math.ceil(estimate * 1.1))
        if budget then
            ProjectManager:create({ kind = "BuildShip", ownerId = ownerId, fundFromOwner = true,
                budget = budget, target = { role = fleet.kind },
                failIf = { "After", time = MarketplaceSystem:now() + self.orderGiveUpS } })
            Log.Debug("[Projects] independent %s orders another %s", tostring(owner), fleet.kind)
        end
    end
end

return CaptainProjectSystem()
