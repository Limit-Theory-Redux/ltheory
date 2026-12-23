local Items = require("Shared.Registries.Items")

--- What gates burn (Config.game.gatefire). Every gate holds gatefire in a
--- tank of its own, on its own side: it burns some all the time, and more
--- for each ship it takes, by the ship's size. The Vesperate fills the
--- tanks, the emptiest first, from what the system's lawful stations have
--- on their shelves; the trade hub makes it from Refined Remnant.
---
---   bright     everyone passes
---   guttering  under `guttering` of a tank: tolls double, and capital ships
---              are refused
---   ember      nothing left: as guttering, and the Vesperate's own reserve keeps `emberTraffic`
---              of the freight moving, and large ships queue (`queue` seconds)
---   dark       put out by saboteurs (GateRaids): nobody passes, either way
---
--- The tanks are kept in the system's GalaxyEconomy state, and saved with it.
---@class (exact) Gatefire
---@field State { Bright: "bright", Guttering: "guttering", Ember: "ember", Dark: "dark" }
---@field dark GateDark[] the gates that are out
---@field putOut fun(a: integer, b: integer, untilTime: number, keepFuel: boolean|nil)
---@field light fun(a: integer, b: integer)
---@field needy fun(galaxy: Galaxy|nil, systemId: integer): integer|nil, number
---@field warWeight fun(from: integer, to: integer): number
---@field itemId fun(): integer
---@field gatesOf fun(galaxy: Galaxy|nil, systemId: integer): integer[]
---@field fuel fun(systemId: integer, destId: integer): number
---@field set fun(systemId: integer, destId: integer, units: number)
---@field state fun(systemId: integer, destId: integer): GatefireState
---@field traffic fun(galaxy: Galaxy|nil, systemId: integer): number
---@field passage fun(systemId: integer, destId: integer, size: string|nil)
---@field queueFor fun(systemId: integer, destId: integer, size: string|nil): number
---@field burnRate fun(galaxy: Galaxy|nil, systemId: integer, runsPerHour: number|nil): number
---@field toll fun(systemId: integer, destId: integer, size: string|nil, licensed?: boolean): number|nil
---@field route fun(galaxy: Galaxy, from: integer, to: integer, size: string|nil, licensed?: boolean): integer[]|nil
---@field routeTolls fun(from: integer, route: integer[], size: string|nil, licensed?: boolean): number, integer|nil
---@field linkState fun(link: GalaxyLink): GatefireState
---@field step fun(galaxy: Galaxy|nil, systemId: integer, hours: number, passages: number, draw: GatefireDraw): number
---@field update fun(game: Meridian, dt: number)
local Gatefire = {
    State = { Bright = "bright", Guttering = "guttering", Ember = "ember", Dark = "dark" },
    dark = {},
}

---@alias GatefireState "bright"|"guttering"|"ember"|"dark"

--- A gate that is out, both sides of it, and the game time it is lit again.
---@class (exact) GateDark
---@field a integer
---@field b integer
---@field untilTime number

--- Take up to `units` of gatefire off the system's shelves; returns what
--- there was.
---@alias GatefireDraw fun(units: number): number

local function cfg() return Config.game.gatefire end

--- Gatefire's item id.
---@return integer
function Gatefire.itemId()
    local def = Items:getByName("Gatefire")
    assert(def)
    return def.id
end

