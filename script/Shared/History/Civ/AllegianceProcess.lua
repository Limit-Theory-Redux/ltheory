local Ways = require("Shared.History.Ways")
local Order = require("Shared.History.Civ.OrderProcess")
local Reasons = require("Shared.History.Reasons")

-- Design: doc/script/history.md

---The civilization model's allegiance (`CivModel:pledge`): each sub-faction's loyalty drifts toward
---what its lot makes it, and the factions act on it.
---
---Loyalty is lifted by standing well with the liege, and pulled down by:
--- - the generations since it swore (the bond fades);
--- - outgrowing the liege;
--- - desperation (a treasury that can't pay its upkeep);
--- - the levy it pays (`EconomyProcess`), as a share of its tax;
--- - a different origin;
--- - the liege's wars.
---A sub-faction whose only gate leads into its liege's space is a little more loyal (`Shared/History/Ways`).
---
---What comes of it, each in the chronicle (`Kind.Allegiance`):
--- - **independent**: a sub-faction little loyal breaks away. If it is strong against its liege, the
---   tension between them is high enough for war; if it is weak, the split is cold.
--- - **switched**: a sub-faction of middling loyalty goes over to a neighbouring governor of its origin, or
---   one stronger than its liege, that it is at peace with.
--- - **absorbed**: a weak independent faction of one system joins a far stronger neighbouring governor of
---   its origin that it gets on with.
---
---A sub-faction that outgrows its liege in a system takes it in peace (`ControlProcess`'s dominance,
---told as a rise).
---@class CivAllegianceProcess
local CivAllegianceProcess = Class("CivAllegianceProcess", function(self)
    self.name = "allegiance"
    -- How fast loyalty moves toward its target: this share of the way a year.
    self.drift = 0.1
    -- The loyalty with nothing for or against.
    self.baseLoyalty = 0.75
    -- Below this loyalty a sub-faction may break away, at up to `breakChance` a year (none at it, all of
    -- it at loyalty 0); below `switchAt` it may go over to another governor, at `switchChance` a year.
    self.breakAt, self.breakChance = 0.35, 0.06
    self.switchAt, self.switchChance = 0.45, 0.015
    -- A sub-faction this strong against its liege (stations and fleet) that breaks away goes to war.
    self.warRatio = 0.5
    -- An independent faction of at most `absorbSystems` systems, under `absorbRatio` of a neighbouring
    -- governor's strength, joins it at `absorbChance` a year.
    self.absorbSystems, self.absorbRatio, self.absorbChance = 1, 0.2, 0.004
    -- The bond fades with the years since it swore: by `fade` over `fadeYears`.
    self.fade, self.fadeYears = 0.25, 400
end)

---What each living faction weighs: its stations everywhere, and its fleet as a holding's is weighed
---(`CivModel:influence`).
---@param model CivModel
---@return table<integer, number>
local function strengths(model)
    local byFaction = model:holdingsByFaction()
    local strength = {}
    local alive = model:territory()
    for _, f in ipairs(alive) do
        local s = f.fleet * 0.5 / model.rates.fleetPerStation
        for _, entry in ipairs(byFaction[f.id] or {}) do s = s + entry[2].stations end
        strength[f.id] = s
    end
    return strength
end

---Whether `faction` is `other` or among its lieges, up the chain (so `other` swearing to it would make a
---ring).
---@param model CivModel
---@param faction CivFaction
---@param other CivFaction
---@return boolean
local function above(model, faction, other)
    local seen, f = {}, other
    while f and not seen[f.id] do
        if f.id == faction.id then return true end
        seen[f.id] = true
        f = f.liege and model.factions[f.liege] or nil
    end
    return false
end

---Whether the only way out of a faction's own systems leads to its liege's.
---@param model CivModel
---@param sub CivFaction
---@param liege CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@return boolean
local function boundTo(model, sub, liege, held)
    local out = nil
    for _, entry in ipairs(held) do
        if entry[1].owner == sub.id then
            for _, id in ipairs(Ways.from(entry[1])) do
                local owner = model.systems[id].owner
                if owner ~= sub.id then
                    if out or owner ~= liege.id then return false end
                    out = owner
                end
            end
        end
    end
    return out ~= nil
end

---The loyalty `sub` drifts toward under `liege`.
---@param model CivModel
---@param sub CivFaction
---@param liege CivFaction
---@param ratio number Its strength against its liege's
---@param held { [1]: CivSystem, [2]: CivHolding }[] The sub-faction's holdings
---@return number
function CivAllegianceProcess:target(model, sub, liege, ratio, held)
    local standing = math.max(0, math.min(1, 1 - model:relation(sub.id, liege.id).tension / model.rates.warAt))
    local target = self.baseLoyalty + 0.2 * (standing - 0.5)
    -- Outgrowing it: nothing up to 0.6 of its strength, all this term can take from twice its strength on.
    target = target - 0.8 * math.max(0, math.min(1, (ratio - 0.6) / 1.4))
    if sub.brokeYears > 0 then target = target - 0.15 end
    target = target - 0.5 * (sub.levyShare or 0)
    if not model:sameOrigin(sub, liege) then target = target - 0.1 end
    target = target - self.fade * math.max(0, math.min(1, (model.year - (sub.swornAt or model.year)) / self.fadeYears))
    target = target + (sub.temper or 0)
    target = target - 0.05 * math.min(liege.wars, 3)
    if not Ways.isOpen(model) and boundTo(model, sub, liege, held) then
        target = target + Ways.rules(model).onlyGate
    end
    return math.max(0, math.min(1, target))
end

---The governors next to the faction: the owners of the systems linked to those it holds stations in,
---and of those systems themselves, but itself and its liege. In id order.
---@param model CivModel
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@param faction CivFaction
---@return CivFaction[]
local function neighbours(model, held, faction)
    local found, list = {}, {}
    local function add(id)
        if id and id ~= faction.id and id ~= faction.liege and not found[id] then
            local g = model.factions[id]
            -- (Whoever swears to the player asks them.)
            if g and g.alive and not g.player then
                found[id] = true
                list[#list + 1] = g
            end
        end
    end
    for _, entry in ipairs(held) do
        local s = entry[1]
        add(s.owner)
        for _, id in ipairs(Ways.from(s)) do add(model.systems[id].owner) end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

---@param model CivModel
---@param years number
function CivAllegianceProcess:step(model, years)
    local alive, owned = model:territory()
    local strength = strengths(model)
    local byFaction = model:holdingsByFaction()
    local kept = (1 - self.drift) ^ years
    local shelter = Ways.rules(model)
    -- In id order, each faction once: a faction that changed its allegiance this step is left for the next.
    local acted = {}
    for _, sub in ipairs(alive) do
        local liege = model:liegeOf(sub)
        if liege and not acted[sub.id] then
            local ratio = (strength[sub.id] or 0) / math.max(1e-6, strength[liege.id] or 0)
            local target = self:target(model, sub, liege, ratio, byFaction[sub.id] or {})
            sub.loyalty = target + (sub.loyalty - target) * kept
            if sub.loyalty < self.breakAt and model:happens(sub, "breakAway",
                self.breakChance * (self.breakAt - sub.loyalty) / self.breakAt, years) then
                self:breakAway(model, sub, liege, ratio, owned)
                acted[sub.id] = true
            elseif sub.loyalty < self.switchAt and model:happens(sub, "switchLiege", self.switchChance, years) then
                if self:switchLiege(model, sub, liege, byFaction[sub.id] or {}, strength) then acted[sub.id] = true end
            end
        elseif not liege and not acted[sub.id] and #(owned[sub.id] or {}) <= (shelter.shelterSystems or -1)
            and model:happens(sub, "shelter", shelter.shelterChance, years) then
            if self:absorb(model, sub, byFaction[sub.id] or {}, strength, shelter.shelterRatio) then
                acted[sub.id] = true
            end
        elseif not liege and not acted[sub.id] and #(owned[sub.id] or {}) <= self.absorbSystems
            and model:happens(sub, "absorb", self.absorbChance, years) then
            if self:absorb(model, sub, byFaction[sub.id] or {}, strength) then acted[sub.id] = true end
        end
    end
    -- A liege that fell this step has freed its sub-factions already (`CivModel:collapse`); one gone without
    -- a collapse (its last stations lost) frees them here.
    for _, f in ipairs(alive) do
        if f.alive and f.liege and not model:liegeOf(f) then model:pledge(f, nil) end
    end
end

---The sub-faction breaks away from its liege: at war's edge if it is strong against it, else coldly.
---@param model CivModel
---@param sub CivFaction
---@param liege CivFaction
---@param ratio number
---@param owned table<integer, CivSystem[]>
function CivAllegianceProcess:breakAway(model, sub, liege, ratio, owned)
    local why, whyOf = Reasons.unrest(model, sub, liege, ratio, self)
    model:pledge(sub, nil)
    local r = model:relation(sub.id, liege.id)
    local war = ratio >= self.warRatio
    r.tension = model.rates.warAt * (war and 1 or 0.5)
    r.lastEvent = model:record(model.Kind.Allegiance, { actors = { sub.id, liege.id },
        figures = { sub.ruler }, outcome = "independent", magnitude = 1 + #(owned[sub.id] or {}) + (war and 1 or 0),
        why = why, whyOf = whyOf })
end

---The sub-faction goes over to a neighbouring governor of its origin, or one stronger than its liege, at
---peace with it and not below it; the first in id order. Returns whether it did.
---@param model CivModel
---@param sub CivFaction
---@param liege CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@param strength table<integer, number>
---@return boolean
function CivAllegianceProcess:switchLiege(model, sub, liege, held, strength)
    for _, g in ipairs(neighbours(model, held, sub)) do
        local fits = model:sameOrigin(sub, g) or (strength[g.id] or 0) > (strength[liege.id] or 0)
        if fits and not model:atWar(g.id, sub.id) and not above(model, sub, g) then
            model:pledge(sub, g, 0.6)
            model:relation(sub.id, g.id).tension = 0
            local old = model:relation(sub.id, liege.id)
            old.tension = old.tension + 0.5 * model.rates.warAt
            old.lastEvent = model:record(model.Kind.Allegiance, { actors = { sub.id, liege.id, g.id },
                figures = { sub.ruler }, outcome = "switched", magnitude = 2, whyOf = g.id,
                why = model:sameOrigin(sub, g) and Reasons.Why.Kin or Reasons.Why.Strong })
            model:relation(sub.id, g.id).lastEvent = old.lastEvent
            return true
        end
    end
    return false
end

---A weak independent faction joins a far stronger neighbouring governor of its origin that it gets on
---with (tension under half of war's). Where it seeks shelter, the governor may be of any origin, and all
---that is sworn to it counts for its strength. Returns whether it did.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@param strength table<integer, number>
---@param shelter number|nil Its strength against the governor's realm, at most, when it seeks shelter
---@return boolean
function CivAllegianceProcess:absorb(model, faction, held, strength, shelter)
    if shelter and Order.isFreehold(faction) then return false end
    local own = strength[faction.id] or 0
    for _, g in ipairs(neighbours(model, held, faction)) do
        local theirs = strength[g.id] or 0
        if shelter then
            for _, sub in ipairs(model:subjectsOf(g)) do theirs = theirs + (strength[sub.id] or 0) end
        end
        if (shelter and not Order.isFreehold(g) or model:sameOrigin(faction, g))
            and own < (shelter or self.absorbRatio) * theirs
            and not model:atWar(g.id, faction.id) and not above(model, faction, g)
            and model:relation(faction.id, g.id).tension < 0.5 * model.rates.warAt then
            model:pledge(faction, g, 0.6)
            local r = model:relation(faction.id, g.id)
            r.tension = 0
            r.lastEvent = model:record(model.Kind.Allegiance, { actors = { faction.id, g.id },
                figures = { faction.ruler }, outcome = "absorbed", magnitude = 1, whyOf = g.id,
                why = shelter and Reasons.Why.Shelter or Reasons.Why.Kin })
            return true
        end
    end
    return false
end

return CivAllegianceProcess
