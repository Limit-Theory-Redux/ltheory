-- Places named after the history's legends (doc/script/history.md, Places named after legends), in a Galaxy
-- new game:
-- - a share of the galaxy's places is named, in their factions' voices, and each name's story is a real event
--   of the history in that system;
-- - by a remembered battle the nearest ore field bears an admiral's name; where a faction rose and still is,
--   its first station bears its founder's;
-- - the player learns a place's story by surveying it, a station's at its dock; the map's panel then tells it;
-- - the names and what was learnt come through a save and a load.
--
--   LTHEORY_PLACES_SHOTS   a folder: a screenshot of the map with a named field picked
--
--   ./target/release/ltr History/PlaceLegendsTest
local Registry    = require('Core.ECS.Registry')
local History     = require('Shared.History')
local Level       = require('Shared.Definitions.DiscoveryDefs').Level
local Discovery   = require('Modules.Discovery')
local LegendLore  = require('Modules.Discovery.Managers.LegendLore')
local NamedPlaces = require('Modules.Discovery.Managers.NamedPlaces')
local NamedFor    = require('Modules.History').Components.NamedFor
local Spawner     = require('Modules.Spawning.Systems.SpawnerSystem')
local EntityName  = require('Modules.Core.Components.NameComponent')
local LegendGame  = require('States.App.Tests.Support.LegendGame')

local Knowledge = Discovery.Knowledge
local Legends = History.Legends

---@class PlaceLegendsTest: LegendGame
local PlaceLegendsTest = LegendGame.define("PlaceLegendsTest", { shots = 'LTHEORY_PLACES_SHOTS' })

local function battle(legend) return legend.kind == Legends.Kind.Battle and legend.notable end

