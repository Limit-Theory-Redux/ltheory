local HomeFleets = require("Shared.History.HomeFleets")

-- Design: doc/script/history.md

---The civilization model's battles (`CivModel`), system by system: wherever two factions at war are
---both present, each loses `battleLoss` of the other's strength there in ships a year (its ships, and
---its stations' defences at `stationDefence` ships a station), out of its fleet. The side stronger by
---more than `conquestRatio` takes a share of the other's stations and people there (a shift of
---holdings, `CivModel:shift`; a fifth of the stations are lost in the fighting), at a rate that grows
---with its edge; a side merely stronger raids, wrecking `raidShare` of them a year. What is
---taken or wrecked is written to the chronicle when a war first wrecks a whole station in a system (a
---raid), or when a faction is
---driven out of a system it didn't control with a station or more there (a seizure); a system changing hands is the control
---process's conquest. Losses wear on the war: they add to its weariness. What a war leaves in a system
---is kept as remnants (`CivModel:remnant`): the ships lost as its battlefield, with each side's share, the
---stations destroyed as wreckage.
---@class CivConflictProcess
local CivConflictProcess = Class("CivConflictProcess", function(self)
    self.name = "conflict"
    self.stationDefence = 0.5
    -- The share of the weaker's stations taken a year: from the strength ratio over `conquestRatio`,
    -- within these.
    self.minTake = 0.05
    self.maxTake = 0.3
    -- The share of the stations that survive a change of hands.
    self.kept = 0.8
    -- The share of the weaker's stations a raid wrecks a year.
    self.raidShare = 0.1
    -- A side left with less than this many stations in a system is driven out of it.
    self.drivenOut = 1
    -- Weariness a station lost adds to the war.
    self.wearinessPerStation = 0.03
    -- The longest part of a step a battle is fought in (`step`).
    self.battleStep = 1 / 12
end)

---@param model CivModel
---@param years number
function CivConflictProcess:step(model, years)
    if next(model.activeWars) == nil then return end
    -- A battle's sides wear each other down through the year, so a long step is fought in parts of at
    -- most `battleStep` years: a year's step loses what twelve months' steps lose.
    local parts = math.max(1, math.ceil(years / self.battleStep - 1e-9))
    -- The pairs at war, system by system, in order (a battle changes the holdings it is fought over,
    -- but not who is in it).
    local battles = nil
    for _, s in ipairs(model.systems) do
        local list = s.holdings
        if #list > 1 then
            for i = 1, #list - 1 do
                for j = i + 1, #list do
                    if model:atWar(list[i].faction, list[j].faction) then
                        battles = battles or {}
                        battles[#battles + 1] = { s, list[i], list[j] }
                    end
                end
            end
        end
    end
    if not battles then return end
    for _ = 1, parts do
        for _, b in ipairs(battles) do self:battle(model, b[1], b[2], b[3], years / parts) end
    end
end

function CivConflictProcess:strength(h)
    return h.fleet * (h.edge or 1) + h.stations * self.stationDefence
end

---A battle over `years` (a part of a step) in the system between two holdings of factions at war.
---@param model CivModel
---@param s CivSystem
---@param a CivHolding
---@param b CivHolding
---@param years number
function CivConflictProcess:battle(model, s, a, b, years)
    local rates = model.rates
    local sa, sb = self:strength(a), self:strength(b)
    if sa <= 0 or sb <= 0 then return end
    local fa, fb = model.factions[a.faction], model.factions[b.faction]
    local la = math.min(a.fleet, sb * rates.battleLoss * years)
    local lb = math.min(b.fleet, sa * rates.battleLoss * years)
    HomeFleets.suffer(a, la, a.fleet)
    HomeFleets.suffer(b, lb, b.fleet)
    a.fleet, b.fleet = a.fleet - la, b.fleet - lb
    fa.fleet, fb.fleet = math.max(0, fa.fleet - la), math.max(0, fb.fleet - lb)
    local r = model:relation(a.faction, b.faction)
    -- The ships lost make the war's battlefield in the system.
    if la + lb > 0 then
        local first, second = a.faction, b.faction
        if first > second then first, second = second, first end
        local field = model:remnant(model.Remnant.Battlefield, s, first, la + lb, r.warEvent, second)
        local lostA, lostB = la, lb
        if first ~= a.faction then lostA, lostB = lb, la end
        field.lostA, field.lostB = (field.lostA or 0) + lostA, (field.lostB or 0) + lostB
    end
    -- The stronger side presses its edge on the weaker's stations.
    local strong, weak, ratio = a, b, sa / sb
    if sb > sa then strong, weak, ratio = b, a, sb / sa end
    if weak.stations <= 0 or ratio <= 1 then return end
    local before = weak.stations
    if ratio > rates.conquestRatio then
        -- The year's share taken, compounded over the part (two halves take what the whole does).
        local rate = math.max(self.minTake, math.min(self.maxTake, (ratio - rates.conquestRatio) / 2))
        local take = 1 - (1 - rate) ^ years
        if weak.stations - weak.stations * take < self.drivenOut then take = 1 end
        local moved = model:shift(s, weak, strong.faction, math.min(1, take), self.kept)
        model:remnant(model.Remnant.Wreckage, s, weak.faction, moved * (1 - self.kept), r.warEvent, strong.faction)
        if take >= 1 and before >= 1 and s.owner ~= weak.faction then
            local winner = model.factions[strong.faction]
            local admiral = model:admiralAt(winner, s.id)
            model:record(model.Kind.Seizure, { actors = { strong.faction, weak.faction }, figures = { admiral.id },
                place = s.id, magnitude = 0.5 + before / 5, cause = r.warEvent })
        end
    else
        local wrecked = weak.stations * (1 - (1 - self.raidShare) ^ years)
        weak.stations = weak.stations - wrecked
        model:remnant(model.Remnant.Wreckage, s, weak.faction, wrecked, r.warEvent, strong.faction)
        weak.pop = weak.pop * (1 - self.raidShare * 0.5) ^ years
        -- The chronicle tells of the first station a war wrecks in a system.
        if math.floor(before) > math.floor(weak.stations) and weak.raided ~= r.warEvent then
            weak.raided = r.warEvent
            model:record(model.Kind.Raid, { actors = { strong.faction, weak.faction }, place = s.id,
                magnitude = 0.5, cause = r.warEvent })
        end
    end
    r.weariness = r.weariness + (before - weak.stations) * self.wearinessPerStation
end

return CivConflictProcess
