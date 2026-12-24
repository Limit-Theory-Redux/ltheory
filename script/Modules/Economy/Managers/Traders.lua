-- Design: doc/script/economy.md

---Which holders of market orders are one trader. A holder's own orders never trade with each other; a
---rule (`treatAsOne`) does the same for two holders that belong together.
---@class Traders
local Traders = Class("Traders", function(self)
    ---@type fun(a: integer, b: integer): boolean[]
    self.rules = {}
end)

---Adds a rule for which two holders are one trader.
---@param rule fun(a: integer, b: integer): boolean Takes two entity ids
function Traders:treatAsOne(rule)
    self.rules[#self.rules + 1] = rule
end

---Whether two holders are one trader: the same entity, or two that a rule puts together.
---@param a integer Entity id
---@param b integer Entity id
---@return boolean
function Traders:areOne(a, b)
    if a == b then return true end
    for _, rule in ipairs(self.rules) do
        if rule(a, b) then return true end
    end
    return false
end

return Traders()
