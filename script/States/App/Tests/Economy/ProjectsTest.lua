-- Checks the project manager (doc/script/projects.md): budgets go into escrow and come back when a
-- project ends, payouts come out of the escrow, a project is done when its condition holds and
-- failed when its fail condition does, ending a project ends its open sub-projects and tells its
-- parent, and a project done starts its `next`. Logs each failed check and ends with a failure exit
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

    Log.Info("EconomyProjectsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ProjectsTest
