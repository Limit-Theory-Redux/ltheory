local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local ProjectComponent = require("Modules.Projects.Components.ProjectComponent")

-- Design: doc/script/projects.md

---Makes projects, holds their budgets in escrow, pays out of them and ends them. A project's budget
---comes out of its owner's account (or its parent's escrow, for a sub-project) when it is made, is
---paid out to whoever does its work, and what is left goes back when it ends: to the account that
---paid it in (`payerId`), which outlives an owner that is a ship paying from its owner's. Ending a project ends
---its open sub-projects, tells its parent, and, when it is done, starts its `next`. Ledger category:
---`projects` for escrow moved in and out of an owner's account. Every move names its project
---(`AccountNote.project`), and what a project pays out of its escrow is told to its listeners
---(`onPaid`).
---@class ProjectManager
local ProjectManager = Class("ProjectManager", function(self)
    ---@type table<integer, fun(project: Entity, child: Entity, status: string)> Called on a parent when a child ends
    self.childEnded = nil
    ---@type fun(project: Entity, payee: Entity|nil, amount: number, category: string)[]
    self.paidListeners = {}
end)

---@class ProjectSpec
---@field kind string A `ProjectDefs` id
---@field ownerId integer
---@field target table|nil
---@field budget number|nil Credits to hold for it (0 by default)
---@field takers string|nil
---@field failIf table|nil
---@field nextSpec ProjectSpec|nil
---@field parentId integer|nil
---@field fundFromOwner boolean|nil A sub-project funded from its owner's account, not its parent's escrow

