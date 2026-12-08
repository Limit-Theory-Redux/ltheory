-- Design: doc/script/history.md

---Where the civilization model's fleets are (`CivModel`), a year at a time: a faction at peace keeps
---its ships in its systems, each holding a share by its stations. At war, `warShare` of its fleet goes
---to the front, at most `targets` systems: first its own systems where an enemy fleet was last year
---(the largest first), then the enemy systems next to its own (or that it already holds a part of),
---the least defended first, so that a war makes its border systems contested.
---The rest garrisons its holdings, twice as many where an enemy is present or next door. A fleet in a
---system where its faction has no stations is a holding of ships alone, which the battles there
---(`ConflictProcess`) may turn into stations taken.
---@class CivDeploymentProcess
local CivDeploymentProcess = Class("CivDeploymentProcess", function(self)
    self.name = "deployment"
    self.warShare = 0.6
    self.targets = 2
    -- A border holding's weight in the garrison, against an inner one's.
    self.borderWeight = 2
end)

---@param model CivModel
---@param years number
function CivDeploymentProcess:step(model, years)
    for _, s in ipairs(model.systems) do
        for _, h in ipairs(s.holdings) do h.lastFleet, h.fleet = h.fleet, 0 end
    end
    local byFaction = model:holdingsByFaction()
    for _, faction in ipairs(model.factions) do
        local held = byFaction[faction.id]
        if held and faction.alive and faction.fleet > 0 then
            if faction.wars > 0 then
                self:deploy(model, faction, held)
            else
                self:garrison(faction, held)
            end
        end
    end
end

---Whether the system has an enemy of the faction present, or is next to an enemy's system.
local function frontier(model, s, factionId)
    for _, o in ipairs(s.holdings) do
        if o.stations > 0 and model:atWar(factionId, o.faction) then return true end
    end
    for _, id in ipairs(s.links) do
        local owner = model.systems[id].owner
        if owner and model:atWar(factionId, owner) then return true end
    end
    return false
end

---The enemy stations in the system, and the enemy ships there last year, against the faction.
local function enemyIn(model, s, factionId)
    local stations, ships = 0, 0
    for _, o in ipairs(s.holdings) do
        if model:atWar(factionId, o.faction) then stations, ships = stations + o.stations, ships + (o.lastFleet or 0) end
    end
    return stations, ships
end

---At peace: the fleet spread over its holdings by their stations.
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
function CivDeploymentProcess:garrison(faction, held)
    local total = 0
    for _, entry in ipairs(held) do total = total + entry[2].stations end
    if total <= 0 then return end
    local each = faction.fleet / total
    for _, entry in ipairs(held) do
        local h = entry[2]
        h.fleet = h.fleet + h.stations * each
    end
end

---At war: `warShare` to the fronts, the rest garrisoned, twice as many on its borders.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
function CivDeploymentProcess:deploy(model, faction, held)
    local fleet = faction.fleet
    local targets = {}
    do
        -- Its systems an enemy fleet came into, the largest fleet first; then enemy systems it can
        -- reach (where it already is, and those next to its stations), the least defended (fewest enemy
        -- stations, less what it already holds there) first.
        local seen = {}
        local function consider(s)
            if seen[s.id] then return end
            seen[s.id] = true
            local stations, ships = enemyIn(model, s, faction.id)
            local own = model:holding(s, faction.id)
            local mine = own and own.stations or 0
            if mine > 0 and ships > 0 and mine >= stations then
                targets[#targets + 1] = { s, -1e6 - ships }
            elseif stations > 0 then
                targets[#targets + 1] = { s, stations - 2 * mine }
            end
        end
        for _, entry in ipairs(held) do
            local s = entry[1]
            consider(s)
            if entry[2].stations > 0 then
                for _, id in ipairs(s.links) do consider(model.systems[id]) end
            end
        end
        table.sort(targets, function(a, b)
            if a[2] ~= b[2] then return a[2] < b[2] end
            return a[1].id < b[1].id
        end)
        while #targets > self.targets do targets[#targets] = nil end
    end
    local sent = 0
    if #targets > 0 then
        local each = fleet * self.warShare / #targets
        for _, t in ipairs(targets) do
            local h = model:hold(t[1], faction.id)
            if h then
                h.fleet = h.fleet + each
                sent = sent + each
            end
        end
    end
    -- The rest garrisons its stations.
    local weights, total = {}, 0
    for i, entry in ipairs(held) do
        local h = entry[2]
        local w = 0
        if h.stations > 0 then
            w = h.stations * (frontier(model, entry[1], faction.id) and self.borderWeight or 1)
        end
        weights[i], total = w, total + w
    end
    if total <= 0 then return end
    local rest = fleet - sent
    for i, entry in ipairs(held) do
        if weights[i] > 0 then entry[2].fleet = entry[2].fleet + rest * weights[i] / total end
    end
end

return CivDeploymentProcess
