local Toml = require("Shared.Data.Toml")

--- Loads gameplay balance tables from `res/data/npcs.toml` and
--- `res/data/missions.toml` for `Config.game` (hostility tiers, NPC roles,
--- bounties, and station contracts).
---@class BalanceData
local BalanceData = {}

local npcsCache = nil
local missionsCache = nil

--- Convert a TOML table with numeric string keys ("0", "1", ...) into a
--- Lua table with integer keys ([0], [1], ...).
---@param tbl table<string, TableVal>|nil
---@return table<integer|string, TableVal>
local function intKeyMap(tbl)
    ---@type table<integer|string, TableVal>
    local out = {}
    for k, v in pairs((tbl or {}) --[[@as table<string, TableVal>]]) do
        local n = tonumber(k)
        local key = (n ~= nil and n or k) --[[@as integer|string]]
        out[key] = v
    end
    return out
end

function BalanceData.npcs()
    if npcsCache then return npcsCache end
    local raw = Toml.load("npcs.toml")
    local hostility = raw.hostility or {}
    hostility.levels = intKeyMap(hostility.levels --[[@as table<string, TableVal>|nil]]) --[[@as table<integer, NpcHostilityLevel>]]
    npcsCache = {
        hostility = hostility,
        npc = raw.npc or {},
    }
    return npcsCache
end

function BalanceData.missions()
    if missionsCache then return missionsCache end
    local raw = Toml.load("missions.toml")
    local bounties = raw.bounties or {}
    bounties.tiersByHostility = intKeyMap(bounties.tiersByHostility --[[@as table<string, TableVal>|nil]]) --[[@as table<integer, integer[]>]]
    missionsCache = {
        bounties = bounties,
        contracts = raw.contracts or {},
    }
    return missionsCache
end

return BalanceData
