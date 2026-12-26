local DamageEvents = require("Shared.Helpers.DamageEvents")
local SimClock = require("Shared.Helpers.SimClock")

-- Design: doc/script/missions.md

---Who is fighting now: each entity that hit something or was hit, with when it did last, so that a
---picture of a battle can tell one from ships that only fly together. A write or two a hit, and the
---quiet ones are forgotten now and then; nothing runs a frame.
---@class BattleWatch
---@overload fun(self: BattleWatch): BattleWatch class internal
---@overload fun(): BattleWatch class external
local BattleWatch = Class("BattleWatch", function(self)
    -- A fighter is one that hit or was hit this long ago at most, simulated seconds.
    self.foughtS = 5
    -- How often the quiet ones are forgotten.
    self.forgetS = 30
    self:clear()
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
end)

function BattleWatch:clear()
    ---@type table<integer, number> Entity id -> when it hit or was hit last
    self.at = {}
    self.forgetAt = 0
end

---@param victim Entity
---@param attacker Entity|nil
function BattleWatch:onHit(victim, attacker)
    if not attacker or attacker.id == victim.id then return end
    local now = SimClock:now()
    self.at[victim.id], self.at[attacker.id] = now, now
    if now >= self.forgetAt then
        self.forgetAt = now + self.forgetS
        for id, at in pairs(self.at) do
            if now - at > self.foughtS then self.at[id] = nil end
        end
    end
end

---Whether an entity hit or was hit in the last `foughtS`.
---@param id integer
---@return boolean
function BattleWatch:fought(id)
    local at = self.at[id]
    return at ~= nil and SimClock:now() - at <= self.foughtS
end

return BattleWatch()