--- The systems a system's gates lead to.
---@param galaxy Galaxy|nil
---@param systemId integer
---@return integer[]
function Gatefire.gatesOf(galaxy, systemId)
    ---@type integer[]
    local out = {}
    for _, link in ipairs(galaxy and galaxy.links or {}) do
        if link.a == systemId then out[#out + 1] = link.b elseif link.b == systemId then out[#out + 1] = link.a end
    end
    return out
end

--- The tanks of a system's gates, by where each leads.
---@param systemId integer
---@return table<integer, number>
local function tanksOf(systemId)
    local sys = require("Modules.Economy.Managers.GalaxyEconomy"):system(systemId)
    local tanks = sys.gates
    if not tanks then
        tanks = {}
        sys.gates = tanks
    end
    return tanks
end

--- Units in a gate's tank. A gate nobody has looked at yet holds between
--- half a tank and a full one, the same each time asked.
---@param systemId integer
---@param destId integer
---@return number
function Gatefire.fuel(systemId, destId)
    local tanks = tanksOf(systemId)
    local held = tanks[destId]
    if not held then
        held = cfg().tank * (0.5 + 0.5 * ((systemId * 7 + destId * 13) % 11) / 10)
        tanks[destId] = held
    end
    return held
end

---@param systemId integer
---@param destId integer
---@param units number
function Gatefire.set(systemId, destId, units)
    tanksOf(systemId)[destId] = math.max(0, math.min(cfg().tank, units))
end

---@param systemId integer
---@param destId integer
---@return GatefireState
function Gatefire.state(systemId, destId)
    for _, d in ipairs(Gatefire.dark) do
        if (d.a == systemId and d.b == destId) or (d.a == destId and d.b == systemId) then return "dark" end
    end
    local held = Gatefire.fuel(systemId, destId)
    if held <= 0 then return "ember" end
    return held < cfg().tank * cfg().guttering and "guttering" or "bright"
end

--- Put a gate out, both sides of it, and with nothing left in its tanks.
---@param a integer
---@param b integer
---@param untilTime number
---@param keepFuel boolean|nil leave the tanks as they are (a loaded game)
function Gatefire.putOut(a, b, untilTime, keepFuel)
    Gatefire.light(a, b)
    Gatefire.dark[#Gatefire.dark + 1] = { a = a, b = b, untilTime = untilTime }
    if keepFuel then return end
    Gatefire.set(a, b, 0)
    Gatefire.set(b, a, 0)
end

--- A gate that was out burns again.
---@param a integer
---@param b integer
function Gatefire.light(a, b)
    for i = #Gatefire.dark, 1, -1 do
        local d = Gatefire.dark[i]
        if (d.a == a and d.b == b) or (d.a == b and d.b == a) then table.remove(Gatefire.dark, i) end
    end
end

--- The system's gate shortest of gatefire, if one is low (and not out), and
--- the units it would take.
---@param galaxy Galaxy|nil
---@param systemId integer
---@return integer|nil destId, number units
function Gatefire.needy(galaxy, systemId)
    ---@type integer|nil
    local best
    local units = 0
    for _, destId in ipairs(Gatefire.gatesOf(galaxy, systemId)) do
        local state = Gatefire.state(systemId, destId)
        local short = cfg().tank - Gatefire.fuel(systemId, destId)
        if state ~= "bright" and state ~= "dark" and short > units then best, units = destId, short end
    end
    return best, units
end

--- How much of a polity's weight reaches across a border through its gate:
--- its capital ships can't follow through a low one, and nobody through one
--- that is out.
---@param from integer the attacker's system
---@param to integer
---@return number 0..1
function Gatefire.warWeight(from, to)
    return cfg().war[Gatefire.state(from, to)] or 1
end

--- The share of its usual freight a system's gates let through.
---@param galaxy Galaxy|nil
---@param systemId integer
---@return number share 0..1
function Gatefire.traffic(galaxy, systemId)
    local gates = Gatefire.gatesOf(galaxy, systemId)
    if #gates == 0 then return 1 end
    local open = 0
    for _, destId in ipairs(gates) do
        local state = Gatefire.state(systemId, destId)
        if state == "ember" then
            open = open + cfg().emberTraffic
        elseif state ~= "dark" then
            open = open + 1
        end
    end
    return open / #gates
end

--- A ship goes through a gate.
---@param systemId integer the side it leaves from
---@param destId integer
---@param size string|nil the hull's class ("S", "M", "L" or "C")
function Gatefire.passage(systemId, destId, size)
    local cost = cfg().perPassage
    Gatefire.set(systemId, destId, Gatefire.fuel(systemId, destId) - (cost[size or "M"] or cost.M))
end

--- Seconds a ship waits its turn at a gate before it spools up.
---@param systemId integer
---@param destId integer
---@param size string|nil
---@return number
function Gatefire.queueFor(systemId, destId, size)
    local large = size == "L" or size == "C"
    return large and Gatefire.state(systemId, destId) == "ember" and cfg().queue or 0
end

--- What the Vesperate asks for a passage, in credits; nil when the gate
--- won't take a ship of that size.
---@param systemId integer
---@param destId integer
---@param size string|nil the hull's class
---@param licensed boolean|nil a licensed navigator is aboard (Navigators)
---@return number|nil
function Gatefire.toll(systemId, destId, size, licensed)
    local tolls = cfg().toll
    local state = Gatefire.state(systemId, destId)
    if state == "dark" then return nil end
    local bright = state == "bright"
    local nav = Config.game.navigators
    if size == "C" and not bright then
        return licensed and state == "guttering" and nav.passage or nil
    end
    return (tolls[size or "M"] or tolls.M) * (bright and 1 or cfg().gutteringToll) * (licensed and 1 - nav.tollCut or 1)
end

--- The shortest route by gates that will take a ship of this size; where
--- there is none, the shortest there is (a gate may be fed by the time the
--- ship gets there).
---@param galaxy Galaxy
---@param from integer
---@param to integer
---@param size string|nil
---@param licensed boolean|nil a licensed navigator is aboard
---@return integer[]|nil route the systems after `from`
function Gatefire.route(galaxy, from, to, size, licensed)
    local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
    local refused = false
    local route = GalaxyGenerator:route(galaxy, from, to, function(a, b)
        if Gatefire.toll(a, b, size, licensed) then return true end
        refused = true
        return false
    end)
    if route or not refused then return route end
    return GalaxyGenerator:route(galaxy, from, to)
end

--- What a route costs in tolls as its gates stand, and the first system on
--- it whose gate onward refuses the ship.
---@param from integer
---@param route integer[]
---@param size string|nil
---@param licensed boolean|nil a licensed navigator is aboard
---@return number tolls, integer|nil refusedAt
function Gatefire.routeTolls(from, route, size, licensed)
    local total = 0
    ---@type integer|nil
    local refusedAt
    for _, id in ipairs(route) do
        local toll = Gatefire.toll(from, id, size, licensed)
        if toll then total = total + toll else refusedAt = refusedAt or from end
        from = id
    end
    return total, refusedAt
end

--- A link's state for the map: the worse of its two gates.
---@param link GalaxyLink
---@return GatefireState
function Gatefire.linkState(link)
    local a, b = Gatefire.state(link.a, link.b), Gatefire.state(link.b, link.a)
    if a == "dark" then return "dark" end
    if a == "ember" or b == "ember" then return "ember" end
    return (a == "guttering" or b == "guttering") and "guttering" or "bright"
end

--- Units an hour a system's gates burn, with so many hauler runs an hour.
---@param galaxy Galaxy|nil
---@param systemId integer
---@param runsPerHour number|nil
---@return number
function Gatefire.burnRate(galaxy, systemId, runsPerHour)
    return #Gatefire.gatesOf(galaxy, systemId) * cfg().burnPerHour + (runsPerHour or 0) * cfg().perPassage.L
end

--- A system's gates burn for `hours`, with `passages` haulers through them
--- between them, and are filled from the shelves (`draw`).
---@param galaxy Galaxy|nil
---@param systemId integer
---@param hours number
---@param passages number
---@param draw GatefireDraw
---@return number bought units the Vesperate took
function Gatefire.step(galaxy, systemId, hours, passages, draw)
    local gates = Gatefire.gatesOf(galaxy, systemId)
    if #gates == 0 then return 0 end
    local c = cfg()
    -- What is on the shelves goes in as the fire burns, so a long step
    -- neither empties a supplied gate nor runs on fuel that isn't there
    local each = c.burnPerHour * hours + passages * c.perPassage.L / #gates
    ---@type { dest: integer, short: number }[]
    local want = {}
    for _, destId in ipairs(gates) do
        want[#want + 1] = { dest = destId, short = c.tank - (Gatefire.fuel(systemId, destId) - each) }
    end
    table.sort(want, function(a, b) return a.short > b.short or (a.short == b.short and a.dest < b.dest) end)
    local bought = 0
    -- (it takes time to fill a tank, however much is on the shelves; one
    -- that is out takes none)
    local most = c.fillPerHour * hours
    for _, gate in ipairs(want) do
        local out = Gatefire.state(systemId, gate.dest) == "dark"
        local got = out and 0 or draw(math.min(gate.short, most))
        bought = bought + got
        Gatefire.set(systemId, gate.dest, c.tank - gate.short + got)
    end
    return bought
end

--- Seconds since the live system's gates were last fed
local clock = 0

--- The live system's gates: every `tick` seconds they burn, and take what
--- its stations have made. (Ships count as they pass: `passage`.)
---@param game Meridian
---@param dt number
function Gatefire.update(game, dt)
    clock = clock + dt
    if clock < cfg().tick or not game.currentSystemId then return end
    local hours = clock / 3600
    clock = 0
    local Demand = require("Modules.Economy.Managers.Demand")
    local id = Gatefire.itemId()
    ---@type StationEntity[]
    local stations = {}
    for _, station in ipairs(game.stations or {}) do
        if station:isValid() and not station.isHideout then stations[#stations + 1] = station end
    end
    Gatefire.step(game.galaxy, game.currentSystemId, hours, 0, function(units)
        ---@type number
        local got = 0
        for _, station in ipairs(stations) do
            if got < units then got = got + Demand:draw(station, id, units - got) end
        end
        return got
    end)
    -- The hub keeps some hours of what the gates burn on its shelves
    if stations[1] then
        Demand:note(stations[1], id, Gatefire.burnRate(game.galaxy, game.currentSystemId) * hours, hours)
    end
end

return Gatefire
