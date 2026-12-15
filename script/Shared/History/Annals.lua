-- Design: doc/script/history.md

---The annals of a finished history (`CivModel`): what is worth telling, and how a faction's life falls
---into eras. Run once after the history; plain data in, plain data out (it runs on a worker too).
--- - **Importance:** each event scores its magnitude, raised by the fame of its figures and by how much
---   followed from it (the events it caused, two steps deep). The top `notableShare` are notable, and
---   always the weighty turning points (foundings, schisms, collapses, a faction's end, a coup or murder
---   of `turningMagnitude` or more, a capital taken).
--- - **Eras:** a faction's census (`CivStatsProcess`) is read in spans: growing (more systems), at war
---   (wars most of the span), flourishing (peace and growing stations or a new tech era), declining
---   (fewer systems), or quiet. Runs of one kind become an era, named from its ruler's family or the
---   faction's own words.
--- - **Timelines:** per faction, its eras with their notable events and the minor ones folded into
---   counts by kind.
---@class Annals
local Annals = Class("Annals", function(self, model, options)
    options = options or {}
    self.model = model
    self.notableShare = options.notableShare or 0.08
    -- A turning point (a founding, schism, collapse, a faction's end, a coup or a murder) is always
    -- notable from this magnitude on.
    self.turningMagnitude = options.turningMagnitude or 3
    self.minEraYears = options.minEraYears or 75
    ---@type table<integer, number> Event id -> score
    self.scores = {}
    ---@type table<integer, boolean> Event id -> notable
    self.notable = {}
    ---@type table<integer, { name: string, kind: string, from: number, to: number, notable: integer[], minor: table<string, integer> }[]>
    self.eras = {}
end)

-- Kinds that always make the annals.
local TURNING = {
    founding = true, charter = true, allegiance = true, schism = true, collapse = true, extinction = true,
    assassination = true, coup = true,
}

---Scores every event and marks the notable ones.
function Annals:score()
    local model = self.model
    local caused = {}
    for _, e in ipairs(model.events) do
        if e.cause then caused[e.cause] = (caused[e.cause] or 0) + 1 end
    end
    local list = {}
    for _, e in ipairs(model.events) do
        local fame = 0
        for _, id in ipairs(e.figures or {}) do fame = fame + model.figures[id].fame end
        -- What followed from it, two steps deep.
        local followed = caused[e.id] or 0
        local score = e.magnitude * (1 + fame / 40) * (1 + 0.5 * followed)
        if e.kind == "conquest" and e.outcome == "capital" then score = score * 3 end
        self.scores[e.id] = score
        list[#list + 1] = e
    end
    table.sort(list, function(a, b)
        local sa, sb = self.scores[a.id], self.scores[b.id]
        if sa ~= sb then return sa > sb end
        return a.id < b.id
    end)
    local keep = math.ceil(#list * self.notableShare)
    for i, e in ipairs(list) do
        local turning = TURNING[e.kind] and (e.magnitude >= self.turningMagnitude or e.kind == "founding")
        if i <= keep or turning or (e.kind == "conquest" and e.outcome == "capital") then self.notable[e.id] = true end
    end
end

---The kind of a census span: growing, war, flourishing, declining or quiet.
local function spanKind(a, b)
    if b.wars > 0 and a.wars > 0 then return "war" end
    if b.systems > a.systems then return "growth" end
    if b.systems < a.systems then return "decline" end
    if b.era > a.era or b.stations > a.stations * 1.05 then return "flourishing" end
    return "quiet"
end

local ERA_NAMES = {
    founding = { "the Founding", "the First Days" },
    growth = { "the Expansion", "the Age of Settlement", "the Great Reach" },
    war = { "the Long War", "the War Years", "the Age of Iron" },
    flourishing = { "the Golden Age", "the Flowering", "the Age of Plenty" },
    decline = { "the Decline", "the Twilight", "the Contraction" },
    quiet = { "the Quiet Years", "the Long Peace" },
}

---Finds each faction's eras in its census and files its events under them.
function Annals:findEras()
    local model = self.model
    for id, faction in ipairs(model.factions) do
        local census = faction.census or {}
        local eras = {}
        local function open(kind, from)
            local names = ERA_NAMES[kind]
            eras[#eras + 1] = { kind = kind, from = from, to = from, name = names[(faction.id + #eras) % #names + 1],
                notable = {}, minor = {} }
        end
        open("founding", faction.founded)
        for i = 2, #census do
            local kind = spanKind(census[i - 1], census[i])
            local current = eras[#eras]
            if kind ~= current.kind and census[i].year - current.from >= self.minEraYears then
                -- The family that ruled when it began names it: "the Golden Age of the Gochok".
                local rulerId = census[i - 1].ruler
                open(kind, census[i - 1].year)
                local ruler = rulerId and model.figures[rulerId]
                if ruler and kind ~= "quiet" then eras[#eras].name = eras[#eras].name .. " under the " .. ruler.family end
            end
            eras[#eras].to = census[i].year
        end
        -- The census stops before the end; the last era runs on to it, or to now while the faction lives.
        eras[#eras].to = faction.fell or model.year
        self.eras[id] = eras
    end
    -- Events under the eras of the factions they concern: notable ones listed, minor ones counted.
    -- What is told of a faction after its end (its wars ending) goes under its last era.
    for _, e in ipairs(model.events) do
        for _, factionId in ipairs(e.actors) do
            local eras = self.eras[factionId] or {}
            local filed = nil
            for _, era in ipairs(eras) do
                if e.year >= era.from and e.year <= era.to then filed = era break end
            end
            if not filed and #eras > 0 and e.year > eras[#eras].to then filed = eras[#eras] end
            if filed and self.notable[e.id] then
                filed.notable[#filed.notable + 1] = e.id
            elseif filed then
                filed.minor[e.kind] = (filed.minor[e.kind] or 0) + 1
            end
        end
    end
end

---Scores, finds the eras and files the events.
---@return Annals self
function Annals:compile()
    self:score()
    self:findEras()
    return self
end

return Annals
