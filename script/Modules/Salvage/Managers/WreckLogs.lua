local Salvage = require("Modules.Salvage.Components")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local IntelDefs = require("Shared.Definitions.IntelDefs")

-- Design: doc/script/intel.md

---What can be read of a wreck's log (`WreckLogComponent`), and how. Some wrecks still hold their ship's
---black box, which salvage takes out with its first cut. A faction's ship of war with a box keeps its
---log locked in it: the log is read from the box alone, once a broker has decrypted it. Any other log is
---read by whoever comes close. All of it follows from the wreck, so it is the same after a load.
---@class WreckLogs
local WreckLogs = {}

-- Apart from the draws the wreck's parts take from its ship's seed.
local BOX_SEED = 40487

---@param wreck Entity
---@return WreckLogComponent|nil
function WreckLogs.of(wreck)
    return wreck:get(Salvage.WreckLog)
end

---Whether the black box of a ship of this seed outlasts its loss.
---@param seed integer
---@return boolean
function WreckLogs.leavesBox(seed)
    return RNG.Create(seed + BOX_SEED):getUniform() < IntelDefs.BoxChance
end

---Whether a wreck's ship left a black box in it.
---@param wreck Entity
---@return boolean
function WreckLogs.hasBox(wreck)
    local data = wreck:get(Salvage.Wreck)
    return data ~= nil and WreckLogs.of(wreck) ~= nil and WreckLogs.leavesBox(data:getSeed() or 0)
end

---Whether a wreck's log is locked in its black box. A log of the history's (`history`) is too old to be.
---@param wreck Entity
---@return boolean
function WreckLogs.isLocked(wreck)
    local log = WreckLogs.of(wreck)
    local kind = log and ShipKinds[log.kind]
    return kind ~= nil and kind.armed and log.faction ~= nil and log.history == nil and WreckLogs.hasBox(wreck)
end

---What names a loss for good: its wreck is another entity after a load or a return to its system. A log of
---the history's goes by its entry's number (`history.key`), which every wreck that tells it shares.
---@param log WreckLogComponent
---@return string
function WreckLogs.keyOf(log)
    if log.history then return string.format("history %d", log.history.key) end
    return string.format("%s@%d", log.name, math.floor(log.lostAt))
end

return WreckLogs
