local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")

--- The economy's end use (Config.game.demand): what the stations' goods are
--- for. Without it a system makes things nobody takes, its lines stop with
--- their outputs full, and its miners have nothing to mine for.
---
---   population    each station's people use water, air, food, power,
---                 plastics and metal goods every hour (`population.basket`,
---                 a thousand people's). Supplied, they grow toward the station's
---                 room for them; short, they leave.
---   upkeep        an NPC ship that docks draws its fuel and spares for the
---                 hours it has flown since it last did (`upkeep.basket`),
---                 and now and then a worn module (`upkeep.wear`).
---   construction  a system now and then expands one of its stations: a
---                 bill of materials (`construction.projects`) the station
---                 wants on top of its stock and eats as it comes in. Built,
---                 it has room for more people.
---
--- Everything taken comes out of the station's stock; what is not there is
--- not taken (the need goes unmet). A station keeps `stockHours` of what it
--- uses (StationTradeSystem:targetStock asks `targetExtra`), so it bids for
--- it, its lines make more of it, and the gate haulers bring in what the
--- system cannot make (Freight).
---
--- The ledger is the live system's only, like Attrition's.
---@class (exact) Demand
---@field sites table<StationEntity, DemandSite>
---@field projects DemandProject[]
---@field nextProject number|nil
---@field clock number
---@field tick DemandTick|nil
---@field stats table<string, number>
local Demand = {
    ---@type table<StationEntity, DemandSite> station -> its people and needs
    sites = {},
    ---@type DemandProject[] the expansions being built
    projects = {},
    ---@type number|nil seconds to the next project (the first after `construction.every[1]` hours)
    nextProject = nil,
    ---@type number seconds since needs were last taken
    clock = 0,
    ---@type DemandTick|nil the tick being worked through, a station a frame
    tick = nil,
    ---@type table<string, number>
    stats = {},
}

---@class (exact) DemandSite
---@field base number the archetype's people
---@field population number
---@field room number how many it has room for
---@field acc table<integer, number> itemId -> fraction of a unit owed
---@field rate table<integer, number> itemId -> units an hour it uses (smoothed)
---@field unmet number share of the last tick's population needs not met (0..1)

---@class (exact) DemandTick
---@field hours number
---@field stations StationEntity[]
---@field next integer the next step (a station's people, then the builders)

---@class (exact) DemandProject
---@field name string
---@field station StationEntity
---@field needs table<integer, integer> itemId -> units still to come
---@field total number units of the bill
---@field room number people it makes room for
---@field age number|nil hours it has been open

local function cfg() return Config.game.demand end

--- A new game, or a new system.
function Demand:reset()
    self.sites = {}
    self.projects = {}
    self.nextProject = nil
    self.clock = 0
    self.tick = nil
    self.stats = { population = 0, upkeep = 0, wear = 0, construction = 0, exoticOps = 0, unmet = 0, built = 0, shippedIn = 0 }
end
Demand:reset()

---@param name string
---@return integer|nil
local function idOf(name)
    local def = Items:getByName(name)
    return def and def.id or nil
end

---@param id integer
---@return number
local function priceOf(id)
    local def = Items:getDefinition(id)
    return def and def.startEquilibriumPrice or Config.game.trade.defaultPrice
end

---@param station StationEntity
---@return boolean
local function usable(station)
    return station:isValid() and station:get(Economy.Stock) ~= nil
end

--- The station's ledger, made the first time it is asked for.
---@param station StationEntity
---@return DemandSite
function Demand:site(station)
    local site = self.sites[station]
    if site then return site end
    local pop = cfg().population
    local base = pop.byArchetype[station.stationArchetype or ""] or pop.byArchetype.outpost or 0
    site = { base = base, population = base, room = base * pop.room, acc = {}, rate = {}, unmet = 0 }
    self.sites[station] = site
    return site
end

--- Take `units` of an item (fractions carried over) from the station's
--- stock, as much as it has. Returns what was asked and what was had.
---@param station StationEntity
---@param site DemandSite
---@param id integer
---@param units number
---@return number asked, number taken
local function draw(station, site, id, units)
    local owed = (site.acc[id] or 0) + units
    local whole = math.floor(owed)
    site.acc[id] = owed - whole
    if whole < 1 then return 0, 0 end
    local stock = station:get(Economy.Stock)
    local taken = stock and stock:remove(id, whole) or 0
    return whole, taken
end

--- Fold a use into the station's smoothed rate (units an hour).
---@param site DemandSite
---@param id integer
---@param units number used over `hours`
---@param hours number
local function note(site, id, units, hours)
    local k = math.min(1, hours / cfg().rateHours)
    site.rate[id] = (site.rate[id] or 0) * (1 - k) + (units / math.max(hours, 1e-6)) * k
end

--- Take goods off a station's shelves for the system's own use (the gates'
--- fuel: Gatefire): whole units, up to what it has.
---@param station StationEntity
---@param id integer
---@param units number
---@return integer taken
function Demand:draw(station, id, units)
    local stock = usable(station) and station:get(Economy.Stock)
    local whole = math.min(math.floor(units), stock and stock:count(id) or 0)
    return stock and whole > 0 and stock:remove(id, whole) or 0
end

--- Count a use toward what a station keeps, whether or not it had any.
---@param station StationEntity
---@param id integer
---@param units number used over `hours`
---@param hours number
function Demand:note(station, id, units, hours)
    if usable(station) then note(self:site(station), id, units, hours) end
end

--- Units of an item the station wants on top of its usual target: the
--- hours of its use it keeps, and what its expansion still needs.
---@param station StationEntity
---@param itemId integer
---@return number
function Demand:targetExtra(station, itemId)
    local site = self.sites[station]
    local extra = site and (site.rate[itemId] or 0) * cfg().stockHours or 0
    for _, project in ipairs(self.projects) do
        if project.station == station then extra = extra + (project.needs[itemId] or 0) end
    end
    return extra
end

--- Everything the station uses or is building with, for its trade book.
---@param station StationEntity
---@return table<integer, boolean>
function Demand:usedItems(station)
    ---@type table<integer, boolean>
    local out = {}
    for _, entry in ipairs(cfg().population.basket) do
        local id = idOf(entry[1])
        if id then out[id] = true end
    end
    for _, entry in ipairs(cfg().upkeep.basket) do
        local id = idOf(entry[1])
        if id then out[id] = true end
    end
    for _, project in ipairs(self.projects) do
        if project.station == station then
            for id in pairs(project.needs) do out[id] = true end
        end
    end
    return out
end

---@class (exact) DemandPeople
---@field base number
---@field population number
---@field room number

---@class (exact) DemandLedgerProject
---@field name string
---@field needs table<integer, number> itemId -> units still to come
---@field room number
---@field age number|nil hours it has been open

--- A station leaving the scene (GalaxyEconomy:record): its people, and the
--- expansion it is building, as plain data; it is forgotten here.
---@param station StationEntity
---@return DemandPeople|nil people, DemandLedgerProject|nil project
function Demand:handOver(station)
    -- The stations are leaving: a tick part-done goes with them
    self.tick = nil
    local site = self.sites[station]
    local people = site and { base = site.base, population = site.population, room = site.room } or nil
    ---@type DemandLedgerProject|nil
    local project
    for i = #self.projects, 1, -1 do
        local p = self.projects[i]
        if p.station == station then
            ---@type table<integer, number>
            local needs = {}
            for id, units in pairs(p.needs) do if units > 0 then needs[id] = units end end
            project = { name = p.name, needs = needs, room = p.room, age = p.age }
            table.remove(self.projects, i)
        end
    end
    self.sites[station] = nil
    return people, project
end

--- A station back in the scene (GalaxyEconomy:restore) takes up its people
--- and its expansion where the background economy left them.
---@param station StationEntity
---@param people DemandPeople|nil
---@param project DemandLedgerProject|nil
function Demand:takeOver(station, people, project)
    if people then
        local site = self:site(station)
        site.base, site.population, site.room = people.base, people.population, people.room
    end
    if project and next(project.needs) then
        ---@type table<integer, integer>
        local needs = {}
        local total = 0
        for id, units in pairs(project.needs) do
            needs[id] = math.ceil(units)
            total = total + needs[id]
        end
        self.projects[#self.projects + 1] = { name = project.name, station = station, needs = needs, total = total,
                                              room = project.room, age = project.age }
    end
end

--- An NPC ship docks: it draws its fuel and spares for `hours` flown, and
--- maybe has a worn module replaced (any fitting the station trades).
---@param station StationEntity
---@param hours number
---@param rng RNG
function Demand:resupply(station, hours, rng)
    if hours <= 0 or not usable(station) then return end
    local site = self:site(station)
    local up = cfg().upkeep
    for _, entry in ipairs(up.basket) do
        local id = idOf(entry[1])
        if id then
            local _, taken = draw(station, site, id, entry[2] * hours)
            note(site, id, entry[2] * hours, hours)
            self.stats.upkeep = self.stats.upkeep + taken * priceOf(id)
        end
    end
    if rng:getUniform() < 1 - math.exp(-up.wear * hours) then
        local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
        local stock = station:get(Economy.Stock)
        ---@type integer[]
        local fittings = {}
        for _, row in ipairs(StationTradeSystem:listing(station)) do
            if (row.item.group == "Module" or row.item.group == "Weapon") and row.units >= 1 and priceOf(row.item.id) <= up.wearMaxPrice then
                fittings[#fittings + 1] = row.item.id
            end
        end
        if #fittings > 0 and stock then
            local id = fittings[rng:getInt(1, #fittings)]
            stock:remove(id, 1)
            self.stats.wear = self.stats.wear + priceOf(id)
        end
    end
end

--- Start an expansion at the lawful station most crowded for its room, if
--- none is being built there and it has not been built out (`maxRoom`).
---@param self Demand
---@param stations StationEntity[]
---@param rng RNG
local function startProject(self, stations, rng)
    local con = cfg().construction
    if #self.projects >= con.maxOpen then return end
    ---@type StationEntity|nil
    local best
    ---@type number|nil
    local bestFill
    for _, station in ipairs(stations) do
        if usable(station) and not station.isHideout then
            local busy = false
            for _, p in ipairs(self.projects) do busy = busy or p.station == station end
            local site = self:site(station)
            local fill = site.room > 0 and site.population / site.room or 1
            if not busy and site.room < site.base * con.maxRoom and (not bestFill or fill > bestFill) then
                best, bestFill = station, fill
            end
        end
    end
    if not best then return end
    local plan = con.projects[rng:getInt(1, #con.projects)]
    ---@type table<integer, integer>
    local needs = {}
    local total = 0
    for _, entry in ipairs(plan.bill) do
        local id = idOf(entry[1])
        if id then
            needs[id] = (needs[id] or 0) + entry[2]
            total = total + entry[2]
        end
    end
    local site = self:site(best)
    self.projects[#self.projects + 1] = { name = plan.name, station = best, needs = needs, total = total,
                                          room = site.base * plan.room }
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    StationTradeSystem:invalidate(best)
end

--- An expansion the player paid for (StationEquity:invest) at a live
--- station: built like any other, once its materials come in.
---@param station StationEntity
---@param name string
---@param needs table<integer, integer>
---@param room number of the station's base people
function Demand:fund(station, name, needs, room)
    local total = 0
    for _, units in pairs(needs) do total = total + units end
    self.projects[#self.projects + 1] = { name = name, station = station, needs = needs, total = total,
                                          room = self:site(station).base * room }
    require("Modules.Economy.Systems.StationTradeSystem"):invalidate(station)
end

--- High-tech station operations consume surplus exotic gases and flux above
--- `exoticOps.keep * targetStock` without affecting population `unmet`.
---@param self Demand
---@param station StationEntity
---@param site DemandSite
---@param hours number
local function consumeExoticOps(self, station, site, hours)
    local ops = cfg().exoticOps
    if not ops or not ops.basket or hours <= 0 then return end
    local scale = (ops.byArchetype and ops.byArchetype[station.stationArchetype or ""]) or 0
    if scale <= 0 then return end
    local stock = station:get(Economy.Stock)
    if not stock then return end
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local keep = ops.keep or 0.5
    local surplusBoost = ops.surplusBoost or 0
    local overflowBoost = ops.overflowBoost or 0
    local overflowMult = Config.game.market.overflowCeilingMult or 2.5
    for _, entry in ipairs(ops.basket) do
        local id = idOf(entry[1])
        if id then
            local target = StationTradeSystem:targetStock(station, id)
            local held = stock:count(id)
            local spare = math.floor(held - target * keep)
            if spare > 0 then
                local mult = 1.0
                if surplusBoost > 0 or overflowBoost > 0 then
                    local ceiling = math.max(1, math.floor(target * StationTradeSystem.buyCeiling(id)))
                    if surplusBoost > 0 and held > target then
                        local band = math.max(1, ceiling - target)
                        local fillShare = math.min(1.0, (held - target) / band)
                        mult = mult + fillShare * surplusBoost
                    end
                    if overflowBoost > 0 and held > ceiling then
                        local overflowCap = math.max(ceiling + 1, math.floor(ceiling * overflowMult))
                        local span = math.max(1, overflowCap - ceiling)
                        local excessShare = math.min(1.5, (held - ceiling) / span)
                        mult = mult + excessShare * overflowBoost
                    end
                end
                local owed = (site.acc[id] or 0) + entry[2] * scale * mult * hours
                local whole = math.floor(owed)
                site.acc[id] = owed - whole
                local take = math.min(whole, spare)
                if take >= 1 then
                    local taken = stock:remove(id, take)
                    self.stats.exoticOps = (self.stats.exoticOps or 0) + taken * priceOf(id)
                end
            else
                site.acc[id] = 0
            end
        end
    end
end

--- A station's people for `hours`: they use their basket, then come or go.
---@param self Demand
---@param station StationEntity
---@param hours number
local function feed(self, station, hours)
    local pop = cfg().population
    if not usable(station) then return end
    local site = self:site(station)
    local thousands = site.population / 1000
    local asked, had = 0, 0
    for _, entry in ipairs(pop.basket) do
        local id = idOf(entry[1])
        if id then
            local units = entry[2] * thousands * hours
            local a, t = draw(station, site, id, units)
            note(site, id, units, hours)
            asked, had = asked + a * priceOf(id), had + t * priceOf(id)
            self.stats.population = self.stats.population + t * priceOf(id)
            self.stats.unmet = self.stats.unmet + (a - t) * priceOf(id)
        end
    end
    if asked > 0 then site.unmet = 1 - had / asked end
    -- Supplied, they come (toward the room there is); short, they go
    local change = site.unmet < 0.05 and pop.grow * hours or -pop.shrink * site.unmet * hours
    site.population = math.max(site.base * pop.min,
        math.min(site.room, site.population * (1 + change)))
    consumeExoticOps(self, station, site, hours)
end

--- The builders for `hours`: what has come in of each bill goes into the
--- work, but for `keep` of what the station keeps for its own lines; and,
--- when it is time, the next project starts.
---@param self Demand
---@param stations StationEntity[]
---@param hours number
---@param rng RNG
local function construct(self, stations, hours, rng)
    local con = cfg().construction
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    for i = #self.projects, 1, -1 do
        local project = self.projects[i]
        local stock = project.station:isValid() and project.station:get(Economy.Stock)
        local left = 0
        for id, units in pairs(project.needs) do
            local taken = 0
            if stock and units > 0 then
                local own = StationTradeSystem:targetStock(project.station, id) - units
                local spare = math.floor(stock:count(id) - own * con.keep)
                if spare > 0 then taken = stock:remove(id, math.min(units, spare)) end
            end
            if taken > 0 then
                project.needs[id] = units - taken
                self.stats.construction = self.stats.construction + taken * priceOf(id)
            end
            left = left + project.needs[id]
        end
        -- What nobody brings in `maxWait` hours is shipped in from outside
        project.age = (project.age or 0) + hours
        if left > 0 and project.age >= con.maxWait then
            self.stats.shippedIn = self.stats.shippedIn + left
            left = 0
        end
        if left <= 0 or not stock then
            if stock then
                local site = self:site(project.station)
                site.room = site.room + project.room
                self.stats.built = self.stats.built + 1
            end
            table.remove(self.projects, i)
            StationTradeSystem:invalidate(project.station)
        end
    end
    if self.nextProject <= 0 then
        startProject(self, stations, rng)
        self.nextProject = rng:getUniformRange(con.every[1], con.every[2]) * 3600
    end
end

--- The people eat, the builders build, the people come and go: every
--- `tick` seconds, a station at a time, `perFrame` steps a frame (each
--- station's people one step, the builders one), so a tick never costs a
--- frame much. Without `perFrame` (the economy sim) a tick is done at once.
---@param stations StationEntity[] the system's stations
---@param dt number
---@param rng RNG
---@param perFrame integer|nil
function Demand:update(stations, dt, rng, perFrame)
    local c = cfg()
    if not c or not c.enabled then return end
    self.clock = self.clock + dt
    self.nextProject = (self.nextProject or c.construction.every[1] * 3600) - dt
    local tick = self.tick
    if not tick then
        if self.clock < c.tick then return end
        ---@type StationEntity[]
        local list = {}
        for i, station in ipairs(stations) do list[i] = station end
        tick = { hours = self.clock / 3600, stations = list, next = 1 }
        self.clock = 0
        self.tick = tick
    end
    local steps = perFrame or math.huge
    local last = #tick.stations + 1
    while steps > 0 and tick.next <= last do
        if tick.next < last then
            feed(self, tick.stations[tick.next], tick.hours)
        else
            construct(self, stations, tick.hours, rng)
        end
        tick.next = tick.next + 1
        steps = steps - 1
    end
    if tick.next > last then self.tick = nil end
end

return Demand
