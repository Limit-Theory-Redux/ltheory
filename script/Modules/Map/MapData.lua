local HistoryTimelapse = require("UI.HistoryTimelapse")

-- What the map knows of the galaxy (doc/script/map.md), read by the map modes: the galaxy
-- (`GalaxyGraph`), the history's model as it stood when the game began (`CivModel`: owners, holdings,
-- wars, remnants; nil without a history), and what is derived from them once: positions in the map's
-- frame, names, wealth, security, trade along links, hops from the player's system. Plain data; built
-- when the map opens.
--
-- The map's frame: light years, y up. A galaxy's (x, y, z) is (x, z, -y) here, so seen from above the
-- galaxy lies as the 2D galaxy maps draw it.

local UNOWNED = { 0.42, 0.46, 0.55 }

---@class MapData
---@field graph GalaxyGraph|nil
---@field model CivModel|nil
---@field count integer Systems
---@field px number[] Positions in the map's frame, by system id
---@field py number[]
---@field pz number[]
---@field names string[]
---@field wealth number[] 0..1
---@field security number[] 0..1, 1 safe
---@field trade number[] By link index, 0..1
---@field tradeSign number[] By link index: 1 when goods flow from a to b, -1 the other way
---@field front boolean[] By link index: the two ends' owners are at war
---@field hops table<integer, integer> From the player's system
---@field remnants table<integer, { ruins: number, wreckage: number, battlefield: number, oldest: number }>
local MapData = Class("MapData", function(self, graph, model, here)
    self.graph, self.model, self.here = graph, model, here
    self.count = graph and #graph.systems or 0
    self.px, self.py, self.pz, self.names = {}, {}, {}, {}
    self.planeY = 0
    if not graph then return end
    for i, s in ipairs(graph.systems) do
        self.px[i], self.py[i], self.pz[i] = s.x, s.z or 0, -s.y
        self.planeY = self.planeY + (s.z or 0)
    end
    self.planeY = self.count > 0 and self.planeY / self.count or 0
    self.medianLink = graph.medianLink and graph.medianLink > 0 and graph.medianLink or self:estimateLink()
    self.radius = graph.radius and graph.radius > 0 and graph.radius or self:extent()
    self.flat = (graph.dims or 2) < 3
    for i, s in ipairs(graph.systems) do self.names[i] = self:nameOf(i, s) end
    self.hops = here and graph:hopsFrom(here) or {}
    self:deriveEconomy()
    self:deriveSecurity()
    self:deriveRemnants()
end)

---The galaxy's link length about (when the graph does not say it).
function MapData:estimateLink()
    local total, n = 0, 0
    for _, l in ipairs(self.graph.links) do
        total, n = total + (l.length or self.graph:distance(l.a, l.b)), n + 1
    end
    return n > 0 and total / n or 1
end

---The galaxy's radius about (when the graph does not say it).
function MapData:extent()
    local r = 0
    for i = 1, self.count do r = math.max(r, math.sqrt(self.px[i] ^ 2 + self.pz[i] ^ 2)) end
    return math.max(r, 1)
end

---A system's name: the history's, the galaxy's, else its cluster's with a number.
function MapData:nameOf(i, s)
    local civ = self.model and self.model.systems[i]
    if civ and civ.name then return civ.name end
    if s.name then return s.name end
    local cluster = s.cluster and self.graph.clusters[s.cluster]
    if cluster and cluster.name then return string.format("%s %d", cluster.name, i) end
    return string.format("System %d", i)
end

---The history's record of a system, or nil.
---@return CivSystem|nil
function MapData:civ(i)
    return self.model and self.model.systems[i]
end

---A faction's colour (the timelapse's): r, g, b.
function MapData.factionColor(id)
    if not id or id == 0 then return UNOWNED[1], UNOWNED[2], UNOWNED[3] end
    return HistoryTimelapse.factionColor(id)
end

---A faction's name without its article, or nil.
function MapData:factionName(id)
    local f = id and self.model and self.model.factions[id]
    return f and (f.name:gsub("^the ", "")) or nil
end

