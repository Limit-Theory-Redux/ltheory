local Config = require("Config.Economy.LawlessnessConfig")

-- Design: doc/script/law.md ("Live lawlessness")

---The sums of lawlessness in the live game, on plain numbers: a station's level, and what a level or a
---system's piracy comes to. `LawlessnessSystem` feeds them; the settings are `LawlessnessConfig`'s.
---@class Lawlessness
local Lawlessness = {}

---@param x number
---@return number
local function clamp(x) return math.max(0, math.min(1, x)) end

---A station's lawlessness: the system's own, raised by the threat near it, lowered by its patrols.
---@param base number The system's (`CivOrderProcess.lawlessness`), 0..1
---@param threat number The station's threat and the danger round it (`ThreatSystem`)
---@param patrols number Peaceful armed ships near it
---@return number 0..1
function Lawlessness.level(base, threat, patrols)
    local raised = base + (1 - base) * Config.threatShare * clamp(threat / Config.threatFull)
    return clamp(raised * (1 - Config.patrolShare * clamp(patrols / Config.patrolsFull)))
end

---How many raiders a system of a piracy starts with.
---@param piracy number 0..1
---@return integer
function Lawlessness.pirates(piracy)
    if piracy < Config.piratesAt then return 0 end
    local t = clamp((piracy - Config.piratesAt) / (1 - Config.piratesAt))
    return math.floor(Config.piratesLeast + (Config.piratesMost - Config.piratesLeast) * t + 0.5)
end

---How many danger hotspots a system of a piracy starts with, and how dangerous each is.
---@param piracy number 0..1
---@return integer count, number danger
function Lawlessness.hotspots(piracy)
    return math.floor(clamp(piracy) * Config.hotspotsMost + 0.5), clamp(piracy) * Config.hotspotDanger
end

---What a station's lawlessness multiplies its asks, its bids and its freight fees by.
---@param level number 0..1
---@return number ask, number bid, number freight
function Lawlessness.premiums(level)
    return 1 + Config.askPremium * level, 1 + Config.bidPremium * level, 1 + Config.freightPremium * level
end

---What crew hired at a level of lawlessness multiply their role's share of the earnings by.
---@param level number 0..1
---@return number
function Lawlessness.hazardPay(level)
    return 1 + Config.hazardPay * level
end

---The share of its earnings a faction spends on defense at its stations' level: what it expects to lose.
---@param level number 0..1
---@return number
function Lawlessness.defenseFor(level)
    return Lawlessness.defenseShare(Config.lossShare * level)
end

---A share of a faction's earnings, kept within what one spends on defense.
---@param share number
---@return number
function Lawlessness.defenseShare(share)
    return math.max(Config.defenseFloor, math.min(Config.defenseCap, share))
end

return Lawlessness
