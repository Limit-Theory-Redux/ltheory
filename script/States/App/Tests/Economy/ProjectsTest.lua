-- Checks the project manager (doc/script/projects.md): budgets go into escrow and come back when a
-- project ends, payouts come out of the escrow, a project is done when its condition holds and
-- failed when its fail condition does, ending a project ends its open sub-projects and tells its
-- parent, and a project done starts its `next`; Supply hauls, Secure and Guard post security
-- contracts, and a Destroy bounty pays whoever destroyed its target. Logs each failed check and ends with a failure exit
-- code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/ProjectsTest
local Application = require("States.Application")
local Entity = require("Core.ECS.Entity")
local Economy = require("Modules.Economy.Components")
local CoreEntities = require("Modules.Core.Entities")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local Items = require("Shared.Registries.Items")
require("Shared.Definitions.ItemDefs")
local Projects = require("Modules.Projects")
Projects.Managers = require("Modules.Projects.Managers")

---@class EconomyProjectsTest: Application
local ProjectsTest = Subclass("EconomyProjectsTest", Application)

function ProjectsTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("EconomyProjectsTest: %s failed", what)
    end
end

function ProjectsTest:onInit()
    self.passed, self.failed = 0, 0
    local Manager, System = Projects.Manager, Projects.System
    local owner = CoreEntities.Player("Owner", true)
    owner:get(Economy.PlayerBankAccount):setAccountBalance(1000)
    local payee = CoreEntities.Player("Payee", true)
    payee:get(Economy.PlayerBankAccount):setAccountBalance(0)
    local station = Entity.Create("Depot", Economy.Inventory(1e9))
    local inventory = station:get(Economy.Inventory)
    local iron = Items.RefinedMaterials.Iron.id
    local balance = function(who) return AccountManager:balanceOf(who) end

    local heard = {}
    System:setPlanner({
        plan = function() end,
        childEnded = function(parent, data, child, status) heard[#heard + 1] = status end,
    })

    -- Escrow, done, refund.
    local supply = Manager:create({ kind = "Supply", ownerId = owner.id, budget = 300,
        target = { station = station.id, item = iron, quantity = 10 } })
    local data = Manager:dataOf(supply)
    self:check(data ~= nil and data.escrow == 300, "a budget goes into escrow")
    self:check(balance(owner) == 700, "the budget leaves the owner's account")
    System:check()
    self:check(data:isOpen(), "a project whose condition doesn't hold stays open")
    InventoryManager:add(inventory, iron, 10)
    System:check()
    self:check(data.status == "done", "a project is done when its condition holds")
    self:check(balance(owner) == 1000 and data.escrow == 0, "the escrow comes back when it ends")

    -- Paying out of the escrow, cancelling.
    local job = Manager:create({ kind = "Supply", ownerId = owner.id, budget = 200,
        target = { station = station.id, item = iron, quantity = 1000 } })
    self:check(Manager:pay(job, payee, 50, "test") == 50, "a payout comes out of the escrow")
    self:check(balance(payee) == 50 and Manager:dataOf(job).spent == 50, "the payee has it, the project counts it")
    self:check(Manager:pay(job, payee, 1000, "test") == 150, "a payout is at most what is held")
    Manager:finish(job, "cancelled")
    self:check(balance(owner) == 800, "a project paid out spends its owner's money")

    -- Sub-projects: their budget comes from the parent's escrow and goes back to it.
    local parent = Manager:create({ kind = "Supply", ownerId = owner.id, budget = 400,
        target = { station = station.id, item = iron, quantity = 1000 } })
    local child = Manager:create({ kind = "Supply", ownerId = owner.id, budget = 100, parentId = parent.id,
        target = { station = station.id, item = iron, quantity = 2000 } })
    self:check(Manager:dataOf(parent).escrow == 300 and Manager:dataOf(child).escrow == 100,
        "a sub-project's budget comes out of its parent's escrow")
    Manager:finish(child, "failed")
    self:check(Manager:dataOf(parent).escrow == 400, "a sub-project's escrow goes back to its parent")
    self:check(heard[#heard] == "failed", "the parent hears that its sub-project ended")
    local second = Manager:create({ kind = "Supply", ownerId = owner.id, budget = 50, parentId = parent.id,
        target = { station = station.id, item = iron, quantity = 2000 } })
    Manager:finish(parent, "cancelled")
    self:check(Manager:dataOf(second).status == "cancelled", "ending a project ends its open sub-projects")
    self:check(balance(owner) == 800, "everything held comes back to the owner")

    -- Failing, and `next`.
    local late = Manager:create({ kind = "Supply", ownerId = owner.id, failIf = { "After", time = -1 },
        target = { station = station.id, item = iron, quantity = 5000 } })
    System:check()
    self:check(Manager:dataOf(late).status == "failed", "a project fails when its fail condition holds")
    local looped = Manager:create({ kind = "Supply", ownerId = owner.id,
        target = { station = station.id, item = iron, quantity = 1 },
        nextSpec = { kind = "Supply", ownerId = owner.id, target = { station = station.id, item = iron, quantity = 99999 } } })
    System:check()
    self:check(Manager:dataOf(looped).status == "done", "a project's condition can hold at once")
    self:check(#Manager:openOf(owner.id, "Supply") == 1, "a project done starts its next")
    self:check(#System:describe() >= 6, "projects are listed")

    -- Haul: a Supply project posts a contract whose fee a unit comes out of its escrow.
    local Methods = Projects.Managers.Methods
    local market = Entity.Create("Market", Economy.Inventory(1e9), Economy.Marketplace())
    owner:get(Economy.PlayerBankAccount):setAccountBalance(10000)
    local haul = Manager:create({ kind = "Supply", ownerId = owner.id, budget = 1000, takers = "own",
        target = { station = market.id, item = iron, quantity = 100 } })
    local haulData = Manager:dataOf(haul)
    Methods.plan(haul, haulData)
    local cap = math.floor(require("Modules.Economy.Systems.MarketplaceSystem"):getStartPrice(iron) * Methods.feeShare)
    self:check(haulData.method == "Haul" and haulData.status == "active", "a Supply project plans to haul")
    self:check(haulData.contract ~= nil and haulData.contract.fee == math.min(cap, 10), "its fee is the escrow over the units wanted, capped")
    self:check(Methods.contracts("haul")[market.id .. ":" .. iron] ~= nil, "its contract is listed for the job board")
    local ownShip = Entity.Create("Own ship", Economy.Ownership(owner.id))
    local otherShip = Entity.Create("Other ship", Economy.Ownership(payee.id))
    self:check(Methods.mayTake(haulData, ownShip), "the owner's own ship may take an own-ships contract")
    self:check(not Methods.mayTake(haulData, otherShip), "another's ship may not take an own-ships contract")
    haulData.takers = "anyone"
    self:check(Methods.mayTake(haulData, otherShip), "anyone not hostile may take an open contract")
    Manager:finish(haul, "cancelled")
    self:check(Methods.contracts("haul")[market.id .. ":" .. iron] == nil, "an ended project's contract is gone")

    -- Conditions: Not, Calm.
    local Conditions = Projects.Conditions
    local threats = require("Modules.Factions.Systems.ThreatSystem")
    self:check(Conditions.holds({ "Not", { "Gone", entity = market.id } }), "Not turns a condition round")
    threats.threat[market.id] = 5
    self:check(not Conditions.holds({ "Calm", station = market.id, level = 1, forS = 0 }), "a threatened station is not calm")
    threats.threat[market.id] = 0
    self:check(Conditions.holds({ "Calm", station = market.id, level = 1, forS = 0 }), "a station without threat is calm")

    -- Secure: a patrol contract by the station's threat, out of the escrow; guards give way to it.
    owner:get(Economy.PlayerBankAccount):setAccountBalance(10000)
    local S = Methods.Security
    local guard = Manager:create({ kind = "Guard", ownerId = owner.id, takers = "allied", target = { station = market.id } })
    local guardData = Manager:dataOf(guard)
    Methods.plan(guard, guardData)
    Methods.step(guard, guardData)
    self:check(guardData.escrow == S.guardPayout * S.guardSlots * 10, "a standing guard tops its escrow up from its owner")
    self:check(Methods.securityContracts()["patrol:" .. market.id] ~= nil, "its guard contract is listed")
    threats.threat[market.id] = 5
    local secure = Manager:create({ kind = "Secure", ownerId = owner.id, budget = 1000, takers = "allied",
        target = { station = market.id, level = 1, calmS = 0 } })
    local secureData = Manager:dataOf(secure)
    Methods.plan(secure, secureData)
    Methods.step(secure, secureData)
    local c = secureData.contract
    self:check(c ~= nil and c.kind == "patrol" and c.slots == 2 and c.payout == 500,
        "a Secure project posts a patrol by threat, its pay at most the escrow over its slots")
    Methods.step(guard, guardData)
    self:check(guardData.contract == nil, "guards give way to a Secure project at their station")
    threats.threat[market.id] = 0
    System:setPlanner(Methods)
    System:check()
    self:check(secureData.status == "done", "a Secure project is done once its station is calm")
    Manager:finish(guard, "cancelled")

    -- Destroy: the bounty goes whole to the one ship that hit the target. The project is made as the
    -- player's are (not by the security system), and the hit is reported as the weapons report it.
    local SecuritySystem = Projects.SecuritySystem
    local target = Entity.Create("Target", Economy.Inventory(1))
    local before = balance(payee)
    local bounty = Manager:create({ kind = "Destroy", ownerId = owner.id, budget = 300, target = { entity = target.id } })
    System:check()
    self:check(Manager:dataOf(bounty).method == "Bounty", "a Destroy project posts a bounty")
    SecuritySystem:check()
    require("Shared.Helpers.DamageEvents"):report(target.id, payee, 10)
    self:check(SecuritySystem:lastHitOn(target.id) == payee.id, "a Destroy project's target is followed, whoever made it")
    require("Core.ECS.Registry"):destroyEntity(target)
    System:check()
    self:check(Manager:dataOf(bounty).status == "done" and balance(payee) == before + 300,
        "a bounty is paid to whoever destroyed its target")

    -- Build ship: no hull to be had, it supplies a hull's parts to the shipyard, then buys the hull.
    local hullReady = false
    Methods.setShipyard({
        estimate = function() return 500 end,
        count = function() return 0 end,
        ready = function() return hullReady end,
        parts = function() return market, { { item = iron, count = 5 } } end,
        order = function(project, data) return hullReady end,
    })
    local build = Manager:create({ kind = "BuildShip", ownerId = owner.id, budget = 1000, target = { role = "Fighter" } })
    local buildData = Manager:dataOf(build)
    Methods.plan(build, buildData)
    buildData.orderSince = buildData.orderSince - Methods.orderWaitS - 1
    Methods.step(build, buildData)
    Methods.plan(build, buildData)
    local part = buildData.children[1] and Manager:dataOf(Entity(buildData.children[1]))
    self:check(buildData.method == "SupplyParts" and part ~= nil and part.kind == "Supply"
        and part.target.station == market.id and part.escrow > 0,
        "a ship order without a hull supplies the shipyard a hull's parts out of its escrow")
    hullReady = true
    Methods.step(build, buildData)
    self:check(buildData.status == "done" and part.status == "cancelled", "once a hull is on hand its parts' projects end and it is bought")
    Methods.setShipyard(nil)

    -- Acquire: with no ships of its own the owner hires (Haul); Steal is not for a cautious owner.
    owner:get(Economy.PlayerBankAccount):setAccountBalance(10000)
    local acquire = Manager:create({ kind = "Acquire", ownerId = owner.id, budget = 500,
        target = { station = market.id, item = iron, quantity = 1000 } })
    local acquireData = Manager:dataOf(acquire)
    Methods.plan(acquire, acquireData)
    self:check(acquireData.method == "Haul", "an Acquire project with no ships of its own hires haulers")

    -- Stolen goods: the station takes what it has room for and pays for that; the raider keeps the rest.
    acquireData.contract.kind = "steal"
    local hold = market:get(Economy.Inventory)
    local raider = Entity.Create("Raider", Economy.Inventory(1e9), Economy.Ownership(payee.id))
    local loot = raider:get(Economy.Inventory)
    InventoryManager:add(loot, iron, 8)
    hold:setCapacity(hold:getCapacity() - InventoryManager:getFreeMass(hold) + 5 * Items.RefinedMaterials.Iron.mass)
    local stock, paid = InventoryManager:count(hold, iron), balance(payee) + 5 * acquireData.contract.fee
    self:check(Methods.payStolen(raider, iron, 8) == 5 and InventoryManager:count(hold, iron) == stock + 5
        and InventoryManager:count(loot, iron) == 3 and balance(payee) == paid,
        "a station takes the stolen goods it has room for")
    self:check(Methods.payStolen(raider, iron, 3) == 0
        and InventoryManager:count(loot, iron) == 3 and balance(payee) == paid,
        "a full station takes and pays nothing")
    Manager:finish(acquire, "cancelled")

    -- Explore: a scouting contract, done once someone has been there.
    local explore = Manager:create({ kind = "Explore", ownerId = owner.id, budget = 400,
        target = { x = 0, y = 0, z = 0, radius = 10 } })
    local exploreData = Manager:dataOf(explore)
    Methods.plan(explore, exploreData)
    self:check(exploreData.method == "Scout" and exploreData.contract and exploreData.contract.kind == "scout",
        "an Explore project posts a scouting contract")
    System:check()
    self:check(exploreData:isOpen(), "an Explore project waits while nobody has been there")
    exploreData.target.seenBy = owner.id
    System:check()
    self:check(exploreData.status == "done", "an Explore project is done once its region is seen")

    Log.Info("EconomyProjectsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ProjectsTest