---Makes a project and moves its budget into escrow (as much of it as the owner, or the parent's
---escrow, has). Nil for an unknown kind or an owner that is gone.
---@param spec ProjectSpec
---@return Entity|nil
function ProjectManager:create(spec)
    local def = ProjectDefs.get(spec.kind)
    local owner = Registry:alive(spec.ownerId)
    if not def or not owner then return nil end
    local now = MarketplaceSystem:now()
    local target = {}
    for k, v in pairs(spec.target or {}) do target[k] = v end
    target.owner = target.owner or spec.ownerId
    target.since = target.since or now
    local project = Entity.Create(spec.kind .. " project", ProjectComponent({
        kind = spec.kind, ownerId = spec.ownerId, target = target, condition = def.done(target),
        failIf = spec.failIf, takers = spec.takers, nextSpec = spec.nextSpec, parentId = spec.parentId, now = now,
    }))
    local data = project:get(ProjectComponent)
    data.fundFromOwner = spec.fundFromOwner
    local parent = spec.parentId and self:dataOf(Registry:alive(spec.parentId))
    if parent then parent.children[#parent.children + 1] = project.id end
    if parent and not spec.fundFromOwner then
        local amount = math.min(spec.budget or 0, parent.escrow)
        parent.escrow, data.escrow = parent.escrow - amount, amount
    elseif (spec.budget or 0) > 0 then
        local payer = AccountManager:payerOf(owner)
        local amount = math.floor(math.min(spec.budget, AccountManager:balanceOf(owner)))
        local account, note = AccountManager:accountOf(payer), { project = project.id }
        if payer and amount > 0 and AccountManager:withdraw(account, amount, "projects", note) then
            data.escrow, data.payerId = amount, payer.id
        end
    end
    Log.Debug("[Projects] %s opened for %s (budget %d)", spec.kind, tostring(owner), data.escrow)
    return project
end

---@param project Entity|nil
---@return ProjectComponent|nil
function ProjectManager:dataOf(project)
    return project and project:get(ProjectComponent) or nil
end

---Calls `listener(project, payee, amount, category)` each time a project pays out of its escrow: to a
---payee (`pay`), or for something no one here is paid for (`spend`, no payee).
---@param listener fun(project: Entity, payee: Entity|nil, amount: number, category: string)
function ProjectManager:onPaid(listener)
    self.paidListeners[#self.paidListeners + 1] = listener
end

---@param project Entity
---@param payee Entity|nil
---@param amount number
---@param category string
local function paid(self, project, payee, amount, category)
    for _, listener in ipairs(self.paidListeners) do listener(project, payee, amount, category) end
end

---Pays `amount` out of a project's escrow to `payee` (at most what is held). Returns what was paid.
---@param project Entity
---@param payee Entity
---@param amount number
---@param category string The payee's ledger category
---@param whole boolean|number|nil Whether it pays for a whole contract, finished, or what share of it (`Reputation:credit`)
---@return number
function ProjectManager:pay(project, payee, amount, category, whole)
    local data = self:dataOf(project)
    if not data or not Registry:hasEntity(payee) then return 0 end
    amount = math.floor(math.min(amount, data.escrow))
    if amount <= 0 then return 0 end
    local note = { project = project.id, party = data.ownerId, actor = payee.id }
    if not AccountManager:deposit(AccountManager:accountOf(payee), amount, category, note) then
        Log.Warn("[Projects] %s's payee %s has no account; the escrow keeps the %d credits", data.kind,
            tostring(payee), amount)
        return 0
    end
    data.escrow, data.spent = data.escrow - amount, data.spent + amount
    paid(self, project, payee, amount, category)
    -- Work the player is paid for raises their standing with the issuer's realm.
    local Reputation = require("Modules.Factions.Managers.Reputation")
    if Reputation:isPlayers(payee) then Reputation:credit(Registry:alive(data.ownerId), amount, whole) end
    return amount
end

---Pays a contract's `amount`: out of the project's escrow while the project is open (`pay`), else
---out of `payer`'s account, as far as it holds (`AccountManager:payUpTo`).
---@param project Entity|nil
---@param payee Entity
---@param amount number
---@param category string|nil
---@param payer Entity|nil Who pays when the project can't
---@param whole boolean|number|nil Whether it pays for a whole contract, finished, or what share of it (`Reputation:credit`)
---@return number paid
function ProjectManager:payContract(project, payee, amount, category, payer, whole)
    local data = project and self:dataOf(project)
    if data and data:isOpen() then return self:pay(project, payee, amount, category, whole) end
    local note = project and { project = project.id } or nil
    local given = payer and AccountManager:payUpTo(payer, payee, amount, category, note) or 0
    local Reputation = require("Modules.Factions.Managers.Reputation")
    if given > 0 and Reputation:isPlayers(payee) then Reputation:credit(payer, given, whole) end
    return given
end

---Moves up to `amount` more from the owner's account into a project's escrow (a standing project
---topping itself up). Returns what was moved.
---@param project Entity
---@param amount number
---@return number
function ProjectManager:fund(project, amount)
    local data = self:dataOf(project)
    local owner = data and Registry:alive(data.ownerId)
    if not owner then return 0 end
    local payer = AccountManager:payerOf(owner)
    local moved = math.floor(math.min(amount, AccountManager:balanceOf(owner)))
    local account, note = AccountManager:accountOf(payer), { project = project.id }
    if not payer or moved <= 0 or not AccountManager:withdraw(account, moved, "projects", note) then
        return 0
    end
    data.escrow, data.payerId = data.escrow + moved, data.payerId or payer.id
    return moved
end

---Spends `amount` of a project's escrow on something no one is paid for here (a ship bought from no
---shipyard, a crew from outside). Returns what was spent (nothing when the escrow holds less).
---@param project Entity
---@param amount number
---@param category string|nil What it is spent on, for the listeners (`onPaid`); "ships" without
---@return number
function ProjectManager:spend(project, amount, category)
    local data = self:dataOf(project)
    if not data or data.escrow < amount then return 0 end
    data.escrow, data.spent = data.escrow - amount, data.spent + amount
    paid(self, project, nil, amount, category or "ships")
    return amount
end

---Ends a project: its open sub-projects are cancelled, its escrow goes back (to its parent's escrow,
---or its owner's account), its parent hears of it, and a project done starts its `next`.
---@param project Entity
---@param status string "done", "failed" or "cancelled"
function ProjectManager:finish(project, status)
    local data = self:dataOf(project)
    if not data or not data:isOpen() then return end
    data.status, data.endedAt = status, MarketplaceSystem:now()
    require("Shared.Helpers.WorldEvents"):report("ProjectEnded", { project = project, status = status })
    for _, childId in ipairs(data.children) do
        local child = Registry:alive(childId)
        if child and self:dataOf(child):isOpen() then self:finish(child, "cancelled") end
    end
    local parent = data.parentId and Registry:alive(data.parentId)
    local parentData = self:dataOf(parent)
    if data.escrow > 0 then
        if parentData and not data.fundFromOwner then
            parentData.escrow = parentData.escrow + data.escrow
        else
            -- Back to the account that paid it in, which outlives an owner that was a ship. With none
            -- left (a station's project, the station gone, as when the scene is torn down), the
            -- credits go with it.
            local account = AccountManager:accountOf(data.payerId) or AccountManager:accountOf(data.ownerId)
            if not AccountManager:deposit(account, data.escrow, "projects", { project = project.id }) then
                Log.Debug("[Projects] %s for %d ended with %d credits in escrow and no account to return them to",
                    data.kind, data.ownerId, data.escrow)
            end
        end
        data.escrow = 0
    end
    Log.Debug("[Projects] %s for %d %s (spent %d)", data.kind, data.ownerId, status, data.spent)
    if parent and parentData and parentData:isOpen() and self.childEnded then
        self.childEnded(parent, project, status)
    end
    if status == "done" and data.nextSpec and Registry:alive(data.ownerId) then self:create(data.nextSpec) end
end

---Every project, open or ended (ended ones stay listed until `forget`).
---@return Entity[]
function ProjectManager:all()
    local list = {}
    for project in Registry:view(ProjectComponent) do list[#list + 1] = project end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

---The open projects of an owner of a kind (nil kind: any).
---@param ownerId integer
---@param kind string|nil
---@return Entity[]
function ProjectManager:openOf(ownerId, kind)
    local list = {}
    for project, data in Registry:view(ProjectComponent) do
        if data.ownerId == ownerId and data:isOpen() and (not kind or data.kind == kind) then
            list[#list + 1] = project
        end
    end
    return list
end

---Removes ended projects older than `ageS` (and keeps the rest), so the registry doesn't grow.
---@param ageS number
function ProjectManager:forget(ageS)
    local now, old = MarketplaceSystem:now(), {}
    for project, data in Registry:view(ProjectComponent) do
        if not data:isOpen() and now - (data.endedAt or now) > ageS then old[#old + 1] = project end
    end
    for _, project in ipairs(old) do Registry:destroyEntity(project) end
end

---Destroys every project, open or not: the game they belong to ended.
function ProjectManager:clear()
    local all = {}
    for project in Registry:view(ProjectComponent) do all[#all + 1] = project end
    for _, project in ipairs(all) do Registry:destroyEntity(project) end
end

return ProjectManager()
