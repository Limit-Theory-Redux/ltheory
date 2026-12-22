local Toml = require("Shared.Data.Toml")

--- Loads gameplay balance tables from `res/data/npcs.toml` and
--- `res/data/missions.toml` for `Config.game` (hostility tiers, NPC roles,
--- bounties, and station contracts).
---@class BalanceData
local BalanceData = {}

---@class NpcHostilityConfig
---@field homeLevel? integer
---@field levels table<integer, NpcHostilityLevel>
---@field [string] TomlValue

---@class NpcConfig
---@field roles table<string, NpcRoleStats>
---@field replenishInterval? number
---@field spawnSpread? number
---@field wreckTime? number
---@field warp? NpcWarpConfig
---@field avoidance? { bodyMargin: number, stationMargin: number, minClearance: number }
---@field [string] TomlValue

---@class NpcBalanceData
---@field hostility NpcHostilityConfig
---@field npc NpcConfig

---@class MissionBalanceData
---@field bounties BountyBoardConfig
---@field contracts ContractBoardConfig

---@type NpcBalanceData|nil
local npcsCache = nil
---@type MissionBalanceData|nil
local missionsCache = nil

--- Convert a TOML table with numeric string keys ("0", "1", ...) into a
--- Lua table with integer keys ([0], [1], ...).
---@generic V
---@param tbl table<string, V>|nil
---@return table<integer|string, V>
local function intKeyMap(tbl)
    local out = {}
    if tbl then
        for k, v in pairs(tbl) do
            local n = tonumber(k)
            local key = (n ~= nil and n or k) --[[@as integer|string]]
            out[key] = v
        end
    end
    return out
end

---@return NpcBalanceData
function BalanceData.npcs()
    if npcsCache then return npcsCache end
    local raw = Toml.load("npcs.toml")
    local hostility = (raw.hostility or {}) --[[@as NpcHostilityConfig]]
    hostility.levels = intKeyMap(hostility.levels --[[@as table<string, NpcHostilityLevel>|nil]]) --[[@as table<integer, NpcHostilityLevel>]]
    npcsCache = {
        hostility = hostility,
        npc = (raw.npc or {}) --[[@as NpcConfig]],
    }
    return npcsCache
end

---@return MissionBalanceData
function BalanceData.missions()
    if missionsCache then return missionsCache end
    local raw = Toml.load("missions.toml")
    local bounties = (raw.bounties or {}) --[[@as BountyBoardConfig]]
    bounties.tiersByHostility = intKeyMap(bounties.tiersByHostility --[[@as table<string, integer[]>|nil]]) --[[@as table<integer, integer[]>]]
    missionsCache = {
        bounties = bounties,
        contracts = (raw.contracts or {}) --[[@as ContractBoardConfig]],
    }
    return missionsCache
end

return BalanceData
