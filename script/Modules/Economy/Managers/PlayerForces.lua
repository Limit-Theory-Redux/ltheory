local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Items = require("Shared.Registries.Items")
local OreData = require("Shared.Data.OreData")
local LunarOps = require("Modules.Economy.Managers.LunarOps")
local Gatefire = require("Modules.Navigation.Managers.Gatefire")
local Copy = require("Shared.Copy")

--- The ships and crew that work for the player:
---   * Combat units: drones (launched from an outpost hangar) and hired
---     mercenaries (guard home base, patrol, or escort the player).
---   * Industrial & economic crew: autonomous miners, traders, station crew
---     (adding Workforce hands to their home station), salvagers/harvesters,
---     and Lunar Extraction Crews (a Bakunawa anchored off a home moon).
---
--- Recruited at any docked station or outpost and homed at either an NPC
--- station hangar or a player outpost (up to `maxPerBase` per base). They fly
--- as physical ships when you are in their system, and work on in the
--- background (`workSystem` / `workOffscreen`, every payday, a cycle at a time
--- from their system's own belts) while you are in another. Permanent loss if
--- destroyed by pirates.
--- What a game saves of the player's ships.
---@class (exact) PlayerForcesSave
---@field units PlayerUnit[]
---@field nextId integer
---@field paidUntil number
---@field owed number

---@class (exact) PlayerForceKindConfig
---@field item? string
---@field role? string
---@field label? string
---@field hireCost? number
---@field wagePerHour? number
---@field cycleSeconds? number
---@field unitsPerCycle? integer
---@field profitPerCycle? number
---@field supplyBudget? number
---@field maxJumps? integer
---@field travelPerJump? number
---@field hull? string
---@field tool? string
---@field description? string

---@class (exact) PlayerForces
---@field galaxy Galaxy|nil
---@field liveSystemId integer|nil
---@field units table<integer, PlayerUnit>
---@field nextId integer
---@field paidUntil number
---@field owed number
---@field Kind { Drone: string, Mercenary: string, Miner: string, Trader: string, Worker: string, Harvester: string, Lunar: string }
---@field Order { Guard: string, Patrol: string, Escort: string, Deposit: string, Sell: string, Work: string }
---@field HIREABLE_ORDER string[]
---@field isCombat fun(kind: string): boolean
---@field isValidKind fun(kind: string): boolean
---@field configOf fun(kind: string): PlayerForceKindConfig|nil
---@field roleOf fun(kind: string): string
---@field defaultOrder fun(kind: string): string
---@field validOrder fun(kind: string, order: string): boolean
---@field maxPerBase fun(): integer
---@field unitWage fun(unit: PlayerUnit): number
---@field recordLedger fun(unit: PlayerUnit|nil, now: number, kind: string, text: string, credits?: number, units?: integer, estValue?: number)
---@field unitNetPerHour fun(unit: PlayerUnit, now: number): number
---@field gearOf fun(kind: string): ItemDefinition[]
---@field returnGear fun(unit: PlayerUnit): integer
---@field worksUnseen fun(unit: PlayerUnit): boolean
---@field harvestableIn fun(systemId: integer): integer[], boolean
---@field around fun(systemId: integer, jumps: integer): { id: integer, jumps: integer }[]
---@field harvestSite fun(unit: PlayerUnit): integer, integer
---@field route fun(unit: PlayerUnit)
---@field dangerOf fun(unit: PlayerUnit): integer
---@field ambushChance fun(hostility: integer): number
---@field isAway fun(unit: PlayerUnit): boolean
local PlayerForces = {
    --- The galaxy's map, set by the game (harvesters' trips out)
    ---@type Galaxy|nil
    galaxy = nil,
    --- The system the player is in, as of the last background pass
    ---@type integer|nil
    liveSystemId = nil,
    ---@type table<integer, PlayerUnit>
    units = {},
    nextId = 1,
    -- Game time up to which wages have been paid
    paidUntil = 0,
    owed = 0,
}

---@class (exact) PlayerUnitLedgerEntry
---@field time number simTime of the event
---@field kind string "sale" | "deposit" | "trade" | "buy" | "shift" | "wage"
---@field text string human-readable description
---@field credits number signed cash delta (+earned, -spent/wage, 0 for deposit/shift)
---@field units integer|nil cargo units involved
---@field value number|nil estimated credit value of deposited cargo

---@class (exact) PlayerUnit
---@field id integer
---@field kind string one of PlayerForces.Kind
---@field name string
---@field systemId integer
---@field homeKey string station/outpost key ("<sys>:<idx>" or "p:<id>")
---@field order string one of PlayerForces.Order
---@field hull number|nil last seen hull
---@field shield number|nil last seen shield
---@field earned number|nil lifetime credits earned for player
---@field wagesPaid number|nil lifetime wages deducted for this unit
---@field depositedValue number|nil estimated credit value of lifetime cargo deposited into storage
---@field hiredAt number|nil simTime when unit was hired
---@field delivered number|nil lifetime cargo units deposited into home hangar
---@field cycles integer|nil lifetime completed work cycles
---@field lastTick number|nil simTime of last credited cycle / live presence
---@field ledger PlayerUnitLedgerEntry[]|nil recent activity ledger (oldest to newest, capped)
---@field focus integer|nil the item a Crew chief sent it after (Logistics)
---@field chiefOrder string|nil its own order, while a Crew chief has it depositing
---@field awaySystemId integer|nil a harvester working another system than its home's
---@field awayJumps integer|nil how far that is
---@field ward integer|nil the crew a Security chief has this warship escort

PlayerForces.Kind = {
    Drone     = "drone",
    Mercenary = "mercenary",
    Miner     = "miner",
    Trader    = "trader",
    Worker    = "worker",
    Harvester = "harvester",
    Lunar     = "lunar",
}

PlayerForces.Order = {
    Guard   = "guard",
    Patrol  = "patrol",
    Escort  = "escort",
    Deposit = "deposit", -- Miners/Harvesters: deposit into home hangar; Traders: supply home factory inputs
    Sell    = "sell",    -- Miners/Harvesters: auto-sell for credits; Traders: arbitrage for profit
    Work    = "work",    -- Station Crew: work shifts at home station (+1 Workforce hand)
}

PlayerForces.HIREABLE_ORDER = {
    PlayerForces.Kind.Miner,
    PlayerForces.Kind.Trader,
    PlayerForces.Kind.Worker,
    PlayerForces.Kind.Harvester,
    PlayerForces.Kind.Lunar,
    PlayerForces.Kind.Mercenary,
}

local function cfg()
    return Config.game.forces
end

---@param kind string
---@return boolean
function PlayerForces.isCombat(kind)
    return kind == PlayerForces.Kind.Drone or kind == PlayerForces.Kind.Mercenary
end

