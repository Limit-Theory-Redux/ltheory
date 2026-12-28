local Colors = require("Shared.Generation.Emblems.EmblemColors")
local NameCulture = require("Shared.History.NameCulture")

-- Design: doc/script/emblems.md

---What a faction's emblem is made from, read from the history (`CivModel`): only what stays as it was when the faction
---rose, so that its emblem stays too. Plain data; it changes nothing.
---@class EmblemFactsReader
local EmblemFacts = {}

---@class EmblemFacts
---@field id integer
---@field seed integer the faction's own
---@field people integer its people's: a realm that splits off another shares it
---@field kind string the kind of state (`NameCulture.KindOfPolity`), "Player" for the player's own
---@field voice string how its people tell their history (`NameCulture.Voices`)
---@field star string its first star's type, or "Several", "Rocks", "Nebula" (`EmblemFacts.star`)
---@field livable number 0..1, its home system
---@field living string|nil the trait its cradle gave it (`CivModel.Origin`)
---@field hue number the colour the maps give it
---@field age number years it has stood
---@field parent integer|nil the faction it came out of
---@field broke boolean|nil it left its parent, and didn't stay loyal

local M = 2147483647

---@param parts (string|number)[]
---@return integer
local function hash(parts)
    local h = 7919
    for _, part in ipairs(parts) do
        for i = 1, #tostring(part) do h = (h * 48271 + tostring(part):byte(i)) % M end
    end
    return h
end

---What stands in a system's sky.
---@param stars integer how many stars it has
---@param primary string its first star's type (`Enums.Gen.StarTypes`)
---@param resources table<string, number>|nil its riches by kind, 0..1
---@param nebula boolean|nil it lies in a nebula
---@return string
function EmblemFacts.star(stars, primary, resources, nebula)
    if stars > 1 then return "Several" end
    if nebula then return "Nebula" end
    if resources and (resources.Metals or 0) >= 0.9 then return "Rocks" end
    return primary
end

---@param model CivModel
---@param faction CivFaction
---@param sky fun(system: integer): string what stands in a system's sky (`EmblemFacts.star`)
---@param hue fun(id: integer): number, number, number the maps' colour, as displayed
---@return EmblemFacts
function EmblemFacts.of(model, faction, sky, hue)
    local culture = faction.culture or {}
    local event = faction.foundingEvent and model.events[faction.foundingEvent]
    local kinds = model.Kind
    local parent = event and (event.kind == kinds.Schism or event.kind == kinds.Charter) and event.actors[2] or nil
    local home = faction.cradle and model.systems[faction.cradle]
    -- One that came out of another holds no traits of its own: it lives as its parent did.
    local origin = faction.origin or {}
    if #origin == 0 and parent and model.factions[parent] then origin = model.factions[parent].origin or {} end
    local seed = hash({ model.streamSeed or 1, ":", faction.id })
    return {
        id = faction.id, seed = seed,
        -- The same for all who come of one people; an older game's by its vowels, which never change (`NameCulture`).
        people = hash({ model.streamSeed or 1, culture.people or table.concat(culture.nuclei or { "?" }),
            culture.voice or "" }),
        kind = faction.player and "Player" or NameCulture.KindOfPolity[culture.polity or ""] or "Kingdom",
        voice = culture.voice or "annals", star = home and sky(home.id) or "G",
        livable = home and home.habitability or 0.5, living = origin[seed % math.max(1, #origin) + 1],
        hue = Colors.hueOf(hue(faction.id)),
        age = math.max(0, model.year - (faction.founded or model.year)), parent = parent,
        broke = parent ~= nil and event.kind == kinds.Schism and event.outcome ~= "loyal" and event.outcome ~= "vassal"
            or nil,
    }
end

---The history's factions from the `first` on, in the order they were founded.
---@return EmblemFacts[]
function EmblemFacts.since(model, first, sky, hue)
    local list = {}
    for id = first, model.nextFactionId - 1 do
        local faction = model.factions[id]
        if faction then list[#list + 1] = EmblemFacts.of(model, faction, sky, hue) end
    end
    return list
end

return EmblemFacts
