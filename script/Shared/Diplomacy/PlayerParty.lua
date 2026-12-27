local NameCulture = require("Shared.History.NameCulture")
local Accords = require("Shared.Diplomacy.Accords")
local Standing = require("Shared.Diplomacy.Standing")

-- Design: doc/script/diplomacy.md ("The player in the history")

---The player in the galaxy's history. Their faction is a faction of the model (`CivFaction.player`), so leaders weigh
---it, border it, fear it and the map shows it; but nothing decides for it: no process acts for one in
---`CivModel:territory`'s list, where it is left out. What it has is the running game's, told in `facts` each tick.
---
---Without a faction the player is `Standing.ALONE`: a party with ships and money and no space.
---@class PlayerParty
local PlayerParty = {}

---@class PlayerFacts
---@field name string|nil The faction's name; nil without one
---@field given string|nil Who the player is
---@field family string|nil
---@field born number|nil The history's year
---@field traits string[]|nil
---@field fleet number Armed ships, in solo hulls
---@field treasury number Credits
---@field stations table<integer, integer> System -> the player's working stations there
---@field makes integer[]|nil The goods their stations make (`CivMarketProcess.Goods`)
---@field liege integer|nil The faction they are sworn to
---@field loyalty number|nil
---@field home integer|nil The system they founded their faction in
---@field hostile table<integer, boolean>|nil The factions here that fight them (`true`), or don't (`false`)

---The person the player is, as a figure of the history who leads the faction.
---@param model CivModel
---@param faction CivFaction
---@param facts PlayerFacts
---@param role string
---@return CivFigure
local function lead(model, faction, facts, role)
    local figure = { id = #model.figures + 1, given = facts.given or "The", family = facts.family or "captain",
        faction = faction.id, role = role, traits = facts.traits or {},
        born = facts.born or model.year - 30, deeds = {}, fame = 0, player = true }
    model.figures[figure.id] = figure
    faction.ruler = figure.id
    return figure
end

---@param model CivModel
---@param facts PlayerFacts
---@return CivFaction
local function found(model, facts)
    local id = model.nextFactionId
    model.nextFactionId = id + 1
    -- Its sounds come from its own stream, so founding it moves no other draw.
    local culture = NameCulture(model:streamOf({ id = id }))
    culture.polity = "Compact"
    local faction = { id = id, culture = culture, name = facts.name, treasury = 0, fleet = 0, research = 0, era = 2,
        aggression = 0.5, alive = true, brokeYears = 0, founded = model.year, wars = 0, player = true, origin = {} }
    model.factions[id] = faction
    if facts.home and model.systems[facts.home] then model:setCradle(faction, model.systems[facts.home]) end
    local figure = lead(model, faction, facts, "founder")
    faction.foundingEvent = model:record(model.Kind.Founding, { actors = { id }, figures = { figure.id },
        place = facts.home, magnitude = 1 })
    model.player.faction = id
    -- What the player agreed on alone is the faction's now.
    Accords.move(model, Standing.ALONE, id)
    model:changed()
    return faction
end

---Its stations in the history as the player has them.
---@param model CivModel
---@param faction CivFaction
---@param stations table<integer, integer>
local function hold(model, faction, stations)
    for _, system in ipairs(model.systems) do
        local n, h = stations[system.id] or 0, model:holding(system, faction.id)
        if n > 0 then h = h or model:hold(system, faction.id) end
        if h and h.stations ~= n then
            h.stations = n
            h.pop = math.min(math.max(h.pop, n * model.rates.popPerStation * 0.5), model:supported(system, h))
            model:tally(system)
            model:changed()
        end
    end
end

---The player as they are now, written into the history.
---@param model CivModel
---@param facts PlayerFacts
---@return CivFaction|table party
function PlayerParty.update(model, facts)
    model.player = model.player or { standing = {} }
    local player = model.player
    player.standing = player.standing or {}
    if facts.hostile then
        player.hostile = player.hostile or {}
        for id, on in pairs(facts.hostile) do player.hostile[id] = on or nil end
    end
    local faction = player.faction and model.factions[player.faction]
    if faction and not faction.alive then faction = nil end
    if faction and not facts.name then
        -- Whoever the player is now has no part in it: it is gone.
        model:collapse(faction, model.Kind.Extinction, { magnitude = 1 })
        faction, player.faction = nil, nil
    end
    if not facts.name then
        local alone = Standing.party(model, Standing.ALONE)
        alone.fleet, alone.treasury, alone.makes = facts.fleet, facts.treasury, facts.makes
        local who = facts.given and facts.given .. " " .. (facts.family or "captain")
        -- Someone else has made no promises.
        if who and alone.who and alone.who ~= who then Accords.forget(model, Standing.ALONE) end
        alone.who = who or alone.who
        return alone
    end
    faction = faction or found(model, facts)
    local word = model.accords and model.accords.words[faction.id]
    if word and rawtype(word.by) == "string" then word.by = faction.ruler end
    faction.name = facts.name
    local ruler = model.figures[faction.ruler]
    if facts.given and (ruler.given ~= facts.given or ruler.family ~= (facts.family or "captain")) then
        -- The player goes on as someone else, who leads it now.
        model:retire(ruler, "died")
        local heir = lead(model, faction, facts, "ruler")
        ruler.successor = heir.id
        model:record(model.Kind.Succession, { actors = { faction.id }, figures = { heir.id, ruler.id },
            outcome = facts.family == ruler.family and "heir" or "chosen", magnitude = 1 })
    end
    faction.fleet, faction.treasury, faction.makes = facts.fleet, facts.treasury, facts.makes
    local liege = facts.liege and model.factions[facts.liege]
    if faction.liege ~= (liege and liege.id) then model:pledge(faction, liege, facts.loyalty) end
    if liege then faction.loyalty = facts.loyalty or faction.loyalty end
    hold(model, faction, facts.stations or {})
    return faction
end

---Whether a faction and the player fight, by what the running game saw last (the player alone, or their faction), or
---are at war in the history.
---@param model CivModel
---@param id integer
---@return boolean
function PlayerParty.fights(model, id)
    local you, player = Standing.playerId(model), model.player
    return player ~= nil and player.hostile ~= nil and player.hostile[id] == true
        or you ~= Standing.ALONE and model.activeWars[model.pairKey(id, you)] == true
end

return PlayerParty