---@param kind string
---@return boolean
function PlayerForces.isValidKind(kind)
    for _, v in pairs(PlayerForces.Kind) do
        if v == kind then return true end
    end
    return false
end

---@param kind string
---@return PlayerForceKindConfig|nil
function PlayerForces.configOf(kind)
    local c = cfg()
    local v = c and c[kind] or nil
    return type(v) == "table" and v or nil
end

---@param kind string
---@return string
function PlayerForces.roleOf(kind)
    local kc = PlayerForces.configOf(kind)
    return (kc and kc.role) or "hiredMercenary"
end

---@param kind string
---@return string
function PlayerForces.defaultOrder(kind)
    if PlayerForces.isCombat(kind) then return PlayerForces.Order.Guard end
    if kind == PlayerForces.Kind.Trader then return PlayerForces.Order.Sell end
    if kind == PlayerForces.Kind.Worker then return PlayerForces.Order.Work end
    return PlayerForces.Order.Deposit
end

---@param kind string
---@param order string
---@return boolean
function PlayerForces.validOrder(kind, order)
    local O = PlayerForces.Order
    if PlayerForces.isCombat(kind) then
        return order == O.Guard or order == O.Patrol or order == O.Escort
    elseif kind == PlayerForces.Kind.Worker then
        return order == O.Work
    else
        return order == O.Deposit or order == O.Sell
    end
end

--- A new game: nobody.
function PlayerForces:reset()
    self.units = {}
    self.nextId = 1
    self.paidUntil = 0
    self.owed = 0
end

---@param id integer
---@return PlayerUnit|nil
function PlayerForces:get(id)
    return self.units[id]
end

