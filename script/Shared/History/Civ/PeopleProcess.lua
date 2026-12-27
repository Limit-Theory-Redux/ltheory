-- Design: doc/script/history.md

local Strategy = require("Shared.History.Civ.StrategyProcess")
local Reasons = require("Shared.History.Reasons")

---The civilization model's rulers (`CivModel`): each faction has one, who ages and dies (more likely
---the older), and is followed by an heir of the same family (a dynasty), or by the best of the faction's
---officers (`CivStrategyProcess.successor`), an outsider when it has none: in hard times or after a cruel
---ruler, in a coup. A ruler with a living rival who rules a faction at war with theirs may be assassinated,
---the less likely the better they are guarded. Every succession, coup and assassination is an event, caused
---by what ended the ruler before.
---@class CivPeopleProcess
local CivPeopleProcess = Class("CivPeopleProcess", function(self)
    self.name = "people"
    -- A ruler's yearly chance of death: a base, and more each year past `oldAge`.
    self.deathBase = 0.01
    self.deathPerYear = 0.006
    self.oldAge = 50
    -- An heir follows a ruler this often; otherwise an outsider, in a coup when times are hard.
    self.heirChance = 0.65
    -- A ruler whose rival rules an enemy is assassinated this often a year.
    self.assassinationChance = 0.03
end)

---@param model CivModel
---@param years number
function CivPeopleProcess:step(model, years)
    local alive = model:territory()
    for _, faction in ipairs(alive) do
        local ruler = model.figures[faction.ruler]
        if ruler then
            local age = model.year - ruler.born
            local deathRate = self.deathBase + math.max(0, age - self.oldAge) * self.deathPerYear
            local rival = ruler.rival and model.figures[ruler.rival]
            local enemy = rival and model:living(rival) and model.factions[rival.faction]
            local murdered = enemy and enemy.alive and model:relation(faction.id, enemy.id).war
                and model:happens(ruler, "murder",
                    self.assassinationChance * (1.4 - Strategy.guarded(model, faction)), years)
            if murdered then
                local event = model:record(model.Kind.Assassination, { actors = { faction.id, enemy.id }, figures = { ruler.id, rival.id },
                    magnitude = 2 + ruler.fame / 10, cause = faction.lastWar })
                model:retire(ruler, "assassinated")
                self:succeed(model, faction, ruler, event)
            elseif model:happens(ruler, "death", deathRate, years) then
                model:retire(ruler, "died")
                self:succeed(model, faction, ruler, nil)
            end
        end
    end
end

---The ruler's successor: an heir of the family, or an officer of the faction or an outsider (by a coup
---in hard times or after a
---cruel ruler), recorded as a succession or coup caused by `cause`.
---@param model CivModel
---@param faction CivFaction
---@param ruler CivFigure The ruler who is gone
---@param cause integer|nil
function CivPeopleProcess:succeed(model, faction, ruler, cause)
    local heir = model:draw(faction) < self.heirChance
    local hard = faction.wars > 0 or faction.brokeYears > 0 or model:hasTrait(ruler, "cruel")
    local next
    if heir then
        next = model:newFigure(faction, "ruler", { family = ruler.family, parent = ruler.id })
    else
        next = Strategy.successor(model, faction, ruler) or model:newFigure(faction, "ruler", {})
    end
    ruler.successor = next.id
    faction.ruler = next.id
    local kind = (not heir and hard) and model.Kind.Coup or model.Kind.Succession
    local why, whyOf
    if kind == model.Kind.Coup then why, whyOf = Reasons.coup(model, faction, ruler) end
    model:record(kind, { actors = { faction.id }, figures = { next.id, ruler.id }, why = why, whyOf = whyOf,
        outcome = heir and "heir" or (hard and "coup" or "chosen"), magnitude = 1 + ruler.fame / 20, cause = cause })
end

return CivPeopleProcess
