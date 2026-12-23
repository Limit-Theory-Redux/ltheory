local Gatefire = require("Modules.Navigation.Managers.Gatefire")

--- What is done to gates in a war (Config.game.gatefire.raids). Every so
--- often somebody's saboteurs reach a gate between two systems whose owners
--- are at war:
---
---   drained  they spill what is in its tank: it gutters until the Vesperate
---            has filled it again
---   dark     they put it out. Nobody passes either way until it is lit
---            again, which the Vesperate does by itself after a while, or
---            anyone does who brings `relight.units` of gatefire to it. Only
---            where another way round is open, and never two at once
---
--- What happens within `marketEvents.newsRange` jumps of the player is news.
---@class (exact) GateRaids
---@field timer number|nil seconds to the next
---@field reset fun()
---@field targets fun(galaxy: Galaxy): GateRaidTarget[]
---@field canGoDark fun(galaxy: Galaxy, a: integer, b: integer): boolean
---@field strike fun(game: Meridian, r: RNG): GateRaid|nil
---@field update fun(game: Meridian, dt: number)
---@field relightWith fun(game: Meridian, gate: JumpGatePlacement): boolean
---@field relitIn fun(game: Meridian, gate: JumpGatePlacement): number|nil
---@field snapshot fun(): GateRaidsSave
---@field restore fun(state: GateRaidsSave|nil)
local GateRaids = { timer = nil }

--- A gate someone could strike: on `at`'s side, leading to `to`.
---@class (exact) GateRaidTarget
---@field at integer
---@field to integer
---@field by string the raider's polity id

--- A raid that happened.
---@class (exact) GateRaid
---@field at integer
---@field to integer
---@field by string
---@field kind "drained"|"dark"

---@class (exact) GateRaidsSave
---@field timer number|nil
---@field dark GateDark[]

local BAD, GOOD = { 1.0, 0.75, 0.35 }, { 0.55, 0.85, 1.0 }

local function cfg() return Config.game.gatefire.raids end

---@type RNG|nil
local rng = nil

---@param r RNG
---@param range number[]
---@return number
local function between(r, range) return range[1] + (range[2] - range[1]) * r:getUniform() end

function GateRaids.reset()
    GateRaids.timer = nil
    Gatefire.dark = {}
end

