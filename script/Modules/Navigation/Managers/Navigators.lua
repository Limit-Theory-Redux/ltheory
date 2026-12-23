local Infamy = require("Modules.NPC.Infamy")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")

--- The navigator who flies with the player (Config.game.navigators). Only a
--- navigator can take a ship between stars without a gate: a jump drive does
--- nothing without one aboard. The Vesperate leases licensed ones at lawful
--- stations for a fee and an hourly rate. A licensed navigator
---   * takes the ship across with the jump drive, a Void Ember a jump;
---   * has a share taken off every gate toll;
---   * books a capital ship a passage through a gate that gutters.
--- Lost with the ship, Imre-Dask replaces them after a while. The Vesperate
--- calls its navigators back from pirates, and from whoever stops paying.
---@class (exact) NavigatorGrade
---@field rank string
---@field text string
---@field fee number
---@field perHour number
---@field spool number how fast they take a ship into a jump
---@field rest number how long they rest after one

---@class (exact) NavigatorOffer
---@field name string with the rank
---@field grade integer

---@class (exact) NavigatorHeld: NavigatorOffer
---@field replacedAt number|nil lost: when the next one comes

---@class (exact) NavigatorsSave
---@field held NavigatorHeld|nil
---@field paidUntil number

---@class (exact) Navigators
---@field held NavigatorHeld|nil
---@field paidUntil number
---@field owed number the part of a credit not yet asked for
---@field reset fun()
---@field licensed fun(): boolean
---@field aboard fun(): NavigatorHeld|nil
---@field grade fun(): NavigatorGrade|nil
---@field spool fun(game: Meridian): number
---@field rest fun(): number
---@field refusal fun(): string|nil
---@field offers fun(stationKey: string): NavigatorOffer[]
---@field lease fun(game: Meridian, offer: NavigatorOffer): boolean, string|nil
---@field dismiss fun(game: Meridian)
---@field perHour fun(): number
---@field payday fun(game: Meridian)
---@field lost fun(game: Meridian): string|nil
---@field snapshot fun(): NavigatorsSave
---@field restore fun(state: NavigatorsSave|nil)
local Navigators = { held = nil, paidUntil = 0, owed = 0 }

local CALM, WARN = { 0.80, 0.66, 1.00 }, { 1.0, 0.6, 0.3 }

local NAMES = {
    "Halloran of the Third Bell", "Ilse Marrowmere", "Brannoch", "Corvane", "Emeric Dusk", "Maud Tallow",
    "Osric Penhallow", "Wenna Ashgrove", "Lowen Sable", "Edda Morrow", "Tobiah Wick", "Sister Anselma",
    "Garrick Vane", "Perpetua Lowe", "Hesper Coyle", "Alaric Thorne", "Idony Marsh", "Cuthbert Rook",
}

local function cfg() return Config.game.navigators end

function Navigators.reset()
    Navigators.held, Navigators.paidUntil, Navigators.owed = nil, 0, 0
end

--- The navigator aboard; nil when there is none, or the last one was lost.
---@return NavigatorHeld|nil
function Navigators.aboard()
    local held = Navigators.held
    return held and not held.replacedAt and held or nil
end

--- Whether a licensed navigator is aboard (Gatefire.toll).
---@return boolean
function Navigators.licensed()
    return Navigators.aboard() ~= nil
end

---@return NavigatorGrade|nil
function Navigators.grade()
    local held = Navigators.aboard()
    return held and cfg().grades[held.grade] or nil
end

--- How much faster jumps spool with the navigator aboard, and their cradle.
---@param game Meridian
---@return number
function Navigators.spool(game)
    local grade = Navigators.grade()
    return grade and grade.spool * (1 + game:fitStat("cradle", 0)) or 1
end

--- How much of the usual rest the navigator needs after a crossing.
---@return number
function Navigators.rest()
    local grade = Navigators.grade()
    return grade and grade.rest or 1
end

--- Why the Vesperate won't lease to the player; nil when it will.
---@return string|nil
function Navigators.refusal()
    if PlayerFaction:isPirate() then return "The Vesperate doesn't lease to a pirate flag" end
    if Infamy:level() >= Config.game.infamy.terrorFrom then
        return "The Vesperate has heard of you, and refuses"
    end
    return nil
