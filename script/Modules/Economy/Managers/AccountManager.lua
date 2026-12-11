local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Economy = require("Modules.Economy.Components")

---Finds who pays for an entity and moves credits between accounts. An entity that trades (a ship, a
---station) pays from its own `PlayerBankAccount`, or else from the account of the entity its
---`OwnershipComponent` names (the player that owns a ship).
---@class AccountManager
---@overload fun(self: AccountManager): AccountManager class internal
---@overload fun(): AccountManager class external
---
---Moves can name a category ("income", "sales", "purchases", "patrol", "ships", "wages", "loot"...):
---the ledger then adds the amount, with its sign, to the account's owner and the category, so where
---credits come from and go can be read (`takeLedger`; kept only once something takes it), and the
---books kept for some owners (`keepBook`) add it up. Moves into and out of escrow name none.
local AccountManager = Class("AccountManager", function(self)
    ---@type table<integer, table<string, number>>|nil Entity id -> category -> credits since the last
    ---take; nil until the first take, so a game nobody reads it in keeps none
    self.ledger = nil
    ---@type table<integer, table<string, number>> Entity id -> category -> credits since `keepBook`, for
    ---the owners whose books are kept (the player's)
    self.books = {}
    -- What an owner earns (sales and income), credits a second, averaged over about `earningsS`; kept
    -- on the owner's account (`PlayerBankAccount:getEarning`), so it goes with the account.
    self.earningsS = 1800
end)

-- The categories that are earnings: what a station makes by its work.
local EARNINGS = { sales = true, income = true }

---Simulated seconds now.
---@return number
local function now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

---What the holder's account owner earns a second, averaged over about `earningsS` (sales and
---production income), as of now.
---@param holder Entity|integer|nil
---@return number credits A second
function AccountManager:earningRate(holder)
    local account = self:accountOf(holder)
    if not account then return 0 end
    local rate, at = account:getEarning()
    if not at then return 0 end
    return rate * math.exp(-(now() - at) / self.earningsS)
end

---Adds a categorised move to the ledger.
---@param account PlayerBankAccount|nil
---@param category string|nil
---@param amount number Signed: what the account gained
function AccountManager:book(account, category, amount)
    if not category or not account or amount == 0 then return end
    local id = account:getEntityId()
    if not id then return end
    if self.ledger then
        local row = self.ledger[id]
        if not row then
            row = {}
            self.ledger[id] = row
        end
        row[category] = (row[category] or 0) + amount
    end
    local kept = self.books[id]
    if kept then kept[category] = (kept[category] or 0) + amount end
    if EARNINGS[category] and amount > 0 then
        local t = now()
        local rate, at = account:getEarning()
        account:setEarning(rate * math.exp(-(t - (at or t)) / self.earningsS) + amount / self.earningsS, t)
    end
end

---Keeps the owner's book from now on: what its moves add up to by category, unlike the ledger never
---taken. Returns the book (the same table each call), which the moves update.
---@param ownerId integer
---@return table<string, number> book Category -> credits, signed
function AccountManager:keepBook(ownerId)
    local kept = self.books[ownerId]
    if not kept then
        kept = {}
        self.books[ownerId] = kept
    end
    return kept
end

---Stops keeping the owner's book.
---@param ownerId integer
function AccountManager:dropBook(ownerId)
    self.books[ownerId] = nil
end

---The ledger since the last take, which starts a new one (the first take starts the ledger).
---@return table<integer, table<string, number>>
function AccountManager:takeLedger()
    local ledger = self.ledger or {}
    self.ledger = {}
    return ledger
end

---@param entityOrId Entity|integer|nil
---@return Entity|nil
local function resolve(entityOrId)
    if entityOrId == nil then return nil end
    local entity = rawtype(entityOrId) == "number" and Entity(entityOrId) or entityOrId
    if not Registry:hasEntity(entity) then return nil end
    return entity
end

---The entity whose account an entity pays from: itself when it has an account, else its owner.
---@param holder Entity|integer|nil
---@return Entity|nil payer Nil when neither has an account
function AccountManager:payerOf(holder)
    local entity = resolve(holder)
    if not entity then return nil end
    if entity:get(Economy.PlayerBankAccount) then return entity end
    local ownership = entity:get(Economy.Ownership)
    local owner = ownership and resolve(ownership:getOwner())
    return owner and owner:get(Economy.PlayerBankAccount) and owner or nil
end

---@param holder Entity|integer|nil
---@return PlayerBankAccount|nil account
function AccountManager:accountOf(holder)
    local payer = self:payerOf(holder)
    return payer and payer:get(Economy.PlayerBankAccount) or nil
end

---@param holder Entity|integer|nil
---@return number balance 0 for an entity without an account
function AccountManager:balanceOf(holder)
    local account = self:accountOf(holder)
    return account and account:getAccountBalance() or 0
end

---Takes credits out of an account (for an escrow or a payment). Fails, taking nothing, when the
---account lacks them.
---@param account PlayerBankAccount|nil
---@param amount number
---@param category string|nil For the ledger
---@return boolean taken
function AccountManager:withdraw(account, amount, category)
    if amount <= 0 then return amount == 0 end
    if not account or account:getAccountBalance() < amount then return false end
    account:take(amount)
    self:book(account, category, -amount)
    return true
end

---@param account PlayerBankAccount|nil
---@param amount number
---@param category string|nil For the ledger
---@return boolean deposited False when there is no account to deposit into
function AccountManager:deposit(account, amount, category)
    if not account then return false end
    if amount > 0 then
        account:put(amount)
        self:book(account, category, amount)
    end
    return true
end

---@param from PlayerBankAccount|nil
---@param to PlayerBankAccount|nil
---@param amount number
---@param category string|nil For the ledger, on both sides
---@return boolean transferred
function AccountManager:transfer(from, to, amount, category)
    if not to or not self:withdraw(from, amount, category) then return false end
    to:put(amount)
    self:book(to, category, amount)
    return true
end

---Pays up to `amount` (whole credits) from the payer's account to the payee's: as much as the payer
---holds. Nothing moves between an account and itself.
---@param payer Entity|integer|nil
---@param payee Entity|integer|nil
---@param amount number
---@param category string|nil For the ledger, on both sides
---@return number paid
function AccountManager:payUpTo(payer, payee, amount, category)
    local from, to = self:accountOf(payer), self:accountOf(payee)
    if not from or not to or from == to then return 0 end
    local paid = math.floor(math.min(amount, self:balanceOf(payer)))
    if paid <= 0 or not self:transfer(from, to, paid, category) then return 0 end
    return paid
end

return AccountManager()
