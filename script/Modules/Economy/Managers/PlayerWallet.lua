--- The player's credits (the port of Legacy Elements/Economy/Credits.lua:
--- addCredits, hasCredits, removeCredits), with a short history of what
--- they were earned and spent on. One wallet per game: `reset` on a new game.
---@class (exact) PlayerWallet
---@field balance number
---@field earned number all that ever came in this session, but for refunds (a stray's share)
---@field history { amount: integer, reason: string }[]
---@field formatNumber fun(amount: number): string
---@field format fun(amount: number): string
local PlayerWallet = {
    balance = 0,
    earned = 0,
    history = {},
}

--- A new game: the starting credits, no history.
function PlayerWallet:reset()
    self.balance = Config.game.economy.startingCredits
    self.history = {}
end

---@return integer
function PlayerWallet:get()
    return math.floor(self.balance)
end

---@param amount number
---@return boolean
function PlayerWallet:has(amount)
    return self.balance >= amount
end

---@param amount number
---@param reason string
function PlayerWallet:add(amount, reason)
    amount = math.floor(amount + 0.5)
    if amount <= 0 then return end
    self.balance = self.balance + amount
    if not reason:find("refund") and not reason:find("credits back") then self.earned = self.earned + amount end
    table.insert(self.history, { amount = amount, reason = reason })
end

--- Take `amount` if the wallet holds it.
---@param amount number
---@param reason string
---@return boolean paid
function PlayerWallet:remove(amount, reason)
    amount = math.floor(amount + 0.5)
    if amount <= 0 then return true end
    if self.balance < amount then return false end
    self.balance = self.balance - amount
    table.insert(self.history, { amount = -amount, reason = reason })
    return true
end

--- Compact number string: "9,500", "12.5k", "102k", "1.25M", "2.4B"
---@param amount number
---@return string
function PlayerWallet.formatNumber(amount)
    local n = tonumber(amount) or 0
    local sign = n < 0 and "-" or ""
    local a = math.abs(n)
    if a >= 1e9 then
        local v = a / 1e9
        local s = v >= 100 and string.format("%.0f", v) or string.format("%.2f", v):gsub("%.?0+$", "")
        return sign .. s .. "B"
    elseif a >= 1e6 then
        local v = a / 1e6
        local s = v >= 100 and string.format("%.0f", v) or (v >= 10 and string.format("%.1f", v) or string.format("%.2f", v))
        s = s:gsub("%.?0+$", "")
        return sign .. s .. "M"
    elseif a >= 1e4 then
        local v = a / 1e3
        local s = v >= 100 and string.format("%.0f", v) or string.format("%.1f", v):gsub("%.?0+$", "")
        return sign .. s .. "k"
    end
    local s = tostring(math.floor(a + 0.5))
    s = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return sign .. s
end

--- "9,500 cr", "102k cr", "1.25M cr"
---@param amount number
---@return string
function PlayerWallet.format(amount)
    return PlayerWallet.formatNumber(amount) .. " cr"
end

return PlayerWallet
