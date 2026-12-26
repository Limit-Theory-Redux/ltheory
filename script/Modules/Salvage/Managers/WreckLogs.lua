local Salvage = require("Modules.Salvage.Components")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local IntelDefs = require("Shared.Definitions.IntelDefs")

-- Design: doc/script/intel.md

---What can be read of a wreck's log (`WreckLogComponent`), and how. Some wrecks still hold their ship's
---black box, which salvage takes out with its first cut. A faction's ship of war with a box keeps its
---log locked in it: the log is read from the box alone, once a broker has decrypted it. Any other log is
---read by whoever comes close, and so is the log of a ship of the player's own faction. Whether there is
---a box follows from the ship's design and its loss, so it is the same after a load.
---@class WreckLogs
local WreckLogs = {}

-- Apart from the draws the wreck's parts take from the same loss.
local BOX_SEED = 40487

---@param wreck Entity
---@return WreckLogComponent|nil
function WreckLogs.of(wreck)
    return wreck:get(Salvage.WreckLog)
end

---What one loss of a ship draws from: its hull design and what names the loss, so that two ships of one
---design don't fare alike.
---@param seed integer
---@param loss string
---@return integer
function WreckLogs.lossSeed(seed, loss)
    local h = seed % 2147483647
    for i = 1, #loss do h = (h * 31 + loss:byte(i)) % 2147483647 end
    return h
end

---Whether the black box of a ship outlasts its loss.
---@param seed integer Its hull design
---@param loss string What names the loss (`keyOf`)
---@return boolean
function WreckLogs.leavesBox(seed, loss)
    return RNG.Create(WreckLogs.lossSeed(seed, loss) + BOX_SEED):getUniform() < IntelDefs.BoxChance
end

---Whether a wreck's ship left a black box in it.
---@param wreck Entity
---@return boolean
function WreckLogs.hasBox(wreck)
    local data, log = wreck:get(Salvage.Wreck), WreckLogs.of(wreck)
    return data ~= nil and log ~= nil and WreckLogs.leavesBox(data:getSeed() or 0, WreckLogs.keyOf(log))
end

---@param wreck Entity
---@param log WreckLogComponent
---@return boolean
local function locks(wreck, log)
    local kind = ShipKinds[log.kind]
    return kind ~= nil and kind.armed == true and log.faction ~= nil and WreckLogs.hasBox(wreck)
end

---Keeps with a wreck's log whether it is locked, while the faction it flew for is still there to tell:
---a pirates' band has another name on the player's next visit.
---@param wreck Entity
function WreckLogs.seal(wreck)
    local log = WreckLogs.of(wreck)
    if log and log.locked == nil and log.faction ~= nil then log.locked = locks(wreck, log) end
end

---Whether a log is a ship's of the player's own faction.
---@param log WreckLogComponent
---@return boolean
local function own(log)
    local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
    if not log.faction or not player then return false end
    return log.faction == require("Modules.Factions.Managers.FactionManager"):factionOf(player)
end

---Whether a wreck's log is locked in its black box. A log of the history's (`history`) is too old to be.
---@param wreck Entity
---@return boolean
function WreckLogs.isLocked(wreck)
    local log = WreckLogs.of(wreck)
    if not log or log.history ~= nil or own(log) then return false end
    if log.locked ~= nil then return log.locked end
    return locks(wreck, log)
end

---What names a loss for good: its wreck is another entity after a load or a return to its system. A site's
---wreck is made anew at each visit, its loss as long ago each time: the history numbers its log
---(`history.key`), and every wreck that tells the same entry shares the number.
---@param log WreckLogComponent
---@return string
function WreckLogs.keyOf(log)
    local told = log.history
    if told then return string.format("log:%d:%d", told.legend, told.key) end
    return string.format("log:%s:%.0f", log.name, log.lostAt)
end

return WreckLogs
