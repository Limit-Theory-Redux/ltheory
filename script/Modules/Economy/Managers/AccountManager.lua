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
---books kept for some owners (`keepBook`) add it up and keep their latest moves (`movesOf`). Moves
---into and out of escrow name none. Whoever watches an owner's moves (`watch`) hears each one, with its
---note.
local AccountManager = Class("AccountManager", function(self)
    ---@type table<integer, table<string, number>>|nil Entity id -> category -> credits since the last
    ---take; nil until the first take, so a game nobody reads it in keeps none
    self.ledger = nil
    ---@type table<integer, table<string, number>> Entity id -> category -> credits since `keepBook`, for
    ---the owners whose books are kept (the player's)
    self.books = {}
    ---@type table<integer, AccountMove[]> Entity id -> the latest moves of a kept book, the oldest first
    self.moves = {}
    -- How many moves a kept book keeps.
    self.movesKept = 60
    ---@type table<integer, fun(category: string, amount: number, note: AccountNote)> Entity id -> who
    ---hears the owner's categorised moves (`watch`)
    self.watchers = {}
    -- What an owner earns (sales and income), credits a second, averaged over about `earningsS`; kept
    -- on the owner's account (`PlayerBankAccount:getEarning`), so it goes with the account.
    self.earningsS = 1800
end)

-- The categories that are earnings: what a station makes by its work.
local EARNINGS = { sales = true, income = true }

---What a move was for, besides its category: the item and how many of it a trade moved, the entity
---on the other side (a market's station, the payee or the payer), the entity that made the move for
---the account's owner (the owner's ship that traded or paid a fee) and the project the credits came
---from or went into.
---@class AccountNote
---@field item integer|nil
---@field quantity integer|nil
---@field party integer|nil
---@field actor integer|nil
---@field project integer|nil

---A move of a kept book.
---@class AccountMove
---@field at number Economy seconds
---@field category string
---@field amount number Signed: what the account gained
---@field item integer|nil
---@field quantity integer|nil
---@field party integer|nil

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
---@param note AccountNote|nil
function AccountManager:book(account, category, amount, note)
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
    if kept then
        kept[category] = (kept[category] or 0) + amount
        self:addMove(id, category, amount, note)
    end
    local watcher = self.watchers[id]
    if watcher then watcher(category, amount, note or {}) end
    if EARNINGS[category] and amount > 0 then
        local t = now()
        local rate, at = account:getEarning()
        account:setEarning(rate * math.exp(-(t - (at or t)) / self.earningsS) + amount / self.earningsS, t)
    end
end

---Keeps the owner's book from now on: what its moves add up to by category, unlike the ledger never
---taken, and its latest moves. Returns the book (the same table each call), which the moves update.
---A book a load brought back (`economy.accounts`, which saves no moves) gets its list of moves here.
---@param ownerId integer
---@return table<string, number> book Category -> credits, signed
function AccountManager:keepBook(ownerId)
    local kept = self.books[ownerId]
    if not kept then
        kept = {}
        self.books[ownerId] = kept
    end
    self.moves[ownerId] = self.moves[ownerId] or {}
    return kept
end

---Stops keeping the owner's book.
---@param ownerId integer
function AccountManager:dropBook(ownerId)
    self.books[ownerId], self.moves[ownerId] = nil, nil
end

---Has `listener` hear every categorised move of the owner's account, with its note, as it is booked;
---nil stops it. One listener an owner.
---@param ownerId integer
---@param listener fun(category: string, amount: number, note: AccountNote)|nil
function AccountManager:watch(ownerId, listener)
    self.watchers[ownerId] = listener
end

---A kept book's latest moves, the oldest first (the book's own list); empty for a book not kept.
---@param ownerId integer
---@return AccountMove[]
function AccountManager:movesOf(ownerId)
    return self.moves[ownerId] or {}
end

---Adds a move to a kept book's latest: into one of the same moment that is the same move (the trades
---one order settles at once, with their taxes between them), else as a new one, the oldest dropped
---past `movesKept`.
---@param ownerId integer
---@param category string
---@param amount number
---@param note AccountNote|nil
function AccountManager:addMove(ownerId, category, amount, note)
    local moves = self.moves[ownerId]
    if not moves then return end
    note = note or {}
    local at = now()
    for i = #moves, 1, -1 do
        local move = moves[i]
        if move.at ~= at then break end
        if move.category == category and move.item == note.item and move.party == note.party
            and (move.amount > 0) == (amount > 0) then
            move.amount = move.amount + amount
            if note.quantity then move.quantity = (move.quantity or 0) + note.quantity end
            return
        end
    end
    moves[#moves + 1] = { at = at, category = category, amount = amount, item = note.item, quantity = note.quantity,
        party = note.party }
    if #moves > self.movesKept then table.remove(moves, 1) end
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
---@param note AccountNote|nil
---@return boolean taken
function AccountManager:withdraw(account, amount, category, note)
    if amount <= 0 then return amount == 0 end
    if not account or account:getAccountBalance() < amount then return false end
    account:take(amount)
    self:book(account, category, -amount, note)
    return true
end

---@param account PlayerBankAccount|nil
---@param amount number
---@param category string|nil For the ledger
---@param note AccountNote|nil
---@return boolean deposited False when there is no account to deposit into
function AccountManager:deposit(account, amount, category, note)
    if not account then return false end
    if amount > 0 then
        account:put(amount)
        self:book(account, category, amount, note)
    end
    return true
end

---A copy of a note (none: an empty one) with `party` as its party.
---@param note AccountNote|nil
---@param party integer|nil
---@return AccountNote
local function withParty(note, party)
    local copy = { party = party }
    for key, value in pairs(note or {}) do
        if key ~= "party" then copy[key] = value end
    end
    return copy
end

---Moves credits between two accounts; each side's move names the other as its party, and both carry
---the rest of `note` (who made the move, the project).
---@param from PlayerBankAccount|nil
---@param to PlayerBankAccount|nil
---@param amount number
---@param category string|nil For the ledger, on both sides
---@param note AccountNote|nil
---@return boolean transferred
function AccountManager:transfer(from, to, amount, category, note)
    if not to or not self:withdraw(from, amount, category, withParty(note, to:getEntityId())) then return false end
    to:put(amount)
    self:book(to, category, amount, withParty(note, from and from:getEntityId()))
    return true
end

---Pays up to `amount` (whole credits) from the payer's account to the payee's: as much as the payer
---holds. Nothing moves between an account and itself. The moves name the payer as who made them,
---unless `note` names someone.
---@param payer Entity|integer|nil
---@param payee Entity|integer|nil
---@param amount number
---@param category string|nil For the ledger, on both sides
---@param note AccountNote|nil
---@return number paid
function AccountManager:payUpTo(payer, payee, amount, category, note)
    local from, to = self:accountOf(payer), self:accountOf(payee)
    if not from or not to or from == to then return 0 end
    local paid = math.floor(math.min(amount, self:balanceOf(payer)))
    note = withParty(note, nil)
    note.actor = note.actor or (resolve(payer) or {}).id
    if paid <= 0 or not self:transfer(from, to, paid, category, note) then return 0 end
    return paid
end

return AccountManager()
