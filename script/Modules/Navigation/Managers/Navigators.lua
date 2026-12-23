local Infamy = require("Modules.NPC.Infamy")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Reputation = require("Modules.NPC.Reputation")

--- The navigator who flies with the player (Config.game.navigators). Only a
--- navigator can take a ship between stars without a gate: a jump drive does
--- nothing without one aboard. The Vesperate leases licensed ones at lawful
--- stations for a fee and an hourly rate. A licensed navigator
---   * takes the ship across with the jump drive, a Void Ember a jump;
---   * has a share taken off every gate toll;
---   * books a capital ship a passage through a gate that gutters.
--- Lost with the ship, Imre-Dask replaces them after a while. The Vesperate
--- calls its navigators back from pirates, and from whoever stops paying.
---
--- Strays are those who got away from the Vesperate. Hideouts always know of
--- some, and rougher stations sometimes do. A stray asks for a share of what
--- the player earns and no rate, and brings none of the licensed ones'
--- favours. Their crossings are rough: the ship may come out in the wrong
--- system, or leave a rift behind. They can cross through an open rift with
--- no ember at all. Lost with the ship, they are lost for good; and once
--- somebody has noticed them, Proctors come (Modules/NPC/Proctors.lua).
---@class (exact) NavigatorGrade
---@field rank string
---@field text string
---@field fee number
---@field perHour number
---@field spool number how fast they take a ship into a jump
---@field rest number how long they rest after one

---@class (exact) StrayGrade: NavigatorGrade
---@field share number of what the player earns
---@field tear number the chance that a crossing leaves a rift
---@field drift number the chance that it ends in the wrong system
---@field longDrift number the same, beyond half of the drive's reach
---@field anywhere boolean a wrong system may be any at all, not just one next to the right one
---@field pursuit number how hard the Proctors look for them

---@class (exact) NavigatorOffer
---@field name string with the rank
---@field grade integer
---@field stray boolean|nil

---@class (exact) NavigatorHeld: NavigatorOffer
---@field replacedAt number|nil lost: when the next one comes
---@field seen boolean|nil a stray somebody has noticed

---@class (exact) NavigatorsSave
---@field held NavigatorHeld|nil
---@field paidUntil number

---@class (exact) Navigators
---@field held NavigatorHeld|nil
---@field paidUntil number
---@field owed number the part of a credit not yet asked for
---@field earned number what the player had earned up to the last payday
---@field reset fun()
---@field licensed fun(): boolean
---@field stray fun(): NavigatorHeld|nil
---@field strayName fun(n: integer): string
---@field strayOffers fun(stationKey: string, hideout: boolean, hostility: integer, now: number): NavigatorOffer[]
---@field rescue fun(game: Meridian, name: string, grade: integer)
---@field notice fun(game: Meridian, chance: number)
---@field throughRift fun(game: Meridian): ResourceZone|nil
---@field cross fun(game: Meridian, to: integer, far: boolean, strain: number): integer, boolean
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
local Navigators = { held = nil, paidUntil = 0, owed = 0, earned = 0 }

local CALM, WARN = { 0.80, 0.66, 1.00 }, { 1.0, 0.6, 0.3 }

local NAMES = {
    "Halloran of the Third Bell", "Ilse Marrowmere", "Brannoch", "Corvane", "Emeric Dusk", "Maud Tallow",
    "Osric Penhallow", "Wenna Ashgrove", "Lowen Sable", "Edda Morrow", "Tobiah Wick", "Sister Anselma",
    "Garrick Vane", "Perpetua Lowe", "Hesper Coyle", "Alaric Thorne", "Idony Marsh", "Cuthbert Rook",
}

local STRAYS = {
    "Osk", "Tamsin Halfway", "Little Wren", "Corin No-House", "The Bitter Girl", "Jory Sleepless",
    "Anselm Unsworn", "Mother Lark", "Old Quill", "The Boy from Ansgar",
}

local function cfg() return Config.game.navigators end

function Navigators.reset()
    Navigators.held, Navigators.paidUntil, Navigators.owed = nil, 0, 0
    Navigators.earned = PlayerWallet.earned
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
    local held = Navigators.aboard()
    return held ~= nil and not held.stray
end

--- The stray aboard, if that is what the navigator is.
---@return NavigatorHeld|nil
function Navigators.stray()
    local held = Navigators.aboard()
    return held and held.stray and held or nil
end

---@return NavigatorGrade|nil
function Navigators.grade()
    local held = Navigators.aboard()
    if not held then return nil end
    return held.stray and cfg().strays[held.grade] or cfg().grades[held.grade]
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
    if Reputation:isHostile("vesperate") then return "The Vesperate hasn't forgiven you" end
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