--- The gates between systems at war with each other, once for each side.
---@param galaxy Galaxy
---@return GateRaidTarget[]
function GateRaids.targets(galaxy)
    local Polities = require("Modules.NPC.Polities")
    ---@type GateRaidTarget[]
    local out = {}
    for _, link in ipairs(galaxy.links) do
        local a, b = Polities:ownerOf(link.a), Polities:ownerOf(link.b)
        if a and b and Polities:isAtWar(a.id, b.id) and Gatefire.state(link.a, link.b) ~= "dark" then
            out[#out + 1] = { at = link.a, to = link.b, by = b.id }
            out[#out + 1] = { at = link.b, to = link.a, by = a.id }
        end
    end
    return out
end

--- Whether a gate may be put out: none is yet, and there is another way
--- between its two systems.
---@param galaxy Galaxy
---@param a integer
---@param b integer
---@return boolean
function GateRaids.canGoDark(galaxy, a, b)
    if #Gatefire.dark > 0 then return false end
    local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
    return GalaxyGenerator:route(galaxy, a, b, function(from, to)
        return not (from == a and to == b) and not (from == b and to == a)
    end) ~= nil
end

--- News of a gate, for a player near enough to hear it.
---@param game Meridian
---@param systemId integer
---@param text string
---@param color number[]
local function tell(game, systemId, text, color)
    local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
    local jumps = BountyBoard.jumpsBetween(game.galaxy, game.currentSystemId or 1, systemId)
    if jumps and jumps <= Config.game.marketEvents.newsRange then
        require("Modules.Economy.Managers.MarketNews"):post(game, systemId, text, color)
    end
end

--- A raid on one of the gates at war, if there is one.
---@param game Meridian
---@param r RNG
---@return GateRaid|nil
function GateRaids.strike(game, r)
    local galaxy = game.galaxy
    if not galaxy then return nil end
    local targets = GateRaids.targets(galaxy)
    if #targets == 0 then return nil end
    local Polities = require("Modules.NPC.Polities")
    local t = targets[r:getInt(1, #targets)]
    local c = cfg()
    local who = Polities:holderName(t.by)
    local here, there = galaxy.systems[t.at].name, galaxy.systems[t.to].name
    if r:getUniform() < c.darkChance and GateRaids.canGoDark(galaxy, t.at, t.to) then
        local seconds = between(r, c.darkFor)
        Gatefire.putOut(t.at, t.to, (game.simTime or 0) + seconds)
        tell(game, t.at, string.format("%s saboteurs have put out the gate between %s and %s. Nobody passes until it is lit "
            .. "again: about %d minutes.", who, here, there, math.ceil(seconds / 60)), BAD)
        return { at = t.at, to = t.to, by = t.by, kind = "dark" }
    end
    Gatefire.set(t.at, t.to, math.min(Gatefire.fuel(t.at, t.to), Config.game.gatefire.tank * c.drainTo))
    tell(game, t.at, string.format("%s raiders have spilled the gatefire of the gate from %s to %s. It is guttering.",
        who, here, there), BAD)
    return { at = t.at, to = t.to, by = t.by, kind = "drained" }
end

---@param game Meridian
---@param dt number
function GateRaids.update(game, dt)
    local galaxy = game.galaxy
    if not galaxy then return end
    local now = game.simTime or 0
    for i = #Gatefire.dark, 1, -1 do
        local d = Gatefire.dark[i]
        if now >= d.untilTime then
            table.remove(Gatefire.dark, i)
            tell(game, d.a, string.format("The Vesperate has lit the gate between %s and %s again. It is down to its embers.",
                galaxy.systems[d.a].name, galaxy.systems[d.b].name), GOOD)
        end
    end
    rng = rng or RNG.FromTime()
    GateRaids.timer = (GateRaids.timer or between(rng, cfg().every)) - dt
    if GateRaids.timer <= 0 then
        GateRaids.timer = between(rng, cfg().every)
        GateRaids.strike(game, rng)
    end
end

--- Seconds until the Vesperate lights a gate again; nil when it is not out.
---@param game Meridian
---@param gate JumpGatePlacement
---@return number|nil
function GateRaids.relitIn(game, gate)
    local here, there = game.currentSystemId or 1, gate.destination.id
    for _, d in ipairs(Gatefire.dark) do
        if (d.a == here and d.b == there) or (d.a == there and d.b == here) then
            return math.max(0, d.untilTime - (game.simTime or 0))
        end
    end
    return nil
end

--- The player lights a dark gate with gatefire from the hold, and is paid
--- for it. False when there is not enough aboard.
---@param game Meridian
---@param gate JumpGatePlacement
---@return boolean
function GateRaids.relightWith(game, gate)
    local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
    local here, there = game.currentSystemId or 1, gate.destination.id
    local need, id = cfg().relight.units, Gatefire.itemId()
    local hold = PlayerCargo:get()
    if Gatefire.state(here, there) ~= "dark" or hold:count(id) < need then return false end
    hold:remove(id, need)
    Gatefire.light(here, there)
    Gatefire.set(here, there, need)
    require("Modules.Economy.Managers.PlayerWallet"):add(cfg().relight.pay, "gate relit")
    game:notify(string.format("The gate to %s burns again. The Vesperate pays %s.", gate.destination.name,
        require("Modules.Economy.Managers.PlayerWallet").format(cfg().relight.pay)), { 0.45, 0.95, 0.6 })
    return true
end

---@return GateRaidsSave
function GateRaids.snapshot()
    ---@type GateDark[]
    local dark = {}
    for _, d in ipairs(Gatefire.dark) do dark[#dark + 1] = { a = d.a, b = d.b, untilTime = d.untilTime } end
    return { timer = GateRaids.timer, dark = dark }
end

---@param state GateRaidsSave|nil
function GateRaids.restore(state)
    GateRaids.reset()
    if not state then return end
    GateRaids.timer = tonumber(state.timer)
    for _, d in ipairs(state.dark or {}) do Gatefire.putOut(d.a, d.b, d.untilTime, true) end
end

return GateRaids