---Every name the galaxy's past gives, against the history.
function PlaceLegendsTest:checkGalaxy()
    local model = self:model()
    local named, places, broken, foreign = 0, {}, 0, 0
    for _, legend in ipairs(model.legends) do
        local cradle = legend.kind == Legends.Kind.Cradle
        local name = cradle and legend.name or (battle(legend) and Legends.fieldName(model, legend)) or nil
        if name then
            named = named + 1
            places[legend.system] = true
            local event = legend.event and model.events[legend.event]
            local field = legend.remnant and model.remnants[legend.remnant]
            local at = event and (event.place or model.factions[legend.sides[1]].cradle) or field and field.system
            if at ~= legend.system then broken = broken + 1 end
            -- The words are a figure's: their family's, of the culture they were born to.
            local own = false
            for _, id in ipairs({ legend.figures[1] or 0, legend.victor or 0, legend.defender or 0 }) do
                local figure = model.figures[id]
                own = own or (figure ~= nil and name:find(figure.family, 1, true) ~= nil)
            end
            if not own then foreign = foreign + 1 end
        end
    end
    local systems = 0
    for _ in pairs(places) do systems = systems + 1 end
    Log.Info("PlaceLegendsTest: %d names in %d of %d systems", named, systems, #model.systems)
    self:check(systems >= #model.systems * 0.05, "a share of the systems has named places (%d of %d)", systems,
        #model.systems)
    self:check(broken == 0, "each name's story happened there (%d not)", broken)
    self:check(foreign == 0, "each name is one of its figures' (%d not)", foreign)
end

---The live system's named fields, by index.
local function namedFields()
    local out = {}
    for index, spec in ipairs(Spawner.fields) do
        if spec.legend then out[#out + 1] = { index = index, name = spec.name, legend = spec.legend } end
    end
    return out
end

---Whether the panel's rows tell a legend.
local function tells(rows, model, legend)
    local text = {}
    for _, row in ipairs(rows) do text[#text + 1] = row[2] end
    local all = table.concat(text, " ")
    return all:find(History.LegendTeller.line(model, legend), 1, true) ~= nil
        and all:find(History.LegendTeller.honours(model, legend), 1, true) ~= nil
end

function PlaceLegendsTest:checkFields()
    local model = self:model()
    local named = namedFields()
    local battles = 0
    for _, legend in ipairs(Legends.at(model, self.galaxySystem)) do
        if battle(legend) and Legends.fieldName(model, legend) then battles = battles + 1 end
    end
    self:check(#named == math.min(battles, #Spawner.fields), "each battle names a field, as far as there are any "
        .. "(%d of %d battles, %d fields)", #named, battles, #Spawner.fields)
    local field = named[1]
    if not self:check(field ~= nil, "a field is named") then return nil end
    local legend = model.legends[field.legend]
    self:check(field.name == Legends.fieldName(model, legend), "with its battle's name (%s)", tostring(field.name))
    self:check(not LegendLore.knows(legend.id), "its story is not known yet")
    self:check(#LegendLore.rowsFor(nil, field.index) == 0, "nor told by the map")
    Knowledge:learn("field", field.index, Level.Surveyed, "survey", "field")
    self:check(LegendLore.knows(legend.id), "surveying it teaches the story")
    self:check(tells(LegendLore.rowsFor(nil, field.index), model, legend), "and the map's panel tells it")
    return field
end

---The first station of a faction that rose in the live system.
---@return Entity|nil station, CivLegend|nil legend
function PlaceLegendsTest:cradleStation()
    for entity, named in Registry:view(NamedFor) do
        local legend = self:model().legends[named.legend]
        if legend.kind == Legends.Kind.Cradle then return entity, legend end
    end
    return nil, nil
end

function PlaceLegendsTest:checkStation()
    local station, legend = self:cradleStation()
    if not self:check(station ~= nil, "a station is named for its faction's founder") then return nil end
    local name = station:get(EntityName):getOwnName()
    self:check(legend.kind == Legends.Kind.Cradle and name == legend.name, "with the founder's name (%s)", name)
    Knowledge:learn("entity", station.id, Level.Located, "scan", "station")
    self:check(not LegendLore.knows(legend.id), "its story is not known yet")
    local story = LegendLore.heardAt(station)
    self:check(story ~= nil and story:find(legend.name, 1, true) ~= nil, "docking tells it (%s)", tostring(story))
    self:check(LegendLore.knows(legend.id), "and teaches it")
    self:check(tells(LegendLore.rowsFor(station), self:model(), legend), "the map's panel tells it")
    -- Each docking tells another, until none is left.
    local heard, last = {}, story
    for _ = 1, #self:model().legends do
        last = LegendLore.heardAt(station)
        if not last then break end
        self:check(not heard[last], "no story is told twice (%s)", last)
        heard[last] = true
    end
    self:check(last == nil, "the stories of a place come to an end")
    return station
end

function PlaceLegendsTest:playScript()
    self:checkGalaxy()
    local model = self:model()
    -- A battle's field.
    local fought = self:nearestLegend(function(l) return battle(l) and Legends.fieldName(model, l) ~= nil end)
    if not self:check(fought ~= nil, "a battle has a field to name") or not self:jumpTo(fought.system) then return end
    local field = self:checkFields()
    if field and self.shots then
        self:setMapMode(2)
        self:wait(90)
        for _, e in ipairs(self:map().entries or {}) do
            if e.fieldIndex == field.index then self:map().selected = { entry = e } end
        end
        self:wait(10)
        self:shoot("places-field")
        self:setMapMode(0)
        self:wait(10)
    end
    if not self:saveAndLoad() then return end
    model = self:model()
    if field then
        self:check(NamedPlaces.fieldName(field.index) == field.name, "the field keeps its name through a save (%s)",
            tostring(NamedPlaces.fieldName(field.index)))
        self:check(LegendLore.knows(field.legend), "and the player its story")
        self:check(#LegendLore.rowsFor(nil, field.index) > 1, "which the map still tells")
    end

    -- A faction that still has stations where it rose.
    local cradle = self:nearestLegend(function(l)
        if l.kind ~= Legends.Kind.Cradle then return false end
        for _, h in ipairs(model.systems[l.system].holdings) do
            if h.faction == l.sides[1] and h.stations >= 2 then return true end
        end
        return false
    end)
    if not self:check(cradle ~= nil, "a faction still lives where it rose") then return end
    if not self:jumpTo(cradle.system) then return end
    if not self:checkStation() or not self:saveAndLoad() then return end
    local station, legend = self:cradleStation()
    self:check(station ~= nil and station:get(EntityName):getOwnName() == legend.name,
        "the station keeps its name through a save")
    self:check(station ~= nil and LegendLore.knows(legend.id), "and the player its story")
end

return PlaceLegendsTest