--- All units, sorted by id.
---@return PlayerUnit[]
function PlayerForces:all()
    ---@type PlayerUnit[]
    local list = {}
    for _, unit in pairs(self.units) do list[#list + 1] = unit end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

--- Units of one star system, by id.
---@param systemId integer
---@return PlayerUnit[]
function PlayerForces:inSystem(systemId)
    ---@type PlayerUnit[]
    local list = {}
    for _, unit in pairs(self.units) do
        if unit.systemId == systemId then list[#list + 1] = unit end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

--- Units whose home is one station or outpost.
---@param key string
---@return PlayerUnit[]
function PlayerForces:homedAt(key)
    ---@type PlayerUnit[]
    local list = {}
    for _, unit in pairs(self.units) do
        if unit.homeKey == key then list[#list + 1] = unit end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

--- Maximum units per station or outpost.
---@return integer
function PlayerForces.maxPerBase()
    local c = cfg()
    return (c and (c.maxPerBase or c.maxPerOutpost)) or 6
end

--- How many more units a station or outpost may be home to.
---@param key string
---@return integer
function PlayerForces:room(key)
    return math.max(0, PlayerForces.maxPerBase() - #self:homedAt(key))
end

--- Hourly wage of one unit (0 for drones).
---@param unit PlayerUnit
---@return number
function PlayerForces.unitWage(unit)
    local kc = unit and PlayerForces.configOf(unit.kind)
    return (kc and kc.wagePerHour) or 0
end

--- Total wages per game hour across all hired units.
---@return number
function PlayerForces:wageBill()
    local total = 0
    for _, unit in pairs(self.units) do
        total = total + PlayerForces.unitWage(unit)
    end
    return total
end

---@param self PlayerForces
---@param kind string
---@param systemId integer
---@param homeKey string
---@param now number|nil
---@return PlayerUnit
local function newUnit(self, kind, systemId, homeKey, now)
    local id = self.nextId
    self.nextId = id + 1
    local kc = PlayerForces.configOf(kind)
    local label = (kc and kc.label) or (kind == PlayerForces.Kind.Drone and "Drone" or "Crew")
    local unit = {
        id = id,
        kind = kind,
        name = string.format("%s %d", label, id),
        systemId = systemId,
        homeKey = homeKey,
        order = PlayerForces.defaultOrder(kind),
        earned = 0,
        wagesPaid = 0,
        depositedValue = 0,
        hiredAt = now or 0,
        delivered = 0,
        cycles = 0,
        lastTick = now or 0,
        ledger = {},
    }
    self.units[id] = unit
    return unit
end

local MAX_LEDGER_ENTRIES = 24

--- Record an activity or payroll entry on a unit's ledger (capped ring buffer).
--- Consecutive wage deductions are coalesced so payroll ticks don't push out
--- sales and cargo deliveries.
---@param unit PlayerUnit|nil
---@param now number simTime
---@param kind string "sale" | "deposit" | "trade" | "buy" | "shift" | "wage"
---@param text string
---@param credits number|nil
---@param units integer|nil
---@param estValue number|nil
function PlayerForces.recordLedger(unit, now, kind, text, credits, units, estValue)
    if not unit then return end
    if not unit.ledger then unit.ledger = {} end
    local cr = credits or 0
    local val = estValue or 0
    if kind == "deposit" and val > 0 then
        unit.depositedValue = (unit.depositedValue or 0) + val
    end
    local n = #unit.ledger
    if kind == "wage" and n > 0 and unit.ledger[n].kind == "wage" then
        local prev = unit.ledger[n]
        prev.time = now or prev.time or 0
        prev.credits = (prev.credits or 0) + cr
        prev.text = text
        return
    end
    unit.ledger[n + 1] = {
        time = now or 0,
        kind = kind,
        text = text,
        credits = cr,
        units = units,
        value = val > 0 and val or nil,
    }
    while #unit.ledger > MAX_LEDGER_ENTRIES do
        table.remove(unit.ledger, 1)
    end
end

--- Estimated net credits/hr for one unit (earnings minus wages over tenure).
---@param unit PlayerUnit
---@param now number current simTime (seconds)
---@return number
function PlayerForces.unitNetPerHour(unit, now)
    local wage = PlayerForces.unitWage(unit)
    local earned = unit.earned or 0
    local paid = unit.wagesPaid or 0
    local elapsedSec = math.max(0, (now or 0) - (unit.hiredAt or 0))
    if earned <= 0 and paid <= 0 then
        return -wage
    end
    local hours = math.max(0.08, elapsedSec / 3600)
    return (earned - paid) / hours
end

--- Fleet-wide net credits/hr across all hired units.
---@param now number current simTime (seconds)
---@return number
function PlayerForces:fleetNetPerHour(now)
    local total = 0
    for _, unit in pairs(self.units) do
        total = total + PlayerForces.unitNetPerHour(unit, now)
    end
    return total
end

--- Launch a drone at an outpost. The caller has taken the drone item out of
--- the hangar.
---@param systemId integer
---@param homeKey string
---@return PlayerUnit|nil unit, string|nil reason
function PlayerForces:launchDrone(systemId, homeKey)
    if self:room(homeKey) < 1 then return nil, "this base has all the crew/ships it can berth" end
    return newUnit(self, PlayerForces.Kind.Drone, systemId, homeKey, 0)
end

--- Hire a crew member or mercenary at a station or outpost: one-time hire fee
--- now, hourly wage from now on.
---@param kind string one of PlayerForces.HIREABLE_ORDER
---@param systemId integer
---@param homeKey string
---@param now number game time
---@return PlayerUnit|nil unit, string|nil reason
function PlayerForces:hire(kind, systemId, homeKey, now)
    if not PlayerForces.isValidKind(kind) or kind == PlayerForces.Kind.Drone then
        return nil, "unknown crew role"
    end
    if self:room(homeKey) < 1 then
        return nil, "this base has all the crew/ships it can berth"
    end
    local kc = PlayerForces.configOf(kind)
    local fee = (kc and kc.hireCost) or 5000
    local gear = PlayerForces.gearOf(kind)
    local hangar = #gear > 0 and require("Modules.Economy.Managers.PlayerFactories"):hangar(homeKey)
    if hangar then
        for _, def in ipairs(gear) do
            if hangar:count(def.id) < 1 then
                return nil, string.format("needs %s %s in this station's storage",
                    Copy.indefiniteArticle(def.displayName), def.displayName)
            end
        end
    end
    local moons = kind == PlayerForces.Kind.Lunar and LunarOps.mineralsIn(systemId)
    if moons and #moons == 0 then
        return nil, "this system has no moons to cut"
    end
    if not PlayerWallet:remove(fee, (kc and kc.label or kind) .. " hired") then
        return nil, "not enough credits for the hire fee"
    end
    if hangar then
        for _, def in ipairs(gear) do hangar:remove(def.id, 1) end
    end
    -- Settle accrued wages before adding a new earner
    if (self.paidUntil or 0) < (now or 0) then self:payWages(now or 0) end
    return newUnit(self, kind, systemId, homeKey, now or 0)
end

--- What a crew takes out of storage to be hired, and gives back when
--- dismissed: a Lunar Extraction Crew its Bakunawa Hull and Lunar Lance.
---@param kind string
---@return ItemDefinition[]
function PlayerForces.gearOf(kind)
    local kc = PlayerForces.configOf(kind)
    ---@type ItemDefinition[]
    local gear = {}
    for _, name in ipairs({ kc and kc.hull, kc and kc.tool }) do
        local def = Items:getByName(name)
        if def then gear[#gear + 1] = def end
    end
    return gear
end

--- A crew leaving the player's service leaves what it was hired with
--- (`gearOf`) in its home station's storage, as far as there is room.
---@param unit PlayerUnit
---@return integer returned
function PlayerForces.returnGear(unit)
    local gear = PlayerForces.gearOf(unit.kind)
    if #gear == 0 then return 0 end
    local hangar = require("Modules.Economy.Managers.PlayerFactories"):hangar(unit.homeKey)
    local n = 0
    for _, def in ipairs(gear) do n = n + hangar:add(def.id, 1) end
    return n
end

--- Whether a crew's work is always settled in the background, even in the
--- system the player is in: a Lunar Extraction Crew's ship stays anchored
--- off its moon, its deliveries shuttled home.
---@param unit PlayerUnit
---@return boolean
function PlayerForces.worksUnseen(unit)
    return unit.kind == PlayerForces.Kind.Lunar
end

--- Backwards-compatible helper for hiring a mercenary.
---@param systemId integer
---@param homeKey string
---@param now number game time
---@return PlayerUnit|nil unit, string|nil reason
function PlayerForces:hireMercenary(systemId, homeKey, now)
    return self:hire(PlayerForces.Kind.Mercenary, systemId, homeKey, now)
end

--- Reassign a unit's home station/outpost (respects per-base berth cap).
---@param id integer
---@param systemId integer
---@param homeKey string
---@return boolean ok, string|nil reason
function PlayerForces:setHome(id, systemId, homeKey)
    local unit = self.units[id]
    if not unit then return false, "unit not found" end
    if unit.homeKey == homeKey and unit.systemId == systemId then return true end
    if self:room(homeKey) < 1 then return false, "target base has no free berths" end
    unit.systemId = systemId
    unit.homeKey = homeKey
    return true
end

--- Take a unit off the books (dismissed, recalled, or destroyed).
---@param id integer
function PlayerForces:remove(id)
    self.units[id] = nil
end

--- Units assigned to escort the player ship (they follow across jumps).
---@return PlayerUnit[]
function PlayerForces:escorts()
    ---@type PlayerUnit[]
    local list = {}
    for _, unit in pairs(self.units) do
        if unit.order == PlayerForces.Order.Escort then list[#list + 1] = unit end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

---@param id integer
---@param order string
---@return boolean changed
function PlayerForces:setOrder(id, order)
    local unit = self.units[id]
    if unit and PlayerForces.validOrder(unit.kind, order) then
        unit.order = order
        return true
    end
    return false
end

--- Pay all hired crew & mercenaries for game time elapsed since last pay,
--- dismissing the most recently hired if credits run dry.
---@param now number game time (seconds)
---@return { text: string, alert?: string }[] events
---@return integer[] left
function PlayerForces:payWages(now)
    ---@type { text: string, alert?: string }[]
    local events = {}
    ---@type integer[]
    local left = {}
    local elapsed = now - (self.paidUntil or 0)
    if elapsed <= 0 then
        self.paidUntil = now
        return events, left
    end
    self.paidUntil = now
    ---@type { unit: PlayerUnit, wage: number }[]
    local earners = {}
    local totalPerHour = 0
    for _, unit in pairs(self.units) do
        local w = PlayerForces.unitWage(unit)
        if w > 0 then
            earners[#earners + 1] = { unit = unit, wage = w }
            totalPerHour = totalPerHour + w
        end
    end
    if #earners == 0 or totalPerHour <= 0 then return events, left end
    table.sort(earners, function(a, b) return a.unit.id < b.unit.id end)
    -- Whole credits: the fraction rides on to the next payday
    self.owed = (self.owed or 0) + totalPerHour * elapsed / 3600
    local due = math.floor(self.owed)
    if due <= 0 then return events, left end
    if PlayerWallet:remove(due, "Crew & mercenary wages") then
        for _, entry in ipairs(earners) do
            local share = due * (entry.wage / totalPerHour)
            entry.unit.wagesPaid = (entry.unit.wagesPaid or 0) + share
            PlayerForces.recordLedger(entry.unit, now, "wage", "Wages paid", -share)
        end
        self.owed = self.owed - due
        return events, left
    end
    -- Not enough: pay who can be paid, longest-serving first
    local scale = self.owed / totalPerHour
    for _, entry in ipairs(earners) do
        local share = math.max(1, math.ceil(entry.wage * scale))
        if PlayerWallet:remove(share, "Crew wages") then
            entry.unit.wagesPaid = (entry.unit.wagesPaid or 0) + share
            PlayerForces.recordLedger(entry.unit, now, "wage", "Wages paid", -share)
        else
            PlayerForces.returnGear(entry.unit)
            self.units[entry.unit.id] = nil
            left[#left + 1] = entry.unit.id
            events[#events + 1] = {
                text = string.format("%s left your service: their wages went unpaid.", entry.unit.name),
            }
        end
    end
    self.owed = 0
    return events, left
end

------------------------------------------------------------------------------
-- Offscreen Background Catch-Up
------------------------------------------------------------------------------

local HARVEST_POOL_BY_TIER = {
    [0] = { "Hull Scrap", "Nitrogen", "Helium" },
    [1] = { "Hull Scrap", "Salvaged Electronics", "Nitrogen", "Helium" },
    [2] = { "Hull Scrap", "Salvaged Electronics", "Nitrogen", "Helium", "Encrypted Field Array" },
    [3] = { "Salvaged Electronics", "Encrypted Field Array", "Proton Condensate", "Xenon Gas", "Radioactive Isotopes" },
    [4] = { "Salvaged Electronics", "Proton Condensate", "Xenon Gas", "Fullerene Vapor", "Higgs Condensate" },
}

--- The ore an offscreen miner brings in: one of its system's own belt ores
--- (GalaxyEconomy keeps them), else a tier-appropriate one.
---@param systemId integer
---@param hostility integer
---@param seed integer
---@return ItemDefinition|nil
local function pickOffscreenOre(systemId, hostility, seed)
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local sys = GalaxyEconomy.systems and GalaxyEconomy.systems[systemId]
    local ids = sys and sys.oreIds
    if ids and #ids > 0 then
        return Items:getDefinition(ids[(math.abs(math.floor(seed)) % #ids) + 1])
    end
    ---@type OreEntry[]
    local list = {}
    for _, ore in ipairs(OreData.fallback()) do
        if OreData.allowedAtHostility(ore.id, hostility, ore.minHostility, ore.maxHostility) then
            list[#list + 1] = ore
        end
    end
    if #list == 0 then list = OreData.fallback() end
    local idx = (math.abs(math.floor(seed)) % #list) + 1
    return Items:getDefinition(list[idx].id)
end

local SALVAGE = { ["Hull Scrap"] = true, ["Salvaged Electronics"] = true, ["Encrypted Field Array"] = true }

--- A system's danger level and seed, from the galaxy's map.
---@param systemId integer
---@return integer hostility, GameSeed seed
local function systemOf(systemId)
    local sys = PlayerForces.galaxy and PlayerForces.galaxy.systems and PlayerForces.galaxy.systems[systemId]
    return sys and sys.hostility or 1, sys and sys.seed or 42
end

--- What a harvester can bring in in a system: its gas fields' and radiation
--- vents' yields (ExplorationData.survey: known from anywhere), and the
--- salvage of its danger level.
---@param systemId integer
---@return integer[] ids, boolean gas whether it has a gas field
function PlayerForces.harvestableIn(systemId)
    local h, seed = systemOf(systemId)
    ---@type integer[]
    local ids = {}
    ---@type table<integer, boolean>
    local seen = {}
    local gas = false
    ---@param def ItemDefinition|nil
    local function add(def)
        if def and def.id and not seen[def.id] then
            seen[def.id] = true
            ids[#ids + 1] = def.id
        end
    end
    -- (a zone type names its yields: ExplorationData.zones)
    for _, zone in ipairs(require("Shared.Data.ExplorationData").survey(seed, systemId, h)) do
        if zone.kind == "gas" then gas = true end
        -- (a harvester has no harrow)
        if zone.kind ~= "rift" then
            if zone.type.item then add(Items:getByName(zone.type.item)) end
            if zone.type.secondary then add(Items:getByName(zone.type.secondary)) end
        end
    end
    for _, name in ipairs(HARVEST_POOL_BY_TIER[math.max(0, math.min(4, h))] or HARVEST_POOL_BY_TIER[1]) do
        if SALVAGE[name] then add(Items:getByName(name)) end
    end
    return ids, gas
end

--- The systems within `jumps` of one, nearest first: `{ id, jumps }`.
---@param systemId integer
---@param jumps integer
---@return { id: integer, jumps: integer }[]
function PlayerForces.around(systemId, jumps)
    ---@type table<integer, integer[]>
    local links = {}
    for _, link in pairs(PlayerForces.galaxy and PlayerForces.galaxy.links or {}) do
        links[link.a] = links[link.a] or {}
        links[link.b] = links[link.b] or {}
        if Gatefire.linkState(link) ~= "dark" then
            table.insert(links[link.a], link.b)
            table.insert(links[link.b], link.a)
        end
    end
    local out, seen, head = { { id = systemId, jumps = 0 } }, { [systemId] = true }, 1
    while head <= #out do
        local at = out[head]
        head = head + 1
        if at.jumps < jumps then
            local next = links[at.id] or {}
            table.sort(next)
            for _, id in ipairs(next) do
                if not seen[id] then
                    seen[id] = true
                    out[#out + 1] = { id = id, jumps = at.jumps + 1 }
                end
            end
        end
    end
    return out
end

--- Where a harvester works: at home, unless home has nothing for it (no
--- gas field, or not what a Crew chief sent it after); then the nearest
--- system within reach that has.
---@param unit PlayerUnit
---@return integer systemId, integer jumps
function PlayerForces.harvestSite(unit)
    local kc = PlayerForces.configOf(PlayerForces.Kind.Harvester)
    for _, sys in ipairs(PlayerForces.around(unit.systemId, (kc and kc.maxJumps) or 2)) do
        local ids, gas = PlayerForces.harvestableIn(sys.id)
        if unit.focus then
            for _, id in ipairs(ids) do
                if id == unit.focus then return sys.id, sys.jumps end
            end
        elseif gas then
            return sys.id, sys.jumps
        end
    end
    return unit.systemId, 0
end

--- Send a harvester where it should work (`harvestSite`).
---@param unit PlayerUnit
function PlayerForces.route(unit)
    if unit.kind ~= PlayerForces.Kind.Harvester then return end
    local site, jumps = PlayerForces.harvestSite(unit)
    if site ~= unit.systemId then
        unit.awaySystemId, unit.awayJumps = site, jumps
    else
        unit.awaySystemId, unit.awayJumps = nil, nil
    end
end

--- The danger level of where a unit works.
---@param unit PlayerUnit
---@return integer
function PlayerForces.dangerOf(unit)
    return (systemOf(unit.awaySystemId or unit.systemId))
end

--- The chance a work cycle at a danger level is ambushed off-screen.
---@param hostility integer
---@return number
function PlayerForces.ambushChance(hostility)
    return cfg().ambush[math.max(0, math.min(4, hostility))] or 0
end

--- A repeatable roll in [0, 1) for a unit's cycle (off-screen work is
--- settled the same way however often it is settled).
---@param unitId integer
---@param cycle integer
---@param salt integer
---@return number
local function roll(unitId, cycle, salt)
    local v = math.sin(unitId * 12.9898 + cycle * 78.233 + salt * 37.719) * 43758.5453
    return v - math.floor(v)
end

--- Whether a unit is working away from its home system (so not flying there).
---@param unit PlayerUnit
---@return boolean
function PlayerForces.isAway(unit)
    return unit.awaySystemId ~= nil
end

--- Pick a deterministic tier-appropriate salvage/gas item for an offscreen harvester.
---@param hostility number|nil
---@param seed number
---@return ItemDefinition|nil
local function pickOffscreenHarvest(hostility, seed)
    local h = math.max(0, math.min(4, math.floor(hostility or 1)))
    local names = HARVEST_POOL_BY_TIER[h] or HARVEST_POOL_BY_TIER[1]
    for offset = 0, #names - 1 do
        local name = names[((math.abs(math.floor(seed)) + offset) % #names) + 1]
        local def = Items:getByName(name)
        if def then return def end
    end
    return Items:getByName("Hull Scrap") or Items:getByName("Steel")
end

--- Mark live workers in `systemId` as up to date: they work as ships there
--- (not a harvester working elsewhere).
---@param systemId integer
---@param now number
function PlayerForces:markLive(systemId, now)
    for _, unit in pairs(self.units) do
        if unit.systemId == systemId and not PlayerForces.isCombat(unit.kind) and not PlayerForces.isAway(unit)
            and not PlayerForces.worksUnseen(unit) then
            unit.lastTick = now
        end
    end
end

--- The work of the non-combat crew homed in `systemId` while it is not
--- simulated: whole cycles since `unit.lastTick` (run every payday, so this
--- is never more than a payday's worth; the part of a cycle left over
--- carries).
---@param systemId integer
---@param now number
---@return { text: string, alert?: string }[] events
function PlayerForces:workSystem(systemId, now)
    ---@type PlayerUnit[]
    local list = {}
    for _, unit in ipairs(self:inSystem(systemId)) do
        if not PlayerForces.isAway(unit) then list[#list + 1] = unit end
    end
    return self:workUnits(list, now)
end

---@class (exact) OffscreenLedgerEntry
---@field key string
---@field ledger GalaxyLedger
---@field jumps integer

local MAX_TRADE_LEDGERS = 10
local MAX_ITEMS_PER_LEDGER = 32
local MAX_OFFSCREEN_CARGO = 32
local MAX_TRADE_CYCLES_PER_TICK = 6

--- Index all non-hideout, non-embargoed GalaxyEconomy ledgers by systemId,
--- sorted deterministically by station key within each system.
---@return table<integer, OffscreenLedgerEntry[]>
local function buildEligibleLedgerIndex()
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
    ---@type table<integer, OffscreenLedgerEntry[]>
    local bySystem = {}
    for key, ledger in pairs(GalaxyEconomy.stations) do
        if ledger.systemId and not ledger.isHideout and not MarketSystem.playerRates(key).embargo then
            local list = bySystem[ledger.systemId]
            if not list then
                list = {}
                bySystem[ledger.systemId] = list
            end
            list[#list + 1] = { key = key, ledger = ledger, jumps = 0 }
        end
    end
    for _, list in pairs(bySystem) do
        table.sort(list, function(a, b) return a.key < b.key end)
    end
    return bySystem
end

--- Compute realistic per-cycle yield aligned with GameConfig forces limits.
---@param basePerCycle number
---@param bonus number
---@param cycles integer
---@return integer
local function cappedCycleUnits(basePerCycle, bonus, cycles)
    local maxPerCycle = math.min(MAX_OFFSCREEN_CARGO, math.ceil(basePerCycle * 1.5))
    local perCycle = math.min(maxPerCycle, math.floor(basePerCycle * (1 + bonus)))
    return math.max(0, perCycle * cycles)
end

--- Price an offscreen extracted item against local GalaxyEconomy ledgers and
--- MarketEvents:factor instead of flat equilibrium * riskMult. Returns the
--- unit price and the local ledger (if any) to absorb sold stock.
---@param ledgerIndex table<integer, OffscreenLedgerEntry[]>
---@param systemId integer
---@param homeKey string|nil
---@param itemDef ItemDefinition
---@param hostility integer
---@param fallbackBase number
---@param now number
---@return integer unitPrice, GalaxyLedger|nil sellLedger
local function offscreenSaleQuote(ledgerIndex, systemId, homeKey, itemDef, hostility, fallbackBase, now)
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local MarketEvents = require("Modules.Economy.Managers.MarketEvents")
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local itemId = itemDef.id
    local entries = ledgerIndex[systemId]
    ---@type GalaxyLedger|nil
    local chosenLedger = nil
    local chosenPrice = 0
    if entries then
        for _, entry in ipairs(entries) do
            if entry.key == homeKey then
                chosenLedger = entry.ledger
                chosenPrice = GalaxyEconomy.ledgerPrice(entry.ledger, itemId)
                break
            end
            local p = GalaxyEconomy.ledgerPrice(entry.ledger, itemId)
            if p > chosenPrice then
                chosenLedger = entry.ledger
                chosenPrice = p
            end
        end
    end
    if chosenLedger and chosenPrice > 0 then
        local eventAtNow = MarketEvents:factor(systemId, itemId, now)
        local eventCurrent = MarketEvents:factor(systemId, itemId)
        if eventCurrent > 0 and eventAtNow ~= eventCurrent then
            chosenPrice = chosenPrice * (eventAtNow / eventCurrent)
        end
        return math.max(1, math.floor(chosenPrice + 0.5)), chosenLedger
    end
    local base = itemDef.startEquilibriumPrice or fallbackBase
    local frontier = StationTradeSystem.frontierPriceFactor(hostility, false, itemDef)
    local eventFactor = MarketEvents:factor(systemId, itemId, now)
    return math.max(1, math.floor(base * frontier * eventFactor + 0.5)), nil
end

--- Execute bounded GalaxyEconomy-coupled arbitrage for an offscreen trader
--- across non-hideout, non-embargoed station ledgers in `systemId` or 1-jump
--- neighbors, updating ledger stock on each executed cycle.
---@param ledgerIndex table<integer, OffscreenLedgerEntry[]>
---@param aroundCache table<integer, { id: integer, jumps: integer }[]>
---@param systemId integer
---@param cycles integer
---@param kc table<string, unknown>|nil
---@param profitScale number
---@return integer totalProfit, integer totalUnits, string|nil lastItemName
local function runOffscreenTrade(ledgerIndex, aroundCache, systemId, cycles, kc, profitScale)
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local reach = aroundCache[systemId]
    if not reach then
        reach = PlayerForces.around(systemId, 1)
        aroundCache[systemId] = reach
    end
    ---@type OffscreenLedgerEntry[]
    local entries = {}
    for _, sys in ipairs(reach) do
        local list = ledgerIndex[sys.id]
        if list then
            for _, entry in ipairs(list) do
                if #entries >= MAX_TRADE_LEDGERS then break end
                entries[#entries + 1] = { key = entry.key, ledger = entry.ledger, jumps = sys.jumps }
            end
        end
        if #entries >= MAX_TRADE_LEDGERS then break end
    end
    if #entries < 2 then return 0, 0, nil end

    local cfgProfit = (kc and kc.profitPerCycle --[[@as number|nil]]) or 2400
    local cfgBudget = (kc and kc.supplyBudget --[[@as number|nil]]) or 4500
    local maxProfitPerCycle = math.max(1, math.floor(cfgProfit * profitScale))
    local budget = math.max(1, math.floor(cfgBudget * profitScale))
    local totalProfit = 0
    local totalUnits = 0
    ---@type string|nil
    local lastItemName = nil
    local runs = math.min(cycles, MAX_TRADE_CYCLES_PER_TICK)

    for _ = 1, runs do
        local bestProfit = 0
        local bestQty = 0
        ---@type integer|nil
        local bestItemId = nil
        ---@type GalaxyLedger|nil
        local bestSrc = nil
        ---@type GalaxyLedger|nil
        local bestDst = nil

        for _, src in ipairs(entries) do
            local checked = 0
            for itemId, rawUnits in pairs(src.ledger.stock) do
                if checked >= MAX_ITEMS_PER_LEDGER then break end
                local srcUnits = math.floor(rawUnits or 0)
                if srcUnits >= 2 and src.ledger.target[itemId] then
                    checked = checked + 1
                    local _, ask = GalaxyEconomy:quote(src.ledger, itemId)
                    if ask and ask > 0 and ask <= budget then
                        for _, dst in ipairs(entries) do
                            if dst ~= src and dst.ledger.target[itemId] then
                                local bid = GalaxyEconomy:quote(dst.ledger, itemId)
                                local minRatio = (src.jumps > 0 or dst.jumps > 0) and 1.05 or 1.0
                                if bid and bid > ask * minRatio then
                                    local dstTarget = dst.ledger.target[itemId] or 0
                                    local dstStock = dst.ledger.stock[itemId] or 0
                                    local dstWant = math.floor(dstTarget * 1.5 - dstStock)
                                    if dstWant >= 1 then
                                        local qty = math.min(
                                            MAX_OFFSCREEN_CARGO,
                                            math.floor(srcUnits * 0.4),
                                            dstWant,
                                            math.floor(budget / ask)
                                        )
                                        if qty >= 1 then
                                            local profit = math.min(maxProfitPerCycle, math.floor((bid - ask) * qty))
                                            if profit > bestProfit then
                                                bestProfit = profit
                                                bestQty = qty
                                                bestItemId = itemId
                                                bestSrc = src.ledger
                                                bestDst = dst.ledger
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        if bestProfit <= 0 or not bestItemId or not bestSrc or not bestDst then break end
        bestSrc.stock[bestItemId] = math.max(0, (bestSrc.stock[bestItemId] or 0) - bestQty)
        bestDst.stock[bestItemId] = (bestDst.stock[bestItemId] or 0) + bestQty
        totalProfit = totalProfit + bestProfit
        totalUnits = totalUnits + bestQty
        local def = Items:getDefinition(bestItemId)
        lastItemName = (def and def.displayName) or lastItemName
    end

    return totalProfit, totalUnits, lastItemName
end

--- The background work of some units, each where it works (a harvester's
--- trip out and back added to every cycle).
---@param list PlayerUnit[]
---@param now number
---@return { text: string, alert?: string }[] events
function PlayerForces:workUnits(list, now)
    ---@type { text: string, alert?: string }[]
    local events = {}
    local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
    local Productions = require("Shared.Registries.Productions")
    local Logistics = require("Modules.Economy.Managers.Logistics")
    ---@type table<integer, OffscreenLedgerEntry[]>|nil
    local ledgerIndex = nil
    ---@type table<integer, { id: integer, jumps: integer }[]>
    local aroundCache = {}

    ---@return table<integer, OffscreenLedgerEntry[]>
    local function getLedgerIndex()
        if not ledgerIndex then ledgerIndex = buildEligibleLedgerIndex() end
        return ledgerIndex
    end

    for _, unit in ipairs(list) do
        local systemId = unit.awaySystemId or unit.systemId
        local h = systemOf(systemId)
        if not PlayerForces.isCombat(unit.kind) and unit.kind ~= PlayerForces.Kind.Worker then
            local kc = PlayerForces.configOf(unit.kind)
            local baseCycle = (kc and kc.cycleSeconds --[[@as number|nil]]) or 180
            local travelPerJump = (kc and kc.travelPerJump --[[@as number|nil]]) or 0
            local cycle = baseCycle + 2 * (unit.awayJumps or 0) * travelPerJump
            local last = unit.lastTick or now
            local elapsed = math.max(0, now - last)
            local cycles = math.floor(elapsed / cycle)
            local lost = false
            -- (a lunar crew in the player's system is a ship there: it is
            -- attacked as one, not rolled for)
            if cycles >= 1 and not (PlayerForces.worksUnseen(unit) and systemId == self.liveSystemId) then
                lost = self:ambush(unit, systemId, h, cycles, now, events)
            end
            if cycles >= 1 and not lost then
                unit.lastTick = last + cycles * cycle
                unit.cycles = (unit.cycles or 0) + cycles
                local hangar = PlayerFactories:hangar(unit.homeKey)

                if unit.kind == PlayerForces.Kind.Miner then
                    local ore = unit.focus and Items:getDefinition(unit.focus)
                        or pickOffscreenOre(systemId, h, unit.id * 31 + unit.cycles)
                    local baseUnits = (kc and kc.unitsPerCycle --[[@as number|nil]]) or 18
                    local units = cappedCycleUnits(baseUnits, Logistics:crewBonus(unit), cycles)
                    if ore and units > 0 then
                        local unitPrice, sellLedger = offscreenSaleQuote(
                            getLedgerIndex(), systemId, unit.homeKey, ore, h, 15, now)
                        if unit.order == PlayerForces.Order.Deposit then
                            local added = hangar:add(ore.id, units)
                            unit.delivered = (unit.delivered or 0) + added
                            if added > 0 then
                                PlayerForces.recordLedger(unit, now, "deposit",
                                    string.format("Mined %d %s into storage", added, ore.displayName),
                                    0, added, added * unitPrice)
                            end
                            local overflow = units - added
                            if overflow > 0 then
                                if sellLedger then
                                    sellLedger.stock[ore.id] = (sellLedger.stock[ore.id] or 0) + overflow
                                end
                                local cr = overflow * unitPrice
                                PlayerWallet:add(cr, unit.name .. " ore overflow")
                                unit.earned = (unit.earned or 0) + cr
                                PlayerForces.recordLedger(unit, now, "sale",
                                    string.format("Sold %d %s (overflow)", overflow, ore.displayName), cr, overflow)
                            end
                            events[#events + 1] = {
                                text = string.format("%s mined %d %s into storage.", unit.name, added, ore.displayName),
                            }
                        else
                            if sellLedger then
                                sellLedger.stock[ore.id] = (sellLedger.stock[ore.id] or 0) + units
                            end
                            local cr = units * unitPrice
                            PlayerWallet:add(cr, unit.name .. " ore sales")
                            unit.earned = (unit.earned or 0) + cr
                            PlayerForces.recordLedger(unit, now, "sale",
                                string.format("Sold %d %s", units, ore.displayName), cr, units)
                            events[#events + 1] = {
                                text = string.format("%s sold %d %s for %s.",
                                    unit.name, units, ore.displayName, PlayerWallet.format(cr)),
                            }
                        end
                    end

                elseif unit.kind == PlayerForces.Kind.Lunar then
                    -- the mineral of its system's moons that pays best at home, now
                    local best = LunarOps.best(systemId, unit.homeKey, unit.id)
                    local item = best and Items:getDefinition(best)
                    local baseUnits = (kc and kc.unitsPerCycle --[[@as number|nil]]) or 14
                    local units = cappedCycleUnits(baseUnits, Logistics:crewBonus(unit), cycles)
                    if item and units > 0 then
                        local unitPrice, sellLedger = offscreenSaleQuote(
                            getLedgerIndex(), systemId, unit.homeKey, item, h, 200, now)
                        if unit.order == PlayerForces.Order.Deposit then
                            local added = hangar:add(item.id, units)
                            unit.delivered = (unit.delivered or 0) + added
                            if added > 0 then
                                PlayerForces.recordLedger(unit, now, "deposit",
                                    string.format("Shuttled %d %s into storage", added, item.displayName),
                                    0, added, added * unitPrice)
                            end
                            local overflow = units - added
                            if overflow > 0 then
                                if sellLedger then
                                    sellLedger.stock[item.id] = (sellLedger.stock[item.id] or 0) + overflow
                                end
                                local cr = overflow * unitPrice
                                PlayerWallet:add(cr, unit.name .. " mineral overflow")
                                unit.earned = (unit.earned or 0) + cr
                                PlayerForces.recordLedger(unit, now, "sale",
                                    string.format("Sold %d %s (overflow)", overflow, item.displayName), cr, overflow)
                            end
                            events[#events + 1] = {
                                text = string.format("%s shuttled %d %s into storage.", unit.name, added, item.displayName),
                            }
                        else
                            if sellLedger then
                                sellLedger.stock[item.id] = (sellLedger.stock[item.id] or 0) + units
                            end
                            local cr = units * unitPrice
                            PlayerWallet:add(cr, unit.name .. " mineral sales")
                            unit.earned = (unit.earned or 0) + cr
                            PlayerForces.recordLedger(unit, now, "sale",
                                string.format("Sold %d %s", units, item.displayName), cr, units)
                            events[#events + 1] = {
                                text = string.format("%s sold %d %s for %s.",
                                    unit.name, units, item.displayName, PlayerWallet.format(cr)),
                            }
                        end
                    end

                elseif unit.kind == PlayerForces.Kind.Harvester then
                    local here = PlayerForces.harvestableIn(systemId)
                    local item = unit.focus and Items:getDefinition(unit.focus)
                        or (#here > 0 and Items:getDefinition(here[(unit.id * 47 + unit.cycles) % #here + 1]))
                        or pickOffscreenHarvest(h, unit.id * 47 + unit.cycles)
                    local baseUnits = (kc and kc.unitsPerCycle --[[@as number|nil]]) or 6
                    local units = cappedCycleUnits(baseUnits, Logistics:crewBonus(unit), cycles)
                    if item and units > 0 then
                        local unitPrice, sellLedger = offscreenSaleQuote(
                            getLedgerIndex(), systemId, unit.homeKey, item, h, 60, now)
                        if unit.order == PlayerForces.Order.Deposit then
                            local added = hangar:add(item.id, units)
                            unit.delivered = (unit.delivered or 0) + added
                            if added > 0 then
                                PlayerForces.recordLedger(unit, now, "deposit",
                                    string.format("Harvested %d %s into storage", added, item.displayName),
                                    0, added, added * unitPrice)
                            end
                            local overflow = units - added
                            if overflow > 0 then
                                if sellLedger then
                                    sellLedger.stock[item.id] = (sellLedger.stock[item.id] or 0) + overflow
                                end
                                local cr = overflow * unitPrice
                                PlayerWallet:add(cr, unit.name .. " salvage overflow")
                                unit.earned = (unit.earned or 0) + cr
                                PlayerForces.recordLedger(unit, now, "sale",
                                    string.format("Sold %d %s (overflow)", overflow, item.displayName), cr, overflow)
                            end
                            events[#events + 1] = {
                                text = string.format("%s harvested %d %s into storage.", unit.name, added, item.displayName),
                            }
                        else
                            if sellLedger then
                                sellLedger.stock[item.id] = (sellLedger.stock[item.id] or 0) + units
                            end
                            local cr = units * unitPrice
                            PlayerWallet:add(cr, unit.name .. " salvage sales")
                            unit.earned = (unit.earned or 0) + cr
                            PlayerForces.recordLedger(unit, now, "sale",
                                string.format("Sold %d %s", units, item.displayName), cr, units)
                            events[#events + 1] = {
                                text = string.format("%s sold %d %s for %s.",
                                    unit.name, units, item.displayName, PlayerWallet.format(cr)),
                            }
                        end
                    end

                elseif unit.kind == PlayerForces.Kind.Trader then
                    if unit.order == PlayerForces.Order.Deposit then
                        -- Supply Home Hangar: buy missing inputs for active leases at homeKey
                        local budget = cycles * ((kc and kc.supplyBudget --[[@as number|nil]]) or 4500)
                        local boughtUnits = 0
                        local spent = 0
                        for _, lease in ipairs(PlayerFactories:leases(unit.homeKey)) do
                            local recipe = Productions:getDefinition(lease.id)
                            if recipe and budget > 0 then
                                local runs = lease.runs or 3
                                for _, entry in ipairs(recipe.inputs) do
                                    local need = entry.count * runs - hangar:count(entry.item.id)
                                    if need > 0 then
                                        local price = math.max(1, math.ceil(entry.item.startEquilibriumPrice or 20))
                                        local canBuy = math.min(need, math.floor(budget / price), hangar:getRoomFor(entry.item.id))
                                        if canBuy > 0 and PlayerWallet:remove(canBuy * price, unit.name .. " supply buy") then
                                            hangar:add(entry.item.id, canBuy)
                                            budget = budget - canBuy * price
                                            spent = spent + canBuy * price
                                            boughtUnits = boughtUnits + canBuy
                                        end
                                    end
                                end
                            end
                        end
                        if boughtUnits > 0 then
                            unit.delivered = (unit.delivered or 0) + boughtUnits
                            local stockedCopy = Copy.plural(boughtUnits, "factory input unit")
                            PlayerForces.recordLedger(unit, now, "buy",
                                "Stocked " .. stockedCopy, -spent, boughtUnits, spent)
                            events[#events + 1] = {
                                text = string.format("%s stocked %s into storage.", unit.name, stockedCopy),
                            }
                        else
                            -- Nothing needed by factories: run bounded market arbitrage instead
                            local cr, tradedUnits, tradedName = runOffscreenTrade(
                                getLedgerIndex(), aroundCache, systemId, cycles, kc, 0.75)
                            if cr > 0 then
                                PlayerWallet:add(cr, unit.name .. " trade profit")
                                unit.earned = (unit.earned or 0) + cr
                                PlayerForces.recordLedger(unit, now, "trade",
                                    tradedName and string.format("Traded %d %s", tradedUnits, tradedName)
                                        or "Trade arbitrage profit",
                                    cr, tradedUnits)
                            end
                        end
                    else
                        local cr, tradedUnits, tradedName = runOffscreenTrade(
                            getLedgerIndex(), aroundCache, systemId, cycles, kc, 1.0)
                        if cr > 0 then
                            PlayerWallet:add(cr, unit.name .. " trade profit")
                            unit.earned = (unit.earned or 0) + cr
                            PlayerForces.recordLedger(unit, now, "trade",
                                tradedName and string.format("Traded %d %s", tradedUnits, tradedName)
                                    or "Trade arbitrage profit",
                                cr, tradedUnits)
                            events[#events + 1] = {
                                text = string.format("%s earned %s trading.", unit.name, PlayerWallet.format(cr)),
                            }
                        end
                    end
                end
            end
        end
    end
    return events
end

--- Pirates on a crew's cycles off-screen (`forces.ambush`): its escorts
--- (Security chief) may beat them off, and may be lost doing it; else the
--- crew is lost, with its cargo.
---@param unit PlayerUnit
---@param systemId integer where it works
---@param h integer that system's danger
---@param cycles integer
---@param now number
---@param events { text: string, alert?: string }[]
---@return boolean lost
function PlayerForces:ambush(unit, systemId, h, cycles, now, events)
    local chance = PlayerForces.ambushChance(h)
    if chance <= 0 then return false end
    local Logistics = require("Modules.Economy.Managers.Logistics")
    local sc = Config.game.logistics.security
    local sys = self.galaxy and self.galaxy.systems and self.galaxy.systems[systemId]
    local where = sys and sys.name or "deep space"
    for i = 1, cycles do
        local n = (unit.cycles or 0) + i
        if roll(unit.id, n, 1) < chance then
            local cover, escort = Logistics:coverOf(unit)
            if escort and roll(unit.id, n, 2) < cover then
                Logistics:reportLoss(unit, where, now, true)
                events[#events + 1] = { text = string.format("%s beat off pirates attacking %s in %s.", escort.name,
                    unit.name, where) }
                if roll(unit.id, n, 3) < sc.escortLoss then
                    self:remove(escort.id)
                    Logistics:reportLoss(escort, where, now)
                    events[#events + 1] = { alert = "SHIP LOST",
                        text = string.format("%s was destroyed escorting %s in %s.", escort.name, unit.name, where) }
                end
            else
                self:remove(unit.id)
                Logistics:reportLoss(unit, where, now)
                events[#events + 1] = { alert = "SHIP LOST",
                    text = string.format("Pirates destroyed %s in %s.", unit.name, where) }
                return true
            end
        end
    end
    return false
end

--- The background work of every system but `currentSystemId`.
---@param currentSystemId integer
---@param now number
---@param galaxy Galaxy|nil
---@return { text: string, alert?: string }[] events
function PlayerForces:workOffscreen(currentSystemId, now, galaxy)
    self.galaxy = galaxy or self.galaxy
    self.liveSystemId = currentSystemId
    ---@type PlayerUnit[]
    local list = {}
    for _, unit in pairs(self.units) do
        PlayerForces.route(unit)
        if unit.systemId and (unit.systemId ~= currentSystemId or PlayerForces.isAway(unit)
            or PlayerForces.worksUnseen(unit)) then
            list[#list + 1] = unit
        end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return self:workUnits(list, now)
end

------------------------------------------------------------------------------
-- Saving
------------------------------------------------------------------------------

---@return PlayerForcesSave
function PlayerForces:snapshot()
    ---@type PlayerUnit[]
    local units = {}
    for _, unit in pairs(self.units) do
        units[#units + 1] = { ---@type PlayerUnit
            id = unit.id,
            kind = unit.kind,
            name = unit.name,
            systemId = unit.systemId,
            homeKey = unit.homeKey,
            order = unit.order,
            hull = unit.hull,
            shield = unit.shield,
            earned = unit.earned or 0,
            wagesPaid = unit.wagesPaid or 0,
            depositedValue = unit.depositedValue or 0,
            hiredAt = unit.hiredAt or 0,
            delivered = unit.delivered or 0,
            cycles = unit.cycles or 0,
            lastTick = unit.lastTick or 0,
            ledger = unit.ledger or {},
            focus = unit.focus,
            chiefOrder = unit.chiefOrder,
            awaySystemId = unit.awaySystemId,
            awayJumps = unit.awayJumps,
            ward = unit.ward,
        }
    end
    table.sort(units, function(a, b) return a.id < b.id end)
    return { units = units, nextId = self.nextId, paidUntil = self.paidUntil, owed = self.owed }
end

---@param saved PlayerForcesSave
function PlayerForces:restore(saved)
    self:reset()
    for _, unit in ipairs(saved.units) do
        assert(PlayerForces.isValidKind(unit.kind), "a saved unit of an unknown kind: " .. tostring(unit.kind))
        assert(PlayerForces.validOrder(unit.kind, unit.order), "a saved unit with an unknown order: " .. tostring(unit.order))
        unit.depositedValue = unit.depositedValue or 0
        unit.ledger = unit.ledger or {}
        self.units[unit.id] = unit
    end
    self.nextId = saved.nextId
    self.paidUntil = saved.paidUntil
    self.owed = saved.owed
end

return PlayerForces