---@param n integer
---@return string
function Navigators.strayName(n)
    return STRAYS[n % #STRAYS + 1]
end

--- The strays who can be found at a station now: a hideout knows of two, a
--- station in rough space sometimes of one. Others come every few hours.
---@param stationKey string
---@param hideout boolean
---@param hostility integer
---@param now number
---@return NavigatorOffer[]
function Navigators.strayOffers(stationKey, hideout, hostility, now)
    local seed = math.floor(now / cfg().strayStay) * 7919
    for i = 1, #stationKey do seed = (seed * 31 + stationKey:byte(i)) % 1000003 end
    local n = hideout and 2 or (hostility >= 2 and seed % 100 < cfg().strayChance * 100) and 1 or 0
    ---@type NavigatorOffer[]
    local out = {}
    for i = 1, n do
        out[i] = { stray = true, grade = (seed + i - 1) % #cfg().strays + 1, name = Navigators.strayName(seed + i * 3) }
    end
    return out
end

--- A stray picked up from a wreck comes aboard, for nothing but their share.
---@param game Meridian
---@param name string
---@param grade integer
function Navigators.rescue(game, name, grade)
    Navigators.held = { name = name, grade = grade, stray = true }
    Navigators.earned = PlayerWallet.earned
    game:notify(string.format("A lifeboat leaves the wreck. %s, the clan's stray, asks to come aboard. "
        .. "Keep them, or hand them to the Vesperate at a lawful station.", name), CALM)
end

--- Somebody may have noticed the stray aboard.
---@param game Meridian
---@param chance number
function Navigators.notice(game, chance)
    local stray = Navigators.stray()
    if not stray or stray.seen or math.random() >= chance then return end
    stray.seen = true
    Reputation:modify("vesperate", -cfg().noticedStanding)
    Reputation:modify(require("Modules.NPC.Factions").here("security"), -cfg().noticedStanding)
    game:notify(string.format("Somebody has recognised %s. Word will reach the Vesperate, and Proctors will come.",
        stray.name), WARN)
end

--- The open rift a stray could take the ship through from here.
---@param game Meridian
---@return ResourceZone|nil
function Navigators.throughRift(game)
    if not Navigators.stray() then return nil end
    return (require("Modules.Exploration.Managers.Rifts").at(game:shipPosition()))
end

--- Where a crossing ends, and whether it leaves a rift. A licensed navigator
--- goes where they are told.
---@param game Meridian
---@param to integer
---@param far boolean beyond half of the drive's reach
---@param strain number how much of a stray's roughness the ember lets through
---@return integer landed, boolean tore
function Navigators.cross(game, to, far, strain)
    local stray, galaxy = Navigators.stray(), game.galaxy
    if not stray or not galaxy then return to, false end
    local kind = cfg().strays[stray.grade]
    local tore = math.random() < kind.tear * strain
    if math.random() >= (far and kind.longDrift or kind.drift) * strain then return to, tore end
    ---@type integer[]
    local others = {}
    if kind.anywhere then
        for i = 1, #galaxy.systems do others[i] = i end
    else
        for _, l in ipairs(galaxy.systems[to].links) do
            local link = galaxy.links[l]
            others[#others + 1] = link.a == to and link.b or link.a
        end
    end
    for i = #others, 1, -1 do
        if others[i] == game.currentSystemId or others[i] == to then table.remove(others, i) end
    end
    return #others > 0 and others[math.random(#others)] or to, tore
end

---@param game Meridian
---@param offer NavigatorOffer
---@return boolean ok, string|nil reason
function Navigators.lease(game, offer)
    if Navigators.held then return false, "You already have a navigator" end
    if offer.stray then
        if not PlayerWallet:remove(cfg().strays[offer.grade].fee, "A stray's passage") then
            return false, "Not enough credits"
        end
        Navigators.held = { name = offer.name, grade = offer.grade, stray = true }
        Navigators.earned = PlayerWallet.earned
        game:notify(offer.name .. " comes aboard, and asks you not to write the name down.", CALM)
        return true, nil
    end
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
    game:notify(held.stray and held.name .. " is gone before you've finished saying goodbye."
        or held.replacedAt and "Your lease with the Vesperate has ended."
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
    local earned = PlayerWallet.earned - Navigators.earned
    Navigators.earned = PlayerWallet.earned
    local held = Navigators.held
    if not held then return end
    if held.stray then
        local share = math.min(PlayerWallet:get(), math.floor(earned * cfg().strays[held.grade].share))
        if share > 0 then PlayerWallet:remove(share, "The stray's share") end
        return
    end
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
    if held.stray then
        Navigators.held = nil
        local text = held.name .. " went down with the ship. Nobody will come in their place."
        game:notify(text, WARN)
        return text
    end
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
        held = held and {
            name = held.name, grade = held.grade, stray = held.stray, seen = held.seen, replacedAt = held.replacedAt,
        } or nil,
        paidUntil = Navigators.paidUntil,
    }
end

---@param state NavigatorsSave|nil
function Navigators.restore(state)
    Navigators.reset()
    if not state then return end
    local held = state.held
    Navigators.held = held and {
        name = held.name, grade = held.grade, stray = held.stray, seen = held.seen, replacedAt = held.replacedAt,
    } or nil
    Navigators.paidUntil = state.paidUntil
end

return Navigators
