local Registry = require("Core.ECS.Registry")
local RadioLines = require("Config.Gen.Radio.RadioLines")
local Items = require("Shared.Registries.Items")
local Recipes = require("Shared.Definitions.RecipeDefs")
local EntityName = require("Shared.Helpers.EntityName")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local SimClock = require("Shared.Helpers.SimClock")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local MarketRules = require("Shared.Economy.MarketRules")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Economy = require("Modules.Economy.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local RadioSystem = require("Modules.Comms.Systems.RadioSystem")

for kind, line in pairs(require("Config.Gen.Radio.DockmasterLines")) do RadioLines[kind] = line end

-- Design: doc/script/radio.md ("Dockmasters")

---The one who speaks for a station: a name and a voice, no simulated person. The name is one of the station's
---people (`SpawnNames.cultureFor`) and comes from the station, so it is the same each time it is asked for.
---
---A dockmaster calls the player as a mission of the guided start is given (`brief`) and after the first sale
---(`thank`). What they say of the world is looked up as they say it: what the station is short of and why
---(`ShortageComponent`), whom its realm is at war with, which ship a pirate robbed, who waits for the metal
---the player's ore becomes. What nothing is known of is not said.
---@class Dockmasters
local Dockmasters = {}

-- Seconds after a mission is given until its call, and after a sale until the thanks.
local BRIEF_S, THANKS_S = 3, 1
-- Goods named of all a station buys, and how many recipes metal is followed through from an ore.
local GOODS_MOST, CHAIN_MOST = 2, 3
-- Raiders whose last prey is remembered.
local PREY_MOST = 64

-- The guided start's missions a dockmaster has something to say to, and the call.
local CALLS = {
    GuideFly = "guideFly", GuideScan = "guideScan", GuideFind = "guideFind", GuideMine = "guideMine",
    GuideDock = "guideDock", GuideFight = "guideFight",
}

---@type { raider: integer, name: string }[] The ships raiders robbed, oldest first
local prey = {}

local function spawner() return require("Modules.Spawning.Systems.SpawnerSystem") end
local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end

---@param station Entity
---@return Entity|nil
local function ownerOf(station)
    local ownership = station:get(Economy.Ownership)
    return ownership and Registry:alive(ownership:getOwner()) or nil
end

---A station's dockmaster.
---@param station Entity
---@return string
function Dockmasters.nameOf(station)
    local PeopleManager = require("Modules.People.Managers.PeopleManager")
    local culture, systemId = require("Modules.Spawning.Managers.SpawnNames").cultureFor(spawner(), ownerOf(station))
    local cmp = station:get(NameComponent)
    local rng = RNG.Create(Hash.FNVStr64(string.format("dockmaster/%s/%s", tostring(systemId),
        cmp and cmp:getFirstName() or "")))
    local given, family
    if culture then given, family = culture:personName(rng) else given, family = PeopleManager:nameFor(rng) end
    return given .. " " .. family
end

-- What is so ------------------------------------------------------------------------------------------

local BECAUSE = {
    raid = "raiders took it from our stores",
    convoy = "the convoy that was bringing it was lost",
    ship = "%s was lost on its way here",
    station = "%s made it for us, and it is gone",
}

---Why a station is short of something, as the end of a sentence; empty when that isn't known.
---@param cause { kind: string, name: string|nil }|nil
---@return string
function Dockmasters.because(cause)
    local text = cause and BECAUSE[cause.kind]
    if not text or text:find("%%s") and not cause.name then return "" end
    return ": " .. (cause.name and text:format(cause.name) or text)
end

---What a station is short of, `item` before anything else, the longest lack first; nil when it lacks nothing.
---@param station Entity
---@param item integer|nil
---@return integer|nil item, table|nil cause
function Dockmasters.lackOf(station, item)
    local shortage = station:get(Economy.Shortage)
    if not shortage then return nil, nil end
    local best, since
    for id in pairs(shortage.watch) do
        local at = shortage:shortSince(id)
        local older = not since or at and (at < since or at == since and id < best)
        if at and (id == item or older and (not item or best ~= item)) then
            best, since = id, at
        end
    end
    local seen = best and shortage.watch[best]
    return best, seen and seen.cause or nil
end

---A realm the station's is at war with, the one with stations here before another; nil in peace.
---@param station Entity
---@return string|nil name
function Dockmasters.enemyOf(station)
    local history = liveHistory()
    local model, faction = history:model(), FactionManager:factionOf(station)
    local realm = faction and (FactionManager:liegeOf(faction) or faction)
    local own = model and realm and history.factionOf[realm.id]
    if not own then return nil end
    local best, bestHere
    for _, other in ipairs((model:territory())) do
        local here = history.liveOf[other.id] ~= nil
        if model:atWar(own, other.id) and (not best or here and not bestHere) then best, bestHere = other, here end
    end
    return best and best.name or nil
end

---The goods a station buys, by name, the most wanted first.
---@param station Entity
---@return string[]
local function goodsOf(station)
    local production, names = station:get(Economy.Production), {}
    local flows = production and MarketRules.flows(production:getLines())
    local items = {}
    for itemId in pairs(flows and flows.inputs or {}) do items[#items + 1] = itemId end
    table.sort(items, function(a, b)
        local ra, rb = flows.rates[a] or 0, flows.rates[b] or 0
        if ra ~= rb then return ra > rb end
        return a < b
    end)
    for i = 1, math.min(GOODS_MOST, #items) do names[i] = Items:displayName(items[i]) end
    return names
end

---Why a station wants what it wants, in a sentence: a shortage, else a war, else only what it buys.
---@param station Entity
---@param item integer|nil What it is asked about
---@return string
function Dockmasters.reason(station, item)
    local lack, cause = Dockmasters.lackOf(station, item)
    if lack then return string.format("We're short of %s%s.", Items:displayName(lack), Dockmasters.because(cause)) end
    local enemy = Dockmasters.enemyOf(station)
    if enemy then return string.format("We're at war with %s.", enemy) end
    local goods = goodsOf(station)
    if #goods == 0 then return "Our docks are open." end
    return string.format("We buy %s.", table.concat(goods, " and "))
end

---What an ore becomes, step by step: item ids.
---@param item integer
---@return table<integer, boolean>
function Dockmasters.madeFrom(item)
    local made, from = {}, { [item] = true }
    for _ = 1, CHAIN_MOST do
        local next = {}
        for _, recipe in pairs(Recipes) do
            local uses = false
            for _, input in ipairs(recipe.inputs) do uses = uses or from[input.item.id] == true end
            for _, output in ipairs(uses and recipe.outputs or {}) do
                local id = output.item.id
                if not made[id] then made[id], next[id] = true, true end
            end
        end
        from = next
    end
    return made
end

---Who waits for something made from an ore: a building site that misses it, else a station short of it.
---@param item integer
---@param seller Entity|nil The station the ore was sold at, which is not named
---@return Entity|nil place, integer|nil metal
function Dockmasters.waitingFor(item, seller)
    local made = Dockmasters.madeFrom(item)
    local Sites = require("Modules.Construction.Managers.ConstructionSites")
    local places = {}
    for site in Registry:view(require("Modules.Construction.Components").ConstructionSite) do
        places[#places + 1] = site
    end
    table.sort(places, function(a, b) return a.id < b.id end)
    for _, site in ipairs(places) do
        for _, g in ipairs(Sites.stateOf(site).missing) do
            if made[g.item] then return site, g.item end
        end
    end
    for _, entry in ipairs(spawner().stations) do
        local station = Registry:alive(entry.entity)
        if station and not (seller and station.id == seller.id) then
            local lack = Dockmasters.lackOf(station)
            if lack and made[lack] then return station, lack end
        end
    end
    return nil, nil
end

-- Speaking ---------------------------------------------------------------------------------------------

---The station nearest the player that isn't hostile to them.
---@return Entity|nil
function Dockmasters.nearest()
    local ship = PlayerManager:getShip()
    if not ship then return nil end
    local here, best, least = EntityPosition.Get(ship), nil, math.huge
    local PlayerStance = require("Modules.Player.Managers.PlayerStance")
    for _, entry in ipairs(spawner().stations) do
        local station = Registry:alive(entry.entity)
        if station and not station:get(Economy.Fence) and PlayerStance.of(station, ship) ~= "hostile" then
            local d = here:distance(EntityPosition.Get(station))
            if d < least then best, least = station, d end
        end
    end
    return best
end

---Has a station's dockmaster call the player.
---@param station Entity
---@param kind string A `DockmasterLines` kind
---@param names table<string, string>
---@param afterS number
---@return boolean waits
function Dockmasters.call(station, kind, names, afterS)
    names.who = Dockmasters.nameOf(station)
    return RadioSystem:ask { kind = kind, sender = station, station = station, from = SimClock:now() + afterS,
        names = names }
end

---Has a dockmaster say what a mission of the guided start is for: the mission's station's, else the nearest's.
---@param view MissionView
function Dockmasters.brief(view)
    local kind = CALLS[view.data.kind]
    local roles, kinds = view.ctx.roles, view.ctx.kinds
    local station = roles.station and Registry:alive(roles.station.id) or kind and Dockmasters.nearest()
    if not kind or not station then return end
    local item = roles.field and kinds.field.props.item.get(roles.field, view.ctx) or nil
    local names = { why = Dockmasters.reason(station, item), ore = item and Items:displayName(item) or nil }
    if roles.pirate then
        names.pirate = EntityName.of(roles.pirate, "a fighter")
        for _, robbery in ipairs(prey) do
            if robbery.raider == roles.pirate.id then names.victim = robbery.name end
        end
    end
    Dockmasters.call(station, kind, names, BRIEF_S)
end

---The haul the player may take to a place for a good, or nil.
---@param place Entity
---@param item integer
---@return Entity|nil project
local function haulTo(place, item)
    local market = place
    if place:get(require("Modules.Construction.Components").ConstructionSite) then
        market = require("Modules.Construction.Managers.ConstructionSites").marketOf(place)
    end
    for _, row in ipairs(market and require("Modules.Player.Managers.PlayerContracts"):open() or {}) do
        local data = row.playable and row.kind == "haul"
            and require("Modules.Projects.Managers.ProjectManager"):dataOf(row.project)
        if data and data.contract.item == item and data.contract.station == market.id then return row.project end
    end
    return nil
end

---Thanks the player for ore sold, and names who waits for the metal it becomes. A haul open to them is offered
---beside their other missions.
---@param station Entity
---@param item integer
function Dockmasters.thank(station, item)
    local place, metal = Dockmasters.waitingFor(item, station)
    local names = {}
    if place then
        names.place, names.metal = EntityName.of(place, "A station"), Items:displayName(metal)
        local project = haulTo(place, metal)
        if project then require("Modules.Missions.Sources.ContractMissions").offer(project, "haul") end
    end
    Dockmasters.call(station, "guideSold", names, THANKS_S)
end

WorldEvents:subscribe("RaidEnded", function(e)
    if e.outcome ~= "robbed" or not e.raider then return end
    local name = EntityName.kept(e.ship, nil)
    if not name then return end
    if #prey >= PREY_MOST then table.remove(prey, 1) end
    prey[#prey + 1] = { raider = e.raider.id, name = name }
end)

---Forgets who robbed whom, for a new world.
function Dockmasters.clear() prey = {} end

return Dockmasters