---Wealth by system, and trade along links: a gravity model, the two ends' wealth over the link's
---length, cut by war between their owners. Goods flow from the end that makes more for its people.
function MapData:deriveEconomy()
    local raw, most = {}, 0
    for i = 1, self.count do
        local c = self:civ(i)
        local v = 0
        if c then v = (c.stations or 0) + math.sqrt(math.max(c.pop or 0, 0)) * 0.5 + math.sqrt(math.max(c.credits or 0, 0)) * 0.002 end
        raw[i] = v
        if v > most then most = v end
    end
    self.wealth = {}
    for i = 1, self.count do self.wealth[i] = most > 0 and math.sqrt(raw[i] / most) or 0 end

    self.trade, self.tradeSign, self.front = {}, {}, {}
    local model, best = self.model, 0
    for j, l in ipairs(self.graph.links) do
        local a, b = self:civ(l.a), self:civ(l.b)
        local flow = 0
        if a and b and (a.stations or 0) > 0 and (b.stations or 0) > 0 then
            local len = (l.length or self.graph:distance(l.a, l.b)) / self.medianLink
            flow = math.sqrt(self.wealth[l.a] * self.wealth[l.b]) / math.max(len, 0.3)
            if a.owner and b.owner and model:atWar(a.owner, b.owner) then
                flow = flow * 0.15
                self.front[j] = true
            end
            local ka = (a.stations or 0) / math.max(a.pop or 0, 1)
            local kb = (b.stations or 0) / math.max(b.pop or 0, 1)
            self.tradeSign[j] = ka >= kb and 1 or -1
        elseif a and b and a.owner and b.owner and model:atWar(a.owner, b.owner) then
            self.front[j] = true
        end
        self.trade[j] = flow
        if flow > best then best = flow end
    end
    for j = 1, #self.trade do self.trade[j] = best > 0 and self.trade[j] / best or 0 end
end

---Security by system, 1 safe .. 0 lawless: the galaxy's danger, no one in control, a contest, a war
---front, all eased by the fleet of whoever holds it.
function MapData:deriveSecurity()
    self.security, self.atWar = {}, {}
    local model = self.model
    local mostFleet = 0
    if model then
        for i = 1, self.count do
            local c = model.systems[i]
            local h = c and c.holdings and c.holdings[1]
            if h and h.fleet and h.fleet > mostFleet then mostFleet = h.fleet end
        end
    end
    for j, l in ipairs(self.graph.links) do
        if self.front[j] then self.atWar[l.a], self.atWar[l.b] = true, true end
    end
    for i, s in ipairs(self.graph.systems) do
        local c = self:civ(i)
        local danger = (c and c.danger) or s.danger or 0
        local risk = danger * 0.6
        if c then
            if not c.owner then risk = risk + ((c.stations or 0) > 0 and 0.3 or 0.18) end
            if c.contested then risk = risk + 0.25 end
            if self.atWar[i] then risk = risk + 0.3 end
            -- Holders at war with each other inside the system.
            local hs = c.holdings or {}
            for x = 1, #hs do
                for y = x + 1, #hs do
                    if model:atWar(hs[x].faction, hs[y].faction) then risk = risk + 0.2 end
                end
            end
            local h = hs[1]
            if c.owner and h and mostFleet > 0 then risk = risk - 0.3 * math.sqrt((h.fleet or 0) / mostFleet) end
        end
        self.security[i] = Math.Clamp(1 - risk, 0, 1)
    end
end

---What the history left in each system: remnants by kind (summed amounts) and the oldest year.
function MapData:deriveRemnants()
    self.remnants = {}
    local model = self.model
    if not model or not model.remnantsAt then return end
    for id, list in pairs(model.remnantsAt) do
        local r = { ruins = 0, wreckage = 0, battlefield = 0, oldest = math.huge, count = 0 }
        for _, rem in ipairs(list) do
            if not rem.resettled then
                r[rem.kind] = (r[rem.kind] or 0) + (rem.amount or 1)
                r.oldest = math.min(r.oldest, rem.year or r.oldest)
                r.count = r.count + 1
            end
        end
        if r.count > 0 then self.remnants[id] = r end
    end
end

---The factions alive, the largest (by systems controlled) first: { id, systems }.
---@return { id: integer, systems: integer }[]
function MapData:factionsBySize()
    if self.byFaction then return self.byFaction end
    local counts = {}
    for i = 1, self.count do
        local c = self:civ(i)
        if c and c.owner then counts[c.owner] = (counts[c.owner] or 0) + 1 end
    end
    local list = {}
    for id, n in pairs(counts) do list[#list + 1] = { id = id, systems = n } end
    table.sort(list, function(a, b)
        if a.systems ~= b.systems then return a.systems > b.systems end
        return a.id < b.id
    end)
    self.byFaction = list
    return list
end

---The systems on a shortest path (fewest hops) from `from` to `to`, both included, or nil.
---@return integer[]|nil
function MapData:path(from, to)
    if not self.graph or not from or not to then return nil end
    local prev, queue, head = { [from] = 0 }, { from }, 1
    while head <= #queue do
        local s = queue[head]
        head = head + 1
        if s == to then break end
        for _, o in ipairs(self.graph.systems[s].links) do
            if not prev[o] then
                prev[o] = s
                queue[#queue + 1] = o
            end
        end
    end
    if not prev[to] then return nil end
    local path, s = {}, to
    while s ~= 0 do
        table.insert(path, 1, s)
        s = prev[s]
    end
    return path
end

return MapData
