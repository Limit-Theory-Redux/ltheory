-- Design: doc/script/strategy.md ("Signals")

---The live game's facts on their way into the history: each signal is a counter, keyed by up to three
---small integers (history faction and system ids), into which emits add a count and a value. A tick
---folds them (`fold`): the windows go to the history and the counters start again. Keys are packed
---into one number, so an emit makes no table and compares no string.
---@class StrategySignals
local Signals
Signals = Class("StrategySignals", function(self, defs)
    ---@type table<string, { id: string, keys: string[], doc: string|nil }>
    self.defs = {}
    ---@type table<string, { counts: table<number, number>, values: table<number, number> }>
    self.windows = {}
    for _, def in ipairs(defs or Signals.Defs) do
        self.defs[def.id] = def
        self.windows[def.id] = { counts = {}, values = {} }
    end
end)

-- The signals the live game emits. Keys are history faction ids (0: none, or one the history does
-- not know) and history system ids.
Signals.Defs = {
    { id = "combat.shipLost", keys = { "faction", "killer", "system" }, doc = "A ship of `faction` destroyed in `system`, by `killer`." },
    { id = "war.shipLost", keys = { "faction", "system" },
        doc = "A ship of `faction` lost to an enemy at war or to the player: its hull's worth (value)." },
    { id = "war.homeShipLost", keys = { "faction", "system" },
        doc = "The same, of a ship of `faction`'s home fleet." },
    { id = "combat.stationLost", keys = { "faction", "killer", "system" }, doc = "A station of `faction` destroyed." },
    { id = "economy.traded", keys = { "faction", "system" }, doc = "Credits a faction's stations and ships traded (value)." },
    { id = "economy.between", keys = { "seller", "buyer" }, doc = "Credits passed between two factions in trade (value)." },
    { id = "economy.raided", keys = { "system" }, doc = "A ship destroyed by pirates in `system`: its cargo's worth (value)." },
    { id = "player.shipKill", keys = { "faction", "system" }, doc = "A ship of `faction` the player destroyed." },
    { id = "law.raid", keys = { "faction", "system" }, doc = "Cargo taken from a ship of `faction` by raiders." },
    { id = "law.offence", keys = { "faction", "system" },
        doc = "A witnessed crime against `faction`'s law, raids apart." },
    { id = "law.cleared", keys = { "faction", "system" },
        doc = "Marauders `faction` destroyed: their ships' worth (value; a den is several)." },
    { id = "player.stationBuilt", keys = { "realm", "system" }, doc = "A station the player built, in `realm`'s space." },
    { id = "player.stationLost", keys = { "killer", "system" }, doc = "A station of the player's destroyed, by `killer`." },
    { id = "player.stationKill", keys = { "faction", "system" }, doc = "A station of `faction` the player destroyed." },
}

local K = 65536

---@param a integer|nil
---@param b integer|nil
---@param c integer|nil
---@return number
function Signals.pack(a, b, c)
    return ((a or 0) * K + (b or 0)) * K + (c or 0)
end

---@param key number
---@return integer a, integer b, integer c
function Signals.unpack(key)
    local c = key % K
    local ab = (key - c) / K
    local b = ab % K
    return (ab - b) / K, b, c
end

---Adds a fact to a signal: a count of one and `value` (1 by default).
---@param id string
---@param a integer|nil
---@param b integer|nil
---@param c integer|nil
---@param value number|nil
function Signals:emit(id, a, b, c, value)
    local w = self.windows[id]
    if not w then error("Signals: unknown signal " .. tostring(id)) end
    local key = ((a or 0) * K + (b or 0)) * K + (c or 0)
    w.counts[key] = (w.counts[key] or 0) + 1
    w.values[key] = (w.values[key] or 0) + (value or 1)
end

---The windows since the last fold, each as lists in key order (`keys`, `counts`, `values`), and the
---counters emptied. Plain data: it may go to a worker.
---@return table<string, { keys: number[], counts: number[], values: number[] }>
function Signals:fold()
    local out = {}
    for id, w in pairs(self.windows) do
        local keys = {}
        for key in pairs(w.counts) do keys[#keys + 1] = key end
        -- In key order: a rule walks them the same way every run.
        table.sort(keys)
        local counts, values = {}, {}
        for i, key in ipairs(keys) do counts[i], values[i] = w.counts[key], w.values[key] end
        out[id] = { keys = keys, counts = counts, values = values }
        self.windows[id] = { counts = {}, values = {} }
    end
    return out
end

---Whether a signal has anything since the last fold.
---@param id string
---@return boolean
function Signals:pending(id)
    return next(self.windows[id].counts) ~= nil
end

return Signals
