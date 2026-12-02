-- Design: doc/script/history.md

---The civilization model's census (`CivModel`): every `everyYears`, each living faction's systems
---(those it controls, and those it holds stations in), its stations and people wherever they are, its
---fleet, wars and era, kept in its `census` for the annals (`Annals`) to find its
---eras in: when it grew, warred, flourished and declined.
---@class CivStatsProcess
local CivStatsProcess = Class("CivStatsProcess", function(self)
    self.name = "stats"
    self.everyYears = 25
end)

---@param model CivModel
---@param years number
function CivStatsProcess:step(model, years)
    if model.year % self.everyYears >= years then return end
    local alive, owned = model:territory()
    local byFaction = model:holdingsByFaction()
    for _, faction in ipairs(alive) do
        local systems = owned[faction.id] or {}
        local stations, pop, held = 0, 0, 0
        for _, entry in ipairs(byFaction[faction.id] or {}) do
            local h = entry[2]
            stations, pop = stations + h.stations, pop + h.pop
            if h.stations > 0 then held = held + 1 end
        end
        faction.census = faction.census or {}
        faction.census[#faction.census + 1] = {
            year = model.year, systems = #systems, held = held, stations = stations, pop = pop, fleet = faction.fleet,
            wars = faction.wars, era = faction.era, ruler = faction.ruler,
        }
    end
end

return CivStatsProcess