end

--- Who waits at a station to be leased: one of each grade.
---@param stationKey string
---@return NavigatorOffer[]
function Navigators.offers(stationKey)
    local seed = 0
    for i = 1, #stationKey do seed = (seed * 31 + stationKey:byte(i)) % 1000003 end
    ---@type NavigatorOffer[]
    local out = {}
    for i, grade in ipairs(cfg().grades) do
        out[i] = { grade = i, name = grade.rank .. " " .. NAMES[(seed + i * 7) % #NAMES + 1] }
    end
    return out
end

---@param game Meridian
---@param offer NavigatorOffer
---@return boolean ok, string|nil reason
function Navigators.lease(game, offer)
    if Navigators.held then return false, "You already lease a navigator" end
    local refused = Navigators.refusal()
    if refused then return false, refused end
    local grade = cfg().grades[offer.grade]
    if not PlayerWallet:remove(grade.fee, "Navigator's lease") then return false, "Not enough credits" end
    Navigators.held = { name = offer.name, grade = offer.grade }
    Navigators.paidUntil, Navigators.owed = game.simTime or 0, 0
    game:notify(string.format("%s comes aboard. \"Still light?\"", offer.name), CALM)
    return true, nil
end

---@param game Meridian
function Navigators.dismiss(game)
    local held = Navigators.held
    if not held then return end
    Navigators.held = nil
    game:notify(held.replacedAt and "Your lease with the Vesperate has ended."
        or held.name .. " goes back to the Vesperate.", CALM)
end

--- What the lease costs an hour now (nothing while waiting for a new one).
---@return number
function Navigators.perHour()
    local grade = Navigators.grade()
    return grade and grade.perHour or 0
end

--- Every payday (Meridian:updatePlayerForces): the lease is paid, whoever
--- can't be kept goes back, and whoever was lost is replaced.
---@param game Meridian
function Navigators.payday(game)
    local now = game.simTime or 0
    local elapsed = math.max(0, now - Navigators.paidUntil)
    Navigators.paidUntil = now
    local held = Navigators.held
    if not held then return end
    if Navigators.refusal() then
        Navigators.held = nil
        game:notify("The Vesperate has recalled your navigator. It does not serve pirates.", WARN)
        return
    end
    if held.replacedAt then
        if now < held.replacedAt then return end
        local offer = Navigators.offers(held.name .. math.floor(now))[held.grade]
        Navigators.held = { name = offer.name, grade = offer.grade }
        game:notify(string.format("%s comes aboard in %s's place. Imre-Dask has paid.", offer.name, held.name), CALM)
        return
    end
    Navigators.owed = Navigators.owed + Navigators.perHour() * elapsed / 3600
    local due = math.floor(Navigators.owed)
    if due <= 0 then return end
    Navigators.owed = Navigators.owed - due
    if not PlayerWallet:remove(due, "Navigator's lease") then
        Navigators.held = nil
        game:notify(held.name .. " has been recalled: the lease went unpaid.", WARN)
    end
end

--- The ship is gone, and the navigator with it.
---@param game Meridian
---@return string|nil text for the player
function Navigators.lost(game)
    local held = Navigators.aboard()
    if not held then return nil end
    held.replacedAt = (game.simTime or 0) + cfg().insuredWait
    local text = string.format("%s went down with the ship. Imre-Dask sends another in %d minutes.", held.name,
        math.ceil(cfg().insuredWait / 60))
    game:notify(text, WARN)
    return text
end

---@return NavigatorsSave
function Navigators.snapshot()
    local held = Navigators.held
    return {
        held = held and { name = held.name, grade = held.grade, replacedAt = held.replacedAt } or nil,
        paidUntil = Navigators.paidUntil,
    }
end

---@param state NavigatorsSave|nil
function Navigators.restore(state)
    Navigators.reset()
    if not state then return end
    local held = state.held
    Navigators.held = held and { name = held.name, grade = held.grade, replacedAt = held.replacedAt } or nil
    Navigators.paidUntil = state.paidUntil
end

return Navigators
